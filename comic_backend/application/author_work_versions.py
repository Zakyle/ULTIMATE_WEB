"""作者订阅的作品列表：同一部作品有中文版就只显示中文版（全部），没有才留一个其他语言的版本。

没有中文版时的挑选顺序：日语（原版） > 英语 > 其他语言；同一语言有多个版本时留最新的完整版。
判断同一部：
  - 日文标题去掉展会、社团、原作、翻译标记后相同；
  - 没有日文标题的，用罗马字 / 英文标题去对，对得上不止一部时不合并。
卷号、前後編这类标记会保留，不同卷不会并到一起。
"""
from __future__ import annotations

import re
import unicodedata
from typing import Any, Dict, Iterable, List

LANGUAGE_RANK = {"zh": 0, "ja": 1, "en": 2, "other": 3}

# 不代表语言的标签
_NEUTRAL_TAGS = {"translated", "rewrite", "speechless", "textless narrative", "text cleaned", "japanese"}
_ZH_TITLE = re.compile(r"中国翻訳|中国語|中文|漢化|汉化|\bchinese\b", re.IGNORECASE)
_EN_TITLE = re.compile(r"英訳|英語|\benglish\b", re.IGNORECASE)
_LANGUAGE_WORDS = (
    "chinese|english|korean|spanish|french|german|russian|italian|portuguese|portuguese-br|polish|thai|"
    "vietnamese|indonesian|bahasa indonesia|japanese"
)
_OTHER_TITLE = re.compile(
    r"翻訳|\b(?:korean|spanish|french|german|russian|italian|portuguese|polish|thai|vietnamese|indonesian)\b",
    re.IGNORECASE,
)
_INCOMPLETE = re.compile(r"欠落|見本|incomplete|missing pages|\bsample\b", re.IGNORECASE)

# 括号里是卷号 / 前後編时要保留，否则不同卷会被当成同一部
_VOLUME = re.compile(
    r"\s*(?:第?\s*\d+\s*[巻卷話话章部編编]?|[前中後后上下][編编巻卷篇]?|完結[編篇]?|総集編|zenpen|ch[uū]+hen|k[oō]u?hen|"
    r"(?:part|vol|ch|chapter|act)\.?\s*\d+(?:\s*[-~]\s*\d+)?|\d+\s*[-~]\s*\d+)\s*",
    re.IGNORECASE,
)
# 「[Pixiv] 作者名」这类是某个时间点的合集，标题一样内容也不同，不合并
_SITE = re.compile(r"pixiv|fanbox|fantia|twitter|patreon", re.IGNORECASE)
_LEADING_GROUP = re.compile(r"^\s*(?:\(([^()]*(?:\([^()]*\)[^()]*)*)\)|[\[【{]([^\]】}]*)[\]】}])\s*")
_SQUARE_GROUP = re.compile(r"[\[【{]([^\]】}]*)[\]】}]")
_TRAILING_PAREN = re.compile(r"\(([^()]*(?:\([^()]*\)[^()]*)*)\)\s*$")
_TAIL_WORDS = re.compile(rf"(?:\s+(?:mtl|digital|decensored|uncensored|{_LANGUAGE_WORDS}))+\s*$", re.IGNORECASE)
_MIN_LATIN_KEY = 4


def _strip_decorations(text: str) -> str:
    rest = text
    while True:
        match = _LEADING_GROUP.match(rest)
        if not match or not rest[match.end():].strip():
            break
        content = match.group(1) or match.group(2) or ""
        if _SITE.search(content):
            return ""
        rest = rest[match.end():]
    rest = _SQUARE_GROUP.sub(lambda m: f" {m.group(1)} " if _VOLUME.fullmatch(m.group(1)) else " ", rest)
    while True:
        rest = _TAIL_WORDS.sub("", rest)
        match = _TRAILING_PAREN.search(rest)
        if not match or _VOLUME.fullmatch(match.group(1)) or not rest[:match.start()].strip():
            break
        rest = rest[:match.start()]
    return rest


def _compact(text: str) -> str:
    # 「1-3」和「13」不能变成一样，数字之间的符号留一个横线
    text = re.sub(r"(?<=\d)[\W_]+(?=\d)", "-", text.strip())
    return re.sub(r"[^\w-]|_|(?<!\d)-|-(?!\d)", "", text)


