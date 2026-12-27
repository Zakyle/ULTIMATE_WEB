"""替换文件：记录不动只换来源；换下来的旧文件同步时不再导入。"""
import os
import zipfile

import pytest

import application.local_library_watch_service as watch_module
import application.softref_comic_reader as reader_module
import application.source_replace_service as replace_module
from application.content_sorting import natural_text_key
from application.local_comic_import_service import local_comic_import_service as importer
from application.source_replace_service import SourceReplaceService, comic_source_path, is_covered, path_key
from application.video_app_service import VideoAppService
from domain.video.entity import Video


class _Videos:
    def __init__(self):
        self.items = {}

    def get_all(self):
        return [Video.from_dict(item.to_dict()) for item in self.items.values()]

    def get_by_id(self, video_id):
        item = self.items.get(video_id)
        return Video.from_dict(item.to_dict()) if item else None

    def save(self, video):
        self.items[video.id] = video
        return True

    def update_many_by_ids(self, ids, mutate):
        return sum(1 for video_id in ids if video_id in self.items and mutate(self.items[video_id]) is not False)

    def delete_many_by_ids(self, ids):
        return sum(1 for video_id in ids if self.items.pop(video_id, None))


class _Comics:
    def __init__(self, *items):
        self.data = {"comics": list(items)}

    def read_document(self):
        return self.data

    def find_item(self, item_id):
        return next((item for item in self.data["comics"] if item["id"] == item_id), None)

    def atomic_update_document(self, updater):
        self.data = updater(self.data) or self.data
        return True


@pytest.fixture
def watch(monkeypatch, tmp_path):
    service = watch_module.LocalLibraryWatchService()
    monkeypatch.setattr(service, "_state_path", lambda: str(tmp_path / "state.json"))
    monkeypatch.setattr(replace_module, "get_local_library_watch_service", lambda: service)
    return service


@pytest.fixture
def videos(monkeypatch):
    repo = _Videos()
    monkeypatch.setattr(VideoAppService, "__init__", lambda self: setattr(self, "_video_repo", repo))
    monkeypatch.setattr(VideoAppService, "read_media_fields", lambda self, video: {"media_size": 7})
    monkeypatch.setattr(VideoAppService, "capture_local_cover", lambda self, video_id: {"cover_path_local": "/media/new.jpg"})
    return repo


def _file(path, data=b"x"):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return str(path)


def _video(repo, video_id, *paths, **fields):
    entries = [{"name": os.path.basename(p), "source_path": p, "index": i, "url": ""} for i, p in enumerate(paths, 1)]
    repo.save(Video.from_dict({
        "id": video_id, "title": video_id, "local_source_path": paths[0], "display": {"local_episodes": entries}, **fields,
    }))


def _paths(repo, video_id):
    return [item["source_path"] for item in repo.items[video_id].display["local_episodes"]]


def test_video_keeps_record_and_old_file_is_not_synced_again(watch, videos, tmp_path):
    old, new = _file(tmp_path / "a" / "ABC-123.mp4"), _file(tmp_path / "b" / "完全不同的名字.mkv")
    _video(videos, "LOCALV_1", old, score=9, tag_ids=["t"], list_ids=["l"], code="ABC-123", media_size=3,
           cover_path_local="/media/old.jpg", local_cover_thumbnail_index=VideoAppService.AUTO_COVER_INDEX,
           thumbnail_images_local=["/media/old/1.jpg"])
    before = videos.items["LOCALV_1"].to_dict()

    result = SourceReplaceService().replace("video", "LOCALV_1", new)
    assert result["replaced"] and result["old_paths"] == [old] and os.path.isfile(old)
    video = videos.items["LOCALV_1"]
    after = video.to_dict()
    for key in ("title", "score", "tag_ids", "list_ids", "code"):
        assert after[key] == before[key]
    assert (_paths(videos, "LOCALV_1"), video.local_source_path, video.media_size) == ([new], new, 7)
    # 封面是从旧文件截的才换；旧截图清掉
    assert video.cover_path_local == "/media/new.jpg" and not video.thumbnail_images_local

    assert watch._replaced_paths("video") == [old] and watch._replaced_paths("comic") == []
    service = VideoAppService()
    plan = service._build_video_import_units(str(tmp_path / "a"), grouping_mode="smart", exclude_files=watch._replaced_paths("video"))
    assert plan["scanned_video_files"] == 0
    assert service._build_video_import_units(str(tmp_path / "a"), grouping_mode="smart")["scanned_video_files"] == 1

    # 换回去：名单里只剩新的那个
    SourceReplaceService().replace("video", "LOCALV_1", old)
    assert watch._replaced_paths("video") == [new]
    # 旧文件删掉以后，同一个位置再放文件可以正常导入
    os.remove(new)
    assert watch._replaced_paths("video") == [] and watch._read_state()["replaced_sources"] == []


