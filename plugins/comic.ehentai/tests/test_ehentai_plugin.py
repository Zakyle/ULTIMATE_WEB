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
    def __init__(self, status=200, text="", payload=None, headers=None):
        self.status_code = status
        self.headers = headers or {}
        self.text = text
        self._payload = payload

    def json(self):
        return self._payload


@pytest.fixture
def fake_net(monkeypatch):
    calls = []
    routes = {}

    def send(self, config, method, url, **kwargs):
        calls.append((method, url, kwargs.get("json"), kwargs))
        for prefix, response in routes.items():
            if url.startswith(prefix):
                return response(url, kwargs) if callable(response) else response
        raise AssertionError(f"unexpected request {method} {url}")

    monkeypatch.setattr(EhentaiProvider, "_send", send)
    monkeypatch.setattr(provider_module, "_EXPIRED_SESSIONS", set())
    monkeypatch.setattr(provider_module, "_MIRROR_DOWN", {})
    monkeypatch.setattr(provider_module, "_BLOCKED_UNTIL", {})
    monkeypatch.setattr(provider_module.time, "sleep", lambda _seconds: None)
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


BAN_PAGE = (
    "Your IP address has been temporarily banned for excessive pageloads which indicates that you are using "
    "automated mirroring/harvesting software. The ban expires in 59 minutes and 30 seconds"
)


def test_ban_seconds():
    assert provider_module.ban_seconds(BAN_PAGE) == 3570
    assert provider_module.ban_seconds("temporarily banned ... The ban expires in 1 day and 2 hours") == 93600
    assert provider_module.ban_seconds("temporarily banned") == provider_module.BLOCKED_RETRY_AFTER
    assert provider_module.ban_seconds(SEARCH_HTML) == 0


def test_ban_page_stops_further_requests_until_it_expires(fake_net, monkeypatch):
    calls, routes = fake_net
    clock = [1000.0]
    monkeypatch.setattr(provider_module.time, "monotonic", lambda: clock[0])
    routes["https://e-hentai.org/?"] = _Response(text=BAN_PAGE)
    routes[provider_module.API_URL] = _gdata_response
    provider = _provider()

    with pytest.raises(provider_module.BlockedError, match="60 分钟") as caught:
        provider.execute("catalog.search", {"keyword": "x", "fast_mode": True}, {}, {})
    assert caught.value.retry_after_seconds == 3570
    for _ in range(5):
        with pytest.raises(provider_module.BlockedError):
            provider.execute("catalog.search", {"keyword": "y", "fast_mode": True}, {}, {})
    assert len(calls) == 1
    # 只是网页被封，元数据接口没被封，照样能查
    assert provider.execute("catalog.detail", {"album_id": "3011973_f392129a60"}, {}, {})["albums"]

    clock[0] += 3571
    routes["https://e-hentai.org/?"] = _Response(text=SEARCH_HTML)
    assert provider.execute("catalog.search", {"keyword": "z", "fast_mode": True}, {}, {})["albums"]


def test_repeated_429_is_treated_as_blocked(fake_net):
    calls, routes = fake_net
    routes["https://e-hentai.org/?"] = _Response(status=429)
    with pytest.raises(provider_module.BlockedError):
        _provider().execute("catalog.search", {"keyword": "x", "fast_mode": True}, {}, {})
    tried = len(calls)
    with pytest.raises(provider_module.BlockedError):
        _provider().execute("catalog.search", {"keyword": "x", "fast_mode": True}, {}, {})
    assert len(calls) == tried


def test_cover_is_saved_as_jpeg(fake_net, tmp_path, monkeypatch):
    import io

    from PIL import Image

    _, routes = fake_net
    routes[provider_module.API_URL] = _gdata_response
    source = io.BytesIO()
    Image.new("RGBA", (20, 30), (255, 0, 0, 255)).save(source, "WEBP")
    image = _Response()
    image.content = source.getvalue()
    asked = []
    monkeypatch.setattr(EhentaiProvider, "_resource_request", lambda _self, _config, url: asked.append(url) or image)
    target = tmp_path / "covers" / "3011973_f392129a60.jpg"
    result = _provider().execute(
        "asset.cover.fetch", {"album_id": "3011973_f392129a60", "save_path": str(target)}, {}, {}
    )
    assert result["success"] and asked == [META["thumb"]]
    with Image.open(target) as saved:
        assert (saved.format, saved.size) == ("JPEG", (20, 30))
    assert [path.name for path in target.parent.iterdir()] == [target.name]


