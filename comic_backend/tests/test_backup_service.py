"""备份：内容变了才存、按时间段保留、另存、整体恢复。"""
import json
import os
from datetime import datetime, timedelta

import application.backup_service as module
from application.backup_service import BackupService, names_to_keep


def _write(meta, name, payload):
    (meta / name).write_text(json.dumps(payload), encoding="utf-8")


def _service(tmp_path, monkeypatch):
    meta = tmp_path / "meta"
    meta.mkdir()
    _write(meta, "comics_database.json", {"comics": [{"id": "a", "page": 3}, {"id": "b", "is_deleted": True}]})
    _write(meta, "playback_positions.json", {"positions": {"x": 1}})
    _write(meta, "sync_pairing.json", {"token": "secret"})
    service = BackupService(str(meta))

    def write_document(file_name, document):
        _write(meta, file_name, document)
        return True

    monkeypatch.setattr(service, "_write_document", write_document)
    return meta, service


def test_auto_backup_only_when_content_changed(tmp_path, monkeypatch):
    meta, service = _service(tmp_path, monkeypatch)
    first = service.create("auto")
    assert first
    _write(meta, "comics_database.json", {"comics": [{"id": "a", "page": 3}, {"id": "b", "is_deleted": True}]})
    assert service.create("auto") == ""  # 重写了一遍但内容一样
    assert BackupService(str(meta)).create("auto") == ""  # 重启后也认得
    _write(meta, "playback_positions.json", {"positions": {"x": 2}})
    assert service.create("auto")
    item = service.overview()["snapshots"][-1]
    assert item["counts"]["comics"] == 1 and item["name"] == first


def test_backups_made_in_the_same_second_keep_their_order(tmp_path, monkeypatch):
    _meta, service = _service(tmp_path, monkeypatch)
    names = [service.create("auto"), service.create("manual"), service.create("restore")]
    assert [item["name"] for item in service.overview()["snapshots"]] == names[::-1]


def test_restore_puts_everything_back_and_can_be_undone(tmp_path, monkeypatch):
    meta, service = _service(tmp_path, monkeypatch)
    old = service.create("manual")
    _write(meta, "comics_database.json", {"comics": []})
    _write(meta, "playback_positions.json", {"positions": {}})
    result = service.restore(old)
    assert result.success, result.message
    assert json.loads((meta / "comics_database.json").read_text())["comics"][0]["page"] == 3
    assert json.loads((meta / "playback_positions.json").read_text())["positions"] == {"x": 1}
    assert service.restore(result.data["before"]).success
    assert json.loads((meta / "comics_database.json").read_text())["comics"] == []


def test_restore_rejects_bad_names_and_broken_files(tmp_path, monkeypatch):
    meta, service = _service(tmp_path, monkeypatch)
    before = (meta / "comics_database.json").read_text()
    for name in ("", "../x.zip", "..\\20261224_153000.zip", "20261224_153000.zip"):
        assert not service.restore(name).success
    os.makedirs(service._dir, exist_ok=True)
    with open(os.path.join(service._dir, "20261224_153000.zip"), "wb") as handle:
        handle.write(b"broken")
    assert not service.restore("20261224_153000.zip").success
    assert (meta / "comics_database.json").read_text() == before


def test_broken_source_file_is_never_backed_up(tmp_path, monkeypatch):
    meta, service = _service(tmp_path, monkeypatch)
    assert service.create("auto")
    (meta / "comics_database.json").write_text("{坏", encoding="utf-8")
    try:
        service.create("auto")
        raise AssertionError("应该报错")
    except ValueError:
        pass
    assert len(service.overview()["snapshots"]) == 1


def test_extra_folder_gets_copies_and_recovers_when_drive_returns(tmp_path, monkeypatch):
    meta, service = _service(tmp_path, monkeypatch)
    first = service.create("auto")
    extra = tmp_path / "usb"
    assert not service.set_extra_dir(str(extra)).success  # 不存在
    assert not service.set_extra_dir(str(meta)).success  # 不能存在数据目录里
    extra.mkdir()
    assert service.set_extra_dir(str(extra)).success
    copies = extra / "Ultimate备份" / "normal"
    assert [path.name for path in copies.iterdir()] == [first]

    extra.rename(tmp_path / "unplugged")
    _write(meta, "playback_positions.json", {"positions": {"x": 9}})
    second = service.create("auto")
    assert second and service.overview()["extra_error"]
    (tmp_path / "unplugged").rename(extra)
    service.tick()
    assert not service.overview()["extra_error"]
    assert {path.name for path in copies.iterdir()} == {first, second}
    # 本机的没了，也能从另存的恢复
    os.remove(os.path.join(service._dir, first))
    assert service.restore(first).success
    assert "sync_pairing.json" not in module.zipfile.ZipFile(copies / first).namelist()


def test_retention_keeps_hourly_daily_weekly():
    now = datetime(2026, 12, 24, 15, 30)
    names = [f"{now - timedelta(minutes=10 * step):%Y%m%d_%H%M%S}.zip" for step in range(6 * 24 * 60)]  # 60 天，10 分钟一份
    kept = sorted(names_to_keep(names, now), reverse=True)
    assert names[0] in kept
    recent = [name for name in kept if now - module.snapshot_time(name) <= timedelta(hours=24)]
    assert 34 <= len(recent) <= 37  # 最近 2 小时全留，之后每小时一份
    month = [name for name in kept if timedelta(hours=24) < now - module.snapshot_time(name) <= timedelta(days=30)]
    assert 29 <= len(month) <= 31
    assert 4 <= len(kept) - len(recent) - len(month) <= 6
    # 再筛一遍不会越筛越少
    assert names_to_keep(kept, now) == set(kept)
    # 只剩一份很老的也不删
    assert names_to_keep(["20200101_000000.zip"], now) == {"20200101_000000.zip"}