def test_video_duplicate_needs_confirmation(watch, videos, tmp_path):
    old, new, other = (_file(tmp_path / name) for name in ("old.mp4", "new.mp4", "other.mp4"))
    _video(videos, "LOCALV_1", old, cover_path_local="/media/mine.jpg", local_cover_thumbnail_index=2)
    _video(videos, "LOCALV_2", new)
    _video(videos, "LOCALV_3", new, other)

    asked = SourceReplaceService().replace("video", "LOCALV_1", new)
    assert not asked["replaced"] and [(d["id"], d["keeps_parts"]) for d in asked["duplicates"]] == [("LOCALV_2", 0), ("LOCALV_3", 1)]
    assert _paths(videos, "LOCALV_1") == [old] and "LOCALV_2" in videos.items and watch._replaced_paths("video") == []

    assert SourceReplaceService().replace("video", "LOCALV_1", new, confirm=True)["removed_ids"] == ["LOCALV_2"]
    assert sorted(videos.items) == ["LOCALV_1", "LOCALV_3"] and _paths(videos, "LOCALV_3") == [other]
    # 自己选的封面不动
    assert videos.items["LOCALV_1"].cover_path_local == "/media/mine.jpg"


def test_video_replace_one_part_or_folder(watch, videos, tmp_path):
    p1, p2, new = (_file(tmp_path / name) for name in ("p1.mp4", "p2.mp4", "p2-4k.mkv"))
    # 新文件已经被同步追加成第 3 个分P
    _video(videos, "LOCALV_1", p1, p2, new)
    service = SourceReplaceService()
    assert service.replace("video", "LOCALV_1", new, episode_index=2)["parts"] == 2
    assert _paths(videos, "LOCALV_1") == [p1, new] and watch._replaced_paths("video") == [p2]
    assert [item["index"] for item in videos.items["LOCALV_1"].display["local_episodes"]] == [1, 2]

    folder = [_file(tmp_path / "dir" / name) for name in ("第1集.mp4", "第2集.mp4", "第10集.mp4")]
    _file(tmp_path / "dir" / "说明.txt")
    assert service.replace("video", "LOCALV_1", str(tmp_path / "dir"))["parts"] == 3
    assert _paths(videos, "LOCALV_1") == folder

    for bad in (str(tmp_path / "dir" / "说明.txt"), str(tmp_path / "没有"), ""):
        with pytest.raises(ValueError):
            service.replace("video", "LOCALV_1", bad)
    with pytest.raises(ValueError):
        service.replace("video", "LOCALV_1", p1, episode_index=9)
    assert _paths(videos, "LOCALV_1") == folder


@pytest.fixture
def comics(monkeypatch, tmp_path):
    store = _Comics()
    monkeypatch.setattr(importer, "_db_storage", store)
    monkeypatch.setattr(reader_module.softref_comic_reader, "_db_storage", store)
    monkeypatch.setattr(reader_module, "_softref_passwords_file", lambda: tmp_path / "passwords.json")
    covers = []
    monkeypatch.setattr(importer, "_generate_and_persist_softref_cover", covers.append)
    store.covers = covers
    return store


def _comic(store, comic_id, path, **fields):
    store.data["comics"].append({
        "id": comic_id, "title": comic_id, "storage_mode": "soft_ref", "import_source": path, "soft_ref_locator": path,
        "total_page": 3, "current_page": 1, **fields,
    })


def _zip(path, count):
    with zipfile.ZipFile(path, "w") as archive:
        for index in range(1, count + 1):
            archive.writestr(f"{index}.jpg", b"img")
    return str(path)


