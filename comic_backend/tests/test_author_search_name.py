from types import SimpleNamespace

from application.author_app_service import AuthorAppService
from application.author_search_terms import collect_aliases, discover_tag, normalize_search_name, split_terms
from domain.author import AuthorSubscription


class _AuthorRepo:
    """按字典存取，和真实仓库一样每次都返回新对象。"""

    def __init__(self, *authors):
        self.rows = {a.id: a.to_dict() for a in authors}

    def get_all(self):
        return [AuthorSubscription.from_dict(row) for row in self.rows.values()]

    def get_by_id(self, author_id):
        row = self.rows.get(author_id)
        return AuthorSubscription.from_dict(row) if row else None

    def get_by_name(self, name):
        return next((a for a in self.get_all() if a.name == name), None)

    def exists_by_name(self, name):
        return self.get_by_name(name) is not None

    def save(self, author):
        self.rows[author.id] = author.to_dict()
        return True

    def save_many(self, authors):
        return all(self.save(author) for author in authors)

    def delete(self, author_id):
        return self.rows.pop(author_id, None) is not None


class _Cache:
    def __init__(self):
        self.store = {}

    def get_persistent(self, key, _category):
        return self.store.get(key)

    def set_persistent(self, key, value, _category):
        self.store[key] = value
        return True

    def delete_persistent(self, key, _category):
        return self.store.pop(key, None) is not None


class _Empty:
    def get_all(self):
        return []


class _Api:
    def __init__(self, results):
        self.results = results
        self.keywords = []
        self.on_search = None

    def search_albums(self, keyword, **_kwargs):
        self.keywords.append(keyword)
        if self.on_search:
            self.on_search()
        result = self.results.get(keyword, [])
        if isinstance(result, Exception):
            raise result
        albums = [item if isinstance(item, dict) else {"album_id": item, "title": item} for item in result]
        return {"albums": albums, "has_next": False}


def _service(api, *authors):
    service = AuthorAppService.__new__(AuthorAppService)
    service._author_repo = _AuthorRepo(*authors)
    service._comic_repo = _Empty()
    service._recommendation_repo = _Empty()
    service._cache_manager = _Cache()
    service._get_external_api = lambda: api
    service._get_search_platform_descriptors = lambda: [{"platform": "EH", "adapter_name": "eh"}]
    service._async_download_covers = lambda _works: None
    return service


def _author(**kwargs):
    return AuthorSubscription(id="a1", name="日文名", **kwargs)


def test_old_records_without_search_name_still_load():
    author = AuthorSubscription.from_dict({"id": "a1", "name": "日文名"})
    assert author.search_name == ""
    assert AuthorSubscription.from_dict({**author.to_dict(), "search_name": "x"}).search_name == "x"


def test_empty_result_is_reported_then_search_name_finds_works():
    api = _Api({'group:"romaji$"': ["w2", "w1"]})
    service = _service(api, _author())

    page = service.get_author_works_paginated("a1", 0, 5, force_refresh=True).data
    assert page["works"] == [] and page["search_state"] == "empty"
    assert service.get_subscription_list().data[0]["search_state"] == "empty"

    saved = service.set_author_search_name("a1", '  group:"romaji$" ')
    assert saved.success and saved.data["search_name"] == 'group:"romaji$"'
    listed = service.get_subscription_list().data[0]
    assert listed["name"] == "日文名" and listed["search_state"] == "never"

    page = service.get_author_works_paginated("a1", 0, 5, force_refresh=True).data
    assert [w["id"] for w in page["works"]] == ["w2", "w1"]
    assert page["works"][0]["author"] == "日文名" and page["search_state"] == "ok"
    assert api.keywords == ["日文名", 'group:"romaji$"']

    # 按名字搜（不经过订阅 id）也用同一个搜索用名，否则会把同一份缓存写乱
    service.clear_author_works_cache("日文名")
    assert service.search_author_works_by_name("日文名").data["total"] == 2
    assert api.keywords[-1] == 'group:"romaji$"'


