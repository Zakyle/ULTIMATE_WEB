import sys
from pathlib import Path

import werkzeug
from flask import Flask

if not hasattr(werkzeug, "__version__"):
    werkzeug.__version__ = "test"


BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

import api.v1.auth as auth_api


def _verify(monkeypatch, body, *, password="秘密123", enabled=True):
    monkeypatch.setattr(auth_api, "get_correct_password", lambda: password)
    monkeypatch.setattr(auth_api, "is_auth_enabled", lambda: enabled)
    monkeypatch.setattr(auth_api.time, "sleep", lambda _seconds: None)
    app = Flask(__name__)
    app.secret_key = "test-secret"
    app.register_blueprint(auth_api.auth_bp, url_prefix="/api/v1/auth")
    response = app.test_client().post("/api/v1/auth/verify", json=body)
    assert response.status_code == 200
    # 只核对，不能顺便登录
    assert "Set-Cookie" not in response.headers
    return response.get_json()["data"]["valid"]


def test_verify_accepts_only_the_project_password(monkeypatch):
    assert _verify(monkeypatch, {"password": "秘密123"}) is True
    assert _verify(monkeypatch, {"password": "秘密12"}) is False
    assert _verify(monkeypatch, {"password": ""}) is False


def test_verify_never_passes_without_a_project_password(monkeypatch):
    assert _verify(monkeypatch, {"password": ""}, password="") is False
    assert _verify(monkeypatch, {"password": "秘密123"}, enabled=False) is False


def test_verify_survives_malformed_bodies(monkeypatch):
    for body in ([], "x", None, {"password": None}, {"password": ["秘密123"]}):
        assert _verify(monkeypatch, body) is False
