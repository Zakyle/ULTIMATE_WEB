"""漫画「已读 / 在读 / 未读」，前端 utils/helpers.js 的 comicReadingStatus 是同一套规则。

read_mark 记着状态时以它为准：
- read：在阅读器里确认读完，或手动标记。之后进度不再变，手动改成在读 / 未读才解开
- reading：翻过页，或手动标记。读到最后一页也还是在读，要确认了才算已读
- unread：手动标记，进度回到第 1 页

没有 read_mark 的是加这个字段以前读的，按页数推算：
- 已读：翻到最后一页；超过 10 页的读到 95% 也算。只有 1 页的在阅读器里停留过就算
- 在读：翻过第 1 页但还没读完
- 未读：还在第 1 页
"""
from __future__ import annotations

from typing import Any

READ = "read"
READING = "reading"
UNREAD = "unread"

READ_MARKS = (UNREAD, READING, READ)

NEAR_END_RATIO = 0.95
NEAR_END_MIN_PAGES = 10


def _int(value: Any, default: int = 0) -> int:
    try:
        return int(float(value))
    except (TypeError, ValueError):
        return default


def _get(item: Any, *keys: str) -> Any:
    for key in keys:
        value = item.get(key) if isinstance(item, dict) else getattr(item, key, None)
        if value is not None:
            return value
    return None


def normalize_read_mark(value: Any) -> str:
    text = str(value or "").strip().lower()
    return text if text in READ_MARKS else ""


def comic_reading_status(item: Any) -> str:
    mark = normalize_read_mark(_get(item, "read_mark"))
    if mark:
        return mark
    current = max(1, _int(_get(item, "current_page", "current_unit"), 1))
    total = max(0, _int(_get(item, "total_page", "total_units"), 0))
    read_seconds = max(0, _int(_get(item, "read_seconds"), 0))
    if total <= 1:
        return READ if total == 1 and read_seconds > 0 else UNREAD
    if current >= total or (total > NEAR_END_MIN_PAGES and current >= total * NEAR_END_RATIO):
        return READ
    return READING if current > 1 else UNREAD


def is_comic_finished(item: Any) -> bool:
    return comic_reading_status(item) == READ


def is_comic_unread(item: Any) -> bool:
    return comic_reading_status(item) == UNREAD


def record_page(item: Any, page: int) -> bool:
    """阅读器翻到了第 page 页（页码已经检查过）。已读的进度锁住，返回 False。item 是漫画实体。"""
    if is_comic_finished(item):
        return False
    item.current_page = page
    if page > 1:
        item.read_mark = READING
    return True


def record_reading(item: Any) -> None:
    """在阅读器里停留过。只有 1 页的漫画没有翻页，从这里开始算在读，读完同样要确认。"""
    if _int(_get(item, "total_page"), 0) == 1 and not is_comic_finished(item):
        item.read_mark = READING


def set_reading_status(item: Any, status: str) -> None:
    """确认读完 / 手动改状态。"""
    item.read_mark = status
    if status == READ:
        item.current_page = max(1, _int(_get(item, "total_page"), 1))
    elif status == UNREAD:
        item.current_page = 1