def test_plugin_error_is_failed_not_empty():
    service = _service(_Api({"日文名": RuntimeError("offline")}), _author())
    page = service.get_author_works_paginated("a1", 0, 5, force_refresh=True).data
    assert page["search_state"] == "failed"
    service.check_author_updates("a1")
    listed = service.get_subscription_list().data[0]
    assert listed["search_state"] == "failed" and listed["last_check_time"] == ""


def test_no_comic_plugin_is_failed():
    service = _service(_Api({}), _author())
    service._get_search_platform_descriptors = lambda: []
    assert service.get_author_works_paginated("a1", 0, 5, force_refresh=True).data["search_state"] == "failed"


def test_changing_search_name_resets_baseline_and_unread():
    api = _Api({"日文名": ["old"], "romaji": ["n2", "n1"]})
    service = _service(api, _author(last_work_id="old", last_work_title="old", new_work_count=3))
    service.check_author_updates("a1")

    service.set_author_search_name("a1", "romaji")
    assert service._author_repo.get_by_id("a1").new_work_count == 0
    # 换名后的第一次检查只建立基线，不把整页都当新作品
    assert service.check_author_updates("a1").data["total_new_works"] == 0
    assert service._author_repo.get_by_id("a1").last_work_id == "n2"
    api.results["romaji"] = ["n3", "n2", "n1"]
    assert service.check_author_updates("a1").data["total_new_works"] == 1


def test_saving_same_name_keeps_cache_and_own_name_means_empty():
    service = _service(_Api({"romaji": ["w1"]}), _author(search_name="romaji"))
    service.check_author_updates("a1")
    service.set_author_search_name("a1", "romaji")
    assert service.get_subscription_list().data[0]["search_state"] == "ok"
    assert service.set_author_search_name("a1", "日文名").data["search_name"] == ""
    assert not service.set_author_search_name("a1", "x" * 201).success
    assert not service.set_author_search_name("missing", "x").success


def test_update_check_does_not_overwrite_concurrent_changes():
    api = _Api({"日文名": ["w1"]})
    service = _service(api, _author())
    api.on_search = lambda: service.set_author_search_name("a1", "romaji")
    service.check_author_updates("a1")
    assert service._author_repo.get_by_id("a1").search_name == "romaji"
    assert service.get_subscription_list().data[0]["search_state"] == "never"

    api.on_search = lambda: service.unsubscribe_author("a1")
    service.check_author_updates("a1")
    assert service._author_repo.get_all() == []


def test_check_updates_remembers_empty_search():
    service = _service(_Api({}), _author())
    service.check_author_updates("a1")
    listed = service.get_subscription_list().data[0]
    assert listed["search_state"] == "empty" and listed["last_check_time"]


def test_subscribe_with_search_name():
    service = _service(_Api({}))
    result = service.subscribe_author("日文名", "romaji")
    assert result.success and result.data["search_name"] == "romaji"
    assert not service.subscribe_author("另一个", "x" * 201).success
    assert [a.name for a in service._author_repo.get_all()] == ["日文名"]


def _album(gid, date, artist="", circle="", tags=()):
    return {"album_id": str(gid), "gid": gid, "title": str(gid), "date": date,
            "artist": artist, "circle": circle, "raw_tags": list(tags)}


def _library(*pairs):
    return SimpleNamespace(get_all=lambda: [SimpleNamespace(id=str(i), author=a, author_alias=b) for i, (a, b) in enumerate(pairs)])


def test_search_name_accepts_several_names_and_tag_links():
    link = "https://e-hentai.org/tag/artist:yac"
    assert normalize_search_name(link) == 'artist:"yac$"'
    assert normalize_search_name(f"[yac | yagino mekichi]({link})") == 'artist:"yac$"'
    assert normalize_search_name("https://exhentai.org/tag/group:studio+zealot/") == 'group:"studio zealot$"'
    assert split_terms(f"{link}；山羊野メェ吉;\n 山羊野メェ吉 ; ") == ['artist:"yac$"', "山羊野メェ吉"]
    # 竖线是 E-Hentai 自己的别名写法，不拆
    assert split_terms("a | b") == ["a | b"]
    assert normalize_search_name("  ;； ") == ""


