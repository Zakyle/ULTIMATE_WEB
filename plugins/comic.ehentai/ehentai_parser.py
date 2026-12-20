"""E-Hentai 搜索页 / gdata 接口结果的解析，以及同人志标题拆分。

不依赖网络，方便单测。数据来源：
- 搜索页 https://e-hentai.org/?f_search=..   只从里面取画廊链接 /g/{gid}/{token}/ 和「下一页」游标
- 官方 JSON 接口 https://api.e-hentai.org/api.php  method=gdata  拿标题、日文标题、分类、评分、页数、带命名空间的标签
"""
from __future__ import annotations

import html as html_lib
import re
from datetime import datetime, timezone
from typing import Any, Dict, List, Optional, Tuple

HOST_ID_PREFIX = "EH"
PLATFORM = "EH"

# 镜像站的域名不固定，页面里还常用不带域名的相对链接
_GALLERY_LINK = re.compile(r"(?:https?://[^\s/\"'<>]+|(?<=[\"']))/g/(\d+)/([0-9a-f]{10})/?")
_GALLERY_ID = re.compile(r"^\s*(\d+)[_/\-]([0-9a-f]{10})\s*$")
_NEXT_LINK = re.compile(r'<a[^>]*id="[ud]next"[^>]*href="([^"]+)"')
_NEXT_CURSOR = re.compile(r"[?&](?:amp;)?next=([\d-]+)")

# E-Hentai 分类 → 本地常用的中文分类标签（和用户已有的「同人志 / 商业志 / 同人CG / 画集」对齐）
CATEGORY_TAGS = {
    "doujinshi": "同人志",
    "manga": "商业志",
    "artist cg": "画集",
    "game cg": "同人CG",
    "image set": "图集",
    "western": "欧美",
    "non-h": "Non-H",
    "cosplay": "Cosplay",
    "asian porn": "写真",
    "misc": "其他",
}

# 语言标签：日语是默认语言不打标签；翻译 / 改写之类的辅助标记也不打
LANGUAGE_TAGS = {
    "chinese": "中文",
    "english": "英文",
    "korean": "韩语",
}

# 导入「内容标签」时保留的命名空间（作者 / 社团 / 原作 / 角色已经单独成字段，不再重复成标签）
CONTENT_TAG_NAMESPACES = ("female", "male", "mixed", "other", "")


def parse_gallery_id(value: Any) -> Optional[Tuple[int, str]]:
    """接受「gid_token」「gid/token」或画廊链接，返回 (gid, token)。"""
    text = str(value or "").strip()
    if not text:
        return None
    match = _GALLERY_LINK.search(text)
    if match:
        return int(match.group(1)), match.group(2)
    if text.upper().startswith(HOST_ID_PREFIX):
        text = text[len(HOST_ID_PREFIX):]
    match = _GALLERY_ID.match(text)
    if match:
        return int(match.group(1)), match.group(2)
    return None


def album_id_of(gid: Any, token: Any) -> str:
    return f"{int(gid)}_{str(token)}"


def is_search_page(html: str) -> bool:
    """是不是 E-Hentai 的搜索页。镜像站不给访问时可能返回别的页面，不能当成「没有结果」。"""
    return 'name="f_search"' in str(html or "") or is_no_hits_page(html)


def is_no_hits_page(html: str) -> bool:
    return "No hits found" in str(html or "")


def parse_search_page(html: str) -> Dict[str, Any]:
    """搜索页：按出现顺序去重的 (gid, token) 列表 + 下一页游标（没有下一页时为空串）。"""
    text = str(html or "")
    galleries: List[Tuple[int, str]] = []
    seen = set()
    if not is_no_hits_page(text):
        for match in _GALLERY_LINK.finditer(text):
            key = (int(match.group(1)), match.group(2))
            if key not in seen:
                seen.add(key)
                galleries.append(key)
    next_cursor = ""
    link = _NEXT_LINK.search(text)
    if link:
        cursor = _NEXT_CURSOR.search(html_lib.unescape(link.group(1)))
        if cursor:
            next_cursor = cursor.group(1)
    total_match = re.search(r"Found (?:about )?([\d,]+) results?", text)
    total = int(total_match.group(1).replace(",", "")) if total_match else len(galleries)
    return {"galleries": galleries, "next_cursor": next_cursor, "total": total}


# ---------- 同人志标题 ----------

_OPEN_CLOSE = {"[": "]", "(": ")", "【": "】", "（": "）", "{": "}"}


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
    """从结尾剥掉一组括号：返回 (括号类型, 内容, 剩余)；结尾不是括号时类型为空串。"""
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


