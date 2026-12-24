"""漫画从视频迁移过来的功能：标题拆分、版本标签、系列、综合评分、按标题匹配远端并回写。"""
import copy

import application.comic_app_service as comic_app_module
import core.runtime_profile as runtime_profile
import protocol.platform_service as platform_service_module
from application.comic_app_service import ComicAppService
from application.comic_name_badges import auto_comic_badges, comic_name_badges, title_marker_tag_names
from application.comic_reading_status import comic_reading_status
from core.score_scale import convert_legacy_score, migrate_document_scores, normalize_score
from application.comic_remote_metadata import (
    apply_remote_album,
    decorate_comic_payload,
    effective_comic_series,
    pick_best_remote_album,
    sanitize_source_page_url,
)
from application.comic_title_parts import parse_comic_title, search_keyword
from application.composite_score import build_composite_score
from application.database_organize_service import DatabaseOrganizeService
from domain.comic.entity import Comic

DOUJIN = "(C91) [サークル (作者A)] 巨乳すぎる母娘 (オリジナル作品) [中国翻訳] [無修正] [DL版]"


# ---------- 标题拆分 ----------

def test_parse_doujin_title_parts():
    parts = parse_comic_title(DOUJIN)
    assert parts["event"] == "C91"
    assert parts["circle"] == "サークル"
    assert parts["artist"] == "作者A"
    assert parts["title"] == "巨乳すぎる母娘"
    assert parts["parody"] == "オリジナル作品"
    assert "中国翻訳" in parts["markers"]


def test_parse_strips_index_prefix_and_plain_title():
    assert parse_comic_title("1-[作者B] 普通标题")["title"] == "普通标题"
    assert parse_comic_title("没有括号的标题")["title"] == "没有括号的标题"
    assert parse_comic_title("")["title"] == ""


def test_search_keyword_uses_core_title():
    keyword = search_keyword(DOUJIN)
    assert "巨乳すぎる母娘" in keyword
    assert "中国翻訳" not in keyword


# ---------- 版本标签 ----------

def test_auto_badges_from_title_markers():
    # 版本标签只有汉化 / 无修正；[DL版] / [フルカラー] 转成普通标签
    assert auto_comic_badges({"title": DOUJIN}) == ["汉化", "无修正"]
    assert auto_comic_badges({"title": "[作者] 标题 [フルカラー]"}) == []
    assert title_marker_tag_names(DOUJIN) == ["DL版"]
    assert title_marker_tag_names("[作者] 标题 [DL版] [フルカラー]") == ["DL版", "全彩"]


def test_manual_badges_override_auto():
    assert comic_name_badges({"title": DOUJIN, "version_badges": ["无修正"]}) == ["无修正"]
    assert comic_name_badges({"title": DOUJIN, "version_badges": ["全彩"]}) == []  # 旧的 DL版 / 全彩 手动值被丢弃
    assert comic_name_badges({"title": DOUJIN, "version_badges": []}) == []
    assert comic_name_badges({"title": DOUJIN, "version_badges": None}) == ["汉化", "无修正"]


# ---------- 系列 / 卡片附加字段 ----------

def test_series_falls_back_to_parody():
    assert effective_comic_series({"title": DOUJIN}) == "オリジナル作品"
    assert effective_comic_series({"title": DOUJIN, "series": "手填系列"}) == "手填系列"


def test_decorate_payload_adds_fields():
    payload = decorate_comic_payload({"title": DOUJIN, "source_rating": 4.5, "view_count": 3, "read_seconds": 1800})
    assert payload["series"] == "オリジナル作品"
    assert payload["series_auto"] == "オリジナル作品"
    assert payload["name_badges"] == ["汉化", "无修正"]
    assert payload["reading_status"] == "unread"
    assert payload["name_badges_manual"] is None
    assert payload["composite_score"] is not None


def test_sanitize_source_url():
    assert sanitize_source_page_url("https://e-hentai.org/g/1/abc/") == "https://e-hentai.org/g/1/abc/"
    assert sanitize_source_page_url("javascript:alert(1)") == ""
    assert sanitize_source_page_url("/g/1/abc/") == ""


# ---------- 综合评分 ----------

