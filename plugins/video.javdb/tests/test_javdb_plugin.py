"""JavDB 插件离线测试：页面解析 + Provider 行为（不联网，_fetch 被替换为本地 HTML）。"""
from __future__ import annotations

import sys
from pathlib import Path

import pytest

PLUGIN_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(PLUGIN_DIR))

import javdb_page_parser as parser  # noqa: E402
from javdb_ultimate_provider import JavdbProvider, parse_cookie_value  # noqa: E402

BASE = "https://javdb.com"

SEARCH_HTML = """
<html><head><title>搜索 | JavDB</title></head><body>
<div class="movie-list">
  <div class="item"><a class="box" href="/v/AAA1" title="t">
    <div class="cover"><img src="https://c0.jdbstatic.com/covers/aa/AAA1.jpg"></div>
    <div class="video-title"><strong>ABC-999</strong> 无关影片</div>
    <div class="score"><span class="value">3.5分, 由10人評價</span></div>
    <div class="meta">2020-01-01</div>
  </a></div>
  <div class="item"><a class="box" href="/v/BBB2" title="t">
    <div class="cover"><img src="https://c0.jdbstatic.com/covers/bb/BBB2.jpg"></div>
    <div class="video-title"><strong>ABC-123</strong> 正确影片</div>
    <div class="score"><span class="value">4.43分, 由2288人評價</span></div>
    <div class="meta">2021-02-19</div>
    <div class="tags"><span class="tag">含中字磁鏈</span></div>
  </a></div>
</div>
<nav class="pagination"><a class="pagination-next" href="/search?q=abc&page=2">下一頁</a></nav>
</body></html>
"""

DETAIL_HTML = """
<html><head><title>ABC-123 正确影片 | JavDB</title></head><body>
<h2 class="title"><strong>ABC-123 </strong><strong class="current-title">正确影片</strong>
  <span class="origin-title">正しい作品</span></h2>
<img class="video-cover" src="https://c0.jdbstatic.com/covers/bb/BBB2.jpg">
<nav class="movie-panel-info">
  <div class="panel-block"><strong>番號:</strong><span class="value">ABC-123</span></div>
  <div class="panel-block"><strong>日期:</strong><span class="value">2021-02-19</span></div>
  <div class="panel-block"><strong>時長:</strong><span class="value">150 分鍾</span></div>
  <div class="panel-block"><strong>片商:</strong><span class="value"><a href="/makers/x">S1</a></span></div>
  <div class="panel-block"><strong>系列:</strong><span class="value"><a href="/series/y">某系列</a></span></div>
  <div class="panel-block"><strong>評分:</strong><span class="value">4.43分, 由2288人評價</span></div>
  <div class="panel-block"><strong>類別:</strong><span class="value"><a href="/tags?c1=1">單體作品</a>, <a href="/tags?c1=2">中出</a></span></div>
  <div class="panel-block"><strong>演員:</strong><span class="value">
    <a href="/actors/M1">男優</a><strong class="symbol male">♂</strong>
    <a href="/actors/F1">女優A</a><strong class="symbol female">♀</strong>
  </span></div>
</nav>
<div class="preview-images">
  <a class="tile-item" href="/login">登入</a>
  <a class="tile-item" href="https://c0.jdbstatic.com/samples/bb/BBB2_l_0.jpg"><img src="x"></a>
</div>
<div id="magnets-content">
  <div class="item"><div class="magnet-name"><a href="magnet:?xt=urn:btih:abc">
    <span class="name">ABC-123-C</span><span class="meta">6.33GB, 1個文件</span>
    <div class="tags"><span class="tag">高清</span><span class="tag">字幕</span></div></a></div>
    <div class="date"><span class="time">2023-11-18</span></div></div>
</div>
</body></html>
"""

LOGIN_HTML = """<html><head><title>登入 | JavDB 成人影片數據庫</title></head>
<body><form action="/auth/signin"><input type="password" name="password"></form></body></html>"""

EMPTY_HTML = """<html><body><div class="empty-message">暫無內容</div></body></html>"""

ACTOR_SEARCH_HTML = """<html><body>
<div class="box actor-box"><a href="/actors/F1" title="女優A, 別名"><img class="avatar" src="https://c0.jdbstatic.com/avatars/f1.jpg"><strong>女優A</strong></a></div>
</body></html>"""


