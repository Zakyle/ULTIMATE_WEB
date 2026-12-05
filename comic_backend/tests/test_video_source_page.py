from types import SimpleNamespace

from api.v1 import video as video_api
from application.video_app_service import VideoAppService
from domain.video.entity import Video
from domain.video_recommendation.entity import VideoRecommendation

_MANIFEST = SimpleNamespace(
    name="JavDB",
    presentation={"source_page": {"label": "JavDB", "url_template": "https://javdb.com/v/{id}"}},
)


def _patch_lookup(monkeypatch, lookup_id, manifest=_MANIFEST):
    monkeypatch.setattr(
        video_api,
        "_resolve_video_lookup_context",
        lambda **_kw: ("javdb", lookup_id, manifest),
    )


def test_platform_id_builds_url_from_manifest_template(monkeypatch):
    _patch_lookup(monkeypatch, "z4mMVy")
    out = video_api._attach_source_page({"id": "JAVDBz4mMVy", "code": "OFJE-610"})
    assert out["source_page"] == {"url": "https://javdb.com/v/z4mMVy", "label": "JavDB"}


def test_stored_url_wins_and_keeps_real_domain(monkeypatch):
    _patch_lookup(monkeypatch, "z4mMVy")
    out = video_api._attach_source_page(
        {"id": "JAVDBz4mMVy", "source_page_url": "https://javdb521.com/v/z4mMVy"}
    )
    assert out["source_page"]["url"] == "https://javdb521.com/v/z4mMVy"


def test_local_video_without_stored_url_gets_no_link(monkeypatch):
    _patch_lookup(monkeypatch, "LOCALV_1")
    out = video_api._attach_source_page({"id": "LOCALV_1", "code": "IPX-867"})
    assert "source_page" not in out


def test_local_video_with_stored_url_gets_link(monkeypatch):
    _patch_lookup(monkeypatch, "LOCALV_1")
    out = video_api._attach_source_page(
        {"id": "LOCALV_1", "code": "IPX-867", "source_page_url": "https://javdb.com/v/mZebM"}
    )
    assert out["source_page"]["url"] == "https://javdb.com/v/mZebM"


def test_unsafe_url_is_rejected(monkeypatch):
    _patch_lookup(monkeypatch, "LOCALV_1")
    out = video_api._attach_source_page({"id": "LOCALV_1", "source_page_url": "javascript:alert(1)"})
    assert "source_page" not in out
    assert VideoAppService.sanitize_source_page_url("ftp://x/y") == ""


def test_entities_round_trip_source_page_url():
    assert Video.from_dict({"id": "a", "source_page_url": "https://x/v/1"}).to_dict()["source_page_url"] == "https://x/v/1"
    rec = VideoRecommendation.from_dict({"id": "b", "source_page_url": "https://x/v/2"})
    assert rec.to_dict()["source_page_url"] == "https://x/v/2"


def test_remember_source_page_saves_once():
    saved = []
    repo = SimpleNamespace(save=lambda entity: saved.append(entity) or True)
    entity = Video.from_dict({"id": "LOCALV_1"})
    video_api._remember_source_page(repo, entity, {"source_url": "https://javdb.com/v/mZebM"})
    video_api._remember_source_page(repo, entity, {"source_url": "https://javdb.com/v/mZebM"})
    assert entity.source_page_url == "https://javdb.com/v/mZebM"
    assert len(saved) == 1
