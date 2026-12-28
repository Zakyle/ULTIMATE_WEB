"""漫画书签存在电脑上，各设备共用。"""
import pytest

import application.comic_bookmark_service as module
from application.comic_bookmark_service import ComicBookmarkService


class _MemoryStorage:
    def __init__(self, bookmarks=None):
        self.document = {"bookmarks": bookmarks or {}}
        self.writes = 0

    def read_document(self):
        return self.document

    def atomic_update_document(self, update):
        updated = update(self.document)
        if updated is None:
            return False
        self.document = updated
        self.writes += 1
        return True


def _pages(items):
    return [item["page"] for item in items]


def test_add_remove_and_order():
    service = ComicBookmarkService(_MemoryStorage())
    service.set("A", 12, True)
    service.set("A", "3", True)
    assert _pages(service.set("A", 12, True)) == [3, 12]
    assert _pages(service.list("B")) == []
    assert all(item["created_at"] > 0 for item in service.list("A"))
    assert _pages(service.set("A", 3, False)) == [12]
    assert service.set("A", 12, False) == []
    assert service._storage.document["bookmarks"] == {}


def test_adding_twice_keeps_the_first_time(monkeypatch):
    service = ComicBookmarkService(_MemoryStorage({"A": [{"page": 5, "created_at": 7}]}))
    assert service.set("A", 5, True) == [{"page": 5, "created_at": 7}]


@pytest.mark.parametrize("comic_id,page", [("", 1), ("A", 0), ("A", -1), ("A", None), ("A", "x"), ("A", 10**9), ("A" * 201, 1)])
def test_rejects_bad_input(comic_id, page):
    with pytest.raises(ValueError):
        ComicBookmarkService(_MemoryStorage()).set(comic_id, page, True)


def test_limit(monkeypatch):
    monkeypatch.setattr(module, "MAX_PER_COMIC", 2)
    service = ComicBookmarkService(_MemoryStorage())
    service.set("A", 1, True)
    service.set("A", 2, True)
    with pytest.raises(ValueError):
        service.set("A", 3, True)
    assert _pages(service.set("A", 1, False)) == [2]


def test_damaged_entries_are_skipped():
    service = ComicBookmarkService(_MemoryStorage({"A": [{"page": 2}, {"page": "x"}, None, {"page": True}, {"page": 2, "created_at": 3}], "B": "?"}))
    assert service.list("A") == [{"page": 2, "created_at": 3}]
    assert service.list("B") == []


def test_drop_only_writes_when_needed():
    storage = _MemoryStorage({"A": [{"page": 2}], "B": [{"page": 3}]})
    service = ComicBookmarkService(storage)
    service.drop(["C"])
    assert storage.writes == 0
    service.drop(["A", "C"])
    assert list(storage.document["bookmarks"]) == ["B"]
