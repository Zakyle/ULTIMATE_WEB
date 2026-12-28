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
from core.login_throttle import FREE_TRIES, LoginThrottle, client_key


def _verify(monkeypatch, body, *, password="秘密123", enabled=True):
    monkeypatch.setattr(auth_api, "get_correct_password", lambda: password)
    monkeypatch.setattr(auth_api, "is_auth_enabled", lambda: enabled)
    monkeypatch.setattr(auth_api, "login_throttle", LoginThrottle())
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


# ---------- 输错太多次要等

def _client(monkeypatch, throttle):
    monkeypatch.setattr(auth_api, "get_correct_password", lambda: "right")
    monkeypatch.setattr(auth_api, "is_auth_enabled", lambda: True)
    monkeypatch.setattr(auth_api, "login_throttle", throttle)
    app = Flask(__name__)
    app.secret_key = "test-secret"
    app.register_blueprint(auth_api.auth_bp, url_prefix="/api/v1/auth")
    return app.test_client()


def test_too_many_wrong_passwords_block_both_login_and_verify(monkeypatch):
    now = [1000.0]
    client = _client(monkeypatch, LoginThrottle(lambda: now[0]))
    for index in range(FREE_TRIES):
        path = "login" if index % 2 else "verify"
        assert client.post(f"/api/v1/auth/{path}", json={"password": f"x{index}"}).status_code == 200

    # 等的时候连正确的密码也不核对，不然还是能一直试
    for path in ("login", "verify"):
        blocked = client.post(f"/api/v1/auth/{path}", json={"password": "right"})
        assert blocked.status_code == 429
        assert blocked.get_json()["data"]["wait_seconds"] == 30
        assert "30 秒" in blocked.get_json()["msg"]
        assert blocked.headers["Retry-After"] == "30"

    now[0] += 30.1
    assert client.post("/api/v1/auth/login", json={"password": "bad"}).get_json()["data"]["authenticated"] is False
    assert client.post("/api/v1/auth/login", json={"password": "right"}).get_json()["data"]["wait_seconds"] == 60

    now[0] += 60.1
    assert client.post("/api/v1/auth/login", json={"password": "right"}).get_json()["data"]["authenticated"] is True
    # 登录成功后从头算
    assert client.post("/api/v1/auth/login", json={"password": "bad"}).status_code == 200
    assert client.post("/api/v1/auth/login", json={"password": "right"}).status_code == 200


def test_throttle_is_per_device(monkeypatch):
    client = _client(monkeypatch, LoginThrottle())
    phone = {"X-Forwarded-For": "192.168.1.20"}
    for _ in range(FREE_TRIES):
        client.post("/api/v1/auth/login", json={"password": "bad"}, headers=phone)
    assert client.post("/api/v1/auth/login", json={"password": "right"}, headers=phone).status_code == 429
    # 自己在前面加假地址没用，只认 frontend_server 加在最后的那个
    spoofed = {"X-Forwarded-For": "1.2.3.4, 192.168.1.20"}
    assert client.post("/api/v1/auth/login", json={"password": "right"}, headers=spoofed).status_code == 429
    other = {"X-Forwarded-For": "192.168.1.21"}
    assert client.post("/api/v1/auth/login", json={"password": "right"}, headers=other).status_code == 200


def test_client_key():
    assert client_key("127.0.0.1", "10.0.0.2") == "10.0.0.2"
    assert client_key("127.0.0.1", "") == "127.0.0.1"
    # 不是本机转发来的，头里写什么都不信
    assert client_key("10.0.0.9", "10.0.0.2") == "10.0.0.9"
    assert client_key("::ffff:10.0.0.9") == "10.0.0.9"
    assert client_key("2001:db8:1:2::5") == client_key("2001:db8:1:2:ffff::9") != client_key("2001:db8:1:3::5")
    assert client_key("127.0.0.1", "garbage") == "127.0.0.1"
    assert client_key(None) == "unknown"