def title_keys(title: Any) -> List[str]:
    """标题的比对键；「罗马字标题 | 译名」返回两个，译名缺卷号时不用它。"""
    text = unicodedata.normalize("NFKC", str(title or "")).lower()
    if not text.strip():
        return []
    parts = [_compact(part) for part in _strip_decorations(text).split("|")]
    if not parts[0]:
        return []
    digits = re.findall(r"\d+", parts[0])
    return [parts[0]] + [part for part in parts[1:2] if part and re.findall(r"\d+", part) == digits]


def search_title(title: Any) -> str:
    """去掉括号装饰后的标题原文，拿去来源网站按标题找其他语言版本。"""
    text = unicodedata.normalize("NFKC", str(title or ""))
    return " ".join(_strip_decorations(text).split("|")[0].replace('"', " ").split())


def language_of(album: Dict[str, Any]) -> str:
    tags = {
        str(tag).split(":", 1)[1].strip().lower()
        for tag in album.get("raw_tags") or []
        if str(tag).lower().startswith("language:")
    }
    if "chinese" in tags:
        return "zh"
    if tags - _NEUTRAL_TAGS:
        return "en" if "english" in tags else "other"
    # 没打语言标签的看标题；都没写就是日文原版
    title = " ".join(str(album.get(key) or "") for key in ("title", "title_jp", "title_en"))
    if _ZH_TITLE.search(title):
        return "zh"
    if "japanese" in tags:
        return "ja"
    if _EN_TITLE.search(title):
        return "en"
    return "other" if _OTHER_TITLE.search(title) else "ja"


_LANGUAGE_NAMES = {
    "chinese": "中文", "japanese": "日语", "english": "英语", "korean": "韩语", "spanish": "西班牙语",
    "french": "法语", "german": "德语", "russian": "俄语", "italian": "意大利语", "portuguese": "葡萄牙语",
    "polish": "波兰语", "thai": "泰语", "vietnamese": "越南语", "indonesian": "印尼语",
}
_TITLE_LANGUAGES = (
    (_ZH_TITLE, "中文"), (_EN_TITLE, "英语"), (re.compile(r"韓国翻訳|\bkorean\b", re.I), "韩语"),
    (re.compile(r"スペイン翻訳|\bspanish\b", re.I), "西班牙语"), (re.compile(r"フランス翻訳|\bfrench\b", re.I), "法语"),
    (re.compile(r"ドイツ翻訳|\bgerman\b", re.I), "德语"), (re.compile(r"ロシア翻訳|\brussian\b", re.I), "俄语"),
    (re.compile(r"イタリア翻訳|\bitalian\b", re.I), "意大利语"), (re.compile(r"ポルトガル翻訳|\bportuguese\b", re.I), "葡萄牙语"),
    (re.compile(r"ポーランド翻訳|\bpolish\b", re.I), "波兰语"), (re.compile(r"タイ翻訳|\bthai\b", re.I), "泰语"),
    (re.compile(r"ベトナム翻訳|\bvietnamese\b", re.I), "越南语"), (re.compile(r"インドネシア翻訳|\bindonesian\b", re.I), "印尼语"),
    (re.compile(r"無字|\btextless\b", re.I), "无文字"), (_OTHER_TITLE, "其他语言"),
)


def language_name(album: Dict[str, Any]) -> str:
    """给人看的语言名。来源网站不提供语言标签、标题里也没写时返回空串，不猜。"""
    tags = {
        str(tag).split(":", 1)[1].strip().lower()
        for tag in album.get("raw_tags") or []
        if str(tag).lower().startswith("language:")
    }
    if "chinese" in tags:
        return "中文"
    for tag in sorted(tags - _NEUTRAL_TAGS):
        return _LANGUAGE_NAMES.get(tag, "其他语言")
    title = " ".join(str(album.get(key) or "") for key in ("title", "title_jp", "title_en"))
    if _ZH_TITLE.search(title):
        return "中文"
    if tags & {"speechless", "textless narrative"}:
        return "无文字"
    if "japanese" in tags:
        return "日语"
    for pattern, name in _TITLE_LANGUAGES:
        if pattern.search(title):
            return name
    # 有标签体系的网站，没标语言的就是日文原版
    return "日语" if album.get("raw_tags") else ""


