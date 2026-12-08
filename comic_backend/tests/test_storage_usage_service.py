import sys
from pathlib import Path

import pytest


BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from application import storage_usage_service
from application.content_sorting import sort_content_items


def test_get_path_usage_skips_symlink_targets(tmp_path, monkeypatch):
    data_dir = tmp_path / "data"
    data_dir.mkdir()
    owned_file = data_dir / "owned.bin"
    owned_file.write_bytes(b"owned")

    external_dir = tmp_path / "external"
    external_dir.mkdir()
    (external_dir / "large.bin").write_bytes(b"x" * 1024)

    link_path = data_dir / "external_link"
    try:
        link_path.symlink_to(external_dir, target_is_directory=True)
    except (OSError, NotImplementedError) as exc:
        pytest.skip(f"symlink is not available in this test environment: {exc}")

    monkeypatch.setattr(storage_usage_service, "DATA_DIR", str(data_dir))
    storage_usage_service.invalidate_storage_usage_cache()

    usage = storage_usage_service.get_path_usage(str(data_dir))

    assert usage["file_count"] == 1
    assert usage["size_bytes"] == len(b"owned")
    assert usage["excluded_reason"] == "contains_symlink"


def test_sort_content_items_supports_storage_size_and_page_count():
    items = [
        {"id": "a", "title": "A", "storage_size_bytes": 20, "total_page": 30},
        {"id": "b", "title": "B", "storage_size_bytes": 80, "total_page": 10},
        {"id": "c", "title": "C", "storage_size_bytes": 40, "total_page": 60},
    ]

    by_size = sort_content_items(items, "storage_size", "desc")
    by_pages = sort_content_items(items, "page_count", "asc")

    assert [item["id"] for item in by_size] == ["b", "c", "a"]
    assert [item["id"] for item in by_pages] == ["b", "a", "c"]


def test_other_storage_ranking_lists_real_files_only(tmp_path, monkeypatch):
    data_dir = tmp_path / "data"
    data_dir.mkdir()
    (data_dir / "misc").mkdir()
    (data_dir / "misc" / "small.txt").write_bytes(b"1")
    (data_dir / "misc" / "large.bin").write_bytes(b"2" * 32)

    managed_roots = []
    for name in (
        "comic",
        "video",
        "comic_recommendation_cache",
        "video_recommendation_cache",
        "cache",
        "meta",
        "static",
        "logs",
    ):
        root = data_dir / name
        root.mkdir()
        managed_roots.append(root)

    monkeypatch.setattr(storage_usage_service, "DATA_DIR", str(data_dir))
    for attribute, root in zip(
        (
            "COMIC_DIR",
            "VIDEO_DIR",
            "COMIC_RECOMMENDATION_CACHE_DIR",
            "VIDEO_RECOMMENDATION_CACHE_DIR",
            "CACHE_ROOT_DIR",
            "META_DIR",
            "STATIC_DIR",
            "LOGS_DIR",
        ),
        managed_roots,
    ):
        monkeypatch.setattr(storage_usage_service, attribute, str(root))

    external_dir = tmp_path / "external"
    external_dir.mkdir()
    (external_dir / "ignored.bin").write_bytes(b"x" * 128)
    symlink_created = False
    try:
        (data_dir / "external_link").symlink_to(external_dir, target_is_directory=True)
        symlink_created = True
    except (OSError, NotImplementedError):
        pass

    result = storage_usage_service.build_storage_ranking("other", limit=1)

    assert result["total"] == 2
    assert [item["title"] for item in result["items"]] == ["large.bin"]
    assert result["items"][0]["content_type"] == "file"
    assert result["items"][0]["relative_path"] == "misc/large.bin"
    if symlink_created:
        assert all("ignored.bin" not in item["id"] for item in result["items"])


