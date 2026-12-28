import hmac
import json
import os
from itsdangerous import BadSignature, SignatureExpired, URLSafeTimedSerializer

from flask import Blueprint, current_app, request, session, jsonify

from core.config_paths import DEFAULT_SERVER_CONFIG, SERVER_CONFIG_PATH, _load_server_config
from core.login_throttle import LoginThrottle, client_key
from core.storage_layout import SPACE_MODE_NORMAL
from infrastructure.logger import app_logger


auth_bp = Blueprint("auth", __name__)
NORMAL_AUTH_TOKEN_HEADER = "X-Ultimate-Normal-Token"
NORMAL_AUTH_TOKEN_SALT = "ultimate-web-normal-space"
NORMAL_AUTH_TOKEN_MAX_AGE = 24 * 60 * 60
# 登录和「忘记锁屏码」核对的是同一个密码，次数算在一起
login_throttle = LoginThrottle()


def _normal_auth_token_serializer():
    return URLSafeTimedSerializer(
        current_app.secret_key,
        salt=NORMAL_AUTH_TOKEN_SALT,
    )


def _issue_normal_auth_token() -> str:
    return _normal_auth_token_serializer().dumps({"authenticated": True})


def _is_normal_auth_token_valid() -> bool:
    token = str(
        request.headers.get(NORMAL_AUTH_TOKEN_HEADER)
        or request.args.get("normal_auth_token", "")
        or ""
    ).strip()
    if not token:
        return False
    try:
        payload = _normal_auth_token_serializer().loads(
            token,
            max_age=NORMAL_AUTH_TOKEN_MAX_AGE,
        )
        return bool(isinstance(payload, dict) and payload.get("authenticated"))
    except (BadSignature, SignatureExpired):
        return False


def _get_auth_config():
    try:
        return (_load_server_config() or {}).get("auth", {}) or {}
    except Exception:
        return {}


def _save_server_config(config: dict) -> None:
    os.makedirs(os.path.dirname(SERVER_CONFIG_PATH) or ".", exist_ok=True)
    with open(SERVER_CONFIG_PATH, "w", encoding="utf-8") as f:
        json.dump(config, f, ensure_ascii=False, indent=2)


def is_auth_enabled() -> bool:
    cfg = _get_auth_config()
    return bool(cfg.get("enabled", False))


def get_correct_password() -> str:
    cfg = _get_auth_config()
    return str(cfg.get("password", "") or "").strip()


def is_authenticated() -> bool:
    if not is_auth_enabled():
        return True
    return bool(session.get("authenticated", False)) or (
        _is_normal_space() and _is_normal_auth_token_valid()
    )


def _client() -> str:
    return client_key(request.remote_addr, request.headers.get("X-Forwarded-For"))


def _check_password(password: str):
    """核对项目密码，返回 (对不对, 要直接返回的响应)：输错太多次、还没等够时有后者。"""
    client = _client()
    wait = login_throttle.wait_seconds(client)
    if wait:
        text = f"{wait} 秒" if wait < 60 else f"{-(-wait // 60)} 分钟"
        response = jsonify({"code": 429, "msg": f"密码输错太多次，请 {text}后再试", "data": {"wait_seconds": wait}})
        response.headers["Retry-After"] = str(wait)
        return False, (response, 429)
    correct = get_correct_password()
    if correct and hmac.compare_digest(password.encode("utf-8"), correct.encode("utf-8")):
        login_throttle.passed(client)
        return True, None
    if correct and login_throttle.failed(client):
        app_logger.warning("[auth] too many wrong passwords from %s", client)
    return False, None


def _is_normal_space() -> bool:
    return str(current_app.config.get("SPACE_MODE") or SPACE_MODE_NORMAL).strip() == SPACE_MODE_NORMAL


