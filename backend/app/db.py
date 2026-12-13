"""SQLite storage. One family, one device: a single file is enough and easy to back up."""

import hashlib
import json
import sqlite3
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from pathlib import Path

from .models import LogEntry, Profile

SCHEMA = """
CREATE TABLE IF NOT EXISTS profile (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    version INTEGER NOT NULL,
    json TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE TABLE IF NOT EXISTS log (
    id INTEGER PRIMARY KEY AUTOINCREMENT,
    entry_key TEXT NOT NULL UNIQUE,
    date TEXT NOT NULL,
    heard TEXT NOT NULL,
    said TEXT NOT NULL,
    source TEXT NOT NULL,
    received_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS log_date ON log (date);
CREATE TABLE IF NOT EXISTS device (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    last_seen TEXT NOT NULL,
    profile_version INTEGER
);
"""


def _now() -> str:
    return datetime.now(timezone.utc).isoformat(timespec="seconds")


class Database:
    def __init__(self, path: Path, seed_profile: Path):
        self.path = path
        path.parent.mkdir(parents=True, exist_ok=True)
        with self._connect() as db:
            db.executescript(SCHEMA)
            if db.execute("SELECT 1 FROM profile").fetchone() is None:
                profile = Profile.model_validate_json(seed_profile.read_text(encoding="utf-8"))
                db.execute(
                    "INSERT INTO profile (id, version, json, updated_at) VALUES (1, 1, ?, ?)",
                    (profile.model_dump_json(), _now()),
                )

    @contextmanager
    def _connect(self):
        db = sqlite3.connect(self.path)
        db.row_factory = sqlite3.Row
        try:
            with db:
                yield db
        finally:
            db.close()

    def get_profile(self) -> tuple[int, Profile, str]:
        with self._connect() as db:
            row = db.execute("SELECT version, json, updated_at FROM profile").fetchone()
        return row["version"], Profile.model_validate_json(row["json"]), row["updated_at"]

    def save_profile(self, profile: Profile) -> int:
        with self._connect() as db:
            db.execute(
                "UPDATE profile SET version = version + 1, json = ?, updated_at = ?",
                (profile.model_dump_json(), _now()),
            )
            return db.execute("SELECT version FROM profile").fetchone()["version"]

    def add_entries(self, entries: list[LogEntry]) -> int:
        """Stores new entries and returns how many were new. Safe to call twice with the same data."""
        added = 0
        with self._connect() as db:
            for entry in entries:
                date = entry.date.astimezone(timezone.utc).isoformat(timespec="seconds")
                key = hashlib.sha256(
                    json.dumps([date, entry.heard, entry.said], ensure_ascii=False).encode()
                ).hexdigest()
                cursor = db.execute(
                    "INSERT OR IGNORE INTO log (entry_key, date, heard, said, source, received_at) "
                    "VALUES (?, ?, ?, ?, ?, ?)",
                    (key, date, entry.heard, entry.said, entry.source, _now()),
                )
                added += cursor.rowcount
        return added

    def entries_since(self, days: int) -> list[sqlite3.Row]:
        cutoff = (datetime.now(timezone.utc) - timedelta(days=days)).isoformat(timespec="seconds")
        with self._connect() as db:
            return db.execute(
                "SELECT date, heard, said, source FROM log WHERE date >= ? ORDER BY date DESC", (cutoff,)
            ).fetchall()

    def purge_older_than(self, days: int) -> int:
        cutoff = (datetime.now(timezone.utc) - timedelta(days=days)).isoformat(timespec="seconds")
        with self._connect() as db:
            return db.execute("DELETE FROM log WHERE date < ?", (cutoff,)).rowcount

    def delete_all_entries(self) -> None:
        with self._connect() as db:
            db.execute("DELETE FROM log")

    def touch_device(self, profile_version: int | None = None) -> None:
        with self._connect() as db:
            db.execute(
                "INSERT INTO device (id, last_seen, profile_version) VALUES (1, ?, ?) "
                "ON CONFLICT (id) DO UPDATE SET last_seen = excluded.last_seen, "
                "profile_version = COALESCE(excluded.profile_version, device.profile_version)",
                (_now(), profile_version),
            )

    def device_status(self) -> sqlite3.Row | None:
        with self._connect() as db:
            return db.execute("SELECT last_seen, profile_version FROM device").fetchone()