def test_storage_overview_does_not_count_recommendation_cache_parent_twice(tmp_path, monkeypatch):
    data_dir = tmp_path / "data"
    data_dir.mkdir()

    roots = {
        "COMIC_DIR": data_dir / "comic",
        "VIDEO_DIR": data_dir / "video",
        "RECOMMENDATION_CACHE_DIR": data_dir / "recommendation_cache",
        "COMIC_RECOMMENDATION_CACHE_DIR": data_dir / "recommendation_cache" / "comic",
        "VIDEO_RECOMMENDATION_CACHE_DIR": data_dir / "recommendation_cache" / "video",
        "CACHE_ROOT_DIR": data_dir / "cache",
        "META_DIR": data_dir / "meta_data",
        "STATIC_DIR": data_dir / "static",
        "LOGS_DIR": data_dir / "logs",
    }
    for root in roots.values():
        root.mkdir(parents=True, exist_ok=True)

    files = {
        roots["COMIC_DIR"] / "comic.bin": 10,
        roots["VIDEO_DIR"] / "video.bin": 20,
        roots["VIDEO_DIR"] / "LOCAL" / "v1" / "cover.jpg": 25,
        roots["RECOMMENDATION_CACHE_DIR"] / "index.json": 5,
        roots["CACHE_ROOT_DIR"] / "video" / "frames" / "0.jpg": 55,
        tmp_path / "app" / "Ultimate.exe": 60,
        tmp_path / "app" / "stage_manifest.json": 10,
        roots["COMIC_RECOMMENDATION_CACHE_DIR"] / "comic-cache.bin": 30,
        roots["VIDEO_RECOMMENDATION_CACHE_DIR"] / "video-cache.bin": 40,
        roots["CACHE_ROOT_DIR"] / "cache.bin": 50,
        roots["META_DIR"] / "meta.bin": 60,
        roots["STATIC_DIR"] / "static.bin": 70,
        roots["LOGS_DIR"] / "log.bin": 80,
        data_dir / "unmanaged" / "other.bin": 90,
    }
    for path, size in files.items():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(b"x" * size)

    monkeypatch.setattr(storage_usage_service, "DATA_DIR", str(data_dir))
    for name, root in roots.items():
        monkeypatch.setattr(storage_usage_service, name, str(root))
    monkeypatch.setenv("FRONTEND_DIST_DIR", str(tmp_path / "app" / "frontend_dist"))
    monkeypatch.delenv("LOCALAPPDATA", raising=False)
    monkeypatch.setattr(storage_usage_service, "_load_deleted_items", lambda _factory: [])
    monkeypatch.setattr(storage_usage_service, "_load_storage_overview_items", lambda: ([], [], [], []))
    monkeypatch.setattr(storage_usage_service, "_load_local_video_items", lambda: [])
    monkeypatch.setattr(storage_usage_service, "_load_local_comic_items", lambda: [])
    storage_usage_service.invalidate_storage_usage_cache()

    overview = storage_usage_service.build_storage_overview()

    assert overview["total"]["size_bytes"] == sum(files.values())
    modules = {item["key"]: item["size_bytes"] for item in overview["modules"]}
    assert (modules["local_videos"], modules["video_images"]) == (20, 25)
    assert (modules["cache"], modules["video_cache"]) == (50, 55)
    assert (modules["program"], overview["total"]["program_size_bytes"]) == (70, 70)
    assert overview["total"]["data_size_bytes"] == sum(files.values()) - 70
    assert overview["disk"]["free_bytes"] > 0
    other = next(item for item in overview["modules"] if item["key"] == "other")
    assert other["size_bytes"] == 90 + 5


class _FakeVideo:
    def __init__(self, video_id, **fields):
        self.id = video_id
        self.is_deleted = False
        self.preview_video_local = fields.pop("preview_video_local", "")
        self.fields = fields

    def to_dict(self):
        return {"id": self.id, "preview_video_local": self.preview_video_local, **self.fields}


class _FakeRepo:
    def __init__(self, videos):
        self.videos = videos
        self.saved = []

    def get_all(self):
        return list(self.videos)

    def save(self, video):
        self.saved.append(video.id)
        return True


def _patch_video_roots(monkeypatch, tmp_path):
    data_dir = tmp_path / "data"
    video_dir = data_dir / "video"
    video_dir.mkdir(parents=True)
    monkeypatch.setattr(storage_usage_service, "DATA_DIR", str(data_dir))
    monkeypatch.setattr(storage_usage_service, "VIDEO_DIR", str(video_dir))
    monkeypatch.setattr(storage_usage_service, "STATIC_DIR", str(data_dir / "static"))
    storage_usage_service.invalidate_storage_usage_cache()
    return data_dir, video_dir


