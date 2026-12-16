from __future__ import annotations

import os
import sqlite3
import threading
from contextlib import contextmanager
from typing import Dict, Iterator, Tuple

from core.storage_layout import get_meta_dir
from .schema import ensure_schema


INDEX_FILE_NAME = "catalog_index.db"

# 建表 / 迁移只需在每个进程里对同一个数据库文件执行一次。
# 以 (路径 -> 文件标识) 记录，文件被删除重建后标识变化，会重新执行。
_schema_ready: Dict[str, Tuple[int, int]] = {}
_schema_lock = threading.Lock()


def get_catalog_index_path() -> str:
    meta_dir = get_meta_dir()
    os.makedirs(meta_dir, exist_ok=True)
    return os.path.join(meta_dir, INDEX_FILE_NAME)


def _file_identity(path: str) -> Tuple[int, int] | None:
    try:
        stat = os.stat(path)
    except OSError:
        return None
    return (int(getattr(stat, "st_dev", 0) or 0), int(getattr(stat, "st_ino", 0) or 0))


def _configure_connection(conn: sqlite3.Connection) -> None:
    conn.row_factory = sqlite3.Row
    # synchronous / busy_timeout 是连接级设置，每次都要设；journal_mode=WAL 持久化在文件里。
    conn.execute("PRAGMA synchronous=NORMAL")
    conn.execute("PRAGMA busy_timeout=5000")
    _register_functions(conn)


def _register_functions(conn: sqlite3.Connection) -> None:
    """按派生字段筛选（版本标签 / 阅读状态 / 生效系列）和排序（综合评分）用的 SQL 函数。"""
    from application.catalog_filters import (
        sql_effective_series,
        sql_has_badge,
        sql_reading_status,
        sql_video_kind_match,
    )
    from application.composite_score import sql_composite_score

    conn.create_function("ulw_has_badge", 3, sql_has_badge, deterministic=True)
    conn.create_function("ulw_reading_status", 2, sql_reading_status, deterministic=True)
    conn.create_function("ulw_video_kind_match", 2, sql_video_kind_match, deterministic=True)
    conn.create_function("ulw_series", 2, sql_effective_series, deterministic=True)
    conn.create_function("ulw_composite_score", 2, sql_composite_score, deterministic=True)


def _ensure_schema_once(conn: sqlite3.Connection, path: str, existed: bool) -> None:
    identity = _file_identity(path)
    if existed and identity is not None and _schema_ready.get(path) == identity:
        return
    with _schema_lock:
        identity = _file_identity(path)
        if existed and identity is not None and _schema_ready.get(path) == identity:
            return
        ensure_schema(conn)
        refreshed = _file_identity(path)
        if refreshed is not None:
            _schema_ready[path] = refreshed


def reset_schema_cache() -> None:
    with _schema_lock:
        _schema_ready.clear()


def open_catalog_index() -> sqlite3.Connection:
    path = get_catalog_index_path()
    existed = os.path.exists(path)
    conn = sqlite3.connect(path)
    try:
        _configure_connection(conn)
        _ensure_schema_once(conn, path, existed)
    except Exception:
        conn.close()
        raise
    return conn


@contextmanager
def catalog_index_connection() -> Iterator[sqlite3.Connection]:
    conn = open_catalog_index()
    try:
        yield conn
    finally:
        conn.close()
