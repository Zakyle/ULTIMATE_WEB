"""本地库「高级筛选」里按派生字段筛选的规则：版本标签、阅读状态、生效系列、未评分。

这些字段不是记录里直接存的值，而是按标题 / 文件名 / 进度算出来的（和卡片、详情页显示的一致）：
- 版本标签：漫画 汉化 / 无修正，视频 LTX去码 / 普通去码 / 无码；手动改过以手动为准
- 阅读状态：仅漫画，已读 / 在读 / 未读（见 comic_reading_status）
- 系列：漫画没填系列时取标题里的「(原作)」；视频就是记录里的系列

SQLite 索引查询（infrastructure/persistence/catalog_index）把这里的函数注册成 SQL 函数用，
JSON 兜底路径直接调用，两边结果一致。
"""
from __future__ import annotations

import json
from typing import Any, Dict, Iterable, List, Optional

from application.comic_name_badges import COMIC_VERSION_BADGES, comic_name_badges
from application.comic_reading_status import READ, READING, UNREAD, comic_reading_status
from application import video_kind
from application.video_name_badges import VERSION_BADGES as VIDEO_VERSION_BADGES, video_name_badges

# 「没有任何版本标签」在筛选参数里的写法
NO_BADGE = "__none__"
READING_STATUSES = (UNREAD, READING, READ)


def _get(item: Any, key: str) -> Any:
    return item.get(key) if isinstance(item, dict) else getattr(item, key, None)


def version_badge_options(media_type: str) -> tuple:
    return VIDEO_VERSION_BADGES if media_type == "video" else COMIC_VERSION_BADGES


def item_version_badges(media_type: str, item: Any) -> List[str]:
    return video_name_badges(item) if media_type == "video" else comic_name_badges(item)


def item_reading_status(media_type: str, item: Any) -> str:
    return comic_reading_status(item) if media_type == "comic" else ""


def item_effective_series(media_type: str, item: Any) -> str:
    if media_type == "comic":
        # 延迟导入：comic_remote_metadata 依赖较多，避免循环引用
        from application.comic_remote_metadata import effective_comic_series

        return effective_comic_series(item)
    return str(_get(item, "series") or "").strip()


def is_unrated(item: Any) -> bool:
    try:
        return not (float(_get(item, "score")) > 0)
    except (TypeError, ValueError):
        return True


def normalize_badge_filter(media_type: str, values: Iterable[Any] | None) -> List[str]:
    allowed = set(version_badge_options(media_type)) | {NO_BADGE}
    result: List[str] = []
    for value in values or []:
        text = str(value or "").strip()
        if text in allowed and text not in result:
            result.append(text)
    return result


def normalize_reading_status_filter(media_type: str, values: Iterable[Any] | None) -> List[str]:
    if media_type != "comic":
        return []
    result: List[str] = []
    for value in values or []:
        text = str(value or "").strip().lower()
        if text in READING_STATUSES and text not in result:
            result.append(text)
    # 三种都选等于不筛
    return [] if len(result) == len(READING_STATUSES) else result


def badges_match(media_type: str, item: Any, wanted: List[str]) -> bool:
    """选中的版本标签之间是「或」：有其中任意一个就算；NO_BADGE 表示一个标签都没有。"""
    if not wanted:
        return True
    badges = item_version_badges(media_type, item)
    if NO_BADGE in wanted and not badges:
        return True
    return any(badge in wanted for badge in badges)


def matches_derived_filters(
    media_type: str,
    item: Any,
    *,
    badges: List[str] | None = None,
    reading_status: List[str] | None = None,
    series: Optional[set] = None,
    unrated_only: bool = False,
) -> bool:
    if badges and not badges_match(media_type, item, badges):
        return False
    if reading_status and item_reading_status(media_type, item) not in reading_status:
        return False
    if series and item_effective_series(media_type, item) not in series:
        return False
    if unrated_only and not is_unrated(item):
        return False
    return True


def build_filter_facets(media_type: str, items: Iterable[Any]) -> Dict[str, Any]:
    """高级筛选面板里各选项的数量（不受当前筛选影响，只按媒体类型 / 来源 / 回收站范围统计）。"""
    series_counts: Dict[str, int] = {}
    badge_counts: Dict[str, int] = {badge: 0 for badge in version_badge_options(media_type)}
    badge_counts[NO_BADGE] = 0
    status_counts: Dict[str, int] = {status: 0 for status in READING_STATUSES} if media_type == "comic" else {}
    kind_counts = {video_kind.MOVIE: 0, video_kind.GENERAL: 0} if media_type == "video" else {}
    # 每一类视频各用到哪些标签、各多少个
    kind_tags: Dict[str, Dict[str, int]] = {kind: {} for kind in kind_counts}
    unrated = 0
    total = 0
    for item in items:
        total += 1
        name = item_effective_series(media_type, item)
        if name:
            series_counts[name] = series_counts.get(name, 0) + 1
        badges = item_version_badges(media_type, item)
        if not badges:
            badge_counts[NO_BADGE] += 1
        for badge in badges:
            if badge in badge_counts:
                badge_counts[badge] += 1
        if media_type == "comic":
            status_counts[item_reading_status(media_type, item)] += 1
        if media_type == "video":
            kind = video_kind.GENERAL if video_kind.is_general(item) else video_kind.MOVIE
            kind_counts[kind] += 1
            tag_ids = item.get("tag_ids") if isinstance(item, dict) else getattr(item, "tag_ids", None)
            for tag_id in tag_ids or []:
                kind_tags[kind][tag_id] = kind_tags[kind].get(tag_id, 0) + 1
        if is_unrated(item):
            unrated += 1
    series = sorted(series_counts.items(), key=lambda pair: (-pair[1], pair[0]))
    return {
        "total": total,
        "series": [{"name": name, "count": count} for name, count in series],
        "badges": [{"name": name, "count": count} for name, count in badge_counts.items()],
        "reading_status": status_counts,
        "unrated": unrated,
        "video_kinds": kind_counts,
        "video_kind_tags": kind_tags,
    }


# ---------- 给 SQLite 注册的函数（参数都是 SQL 里的原始值） ----------

_SEP = "\x1f"


def _load_payload(payload_json: Any) -> Dict[str, Any]:
    if isinstance(payload_json, dict):
        return payload_json
    try:
        data = json.loads(payload_json or "{}")
    except (TypeError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def sql_has_badge(media_type: Any, payload_json: Any, wanted_joined: Any) -> int:
    wanted = [part for part in str(wanted_joined or "").split(_SEP) if part]
    return 1 if badges_match(str(media_type or ""), _load_payload(payload_json), wanted) else 0


def sql_reading_status(media_type: Any, payload_json: Any) -> str:
    return item_reading_status(str(media_type or ""), _load_payload(payload_json))


def sql_effective_series(media_type: Any, payload_json: Any) -> str:
    return item_effective_series(str(media_type or ""), _load_payload(payload_json))


def sql_video_kind_match(payload_json: Any, condition_json: Any) -> int:
    return 1 if video_kind.matches(_load_payload(payload_json), _load_payload(condition_json)) else 0


def join_sql_list(values: Iterable[str]) -> str:
    return _SEP.join(values)
