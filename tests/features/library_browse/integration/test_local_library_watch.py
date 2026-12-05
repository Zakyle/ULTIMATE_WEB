from __future__ import annotations

import base64
import shutil
from pathlib import Path

import pytest
import requests

from tests.shared.runtime_data import find_by_id, load_json

# 1x1 PNG
_PNG = base64.b64decode(
    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8DwHwAFBQIAX8jx0gAAAABJRU5ErkJggg=="
)


def _api(base_url: str, method: str, path: str, **kwargs) -> dict:
    response = requests.request(method, f"{base_url}/api/v1{path}", timeout=60, **kwargs)
    assert response.status_code == 200, response.text
    payload = response.json()
    assert payload["code"] == 200, payload
    return payload["data"]


def _write_video(path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"\x00\x00\x00\x18ftypmp42" + path.name.encode("utf-8"))


def _write_page(path: Path) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(_PNG)


def _videos(meta_dir: Path) -> list:
    return load_json(meta_dir / "videos_database.json").get("videos", [])


def _comics(meta_dir: Path) -> list:
    return load_json(meta_dir / "comics_database.json").get("comics", [])


def _purge(base_url: str, content_type: str, source: Path, ids: list) -> None:
    """删掉测试源文件，再按 id 清理失效记录，不影响同一运行环境里的其它用例。"""
    shutil.rmtree(source, ignore_errors=True)
    ids = [item for item in ids if item]
    if ids:
        _api(base_url, "POST", "/local-library/missing/cleanup", json={"content_type": content_type, "ids": ids})


def _video_by_title(meta_dir: Path, title: str) -> dict:
    matched = [item for item in _videos(meta_dir) if item.get("title") == title]
    assert len(matched) == 1, [item.get("title") for item in _videos(meta_dir)]
    return matched[0]


@pytest.mark.integration
def test_watch_folder_video_sync_groups_parts_and_detects_missing(integration_runtime, tmp_path):
    """
    用例描述:
    - 用例目的: 监视文件夹自动导入视频时把分P合并成一个视频；源文件被删后能检测并清理。
    - 测试步骤:
      1. 准备「旅行 P1/P2」两个分P文件和一个独立视频，登记为视频监视文件夹并同步。
      2. 再同步一次，确认已导入的不会重复导入；新增 P3 后同步，追加为原视频的第 3 个分P。
      3. 删掉一个分P和独立视频，检测失效：分P视频为部分失效、独立视频为失效。
      4. 先只清理部分失效的条目，再一键清理全部。
    - 预期结果:
      1. 分P视频只有一条记录且包含 2 个分P；独立视频单独一条。
      2. 第二次同步导入数为 0。
      3. 失效列表包含两条，状态分别为 partial / missing。
      4. 部分失效的视频只剩 2 个分P；失效视频的记录被删除；磁盘上剩余文件保持不动。
    """
    base_url = integration_runtime["base_url"]
    meta_dir = integration_runtime["meta_dir"]
    source = tmp_path / "watched_videos"
    _write_video(source / "旅行记录 P1.mp4")
    _write_video(source / "旅行记录 P2.mp4")
    _write_video(source / "独立短片.mp4")

    folder = _api(base_url, "POST", "/local-library/watch/folders", json={"content_type": "video", "path": str(source)})
    created_ids = []
    try:
        first = _api(base_url, "POST", f"/local-library/watch/folders/{folder['id']}/sync")
        assert first["status"] == "ok", first
        assert first["imported"] == 2

        trip = _video_by_title(meta_dir, "旅行记录")
        assert len(trip["display"]["local_episodes"]) == 2
        solo = _video_by_title(meta_dir, "独立短片")
        created_ids = [trip["id"], solo["id"]]

        second = _api(base_url, "POST", f"/local-library/watch/folders/{folder['id']}/sync")
        assert second["imported"] == 0

        # 后来新增的分P追加到原视频，而不是新建一个
        _write_video(source / "旅行记录 P3.mp4")
        third = _api(base_url, "POST", f"/local-library/watch/folders/{folder['id']}/sync")
        assert third["imported"] == 1
        trip = find_by_id(_videos(meta_dir), trip["id"])
        assert [episode["name"] for episode in trip["display"]["local_episodes"]][-1] == "旅行记录 P3.mp4"

        (source / "旅行记录 P2.mp4").unlink()
        (source / "独立短片.mp4").unlink()
        missing = _api(base_url, "GET", "/local-library/missing", params={"content_type": "video", "refresh": "1"})
        by_id = {item["id"]: item for item in missing["items"]}
        assert by_id[trip["id"]]["status"] == "partial"
        assert by_id[trip["id"]]["missing_episodes"] == [2]
        assert by_id[solo["id"]]["status"] == "missing"

        pruned = _api(base_url, "POST", "/local-library/missing/cleanup", json={"content_type": "video", "ids": [trip["id"]]})
        assert pruned["pruned_ids"] == [trip["id"]]
        assert len(find_by_id(_videos(meta_dir), trip["id"])["display"]["local_episodes"]) == 2

        cleared = _api(base_url, "POST", "/local-library/missing/cleanup", json={"content_type": "video", "ids": [solo["id"]]})
        assert cleared["removed_ids"] == [solo["id"]]
        assert find_by_id(_videos(meta_dir), solo["id"]) is None
        assert find_by_id(_videos(meta_dir), trip["id"]) is not None
        assert (source / "旅行记录 P1.mp4").is_file()
    finally:
        _api(base_url, "DELETE", f"/local-library/watch/folders/{folder['id']}")
        _purge(base_url, "video", source, created_ids)


