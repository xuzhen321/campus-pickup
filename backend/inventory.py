"""包裹库存与货架：货架只有编号，取件信息只有货架/层/尾号，不再有坐标与路线。"""

import sqlite3
import unicodedata
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Query, Request
from pydantic import BaseModel, Field

from .accounts import Username, administrator, current_user, database
from .data import load_station_data
from .gate import close_visit_for_username

router = APIRouter()
PARCEL_COLUMNS = """
    inventory.id, users.username, code, shelf, level, suffix, status, received_at, closed_at
"""


def initialize_inventory():
    with database() as db:
        db.executescript("""
            CREATE TABLE IF NOT EXISTS shelves (
                id TEXT PRIMARY KEY,
                created_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP
            );
            CREATE TABLE IF NOT EXISTS inventory (
                id INTEGER PRIMARY KEY,
                owner_id INTEGER NOT NULL REFERENCES users(id),
                code TEXT NOT NULL UNIQUE,
                shelf TEXT NOT NULL,
                level TEXT NOT NULL,
                suffix TEXT NOT NULL,
                status TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending', 'picked_up', 'discarded')),
                received_at TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
                closed_at TEXT
            );
            CREATE INDEX IF NOT EXISTS inventory_owner_status ON inventory(owner_id, status);
            CREATE INDEX IF NOT EXISTS inventory_shelf_status ON inventory(shelf, status);
        """)
        # 用演示站点里的货架编号初始化（只取编号，坐标/连接点已经不需要了）
        for node in load_station_data()["layout"]["nodes"]:
            if node["type"] == "shelf":
                db.execute("INSERT OR IGNORE INTO shelves (id) VALUES (?)", (node["id"],))
        # 老版本自定义的货架只保留编号，然后丢掉带坐标的表
        try:
            for row in db.execute("SELECT id FROM shelf_changes WHERE active = 1 AND anchor IS NOT NULL"):
                db.execute("INSERT OR IGNORE INTO shelves (id) VALUES (?)", (row["id"],))
            db.execute("DROP TABLE shelf_changes")
        except sqlite3.OperationalError:
            pass


def shelf_ids(db):
    return [row[0] for row in db.execute("SELECT id FROM shelves ORDER BY id")]


def pending_for(db, user_id):
    return [
        dict(row) for row in db.execute("""
            SELECT id, code, shelf, level, suffix FROM inventory
            WHERE owner_id = ? AND status = 'pending' ORDER BY id
        """, (user_id,))
    ]


def normalized_code(code):
    return unicodedata.normalize("NFKC", code).strip().upper()


class ParcelInput(BaseModel):
    username: Username
    code: str = Field(min_length=1, max_length=100)
    shelf: str = Field(min_length=1, max_length=24)
    level: str = Field(pattern=r"^[0-9]{1,2}$")
    suffix: str = Field(pattern=r"^[0-9]{4}$")


class ShelfInput(BaseModel):
    id: str = Field(pattern=r"^[A-Z][0-9]{1,3}$")


class ScanInput(BaseModel):
    code: str = Field(min_length=1, max_length=100)


@router.get("/api/parcels/mine")
def my_parcels(user=Depends(current_user)):
    with database() as db:
        return pending_for(db, user["id"])


