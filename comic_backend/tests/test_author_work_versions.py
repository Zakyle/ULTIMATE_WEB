from application.author_work_versions import describe_version, language_of, merge_versions, title_keys
from test_author_search_name import _Api, _author, _service

TAG = 'artist:"x$"'


def _album(gid, title_jp="", lang=None, title_en="", date="2025-01-01", tags=()):
    raw = [f"language:{name}" for name in ((lang,) if isinstance(lang, str) else lang or ())]
    return {"album_id": str(gid), "gid": gid, "title": title_jp or title_en, "title_jp": title_jp,
            "title_en": title_en, "raw_tags": [*raw, *tags], "date": date}


def _works(*albums):
    return [{"id": a["album_id"], "title": a["title"], "platform": "EH", "version": describe_version(a)} for a in albums]


def _ids(works):
    return [work["id"] for work in works]


def test_language_prefers_site_tags_over_title():
    assert language_of(_album(1, "本", ["chinese", "translated"])) == "zh"
    assert language_of(_album(1, "本 [英訳]", "japanese")) == "ja"
    assert language_of(_album(1, "本", ["korean", "translated"])) == "other"
    assert language_of(_album(1, "本")) == "ja"
    assert language_of(_album(1, "本", "textless narrative")) == "ja"
    assert language_of(_album(1, "本【中文翻译】")) == "zh"
    assert language_of(_album(1, "", title_en="Hon [English]")) == "en"
    assert language_of(_album(1, "本 [スペイン翻訳]")) == "other"


def test_priority_chinese_then_japanese_then_english_then_other():
    title = "(C88) [社 (作)] 本 (原作)"
    ko, en, ja, zh = (_album(i, title, lang) for i, lang in enumerate(("korean", "english", "japanese", "chinese"), 1))
    assert _ids(merge_versions([], _works(ko, en, ja, zh))) == ["4"]
    assert _ids(merge_versions([], _works(ko, en, ja))) == ["3"]
    assert _ids(merge_versions([], _works(ko, en))) == ["2"]
    assert _ids(merge_versions([], _works(ko))) == ["1"]


def test_all_chinese_versions_are_kept():
    ja, zh1, zh2, broken = _album(9, "本", "japanese"), _album(8, "本", "chinese"), _album(5, "本", "chinese"), _album(4, "本 [ページ欠落]", "chinese")
    other = _album(6, "别的", "japanese")
    assert _ids(merge_versions([], _works(ja, zh1, other, zh2, broken))) == ["8", "6", "5", "4"]
    # 翻页：前面的日文版原地换成中文版，其余中文版排在后面；重复出现的不会多出一条
    page1 = merge_versions([], _works(ja, other))
    merged = merge_versions(page1, _works(zh1, zh2))
    assert _ids(merged) == ["8", "6", "5"]
    assert _ids(merge_versions(merged, _works(zh2, broken, ja))) == ["8", "6", "5", "4"]
    # 额外搜来的中文版放在同一部作品旁边
    assert _ids(merge_versions([], _works(ja, other), _works(zh1, zh2))) == ["8", "5", "6"]


def test_newest_complete_version_wins_without_chinese():
    broken, newer, older = _album(3, "本 [ページ欠落]", "japanese"), _album(2, "本", "japanese"), _album(1, "本", "japanese")
    assert _ids(merge_versions([], _works(broken, newer, older))) == ["2"]


def test_volumes_and_parts_stay_separate():
    titles = ["本", "本 2", "本 3", "本 1-3", "本 13", "本 【前編】", "本 【後編】", "本 (上)", "本 (下)", "本 4.5", "本 45"]
    assert len(merge_versions([], _works(*[_album(i, t) for i, t in enumerate(titles)]))) == len(titles)
    assert title_keys("[Pixiv] 作者 (123)") == []


def test_titles_without_japanese_match_by_romaji_only_when_unambiguous():
    zh = _album(1, "[作] 本の話 2 [中国翻訳]", "chinese", "[Saku] Hon no Hanashi 2 [Chinese] [组]")
    es = _album(2, "", "spanish", "Hon no Hanashi 2 (Spanish) MTL")
    en = _album(3, "", "english", "[Saku] Hon no Hanashi 2 | The Book Story 2 [English]")
    other_volume = _album(4, "", "spanish", "Hon no Hanashi 3 (Spanish) MTL")
    assert _ids(merge_versions([], _works(es, en, other_volume, zh))) == ["4", "1"]
    # 两部不同的日文作品罗马字标题一样时不猜
    a, b = _album(5, "橋の話", "japanese", "Hashi no Hanashi"), _album(6, "箸の話", "japanese", "Hashi no Hanashi")
    assert len(merge_versions([], _works(a, b, _album(7, "", "english", "Hashi no Hanashi")))) == 3


def test_later_page_replaces_in_place_and_lookup_adds_nothing():
    page1 = merge_versions([], _works(_album(9, "甲", "korean"), _album(8, "乙", "japanese")))
    merged = merge_versions(page1, _works(_album(3, "甲", "chinese"), _album(2, "乙", "english"), _album(1, "丙", "japanese")))
    assert _ids(merged) == ["3", "8", "1"]
    swapped = merge_versions([], _works(_album(9, "甲", "korean")), _works(_album(3, "甲", "chinese"), _album(4, "丁", "chinese")))
    assert _ids(swapped) == ["3"]