def parse_doujin_title(title: Any) -> Dict[str, Any]:
    """拆「(展会) [社团 (作者)] 标题 (原作) [中国翻訳] [無修正]」。拆不出的部分为空。"""
    text = re.sub(r"\s+", " ", str(title or "")).strip()
    result = {"event": "", "circle": "", "artist": "", "title": text, "parody": "", "markers": []}
    if not text:
        return result

    rest = text
    if rest.startswith(("(", "（")):
        event, after = _strip_leading_group(rest, rest[0])
        if event and after.lstrip().startswith(("[", "【")):
            result["event"] = event
            rest = after
    if rest.lstrip().startswith(("[", "【")):
        opener = rest.lstrip()[0]
        group, after = _strip_leading_group(rest, opener)
        if group:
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


# ---------- gdata ----------

def _tag_groups(raw_tags: List[str]) -> Dict[str, List[str]]:
    groups: Dict[str, List[str]] = {}
    for raw in raw_tags or []:
        text = str(raw or "").strip()
        if not text:
            continue
        namespace, _, name = text.partition(":") if ":" in text else ("", "", text)
        groups.setdefault(namespace.strip().lower(), []).append(name.strip())
    return groups


def _posted_date(value: Any) -> str:
    try:
        return datetime.fromtimestamp(int(value), tz=timezone.utc).strftime("%Y-%m-%d")
    except Exception:
        return ""


def _as_float(value: Any) -> Optional[float]:
    try:
        number = float(value)
    except Exception:
        return None
    return round(number, 2) if 0 < number <= 5 else None


def _as_int(value: Any) -> int:
    try:
        return max(0, int(value))
    except Exception:
        return 0


def _title_case(name: str) -> str:
    return " ".join(part[:1].upper() + part[1:] for part in str(name or "").split(" "))


def normalize_gallery(meta: Dict[str, Any], site_base: str, *, import_content_tags: bool = False) -> Optional[Dict[str, Any]]:
    """gdata 返回的一条 gmetadata → 宿主认识的 album 字典；出错的条目返回 None。"""
    if not isinstance(meta, dict) or meta.get("error") or not meta.get("gid") or not meta.get("token"):
        return None
    gid, token = int(meta["gid"]), str(meta["token"])
    title_en = html_lib.unescape(str(meta.get("title") or "")).strip()
    title_jp = html_lib.unescape(str(meta.get("title_jpn") or "")).strip()
    display_title = title_jp or title_en
    parts = parse_doujin_title(display_title)
    raw_tags = [str(tag) for tag in (meta.get("tags") or []) if str(tag or "").strip()]
    groups = _tag_groups(raw_tags)

    artist = parts["artist"] or _title_case((groups.get("artist") or [""])[0])
    circle = parts["circle"] or _title_case((groups.get("group") or [""])[0])
    parody_tags = [name for name in groups.get("parody") or [] if name != "original"]
    series = parts["parody"] or _title_case(parody_tags[0] if parody_tags else "")

    tags: List[str] = []
    category = CATEGORY_TAGS.get(str(meta.get("category") or "").strip().lower(), "")
    if category:
        tags.append(category)
    languages = [LANGUAGE_TAGS[name] for name in groups.get("language") or [] if name in LANGUAGE_TAGS]
    tags.extend(languages)
    if import_content_tags:
        for namespace in CONTENT_TAG_NAMESPACES:
            tags.extend(groups.get(namespace) or [])
    deduped: List[str] = []
    for tag in tags:
        if tag and tag not in deduped:
            deduped.append(tag)

    album_id = album_id_of(gid, token)
    base = str(site_base or "https://e-hentai.org").rstrip("/")
    return {
        "album_id": album_id,
        "id": album_id,
        "gid": gid,
        "token": token,
        "title": display_title,
        "title_jp": title_jp,
        "title_en": title_en,
        "author": artist or circle,
        "circle": circle,
        "artist": artist,
        "series": series,
        "event": parts["event"],
        "category": category,
        "languages": languages,
        "rating": _as_float(meta.get("rating")),
        "cover_url": str(meta.get("thumb") or "").strip(),
        "pages": _as_int(meta.get("filecount")),
        "date": _posted_date(meta.get("posted")),
        "uploader": str(meta.get("uploader") or "").strip(),
        "tags": deduped,
        "raw_tags": raw_tags,
        "source_url": f"{base}/g/{gid}/{token}/",
        "expunged": bool(meta.get("expunged")),
        "platform": PLATFORM,
    }