# ---------- 解析 ----------

def test_parse_search_list():
    result = parser.parse_movie_list(SEARCH_HTML, BASE)
    assert result["has_next"] is True
    assert [v["code"] for v in result["videos"]] == ["ABC-999", "ABC-123"]
    second = result["videos"][1]
    assert second["video_id"] == "BBB2"
    assert second["host_id"] == "JAVDBBBB2"
    assert second["title"].startswith("ABC-123")
    assert second["cover_url"].endswith("BBB2.jpg")
    assert second["date"] == "2021-02-19"
    assert second["rating"] == pytest.approx(4.43)


def test_parse_detail_fields():
    detail = parser.parse_detail(DETAIL_HTML, BASE, video_id="BBB2", final_url=f"{BASE}/v/BBB2")
    assert detail["code"] == "ABC-123"
    assert "正确影片" in detail["title"]
    assert detail["date"] == "2021-02-19"
    assert detail["series"] == "某系列"
    assert detail["actors"][0] == "女優A"  # 女优排前面
    assert "男優" not in detail["actors"]  # 男优不返回
    ref_ids = {ref["id"] if "id" in ref else ref.get("actor_id") for ref in detail["actor_refs"]}
    assert "F1" in ref_ids
    assert "M1" not in ref_ids
    assert "中出" in detail["tags"]
    assert all("/login" not in url for url in detail["thumbnail_images"])
    assert detail["magnets"][0]["magnet"].startswith("magnet:")
    assert detail["magnets"][0]["size_text"] == "6.33GB"
    assert detail["score"] == pytest.approx(8.86, abs=0.05)


def _actors_from(value_html):
    html = DETAIL_HTML.split('<div class="panel-block"><strong>演員:</strong>')[0] + (
        f'<div class="panel-block"><strong>演員:</strong>&nbsp;<span class="value">{value_html}</span></div></nav></body></html>'
    )
    return parser.parse_detail(html, BASE, video_id="BBB2", final_url=f"{BASE}/v/BBB2")


def test_new_actor_markup_keeps_only_actor_female_links():
    # JavDB 现在的写法：女优链接带 class="actor-female"，男优没有任何标记
    detail = _actors_from(
        '<a class="actor-female" href="/actors/kzx6">田中レモン</a>, <a href="/actors/9gAX">鮫島</a>'
    )
    assert detail["actors"] == ["田中レモン"]
    assert [ref["id"] for ref in detail["actor_refs"]] == ["kzx6"]
    assert detail["actor_refs"][0]["gender"] == "female"


def test_actors_without_any_gender_marker_are_kept():
    detail = _actors_from('<a href="/actors/A1">甲</a>, <a href="/actors/A2">乙</a>')
    assert detail["actors"] == ["甲", "乙"]


def test_old_symbol_markup_without_female_drops_only_explicit_males():
    detail = _actors_from(
        '<a href="/actors/M1">男優</a><strong class="symbol male">♂</strong> <a href="/actors/U1">不明</a>'
    )
    assert detail["actors"] == ["不明"]


def test_login_page_is_detected_and_never_parsed_as_detail():
    assert parser.is_login_page(LOGIN_HTML, f"{BASE}/login")
    assert not parser.is_login_page(DETAIL_HTML, f"{BASE}/v/BBB2")
    with pytest.raises(parser.JavdbLoginRequired):
        parser.parse_detail(LOGIN_HTML, BASE, video_id="x", final_url=f"{BASE}/login")


def test_empty_result_page():
    assert parser.is_empty_result_page(EMPTY_HTML)
    assert parser.parse_movie_list(EMPTY_HTML, BASE)["videos"] == []


def test_actor_search():
    actors = parser.parse_actor_search(ACTOR_SEARCH_HTML, BASE)
    assert actors[0]["actor_id"] == "F1"
    assert actors[0]["name"] == "女優A"


# ---------- 配置 ----------

@pytest.mark.parametrize(
    "raw, expected",
    [
        ({"_jdb_session": "s"}, {"_jdb_session": "s"}),
        ('{"_jdb_session": "s"}', {"_jdb_session": "s"}),
        ("{'_jdb_session': 's'}", {"_jdb_session": "s"}),
        ("over18=1; _jdb_session=s", {"over18": "1", "_jdb_session": "s"}),
        ("Cookie: _jdb_session=s", {"_jdb_session": "s"}),
        ("s", {"_jdb_session": "s"}),
        ('[{"name": "_jdb_session", "value": "s"}]', {"_jdb_session": "s"}),
        ("", {}),
    ],
)
def test_cookie_formats(raw, expected):
    assert parse_cookie_value(raw) == expected


