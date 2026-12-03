from __future__ import annotations

import os
import sys
from pathlib import Path

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

import infrastructure.persistence.catalog_index.connection as connection_module


def _use_tmp_index(monkeypatch, tmp_path):
    db_path = str(tmp_path / "catalog_index.db")
    monkeypatch.setattr(connection_module, "get_catalog_index_path", lambda: db_path)
    connection_module.reset_schema_cache()
    calls = {"count": 0}
    original = connection_module.ensure_schema

    def counting(conn):
        calls["count"] += 1
        return original(conn)

    monkeypatch.setattr(connection_module, "ensure_schema", counting)
    return db_path, calls


def test_schema_is_ensured_once_per_database_file(monkeypatch, tmp_path):
    _db_path, calls = _use_tmp_index(monkeypatch, tmp_path)

    for _ in range(5):
        with connection_module.catalog_index_connection() as conn:
            assert conn.execute("SELECT COUNT(*) FROM catalog_item").fetchone()[0] == 0
            assert conn.execute("PRAGMA busy_timeout").fetchone()[0] == 5000
            assert conn.execute("PRAGMA synchronous").fetchone()[0] == 1  # NORMAL

    assert calls["count"] == 1


def test_schema_is_recreated_after_database_file_is_removed(monkeypatch, tmp_path):
    db_path, calls = _use_tmp_index(monkeypatch, tmp_path)

    with connection_module.catalog_index_connection():
        pass
    for suffix in ("", "-wal", "-shm"):
        if os.path.exists(db_path + suffix):
            os.remove(db_path + suffix)

    with connection_module.catalog_index_connection() as conn:
        tables = {row[0] for row in conn.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    assert "catalog_item" in tables
    assert calls["count"] == 2
