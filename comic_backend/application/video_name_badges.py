"""视频的「版本标签」（LTX去码 / 普通去码 / 无码），显示在卡片封面左下角和详情页番号旁。

默认从本地视频的原始文件名里识别，文件名形如「[AI去码&LTX] ABC-123 标题.mp4」「[无码] ABC-123.mp4」：
- 方括号里有「去码」且有「LTX」 → LTX去码；只有「去码」没有 LTX → 普通去码；单独的 [LTX] 也算 LTX去码
- 方括号里正好是「无码」 → 无码
只看方括号里的标记，标题正文里的字样不算。用原始文件名而不是标题：标题会被远端信息覆盖。

用户在详情页手动改过后，记录里的 version_badges 是一个列表（可以为空列表 = 不显示），
以手动设置为准；version_badges 为 None 表示按文件名自动识别。
"""
from __future__ import annotations

import os
import re
from typing import Any, List, Optional

LTX_BADGE = "LTX去码"
PLAIN_DECENSOR_BADGE = "普通去码"
UNCENSORED_BADGE = "无码"
VERSION_BADGES = (LTX_BADGE, PLAIN_DECENSOR_BADGE, UNCENSORED_BADGE)

_BRACKET = re.compile(r"[\[【]([^\]】]{1,40})[\]】]")
_LTX = re.compile(r"LTX", re.IGNORECASE)
_DECENSOR = re.compile(r"去码|去碼")
_UNCENSORED = re.compile(r"^\s*(无码|無碼)\s*$")


def _get(item: Any, key: str) -> Any:
    return item.get(key) if isinstance(item, dict) else getattr(item, key, None)


def _source_name(item: Any) -> str:
    name = str(_get(item, "local_source_filename") or "")
    if not name:
        path = str(_get(item, "local_source_path") or "")
        name = os.path.basename(path.replace("\\", "/")) if path else ""
    return name


def normalize_version_badges(value: Any) -> Optional[List[str]]:
    """手动设置的标签：None 保持 None（自动），其余只保留认识的标签并去重、按固定顺序排列。"""
    if value is None:
        return None
    if isinstance(value, str):
        value = [part for part in re.split(r"[,，\s]+", value) if part]
    if not isinstance(value, (list, tuple)):
        return None
    wanted = {str(item or "").strip() for item in value}
    return [badge for badge in VERSION_BADGES if badge in wanted]


def auto_name_badges(item: Any) -> List[str]:
    badges: List[str] = []
    for tag in _BRACKET.findall(_source_name(item)):
        if _UNCENSORED.match(tag):
            badge = UNCENSORED_BADGE
        elif _LTX.search(tag):
            badge = LTX_BADGE
        elif _DECENSOR.search(tag):
            badge = PLAIN_DECENSOR_BADGE
        else:
            continue
        if badge not in badges:
            badges.append(badge)
    return [badge for badge in VERSION_BADGES if badge in badges]


def video_name_badges(item: Any) -> List[str]:
    """实际显示的标签：手动设置过就用手动的，否则按文件名自动识别。"""
    manual = normalize_version_badges(_get(item, "version_badges"))
    return manual if manual is not None else auto_name_badges(item)
