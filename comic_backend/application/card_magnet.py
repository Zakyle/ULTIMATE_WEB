"""首页卡片用的「代表磁力」。

列表接口的卡片数据不带完整的 magnets（一部片子常有十几二十条，每条还带文件名 / 标签），
卡片上只需要一条可以直接复制 / 投递的：优先中文字幕，其次高清，再按体积从大到小。
"""
from __future__ import annotations

import re
from typing import Any, Dict, Iterable, Optional

_SIZE_PATTERN = re.compile(r"^\s*([\d.]+)\s*([BKMGT])", re.IGNORECASE)
_SIZE_UNITS = {"B": 1, "K": 1024, "M": 1024 ** 2, "G": 1024 ** 3, "T": 1024 ** 4}
_SUBTITLE_TAG = re.compile(r"字幕|中字|subtitle", re.IGNORECASE)


def _truthy(value: Any) -> bool:
    if isinstance(value, str):
        return value.strip().lower() in {"true", "1", "yes"}
    return bool(value)


def _link(item: Any) -> str:
    if isinstance(item, str):
        return item.strip()
    if isinstance(item, dict):
        return str(item.get("magnet") or item.get("url") or item.get("link") or "").strip()
    return ""


def _size_text(item: Any) -> str:
    if isinstance(item, dict):
        return str(item.get("size_text") or item.get("size") or "").strip()
    return ""


def size_bytes(text: Any) -> float:
    match = _SIZE_PATTERN.match(str(text or ""))
    if not match:
        return 0.0
    try:
        return float(match.group(1)) * _SIZE_UNITS[match.group(2).upper()]
    except ValueError:
        return 0.0


def has_subtitle(item: Any) -> bool:
    if not isinstance(item, dict):
        return False
    if _truthy(item.get("has_subtitle")):
        return True
    tags = item.get("tags")
    text = " ".join(str(tag) for tag in tags) if isinstance(tags, (list, tuple)) else str(tags or "")
    return bool(_SUBTITLE_TAG.search(text))


def build_card_magnet(magnets: Iterable[Any] | None) -> Optional[Dict[str, Any]]:
    candidates = [item for item in (magnets or []) if _link(item)]
    if not candidates:
        return None

    def rank(entry):
        index, item = entry
        is_hd = isinstance(item, dict) and _truthy(item.get("is_hd"))
        return (-int(has_subtitle(item)), -int(is_hd), -size_bytes(_size_text(item)), index)

    _, best = min(enumerate(candidates), key=rank)
    return {
        "magnet": _link(best),
        "size_text": _size_text(best),
        "has_subtitle": has_subtitle(best),
        "is_hd": isinstance(best, dict) and _truthy(best.get("is_hd")),
        "count": len(candidates),
        "any_subtitle": any(has_subtitle(item) for item in candidates),
    }
