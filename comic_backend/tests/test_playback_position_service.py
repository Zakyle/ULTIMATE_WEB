"""播放位置存在电脑上，各设备共用。"""
from types import SimpleNamespace

import application.playback_position_service as module
from application.playback_position_service import PlaybackPositionService


class _MemoryStorage:
    def __init__(self):
        self.document = {"positions": {}}

    def read_document(self):
        return self.document

    def atomic_update_document(self, update):
        self.document = update(self.document)
        return True


def _service():
    return PlaybackPositionService(_MemoryStorage())


def test_latest_save_wins_and_zero_is_kept():
    service = _service()
    service.save("video:A:1", 100.7)
    service.save("video:A:1", 40)
    assert service.get(["video:A:1", "video:B:1"])["video:A:1"]["seconds"] == 40
    service.save("video:A:1", 0)
    assert service.get(["video:A:1", "video:B:1"]).keys() == {"video:A:1"}
    assert service.get(["video:A:1"])["video:A:1"]["seconds"] == 0


def test_legacy_never_replaces_real_and_keeps_furthest():
    service = _service()
    assert service.save("k", 50, legacy=True)["seconds"] == 50
    assert service.save("k", 30, legacy=True)["seconds"] == 50
    assert service.save("k", 80, legacy=True)["seconds"] == 80
    service.save("k", 10)
    assert service.save("k", 900, legacy=True)["seconds"] == 10
    assert "legacy" not in service.get(["k"])["k"]


def test_bad_input_and_limit(monkeypatch):
    service = _service()
    for key, seconds in (("", 1), ("k", None), ("k", -1), ("k", float("nan")), ("x" * 999, 1)):
        try:
            service.save(key, seconds)
        except ValueError:
            continue
        raise AssertionError((key, seconds))
    monkeypatch.setattr(module, "MAX_POSITIONS", 2)
    times = iter([1.0, 2.0, 3.0])
    monkeypatch.setattr(module, "time", SimpleNamespace(time=lambda: next(times)))
    for key in "abc":
        service.save(key, 5)
    assert set(service.get("abc")) == {"b", "c"}