def test_rating_without_count_is_used_as_is():
    """E-Hentai 没有评分人数：不能套贝叶斯先验把所有评分都拉向均值。"""
    high = build_composite_score({"source_rating": 4.8, "source_rating_count": None})
    low = build_composite_score({"source_rating": 2.0, "source_rating_count": None})
    assert high["score"] > low["score"]


def test_comic_reading_time_counts():
    idle = decorate_comic_payload({"title": "x", "source_rating": 4.0})["composite_score"]
    read = decorate_comic_payload({"title": "x", "source_rating": 4.0, "view_count": 5, "read_seconds": 3600})["composite_score"]
    assert read["score"] >= idle["score"]


# ---------- 远端匹配 ----------

def _album(title, **extra):
    base = {"album_id": "EH1", "title": title, "title_jp": title, "languages": [], "artist": "", "circle": ""}
    base.update(extra)
    return base


def test_pick_prefers_chinese_version_for_chinese_local():
    local = "[作者A] 巨乳すぎる母娘 [中国翻訳]"
    spanish = _album("[作者A] 巨乳すぎる母娘 [Spanish]", album_id="ES")
    chinese = _album("[作者A] 巨乳すぎる母娘 [中国翻訳]", album_id="ZH", languages=["中文"], artist="作者A")
    best, score = pick_best_remote_album(local, [spanish, chinese])
    assert best["album_id"] == "ZH"
    assert score >= 100


def test_pick_rejects_unrelated_titles():
    best, _ = pick_best_remote_album("[作者A] 完全不同的标题", [_album("[別人] 全然違う作品")])
    assert best is None


def test_apply_remote_album_only_fills_empty_fields():
    record = {"title": "[作者A] 标题", "author": "作者A", "title_jp": ""}
    album = {
        "source_url": "https://e-hentai.org/g/1/abc/",
        "rating": 4.46,
        "rating_count": None,
        "author": "Sakusha A",
        "title_jp": "标题 日文",
        "series": "原作X",
        "circle": "サークル",
    }
    changed = apply_remote_album(record, album)
    assert record["author"] == "作者A"  # 本地已有作者不覆盖
    assert record["title_jp"] == "标题 日文"
    assert record["series"] == "原作X"
    assert record["source_rating"] == 4.46
    assert record["author_alias"] == "サークル"
    assert "source_page_url" in changed


def test_apply_does_not_set_series_when_title_has_parody():
    record = {"title": DOUJIN}
    apply_remote_album(record, {"series": "别的原作"})
    assert "series" not in record


# ---------- 实体 ----------

def test_entity_round_trip_and_update_meta():
    comic = Comic.from_dict({
        "id": "LOCAL1",
        "title": DOUJIN,
        "series": " 系列 ",
        "source_rating": "4.5",
        "source_rating_count": "",
        "version_badges": ["无修正", "全彩", "不认识"],
        "view_count": 2,
        "read_seconds": 30,
    })
    data = comic.to_dict()
    assert data["series"] == "系列"
    assert data["source_rating"] == 4.5
    assert data["source_rating_count"] is None
    assert data["version_badges"] == ["无修正"]
    assert data["score"] is None  # 默认不评分
    assert data["score_scale"] == 5
    assert data["view_count"] == 2 and data["read_seconds"] == 30

    comic.update_meta({"version_badges": "auto", "series": ""})
    assert comic.version_badges is None
    assert comic.series == ""
    comic.update_meta({"version_badges": []})
    assert comic.version_badges == []


# ---------- 整理：按标题重新获取 ----------

class _DocRepo:
    def __init__(self, items):
        self.items = items
        self.written = None

    def read_items(self):
        return self.items

    def read_document(self):
        return {"tags": []}

    def write_items(self, items):
        self.written = items
        return True

    def find_item(self, item_id):
        item = next((item for item in self.items if item["id"] == item_id), None)
        return copy.deepcopy(item) if item else None

    def save_changes(self, before, after):
        for old, new in zip(before, after):
            target = next(item for item in self.items if item["id"] == new["id"])
            target.update({key: value for key, value in new.items() if old.get(key) != value})
        return True


class _FakePlatform:
    def __init__(self, albums):
        self.albums = albums
        self.searched = []

    def search_albums(self, platform, keyword, **kwargs):
        self.searched.append(keyword)
        return {"albums": [album for album in self.albums if keyword in album["title"]]}

    def get_album_by_id(self, platform, album_id):
        return {"albums": []}


