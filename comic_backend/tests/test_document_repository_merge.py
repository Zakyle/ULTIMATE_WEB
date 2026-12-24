"""save_changes / add_items：耗时操作结束时只写变了的字段，期间别处的改动都保留。"""
import copy

from infrastructure.persistence.repositories.document_repository import JsonDocumentRepository


class _Storage:
    def __init__(self, data):
        self.data = data
        self.writes = 0

    def read(self):
        return copy.deepcopy(self.data)

    def atomic_update(self, update, max_retries=3, catalog_index_changed_ids=None):
        updated = update(copy.deepcopy(self.data))
        if updated is None:
            return False
        self.data = updated
        self.writes += 1
        return True


def _repo(items):
    repo = object.__new__(JsonDocumentRepository)
    repo._storage = _Storage({"comics": items})
    repo._root_key, repo._root_type, repo._count_key = "comics", "list", "total_comics"
    return repo


def test_save_changes_only_writes_changed_fields():
    repo = _repo([{"id": "a", "page": 3, "old": 1}, {"id": "b", "page": 1}, {"id": "gone"}])
    before = repo.read_items()
    after = copy.deepcopy(before)
    after[0]["score"] = 5
    after[0].pop("old")
    after[2]["score"] = 1
    # 期间：a 翻到 50 页，c 新加进来，gone 被删掉
    repo._storage.data["comics"] = [{"id": "a", "page": 50, "old": 1}, {"id": "b", "page": 9}, {"id": "c"}]

    assert repo.save_changes(before, after)
    assert repo.read_items() == [{"id": "a", "page": 50, "score": 5}, {"id": "b", "page": 9}, {"id": "c"}]


def test_save_changes_without_changes_does_not_write():
    repo = _repo([{"id": "a", "page": 3}])
    items = repo.read_items()
    assert repo.save_changes(items, copy.deepcopy(items))
    assert repo._storage.writes == 0


def test_add_items_keeps_existing():
    repo = _repo([{"id": "a", "page": 3}])
    assert repo.add_items([{"id": "a", "page": 1}, {"id": "b"}, {"id": "b"}])
    assert repo.read_items() == [{"id": "a", "page": 3}, {"id": "b"}]
    assert repo._storage.data["total_comics"] == 2
