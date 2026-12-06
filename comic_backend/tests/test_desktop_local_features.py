from flask import Flask
import werkzeug

import api.v1.desktop as desktop_module
from api.v1.desktop import desktop_bp
from core import recycle_bin

if not hasattr(werkzeug, "__version__"):
    werkzeug.__version__ = "test"


def _client():
    app = Flask(__name__)
    app.register_blueprint(desktop_bp, url_prefix="/api/v1/desktop")
    return app.test_client()


def test_local_path_requires_desktop_token(monkeypatch, tmp_path):
    video = tmp_path / "a.mp4"
    video.write_bytes(b"x")
    monkeypatch.setattr(desktop_module, "_video_path", lambda video_id, episode: str(video))
    client = _client()

    # 没有桌面端口令（浏览器 / 手机 / 控制中心启动的服务）：接口不存在
    monkeypatch.delenv("ULTIMATE_DESKTOP_TOKEN", raising=False)
    assert client.get("/api/v1/desktop/local-path?type=video&id=v1").status_code == 404

    monkeypatch.setenv("ULTIMATE_DESKTOP_TOKEN", "secret-token")
    assert client.get("/api/v1/desktop/local-path?type=video&id=v1").status_code == 404
    wrong = client.get("/api/v1/desktop/local-path?type=video&id=v1", headers={"X-Ultimate-Desktop-Token": "nope"})
    assert wrong.status_code == 404

    ok = client.get("/api/v1/desktop/local-path?type=video&id=v1", headers={"X-Ultimate-Desktop-Token": "secret-token"})
    assert ok.status_code == 200
    assert ok.get_json()["data"] == {"path": str(video), "is_dir": False}

    bad = client.get("/api/v1/desktop/local-path?type=x&id=v1", headers={"X-Ultimate-Desktop-Token": "secret-token"})
    assert bad.status_code == 400


def test_remove_path_deletes_directly_when_disabled(monkeypatch, tmp_path):
    monkeypatch.delenv("ULTIMATE_DELETE_TO_RECYCLE_BIN", raising=False)
    folder = tmp_path / "video"
    folder.mkdir()
    (folder / "a.mp4").write_bytes(b"x")
    assert recycle_bin.remove_path(str(folder)) == "deleted"
    assert not folder.exists()
    assert recycle_bin.remove_path(str(folder)) == "missing"


def test_remove_path_prefers_recycle_bin_and_falls_back(monkeypatch, tmp_path):
    monkeypatch.setattr(recycle_bin, "recycle_bin_enabled", lambda: True)
    target = tmp_path / "b.mp4"
    target.write_bytes(b"x")

    # 回收站失败（网络盘等）时退回直接删除
    monkeypatch.setattr(recycle_bin, "send_to_recycle_bin", lambda path: False)
    assert recycle_bin.remove_path(str(target)) == "deleted"
    assert not target.exists()

    target.write_bytes(b"x")
    calls = []
    monkeypatch.setattr(recycle_bin, "send_to_recycle_bin", lambda path: calls.append(path) or True)
    assert recycle_bin.remove_path(str(target)) == "recycled"
    assert calls == [str(target)]


def test_activity_requires_token_and_merges_sources(monkeypatch):
    monkeypatch.setattr(desktop_module, "_import_tasks", lambda: [{"id": "import:1", "running": True, "progress": 0.5}])
    monkeypatch.setattr(desktop_module, "_post_processing", lambda: [])

    def broken():
        raise RuntimeError("下载器没开")

    monkeypatch.setattr(desktop_module, "_downloads", broken)
    client = _client()

    monkeypatch.delenv("ULTIMATE_DESKTOP_TOKEN", raising=False)
    assert client.get("/api/v1/desktop/activity").status_code == 404

    monkeypatch.setenv("ULTIMATE_DESKTOP_TOKEN", "t")
    resp = client.get("/api/v1/desktop/activity", headers={"X-Ultimate-Desktop-Token": "t"})
    assert resp.status_code == 200
    # 某一类任务查询失败不影响其他类
    assert resp.get_json()["data"]["tasks"] == [{"id": "import:1", "running": True, "progress": 0.5}]