@router.get("/api/admin/parcels")
def search_parcels(
    username: str = Query("", max_length=32),
    shelf: str = Query("", max_length=24),
    suffix: str = Query("", max_length=4),
    status: str = Query("", pattern=r"^(pending|picked_up|discarded)?$"),
    page: int = Query(1, ge=1, le=2**31),
    page_size: int = Query(20, ge=1, le=100),
    user=Depends(administrator),
):
    base = """
        FROM inventory JOIN users ON users.id = inventory.owner_id
        WHERE instr(lower(users.username), lower(?)) > 0
          AND (? = '' OR shelf = ?) AND instr(suffix, ?) > 0
          AND (? = '' OR status = ?)
    """
    params = (username.strip(), shelf, shelf, suffix.strip(), status, status)
    with database() as db:
        db.execute("BEGIN")
        count = db.execute("SELECT COUNT(*) " + base, params).fetchone()[0]
        page = min(page, max(1, (count + page_size - 1) // page_size))
        rows = db.execute(
            "SELECT " + PARCEL_COLUMNS + base + " ORDER BY inventory.id DESC LIMIT ? OFFSET ?",
            (*params, page_size, (page - 1) * page_size),
        ).fetchall()
    return {"items": [dict(row) for row in rows], "total": count, "page": page, "page_size": page_size}


@router.post("/api/admin/parcels", status_code=201)
def create_parcel(payload: ParcelInput, request: Request, user=Depends(administrator)):
    """单件录入包裹：管理员扫码或手输面单码后，手动选择货架/层/尾号。"""
    shelf = payload.shelf.strip().upper()
    with database() as db:
        db.execute("BEGIN IMMEDIATE")
        if shelf not in shelf_ids(db):
            raise HTTPException(422, "货架不存在，请先在货架管理里新增。")
        owner = db.execute(
            "SELECT id FROM users WHERE username = ? AND role = 'user'", (payload.username,),
        ).fetchone()
        if not owner:
            raise HTTPException(422, "该普通用户尚未注册。")
        try:
            cursor = db.execute("""
                INSERT INTO inventory (owner_id, code, shelf, level, suffix) VALUES (?, ?, ?, ?, ?)
            """, (owner["id"], normalized_code(payload.code), shelf, payload.level, payload.suffix))
        except sqlite3.IntegrityError as error:
            raise HTTPException(409, "包裹码已存在。") from error
        parcel_id = cursor.lastrowid
    return {"id": parcel_id}


def close_parcel(db, parcel_id, status):
    updated = db.execute("""
        UPDATE inventory SET status = ?, closed_at = ? WHERE id = ? AND status = 'pending'
    """, (status, datetime.now(timezone.utc).isoformat(), parcel_id))
    if not updated.rowcount:
        if db.execute("SELECT id FROM inventory WHERE id = ?", (parcel_id,)).fetchone():
            raise HTTPException(409, "该包裹已出库或已删除。")
        raise HTTPException(404, "未找到该包裹。")
    return {"id": parcel_id, "status": status}


@router.delete("/api/admin/parcels/{parcel_id}")
def discard_parcel(parcel_id: int, user=Depends(administrator)):
    with database() as db:
        return close_parcel(db, parcel_id, "discarded")


@router.post("/api/admin/pickup/lookup")
def find_scanned_parcel(payload: ScanInput, user=Depends(administrator)):
    with database() as db:
        row = db.execute(
            "SELECT " + PARCEL_COLUMNS + """
            FROM inventory JOIN users ON users.id = inventory.owner_id WHERE code = ?
            """, (normalized_code(payload.code),),
        ).fetchone()
    if not row:
        raise HTTPException(404, "未找到该包裹，请检查面单码。")
    if row["status"] != "pending":
        raise HTTPException(409, "该包裹已出库或已删除。")
    return dict(row)


@router.post("/api/admin/pickup/{parcel_id}")
def confirm_pickup(parcel_id: int, user=Depends(administrator)):
    with database() as db:
        owner = db.execute("""
            SELECT users.username FROM inventory JOIN users ON users.id = inventory.owner_id
            WHERE inventory.id = ?
        """, (parcel_id,)).fetchone()
        result = close_parcel(db, parcel_id, "picked_up")
        # 如果这个人进站时刷过卡，确认取件就当作他离开：停留时长当场记进错峰模型
        visit = close_visit_for_username(db, owner["username"], 1) if owner else None
    return {**result, "visit": visit}


@router.get("/api/admin/shelves")
def list_shelves(user=Depends(administrator)):
    with database() as db:
        rows = db.execute("""
            SELECT shelves.id AS id,
                   COUNT(CASE WHEN inventory.status = 'pending' THEN 1 END) AS pending
            FROM shelves LEFT JOIN inventory ON inventory.shelf = shelves.id
            GROUP BY shelves.id ORDER BY shelves.id
        """).fetchall()
    return {"shelves": [dict(row) for row in rows]}


@router.post("/api/admin/shelves", status_code=201)
def create_shelf(payload: ShelfInput, user=Depends(administrator)):
    with database() as db:
        try:
            db.execute("INSERT INTO shelves (id) VALUES (?)", (payload.id,))
        except sqlite3.IntegrityError as error:
            raise HTTPException(409, "该货架编号已存在。") from error
    return {"id": payload.id}


@router.delete("/api/admin/shelves/{shelf}")
def delete_shelf(shelf: str, user=Depends(administrator)):
    with database() as db:
        db.execute("BEGIN IMMEDIATE")
        if shelf not in shelf_ids(db):
            raise HTTPException(404, "找不到该货架。")
        if db.execute("SELECT 1 FROM inventory WHERE shelf = ? AND status = 'pending' LIMIT 1", (shelf,)).fetchone():
            raise HTTPException(409, "货架还有待取件包裹。")
        db.execute("DELETE FROM shelves WHERE id = ?", (shelf,))
    return {"id": shelf}
