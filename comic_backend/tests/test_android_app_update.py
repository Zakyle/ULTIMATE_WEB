import werkzeug
from flask import Flask

from api.v1 import android_app

if not hasattr(werkzeug, "__version__"):
    werkzeug.__version__ = "test"


def _client(monkeypatch, directory):
    monkeypatch.setattr(android_app, "_apk_dir", lambda: str(directory))
    app = Flask(__name__)
    app.register_blueprint(android_app.android_app_bp, url_prefix="/a")
    return app.test_client()


def test_picks_highest_version_and_ignores_other_files(tmp_path, monkeypatch):
    for name in ("Ultimate-0.9.0.apk", "Ultimate-0.10.0.apk", "Ultimate-0.99.0-debug.apk", "other.apk", "Ultimate-1.0.0.txt"):
        (tmp_path / name).write_bytes(name.encode())
    client = _client(monkeypatch, tmp_path)
    data = client.get("/a/latest").get_json()["data"]
    assert data == {"available": True, "version": "0.10.0", "size": len("Ultimate-0.10.0.apk")}
    response = client.get("/a/download")
    assert response.status_code == 200 and response.data == b"Ultimate-0.10.0.apk"
    assert response.mimetype == "application/vnd.android.package-archive"
    assert "Ultimate-0.10.0.apk" in response.headers["Content-Disposition"]


def test_no_package(tmp_path, monkeypatch):
    for directory in (tmp_path, tmp_path / "missing"):
        client = _client(monkeypatch, directory)
        assert client.get("/a/latest").get_json()["data"] == {"available": False}
        assert client.get("/a/download").status_code == 404
