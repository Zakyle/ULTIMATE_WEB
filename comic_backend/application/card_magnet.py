"""首页卡片用的「代表磁力」。

列表接口的卡片数据不带完整的 magnets（一部片子常有十几二十条，每条还带文件名 / 标签），
卡片上只需要一条可以直接复制 / 投递的：优先名字含 LTX 的，其次高清，再按体积从大到小。
排序规则与前端 useMagnetDownload.js 一致。
"""
from __future__ import annotations

import re
from typing import Any, Dict, Iterable, List, Optional
from urllib.parse import unquote_plus

_SIZE_PATTERN = re.compile(r"^\s*([\d.]+)\s*([BKMGT])", re.IGNORECASE)
_SIZE_UNITS = {"B": 1, "K": 1024, "M": 1024 ** 2, "G": 1024 ** 3, "T": 1024 ** 4}
_HD_TAG = re.compile(r"高清|^HD$", re.IGNORECASE)
_LINK_NAME = re.compile(r"[?&]dn=([^&]*)", re.IGNORECASE)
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


def _tags(item: Dict[str, Any]) -> List[str]:
    tags = item.get("tags")
    values = tags if isinstance(tags, (list, tuple)) else re.split(r"[,，、\s]+", str(tags or ""))
    return [str(tag or "").strip() for tag in values]


def has_subtitle(item: Any) -> bool:
    if not isinstance(item, dict):
        return False
    return _truthy(item.get("has_subtitle")) or any(_SUBTITLE_TAG.search(tag) for tag in _tags(item))


def is_hd(item: Any) -> bool:
    if not isinstance(item, dict):
        return False
    return _truthy(item.get("is_hd")) or any(_HD_TAG.search(tag) for tag in _tags(item))


def is_ltx(item: Any) -> bool:
    name = str(item.get("name") or "").strip() if isinstance(item, dict) else ""
    if not name:
        match = _LINK_NAME.search(_link(item))
        name = unquote_plus(match.group(1)) if match else ""
    return "ltx" in name.lower()


def build_card_magnet(magnets: Iterable[Any] | None) -> Optional[Dict[str, Any]]:
    candidates = [item for item in (magnets or []) if _link(item)]
    if not candidates:
        return None

    def rank(entry):
        index, item = entry
        return (-int(is_ltx(item)), -int(is_hd(item)), -size_bytes(_size_text(item)), index)

    _, best = min(enumerate(candidates), key=rank)
    return {
        "magnet": _link(best),
        "size_text": _size_text(best),
        "has_subtitle": has_subtitle(best),
        "is_hd": is_hd(best),
        "count": len(candidates),
        "any_subtitle": any(has_subtitle(item) for item in candidates),
    }
