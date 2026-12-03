import json
import os
import sys
from pathlib import Path

import pytest


BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from infrastructure.persistence.json_storage import JsonStorage, clone_json_value
import infrastructure.persistence.json_storage as json_storage_module
from infrastructure.persistence.repositories import JsonDocumentRepository


@pytest.fixture
def storage(tmp_path, monkeypatch):
    JsonStorage._instances.clear()
    JsonStorage._locks.clear()
    JsonStorage.clear_snapshot_cache()
    JsonStorage._last_backup_ts.clear()
    monkeypatch.setattr(json_storage_module, "get_meta_dir", lambda: str(tmp_path))
    # 不触发 catalog index 同步
    monkeypatch.setattr(JsonStorage, "_sync_catalog_index_payload", staticmethod(lambda *a, **k: None))
    monkeypatch.delenv("ULTIMATE_JSON_PRETTY", raising=False)
    monkeypatch.delenv("ULTIMATE_JSON_BACKUP_INTERVAL_SECONDS", raising=False)
    monkeypatch.delenv("ULTIMATE_JSON_SNAPSHOT_CACHE", raising=False)
    instance = JsonStorage("comics_database.json")
    yield instance
    JsonStorage.clear_snapshot_cache()
    JsonStorage._last_backup_ts.clear()


def _seed(storage, comics):
    assert storage.write({"comics": comics, "total_comics": len(comics)})


def _write_externally(path, payload):
    """模拟外部进程以"临时文件 + 替换"的方式改写文件。"""
    temp = str(path) + ".ext"
    with open(temp, "w", encoding="utf-8") as fp:
        json.dump(payload, fp, ensure_ascii=False)
    os.replace(temp, path)


def test_find_item_returns_independent_copy(storage):
    _seed(storage, [{"id": "A", "tag_ids": ["t1"], "display": {"pages": [1]}}])

    first = storage.find_item("comics", "A")
    first["tag_ids"].append("mutated")
    first["display"]["pages"].append(2)

    second = storage.find_item("comics", "A")
    assert second == {"id": "A", "tag_ids": ["t1"], "display": {"pages": [1]}}


def test_find_item_reuses_parsed_snapshot_until_file_changes(storage, monkeypatch):
    _seed(storage, [{"id": "A"}, {"id": "B"}])
    calls = {"count": 0}
    original = JsonStorage._read_unlocked

    def counting_read(self):
        calls["count"] += 1
        return original(self)

    monkeypatch.setattr(JsonStorage, "_read_unlocked", counting_read)

    for _ in range(50):
        assert storage.find_item("comics", "A")["id"] == "A"
        assert storage.find_item("comics", " B ")["id"] == "B"
    assert storage.find_item("comics", "missing") is None
    assert calls["count"] == 1


def test_snapshot_invalidated_by_own_writes(storage):
    _seed(storage, [{"id": "A", "current_page": 1}])
    assert storage.find_item("comics", "A")["current_page"] == 1

    def bump(data):
        data["comics"][0]["current_page"] = 7
        return data

    assert storage.atomic_update(bump)
    assert storage.find_item("comics", "A")["current_page"] == 7


def test_snapshot_invalidated_by_external_writes(storage):
    _seed(storage, [{"id": "A", "current_page": 1}])
    assert storage.find_item("comics", "A")["current_page"] == 1

    _write_externally(storage.json_file, {"comics": [{"id": "A", "current_page": 2}]})

    assert storage.find_item("comics", "A")["current_page"] == 2


def test_read_still_returns_private_mutable_copy(storage):
    _seed(storage, [{"id": "A"}])
    storage.find_item("comics", "A")  # 预热快照

    data = storage.read()
    data["comics"].append({"id": "B"})

    assert storage.find_item("comics", "B") is None
    assert [item["id"] for item in storage.read_snapshot()["comics"]] == ["A"]


def test_find_items_keeps_document_order(storage):
    _seed(storage, [{"id": "A"}, {"id": "B"}, {"id": "C"}])
    assert [item["id"] for item in storage.find_items("comics", ["C", "A", ""])] == ["A", "C"]


def test_snapshot_cache_can_be_disabled(storage, monkeypatch):
    monkeypatch.setenv("ULTIMATE_JSON_SNAPSHOT_CACHE", "0")
    _seed(storage, [{"id": "A"}])
    assert storage.find_item("comics", "A")["id"] == "A"
    assert JsonStorage._snapshots == {}


def test_missing_file_returns_none_and_empty_snapshot(storage):
    assert storage.find_item("comics", "A") is None
    assert storage.read_snapshot()["comics"] == []


def test_document_repository_find_item(storage):
    _seed(storage, [{"id": "A", "storage_mode": "soft_ref"}])
    repo = JsonDocumentRepository("comics_database.json", "comics", "total_comics")
    assert repo.find_item("A")["storage_mode"] == "soft_ref"
    assert repo.find_item("B") is None


def test_writes_compact_json_by_default(storage, monkeypatch):
    _seed(storage, [{"id": "A", "title": "中文"}])
    text = Path(storage.json_file).read_text(encoding="utf-8")
    assert "\n" not in text
    assert "中文" in text

    monkeypatch.setenv("ULTIMATE_JSON_PRETTY", "1")
    _seed(storage, [{"id": "A", "title": "中文"}])
    assert "\n  " in Path(storage.json_file).read_text(encoding="utf-8")


def test_backup_is_throttled_within_interval(storage):
    backup = Path(storage.json_file + ".bkp")
    _seed(storage, [{"id": "v1"}])
    assert not backup.exists()  # 首次写入时还没有可备份的主文件

    _seed(storage, [{"id": "v2"}])  # 备份 v1
    assert json.loads(backup.read_text(encoding="utf-8"))["comics"][0]["id"] == "v1"

    _seed(storage, [{"id": "v3"}])  # 间隔内，不再覆盖备份
    assert json.loads(backup.read_text(encoding="utf-8"))["comics"][0]["id"] == "v1"


def test_backup_every_write_when_interval_is_zero(storage, monkeypatch):
    monkeypatch.setenv("ULTIMATE_JSON_BACKUP_INTERVAL_SECONDS", "0")
    backup = Path(storage.json_file + ".bkp")
    _seed(storage, [{"id": "v1"}])
    _seed(storage, [{"id": "v2"}])
    _seed(storage, [{"id": "v3"}])
    assert json.loads(backup.read_text(encoding="utf-8"))["comics"][0]["id"] == "v2"


def test_restore_backup_does_not_overwrite_backup_with_corrupt_file(storage, monkeypatch):
    monkeypatch.setenv("ULTIMATE_JSON_BACKUP_INTERVAL_SECONDS", "0")
    _seed(storage, [{"id": "good"}])
    _seed(storage, [{"id": "newer"}])  # .bkp = good
    Path(storage.json_file).write_text("{broken", encoding="utf-8")
    JsonStorage.clear_snapshot_cache()

    assert storage.find_item("comics", "good")["id"] == "good"
    backup = Path(storage.json_file + ".bkp")
    assert json.loads(backup.read_text(encoding="utf-8"))["comics"][0]["id"] == "good"
    assert json.loads(Path(storage.json_file).read_text(encoding="utf-8"))["comics"][0]["id"] == "good"


def test_clone_json_value_is_deep():
    source = {"a": [1, {"b": [2]}], "c": "x"}
    cloned = clone_json_value(source)
    cloned["a"][1]["b"].append(3)
    assert source == {"a": [1, {"b": [2]}], "c": "x"}