def test_aliases_come_from_library():
    items = _library(("社团", "作者A"), ("社团", "作者B、よろず"), ("社团", "作者B"), ("社团", "社团"), ("别家", "x"), ("", "y2")).get_all()
    assert collect_aliases(items) == {"社团": ["作者B", "作者A"]}


def test_discover_tag_needs_an_unambiguous_match():
    yac = _album(1, "2025-01-01", artist="山羊野メェ吉", tags=["artist:yac", "language:japanese"])
    assert discover_tag("山羊野メェ吉", [yac]) == 'artist:"yac$"'
    assert discover_tag("社团", [_album(1, "", circle="社团", artist="谁", tags=["group:the circle", "artist:who"])]) == 'group:"the circle$"'
    # 标题里只是碰巧出现、合著、票数相同、本来就是标签：都不猜
    assert discover_tag("山羊野", [yac]) == ""
    assert discover_tag("A", [_album(1, "", artist="A", tags=["artist:a", "artist:b"])]) == ""
    assert discover_tag("A", [_album(1, "", artist="A", tags=["artist:a"]), _album(2, "", artist="A", tags=["artist:b"])]) == ""
    assert discover_tag('artist:"yac$"', [yac]) == ""


def test_library_alias_is_searched_with_its_romaji_tag():
    by_title = _album(10, "2025-03-01", artist="别名", tags=["artist:romaji"])
    newer = _album(12, "2025-05-01", artist="Other", tags=["artist:romaji"])
    older = _album(3, "2020-01-01", artist="Other", tags=["artist:romaji"])
    api = _Api({"别名": [by_title], 'artist:"romaji$"': [newer, by_title, older]})
    service = _service(api, _author())
    service._comic_repo = _library(("日文名", "别名"))

    listed = service.get_subscription_list().data[0]
    assert listed["aliases"] == ["别名"] and listed["search_terms"] == ["日文名", "别名"]
    page = service.get_author_works_paginated("a1", 0, 5, force_refresh=True).data
    assert api.keywords == ["日文名", "别名", 'artist:"romaji$"']
    assert [w["id"] for w in page["works"]] == ["12", "10", "3"]

    # 标题命中的那本被删掉后，仍记得对应的标签
    api.results["别名"] = []
    api.results['artist:"romaji$"'] = [_album(15, "2025-06-01"), newer, older]
    assert service.check_author_updates("a1").data["total_new_works"] == 1

    # 填了搜索用名就只用填的
    service.set_author_search_name("a1", "https://e-hentai.org/tag/artist:yac")
    api.keywords.clear()
    service.check_author_updates("a1")
    assert api.keywords == ['artist:"yac$"']


def test_one_failing_name_does_not_hide_the_others():
    api = _Api({"b": ["w1"], "a": RuntimeError("offline")})
    service = _service(api, _author(search_name="a; b"))
    page = service.get_author_works_paginated("a1", 0, 5, force_refresh=True).data
    assert page["search_state"] == "ok" and page["total"] == 1
    # 一个没查成、另一个没结果：不能断定「没有作品」
    api.results["b"] = []
    assert service.get_author_works_paginated("a1", 0, 5, force_refresh=True).data["search_state"] == "failed"


def test_new_works_endpoint_uses_the_same_search():
    api = _Api({"romaji": ["w3", "w2", "w1"]})
    api.get_album_by_id = lambda _id: {}
    service = _service(api, _author(search_name="romaji", last_work_id="w1"))
    assert [w["id"] for w in service.get_author_new_works("a1").data["new_works"]] == ["w3", "w2"]