class _RefetchState:
    def __init__(self):
        self.done = set()

    def done_ids(self, kind):
        return set(self.done)

    def save(self, kind, done):
        self.done = set(done)

    def clear(self, kind):
        self.done = set()


def _service(monkeypatch, records, albums):
    monkeypatch.setattr(runtime_profile, "is_third_party_enabled", lambda: True)
    platform = _FakePlatform(albums)
    monkeypatch.setattr(platform_service_module, "get_platform_service", lambda: platform)
    monkeypatch.setattr(comic_app_module, "resolve_platform_manifest", lambda *a, **k: None)
    state = _RefetchState()
    monkeypatch.setattr(comic_app_module, "MetadataRefetchState", lambda: state)
    service = object.__new__(ComicAppService)
    service._comic_document_repo = _DocRepo(records)
    service._tag_document_repo = _DocRepo([])
    service.REFETCH_INTERVAL_SECONDS = 0
    service._list_comic_search_platforms = lambda: ["EH"]
    service._is_local_import_comic_id = lambda comic_id: comic_id.startswith("LOCAL")
    service._resolve_comic_storage_path = lambda comic: ("", "")
    service._build_comic_persisted_metadata = lambda comic, **kwargs: {}
    service._apply_persisted_fields = lambda comic, fields: False
    return service, platform


def _records():
    return [
        {"id": "LOCAL1", "title": "[作者A] 巨乳すぎる母娘 [中国翻訳]", "author": "作者A", "local_metadata_enriched": True},
        {"id": "LOCAL2", "title": "[作者B] 搜不到的本子", "author": "作者B", "local_metadata_enriched": False},
    ]


def _remote():
    return [
        _album(
            "[作者A] 巨乳すぎる母娘 [中国翻訳]",
            languages=["中文"],
            artist="作者A",
            rating=4.46,
            source_url="https://e-hentai.org/g/1/abc/",
            tags=["同人志", "中文"],
        )
    ]


def test_force_refetch_updates_enriched_comics(monkeypatch):
    records = _records()
    service, platform = _service(monkeypatch, records, _remote())

    result = service.organize_enrich_local_metadata(force=True)

    assert result.success, result.message
    assert len(platform.searched) == 2
    assert records[0]["source_rating"] == 4.46
    assert records[0]["source_page_url"] == "https://e-hentai.org/g/1/abc/"
    assert len(records[0]["tag_ids"]) == 2
    assert result.data["no_match_titles"] == ["[作者B] 搜不到的本子"]
    assert "重新获取完成" in result.data["summary"]


def test_normal_enrich_skips_enriched_comics(monkeypatch):
    records = _records()
    service, platform = _service(monkeypatch, records, _remote())

    result = service.organize_enrich_local_metadata()

    assert result.success
    assert len(platform.searched) == 1
    assert "source_rating" not in records[0]
    assert result.data["skipped_already_enriched"] == 1


def test_enrich_keeps_changes_made_while_searching(monkeypatch):
    records = [{**_records()[0], "current_page": 3, "tag_ids": ["旧标签"]}]
    service, platform = _service(monkeypatch, records, _remote())
    search = platform.search_albums

    def slow_search(*args, **kwargs):
        # 查的时候：读到了第 50 页、手动加了标签、同步进来一本新的
        records[0]["current_page"] = 50
        records[0]["tag_ids"] = ["旧标签", "刚加的"]
        records.append({"id": "LOCAL9", "title": "新同步的"})
        return search(*args, **kwargs)

    platform.search_albums = slow_search
    assert service.organize_enrich_local_metadata(force=True).success
    assert records[0]["current_page"] == 50
    assert records[0]["tag_ids"][:2] == ["旧标签", "刚加的"] and len(records[0]["tag_ids"]) == 4
    assert records[0]["source_rating"] == 4.46
    assert [item["id"] for item in records] == ["LOCAL1", "LOCAL9"]


