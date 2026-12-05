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
    assert {ref["id"] if "id" in ref else ref.get("actor_id") for ref in detail["actor_refs"]} >= {"F1"}
    assert "中出" in detail["tags"]
    assert all("/login" not in url for url in detail["thumbnail_images"])
    assert detail["magnets"][0]["magnet"].startswith("magnet:")
    assert detail["magnets"][0]["size_text"] == "6.33GB"
    assert detail["score"] == pytest.approx(8.86, abs=0.05)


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
    detail = provider.execute("catalog.detail", {"video_id": "JAVDBBBB2"}, {}, {})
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
