"""把演示数据里的包裹导入库存库（inventory 表）。
- 750 件已取件：带出库时间，用来支撑错峰计划的历史统计；
- 40 件待取件：平均分给 6 个演示账号，用来演示「我的待取包裹」。

用法（在项目根目录）：python backend/seed_demo_parcels.py
"""

from pathlib import Path
import random

from .accounts import database, password_hash
from .data import load_station_data

DEMO_USERS = ["zhangsan", "lisi", "wangwu", "zhaoliu", "test", "test2"]
DEMO_PASSWORD = "12345678"


def ensure_users(db):
    for username in DEMO_USERS:
        row = db.execute("SELECT id FROM users WHERE username = ?", (username,)).fetchone()
        if row is None:
            db.execute(
                "INSERT INTO users (username, password_hash, role) VALUES (?, ?, 'user')",
                (username, password_hash(DEMO_PASSWORD)),
            )
    return [row[0] for row in db.execute(
        "SELECT id FROM users WHERE role = 'user' ORDER BY id"
    )]


def seed():
    data = load_station_data()
    parcels = data["parcels"]
    with database() as db:
        owners = ensure_users(db)
        known_shelves = {row[0] for row in db.execute("SELECT id FROM shelves")}
        db.execute("DELETE FROM inventory")
        rng = random.Random(20261127)
        pending = picked = skipped = 0
        for index, parcel in enumerate(parcels):
            shelf = parcel.get("shelf_id")
            if shelf not in known_shelves:
                skipped += 1
                continue
            status = "pending" if parcel["status"] == "waiting_for_pickup" else "picked_up"
            closed_at = parcel.get("picked_up_at") if status == "picked_up" else None
            db.execute("""
                INSERT INTO inventory (owner_id, code, shelf, level, suffix, status, received_at, closed_at)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?)
            """, (
                rng.choice(owners),
                parcel["code"],
                shelf,
                parcel["level"],
                parcel["suffix"],
                status,
                parcel["shelved_at"],
                closed_at,
            ))
            if status == "pending":
                pending += 1
            else:
                picked += 1
    print(f"导入完成：待取件 {pending} 件，已取件 {picked} 件，跳过 {skipped} 件")


if __name__ == "__main__":
    seed()
