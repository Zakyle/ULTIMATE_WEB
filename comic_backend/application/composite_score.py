"""「综合评分」（0~5 分）：卡片、详情页显示，列表可按它排序。

1. 来源评分（JavDB / E-Hentai）先换算再用：两边的原始分都挤在 4.5 上下，直接用看不出差别，
   所以按各站的实际分布用分段直线拉开，普通水平落在 3 分多，拔尖的才到 4 分以上。
   JavDB 换算前先按评分人数修正，人数少的往平均值 PRIOR_RATING 拉。
2. 我看了多少（liking，0~1）在此基础上加分，最多补上和满分之间差距的一半：
   漫画主要看读到哪，视频主要看播放时长。只点开一次不算，再次点开才算。
3. 我打了分就以我的为准，占 MY_SCORE_WEIGHT，其余由上面两项决定。
"""
from __future__ import annotations

import json
import math
from typing import Any, Dict, Optional, Sequence, Tuple

from application.comic_reading_status import is_comic_finished

MAX_SCORE = 5.0
NEUTRAL_SCORE = 3.0  # 没有来源评分时的底分
MY_SCORE_WEIGHT = 0.85

# JavDB：按人数修正
PRIOR_RATING = 4.3
PRIOR_VOTES = 50

# (来源评分, 换算后)，按资料库里的实际分布定；E-Hentai 普遍给得更高，单独一套
VIDEO_RATING_CURVE = ((3.0, 1.0), (4.0, 2.0), (4.3, 2.8), (4.5, 3.4), (4.6, 3.8), (4.7, 4.3), (5.0, 4.8))
COMIC_RATING_CURVE = ((2.5, 1.0), (4.0, 2.0), (4.4, 2.8), (4.6, 3.3), (4.75, 3.8), (4.85, 4.3), (5.0, 4.8))

WATCH_SCALE_MINUTES = 40.0  # 累计看 40 分钟 ≈ 0.63；比这短的视频按自身时长，看完一遍 ≈ 0.63
READ_SCALE_MINUTES = 12.0  # 漫画一本通常十几分钟读完
REOPEN_SCALE = 4.0
MAX_LIKING_GAIN = 0.5
MIN_LIKING = 0.08  # 没有来源评分时，看得比这还少就不显示综合评分


def _number(value: Any) -> float:
    try:
        number = float(value or 0)
    except (TypeError, ValueError):
        return 0.0
    return number if math.isfinite(number) and number > 0 else 0.0


def _interpolate(value: float, curve: Sequence[Tuple[float, float]]) -> float:
    if value <= curve[0][0]:
        return curve[0][1]
    for (x0, y0), (x1, y1) in zip(curve, curve[1:]):
        if value <= x1:
            return y0 + (y1 - y0) * (value - x0) / (x1 - x0)
    return curve[-1][1]


def _saturate(value: float, scale: float) -> float:
    return 1 - math.exp(-value / scale)


def adjusted_source_rating(rating: Any, votes: Any) -> float:
    """按评分人数修正；人数未知（None，如 E-Hentai 只给平均分）时原样返回。没有有效评分返回 0。"""
    value = _number(rating)
    if not 0 < value <= MAX_SCORE:
        return 0.0
    if votes in (None, ""):
        return value
    count = _number(votes)
    return (count * value + PRIOR_VOTES * PRIOR_RATING) / (count + PRIOR_VOTES)


def build_composite_score(item: Any, media_type: str = "video") -> Optional[Dict[str, Any]]:
    """item 可以是实体或 dict；没打过分、没有来源评分、也没怎么看过时返回 None（不显示）。"""
    def get(key: str) -> Any:
        return item.get(key) if isinstance(item, dict) else getattr(item, key, None)

    is_comic = media_type == "comic"
    adjusted = adjusted_source_rating(get("source_rating"), get("source_rating_count"))
    views = int(_number(get("view_count")))
    seconds = int(_number(get("read_seconds" if is_comic else "watch_seconds")))
    my_score = min(_number(get("score")), MAX_SCORE)

    reopened = _saturate(max(0, views - 1), REOPEN_SCALE)
    if is_comic:
        page, total = _number(get("current_page")), _number(get("total_page"))
        if is_comic_finished(item):
            progress = 1.0
        else:
            progress = min(1.0, page / total) if page > 1 and total else 0.0
        liking = 0.5 * progress + 0.35 * _saturate(seconds / 60, READ_SCALE_MINUTES) + 0.15 * reopened
    else:
        length = _number(get("media_duration")) / 60
        scale = min(WATCH_SCALE_MINUTES, max(1.0, length)) if length else WATCH_SCALE_MINUTES
        liking = 0.8 * _saturate(seconds / 60, scale) + 0.2 * reopened

    scaled = _interpolate(adjusted, COMIC_RATING_CURVE if is_comic else VIDEO_RATING_CURVE) if adjusted else 0.0
    score = None
    if scaled or liking >= MIN_LIKING:
        base = scaled or NEUTRAL_SCORE
        score = base + (MAX_SCORE - base) * MAX_LIKING_GAIN * liking
    if my_score:
        score = my_score if score is None else MY_SCORE_WEIGHT * my_score + (1 - MY_SCORE_WEIGHT) * score
    if score is None:
        return None
    return {
        "score": round(score, 2),
        "my_score": my_score,
        "source_rating": round(_number(get("source_rating")), 2) if adjusted else 0.0,
        "source_rating_count": int(_number(get("source_rating_count"))),
        "source_scaled": round(scaled, 2),
        "view_count": views,
        "watch_seconds": seconds,
        "liking": round(liking, 3),
    }


def composite_score_value(item: Any, media_type: str = "video") -> Optional[float]:
    """排序用：只要分数，没有返回 None。"""
    composite = build_composite_score(item, media_type)
    return composite["score"] if composite else None


def sql_composite_score(media_type: Any, payload_json: Any) -> Optional[float]:
    """目录索引排序用的 SQL 函数。"""
    try:
        payload = json.loads(payload_json or "{}")
    except (TypeError, ValueError):
        return None
    return composite_score_value(payload, str(media_type or "")) if isinstance(payload, dict) else None