@auth_bp.route("/login", methods=["POST"])
def login():
    """登录接口 - 校验密码，设置 session"""
    space_mode = current_app.config.get("SPACE_MODE", "unknown")
    if not is_auth_enabled():
        app_logger.info("[auth] login bypass auth_disabled space=%s", space_mode)
        return jsonify({
            "code": 200,
            "msg": "success",
            "data": {"enabled": False, "authenticated": True, "mode": "normal", "normal_auth_token": ""}
        })

    try:
        payload = request.get_json(silent=True) or {}
        password = str(payload.get("password", "") or "").strip()
    except Exception:
        password = ""

    authenticated, blocked = _check_password(password)
    if blocked:
        return blocked

    if authenticated:
        session["authenticated"] = True
        app_logger.info("[auth] login success space=%s from %s", space_mode, _client())
        return jsonify({
            "code": 200,
            "msg": "success",
            "data": {
                "enabled": True,
                "authenticated": True,
                "mode": "normal",
                "normal_auth_token": _issue_normal_auth_token(),
            }
        })
    else:
        # 密码错误 - 静默失败，返回 "private" 模式
        session["authenticated"] = False
        app_logger.info("[auth] login failed space=%s from %s", space_mode, _client())
        return jsonify({
            "code": 200,
            "msg": "success",
            "data": {"enabled": True, "authenticated": False, "mode": "private", "normal_auth_token": ""}
        })


@auth_bp.route("/status", methods=["GET"])
def status():
    """查询当前认证状态"""
    space_mode = current_app.config.get("SPACE_MODE", "unknown")
    if not is_auth_enabled():
        app_logger.info("[auth] status auth_disabled space=%s", space_mode)
        return jsonify({
            "code": 200,
            "msg": "success",
            "data": {"enabled": False, "authenticated": True, "mode": "normal"}
        })

    authenticated = is_authenticated()
    mode = "normal" if authenticated else "private"
    app_logger.info(
        "[auth] status space=%s enabled=true authenticated=%s mode=%s",
        space_mode,
        authenticated,
        mode,
    )
    return jsonify({
        "code": 200,
        "msg": "success",
        "data": {
            "enabled": True,
            "authenticated": authenticated,
            "mode": mode
        }
    })


@auth_bp.route("/verify", methods=["POST"])
def verify():
    """只核对项目密码，不改变登录状态（忘记锁屏码时用它去掉锁屏码）"""
    payload = request.get_json(silent=True)
    password = str(payload.get("password") or "").strip() if isinstance(payload, dict) else ""
    valid = False
    if is_auth_enabled():
        valid, blocked = _check_password(password)
        if blocked:
            return blocked
    if not valid:
        app_logger.info("[auth] verify failed from %s", _client())
    return jsonify({"code": 200, "msg": "success", "data": {"valid": valid}})


@auth_bp.route("/password", methods=["PUT"])
def update_password():
    """在 normal 空间更新项目密码；密码按项目当前约定明文保存。"""
    if not _is_normal_space():
        return jsonify({"code": 403, "msg": "当前空间不能修改项目密码", "data": None}), 403
    if is_auth_enabled() and not is_authenticated():
        return jsonify({"code": 401, "msg": "请先登录正常空间", "data": None}), 401

    payload = request.get_json(silent=True) or {}
    if "password" not in payload:
        return jsonify({"code": 400, "msg": "缺少新密码", "data": None}), 400

    password = str(payload.get("password") or "").strip()
    if not password:
        return jsonify({"code": 400, "msg": "新密码不能为空", "data": None}), 400

    server_config = _load_server_config() or {}
    if not isinstance(server_config, dict):
        server_config = dict(DEFAULT_SERVER_CONFIG)
    auth_config = server_config.setdefault("auth", {})
    if not isinstance(auth_config, dict):
        auth_config = {}
        server_config["auth"] = auth_config
    auth_config["enabled"] = True
    auth_config["password"] = password
    _save_server_config(server_config)
    session["authenticated"] = True
    app_logger.info("[auth] project password updated from %s", _client())
    return jsonify({
        "code": 200,
        "msg": "密码已更新",
        "data": {"enabled": True, "authenticated": True, "mode": "normal"}
    })


@auth_bp.route("/logout", methods=["POST"])
def logout():
    """退出登录 - 回到隐私模式"""
    if is_auth_enabled():
        session["authenticated"] = False
    return jsonify({
        "code": 200,
        "msg": "success",
        "data": {"authenticated": False, "mode": "private"}
    })
