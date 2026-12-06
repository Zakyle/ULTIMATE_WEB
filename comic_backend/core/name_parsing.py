"""导入时清理作者名 / 标签名。

作者名：本子目录常见写法是 ``[社团 (作者)]``、``(C99) [社团 (作者)]``、``[作者]``。
  - 有方括号（[] / 【】 / ［］）时只取第一组方括号里的内容；
  - 剩下的内容里有圆括号（() / （））时，括号里的是别名，括号外的是名字；
  - 括号外为空（如 ``(作者)``）时把括号里的当名字，不设别名。
标签名：分类目录常用 ``1. 同人志``、``2. 商业志`` 排序，导入时去掉前面的序号。
"""
from __future__ import annotations

import re
from typing import Tuple

_SQUARE_GROUP = re.compile(r"[\[【［]\s*([^\]】］]*?)\s*[\]】］]")
_PAREN_GROUP = re.compile(r"[(（]\s*([^)）]*?)\s*[)）]")
_TAG_ORDER_PREFIX = re.compile(r"^\s*\d+\s*[.．](?!\d)\s*")
_SPACES = re.compile(r"\s+")


def _clean(text: str) -> str:
    return _SPACES.sub(" ", str(text or "")).strip()


def split_author_alias(raw: object) -> Tuple[str, str]:
    """``[クレスタ (呉マサヒロ)]`` -> ``("クレスタ", "呉マサヒロ")``；``[Vchan]`` -> ``("Vchan", "")``。"""
    text = _clean(raw)
    if not text:
        return "", ""

    square = _SQUARE_GROUP.search(text)
    if square and _clean(square.group(1)):
        text = _clean(square.group(1))

    aliases = [_clean(item) for item in _PAREN_GROUP.findall(text) if _clean(item)]
    name = _clean(_PAREN_GROUP.sub(" ", text))
    alias = "、".join(dict.fromkeys(aliases))
    if not name:
        return alias or text, ""
    return name, alias


def strip_tag_order_prefix(raw: object) -> str:
    """``1. 同人志`` -> ``同人志``；去掉后为空时保留原名（比如标签本身就叫 ``1.``）。"""
    text = _clean(raw)
    stripped = _clean(_TAG_ORDER_PREFIX.sub("", text, count=1))
    return stripped or text