MIRROR = "https://mirror.example"
MIRROR_HTML = """<form><input type="text" name="f_search"></form>
<a href="/g/3011973/f392129a60/">A</a><a href='/g/2907351/eb66e96d2b/'>B</a>
<a id="unext" href="/?f_search=x&amp;next=2907351">Next</a>"""
LOGIN = {"use_exhentai": True, "cookies": "ipb_member_id=1; ipb_pass_hash=abc; igneous=z"}


def test_mirror_address_formats():
    assert provider_module.normalize_mirror("mirror.example/") == MIRROR
    assert provider_module.normalize_mirror("https://Mirror.Example/?f_search=x") == MIRROR
    assert provider_module.normalize_mirror("http://mirror.example:8080/a") == "http://mirror.example:8080"
    for value in ("", "nonsense", "ftp://mirror.example", "https://exhentai.org/", "https://a.b:port"):
        assert provider_module.normalize_mirror(value) == ""


def test_links_from_any_mirror_are_accepted():
    assert parser.parse_gallery_id(f"{MIRROR}/g/3011973/f392129a60/") == (3011973, "f392129a60")
    parsed = parser.parse_search_page(MIRROR_HTML)
    assert parsed["galleries"] == [(3011973, "f392129a60"), (2907351, "eb66e96d2b")]
    assert parsed["next_cursor"] == "2907351"


def test_mirror_search_never_gets_login_cookies(fake_net):
    calls, routes = fake_net
    routes[MIRROR] = _Response(text=MIRROR_HTML)
    routes[provider_module.API_URL] = _gdata_response
    config = {**LOGIN, "mirror_url": MIRROR}
    result = _provider().execute("catalog.search", {"keyword": "x", "fast_mode": True}, {}, config)
    assert [album["gid"] for album in result["albums"]] == [3011973, 2907351]
    assert result["has_next"] is True
    assert calls[0][1].startswith(f"{MIRROR}/?f_search=x")
    assert "cookies" not in calls[0][3] and "Cookie" not in str(calls[0][3])
    assert calls[0][3]["allow_redirects"] is False
    # 来源页仍是官方地址
    assert result["albums"][0]["source_url"].startswith("https://exhentai.org/g/")
    assert _provider().get_query_status(config)["site"] == MIRROR


def _assert_falls_back(fake_net, response, reason):
    calls, routes = fake_net
    routes[MIRROR] = response
    routes["https://e-hentai.org/?"] = _Response(text=SEARCH_HTML)
    routes[provider_module.API_URL] = _gdata_response
    config = {"mirror_url": MIRROR}
    for _ in range(2):
        assert _provider().execute("catalog.search", {"keyword": "x", "fast_mode": True}, {}, config)["albums"]
    # 第二次不再白等镜像
    assert sum(call[1].startswith(MIRROR) for call in calls) == 1
    status = _provider().get_query_status(config)
    assert status["configured"] is True and status["site"] == "https://e-hentai.org"
    assert reason in status["message"]


def test_mirror_redirect_falls_back_to_official_site(fake_net):
    _assert_falls_back(fake_net, _Response(302, headers={"location": "https://chat.example"}), "chat.example")


def test_mirror_wrong_page_falls_back_to_official_site(fake_net):
    _assert_falls_back(fake_net, _Response(text="<html>login</html>"), "不是 E-Hentai 搜索页")


def test_mirror_network_error_falls_back_to_official_site(fake_net):
    def broken(url, kwargs):
        raise OSError("timeout")

    _assert_falls_back(fake_net, broken, "timeout")


def test_probe_checks_mirror_again(fake_net):
    calls, routes = fake_net
    config = {"mirror_url": MIRROR}
    routes[MIRROR] = _Response(503)
    assert _provider().execute("health.query.status", {"probe": True}, {}, config)["mirror_problem"] == "HTTP 503"
    routes[MIRROR] = _Response(text=MIRROR_HTML)
    # 平时的状态检查不联网
    assert _provider().execute("health.query.status", {}, {}, config)["mirror_problem"] == "HTTP 503"
    assert len(calls) == 1
    assert _provider().execute("health.query.status", {"probe": True}, {}, config)["mirror_problem"] == ""


def test_disabled_plugin_refuses_queries():
    with pytest.raises(RuntimeError):
        _provider().execute("catalog.search", {"keyword": "x"}, {}, {"enabled": False})
    assert _provider().execute("health.query.status", {}, {}, {"enabled": False})["configured"] is False


def test_public_config_hides_cookies():
    public = _provider().serialize_public_config({"cookies": "ipb_member_id=1; ipb_pass_hash=abc"})
    assert public["cookies"] == ""
    assert public["has_session_cookie"] is True
    assert "ipb_pass_hash" in public["cookie_keys"]
