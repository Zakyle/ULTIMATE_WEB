import pytest

from api.v1 import video as video_api


class _FakeAdapter:
    def __init__(self, *, detail_by_id=None, fail_ids=()):
        self.detail_by_id = dict(detail_by_id or {})
        self.fail_ids = set(fail_ids)
        self.detail_calls = []

    def get_video_detail(self, video_id):
        self.detail_calls.append(video_id)
        if video_id in self.fail_ids:
            raise LookupError("JavDB 上没有这个页面（404）")
        return self.detail_by_id.get(video_id, {})


def test_local_video_searches_by_code_instead_of_requesting_local_id(monkeypatch):
    adapter = _FakeAdapter()
    monkeypatch.setattr(
        video_api.video_service,
        "_search_first_video_detail",
        lambda _adapter, code: {"video_id": "abc12", "detail": {"code": code, "preview_video": "https://x/p.m3u8"}},
    )
    detail = video_api._fetch_remote_preview_detail(
        adapter, video_id="LOCALV_123", lookup="LOCALV_123", code="IPX-867"
    )
    assert detail["preview_video"] == "https://x/p.m3u8"
    assert adapter.detail_calls == []


def test_platform_video_falls_back_to_code_search_on_404(monkeypatch):
    adapter = _FakeAdapter(fail_ids={"zz9"})
    monkeypatch.setattr(
        video_api.video_service,
        "_search_first_video_detail",
        lambda _adapter, code: {"detail": {"code": code, "preview_video": "https://x/q.m3u8"}},
    )
    detail = video_api._fetch_remote_preview_detail(adapter, video_id="JAVDB_zz9", lookup="zz9", code="ABC-001")
    assert detail["preview_video"] == "https://x/q.m3u8"
    assert adapter.detail_calls == ["zz9"]


def test_platform_video_uses_direct_detail_when_available(monkeypatch):
    adapter = _FakeAdapter(detail_by_id={"zz9": {"preview_video": "https://x/r.m3u8"}})
    monkeypatch.setattr(
        video_api.video_service,
        "_search_first_video_detail",
        lambda *_: pytest.fail("should not search"),
    )
    detail = video_api._fetch_remote_preview_detail(adapter, video_id="JAVDB_zz9", lookup="zz9", code="ABC-001")
    assert detail["preview_video"] == "https://x/r.m3u8"


def test_local_video_without_match_reports_clear_error(monkeypatch):
    monkeypatch.setattr(video_api.video_service, "_search_first_video_detail", lambda *_: {})
    with pytest.raises(LookupError, match="IPX-000"):
        video_api._fetch_remote_preview_detail(_FakeAdapter(), video_id="LOCALV_1", lookup="LOCALV_1", code="IPX-000")


def test_remote_group_hidden_without_play_provider(monkeypatch):
    monkeypatch.setattr(video_api, "_has_remote_play_provider", lambda: False)
    summary = video_api._build_primary_playback_summary({"code": "ABC-001"})
    assert summary["available"] is False
    assert summary["source_groups"] == []


def test_remote_group_present_with_play_provider(monkeypatch):
    monkeypatch.setattr(video_api, "_has_remote_play_provider", lambda: True)
    summary = video_api._build_primary_playback_summary({"code": "ABC-001"})
    assert summary["available"] is True
    assert [group["key"] for group in summary["source_groups"]] == ["remote"]
