from __future__ import annotations

from pathlib import Path

import pytest

from tests.shared.runtime_data import find_by_id, load_json, save_json


@pytest.mark.integration
def test_video_organize_enrich_local_metadata_prefers_primary_then_fallback_and_uses_first_result(
    fake_third_party_client,
    monkeypatch,
):
    client = fake_third_party_client["client"]
    meta_dir: Path = fake_third_party_client["meta_dir"]
    video_service_module = fake_third_party_client["video_service_module"]

    videos_path = meta_dir / "videos_database.json"
    tags_path = meta_dir / "tags_database.json"
    original_videos = load_json(videos_path)
    original_tags = load_json(tags_path)

    calls = []

    class FakeAdapter:
        def __init__(self, platform_name: str):
            self.platform_name = platform_name

        def search_videos(self, keyword, page=1, max_pages=1):
            calls.append(("search", self.platform_name, str(keyword), int(page), int(max_pages)))
            code = str(keyword or "").strip().upper()

            if self.platform_name == "video_alpha":
                if code == "ABP-111":
                    return {
                        "videos": [
                            {"video_id": "VA_111_FIRST", "title": "First On Video Alpha"},
                            {"video_id": "VA_111_SECOND", "title": "Second On Video Alpha"},
                        ]
                    }
                return {"videos": []}

            if self.platform_name == "video_beta":
                if code == "BUS-222":
                    return {
                        "videos": [
                            {"video_id": "VB_222_FIRST", "title": "First On Video Beta"},
                            {"video_id": "VB_222_SECOND", "title": "Second On Video Beta"},
                        ]
                    }
                return {"videos": []}

            return {"videos": []}

        def get_video_detail(self, video_id, movie_type=None):
            calls.append(("detail", self.platform_name, str(video_id)))
            normalized_id = str(video_id or "").strip().upper()
            if normalized_id == "VA_111_FIRST":
                return {
                    "video_id": "VA_111_FIRST",
                    "code": "ABP-111",
                    "title": "Video Alpha 标题",
                    "date": "2025-01-01",
                    "series": "Video Alpha 系列",
                    "actors": ["演员A"],
                    "tags": ["标签甲", "标签乙"],
                    "cover_url": "https://example.com/video-alpha-cover.jpg",
                    "thumbnail_images": ["https://example.com/video-alpha-thumb-1.jpg"],
                    "preview_video": "https://example.com/video-alpha-preview.mp4",
                }
            if normalized_id == "VB_222_FIRST":
                return {
                    "video_id": "VB_222_FIRST",
                    "code": "BUS-222",
                    "title": "Video Beta 首条标题",
                    "date": "2024-12-12",
                    "series": "Video Beta 系列",
                    "actors": ["演员B"],
                    "tags": ["标签乙", "标签丙"],
                    "cover_url": "https://example.com/video-beta-cover.jpg",
                    "thumbnail_images": ["https://example.com/video-beta-thumb-1.jpg"],
                    "preview_video": "https://example.com/video-beta-preview.mp4",
                }
            return {}

    fake_video_alpha = FakeAdapter("video_alpha")
    fake_video_beta = FakeAdapter("video_beta")

    monkeypatch.setattr(
        video_service_module.VideoAppService,
        "_build_video_metadata_adapters",
        lambda self: {"video_alpha": fake_video_alpha, "video_beta": fake_video_beta},
    )
    monkeypatch.setattr(video_service_module.VideoAppService, "cache_cover_to_static_async", lambda *args, **kwargs: None)
    monkeypatch.setattr(video_service_module.VideoAppService, "cache_thumbnail_images_async", lambda *args, **kwargs: None)
    monkeypatch.setattr(video_service_module.VideoAppService, "cache_preview_video_async", lambda *args, **kwargs: None)

    try:
        save_json(
            videos_path,
            {
                "collection_name": "Test Videos",
                "user": "test-user",
                "total_videos": 4,
                "last_updated": "2026-04-01",
                "videos": [
                    {"id": "LOCALV_A", "code": "ABP-111", "title": "原始A", "creator": "", "actors": [], "tag_ids": [], "is_deleted": False},
                    {"id": "LOCALV_B", "code": "BUS-222", "title": "原始B", "creator": "", "actors": [], "tag_ids": [], "is_deleted": False},
                    {"id": "LOCALV_C", "code": "NOMATCH-333", "title": "原始C", "creator": "", "actors": [], "tag_ids": [], "is_deleted": False},
                    {"id": "VA_REMOTE", "code": "REMOTE-1", "title": "非LOCAL", "creator": "", "actors": [], "tag_ids": [], "is_deleted": False},
                ],
            },
        )
        save_json(
            tags_path,
            {
                "collection_name": "Test Tags",
                "user": "test-user",
                "last_updated": "2026-04-01",
                "tags": [
                    {"id": "tag_video_001", "name": "标签乙", "content_type": "video", "create_time": "2026-04-01T00:00:00"},
                ],
            },
        )

        resp = client.post(
            "/api/v1/organize/run",
            json={"mode": "video", "action": "enrich_local_metadata"},
        )
        payload = resp.get_json()
        assert resp.status_code == 200
        assert payload["code"] == 200

        data = payload["data"] or {}
        assert data["search_platform_order"] == ["video_alpha", "video_beta"]
        assert data["matched_by_platform"] == {"video_alpha": 1, "video_beta": 1}
        assert "matched_on_video_alpha" not in data
        assert "matched_on_video_beta" not in data
        assert data["updated_records"] == 2
        assert data["skipped_no_match"] == 1
        assert data["skipped_already_enriched"] == 0
        assert data["created_tags"] >= 2

        assert ("search", "video_alpha", "ABP-111", 1, 1) in calls
        assert ("search", "video_alpha", "BUS-222", 1, 1) in calls
        assert ("search", "video_beta", "BUS-222", 1, 1) in calls
        assert ("detail", "video_beta", "VB_222_FIRST") in calls

        refreshed_videos = load_json(videos_path).get("videos") or []
        refreshed_tags = load_json(tags_path).get("tags") or []
        tag_names = {str(tag.get("name") or "") for tag in refreshed_tags}

        local_a = find_by_id(refreshed_videos, "LOCALV_A")
        local_b = find_by_id(refreshed_videos, "LOCALV_B")
        local_c = find_by_id(refreshed_videos, "LOCALV_C")
        assert local_a is not None
        assert local_b is not None
        assert local_c is not None

        assert local_a["title"] == "Video Alpha 标题"
        assert local_a["creator"] == ""  # 远端没给片商时不再用第一位演员顶替
        assert local_a["local_metadata_enriched"] is True

        assert local_b["title"] == "Video Beta 首条标题"
        assert local_b["creator"] == ""  # 同上：没有片商就留空
        assert local_b["local_metadata_enriched"] is True

        assert bool(local_c.get("local_metadata_enriched", False)) is False

        assert "标签甲" in tag_names
        assert "标签乙" in tag_names
        assert "标签丙" in tag_names
    finally:
        save_json(videos_path, original_videos)
        save_json(tags_path, original_tags)


