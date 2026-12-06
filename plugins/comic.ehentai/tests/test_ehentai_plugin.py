"""E-Hentai 插件离线测试：解析 + Provider 行为（不联网，网络请求被替换成假的响应）。"""
from __future__ import annotations

import sys
from pathlib import Path

import pytest

PLUGIN_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PLUGIN_DIR))

import ehentai_parser as parser  # noqa: E402
import ehentai_ultimate_provider as provider_module  # noqa: E402
from ehentai_ultimate_provider import EhentaiProvider, parse_cookie_value  # noqa: E402

SEARCH_HTML = """
<p class="ip">Found about 15,055 results.</p>
<table class="itg gltc">
<tr><td><a href="https://e-hentai.org/g/3011973/f392129a60/">A</a></td></tr>
<tr><td><a href="https://e-hentai.org/g/3011973/f392129a60/">A again</a></td></tr>
<tr><td><a href="https://e-hentai.org/g/2907351/eb66e96d2b/">B</a></td></tr>
</table>
<a id="unext" href="https://e-hentai.org/?f_search=x&amp;next=2907351">Next</a>
"""

LAST_PAGE_HTML = """<table class="itg"><tr><td><a href="https://e-hentai.org/g/100/abcdef0123/">C</a></td></tr></table>
<span id="unext">Next</span>"""

NO_HITS_HTML = '<div><p style="text-align:center">No hits found</p></div>'

META = {
    "gid": 3011973,
    "token": "f392129a60",
    "title": "(COMIC1&#9734;8) [Number2 (Takuji)] Satsuei no Ato (Love Live!) [Chinese] [Decensored]",
    "title_jpn": "(COMIC1☆8) [Number2 (たくじ)] 撮影の後は好きにしていいよ♪ (ラブライブ!) [中国翻訳] [無修正]",
    "category": "Doujinshi",
    "thumb": "https://ehgt.org/w/00/479/35561-0o0kp578.webp",
    "uploader": "someone",
    "posted": "1722871467",
    "filecount": "10",
    "rating": "4.61",
    "expunged": False,
    "tags": [
        "language:chinese", "language:translated", "parody:love live", "character:eli ayase",
        "group:number2", "artist:ohtomo takuji", "female:stockings", "other:uncensored",
    ],
}


def test_parse_search_page_dedupes_and_reads_cursor():
    parsed = parser.parse_search_page(SEARCH_HTML)
    assert parsed["galleries"] == [(3011973, "f392129a60"), (2907351, "eb66e96d2b")]
    assert parsed["next_cursor"] == "2907351"
    assert parsed["total"] == 15055
    assert parser.parse_search_page(LAST_PAGE_HTML)["next_cursor"] == ""
    assert parser.parse_search_page(NO_HITS_HTML)["galleries"] == []


def test_parse_gallery_id_accepts_ids_and_links():
    assert parser.parse_gallery_id("3011973_f392129a60") == (3011973, "f392129a60")
    assert parser.parse_gallery_id("EH3011973_f392129a60") == (3011973, "f392129a60")
    assert parser.parse_gallery_id("https://exhentai.org/g/3011973/f392129a60/") == (3011973, "f392129a60")
    assert parser.parse_gallery_id("ラブライブ") is None


def test_parse_doujin_title():
    parts = parser.parse_doujin_title("(C91) [Number2 (たくじ)] 撮影の後は好きに (ラブライブ!) [中国翻訳] [無修正]")
    assert parts["event"] == "C91"
    assert parts["circle"] == "Number2"
    assert parts["artist"] == "たくじ"
    assert parts["title"] == "撮影の後は好きに"
    assert parts["parody"] == "ラブライブ!"
    assert parts["markers"] == ["中国翻訳", "無修正"]

    single = parser.parse_doujin_title("[ナカノブリッツ] 巨乳すぎる母娘 [中国翻訳]")
    assert single["artist"] == "ナカノブリッツ" and single["circle"] == ""
    assert single["title"] == "巨乳すぎる母娘" and single["parody"] == ""

    nested = parser.parse_doujin_title("[A] タイトル (ガールズ&パンツァー) [DL版]")
    assert nested["parody"] == "ガールズ&パンツァー" and nested["markers"] == ["DL版"]

    plain = parser.parse_doujin_title("ただのタイトル")
    assert plain["title"] == "ただのタイトル" and plain["artist"] == ""


def test_normalize_gallery_default_tags_are_category_and_language():
    album = parser.normalize_gallery(META, "https://e-hentai.org")
    assert album["album_id"] == "3011973_f392129a60"
    assert album["title"].startswith("(COMIC1☆8) [Number2 (たくじ)]")
    assert album["title_en"].startswith("(COMIC1☆8)")  # HTML 实体被还原
    assert album["author"] == "たくじ"
    assert album["circle"] == "Number2"
    assert album["series"] == "ラブライブ!"
    assert album["event"] == "COMIC1☆8"
    assert album["rating"] == pytest.approx(4.61)
    assert album["pages"] == 10
    assert album["date"] == "2024-08-05"
    assert album["tags"] == ["同人志", "中文"]
    assert album["source_url"] == "https://e-hentai.org/g/3011973/f392129a60/"
    assert "other:uncensored" in album["raw_tags"]


def test_normalize_gallery_content_tags_and_fallbacks():
    meta = dict(META, title_jpn="", title="Plain English Title", tags=["parody:original", "artist:ohtomo takuji", "female:stockings"])
    album = parser.normalize_gallery(meta, "https://exhentai.org", import_content_tags=True)
    assert album["title"] == "Plain English Title"
    assert album["author"] == "Ohtomo Takuji"
    assert album["series"] == ""  # original 不算原作
    assert album["tags"] == ["同人志", "stockings"]
    assert album["source_url"].startswith("https://exhentai.org/g/")
    assert parser.normalize_gallery({"gid": 1, "error": "Key missing"}, "https://e-hentai.org") is None


