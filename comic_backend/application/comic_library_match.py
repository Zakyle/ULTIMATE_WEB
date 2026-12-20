"""认出来源网站上的漫画作品，本地库里是不是已经有了（不管是哪个语言版本）。

本地文件夹导入的漫画没有网站编号，所以除了编号还要靠：
  - 补全信息时记下的来源页地址；
  - 去掉展会、社团、翻译标记之后的标题。标题太短容易重名，这时还要求作者也对得上。
"""
from __future__ import annotations

import re
from functools import lru_cache
from typing import Any, Dict, Iterable, List, Tuple

from application.author_work_versions import title_keys
from application.comic_title_parts import normalize_for_match, parse_comic_title

# 标题比对键达到这个长度，才可以不看作者
_UNIQUE_TITLE_LENGTH = 8
_GALLERY_URL = re.compile(r"(?:e-|ex)hentai\.org/g/(\d+)/", re.IGNORECASE)
# 卷号之类的差别；补全信息时按标题找，有可能找成了同系列的另一卷
_VOLUME_HINT = re.compile(r"[\d編编前後后続续番外総总]")
_GALLERY_ID = re.compile(r"(?:EH)?(\d+)_[0-9a-f]{10}", re.IGNORECASE)


@lru_cache(maxsize=20000)
def _title_info(title: str) -> Tuple[Tuple[str, ...], Tuple[str, ...]]:
    """(标题比对键, 标题方括号里写的社团和作者)"""
    parts = parse_comic_title(title)
    people = tuple(filter(None, (normalize_for_match(parts[key]) for key in ("circle", "artist"))))
    return tuple(title_keys(title)), people


def _keys(titles: Iterable[Any], people: Iterable[Any], galleries: Iterable[str]) -> List[str]:
    names = {normalize_for_match(name) for name in people}
    title_set: Dict[str, None] = {}
    for title in titles:
        keys, title_people = _title_info(str(title or ""))
        title_set.update(dict.fromkeys(keys))
        names.update(title_people)
    result = [f"gallery:{gallery}" for gallery in galleries if gallery]
    for key in title_set:
        if len(key) >= _UNIQUE_TITLE_LENGTH:
            result.append(f"title:{key}")
        result.extend(f"title:{key}|{name}" for name in sorted(names) if name)
    return result


def _same_volume(title: str, filled_title: str) -> bool:
    """补全信息填进来的标题和本地标题是不是同一卷。"""
    own, filled = title_keys(title)[:1], title_keys(filled_title)[:1]
    if not own or not filled or own == filled:
        return True
    if re.findall(r"\d+", own[0]) != re.findall(r"\d+", filled[0]):
        return False
    shorter, longer = sorted((own[0], filled[0]), key=len)
    return shorter not in longer or not _VOLUME_HINT.search(longer.replace(shorter, "", 1))


def _gallery_of_id(content_id: Any) -> str:
    match = _GALLERY_ID.fullmatch(str(content_id or "").strip())
    return match.group(1) if match else ""


def local_comic_keys(comic: Any) -> List[str]:
    """本地库里一本漫画的比对键。"""
    title, title_jp = str(getattr(comic, "title", "") or ""), str(getattr(comic, "title_jp", "") or "")
    match = _GALLERY_URL.search(str(getattr(comic, "source_page_url", "") or ""))
    if not _same_volume(title, title_jp):
        title_jp, match = "", None
    return _keys(
        (title, title_jp),
        (getattr(comic, "author", ""), getattr(comic, "author_alias", "")),
        (match.group(1) if match else "", _gallery_of_id(getattr(comic, "id", ""))),
    )


def remote_work_keys(work: Dict[str, Any]) -> List[str]:
    """订阅作品 / 预览库漫画的比对键。"""
    keys = _keys(
        (work.get("title"), work.get("title_jp")),
        (work.get("author"),),
        (_gallery_of_id(work.get("id")),),
    )
    # 显示的版本没有日文标题时，用合并掉的其他语言版本的
    native = str((work.get("version") or {}).get("native") or "")
    if len(native) >= _UNIQUE_TITLE_LENGTH:
        keys.append(f"title:{native}")
    return keys


def build_local_index(comics: Iterable[Any]) -> Dict[str, str]:
    """比对键 -> 本地漫画编号；回收站里的不算。"""
    index: Dict[str, str] = {}
    for comic in comics or []:
        comic_id = str(getattr(comic, "id", "") or "").strip()
        if not comic_id or getattr(comic, "is_deleted", False):
            continue
        for key in (f"id:{comic_id}", *local_comic_keys(comic)):
            index.setdefault(key, comic_id)
    return index


def find_local_comic(index: Dict[str, str], item: Dict[str, Any]) -> str:
    for key in (f"id:{item.get('id')}", *remote_work_keys(item)):
        if key in index:
            return index[key]
    return ""