def test_comic_folder_to_archive(watch, comics, tmp_path):
    old = str(tmp_path / "old")
    for name in ("1.jpg", "2.jpg", "3.jpg"):
        _file(tmp_path / "old" / name)
    new = _zip(tmp_path / "高清.cbz", 5)
    _comic(comics, "LOCALA", old, score=8, tag_ids=["t"], current_page=2, read_mark="reading")
    _comic(comics, "LOCALB", new)

    service = SourceReplaceService()
    assert [item["id"] for item in service.replace("comic", "LOCALA", new)["duplicates"]] == ["LOCALB"]
    result = service.replace("comic", "LOCALA", new, confirm=True)
    assert (result["pages"], result["old_pages"], result["removed_ids"]) == (5, 3, ["LOCALB"])
    record, = comics.data["comics"]
    assert (record["score"], record["tag_ids"], record["current_page"], record["read_mark"]) == (8, ["t"], 2, "reading")
    assert record["source_version"] and path_key(comic_source_path(record["soft_ref_locator"])) == path_key(new)
    assert comics.covers == ["LOCALA"]
    assert reader_module.softref_comic_reader.get_page_count("LOCALA") == 5
    assert watch._replaced_paths("comic") == [old]
    # 旧文件夹里面分得再细也不再导入，旁边名字更长的不受影响
    roots = [path_key(old)]
    assert is_covered(os.path.join(old, "第1话"), roots) and not is_covered(old + "2", roots)

    from api.v1.comic import _comic_page_urls, _source_version

    urls = _comic_page_urls("LOCALA", ["1.jpg"], _source_version("LOCALA"))
    assert urls != _comic_page_urls("LOCALA", ["1.jpg"])


def test_comic_progress_follows_page_count(watch, comics, tmp_path):
    new = _zip(tmp_path / "new.zip", 2)
    _comic(comics, "LOCALA", str(tmp_path / "a"), current_page=3, read_mark="read")
    _comic(comics, "LOCALB", str(tmp_path / "b"), total_page=30, current_page=20, read_mark="reading")
    service = SourceReplaceService()
    service.replace("comic", "LOCALA", new)
    assert comics.find_item("LOCALA")["current_page"] == 2 and comics.find_item("LOCALA")["read_mark"] == "read"
    service.replace("comic", "LOCALB", new, confirm=True)
    assert comics.find_item("LOCALB")["current_page"] == 2 and comics.find_item("LOCALB")["read_mark"] == "reading"


def test_comic_bad_sources_change_nothing(watch, comics, tmp_path):
    _comic(comics, "LOCALA", str(tmp_path / "a"))
    _comic(comics, "COPY", str(tmp_path / "c"), storage_mode="")
    broken, empty = _file(tmp_path / "broken.zip", b"not a zip"), tmp_path / "empty"
    empty.mkdir()
    before = dict(comics.find_item("LOCALA"))
    for item, path in (("LOCALA", broken), ("LOCALA", str(empty)), ("LOCALA", _file(tmp_path / "x.txt")), ("COPY", str(empty))):
        with pytest.raises(ValueError):
            SourceReplaceService().replace("comic", item, path)
    assert comics.find_item("LOCALA") == before and not os.path.exists(tmp_path / "state.json")


def test_comic_archive_password(watch, comics, tmp_path, monkeypatch):
    new = _zip(tmp_path / "locked.zip", 4)
    _comic(comics, "LOCALA", str(tmp_path / "a"))
    reader = reader_module.softref_comic_reader
    real = reader._build_page_entries

    def locked(context, payload):
        if reader._get_password_for_archive(new, []) != "right":
            raise reader._password_required_error(new, [])
        return real(context, payload)

    monkeypatch.setattr(reader, "_build_page_entries", locked)
    service = SourceReplaceService()
    assert "password_required" in service.replace("comic", "LOCALA", new)
    assert "不对" in service.replace("comic", "LOCALA", new, password="bad")["password_required"]["message"]
    assert reader._load_password_store() == {"archives": {}}
    assert service.replace("comic", "LOCALA", new, password="right")["pages"] == 4
    assert reader._get_password_for_archive(new, []) == "right"


def test_browse_lists_usable_files(tmp_path):
    for name in ("第10集.mp4", "第2集.MKV", "a.zip", "b.txt"):
        _file(tmp_path / name)
    (tmp_path / "子").mkdir()
    service = SourceReplaceService()
    listing = service.browse("video", str(tmp_path))
    assert [f["name"] for f in listing["files"]] == ["第2集.MKV", "第10集.mp4"] and [d["name"] for d in listing["dirs"]] == ["子"]
    assert listing["parent"] == str(tmp_path.parent)
    assert [f["name"] for f in service.browse("comic", str(tmp_path))["files"]] == ["a.zip"]
    root = service.browse("comic", "")
    assert root["parent"] is None and root["dirs"]
    assert service.browse("video", root["dirs"][0]["path"])["parent"] == ""
    with pytest.raises(ValueError):
        service.browse("video", str(tmp_path / "没有"))


def test_special_digits_do_not_break_sorting():
    names = ["①", "２", "10", "a①b", "²"]
    assert sorted(names, key=natural_text_key)
    assert sorted(names, key=VideoAppService._natural_filename_key)