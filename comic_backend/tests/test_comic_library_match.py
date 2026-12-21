from types import SimpleNamespace

from application.author_work_versions import language_name
from application.comic_library_match import build_local_index, find_local_comic
from application.recommendation_app_service import RecommendationAppService
from domain.recommendation import Recommendation
from test_author_search_name import _Api, _author, _service


def _comic(comic_id, title, **kwargs):
    defaults = {"title_jp": "", "author": "", "author_alias": "", "source_page_url": "", "is_deleted": False}
    return SimpleNamespace(id=comic_id, title=title, **{**defaults, **kwargs})


def _find(comics, **item):
    return find_local_comic(build_local_index(comics), item)


def test_folder_title_matches_any_language_version():
    local = _comic("LOCAL1", "[2023.06] 僕は大好きなお母さんを孕ませたい。 [个人汉化]", author="北極ホタル")
    assert _find([local], id="1_0123456789", title="[北極ホタル] 僕は大好きなお母さんを孕ませたい。[英訳]") == "LOCAL1"
    assert _find([local], id="1_0123456789", title="[北極ホタル] 僕は大好きなお母さんを孕ませたい。2 [英訳]") == ""


def test_short_titles_need_the_same_author():
    local = _comic("LOCAL1", "(C99) BUNNY 4 U [汉化]", author="クレスタ", author_alias="呉マサヒロ")
    assert _find([local], id="x", title="[クレスタ (呉マサヒロ)] BUNNY 4 U") == "LOCAL1"
    assert _find([local], id="x", title="BUNNY 4 U", author="呉マサヒロ") == "LOCAL1"
    assert _find([local], id="x", title="[别人] BUNNY 4 U") == ""


def test_source_page_and_same_id_match():
    local = _comic("LOCAL1", "完全不同的名字", source_page_url="https://e-hentai.org/g/123/abcdefabcd/")
    assert _find([local], id="EH123_abcdefabcd", title="Romaji") == "LOCAL1"
    assert _find([_comic("JM55", "名字")], id="JM55", title="别的") == "JM55"


def test_wrong_volume_from_metadata_lookup_is_not_trusted():
    # 补全信息时把第 2 卷的标题和来源页填给了第 1 卷
    local = _comic("LOCAL1", "[2022.03] 夏の海の家族旅行", author="A",
                   title_jp="[A] 夏の海の家族旅行 2", source_page_url="https://e-hentai.org/g/200/abcdefabcd/")
    assert _find([local], id="200_abcdefabcd", title="[A] 夏の海の家族旅行 2") == ""
    assert _find([local], id="100_abcdefabcd", title="[A] 夏の海の家族旅行") == "LOCAL1"


def test_recycle_bin_is_ignored():
    local = _comic("LOCAL1", "僕は大好きなお母さん", is_deleted=True, source_page_url="https://e-hentai.org/g/1/abcdefabcd/")
    assert _find([local], id="1_abcdefabcd", title="僕は大好きなお母さん") == ""


def test_language_name():
    assert language_name({"raw_tags": ["language:chinese", "language:translated"]}) == "中文"
    assert language_name({"raw_tags": ["language:korean", "language:translated"]}) == "韩语"
    assert language_name({"raw_tags": ["language:textless narrative"], "title": "本"}) == "无文字"
    assert language_name({"raw_tags": ["artist:a"], "title": "本"}) == "日语"
    assert language_name({"raw_tags": ["artist:a"], "title": "本 [英訳]"}) == "英语"
    # 网站没有语言标签、标题也没写，就不猜
    assert language_name({"title": "本"}) == ""


def test_subscription_works_carry_language_date_and_local_presence():
    album = {"album_id": "12_0123456789", "title": "[作者] 僕は大好きなお母さん [中国翻訳]", "date": "2026-05-20",
             "raw_tags": ["language:chinese"]}
    service = _service(_Api({"日文名": [album]}), _author())
    comics = [_comic("LOCAL1", "[2023.06] 僕は大好きなお母さん")]
    service._comic_repo = SimpleNamespace(get_all=lambda: comics)
    work = service.get_author_works_paginated("a1", 0, 10, force_refresh=True).data["works"][0]
    assert (work["language"], work["date"]) == ("中文", "2026-05-20")
    assert work["library_presences"] == [{"source": "local", "id": "LOCAL1"}]


def test_comic_search_results_marked_by_album_id_and_title():
    service = _service(_Api({}), _author())
    service._comic_repo = SimpleNamespace(get_all=lambda: [_comic("LOCAL1", "[2023.06] 僕は大好きなお母さん")])
    service._recommendation_repo = SimpleNamespace(get_all=lambda: [])
    result = service.annotate_search_results([
        {"album_id": "12_0123456789", "title": "[作者] 僕は大好きなお母さん [中国翻訳]"},
        {"album_id": "13_0123456789", "title": "完全不同的本子"},
    ])
    assert result[0]["library_presences"] == [{"source": "local", "id": "LOCAL1"}]
    assert "library_presence" not in result[1]


def test_preview_item_keeps_language_and_date_and_is_marked():
    rec = Recommendation.from_dict({"id": "EH12_0123456789", "title": "僕は大好きなお母さん", "language": "韩语", "date": "2026-05-20"})
    rec = Recommendation.from_dict(rec.to_dict())
    service = RecommendationAppService.__new__(RecommendationAppService)
    service._comic_repo = SimpleNamespace(get_all=lambda: [_comic("LOCAL1", "僕は大好きなお母さん")])
    card = service._recommendation_to_card_dict(rec)
    service._annotate_local_presence([card])
    assert (card["language"], card["date"]) == ("韩语", "2026-05-20")
    assert card["library_presence"] == {"source": "local", "id": "LOCAL1"}
    # 以前导入的没记语言，标题里写了就显示
    assert service._recommendation_to_card_dict(Recommendation(id="x", title="本 [中国翻訳]"))["language"] == "中文"