def test_local_video_previews_are_collected_and_cleared_without_touching_other_assets(tmp_path, monkeypatch):
    data_dir, video_dir = _patch_video_roots(monkeypatch, tmp_path)

    referenced = video_dir / "LOCAL" / "LOCALV_a"
    (referenced / "hls").mkdir(parents=True)
    (referenced / "hls" / "index.m3u8").write_bytes(b"x" * 10)
    (referenced / "hls" / "seg-1.ts").write_bytes(b"x" * 100)
    (referenced / "cover.jpg").write_bytes(b"c" * 7)
    (referenced / "thumbs").mkdir()
    (referenced / "thumbs" / "1.jpg").write_bytes(b"t" * 5)

    orphan = video_dir / "JAVDB" / "abc"
    orphan.mkdir(parents=True)
    (orphan / "preview.mp4").write_bytes(b"p" * 50)
    (orphan / "cover.jpg").write_bytes(b"c" * 3)

    # 用户自己的视频文件刚好叫 preview.mp4 时不能当成预览片段
    protected = video_dir / "LOCAL" / "LOCALV_b"
    protected.mkdir(parents=True)
    (protected / "preview.mp4").write_bytes(b"v" * 40)

    videos = [
        _FakeVideo("LOCALV_a", preview_video_local="/media/video/LOCAL/LOCALV_a/hls/index.m3u8"),
        _FakeVideo("LOCALV_b", local_video_path="/media/video/LOCAL/LOCALV_b/preview.mp4"),
    ]

    assets = storage_usage_service.collect_local_video_preview_assets(videos)
    assert sorted(Path(p).name for p in assets) == ["hls", "preview.mp4"]
    assert all("LOCALV_b" not in p for p in assets)

    repo = _FakeRepo(videos)
    monkeypatch.setattr(storage_usage_service, "_video_repo_factory", lambda: repo)
    result = storage_usage_service.clear_local_video_previews()

    assert result["freed_size_bytes"] == 160
    assert result["reset_video_count"] == 1
    assert repo.saved == ["LOCALV_a"]
    assert videos[0].preview_video_local == ""
    assert not (referenced / "hls").exists()
    assert not (orphan / "preview.mp4").exists()
    assert (referenced / "cover.jpg").exists()
    assert (referenced / "thumbs" / "1.jpg").exists()
    assert (orphan / "cover.jpg").exists()
    assert (protected / "preview.mp4").exists()


def test_preview_asset_path_from_url_stays_inside_root(tmp_path, monkeypatch):
    data_dir, video_dir = _patch_video_roots(monkeypatch, tmp_path)
    asset = video_dir / "LOCAL" / "x" / "hls"
    asset.mkdir(parents=True)
    (asset / "index.m3u8").write_text("#EXTM3U")

    resolve = storage_usage_service.preview_asset_path_from_url
    assert Path(resolve("/media/video/LOCAL/x/hls/index.m3u8", allowed_root=str(video_dir))) == asset
    assert resolve("/media/video/LOCAL/x/cover.jpg", allowed_root=str(video_dir)) == ""
    assert resolve("/media/../../etc/passwd", allowed_root=str(video_dir)) == ""
    assert resolve("https://example.com/preview.mp4", allowed_root=str(video_dir)) == ""


def test_source_path_usage_counts_files_outside_data_dir(tmp_path, monkeypatch):
    data_dir, _ = _patch_video_roots(monkeypatch, tmp_path)
    source = tmp_path / "outside" / "comic"
    source.mkdir(parents=True)
    (source / "001.jpg").write_bytes(b"x" * 30)
    (source / "002.jpg").write_bytes(b"x" * 12)

    assert storage_usage_service.get_path_usage(str(source))["size_bytes"] == 0
    usage = storage_usage_service.get_source_path_usage(str(source))
    assert usage["size_bytes"] == 42
    assert usage["file_count"] == 2


