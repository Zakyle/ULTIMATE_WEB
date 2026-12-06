import json
import sqlite3

from application.catalog_filters import (
    NO_BADGE,
    build_filter_facets,
    matches_derived_filters,
    normalize_badge_filter,
    normalize_reading_status_filter,
    sql_effective_series,
    sql_has_badge,
    sql_reading_status,
)


COMICS = [
    {"id": "a", "title": "[作者A] 标题一 (原作X) [中国翻訳] [無修正]", "current_page": 1, "total_page": 20, "score": None},
    {"id": "b", "title": "[作者B] 标题二 (原作X)", "current_page": 10, "total_page": 20, "score": 4.5},
    {"id": "c", "title": "[作者C] 标题三", "series": "手填系列", "current_page": 20, "total_page": 20, "score": 3},
    {"id": "d", "title": "[作者D] 标题四 [中国翻訳]", "version_badges": [], "current_page": 1, "total_page": 0},
]


def _ids(items):
    return [item["id"] for item in items]


def test_normalize_filters_drop_unknown_and_full_selection():
    assert normalize_badge_filter("comic", ["汉化", "LTX去码", NO_BADGE, "汉化"]) == ["汉化", NO_BADGE]
    assert normalize_badge_filter("video", ["LTX去码", "汉化"]) == ["LTX去码"]
    assert normalize_reading_status_filter("comic", ["UNREAD", "bogus"]) == ["unread"]
    assert normalize_reading_status_filter("comic", ["unread", "reading", "read"]) == []
    assert normalize_reading_status_filter("video", ["unread"]) == []


def test_matches_derived_filters_for_comics():
    def pick(**kwargs):
        return _ids([c for c in COMICS if matches_derived_filters("comic", c, **kwargs)])

    assert pick(badges=["汉化"]) == ["a"]  # d 手动清空了版本标签
    assert pick(badges=[NO_BADGE]) == ["b", "c", "d"]
    assert pick(reading_status=["reading", "read"]) == ["b", "c"]
    assert pick(reading_status=["unread"]) == ["a", "d"]
    assert pick(series={"原作X"}) == ["a", "b"]
    assert pick(series={"手填系列"}) == ["c"]
    assert pick(unrated_only=True) == ["a", "d"]


def test_build_filter_facets_counts():
    facets = build_filter_facets("comic", COMICS)
    assert facets["total"] == 4
    assert facets["series"][0] == {"name": "原作X", "count": 2}
    badges = {row["name"]: row["count"] for row in facets["badges"]}
    assert badges == {"汉化": 1, "无修正": 1, NO_BADGE: 3}
    assert facets["reading_status"] == {"unread": 2, "reading": 1, "read": 1}
    assert facets["unrated"] == 2


def test_video_badges_and_facets():
    videos = [
        {"id": "v1", "local_source_filename": "[AI去码&LTX] ABC-123.mp4", "series": "S1", "score": 5},
        {"id": "v2", "local_source_filename": "[无码] ABC-124.mp4"},
        {"id": "v3", "local_source_filename": "ABC-125.mp4", "version_badges": ["普通去码"]},
    ]
    assert _ids([v for v in videos if matches_derived_filters("video", v, badges=["LTX去码", "无码"])]) == ["v1", "v2"]
    facets = build_filter_facets("video", videos)
    assert facets["reading_status"] == {}
    assert facets["series"] == [{"name": "S1", "count": 1}]
    assert facets["unrated"] == 2


def test_sql_functions_match_python_rules():
    conn = sqlite3.connect(":memory:")
    conn.create_function("ulw_has_badge", 3, sql_has_badge)
    conn.create_function("ulw_reading_status", 2, sql_reading_status)
    conn.create_function("ulw_series", 2, sql_effective_series)
    conn.execute("CREATE TABLE t (id TEXT, media_type TEXT, payload_json TEXT)")
    conn.executemany(
        "INSERT INTO t VALUES (?, 'comic', ?)",
        [(c["id"], json.dumps(c, ensure_ascii=False)) for c in COMICS],
    )
    rows = conn.execute(
        "SELECT id FROM t WHERE ulw_has_badge(media_type, payload_json, ?) = 1 ORDER BY id", ("汉化",)
    ).fetchall()
    assert [r[0] for r in rows] == ["a"]
    rows = conn.execute(
        "SELECT id FROM t WHERE ulw_reading_status(media_type, payload_json) IN ('reading', 'read') ORDER BY id"
    ).fetchall()
    assert [r[0] for r in rows] == ["b", "c"]
    rows = conn.execute("SELECT id FROM t WHERE ulw_series(media_type, payload_json) = ? ORDER BY id", ("原作X",)).fetchall()
    assert [r[0] for r in rows] == ["a", "b"]
