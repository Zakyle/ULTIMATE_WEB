"""首页卡片上的「综合评分」（0~5 分，与 JavDB 同一刻度）。

由三部分加权得到：

1. JavDB 评分，先做贝叶斯修正：评分人数少时往全站平均值 PRIOR_RATING 拉，
   避免「3 个人打了 5 分」排到「两万人打了 4.6 分」前面。
   没有 JavDB 评分的视频用 NEUTRAL_RATING 作为底分。
2. 我的点击次数（点开详情页的次数），用饱和曲线换算到 0~1：点得越多越接近 1，但边际递减。
3. 我的观看时长（实际播放的秒数），同样换算到 0~1。

点击和观看合成「我的偏好度」engagement（0~1，观看权重更大），
最终分 = JavDB 修正分 × (1 - w) + 5 × w，其中 w = MAX_ENGAGEMENT_WEIGHT × engagement。
也就是没看过的作品就是 JavDB 修正分；看得越多，分数越往满分靠，
最多把和满分之间的差距补上 MAX_ENGAGEMENT_WEIGHT 这么多。
"""
from __future__ import annotations

import math
from typing import Any, Dict, Optional

PRIOR_RATING = 3.8
PRIOR_VOTES = 10
NEUTRAL_RATING = 3.0

CLICK_SCALE = 5.0  # 点开 5 次 ≈ 0.63
WATCH_SCALE_MINUTES = 45.0  # 累计看 45 分钟 ≈ 0.63
CLICK_WEIGHT = 0.35
WATCH_WEIGHT = 0.65
MAX_ENGAGEMENT_WEIGHT = 0.6
MAX_SCORE = 5.0


def _number(value: Any) -> float:
    try:
        number = float(value or 0)
    except (TypeError, ValueError):
        return 0.0
    return number if math.isfinite(number) and number > 0 else 0.0


def adjusted_source_rating(rating: Any, votes: Any) -> float:
    rating_value = _number(rating)
    if not 0 < rating_value <= MAX_SCORE:
        return 0.0
    vote_count = _number(votes)
    return (vote_count * rating_value + PRIOR_VOTES * PRIOR_RATING) / (vote_count + PRIOR_VOTES)


def engagement_level(view_count: Any, watch_seconds: Any, watch_scale_minutes: float = WATCH_SCALE_MINUTES) -> float:
    clicks = 1 - math.exp(-_number(view_count) / CLICK_SCALE)
    watch = 1 - math.exp(-(_number(watch_seconds) / 60.0) / max(1.0, float(watch_scale_minutes)))
    return CLICK_WEIGHT * clicks + WATCH_WEIGHT * watch


# 漫画一本读完通常十几分钟，阅读时长的饱和刻度比视频短
COMIC_READ_SCALE_MINUTES = 15.0


def build_composite_score(
    item: Any,
    *,
    time_key: str = "watch_seconds",
    time_scale_minutes: float = WATCH_SCALE_MINUTES,
) -> Optional[Dict[str, Any]]:
    """item 可以是实体或 dict；没有来源评分、也没点开 / 看过时返回 None（不显示）。

    评分人数未知（None，如 E-Hentai 只给平均分）时直接用原始评分，不做贝叶斯修正；
    time_key / time_scale_minutes：视频用观看秒数，漫画用阅读秒数（read_seconds）和更短的刻度。
    """
    def get(key: str) -> Any:
        return item.get(key) if isinstance(item, dict) else getattr(item, key, None)

    rating = _number(get("source_rating"))
    raw_votes = get("source_rating_count")
    votes = int(_number(raw_votes))
    views = int(_number(get("view_count")))
    watched = int(_number(get(time_key)))
    if not rating and not views and not watched:
        return None

    if rating and raw_votes in (None, "") and 0 < rating <= MAX_SCORE:
        base = rating
    else:
        base = adjusted_source_rating(rating, votes) or NEUTRAL_RATING
    engagement = engagement_level(views, watched, time_scale_minutes)
    weight = MAX_ENGAGEMENT_WEIGHT * engagement
    score = base * (1 - weight) + MAX_SCORE * weight
    return {
        "score": round(min(score, MAX_SCORE), 2),
        "source_rating": round(rating, 2),
        "source_rating_count": votes,
        "source_adjusted": round(base, 2) if rating else 0.0,
        "view_count": views,
        "watch_seconds": watched,
        "engagement": round(engagement, 3),
    }