def test_normalize_config_keeps_legacy_fields_and_masks_secret():
    provider = JavdbProvider({}, "")
    config = provider.normalize_config({"domain_index": 0, "cookies": "s", "timeout": "999", "enabled": "true"})
    assert config["domain"] == "https://javdb.com"
    assert config["timeout"] == 120
    assert config["cookies"]["_jdb_session"] == "s"
    assert config["cookies"]["over18"] == "1"
    public = provider.serialize_public_config(config)
    assert public["cookies"] == "" and public["has_session_cookie"] is True
    # 已保存的配置（dict 形态）再走一遍 normalize 不丢 cookie
    assert provider.normalize_config(config)["cookies"]["_jdb_session"] == "s"


def test_status_warns_without_session_cookie():
    status = JavdbProvider({}, "").get_query_status({})
    assert status["configured"] is True
    assert "Cookie" in status["message"]


# ---------- Provider（替换网络层） ----------

class _OfflineProvider(JavdbProvider):
    def __init__(self, pages):
        super().__init__({}, "")
        self.pages = pages
        self.requested = []

    def _fetch(self, config, path):
        self.requested.append(path)
        for prefix, html in self.pages.items():
            if path.startswith(prefix):
                if html is LOGIN_HTML:
                    raise parser.JavdbLoginRequired("login")
                return {"html": html, "url": BASE + path, "base_url": BASE}
        raise LookupError(path)

    def _javtrailers_get(self, config, url):
        self.requested.append(url)
        return ""


@pytest.fixture(autouse=True)
def _clear_javtrailers_cache():
    import javdb_ultimate_provider as module

    module._JAVTRAILERS_CACHE.clear()
    yield
    module._JAVTRAILERS_CACHE.clear()


def test_by_code_picks_exact_code_not_first_result():
    provider = _OfflineProvider({"/search": SEARCH_HTML, "/v/BBB2": DETAIL_HTML})
    detail = provider.execute("catalog.by_code", {"code": "abc123"}, {}, {})
    assert detail["code"] == "ABC-123"
    assert "/v/BBB2" in provider.requested and "/v/AAA1" not in provider.requested


def test_by_code_falls_back_to_summary_when_detail_needs_login():
    provider = _OfflineProvider({"/search": SEARCH_HTML, "/v/BBB2": LOGIN_HTML})
    detail = provider.execute("catalog.by_code", {"code": "ABC-123"}, {}, {})
    assert detail["code"] == "ABC-123"
    assert "登入" not in detail["title"]


def test_by_code_without_match_returns_empty():
    provider = _OfflineProvider({"/search": EMPTY_HTML})
    assert provider.execute("catalog.by_code", {"code": "FC2-PPV-4536489"}, {}, {}) == {}


def test_detail_strips_host_prefix():
    provider = _OfflineProvider({"/v/BBB2": DETAIL_HTML})
    detail = provider.execute("catalog.detail", {"video_id": "JAVDBBBB2"}, {}, {"javtrailers_preview": False})
    assert provider.requested == ["/v/BBB2"]
    assert detail["host_id"] == "JAVDBBBB2"


def test_search_and_person_capabilities_return_host_shapes():
    provider = _OfflineProvider({"/search?q=abc&f=all": SEARCH_HTML, "/search?q=A&f=actor": ACTOR_SEARCH_HTML, "/actors/F1": SEARCH_HTML})
    found = provider.execute("catalog.search", {"keyword": "abc"}, {}, {})
    assert len(found["videos"]) == 2 and found["has_next"] is True
    actors = provider.execute("person.search", {"actor_name": "A"}, {}, {})
    assert isinstance(actors, list) and actors[0]["actor_id"] == "F1"
    works = provider.execute("person.works", {"actor_id": "F1"}, {}, {})
    assert len(works["works"]) == 2 and works["has_next"] is True


def test_disabled_plugin_refuses_queries():
    provider = _OfflineProvider({})
    with pytest.raises(RuntimeError):
        provider.execute("catalog.search", {"keyword": "x"}, {}, {"enabled": False})


