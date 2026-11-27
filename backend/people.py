"""管理员的账号名录：查看全部账号、新建账号、重置密码、删除账号。"""

import sqlite3
from time import time
from typing import Annotated, Literal

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field

from .accounts import Username, NewPassword, administrator, database, password_hash

router = APIRouter(prefix="/api/admin/accounts")

Role = Literal["admin", "user"]

COLUMNS = """
    users.id, users.username, users.role,
    (SELECT COUNT(*) FROM sessions WHERE sessions.user_id = users.id AND sessions.expires_at > :now)
        AS sessions,
    COUNT(CASE WHEN inventory.status = 'pending' THEN 1 END) AS pending,
    COUNT(CASE WHEN inventory.status = 'picked_up' THEN 1 END) AS picked_up,
    COUNT(CASE WHEN inventory.status = 'discarded' THEN 1 END) AS discarded,
    COUNT(inventory.id) AS total
"""

FILTER = """
    WHERE (:query = '' OR users.username LIKE :like)
      AND (:role = '' OR users.role = :role)
"""


class NewAccount(BaseModel):
    username: Username
    password: NewPassword
    role: Role = "user"


class PasswordReset(BaseModel):
    new_password: NewPassword


def summary(db):
    row = db.execute("""
        SELECT COUNT(*) AS total,
               COUNT(CASE WHEN role = 'admin' THEN 1 END) AS admins,
               COUNT(CASE WHEN role = 'user' THEN 1 END) AS users
        FROM users
    """).fetchone()
    return {"total": row["total"], "admins": row["admins"], "users": row["users"]}


@router.get("")
def list_accounts(
    query: str = Query("", max_length=32),
    role: str = Query("", pattern=r"^(admin|user)?$"),
    page: int = Query(1, ge=1),
    page_size: int = Query(20, ge=1, le=100),
    user=Depends(administrator),
):
    params = {
        "now": int(time()),
        "query": query.strip(),
        "like": f"%{query.strip()}%",
        "role": role,
    }
    with database() as db:
        total = db.execute(f"SELECT COUNT(*) FROM users {FILTER}", params).fetchone()[0]
        rows = db.execute(
            f"""
            SELECT {COLUMNS}
            FROM users LEFT JOIN inventory ON inventory.owner_id = users.id
            {FILTER}
            GROUP BY users.id
            ORDER BY users.role = 'admin' DESC, users.id
            LIMIT :limit OFFSET :offset
            """,
            {**params, "limit": page_size, "offset": (page - 1) * page_size},
        ).fetchall()
        result = {"items": [dict(row) for row in rows], "summary": summary(db)}
    return {
        **result,
        "total": total,
        "page": page,
        "page_size": page_size,
        "pages": max(1, -(-total // page_size)),
    }


@router.post("", status_code=201)
def create_account(payload: NewAccount, user=Depends(administrator)):
    with database() as db:
        try:
            cursor = db.execute(
                "INSERT INTO users (username, password_hash, role) VALUES (?, ?, ?)",
                (payload.username, password_hash(payload.password), payload.role),
            )
        except sqlite3.IntegrityError as error:
            raise HTTPException(409, "该用户名已注册。") from error
        account_id = cursor.lastrowid
    return {"id": account_id, "username": payload.username, "role": payload.role}


@router.post("/{account_id}/password")
def reset_password(account_id: int, payload: PasswordReset, user=Depends(administrator)):
    with database() as db:
        target = db.execute("SELECT id, username FROM users WHERE id = ?", (account_id,)).fetchone()
        if not target:
            raise HTTPException(404, "账号不存在。")
        db.execute("UPDATE users SET password_hash = ? WHERE id = ?", (password_hash(payload.new_password), account_id))
        db.execute("DELETE FROM sessions WHERE user_id = ?", (account_id,))
    return {"id": target["id"], "username": target["username"], "ok": True}


@router.delete("/{account_id}")
def delete_account(account_id: int, user=Depends(administrator)):
    with database() as db:
        target = db.execute("SELECT id, username, role FROM users WHERE id = ?", (account_id,)).fetchone()
        if not target:
            raise HTTPException(404, "账号不存在。")
        if target["id"] == user["id"]:
            raise HTTPException(422, "不能删除当前登录的账号。")
        parcels = db.execute("SELECT COUNT(*) FROM inventory WHERE owner_id = ?", (account_id,)).fetchone()[0]
        if parcels:
            raise HTTPException(422, f"该账号名下还有 {parcels} 件包裹，无法删除。")
        db.execute("DELETE FROM sessions WHERE user_id = ?", (account_id,))
        db.execute("DELETE FROM users WHERE id = ?", (account_id,))
    return {"id": account_id, "ok": True}