@pytest.mark.integration
def test_merge_local_videos_into_parts_keeps_files(integration_runtime, tmp_path):
    """
    用例描述:
    - 用例目的: 两个独立的本地视频可以手动合并成一个视频的两个分P。
    - 预期结果: 目标视频变成 2 个分P，被并入的视频记录删除，磁盘文件都还在。
    """
    base_url = integration_runtime["base_url"]
    meta_dir = integration_runtime["meta_dir"]
    source = tmp_path / "merge_videos"
    _write_video(source / "合并甲.mp4")
    _write_video(source / "合并乙.mp4")
    _api(
        base_url,
        "POST",
        "/video/local-import/from-path",
        json={"source_path": str(source), "import_mode": "softlink_ref", "grouping_mode": "per_file"},
    )
    first = _video_by_title(meta_dir, "合并甲")
    second = _video_by_title(meta_dir, "合并乙")

    merged = _api(base_url, "POST", "/video/local-episodes/merge", json={"target_id": first["id"], "source_ids": [second["id"]]})
    assert merged["episode_count"] == 2
    assert find_by_id(_videos(meta_dir), second["id"]) is None
    episodes = find_by_id(_videos(meta_dir), first["id"])["display"]["local_episodes"]
    assert [episode["name"] for episode in episodes] == ["合并甲.mp4", "合并乙.mp4"]
    assert (source / "合并甲.mp4").is_file() and (source / "合并乙.mp4").is_file()

    removed = _api(base_url, "POST", "/video/local-episodes/remove", json={"video_id": first["id"], "episode_index": 2})
    assert removed["episode_count"] == 1
    _purge(base_url, "video", source, [first["id"]])