@pytest.mark.integration
def test_video_local_metadata_refresh_updates_single_local_record_and_appends_tags(
    fake_third_party_client,
    monkeypatch,
):
    client = fake_third_party_client["client"]
    meta_dir: Path = fake_third_party_client["meta_dir"]
    video_service_module = fake_third_party_client["video_service_module"]

    videos_path = meta_dir / "videos_database.json"
    tags_path = meta_dir / "tags_database.json"
    original_videos = load_json(videos_path)
    original_tags = load_json(tags_path)

    class FakeAdapter:
        def __init__(self, platform_name: str):
            self.platform_name = platform_name

        def search_videos(self, keyword, page=1, max_pages=1):
            code = str(keyword or "").strip().upper()
            if self.platform_name == "video_alpha" and code == "ABP-111":
                return {"videos": [{"video_id": "VA_111", "title": "Remote title"}]}
            return {"videos": []}

        def get_video_detail(self, video_id, movie_type=None):
            if str(video_id or "").strip().upper() != "VA_111":
                return {}
            return {
                "video_id": "VA_111",
                "code": "ABP-111",
                "title": "Remote Updated Title",
                "date": "2026-01-01",
                "series": "Remote Series",
                "actors": ["Actor Remote"],
                "tags": ["ManualTag", "NewRemoteTag"],
                "cover_url": "https://example.com/remote-cover.jpg",
                "thumbnail_images": ["https://example.com/remote-thumb-1.jpg"],
                "preview_video": "https://example.com/remote-preview.mp4",
            }

    monkeypatch.setattr(
        video_service_module.VideoAppService,
        "_build_video_metadata_adapters",
        lambda self: {"video_alpha": FakeAdapter("video_alpha"), "video_beta": FakeAdapter("video_beta")},
    )
    monkeypatch.setattr(video_service_module.VideoAppService, "cache_cover_to_static_async", lambda *args, **kwargs: None)
    monkeypatch.setattr(video_service_module.VideoAppService, "cache_thumbnail_images_async", lambda *args, **kwargs: None)
    monkeypatch.setattr(video_service_module.VideoAppService, "cache_preview_video_async", lambda *args, **kwargs: None)

    try:
        save_json(
            videos_path,
            {
                "collection_name": "Test Videos",
                "user": "test-user",
                "total_videos": 2,
                "last_updated": "2026-04-01",
                "videos": [
                    {
                        "id": "LOCALV_A",
                        "code": "ABP-111",
                        "title": "Local Original Title",
                        "creator": "",
                        "actors": [],
                        "tag_ids": ["tag_video_manual"],
                        "is_deleted": False,
                    },
                    {
                        "id": "LOCALV_B",
                        "code": "ABP-222",
                        "title": "Other Local",
                        "creator": "",
                        "actors": [],
                        "tag_ids": [],
                        "is_deleted": False,
                    },
                ],
            },
        )
        save_json(
            tags_path,
            {
                "collection_name": "Test Tags",
                "user": "test-user",
                "last_updated": "2026-04-01",
                "tags": [
                    {"id": "tag_video_manual", "name": "ManualTag", "content_type": "video", "create_time": "2026-04-01T00:00:00"},
                ],
            },
        )

        resp = client.post(
            "/api/v1/video/local-metadata/refresh",
            json={"video_id": "LOCALV_A"},
        )
        payload = resp.get_json()
        assert resp.status_code == 200
        assert payload["code"] == 200

        data = payload["data"] or {}
        assert data["id"] == "LOCALV_A"
        assert data["title"] == "Remote Updated Title"
        assert data["creator"] == ""  # creator 表示片商，远端只给了演员
        assert data["metadata_refresh"]["matched_platform"] == "video_alpha"
        assert data["metadata_refresh"]["search_platform_order"] == ["video_alpha", "video_beta"]
        assert data["metadata_refresh"]["bound_tags"] >= 1

        refreshed_videos = load_json(videos_path).get("videos") or []
        refreshed_tags = load_json(tags_path).get("tags") or []
        tag_names = {str(tag.get("name") or "") for tag in refreshed_tags}

        local_a = find_by_id(refreshed_videos, "LOCALV_A")
        local_b = find_by_id(refreshed_videos, "LOCALV_B")
        assert local_a is not None
        assert local_b is not None
        assert local_a["local_metadata_enriched"] is True
        assert "tag_video_manual" in (local_a.get("tag_ids") or [])
        assert "NewRemoteTag" in tag_names
        assert local_b["title"] == "Other Local"
    finally:
        save_json(videos_path, original_videos)
        save_json(tags_path, original_tags)


