"""漫画的「版本标签」（汉化 / 无修正），显示在卡片封面左下角和详情页标题旁。

默认从标题里的括号标记识别，例如「[中国翻訳] [無修正]」「[xx漢化組]」。
「[DL版]」「[フルカラー]」不算版本标签，而是绑定成普通标签「DL版」「全彩」（见 title_marker_tag_names）。
用户在详情页手动改过后，记录里的 version_badges 是一个列表（可以为空列表 = 不显示），以手动设置为准；
version_badges 为 None 表示按标题自动识别。和视频的版本标签（video_name_badges）同一套规则。
"""
from __future__ import annotations

import re
from typing import Any, List, Optional

from application.comic_title_parts import (
    DL_MARKERS,
    FULL_COLOR_MARKERS,
    UNCENSORED_MARKERS,
    is_chinese_marker,
    title_markers,
)

CHINESE_BADGE = "汉化"
UNCENSORED_BADGE = "无修正"
DL_BADGE = "DL版"
FULL_COLOR_BADGE = "全彩"
COMIC_VERSION_BADGES = (CHINESE_BADGE, UNCENSORED_BADGE)
# 标题里识别出来、作为普通标签绑定的标记
COMIC_MARKER_TAGS = (DL_BADGE, FULL_COLOR_BADGE)


def _get(item: Any, key: str) -> Any:
    return item.get(key) if isinstance(item, dict) else getattr(item, key, None)


def normalize_comic_version_badges(value: Any) -> Optional[List[str]]:
    """手动设置的标签：None 保持 None（自动），其余只保留认识的标签并去重、按固定顺序排列。"""
    if value is None:
        return None
    if isinstance(value, str):
        value = [part for part in re.split(r"[,，\s]+", value) if part]
    if not isinstance(value, (list, tuple)):
        return None
    wanted = {str(item or "").strip() for item in value}
    return [badge for badge in COMIC_VERSION_BADGES if badge in wanted]


def _title_marker_kinds(title: Any) -> set:
    found = set()
    for marker in title_markers(title):
        lowered = marker.lower()
        if is_chinese_marker(marker):
            found.add(CHINESE_BADGE)
        if any(token.lower() in lowered for token in UNCENSORED_MARKERS):
            found.add(UNCENSORED_BADGE)
        if any(token in lowered for token in DL_MARKERS):
            found.add(DL_BADGE)
        if any(token.lower() in lowered for token in FULL_COLOR_MARKERS):
            found.add(FULL_COLOR_BADGE)
    return found


def auto_comic_badges(item: Any) -> List[str]:
    found = _title_marker_kinds(_get(item, "title"))
    return [badge for badge in COMIC_VERSION_BADGES if badge in found]


def title_marker_tag_names(title: Any) -> List[str]:
    """标题里的「[DL版]」「[フルカラー]」→ 要绑定的普通标签名「DL版」「全彩」。"""
    found = _title_marker_kinds(title)
    return [name for name in COMIC_MARKER_TAGS if name in found]


def comic_name_badges(item: Any) -> List[str]:
    """实际显示的标签：手动设置过就用手动的，否则按标题自动识别。"""
    manual = normalize_comic_version_badges(_get(item, "version_badges"))
    return manual if manual is not None else auto_comic_badges(item)