@pytest.mark.integration
def test_watch_folder_comic_sync_and_missing_cleanup(integration_runtime, tmp_path):
    """
    用例描述:
    - 用例目的: 漫画监视文件夹自动识别作品层导入（含章节目录）；作品目录被删后可清理记录。
    - 预期结果: 两部作品各一条记录（章节作品的页数为各章合计）；重复同步不重复导入；删掉的作品被检测并清理。
    """
    base_url = integration_runtime["base_url"]
    meta_dir = integration_runtime["meta_dir"]
    source = tmp_path / "watched_comics"
    _write_page(source / "作品甲" / "001.png")
    _write_page(source / "作品甲" / "002.png")
    _write_page(source / "作品乙" / "第1话" / "001.png")
    _write_page(source / "作品乙" / "第2话" / "001.png")
    _write_page(source / "作品乙" / "第2话" / "002.png")

    folder = _api(base_url, "POST", "/local-library/watch/folders", json={"content_type": "comic", "path": str(source)})
    created_ids = []
    try:
        first = _api(base_url, "POST", f"/local-library/watch/folders/{folder['id']}/sync")
        assert first["status"] == "ok", first
        assert first["imported"] == 2
        comics = {item["title"]: item for item in _comics(meta_dir) if item.get("title") in {"作品甲", "作品乙"}}
        assert comics["作品甲"]["total_page"] == 2
        assert comics["作品乙"]["total_page"] == 3
        created_ids = [item["id"] for item in comics.values()]

        again = _api(base_url, "POST", f"/local-library/watch/folders/{folder['id']}/sync")
        assert again["imported"] == 0

        shutil.rmtree(source / "作品甲")
        missing = _api(base_url, "GET", "/local-library/missing", params={"content_type": "comic", "refresh": "1"})
        assert [item["id"] for item in missing["items"]] == [comics["作品甲"]["id"]]

        cleared = _api(base_url, "POST", "/local-library/missing/cleanup", json={"content_type": "comic", "all": True})
        assert cleared["removed_ids"] == [comics["作品甲"]["id"]]
        assert find_by_id(_comics(meta_dir), comics["作品乙"]["id"]) is not None
    finally:
        _api(base_url, "DELETE", f"/local-library/watch/folders/{folder['id']}")
        _purge(base_url, "comic", source, created_ids)


@pytest.mark.integration
def test_local_video_import_queues_post_processing_and_respects_toggle(integration_runtime, tmp_path):
    """
    用例描述:
    - 用例目的: 本地视频导入后自动排进「补全 / 截图」后台队列；关闭开关后不再排队。
    - 预期结果: 开关开启时 auto_processing_queued 等于新视频数，队列最终跑空；关闭后为 0。
    """
    import time as _time

    base_url = integration_runtime["base_url"]
    meta_dir = integration_runtime["meta_dir"]
    first_dir = tmp_path / "auto_on"
    second_dir = tmp_path / "auto_off"
    _write_video(first_dir / "自动处理甲.mp4")
    _write_video(second_dir / "自动处理乙.mp4")
    created_ids = []
    try:
        result = _api(
            base_url,
            "POST",
            "/video/local-import/from-path",
            json={"source_path": str(first_dir), "import_mode": "softlink_ref", "grouping_mode": "smart"},
        )
        created_ids.extend(result["imported_ids"])
        assert result["auto_processing_queued"] == 1

        deadline = _time.time() + 30
        processing = {}
        while _time.time() < deadline:
            processing = _api(base_url, "GET", "/local-library/watch")["processing"]
            if not processing["running_id"] and processing["queued"] == 0:
                break
            _time.sleep(0.5)
        assert processing["queued"] == 0 and not processing["running_id"], processing
        assert processing["done"] >= 1

        _api(base_url, "PUT", "/local-library/watch/settings", json={"auto_process_videos": False})
        off = _api(
            base_url,
            "POST",
            "/video/local-import/from-path",
            json={"source_path": str(second_dir), "import_mode": "softlink_ref", "grouping_mode": "smart"},
        )
        created_ids.extend(off["imported_ids"])
        assert off["auto_processing_queued"] == 0
        assert _video_by_title(meta_dir, "自动处理乙")
    finally:
        _api(base_url, "PUT", "/local-library/watch/settings", json={"auto_process_videos": True})
        shutil.rmtree(second_dir, ignore_errors=True)
        _purge(base_url, "video", first_dir, created_ids)
