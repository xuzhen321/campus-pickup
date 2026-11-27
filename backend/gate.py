"""到站 / 离站刷卡：用户进出驿站的停留时长，是错峰计划最可靠的输入。

闸机刷一次卡就是一条 visit：进站记 enter_at，出站记 exit_at。
中间如果确认了取件，picked 就 +1。模型只看 (进站时间, 停留时长, 取了几件)，
所以既不需要假设排队在哪一分钟开始，也不需要用户在 App 里点任何按钮。
"""

import sqlite3
from datetime import datetime, timedelta, timezone

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel

from .accounts import administrator, current_user, database
from .data import load_station_data

router = APIRouter()
STALE_HOURS = 6
SHANGHAI = timezone(timedelta(hours=8))


def initialize_visits():
    """建表；第一次启动时用演示数据里的历史刷卡记录播种。"""
    with database() as db:
        db.executescript("""
            CREATE TABLE IF NOT EXISTS visits (
                id INTEGER PRIMARY KEY,
                user_id INTEGER REFERENCES users(id),
                enter_at TEXT NOT NULL,
                exit_at TEXT,
                picked INTEGER NOT NULL DEFAULT 0,
                source TEXT NOT NULL DEFAULT 'gate'
            );
            CREATE INDEX IF NOT EXISTS visits_enter ON visits(enter_at);
            CREATE INDEX IF NOT EXISTS visits_open ON visits(exit_at);
        """)
        if db.execute("SELECT 1 FROM visits LIMIT 1").fetchone():
            return
        rows = load_station_data().get("visits", [])
        db.executemany(
            "INSERT INTO visits (user_id, enter_at, exit_at, picked, source) VALUES (NULL, ?, ?, ?, 'demo')",
            [(row["enter_at"], row.get("exit_at"), int(row.get("picked", 1))) for row in rows],
        )


def visit_rows(db):
    """模型输入：只取已经出站的记录。"""
    return [
        (enter, exit_at, picked)
        for enter, exit_at, picked in db.execute(
            "SELECT enter_at, exit_at, picked FROM visits WHERE exit_at IS NOT NULL ORDER BY enter_at"
        )
    ]


def _now():
    """统一用 +08:00 的 ISO 时间，和演示数据保持同一种写法，便于直接比较大小。"""
    return datetime.now(SHANGHAI).isoformat()


def open_visit(db, user_id, source="gate"):
    """进站刷卡。同一个人超过 6 小时的未出站记录视为忘刷，先关掉。"""
    cutoff = (datetime.now(SHANGHAI) - timedelta(hours=STALE_HOURS)).isoformat()
    db.execute(
        "UPDATE visits SET exit_at = ?, source = source || '+auto' WHERE user_id = ? AND exit_at IS NULL AND enter_at < ?",
        (_now(), user_id, cutoff),
    )
    opened = db.execute(
        "SELECT id, enter_at FROM visits WHERE user_id = ? AND exit_at IS NULL ORDER BY enter_at DESC LIMIT 1",
        (user_id,),
    ).fetchone()
    if opened:
        return {"id": opened["id"], "enter_at": opened["enter_at"], "reused": True}
    cursor = db.execute(
        "INSERT INTO visits (user_id, enter_at, picked, source) VALUES (?, ?, 0, ?)",
        (user_id, _now(), source),
    )
    return {"id": cursor.lastrowid, "enter_at": _now(), "reused": False}


def close_visit(db, user_id, picked_delta=0, source="gate"):
    """出站刷卡（或取件确认时自动收尾）。"""
    opened = db.execute(
        "SELECT id, enter_at FROM visits WHERE user_id = ? AND exit_at IS NULL ORDER BY enter_at DESC LIMIT 1",
        (user_id,),
    ).fetchone()
    if not opened:
        return None
    exit_at = _now()
    db.execute(
        "UPDATE visits SET exit_at = ?, picked = picked + ?, source = ? WHERE id = ?",
        (exit_at, picked_delta, source, opened["id"]),
    )
    seconds = (datetime.fromisoformat(exit_at) - datetime.fromisoformat(opened["enter_at"])).total_seconds()
    return {
        "id": opened["id"],
        "enter_at": opened["enter_at"],
        "exit_at": exit_at,
        "dwell_minutes": round(seconds / 60, 1),
        "picked": picked_delta,
    }


def open_visit_for_username(db, username, source="pickup"):
    row = db.execute("SELECT id FROM users WHERE username = ?", (username,)).fetchone()
    if not row:
        return None
    return open_visit(db, row["id"], source=source)


def close_visit_for_username(db, username, picked_delta, source="pickup"):
    row = db.execute("SELECT id FROM users WHERE username = ?", (username,)).fetchone()
    if not row:
        return None
    return close_visit(db, row["id"], picked_delta=picked_delta, source=source)


