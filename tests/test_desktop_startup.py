"""桌面端启动：探测本机服务要快，退出后不能再把服务拉起来。"""
import importlib
import socket
import sys
import time
from pathlib import Path
from types import SimpleNamespace

ROOT_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT_DIR / "scripts"))
desktop = importlib.import_module("windows_desktop")


def _free_port():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return sock.getsockname()[1]


def _manager(monkeypatch, started):
    import threading

    manager = object.__new__(desktop.ServiceManager)
    manager.attach_url = ""
    manager.config = {}
    manager.url = "http://127.0.0.1:1/"
    manager.app_url = manager.url
    manager.direct = False
    manager.direct_port = _free_port()
    manager.desktop_token = "token"
    manager.owned = False
    manager.stopping = False
    manager.specs = [SimpleNamespace(key="backend", title="后端"), SimpleNamespace(key="frontend", title="前端")]
    manager.processes = {}
    manager.log_files = {}
    manager._lock = threading.Lock()
    monkeypatch.setattr(desktop, "_probe", lambda *args, **kwargs: False)
    monkeypatch.setattr(manager, "_start", lambda spec: started.append(spec.key), raising=False)
    monkeypatch.setattr(manager, "_watch", lambda: None, raising=False)
    return manager


def test_probe_of_closed_local_port_is_fast():
    url = f"http://127.0.0.1:{_free_port()}/health"
    began = time.monotonic()
    assert desktop._probe(url) is False
    assert time.monotonic() - began < 1.0


def test_listening_port_is_not_reported_closed():
    with socket.socket() as server:
        server.bind(("127.0.0.1", 0))
        server.listen(1)
        assert desktop._local_port_closed(f"http://127.0.0.1:{server.getsockname()[1]}/") is False


def test_ensure_started_launches_every_service(monkeypatch):
    started = []
    manager = _manager(monkeypatch, started)
    manager.ensure_started()
    assert started == ["backend", "frontend"]
    assert manager.owned and manager.direct
    assert manager.app_url == f"http://127.0.0.1:{manager.direct_port}/"


def test_quit_during_startup_leaves_no_service(monkeypatch):
    started = []
    manager = _manager(monkeypatch, started)
    manager.stop()
    manager.ensure_started()
    assert started == [] and manager.owned is False


def test_window_does_not_wait_for_frontend_when_direct(monkeypatch):
    manager = _manager(monkeypatch, [])
    manager.direct = True
    backend = f"http://127.0.0.1:{manager.direct_port}/health"
    monkeypatch.setattr(desktop, "_probe", lambda url, *args, **kwargs: url == backend)
    assert manager.window_ready() is True
    assert manager.all_healthy() is False
