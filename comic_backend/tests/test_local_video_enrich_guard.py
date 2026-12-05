"""本地视频按番号补全时的远端结果校验（全程离线）。

背景：FC2 影片在 javdb 上需要登录，插件把登录页当详情返回，标题变成「登入」并覆盖了本地标题。
这里覆盖：登录页 / 错误页标题识别、番号必须对得上、搜索结果第一条不对时继续找后面的、
异常番号（LOCALERR_）不去搜。
"""
from __future__ import annotations

import sys
from pathlib import Path

import pytest

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from application.video_app_service import VideoAppService


def _service() -> VideoAppService:
    # 这些校验方法不依赖仓储，跳过 __init__ 避免加载数据目录
    return VideoAppService.__new__(VideoAppService)


class _FakeAdapter:
    def __init__(self, search_videos, details=None, by_code=None):
        self._search_videos = search_videos
        self._details = details or {}
        self._by_code = by_code
        self.searched = []

    def search_videos(self, keyword, page=1, max_pages=1):
        self.searched.append(keyword)
        return {"videos": list(self._search_videos)}

    def get_video_detail(self, video_id):
        return self._details.get(video_id, {})

    def get_video_by_code(self, code):
        return self._by_code or {}


@pytest.mark.parametrize(
    "title",
    ["登入", "登入 | JavDB", "請登入", "登录", "Login", "Sign in - Site", "Just a moment...", "404 Not Found", "Access Denied", "验证"],
)
def test_junk_titles_are_detected(title):
    assert VideoAppService._is_junk_remote_title(title)


@pytest.mark.parametrize(
    "title",
    ["FC2-PPV-4536489 素人", "登入口的故事完整版", "ABC-123 The Login Story", "Error Correction 101", ""],
)
def test_real_titles_are_kept(title):
    assert not VideoAppService._is_junk_remote_title(title)


def test_login_page_detail_is_rejected_for_fc2():
    service = _service()
    code = service.extract_code_from_filename("fc2-4536489本編2k")
    assert code == "FC2-PPV-4536489"
    adapter = _FakeAdapter(
        search_videos=[{"video_id": "abc", "code": "FC2-PPV-4536489", "title": "登入"}],
        details={"abc": {"video_id": "abc", "code": "FC2-PPV-4536489", "title": "登入"}},
    )
    assert service._search_first_video_detail(adapter, code) == {}


def test_mismatched_first_result_is_skipped():
    service = _service()
    adapter = _FakeAdapter(
        search_videos=[
            {"video_id": "1", "code": "ABC-999", "title": "无关影片"},
            {"video_id": "2", "code": "ABC-123", "title": "ABC-123 正确影片"},
        ],
        details={
            "1": {"video_id": "1", "code": "ABC-999", "title": "无关影片", "cover_url": "x"},
            "2": {"video_id": "2", "code": "ABC-123", "title": "ABC-123 正确影片", "cover_url": "y"},
        },
    )
    matched = service._search_first_video_detail(adapter, "ABC-123")
    assert matched["video_id"] == "2"
    assert matched["detail"]["title"] == "ABC-123 正确影片"


def test_no_matching_code_returns_empty():
    service = _service()
    adapter = _FakeAdapter(search_videos=[{"video_id": "9", "code": "", "title": "随便一个视频"}])
    assert service._search_first_video_detail(adapter, "ABC-123") == {}


def test_login_detail_falls_back_to_search_summary():
    service = _service()
    adapter = _FakeAdapter(
        search_videos=[{"video_id": "5", "code": "FC2-PPV-111111", "title": "FC2-PPV-111111 真实标题", "cover_url": "c"}],
        details={"5": {"video_id": "5", "code": "FC2-PPV-111111", "title": "登入"}},
    )
    matched = service._search_first_video_detail(adapter, "FC2-PPV-111111")
    assert matched["detail"]["title"] == "FC2-PPV-111111 真实标题"


def test_abnormal_code_is_not_searched():
    service = _service()
    adapter = _FakeAdapter(search_videos=[{"video_id": "1", "code": "LOCALERR_X", "title": "x"}])
    assert service._search_first_video_detail(adapter, "LOCALERR_ABCDEF") == {}
    assert adapter.searched == []


# ---------- 视频「作者」改为片商 ----------

from application.list_query_support import extract_available_actors  # noqa: E402
from domain.video import Video  # noqa: E402
from domain.video.entity import video_maker_from_detail  # noqa: E402


def test_maker_is_read_from_detail_without_actor_fallback():
    assert video_maker_from_detail({"maker": "S1 NO.1 STYLE", "actors": ["A"]}) == "S1 NO.1 STYLE"
    assert video_maker_from_detail({"studio": "Studio X"}) == "Studio X"
    assert video_maker_from_detail({"actors": ["A", "B"]}) == ""
    assert video_maker_from_detail(None) == ""


def test_old_records_no_longer_fill_creator_from_actors():
    assert Video.from_dict({"id": "v", "actors": ["A"]}).creator == ""


def test_apply_remote_detail_sets_maker_and_clears_actor_creator():
    service = _service()
    video = Video(id="LOCAL1", code="ABC-123", creator="演员甲")
    video.actors = ["演员甲"]
    service._apply_remote_detail_to_video(video, {"maker": "S1", "actors": ["演员甲"]}, {})
    assert video.creator == "S1"

    other = Video(id="LOCAL2", code="ABC-124", creator="演员乙")
    other.actors = ["演员乙"]
    service._apply_remote_detail_to_video(other, {"actors": ["演员乙"]}, {})
    assert other.creator == ""


class _MemoryRepo:
    def __init__(self, items):
        self.items = items
        self.saved = []

    def get_all(self):
        return list(self.items)

    def save_many(self, items):
        self.saved.extend(items)
        return len(items)


def test_repair_clears_creator_duplicating_actor_only():
    service = _service()
    dup = Video(id="LOCAL1", creator="A")
    dup.actors = ["A", "B"]
    maker = Video(id="LOCAL2", creator="S1")
    maker.actors = ["A"]
    service._video_repo = _MemoryRepo([dup, maker])
    service._video_rec_repo = _MemoryRepo([])
    assert service.repair_video_creator_actor_duplicates() == 1
    assert dup.creator == "" and maker.creator == "S1"


def test_actor_filter_options_exclude_maker():
    items = [{"creator": "S1", "actors": ["A", "B"]}, {"creator": "", "actor": "C"}]
    assert extract_available_actors(items) == ["A", "B", "C"]
