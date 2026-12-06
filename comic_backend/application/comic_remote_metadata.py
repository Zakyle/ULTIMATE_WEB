"""漫画：卡片 / 详情的附加字段，以及「按标题从远端（E-Hentai 等）补全信息」的匹配和回写。

和视频那边的对应关系：
- 版本标签、系列、综合评分、来源页链接 → decorate_comic_payload
- 「按番号更新信息」→ 漫画按标题搜索，再用 pick_best_remote_album 挑出最像的一本（不盲取第一条）
- apply_remote_album 把远端信息写回本地记录：来源页、来源评分总是更新；系列 / 日文标题 / 作者只在本地为空时补，
  免得覆盖本地更准确的日文名字（远端作者常常是罗马音）
"""
from __future__ import annotations

from typing import Any, Dict, List, Optional, Tuple
from urllib.parse import urlparse

from application.comic_reading_status import comic_reading_status
from application.comic_name_badges import auto_comic_badges, comic_name_badges, normalize_comic_version_badges
from application.comic_title_parts import is_chinese_marker, normalize_for_match, parse_comic_title
from application.composite_score import COMIC_READ_SCALE_MINUTES, build_composite_score


def sanitize_source_page_url(value: Any) -> str:
    """来源页地址只接受 http(s) 绝对地址，挡掉 javascript: 之类在前端当链接用会出事的值。"""
    raw = str(value or "").strip()
    if not raw:
        return ""
    try:
        parsed = urlparse(raw)
    except Exception:
        return ""
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        return ""
    return raw

# 标题相似度低于这个值就当作没找到，宁可不补也不补错
MIN_MATCH_SCORE = 60


def _get(item: Any, key: str) -> Any:
    return item.get(key) if isinstance(item, dict) else getattr(item, key, None)


def effective_comic_series(item: Any) -> str:
    """填了系列就用填的；没填就取标题里的「(原作)」。"""
    stored = str(_get(item, "series") or "").strip()
    if stored:
        return stored
    return parse_comic_title(_get(item, "title")).get("parody", "")


def comic_composite_score(item: Any) -> Optional[Dict[str, Any]]:
    return build_composite_score(item, time_key="read_seconds", time_scale_minutes=COMIC_READ_SCALE_MINUTES)


def decorate_comic_payload(payload: Dict[str, Any]) -> Dict[str, Any]:
    """给卡片 / 详情的 dict 补上：生效的系列、版本标签（含自动 / 手动两份）、综合评分。"""
    if not isinstance(payload, dict):
        return payload
    # 可能被装饰两次（摘要 → 详情），第二次时 series 已经是生效值，要以第一次记下的原值为准
    if "series_stored" not in payload:
        payload["series_stored"] = str(payload.get("series") or "").strip()
    payload["series_auto"] = parse_comic_title(payload.get("title")).get("parody", "")
    payload["series"] = payload["series_stored"] or payload["series_auto"]
    payload["name_badges"] = comic_name_badges(payload)
    payload["name_badges_auto"] = auto_comic_badges(payload)
    payload["name_badges_manual"] = normalize_comic_version_badges(payload.get("version_badges"))
    payload["composite_score"] = comic_composite_score(payload)
    payload["reading_status"] = comic_reading_status(payload)
    return payload


# ---------- 远端匹配 ----------

def _candidate_titles(album: Dict[str, Any]) -> List[str]:
    return [str(album.get(key) or "") for key in ("title_jp", "title", "title_en") if str(album.get(key) or "").strip()]


def _title_similarity(local_core: str, remote_title: str) -> int:
    """0~100：核心标题完全一致 100，互相包含按长度比例，其余 0。"""
    local = normalize_for_match(local_core)
    remote = normalize_for_match(parse_comic_title(remote_title).get("title") or remote_title)
    if not local or not remote:
        return 0
    if local == remote:
        return 100
    shorter, longer = sorted((local, remote), key=len)
    if len(shorter) >= 4 and shorter in longer:
        return int(60 + 35 * len(shorter) / len(longer))
    return 0


def score_remote_album(local_title: str, album: Dict[str, Any]) -> int:
    local = parse_comic_title(local_title)
    similarity = max((_title_similarity(local["title"], title) for title in _candidate_titles(album)), default=0)
    if similarity <= 0:
        return 0
    score = similarity

    wants_chinese = any(is_chinese_marker(marker) for marker in local["markers"])
    remote_languages = set(album.get("languages") or [])
    remote_markers = parse_comic_title(album.get("title_jp") or album.get("title")).get("markers") or []
    remote_chinese = "中文" in remote_languages or any(is_chinese_marker(marker) for marker in remote_markers)
    if wants_chinese:
        score += 20 if remote_chinese else -25
    elif remote_languages or remote_chinese:
        score -= 10  # 本地是日文原版，远端是翻译版（插件只给中 / 英 / 韩这类翻译语言打语言标签）

    local_artist = normalize_for_match(local["artist"])
    if local_artist:
        remote_people = {normalize_for_match(album.get(key)) for key in ("artist", "author", "circle")}
        if local_artist in remote_people:
            score += 15
    if album.get("expunged"):
        score -= 5
    return score


def pick_best_remote_album(local_title: str, albums: List[Dict[str, Any]]) -> Tuple[Optional[Dict[str, Any]], int]:
    best: Optional[Dict[str, Any]] = None
    best_score = 0
    for album in albums or []:
        if not isinstance(album, dict):
            continue
        score = score_remote_album(local_title, album)
        if score > best_score:
            best, best_score = album, score
    if best is None or best_score < MIN_MATCH_SCORE:
        return None, best_score
    return best, best_score


def apply_remote_album(record: Dict[str, Any], album: Dict[str, Any]) -> List[str]:
    """把远端信息写回本地记录（dict）；返回改动了的字段名。标签另外处理。"""
    changed: List[str] = []

    def set_field(key: str, value: Any) -> None:
        if value in (None, "") or record.get(key) == value:
            return
        record[key] = value
        changed.append(key)

    set_field("source_page_url", sanitize_source_page_url(album.get("source_url")))
    rating = album.get("rating")
    try:
        rating_value = round(float(rating), 2) if rating is not None else None
    except (TypeError, ValueError):
        rating_value = None
    if rating_value is not None and 0 < rating_value <= 5:
        set_field("source_rating", rating_value)
        count = album.get("rating_count")
        if record.get("source_rating_count") != count:
            record["source_rating_count"] = count
            changed.append("source_rating_count")

    if not str(record.get("series") or "").strip() and not parse_comic_title(record.get("title")).get("parody"):
        set_field("series", str(album.get("series") or "").strip())
    if not str(record.get("title_jp") or "").strip():
        set_field("title_jp", str(album.get("title_jp") or "").strip())
    if not str(record.get("author") or "").strip():
        set_field("author", str(album.get("author") or "").strip())
    if not str(record.get("author_alias") or "").strip():
        circle = str(album.get("circle") or "").strip()
        if circle and circle != str(record.get("author") or "").strip():
            set_field("author_alias", circle)
    return changed