def _user_id(db, username):
    row = db.execute("SELECT id FROM users WHERE username = ?", (username,)).fetchone()
    if not row:
        raise HTTPException(404, "未找到该账号。")
    return row["id"]


class GateInput(BaseModel):
    username: str | None = None


def _target(payload, user):
    """普通用户只能刷自己；管理员可以代刷指定账号。"""
    if payload.username and payload.username != user["username"]:
        if user["role"] != "admin":
            raise HTTPException(403, "只能刷自己的卡。")
        return payload.username
    return user["username"]


@router.post("/api/gate/enter")
def gate_enter(payload: GateInput = GateInput(), user=Depends(current_user)):
    username = _target(payload, user)
    with database() as db:
        result = open_visit(db, _user_id(db, username))
    return {"username": username, **result}


@router.post("/api/gate/exit")
def gate_exit(payload: GateInput = GateInput(), user=Depends(current_user)):
    username = _target(payload, user)
    with database() as db:
        result = close_visit(db, _user_id(db, username))
    if not result:
        raise HTTPException(409, "没有进行中的进站记录，请先刷卡进站。")
    return {"username": username, **result}


@router.get("/api/gate/status")
def gate_status(user=Depends(current_user)):
    """自己现在是否还在场内，前端用来显示打卡状态。"""
    with database() as db:
        row = db.execute(
            "SELECT enter_at FROM visits WHERE user_id = ? AND exit_at IS NULL ORDER BY enter_at DESC LIMIT 1",
            (user["id"],),
        ).fetchone()
    if not row:
        return {"inside": False, "enter_at": None, "minutes": None}
    minutes = (datetime.now(SHANGHAI) - datetime.fromisoformat(row["enter_at"])).total_seconds() / 60
    return {"inside": True, "enter_at": row["enter_at"], "minutes": round(minutes, 1)}


@router.get("/api/gate/occupancy")
def gate_occupancy(user=Depends(current_user)):
    """实时场内人数：所有登录用户都能看到（只给人数与今日到站量，不暴露是谁）。"""
    with database() as db:
        open_rows = db.execute(
            "SELECT enter_at FROM visits WHERE exit_at IS NULL ORDER BY enter_at"
        ).fetchall()
        today = datetime.now(SHANGHAI).date().isoformat()
        today_visits = db.execute(
            "SELECT COUNT(*) FROM visits WHERE substr(enter_at, 1, 10) = ?", (today,)
        ).fetchone()[0]
    now = datetime.now(SHANGHAI)
    minutes = [
        (now - datetime.fromisoformat(row["enter_at"])).total_seconds() / 60
        for row in open_rows
    ]
    return {
        "count": len(open_rows),
        "longest_minutes": round(max(minutes), 1) if minutes else 0,
        "today_visits": today_visits,
        "checked_at": now.strftime("%H:%M"),
    }


@router.get("/api/gate/inside")
def gate_inside(user=Depends(administrator)):
    """当前还在场内的人，管理员用来看一眼实时情况。"""
    with database() as db:
        rows = db.execute("""
            SELECT visits.id, users.username, visits.enter_at
            FROM visits LEFT JOIN users ON users.id = visits.user_id
            WHERE visits.exit_at IS NULL ORDER BY visits.enter_at
        """).fetchall()
    now = datetime.now(SHANGHAI)
    return [{
        "id": row["id"],
        "username": row["username"] or "（闸机游客）",
        "enter_at": row["enter_at"],
        "minutes": round((now - datetime.fromisoformat(row["enter_at"])).total_seconds() / 60, 1),
    } for row in rows]


@router.get("/api/gate/visits")
def gate_visits(limit: int = Query(50, ge=1, le=500), user=Depends(administrator)):
    """最近的历史刷卡记录，方便核对模型输入。"""
    with database() as db:
        rows = db.execute("""
            SELECT visits.id, users.username, visits.enter_at, visits.exit_at, visits.picked
            FROM visits LEFT JOIN users ON users.id = visits.user_id
            WHERE visits.exit_at IS NOT NULL ORDER BY visits.enter_at DESC LIMIT ?
        """, (limit,)).fetchall()
    result = []
    for row in rows:
        dwell = (datetime.fromisoformat(row["exit_at"]) - datetime.fromisoformat(row["enter_at"])).total_seconds() / 60
        result.append({
            "id": row["id"],
            "username": row["username"] or "（闸机游客）",
            "enter_at": row["enter_at"],
            "exit_at": row["exit_at"],
            "picked": row["picked"],
            "dwell_minutes": round(dwell, 1),
        })
    return result
