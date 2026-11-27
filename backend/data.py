import hashlib
import json
import os
import sqlite3
from contextlib import closing
from pathlib import Path

PROJECT = Path(__file__).resolve().parents[1]


def database_path():
    return Path(os.getenv("PICKUP_DB", PROJECT / "backend" / "runtime" / "station.sqlite3"))


def load_station_data():
    source = Path(os.getenv("PICKUP_DEMO_DATA", PROJECT / "backend" / "data" / "demo.json"))
    database = database_path()
    raw = source.read_bytes()
    fingerprint = hashlib.sha256(raw).hexdigest()
    sample = json.loads(raw)
    database.parent.mkdir(parents=True, exist_ok=True)
    with closing(sqlite3.connect(database)) as db, db:
        db.executescript("""
            CREATE TABLE IF NOT EXISTS dataset (
                id INTEGER PRIMARY KEY CHECK(id = 1),
                fingerprint TEXT NOT NULL,
                configuration TEXT NOT NULL
            );
            CREATE TABLE IF NOT EXISTS parcels (id TEXT PRIMARY KEY, details TEXT NOT NULL);
            CREATE TABLE IF NOT EXISTS visit_samples (
                id INTEGER PRIMARY KEY,
                enter_at TEXT NOT NULL,
                exit_at TEXT NOT NULL,
                picked INTEGER NOT NULL
            );
        """)
        db.execute("BEGIN IMMEDIATE")
        current = db.execute("SELECT fingerprint FROM dataset WHERE id = 1").fetchone()
        if not current or current[0] != fingerprint:
            db.execute("DELETE FROM visit_samples")
            db.execute("DELETE FROM parcels")
            db.executemany(
                "INSERT INTO visit_samples (enter_at, exit_at, picked) VALUES (?, ?, ?)",
                [(row["enter_at"], row["exit_at"], int(row.get("picked", 1))) for row in sample.get("visits", [])],
            )
            db.executemany(
                "INSERT INTO parcels VALUES (?, ?)",
                [(row["parcel_id"], json.dumps(row, ensure_ascii=False)) for row in sample["parcels"]],
            )
            configuration = {name: sample[name] for name in ("station", "layout", "meta", "route_test_scenarios")}
            db.execute("INSERT OR REPLACE INTO dataset VALUES (1, ?, ?)", (fingerprint, json.dumps(configuration)))
        configuration = json.loads(db.execute("SELECT configuration FROM dataset WHERE id = 1").fetchone()[0])
        configuration["parcels"] = [json.loads(details) for (details,) in db.execute("SELECT details FROM parcels ORDER BY id")]
        configuration["visits"] = [
            {"enter_at": enter_at, "exit_at": exit_at, "picked": picked}
            for enter_at, exit_at, picked in db.execute(
                "SELECT enter_at, exit_at, picked FROM visit_samples ORDER BY enter_at"
            )
        ]
    return configuration
