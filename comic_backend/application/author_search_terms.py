"""作者订阅去来源网站搜索时，到底用哪些词。

- 填了搜索用名：只用填的（可以多个，分号隔开）。
- 没填：作者名 + 本地库里记的作者别名（本子常见「[社团 (作者)]」，社团是作者名、作者是别名）。
- 日文名命中后，再从结果的标签里认出对应的罗马字标签（artist:"yac$"），用标签补搜一遍。
"""
from __future__ import annotations

import re
from collections import Counter
from typing import Any, Dict, Iterable, List
from urllib.parse import unquote_plus

SEPARATOR = "; "
MAX_ALIASES = 3

_TAG_LINK = re.compile(r"https?://[^\s/]+/tag/([a-z]+):([^\s)\]?#;；]+)", re.IGNORECASE)
_MARKDOWN_LINK = re.compile(r"\[[^\]]*\]\(\s*(https?://[^\s)]+)\s*\)")
_SPLIT = re.compile(r"[;；\r\n]+")
# 合集里的「よろず」之类不是某个作者
_NOT_A_PERSON = {"よろず", "various", "アンソロジー", "anthology", "unknown", "未知", "未知作者", "不明"}


def tag_query(namespace: str, name: str) -> str:
    return f'{namespace.strip().lower()}:"{name.strip()}$"'


def split_terms(text: Any) -> List[str]:
    """拆成去重后的搜索词；标签链接（含 Markdown 写法）换成标签搜索语法。"""
    raw = _MARKDOWN_LINK.sub(r" \1 ", str(text or ""))
    raw = _TAG_LINK.sub(lambda m: tag_query(m.group(1), unquote_plus(m.group(2)).rstrip("/")), raw)
    return dedupe(_SPLIT.split(raw))


def dedupe(terms: Iterable[str]) -> List[str]:
    result: Dict[str, str] = {}
    for term in terms:
        cleaned = " ".join(str(term or "").split())
        if cleaned:
            result.setdefault(cleaned.lower(), cleaned)
    return list(result.values())


def normalize_search_name(text: Any) -> str:
    return SEPARATOR.join(split_terms(text))


def collect_aliases(items: Iterable[Any]) -> Dict[str, List[str]]:
    """作者名 -> 库里记的别名，用得多的在前，最多 MAX_ALIASES 个。"""
    counters: Dict[str, Counter] = {}
    for item in items:
        author = str(getattr(item, "author", "") or "").strip()
        alias = str(getattr(item, "author_alias", "") or "").strip()
        if not author or not alias or getattr(item, "is_deleted", False):
            continue
        for part in re.split(r"[、,，]", alias):
            part = part.strip()
            # 一个字的名字会搜出一堆不相干的
            if len(part) > 1 and part.lower() not in _NOT_A_PERSON and part.lower() != author.lower():
                counters.setdefault(author, Counter())[part] += 1
    return {author: [name for name, _ in counter.most_common(MAX_ALIASES)] for author, counter in counters.items()}


def discover_tag(term: str, albums: Iterable[Dict[str, Any]]) -> str:
    """在「标题里的作者 / 社团就是 term」的结果中找唯一对应的罗马字标签；拿不准就返回空串。"""
    if ":" in term:
        return ""
    wanted = term.strip().lower()
    votes: Counter = Counter()
    for album in albums or []:
        if not isinstance(album, dict):
            continue
        for field, namespace in (("artist", "artist"), ("circle", "group")):
            if str(album.get(field) or "").strip().lower() != wanted:
                continue
            names = {
                str(tag).split(":", 1)[1].strip()
                for tag in album.get("raw_tags") or []
                if str(tag).lower().startswith(f"{namespace}:")
            }
            # 合著的本子分不清哪个标签是谁
            if len(names) == 1:
                votes[tag_query(namespace, names.pop())] += 1
    ranked = votes.most_common(2)
    if not ranked or (len(ranked) > 1 and ranked[0][1] == ranked[1][1]):
        return ""
    return ranked[0][0]


def merge_albums(batches: List[List[Dict[str, Any]]]) -> List[Dict[str, Any]]:
    """多个词的结果合并去重，新的在前（更新检查靠「排在上次最新之前」判断新作品）。"""
    if len(batches) == 1:
        return list(batches[0])
    merged: Dict[str, Dict[str, Any]] = {}
    for index in range(max((len(batch) for batch in batches), default=0)):
        for batch in batches:
            if index < len(batch):
                merged.setdefault(str(batch[index].get("album_id", "")), batch[index])
    albums = list(merged.values())
    if albums and all(album.get("date") for album in albums):
        albums.sort(key=lambda album: (str(album["date"]), int(album.get("gid") or 0)), reverse=True)
    return albums