def describe_version(album: Dict[str, Any]) -> Dict[str, Any]:
    """存进作品缓存的版本信息，翻到后面几页时还要拿来比对。"""
    if "title_jp" in album or "title_en" in album:
        native, latin = album.get("title_jp"), album.get("title_en")
    else:
        native, latin = album.get("title"), ""
    title = f"{album.get('title') or ''} {latin or ''}"
    return {
        "lang": language_of(album),
        "native": (title_keys(native) or [""])[0],
        "latin": [key for key in title_keys(latin) if len(key) >= _MIN_LATIN_KEY],
        "incomplete": bool(_INCOMPLETE.search(title)),
    }


def _group(works: List[Dict[str, Any]]) -> List[List[int]]:
    groups: List[List[int]] = []
    by_key: Dict[tuple, int] = {}
    by_latin: Dict[tuple, set] = {}
    pending: List[int] = []

    def add(index: int, group: int) -> None:
        groups[group].append(index)
        work = works[index]
        by_key.setdefault((work.get("platform"), "id", str(work.get("id"))), group)
        for key in (work.get("version") or {}).get("latin") or []:
            by_latin.setdefault((work.get("platform"), key), set()).add(group)

    def new_group() -> int:
        groups.append([])
        return len(groups) - 1

    for index, work in enumerate(works):
        platform = work.get("platform")
        native = (work.get("version") or {}).get("native")
        same_id = by_key.get((platform, "id", str(work.get("id"))))
        if same_id is not None:
            add(index, same_id)
        elif native:
            group = by_key.get((platform, "native", native))
            if group is None:
                group = by_key[(platform, "native", native)] = new_group()
            add(index, group)
        else:
            pending.append(index)

    for index in pending:
        work = works[index]
        platform = work.get("platform")
        same_id = by_key.get((platform, "id", str(work.get("id"))))
        matches = {same_id} if same_id is not None else set()
        if not matches:
            for key in (work.get("version") or {}).get("latin") or []:
                matches |= by_latin.get((platform, key), set())
        add(index, matches.pop() if len(matches) == 1 else new_group())
    return groups


def merge_versions(
    current: List[Dict[str, Any]],
    incoming: List[Dict[str, Any]],
    lookup: Iterable[Dict[str, Any]] = (),
) -> List[Dict[str, Any]]:
    """把 incoming 并进 current。已经显示的作品位置不动（翻页不会错位），换成更合适的版本时原地替换。

    lookup 是额外搜来的版本，只给列表里已有的作品换版本或补上其他中文版，不会多出别的作品。
    """
    works = [work for work in [*current, *incoming] if isinstance(work, dict)]
    kept = len([work for work in current if isinstance(work, dict)])
    listed = len(works)
    works.extend(lookup)
    chosen: List[tuple] = []
    for members in _group(works):
        if min(members) >= listed:
            continue

        def preference(index: int) -> tuple:
            version = works[index].get("version") or {}
            return LANGUAGE_RANK.get(version.get("lang"), 1), bool(version.get("incomplete")), index

        chinese: Dict[str, int] = {}
        for index in members:
            if (works[index].get("version") or {}).get("lang") == "zh":
                chinese.setdefault(str(works[index].get("id")), index)
        selected = sorted(chinese.values()) or [min(members, key=preference)]

        versions = [works[i].get("version") or {} for i in members]
        native = next((v["native"] for v in versions if v.get("native")), "")
        latin = list(dict.fromkeys(key for v in versions for key in v.get("latin") or []))

        anchor = min(members)
        for order, index in enumerate(selected):
            position = index
            if index >= listed:
                # 额外搜来的，放在同一部作品旁边
                position = selected[0] if selected[0] < listed else anchor
            if order == 0 and anchor < kept:
                position = anchor
            work = works[index]
            if work.get("version"):
                # 留下的版本没有日文标题时，用被合并的版本补上，后面几页才对得上
                work = {**work, "version": {**work["version"], "native": work["version"].get("native") or native, "latin": latin}}
            chosen.append(((position, index), work))
    return [work for _position, work in sorted(chosen, key=lambda item: item[0])]