def test_parse_cookie_value_formats():
    assert parse_cookie_value("ipb_member_id=1; ipb_pass_hash=abc") == {"ipb_member_id": "1", "ipb_pass_hash": "abc"}
    assert parse_cookie_value('{"igneous": "x"}') == {"igneous": "x"}
    assert parse_cookie_value([{"name": "ipb_member_id", "value": "2"}]) == {"ipb_member_id": "2"}


# ---------- Provider（网络替换成假响应） ----------

class _Response:
    def __init__(self, status=200, text="", payload=None):
        self.status_code = status
        self.text = text
        self._payload = payload

    def json(self):
        return self._payload


@pytest.fixture
def fake_net(monkeypatch):
    calls = []
    routes = {}

    def send(self, config, method, url, **kwargs):
        calls.append((method, url, kwargs.get("json")))
        for prefix, response in routes.items():
            if url.startswith(prefix):
                return response(url, kwargs) if callable(response) else response
        raise AssertionError(f"unexpected request {method} {url}")

    monkeypatch.setattr(EhentaiProvider, "_send", send)
    monkeypatch.setattr(provider_module, "_EXPIRED_SESSIONS", set())
    return calls, routes


def _gdata_response(url, kwargs):
    metas = []
    for gid, token in kwargs["json"]["gidlist"]:
        metas.append(dict(META, gid=gid, token=token, title_jpn=f"[作者] 作品{gid}"))
    return _Response(payload={"gmetadata": metas})


def _provider():
    return EhentaiProvider({"plugin": {"id": "comic.ehentai"}}, "")


def test_search_returns_albums_in_page_order(fake_net):
    calls, routes = fake_net
    routes["https://e-hentai.org/?"] = _Response(text=SEARCH_HTML)
    routes[provider_module.API_URL] = _gdata_response

    result = _provider().execute("catalog.search", {"keyword": "ラブライブ", "fast_mode": True}, {}, {})

    assert [album["gid"] for album in result["albums"]] == [3011973, 2907351]
    assert result["albums"][0]["title"] == "[作者] 作品3011973"
    assert result["has_next"] is True
    assert result["total"] == 15055
    assert calls[0][1].startswith("https://e-hentai.org/?f_search=")


def test_search_page_two_follows_cursor(fake_net):
    calls, routes = fake_net

    def page(url, kwargs):
        return _Response(text=LAST_PAGE_HTML if "next=" in url else SEARCH_HTML)

    routes["https://e-hentai.org/?"] = page
    routes[provider_module.API_URL] = _gdata_response

    result = _provider().execute("catalog.search", {"keyword": "x", "page": 2}, {}, {})

    assert [album["gid"] for album in result["albums"]] == [100]
    assert result["has_next"] is False
    assert "next=2907351" in calls[1][1]


def test_detail_by_album_id(fake_net):
    _, routes = fake_net
    routes[provider_module.API_URL] = _gdata_response
    result = _provider().execute("catalog.detail", {"album_id": "3011973_f392129a60"}, {}, {})
    assert result["albums"][0]["album_id"] == "3011973_f392129a60"
    with pytest.raises(ValueError):
        _provider().execute("catalog.detail", {"album_id": "nope"}, {}, {})


def test_exhentai_blank_page_marks_cookie_expired_and_falls_back(fake_net):
    calls, routes = fake_net
    routes["https://exhentai.org/?"] = _Response(text="")
    routes["https://e-hentai.org/?"] = _Response(text=SEARCH_HTML)
    routes[provider_module.API_URL] = _gdata_response
    config = {"use_exhentai": True, "cookies": "ipb_member_id=1; ipb_pass_hash=abc; igneous=z"}
    provider = _provider()

    assert provider.get_query_status(config)["session_cookie_expired"] is False
    result = provider.execute("catalog.search", {"keyword": "x", "fast_mode": True}, {}, config)

    assert result["albums"]
    assert calls[0][1].startswith("https://exhentai.org/")
    assert calls[1][1].startswith("https://e-hentai.org/")
    status = provider.get_query_status(config)
    assert status["session_cookie_expired"] is True
    assert len(status["session_fingerprint"]) == 12
    assert "失效" in status["message"]
    # 之后直接走 e-hentai，不再白打一次 exhentai
    provider.execute("catalog.search", {"keyword": "y", "fast_mode": True}, {}, config)
    assert calls[-2][1].startswith("https://e-hentai.org/")


def test_exhentai_without_login_uses_ehentai(fake_net):
    calls, routes = fake_net
    routes["https://e-hentai.org/?"] = _Response(text=NO_HITS_HTML)
    result = _provider().execute("catalog.search", {"keyword": "x"}, {}, {"use_exhentai": True})
    assert result["albums"] == []
    assert calls[0][1].startswith("https://e-hentai.org/")
    status = _provider().get_query_status({"use_exhentai": True})
    assert status["session_cookie_expired"] is False and "e-hentai" in status["message"]


def test_disabled_plugin_refuses_queries():
    with pytest.raises(RuntimeError):
        _provider().execute("catalog.search", {"keyword": "x"}, {}, {"enabled": False})
    assert _provider().execute("health.query.status", {}, {}, {"enabled": False})["configured"] is False


def test_public_config_hides_cookies():
    public = _provider().serialize_public_config({"cookies": "ipb_member_id=1; ipb_pass_hash=abc"})
    assert public["cookies"] == ""
    assert public["has_session_cookie"] is True
    assert "ipb_pass_hash" in public["cookie_keys"]