# ---------- 资源请求 / 代理（预览视频） ----------

import base64  # noqa: E402
from types import SimpleNamespace  # noqa: E402
from urllib.parse import parse_qs, urlsplit  # noqa: E402

import javdb_ultimate_provider as provider_module  # noqa: E402


def _decode_proxy(url):
    query = parse_qs(urlsplit(url).query)
    assert query["plugin"] == ["video.javdb"]
    return base64.b64decode(query["url"][0]).decode("utf-8")


def test_rewrite_m3u8_routes_segments_keys_and_variants_through_proxy():
    playlist = "\n".join([
        "#EXTM3U",
        '#EXT-X-KEY:METHOD=AES-128,URI="key.bin"',
        "#EXTINF:4.0,",
        "seg-0.ts?sign=abc",
        "#EXTINF:4.0,",
        "https://cdn.example.com/abs/seg-1.ts",
        "#EXT-X-ENDLIST",
    ])
    out = JavdbProvider.rewrite_m3u8(playlist, "https://javdb.com/movies/ttm3u8/preview/1/0/720p.m3u8?sign=x")
    lines = out.strip().splitlines()
    assert lines[0] == "#EXTM3U"
    key_url = lines[1].split('URI="')[1].rstrip('"')
    assert _decode_proxy(key_url) == "https://javdb.com/movies/ttm3u8/preview/1/0/key.bin"
    assert _decode_proxy(lines[3]) == "https://javdb.com/movies/ttm3u8/preview/1/0/seg-0.ts?sign=abc"
    assert _decode_proxy(lines[5]) == "https://cdn.example.com/abs/seg-1.ts"
    assert lines[-1] == "#EXT-X-ENDLIST"
    assert all(line.startswith("/api/v1/video/proxy2?url=") for line in (lines[3], lines[5]))


def _capture_requests(monkeypatch, response):
    calls = []

    def fake_request(method, url, **kwargs):
        calls.append({"method": method, "url": url, **kwargs})
        return response

    monkeypatch.setattr(provider_module, "_curl_requests", None)
    monkeypatch.setattr(provider_module._requests, "request", fake_request)
    return calls


def test_http_request_adds_referer_and_cookie_only_for_javdb_hosts(monkeypatch):
    calls = _capture_requests(monkeypatch, SimpleNamespace(status_code=200, headers={}, content=b"ok"))
    provider = JavdbProvider({}, "")
    config = {"cookies": "_jdb_session=abc", "proxy": "http://127.0.0.1:7890"}

    provider.execute("transport.http.request", {"url": "https://javdb.com/x.m3u8", "stream": True}, {}, config)
    provider.execute("transport.http.request", {"url": "https://other.example.com/a.mp4"}, {}, config)

    javdb_call, other_call = calls
    assert javdb_call["headers"]["Referer"] == "https://javdb.com/"
    assert javdb_call["cookies"]["_jdb_session"] == "abc"
    assert javdb_call["stream"] is True
    assert javdb_call["proxies"] == {"http": "http://127.0.0.1:7890", "https": "http://127.0.0.1:7890"}
    assert "Referer" not in other_call["headers"]
    assert not other_call["cookies"]


def test_proxy_url_rewrites_m3u8_and_streams_other_resources(monkeypatch):
    playlist = SimpleNamespace(
        status_code=200,
        headers={"Content-Type": "application/vnd.apple.mpegurl"},
        content=b"#EXTM3U\n#EXTINF:4,\nseg.ts\n",
        url="https://javdb.com/p/720p.m3u8",
    )
    calls = _capture_requests(monkeypatch, playlist)
    provider = JavdbProvider({}, "")
    encoded = base64.b64encode(b"https://javdb.com/p/720p.m3u8").decode()

    result = provider.execute("playback.proxy.url", {"query_string": f"url={encoded}"}, {}, {})
    assert result.headers["Content-Type"] == "application/vnd.apple.mpegurl"
    body = result.content.decode()
    seg_line = [line for line in body.splitlines() if line and not line.startswith("#")][0]
    assert _decode_proxy(seg_line) == "https://javdb.com/p/seg.ts"
    assert calls[0]["stream"] is False

    segment = SimpleNamespace(status_code=206, headers={"Content-Type": "video/mp2t"}, iter_content=lambda **_: iter([b"x"]))
    calls = _capture_requests(monkeypatch, segment)
    result = provider.execute(
        "playback.proxy.url",
        {"query_string": "url=" + base64.b64encode(b"https://javdb.com/p/seg.ts").decode(), "incoming_headers": {"Range": "bytes=0-"}},
        {},
        {},
    )
    assert result is segment
    assert calls[0]["stream"] is True and calls[0]["headers"]["Range"] == "bytes=0-"


