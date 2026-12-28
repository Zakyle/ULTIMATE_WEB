"""登录会话的签名密钥：第一次开启登录时随机生成，存在配置目录里，不进配置文件也不进仓库。

以前没配密钥时用的是写在公开代码里的默认值，谁都能拿它伪造登录。
"""
from __future__ import annotations

import os
import secrets

from core.config_paths import DEFAULT_SERVER_CONFIG, SERVER_CONFIG_PATH

SECRET_FILE = "session_secret.key"
PUBLIC_DEFAULT = DEFAULT_SERVER_CONFIG["auth"]["secret_key"]
_this_run = ""


def _read(path: str) -> str:
    try:
        with open(path, "r", encoding="ascii") as handle:
            text = handle.read().strip()
    except (OSError, UnicodeDecodeError):
        return ""
    return text if len(text) >= 32 else ""


def session_secret(configured: str = "", *, persist: bool = True, config_dir: str = "") -> str:
    """configured：环境变量或配置里自己写的，公开的默认值不算。persist 为假时只在这次运行里有效。"""
    global _this_run
    configured = str(configured or "").strip()
    if configured and configured != PUBLIC_DEFAULT:
        return configured
    _this_run = fresh = _this_run or secrets.token_hex(32)
    if not persist:
        return fresh
    folder = config_dir or os.path.dirname(os.path.abspath(SERVER_CONFIG_PATH))
    path = os.path.join(folder, SECRET_FILE)
    saved = _read(path)
    if saved:
        return saved
    temp = f"{path}.{os.getpid()}.tmp"
    try:
        os.makedirs(folder, exist_ok=True)
        with open(os.open(temp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="ascii") as handle:
            handle.write(fresh)
        os.replace(temp, path)
    except OSError:
        # 存不下来也不能退回默认值：这次运行照常用，下次启动要重新登录
        return fresh
    return _read(path) or fresh