def _check(service):
    return service.check_author_updates("a1").data


def _cached_ids(service):
    return _ids(service.get_author_works_paginated("a1", 0, 50, cache_only=True).data["works"])


def test_update_check_counts_works_not_translations():
    ja = _album(10, "甲", "japanese", date="2025-01-10")
    old = _album(5, "乙", "japanese", date="2025-01-05")
    api = _Api({TAG: [ja, old]})
    service = _service(api, _author(search_name=TAG))
    _check(service)
    assert _cached_ids(service) == ["10", "5"]

    # 又传了韩语版：不算新作品，列表不变；再查一次也不会误报
    ko = _album(11, "乙", "korean", date="2025-01-11")
    api.results[TAG] = [ko, ja, old]
    assert _check(service)["total_new_works"] == 0
    assert _check(service)["total_new_works"] == 0
    assert _cached_ids(service) == ["10", "5"]

    # 出了中文版：换上去，算一部新的
    zh = _album(12, "甲", "chinese", date="2025-01-12")
    api.results[TAG] = [zh, ko, ja, old]
    result = _check(service)
    assert result["total_new_works"] == 1 and _ids(result["updated_authors"][0]["new_works"]) == ["12"]
    assert _cached_ids(service) == ["12", "5"]
    assert _check(service)["total_new_works"] == 0

    # 又出了另一个中文版：两个都显示，也算新的；这时再传英语版不算
    zh2, en = _album(13, "甲", "chinese", date="2025-01-13"), _album(14, "甲", "english", date="2025-01-14")
    api.results[TAG] = [en, zh2, zh, ko, ja, old]
    assert _check(service)["total_new_works"] == 1
    assert _cached_ids(service) == ["13", "12", "5"]


def test_old_cache_without_version_info_is_replaced_quietly():
    ja, ko = _album(10, "甲", "japanese"), _album(11, "甲", "korean", date="2025-01-11")
    service = _service(_Api({TAG: [ko, ja]}), _author(search_name=TAG))
    service._cache_manager.store["author_works_日文名"] = [{"id": "11", "title": "甲"}, {"id": "10", "title": "甲"}]
    assert _check(service)["total_new_works"] == 0
    assert _cached_ids(service) == ["10"]


def _big_author(results):
    """标签搜索看不全（还有下一页）的作者。"""
    api = _Api(results)
    search = api.search_albums
    api.search_albums = lambda keyword, **kw: {**search(keyword, **kw), "has_next": keyword == TAG}
    return api, _service(api, _author(search_name=TAG))


ZH = f'{TAG} language:"chinese$"'


def test_chinese_version_far_back_is_found_by_language_tag():
    ru = _album(20, "甲", "russian", date="2025-02-01")
    zh, unrelated = _album(3, "甲", "chinese", date="2023-01-01"), _album(2, "丁", "chinese", date="2022-01-01")
    api, service = _big_author({TAG: [ru], ZH: [zh, unrelated]})
    _check(service)
    assert api.keywords == [TAG, ZH]
    assert _cached_ids(service) == ["3"]
    # 换成了更早的中文版，也不会让下次检查误报
    assert _check(service)["total_new_works"] == 0

    # 之后只看最新一页，以前存的还在
    api.results[ZH] = [_album(21, "戊", "chinese"), zh]
    api.results[TAG] = [_album(22, "丁", "korean", date="2025-03-01"), ru]
    api.keywords.clear()
    _check(service)
    assert api.keywords == [TAG, ZH]
    assert _cached_ids(service) == ["2", "3"]


def test_original_is_found_by_title_once():
    fr = _album(20, "[社] 甲 乙 (原作) [フランス翻訳]", "french", date="2025-02-01")
    ja = _album(3, "[社] 甲 乙 (原作)", "japanese", date="2020-01-01")
    api, service = _big_author({TAG: [fr], f'{TAG} "甲 乙"': [fr, ja]})
    _check(service)
    assert api.keywords == [TAG, ZH, f'{TAG} "甲 乙"']
    assert _cached_ids(service) == ["3"]
    assert _check(service)["total_new_works"] == 0
    assert api.keywords.count(f'{TAG} "甲 乙"') == 1


def test_failed_version_lookup_still_shows_the_work():
    ru = _album(20, "甲乙", "russian")
    api, service = _big_author({TAG: [ru], ZH: RuntimeError("offline"), f'{TAG} "甲乙"': RuntimeError("offline")})
    page = service.get_author_works_paginated("a1", 0, 1, force_refresh=True).data
    assert _ids(page["works"]) == ["20"] and page["search_state"] == "ok"


def test_small_authors_need_no_extra_searches():
    api = _Api({TAG: [_album(1, "甲", "russian")]})
    _check(_service(api, _author(search_name=TAG)))
    assert api.keywords == [TAG]