def test_blocked_site_stops_the_batch_and_next_run_continues(monkeypatch):
    class _Blocked(RuntimeError):
        retry_after_seconds = 3541

    records = [{"id": f"LOCAL{i}", "title": f"[作者] 作品标题{i}", "author": "x"} for i in range(6)]
    service, platform = _service(monkeypatch, records, [])
    calls = []

    def search(*args, **kwargs):
        calls.append(args[1])
        if len(calls) == 3:
            raise _Blocked("被拦截")
        return {"albums": []}

    platform.search_albums = search
    data = service.organize_enrich_local_metadata(force=True).data
    assert len(calls) == 3
    assert data["remaining"] == 4 and data["blocked_minutes"] == 60
    assert "还剩 4 本" in data["summary"]

    data = service.organize_enrich_local_metadata(force=True).data
    assert len(calls) == 7  # 从第 3 本接着查，前两本不再查
    assert data["resumed_skipped"] == 2 and data["remaining"] == 0
    service.organize_enrich_local_metadata(force=True)
    assert len(calls) == 13  # 查完一轮后重新开始


def test_organize_lists_and_dispatches_comic_refetch():
    calls = []

    class _Comic:
        def organize_enrich_local_metadata(self, force=False):
            calls.append(force)
            return "ok"

    organize = object.__new__(DatabaseOrganizeService)
    organize._comic_service = _Comic()
    actions = [option["action"] for option in organize.get_options("comic").data["options"]]
    assert "refetch_local_metadata" in actions
    assert organize.run("comic", "refetch_local_metadata") == "ok"
    assert calls == [True]


# ---------- 我的评分：5 分制 ----------

def test_legacy_scores_convert_to_five_point_scale():
    assert convert_legacy_score(8.0) is None  # 旧默认值 = 没评过
    assert convert_legacy_score(12) == 5.0
    assert convert_legacy_score(6.5) == 2.5
    assert convert_legacy_score(8.5) == 3.5
    assert convert_legacy_score(None) is None
    assert normalize_score(0) is None
    assert normalize_score(7) == 5.0
    assert normalize_score(3.3) == 3.5


def test_document_migration_marks_records_once():
    data = {"comics": [{"id": "a", "score": 8.0}, {"id": "b", "score": 12}, {"id": "c"}, {"id": "d", "score": 4, "score_scale": 5}]}
    assert migrate_document_scores("comics_database.json", data) == 2
    assert [item.get("score") for item in data["comics"]] == [None, 5.0, None, 4]
    assert migrate_document_scores("comics_database.json", data) == 0  # 已迁移的不再换算
    assert migrate_document_scores("tags_database.json", {"tags": [{"score": 8}]}) == 0


# ---------- 已读 / 在读 / 未读 ----------

def test_reading_status_rules():
    assert comic_reading_status({"current_page": 1, "total_page": 20}) == "unread"
    assert comic_reading_status({"current_page": 1, "total_page": 20, "read_seconds": 300}) == "unread"
    assert comic_reading_status({"current_page": 2, "total_page": 20}) == "reading"
    assert comic_reading_status({"current_page": 19, "total_page": 20}) == "read"  # 95% 也算读完
    assert comic_reading_status({"current_page": 9, "total_page": 10}) == "reading"  # 10 页以内要翻到最后
    assert comic_reading_status({"current_page": 10, "total_page": 10}) == "read"
    assert comic_reading_status({"current_page": 1, "total_page": 1}) == "unread"
    assert comic_reading_status({"current_page": 1, "total_page": 1, "read_seconds": 30}) == "read"


# ---------- 标题标记转标签 ----------

def test_apply_title_marker_tags_binds_once(monkeypatch):
    records = [
        {"id": "LOCAL1", "title": "[作者] 本子 [DL版] [フルカラー]", "tag_ids": []},
        {"id": "LOCAL2", "title": "[作者] 普通本", "tag_ids": []},
    ]
    service = object.__new__(ComicAppService)
    service._comic_document_repo = _DocRepo(records)
    tag_repo = _DocRepo([])
    tags_doc = {"tags": [{"id": "tag_001", "name": "DL版", "content_type": "comic"}]}
    tag_repo.read_document = lambda: tags_doc
    service._tag_document_repo = tag_repo

    stats = service.apply_title_marker_tags()
    assert stats["updated"] == 1 and stats["created_tags"] == 1
    assert records[0]["tag_ids"][0] == "tag_001"
    assert len(records[0]["tag_ids"]) == 2
    assert all(record["title_marker_tags_applied"] for record in records)

    records[0]["tag_ids"] = []  # 用户删掉了标签
    assert service.apply_title_marker_tags()["checked"] == 0
    assert records[0]["tag_ids"] == []