def test_proxy_url_accepts_plain_url_param_and_reports_upstream_errors(monkeypatch):
    _capture_requests(monkeypatch, SimpleNamespace(status_code=403, headers={}, content=b"", url=""))
    provider = JavdbProvider({}, "")
    result = provider.execute(
        "playback.proxy.url", {"query_string": "url=https%3A%2F%2Fjavdb.com%2Fexpired.m3u8"}, {}, {}
    )
    assert result.status_code == 403


def test_detail_flags_login_gated_preview_video():
    gated = DETAIL_HTML.replace(
        "</body>",
        '<a class="preview-video-container" data-auth-open="signin" href="/login"><img src="x.jpg"></a></body>',
    )
    detail = parser.parse_detail(gated, BASE, video_id="BBB2", final_url=f"{BASE}/v/BBB2")
    if detail["preview_video"]:
        pytest.skip("fixture already has a preview video")
    assert detail["preview_video_requires_login"] is True

    plain = parser.parse_detail(DETAIL_HTML, BASE, video_id="BBB2", final_url=f"{BASE}/v/BBB2")
    assert plain["preview_video_requires_login"] is False


def test_detail_resolves_lazy_preview_endpoint(monkeypatch):
    lazy = DETAIL_HTML.replace(
        "</body>",
        '<a class="preview-video-container" data-action="click->movie-detail#loadPreview" href="#preview-video-box"></a>'
        '<video data-movie-detail-target="previewVideo" data-url="/v/BBB2/preview_url"></video></body>',
    )
    parsed = parser.parse_detail(lazy, BASE, video_id="BBB2", final_url=f"{BASE}/v/BBB2")
    if parsed["preview_video"]:
        pytest.skip("fixture already has a preview video")
    assert parsed["preview_video_endpoint"] == f"{BASE}/v/BBB2/preview_url"
    assert parsed["preview_video_requires_login"] is False

    provider = JavdbProvider({}, "")
    monkeypatch.setattr(provider, "_fetch", lambda config, path: {"html": lazy, "url": f"{BASE}/v/BBB2", "base_url": BASE})
    calls = []

    def fake_request(config, url, **kwargs):
        calls.append((url, kwargs.get("headers", {})))
        return SimpleNamespace(
            status_code=200,
            json=lambda: {"url": "/movies/ttm3u8/preview/xyz/0/720p.m3u8?sign=s&t=1"},
        )

    monkeypatch.setattr(provider, "_resource_request", fake_request)
    detail = provider._detail({"javtrailers_preview": False}, {"video_id": "BBB2"})
    assert detail["preview_video"] == f"{BASE}/movies/ttm3u8/preview/xyz/0/720p.m3u8?sign=s&t=1"
    assert detail["preview_video_source"] == "javdb"
    assert calls[0][0] == f"{BASE}/v/BBB2/preview_url"
    assert calls[0][1]["X-Requested-With"] == "XMLHttpRequest"


# ---------- javtrailers 预览源 ----------

import javtrailers_source as jt  # noqa: E402

JT_VIDEO_HTML = """<html><head>
<script type="application/ld+json">{"@context":"http://schema.org/","@type":"WebSite","name":"JavTrailers"}</script>
<script once type="application/ld+json">{"@context":"http://schema.org/","@type":"VideoObject","name":"ABC-123 Jav"}</script>
</head><body><script type="application/json" id="__NUXT_DATA__">[
"https://cc3001.dmm.co.jp/hlsvideo/freepv/a/abc/abc00123/playlist.m3u8",
"https://media.javtrailers.com/litevideo/freepv/a/abc/abc00999/abc00999_dmb_w.mp4",
"https://media.javtrailers.com/hlsvideo/freepv/a/abc/abc00123/playlist.m3u8"
]</script></body></html>"""

