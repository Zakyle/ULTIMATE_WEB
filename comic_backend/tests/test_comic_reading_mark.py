"""已读要确认；已读之后进度不再变，手动改成未读 / 在读才解开。"""
import threading

from application.comic_app_service import ComicAppService
from application.comic_reading_status import comic_reading_status
from application.recommendation_app_service import RecommendationAppService
from domain.comic import Comic
from domain.recommendation import Recommendation


class _Repo:
    """像真的仓库一样：每次读出来都是新的一份，存进去的是字典。"""

    def __init__(self, cls, item):
        self.cls = cls
        self.data = {item.id: item.to_dict()}

    def get_by_id(self, item_id):
        raw = self.data.get(item_id)
        return self.cls.from_dict(raw) if raw else None

    def save(self, item):
        self.data[item.id] = item.to_dict()
        return True


def _comic_service(**fields):
    service = object.__new__(ComicAppService)
    service._comic_repo = _Repo(Comic, Comic.from_dict({"id": "A", "title": "t", "total_page": 20, "current_page": 1, **fields}))
    return service


def _preview_service(**fields):
    service = object.__new__(RecommendationAppService)
    service._recommendation_repo = _Repo(
        Recommendation, Recommendation.from_dict({"id": "A", "title": "t", "total_page": 20, "current_page": 1, **fields})
    )
    return service


def _check_flow(service):
    # 翻到最后一页还是在读，要确认了才算已读
    data = service.update_progress("A", 20).data
    assert (data["current_page"], data["reading_status"]) == (20, "reading")
    data = service.set_reading_status("A", "read").data
    assert (data["current_page"], data["reading_status"]) == (20, "read")
    # 已读后重看，进度不动，最近阅读时间照记
    data = service.update_progress("A", 3).data
    assert (data["current_page"], data["reading_status"]) == (20, "read")
    assert data["last_read_time"]
    # 改成在读：页码留着，之后能变
    assert service.set_reading_status("A", "reading").data["current_page"] == 20
    assert service.update_progress("A", 5).data["current_page"] == 5
    # 没读完也能直接标成已读
    assert service.set_reading_status("A", "read").data["current_page"] == 20
    # 改成未读：回到第 1 页，再翻页就是在读
    data = service.set_reading_status("A", "unread").data
    assert (data["current_page"], data["reading_status"]) == (1, "unread")
    assert service.update_progress("A", 2).data["reading_status"] == "reading"
    assert not service.set_reading_status("A", "whatever").success
    assert not service.set_reading_status("B", "read").success
    assert not service.update_progress("A", 21).success


def test_local_flow():
    _check_flow(_comic_service())


def test_preview_flow():
    _check_flow(_preview_service())


def test_old_items_without_mark():
    # 加这个字段以前读完的：仍是已读，重看也不会把进度冲掉
    service = _comic_service(current_page=20)
    data = service.update_progress("A", 2).data
    assert (data["current_page"], data["reading_status"], data["read_mark"]) == (20, "read", "")
    # 以前读到一半的：接着读
    service = _comic_service(current_page=9)
    assert service.update_progress("A", 10).data["reading_status"] == "reading"


def test_single_page_needs_confirm():
    service = _comic_service(total_page=1)
    service.record_comic_activity("A", read_seconds=30)
    assert comic_reading_status(service._comic_repo.get_by_id("A")) == "reading"
    assert service.set_reading_status("A", "read").data["reading_status"] == "read"
    service.record_comic_activity("A", read_seconds=30)
    assert comic_reading_status(service._comic_repo.get_by_id("A")) == "read"
    # 手动标成未读：读过多少秒都不影响
    assert service.set_reading_status("A", "unread").data["reading_status"] == "unread"


def test_progress_saved_while_marking_does_not_undo_the_mark():
    service = _comic_service()
    repo = service._comic_repo
    entered, release = threading.Event(), threading.Event()
    original = repo.save

    def slow_save(item):
        if threading.current_thread().name == "progress":
            entered.set()
            release.wait(3)
        return original(item)

    repo.save = slow_save
    progress = threading.Thread(target=service.update_progress, args=("A", 20), name="progress")
    progress.start()
    assert entered.wait(3)
    mark = threading.Thread(target=service.set_reading_status, args=("A", "read"))
    mark.start()
    mark.join(0.2)
    release.set()
    progress.join(3)
    mark.join(3)
    assert comic_reading_status(repo.get_by_id("A")) == "read"