@pytest.mark.integration
def test_video_enrich_rejects_login_page_and_repairs_polluted_titles(
    fake_third_party_client,
    monkeypatch,
):
    """
    用例描述:
    - 用例目的: FC2 等需要登录才能看的条目，刮削源返回登录页（标题「登入」）时不能覆盖本地标题；
      以前已经被「登入」污染的记录能恢复成番号并重新允许补全。
    - 测试步骤:
      1. 准备一条已被污染的本地视频（标题「登入」、已标记补全）和一条正常待补全的 FC2 视频。
      2. 刮削适配器对任何番号都返回标题为「登入」的结果，执行批量补全。
      3. 调用修复方法。
    - 预期结果:
      1. 待补全视频没有匹配（skipped_no_match），标题保持原样。
      2. 被污染的视频标题恢复成番号，补全标记清除。
    """
    meta_dir: Path = fake_third_party_client["meta_dir"]
    client = fake_third_party_client["client"]
    video_service_module = fake_third_party_client["video_service_module"]
    videos_path = meta_dir / "videos_database.json"
    original_videos = load_json(videos_path)

    class LoginWallAdapter:
        def search_videos(self, keyword, page=1, max_pages=1):
            return {"videos": [{"video_id": "LOGIN_1", "code": str(keyword), "title": "登入"}]}

        def get_video_detail(self, video_id, movie_type=None):
            return {"video_id": video_id, "code": "", "title": "登入 | JavDB"}

    monkeypatch.setattr(
        video_service_module.VideoAppService,
        "_build_video_metadata_adapters",
        lambda self: {"video_alpha": LoginWallAdapter()},
    )

    try:
        save_json(
            videos_path,
            {
                **original_videos,
                "videos": [
                    {
                        "id": "LOCALV_POLLUTED",
                        "code": "FC2-PPV-4536489",
                        "title": "登入",
                        "local_metadata_enriched": True,
                        "local_source_filename": "fc2-4536489本編2k.mp4",
                        "creator": "", "actors": [], "tag_ids": [], "is_deleted": False,
                    },
                    {
                        "id": "LOCALV_FRESH",
                        "code": "FC2-PPV-4502211",
                        "title": "FC2-PPV-4502211",
                        "creator": "", "actors": [], "tag_ids": [], "is_deleted": False,
                    },
                ],
            },
        )

        resp = client.post("/api/v1/organize/run", json={"mode": "video", "action": "enrich_local_metadata"})
        data = resp.get_json()["data"] or {}
        assert data["updated_records"] == 0
        assert data["skipped_no_match"] == 2

        fresh = find_by_id(load_json(videos_path).get("videos") or [], "LOCALV_FRESH")
        assert fresh["title"] == "FC2-PPV-4502211"

        fixed = video_service_module.VideoAppService().repair_junk_local_video_titles()
        assert fixed == 1
        polluted = find_by_id(load_json(videos_path).get("videos") or [], "LOCALV_POLLUTED")
        assert polluted["title"] == "FC2-PPV-4536489"
        assert polluted["local_metadata_enriched"] is False
    finally:
        save_json(videos_path, original_videos)
