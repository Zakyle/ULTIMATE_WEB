"""数据库整理「按番号重新获取全部本地视频」：已补全过的也要重新获取，普通补全仍然跳过它们。"""
import core.runtime_profile as runtime_profile
from application.database_organize_service import DatabaseOrganizeService
from application.video_app_service import VideoAppService
from domain.video.entity import Video


class _Repo:
    def __init__(self, videos):
        self.videos = videos
        self.saved = []

    def get_all(self, *args, **kwargs):
        return list(self.videos)

    def get_by_id(self, video_id):
        return next((video for video in self.videos if video.id == video_id), None)

    def save(self, video):
        self.saved.append(video.id)
        return True


def _service(monkeypatch, videos, remote):
    monkeypatch.setattr(runtime_profile, "is_third_party_enabled", lambda: True)
    service = object.__new__(VideoAppService)
    service._video_repo = _Repo(videos)
    service._tag_repo = _Repo([])
    service.REFETCH_INTERVAL_SECONDS = 0
    searched = []

    def search(adapter, code):
        searched.append(code)
        detail = remote.get(code)
        return {"detail": detail} if detail else {}

    service._build_video_metadata_adapters = lambda: {"javdb": object()}
    service._search_first_video_detail = search
    service._refresh_video_persisted_metadata = lambda video, source: False
    service._ensure_video_tags_for_record = lambda video, tags, mapping: (0, 0)
    for name in ("cache_cover_to_static_async", "cache_thumbnail_images_async", "cache_preview_video_async"):
        setattr(service, name, lambda *args, **kwargs: None)
    return service, searched


def _local(video_id, code, actors, enriched=True):
    return Video.from_dict({
        "id": video_id,
        "code": code,
        "title": f"{code} 旧标题",
        "actors": actors,
        "local_metadata_enriched": enriched,
        "version_badges": ["无码"],
    })


def test_force_refetches_already_enriched_videos(monkeypatch):
    videos = [
        _local("LOCALV_1", "IPX-580", ["田中レモン", "鮫島"]),
        _local("LOCALV_2", "FC2-PPV-1", ["某人"]),
    ]
    remote = {"IPX-580": {"title": "IPX-580 新标题", "actors": ["田中レモン"], "rating": 4.69, "rating_count": 100}}
    service, searched = _service(monkeypatch, videos, remote)

    result = service.organize_enrich_local_metadata(force=True)

    assert result.success
    assert searched == ["IPX-580", "FC2-PPV-1"]
    assert videos[0].actors == ["田中レモン"]
    assert videos[0].title == "IPX-580 新标题"
    assert videos[0].version_badges == ["无码"]  # 手动版本标签不受影响
    assert videos[1].actors == ["某人"]  # 远端没获取到的保持原样
    assert result.data["no_match_codes"] == ["FC2-PPV-1"]
    assert result.data["skipped_already_enriched"] == 0
    assert "重新获取完成" in result.data["summary"]


def test_normal_enrich_still_skips_enriched(monkeypatch):
    videos = [_local("LOCALV_1", "IPX-580", ["田中レモン", "鮫島"])]
    service, searched = _service(monkeypatch, videos, {"IPX-580": {"actors": ["田中レモン"]}})

    result = service.organize_enrich_local_metadata()

    assert result.success
    assert searched == []
    assert videos[0].actors == ["田中レモン", "鮫島"]
    assert result.data["skipped_already_enriched"] == 1


def test_organize_exposes_and_dispatches_refetch(monkeypatch):
    calls = []

    class _VideoService:
        def organize_enrich_local_metadata(self, force=False):
            calls.append(force)
            return "ok"

    organize = DatabaseOrganizeService(comic_service=object(), video_service=_VideoService())
    actions = [option["action"] for option in organize.get_options("video").data["options"]]
    assert "refetch_local_metadata" in actions
    assert organize.run("video", "refetch_local_metadata") == "ok"
    assert organize.run("video", "enrich_local_metadata") == "ok"
    assert calls == [True, False]
