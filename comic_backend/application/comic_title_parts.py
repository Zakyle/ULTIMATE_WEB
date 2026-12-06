"""同人志 / 漫画标题拆分：「(展会) [社团 (作者)] 标题 (原作) [中国翻訳] [無修正]」。

本地导入的漫画标题大多是 E-Hentai 的命名格式，拆开后可以：
- 取「原作」当系列（详情页「系列」行、按系列筛选）
- 取方括号标记识别版本标签（汉化 / 无修正 / DL版 / 全彩）
- 用「核心标题」去远端搜索，比整串标题更容易搜到
- 和远端结果比对作者、语言，挑出最像的那一本
"""
from __future__ import annotations

import re
import unicodedata
from typing import Any, Dict, List, Tuple

_OPEN_CLOSE = {"[": "]", "(": ")", "【": "】", "（": "）", "{": "}"}
# 本地导入时常见的「1-」「02_」之类序号前缀
_INDEX_PREFIX = re.compile(r"^\s*\d{1,3}\s*[-_.、]\s*(?=\S)")

CHINESE_MARKERS = ("中国翻訳", "中國翻譯", "中国翻译", "中國翻訳", "汉化", "漢化", "中文", "chinese")
UNCENSORED_MARKERS = ("無修正", "无修正", "無碼", "无码", "decensored", "uncensored")
DL_MARKERS = ("dl版",)
FULL_COLOR_MARKERS = ("フルカラー", "全彩", "full color", "colorized")


def _strip_leading_group(text: str, opener: str) -> Tuple[str, str]:
    text = text.lstrip()
    closer = _OPEN_CLOSE[opener]
    if not text.startswith(opener):
        return "", text
    depth = 0
    for index, char in enumerate(text):
        if char == opener:
            depth += 1
        elif char == closer:
            depth -= 1
            if depth == 0:
                return text[1:index].strip(), text[index + 1:]
    return "", text


def _strip_trailing_group(text: str) -> Tuple[str, str, str]:
    stripped = text.rstrip()
    if not stripped:
        return "", "", text
    closer = stripped[-1]
    openers = [opener for opener, close in _OPEN_CLOSE.items() if close == closer]
    if not openers:
        return "", "", text
    opener = openers[0]
    depth = 0
    for index in range(len(stripped) - 1, -1, -1):
        char = stripped[index]
        if char == closer:
            depth += 1
        elif char == opener:
            depth -= 1
            if depth == 0:
                return opener, stripped[index + 1:-1].strip(), stripped[:index]
    return "", "", text


def parse_comic_title(title: Any) -> Dict[str, Any]:
    """拆标题；拆不出的部分为空串 / 空列表。title 字段是去掉前后缀后的核心标题。"""
    text = re.sub(r"\s+", " ", str(title or "")).strip()
    text = _INDEX_PREFIX.sub("", text)
    result: Dict[str, Any] = {"event": "", "circle": "", "artist": "", "title": text, "parody": "", "markers": []}
    if not text:
        return result

    rest = text
    if rest.startswith(("(", "（")):
        event, after = _strip_leading_group(rest, rest[0])
        if event and after.lstrip().startswith(("[", "【")):
            result["event"] = event
            rest = after
    if rest.lstrip().startswith(("[", "【")):
        group, after = _strip_leading_group(rest, rest.lstrip()[0])
        if group and after.strip():
            inner = re.match(r"^(.*?)\s*[(（]([^()（）]+)[)）]\s*$", group)
            if inner and inner.group(1).strip():
                result["circle"] = inner.group(1).strip()
                result["artist"] = inner.group(2).strip()
            else:
                result["artist"] = group
            rest = after

    markers: List[str] = []
    parody = ""
    while True:
        kind, content, remaining = _strip_trailing_group(rest)
        if not kind or not remaining.strip():
            break
        if kind in ("[", "【", "{"):
            markers.insert(0, content)
            rest = remaining
            continue
        if kind in ("(", "（") and not parody:
            parody = content
            rest = remaining
            continue
        break
    result["parody"] = parody
    result["markers"] = [marker for marker in markers if marker]
    result["title"] = rest.strip() or text
    return result


def title_markers(title: Any) -> List[str]:
    """标题里所有方括号 / 圆括号标记（不只结尾的），用于识别版本标签。"""
    text = str(title or "")
    return [match.strip() for match in re.findall(r"[\[【(（{]([^\]】)）}]{1,60})[\]】)）}]", text) if match.strip()]


def normalize_for_match(text: Any) -> str:
    """比对用：全角半角统一、去空白和标点、转小写。"""
    value = unicodedata.normalize("NFKC", str(text or "")).lower()
    return re.sub(r"[\s\W_]+", "", value)


def is_chinese_marker(marker: str) -> bool:
    lowered = str(marker or "").lower()
    return any(token.lower() in lowered for token in CHINESE_MARKERS)


def search_keyword(title: Any) -> str:
    """远端搜索用的关键词：优先核心标题，太短时带上作者。"""
    parts = parse_comic_title(title)
    core = parts["title"].strip()
    if len(normalize_for_match(core)) >= 4:
        return core
    return " ".join(part for part in (parts["artist"], core) if part).strip() or str(title or "").strip()
