import os

from application import video_kind
from application.content_sorting import sort_content_items


def test_folder_for_uses_innermost_root(tmp_path):
    root = tmp_path / "home"
    inner = root / "trip"
    assert video_kind.folder_for(str(inner / "day1"), [str(root)]) == "home/trip/day1"
    assert video_kind.folder_for(str(inner / "day1"), [str(root), str(inner)]) == "trip/day1"
    assert video_kind.folder_for(str(root), [str(root)]) == "home"
    assert video_kind.folder_for(str(inner), []) == "trip"


def test_is_path_inside_does_not_match_name_prefix(tmp_path):
    assert video_kind.is_path_inside(str(tmp_path / "a" / "b.mp4"), str(tmp_path / "a"))
    assert not video_kind.is_path_inside(str(tmp_path / "ab" / "b.mp4"), str(tmp_path / "a"))


def test_media_fields_swaps_size_of_rotated_video():
    info = {"duration": 12.34, "rotation": -90, "video": {"width": 1920, "height": 1080}}
    assert video_kind.media_fields(info) == {"media_duration": 12.3, "media_width": 1080, "media_height": 1920}


def test_matches_kind_folder_and_media():
    item = {
        "video_kind": "general", "library_folder": "home/trip",
        "media_duration": 400, "media_width": 1080, "media_height": 1920,
    }

    def hit(**raw):
        return video_kind.matches(item, video_kind.normalize_filter(raw))

    assert hit(kind="general") and not hit(kind="movie")
    assert hit(folder="home") and not hit(folder="home", folder_direct=True)
    assert hit(folder="home/trip", folder_direct=True) and not hit(folder="ho")
    assert hit(durations=["medium"]) and not hit(durations=["short", "long"])
    assert hit(resolutions=["1080p"]) and not hit(resolutions=["4k"])
    assert hit(orientations=["portrait"]) and not hit(orientations=["landscape"])
    # 没读到尺寸、时长的不算任何一档
    assert not video_kind.matches({}, video_kind.normalize_filter({"durations": ["short"]}))
    assert video_kind.normalize_filter({"kind": "", "durations": ["x"]}) == {}


def test_list_folders_counts_subfolders():
    items = [{"library_folder": name} for name in ["home/b10", "home/b2", "home/b2/x", "home", "other"]]
    assert [(f["name"], f["count"]) for f in video_kind.list_folders(items)] == [("home", 4), ("other", 1)]
    assert [(f["path"], f["count"]) for f in video_kind.list_folders(items, "home")] == [("home/b2", 2), ("home/b10", 1)]


def test_sort_by_duration_and_resolution():
    items = [
        {"id": "a", "title": "a", "media_duration": 5, "media_width": 100, "media_height": 100},
        {"id": "b", "title": "b", "media_duration": 9, "media_width": 10, "media_height": 10},
    ]
    assert [i["id"] for i in sort_content_items(items, "duration", sort_order="desc")] == ["b", "a"]
    assert [i["id"] for i in sort_content_items(items, "resolution", sort_order="desc")] == ["a", "b"]


class _Repo:
    def __init__(self):
        self.videos = {}

    def get_all(self):
        return list(self.videos.values())

    def get_by_id(self, video_id):
        return self.videos.get(video_id)

    def save(self, video):
        self.videos[video.id] = video
        return True

    def update_many_by_ids(self, ids, mutate):
        for video_id in ids:
            mutate(self.videos[video_id])
        return len(ids)


def test_set_video_kind_stashes_and_restores_code(monkeypatch, tmp_path):
    from application.video_app_service import VideoAppService
    from domain.video.entity import Video

    path = tmp_path / "ABC-123.mp4"
    path.write_bytes(b"x")
    service = VideoAppService.__new__(VideoAppService)
    service._video_repo = _Repo()
    service._video_repo.save(Video.from_dict({
        "id": "LOCAL1", "title": "t", "code": "ABC-123", "local_source_path": str(path),
    }))
    queued = []
    monkeypatch.setattr(
        VideoAppService, "_queue_post_import_processing",
        staticmethod(lambda ids, force=False: queued.append((list(ids), force))),
    )
    monkeypatch.setattr(service, "_watch_roots", lambda: [], raising=False)

    service.set_folder_video_kind(str(tmp_path), "general")
    video = service._video_repo.get_by_id("LOCAL1")
    assert (video.video_kind, video.code, video.library_folder) == ("general", "", os.path.basename(tmp_path))
    assert video.date
    assert Video.from_dict(video.to_dict()).video_kind == "general"

    service.set_video_kind(["LOCAL1"], "movie")
    assert (video.video_kind, video.code, video.date) == ("", "ABC-123", "")
    assert queued == [(["LOCAL1"], True), (["LOCAL1"], False)]


