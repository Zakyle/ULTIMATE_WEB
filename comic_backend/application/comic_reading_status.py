"""漫画「已读 / 在读 / 未读」，前端 utils/helpers.js 的 comicReadingStatus 是同一套规则。

- 已读：翻到最后一页；超过 10 页的读到 95% 也算（最后几页常是后记 / 广告）。
  只有 1 页的漫画看不出翻页，在阅读器里停留过（read_seconds > 0）就算已读
- 在读：翻过第 1 页但还没读完
- 未读：还在第 1 页（打开过但没往后翻也算未读，「标记为未读」就是把进度设回第 1 页）
"""
from __future__ import annotations

from typing import Any

READ = "read"
READING = "reading"
UNREAD = "unread"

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


def comic_reading_status(item: Any) -> str:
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