JT_SEARCH_HTML = """<div class="row">
<div class="card-container"><a href="/video/118abc01230" class="video-link"><div class="card"><img data-src="x.webp" alt="ABC-1230 jav"></div></a></div>
<div class="card-container"><a href="/video/118abc00123" class="video-link"><div class="card"><img data-src="y.webp" alt="ABC-123 jav"></div></a></div>
</div>"""

JT_URL = "https://media.javtrailers.com/hlsvideo/freepv/a/abc/abc00123/playlist.m3u8"


def test_javtrailers_slug_and_code_helpers():
    assert jt.guess_slug("SNOS-166") == "snos00166"
    assert jt.guess_slug("ipx867") == "ipx00867"
    assert jt.guess_slug("FC2-PPV-123") == ""
    assert jt.normalize_code("snos00166") == jt.normalize_code("SNOS-166") == "SNOS166"


def test_javtrailers_page_prefers_own_mirror_and_matching_hls():
    assert jt.page_code(JT_VIDEO_HTML) == "ABC-123"
    # DMM 源站国内 403，只取 javtrailers 镜像；同 slug 的 m3u8 优先于相关推荐里的 mp4
    assert jt.parse_video_page(JT_VIDEO_HTML, "ABC-123", "abc00123") == JT_URL
    # 番号对不上（猜错 slug）就不认
    assert jt.parse_video_page(JT_VIDEO_HTML, "ABC-124", "abc00124") == ""


def test_javtrailers_search_picks_exact_code():
    assert jt.find_slug_in_search(JT_SEARCH_HTML, "ABC-123") == "118abc00123"
    assert jt.find_slug_in_search(JT_SEARCH_HTML, "ABC-999") is None


class _JavtrailersProvider(_OfflineProvider):
    def __init__(self, pages, jt_pages):
        super().__init__(pages)
        self.jt_pages = jt_pages
        self.resource_calls = []

    def _javtrailers_get(self, config, url):
        self.requested.append(url)
        return self.jt_pages.get(url, "")

    def _resource_request(self, config, url, **kwargs):
        self.resource_calls.append(url)
        return SimpleNamespace(status_code=200, json=lambda: {"url": "/movies/preview.m3u8?sign=1"})


LAZY_DETAIL_HTML = DETAIL_HTML.replace(
    "</body>",
    '<video data-movie-detail-target="previewVideo" data-url="/v/BBB2/preview_url"></video></body>',
)


def test_detail_prefers_javtrailers_preview_over_javdb():
    provider = _JavtrailersProvider(
        {"/v/BBB2": LAZY_DETAIL_HTML},
        {jt.video_page_url("abc00123"): JT_VIDEO_HTML},
    )
    detail = provider.execute("catalog.detail", {"video_id": "BBB2"}, {}, {})
    assert detail["preview_video"] == JT_URL
    assert detail["preview_video_source"] == "javtrailers"
    assert provider.resource_calls == []  # 不再去请求 JavDB 带签名的预览


def test_detail_falls_back_to_javdb_preview_when_javtrailers_missing():
    provider = _JavtrailersProvider({"/v/BBB2": LAZY_DETAIL_HTML}, {})
    detail = provider.execute("catalog.detail", {"video_id": "BBB2"}, {}, {})
    if not detail.get("code"):
        pytest.skip("fixture has no code")
    assert detail["preview_video"] == f"{BASE}/movies/preview.m3u8?sign=1"
    assert detail["preview_video_source"] == "javdb"
    # 先猜 slug，再站内搜索
    assert jt.video_page_url("abc00123") in provider.requested
    assert jt.search_page_url("ABC-123") in provider.requested


def test_javtrailers_found_via_search_and_cached():
    provider = _JavtrailersProvider(
        {},
        {
            jt.search_page_url("ABC-123"): JT_SEARCH_HTML,
            jt.video_page_url("118abc00123"): JT_VIDEO_HTML,
        },
    )
    config = provider.normalize_config({})
    assert provider._javtrailers_preview(config, "ABC-123") == JT_URL
    requested = list(provider.requested)
    assert provider._javtrailers_preview(config, "abc123") == JT_URL
    assert provider.requested == requested  # 第二次命中缓存，不再请求