def test_overview_splits_local_content_into_hard_and_soft_links(tmp_path, monkeypatch):
    data_dir = tmp_path / "data"
    roots = {
        "COMIC_DIR": data_dir / "comic",
        "VIDEO_DIR": data_dir / "video",
        "RECOMMENDATION_CACHE_DIR": data_dir / "recommendation_cache",
        "COMIC_RECOMMENDATION_CACHE_DIR": data_dir / "recommendation_cache" / "comic",
        "VIDEO_RECOMMENDATION_CACHE_DIR": data_dir / "recommendation_cache" / "video",
        "CACHE_ROOT_DIR": data_dir / "cache",
        "META_DIR": data_dir / "meta_data",
        "STATIC_DIR": data_dir / "static",
        "LOGS_DIR": data_dir / "logs",
    }
    for root in roots.values():
        root.mkdir(parents=True, exist_ok=True)
    (roots["COMIC_DIR"] / "moved").mkdir()
    (roots["COMIC_DIR"] / "moved" / "1.jpg").write_bytes(b"x" * 100)
    (roots["VIDEO_DIR"] / "LOCAL" / "v1").mkdir(parents=True)
    (roots["VIDEO_DIR"] / "LOCAL" / "v1" / "movie.mp4").write_bytes(b"x" * 300)

    outside = tmp_path / "outside"
    comic_src = outside / "comicA"
    comic_src.mkdir(parents=True)
    (comic_src / "001.jpg").write_bytes(b"x" * 40)
    (comic_src / "002.jpg").write_bytes(b"x" * 60)
    archive = outside / "pack.zip"
    archive.write_bytes(b"x" * 500)
    video_src = outside / "movie.mkv"
    video_src.write_bytes(b"x" * 700)

    import base64 as _b64
    import json as _json
    locator = "softref://" + _b64.urlsafe_b64encode(
        _json.dumps({"kind": "archive_dir", "top_archive_path": str(archive)}).encode("utf-8")
    ).decode("ascii").rstrip("=")
    comics = [
        {"id": "LOCALA", "storage_mode": "soft_ref", "import_source": str(comic_src)},
        # 两本漫画来自同一个压缩包，只算一次
        {"id": "LOCALB", "storage_mode": "soft_ref", "soft_ref_locator": locator, "import_source": locator},
        {"id": "LOCALC", "storage_mode": "soft_ref", "soft_ref_locator": locator, "import_source": locator},
        {"id": "LOCALD", "storage_mode": ""},
    ]
    videos = [
        {"id": "LOCALV_1", "local_source_path": str(video_src),
         "display": {"local_episodes": [{"source_path": str(video_src)}]}},
        {"id": "LOCALV_2", "local_source_path": str(roots["VIDEO_DIR"] / "LOCAL" / "v1" / "movie.mp4")},
    ]

    monkeypatch.setattr(storage_usage_service, "DATA_DIR", str(data_dir))
    for name, root in roots.items():
        monkeypatch.setattr(storage_usage_service, name, str(root))
    monkeypatch.setattr(storage_usage_service, "_load_local_comic_items", lambda: comics)
    monkeypatch.setattr(storage_usage_service, "_load_local_video_items", lambda: videos)
    monkeypatch.setattr(storage_usage_service, "_program_paths", lambda: [])
    trashed = outside / "trashed.mkv"
    trashed.write_bytes(b"x" * 900)
    monkeypatch.setattr(
        storage_usage_service, "_load_deleted_items",
        # 一个只有回收站引用，一个和在库视频是同一文件
        lambda factory: [{"id": "D1", "local_source_path": str(trashed)}, {"id": "D2", "local_source_path": str(video_src)}]
        if factory is storage_usage_service.VideoJsonRepository else [],
    )
    storage_usage_service.invalidate_storage_usage_cache()

    overview = storage_usage_service.build_storage_overview()
    modules = {item["key"]: item for item in overview["modules"]}

    comic = modules["local_comics"]
    comic_parts = {part["key"]: part for part in comic["breakdown"]}
    assert comic_parts["hard_link"]["size_bytes"] == 100
    assert comic_parts["soft_link"]["size_bytes"] == 100 + 500
    assert comic["size_bytes"] == 700

    video = modules["local_videos"]
    video_parts = {part["key"]: part for part in video["breakdown"]}
    assert video_parts["hard_link"]["size_bytes"] == 300
    assert video_parts["soft_link"]["size_bytes"] == 700
    assert video_parts["trash"]["size_bytes"] == 900
    assert video["size_bytes"] == 1900

    assert overview["total"]["soft_ref_size_bytes"] == 2200
    assert overview["total"]["data_size_bytes"] == 400
    assert overview["total"]["size_bytes"] == 2600