def test_filter_facets_count_tags_per_kind():
    from application.catalog_filters import build_filter_facets

    facets = build_filter_facets("video", [
        {"id": "1", "tag_ids": ["a", "b"]},
        {"id": "2", "tag_ids": ["b"], "video_kind": "general"},
        {"id": "3", "video_kind": "general"},
    ])
    assert facets["video_kinds"] == {"movie": 1, "general": 2}
    assert facets["video_kind_tags"] == {"movie": {"a": 1, "b": 1}, "general": {"b": 1}}


def test_folder_playlist_lists_same_folder_in_name_order():
    from types import SimpleNamespace

    from application.video_app_service import VideoAppService

    def make(video_id, title, folder="home", kind="general", deleted=False):
        return SimpleNamespace(
            id=video_id, title=title, library_folder=folder, video_kind=kind, is_deleted=deleted, media_duration=1.0
        )

    videos = [
        make("a", "第10集"), make("b", "第2集"), make("c", "第1集", folder="home/sub"),
        make("d", "第3集", kind=""), make("e", "第4集", deleted=True),
    ]
    service = VideoAppService.__new__(VideoAppService)
    service._video_repo = SimpleNamespace(get_all=lambda: videos)
    assert [item["id"] for item in service.general_folder_playlist("a").data] == ["b", "a"]
    assert service.general_folder_playlist("d").data == []


def test_folder_last_watched_uses_shared_positions(monkeypatch):
    from types import SimpleNamespace

    from application.video_app_service import VideoAppService

    videos = [
        SimpleNamespace(id=f"{season}{n}", title=str(n), library_folder=f"剧/{season}", video_kind="general",
                        is_deleted=False, media_duration=1.0)
        for season in ("S1", "S2") for n in range(1, 13)
    ]
    service = VideoAppService.__new__(VideoAppService)
    service._video_repo = SimpleNamespace(get_all=lambda: videos)
    positions = {}
    monkeypatch.setattr(service, "_playback_positions", lambda: positions, raising=False)

    def last(folder):
        return service.general_folder_last_watched(folder).data

    def whole():
        return service._last_watched_in(service._watched_in_folders(videos), "剧")

    assert last("剧/S1") is None and whole() is None
    positions["video:S110:1"] = {"seconds": 90, "updated_at": 100}
    positions["video:S12:1"] = {"seconds": 40, "updated_at": 999, "legacy": True}  # 不知道什么时候看的，不算最近
    assert last("剧/S1") == {"text": "上次看到第 10 集", "video_id": "S110", "title": "10", "index": 10}
    assert last("剧") is None  # 直接放在里面的才算
    assert whole()["text"] == "S1 · 上次看到第 10 集"

    positions["video:S110:1"] = {"seconds": 0, "updated_at": 200}
    assert (last("剧/S1")["text"], last("剧/S1")["video_id"]) == ("接着看第 11 集", "S111")
    positions["video:S112:1"] = {"seconds": 0, "updated_at": 300}
    assert (last("剧/S1")["text"], last("剧/S1")["video_id"]) == ("已看到最后一集", "")
    positions["video:S23:1"] = {"seconds": 5, "updated_at": 400}
    assert whole()["text"] == "S2 · 上次看到第 3 集" and last("剧/S1")["video_id"] == ""
    # 别的键不会弄错
    positions["video_recommendation:S11:1"] = {"seconds": 5, "updated_at": 500}
    positions["video:坏的"] = {"seconds": 5, "updated_at": 600}
    assert last("剧/S2")["index"] == 3


def test_folder_list_fills_missing_file_sizes(tmp_path, monkeypatch):
    from application.video_app_service import VideoAppService
    from domain.video import Video

    clip = tmp_path / "a.mp4"
    clip.write_bytes(b"x" * 100)
    video = Video.from_dict({"id": "LOCALV_1", "title": "a", "video_kind": "general", "library_folder": "home/sub"})
    video.media_width = 1920

    class Repo:
        def get_all(self):
            return [video]

        def update_many_by_ids(self, _ids, mutate):
            mutate(video)

    service = VideoAppService.__new__(VideoAppService)
    service._video_repo = Repo()
    monkeypatch.setattr(service, "resolve_local_video_file_path", lambda *_a: str(clip), raising=False)
    monkeypatch.setattr(service, "_playback_positions", lambda: {}, raising=False)
    folder = service.list_general_folders("home").data[0]
    assert (folder["name"], folder["count"], folder["size"]) == ("sub", 1, 100)
    assert (video.media_size, video.media_parts) == (100, 1)
    assert not service._needs_media_size(video)
    # 并进来一个分P：要重算
    video.display = {"local_episodes": [{"index": 1}, {"index": 2}]}
    assert service._needs_media_size(video)
