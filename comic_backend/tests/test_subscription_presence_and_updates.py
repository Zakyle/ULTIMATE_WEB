from types import SimpleNamespace

from application.actor_app_service import ActorAppService
from application.base.content_app_service import BaseCreatorAppService


class _Repo:
    def __init__(self, items):
        self._items = items

    def get_all(self):
        return list(self._items)


def test_collect_new_works_counts_everything_before_baseline():
    works = [{"id": "c"}, {"id": "b"}, {"id": "a"}]
    assert [w["id"] for w in BaseCreatorAppService._collect_new_works(works, "a")] == ["c", "b"]
    assert BaseCreatorAppService._collect_new_works(works, "c") == []


def test_collect_new_works_first_check_only_sets_baseline():
    assert BaseCreatorAppService._collect_new_works([{"id": "x"}], "") == []


def test_collect_new_works_baseline_out_of_range_marks_all_new():
    works = [{"id": "z"}, {"id": "y"}]
    assert len(BaseCreatorAppService._collect_new_works(works, "old")) == 2


def _actor_service(local_items, preview_items, monkeypatch):
    service = ActorAppService.__new__(ActorAppService)
    service._video_repo = _Repo(local_items)
    service._video_recommendation_repo = _Repo(preview_items)
    import application.video_runtime_support as support

    monkeypatch.setattr(support, "build_video_host_id", lambda platform, raw: f"{platform.upper()}{raw}")
    return service


def test_actor_works_marked_by_host_id_and_code(monkeypatch):
    service = _actor_service(
        [
            SimpleNamespace(id="JAVDBabc", code="AAA-001", is_deleted=False),
            SimpleNamespace(id="LOCALV_1", code="bbb-002", is_deleted=False),
            SimpleNamespace(id="JAVDBgone", code="DDD-004", is_deleted=True),
        ],
        [SimpleNamespace(id="JAVDBxyz", code="CCC-003", is_deleted=False)],
        monkeypatch,
    )
    works = [
        {"id": "abc", "platform": "javdb", "code": "AAA-001"},
        {"id": "q1", "platform": "javdb", "code": "BBB-002"},
        {"id": "xyz", "platform": "javdb"},
        {"id": "gone", "platform": "javdb", "code": "DDD-004"},
        {"id": "new", "platform": "javdb", "code": "EEE-005"},
    ]
    result = service._annotate_library_presence(works)
    assert result[0]["library_presence"] == {"source": "local", "id": "JAVDBabc"}
    assert result[1]["library_presence"] == {"source": "local", "id": "LOCALV_1"}
    assert result[2]["library_presence"] == {"source": "preview", "id": "JAVDBxyz"}
    assert "library_presence" not in result[3]
    assert "library_presence" not in result[4]
    assert "library_presence" not in works[0]


def test_local_library_wins_over_preview(monkeypatch):
    service = _actor_service(
        [SimpleNamespace(id="JAVDBabc", code="AAA-001", is_deleted=False)],
        [SimpleNamespace(id="JAVDBabc", code="AAA-001", is_deleted=False)],
        monkeypatch,
    )
    result = service._annotate_library_presence([{"id": "abc", "platform": "javdb"}])
    assert result[0]["library_presence"]["source"] == "local"
    assert [hit["source"] for hit in result[0]["library_presences"]] == ["local", "preview"]


def test_presence_in_both_libraries_matched_by_different_keys(monkeypatch):
    service = _actor_service(
        [SimpleNamespace(id="LOCALV_9", code="AAA-001", is_deleted=False)],
        [SimpleNamespace(id="JAVDBabc", code="", is_deleted=False)],
        monkeypatch,
    )
    result = service._annotate_library_presence([{"id": "abc", "platform": "javdb", "code": "aaa-001"}])
    assert result[0]["library_presences"] == [
        {"source": "local", "id": "LOCALV_9"},
        {"source": "preview", "id": "JAVDBabc"},
    ]


def test_search_results_marked_by_video_id(monkeypatch):
    service = _actor_service(
        [SimpleNamespace(id="JAVDBabc", code="", is_deleted=False)],
        [SimpleNamespace(id="JAVDBxyz", code="", is_deleted=False)],
        monkeypatch,
    )
    items = [
        {"video_id": "abc", "platform": "javdb"},
        {"id": "xyz", "platform": "javdb", "library_presence": {"source": "local", "id": "stale"}},
        {"video_id": "new", "platform": "javdb"},
    ]
    result = service.annotate_search_results(items)
    assert result[0]["library_presences"] == [{"source": "local", "id": "JAVDBabc"}]
    # 搜索结果本身不多出 id，也不留旧的标记
    assert "id" not in result[0]
    assert result[1]["library_presence"] == {"source": "preview", "id": "JAVDBxyz"}
    assert "library_presence" not in result[2]
    assert "library_presence" not in items[0]


class _ActorRepo:
    def __init__(self, actor):
        self.actor = actor

    def get_by_id(self, _id):
        return self.actor

    def get_all(self):
        return [self.actor]

    def save(self, _actor):
        return True

    def save_many(self, _actors):
        return True


class _Cache:
    def __init__(self):
        self.store = {}

    def get_persistent(self, key, _category):
        return self.store.get(key)

    def set_persistent(self, key, value, _category):
        self.store[key] = value
        return True


def test_check_updates_counts_and_accumulates_unread():
    from domain.actor import ActorSubscription

    actor = ActorSubscription(id="a1", name="Tester")
    service = ActorAppService.__new__(ActorAppService)
    service._actor_repo = _ActorRepo(actor)
    service._cache_manager = _Cache()
    pages = [
        [{"id": "w1"}],
        [{"id": "w3"}, {"id": "w2"}, {"id": "w1"}],
        [{"id": "w4"}, {"id": "w3"}, {"id": "w2"}, {"id": "w1"}],
    ]
    service._search_works_for_creator = lambda *_a, **_k: {"works": pages.pop(0), "has_more": False}

    first = service.check_actor_updates("a1").data
    assert first["total_new_works"] == 0 and actor.last_work_id == "w1"

    second = service.check_actor_updates("a1").data
    assert second["total_new_works"] == 2
    assert [w["id"] for w in second["updated_actors"][0]["new_works"]] == ["w3", "w2"]
    assert actor.new_work_count == 2

    third = service.check_actor_updates("a1").data
    assert third["total_new_works"] == 1
    assert actor.new_work_count == 3
