"""「我的评分」：5 分满分、0.5 一档，默认不评分（None）。

旧版是 12 分制，并且漫画 / 预览库新建时一律写 8.0。升级时逐条迁移：
- 每条记录带 score_scale = 5 表示已经是新制；没有这个标记的就是旧数据
- 旧数据里的 8.0 是当年的默认值，不是用户打的分，改成不评分
- 其余旧分数按 12 → 5 等比换算，四舍五入到 0.5
迁移在读取 JSON 数据文件时于内存里做（见 JsonStorage / 目录索引），随下一次正常保存写回文件；
写回后记录带了标记，就不会再被换算。
"""
from __future__ import annotations

from typing import Any, Dict, Optional

SCORE_SCALE = 5
SCORE_SCALE_KEY = "score_scale"
MIN_SCORE = 0.5
MAX_SCORE = 5.0
LEGACY_MAX_SCORE = 12.0
LEGACY_DEFAULT_SCORE = 8.0

# 需要迁移评分的数据文件 → 记录列表所在的键
SCORED_DOCUMENTS: Dict[str, str] = {
    "comics_database.json": "comics",
    "videos_database.json": "videos",
    "recommendations_database.json": "recommendations",
    "video_recommendations_database.json": "video_recommendations",
}


def _to_float(value: Any) -> Optional[float]:
    if value is None or value == "" or isinstance(value, bool):
        return None
    try:
        return float(value)
    except (TypeError, ValueError):
        return None


def normalize_score(value: Any) -> Optional[float]:
    """新制评分：0 / 空 = 不评分；其余夹到 0.5~5 并取 0.5 的整数倍。"""
    number = _to_float(value)
    if number is None or number <= 0:
        return None
    number = min(max(number, MIN_SCORE), MAX_SCORE)
    return round(number * 2) / 2


def convert_legacy_score(value: Any) -> Optional[float]:
    number = _to_float(value)
    if number is None or number <= 0 or number == LEGACY_DEFAULT_SCORE:
        return None
    return normalize_score(number * SCORE_SCALE / LEGACY_MAX_SCORE)


def migrate_record_score(record: Any) -> bool:
    """把一条旧记录的评分换成新制并打上标记；已经是新制的不动。返回是否改动。"""
    if not isinstance(record, dict) or record.get(SCORE_SCALE_KEY) == SCORE_SCALE:
        return False
    # 没评过分的记录新旧制一样，不用动（也不加标记，免得每次读取都改出一份不同的数据）
    if _to_float(record.get("score")) is None:
        return False
    record["score"] = convert_legacy_score(record.get("score"))
    record[SCORE_SCALE_KEY] = SCORE_SCALE
    return True


def migrate_document_scores(file_name: str, data: Any) -> int:
    """迁移整个数据文件里的记录，返回改动条数（不是评分类数据文件返回 0）。"""
    items_key = SCORED_DOCUMENTS.get(file_name)
    if not items_key or not isinstance(data, dict):
        return 0
    items = data.get(items_key)
    if not isinstance(items, list):
        return 0
    return sum(1 for item in items if migrate_record_score(item))


def stamp_score(record: Dict[str, Any], value: Any) -> Optional[float]:
    """直接改 dict 写评分时用：写入新制分数并打上标记，免得下次读取时被当成旧数据再换算一遍。"""
    score = normalize_score(value)
    record["score"] = score
    record[SCORE_SCALE_KEY] = SCORE_SCALE
    return score