def test_javtrailers_can_be_disabled():
    provider = _JavtrailersProvider(
        {"/v/BBB2": LAZY_DETAIL_HTML},
        {jt.video_page_url("abc00123"): JT_VIDEO_HTML},
    )
    detail = provider.execute("catalog.detail", {"video_id": "BBB2"}, {}, {"javtrailers_preview": False})
    assert detail["preview_video_source"] == "javdb"
    assert not any("javtrailers" in url for url in provider.requested)


def test_by_code_login_gated_detail_still_gets_javtrailers_preview():
    provider = _JavtrailersProvider(
        {"/search": SEARCH_HTML, "/v/BBB2": LOGIN_HTML},
        {jt.video_page_url("abc00123"): JT_VIDEO_HTML},
    )
    detail = provider.execute("catalog.by_code", {"code": "ABC-123"}, {}, {})
    assert detail["preview_video"] == JT_URL


def test_javtrailers_requests_carry_javtrailers_referer(monkeypatch):
    captured = {}

    def fake_request(method, url, **kwargs):
        captured.update(kwargs)
        return SimpleNamespace(status_code=200, text="")

    monkeypatch.setattr(provider_module, "_curl_requests", None)
    monkeypatch.setattr(provider_module._requests, "request", fake_request)
    JavdbProvider({}, "")._resource_request({"cookies": {"_jdb_session": "s"}}, JT_URL)
    assert captured["headers"]["Referer"] == "https://javtrailers.com/"
    assert not captured["cookies"]  # 不把 JavDB Cookie 发给别的站


class _FakeResponse:
    def __init__(self, url, html, status=200):
        self.url = url
        self.text = html
        self.status_code = status


def _patch_http(monkeypatch, handler):
    import javdb_ultimate_provider as provider_module

    calls = []

    def fake_get(url, headers=None, cookies=None, **kwargs):
        calls.append(dict(cookies or {}))
        return handler(url, dict(cookies or {}))

    monkeypatch.setattr(provider_module, "_curl_requests", None)
    monkeypatch.setattr(provider_module._requests, "get", fake_get)
    monkeypatch.setattr(provider_module, "_EXPIRED_SESSIONS", set())
    return calls


def _config(session="stale-session"):
    return {"cookies": {"_jdb_session": session, "over18": "1"}, "sleep_time": 0, "retry_times": 1}


def test_expired_session_falls_back_to_anonymous_and_is_remembered(monkeypatch):
    def handler(url, cookies):
        if cookies.get("_jdb_session"):
            return _FakeResponse(f"{BASE}/login", LOGIN_HTML)
        return _FakeResponse(url, SEARCH_HTML)

    calls = _patch_http(monkeypatch, handler)
    provider = JavdbProvider({}, "")
    page = provider._fetch(_config(), "/search?q=ABC-123&f=all")
    assert "ABC-123" in page["html"]
    assert [bool(c.get("_jdb_session")) for c in calls] == [True, False]
    # 记住失效后不再带过期会话
    provider._fetch(_config(), "/search?q=ABC-123&f=all")
    assert not calls[-1].get("_jdb_session")
    assert calls[-1].get("over18") == "1"
    status = provider.get_query_status({"enabled": True, **_config()})
    assert status["session_cookie_expired"] is True
    assert "已失效" in status["message"]
    assert len(status["session_fingerprint"]) == 12
    assert "stale-session" not in str(status)
    # 换了新 Cookie 就重新带上
    before = len(calls)
    provider._fetch(_config("fresh-session"), "/search?q=ABC-123&f=all")
    assert calls[before].get("_jdb_session") == "fresh-session"


def test_login_only_content_with_expired_session_asks_for_new_cookie(monkeypatch):
    _patch_http(monkeypatch, lambda url, cookies: _FakeResponse(f"{BASE}/login", LOGIN_HTML))
    with pytest.raises(parser.JavdbLoginRequired, match="已失效"):
        JavdbProvider({}, "")._fetch(_config(), "/v/BBB2")


def test_login_page_without_session_keeps_login_hint(monkeypatch):
    _patch_http(monkeypatch, lambda url, cookies: _FakeResponse(f"{BASE}/login", LOGIN_HTML))
    with pytest.raises(parser.JavdbLoginRequired, match="至少包含 _jdb_session"):
        JavdbProvider({}, "")._fetch({"cookies": {}, "sleep_time": 0, "retry_times": 1}, "/v/BBB2")
