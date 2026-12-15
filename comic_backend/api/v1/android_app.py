"""平板 / 手机 App 的更新：电脑程序目录里放着和它配套的安装包 Ultimate-<版本>.apk，
App 里的网页来问最新是哪一版，需要时从电脑直接下载，不经过外网。
"""
from __future__ import annotations

import os
import re

from flask import Blueprint, jsonify, send_file

from core import config_paths

android_app_bp = Blueprint("android_app", __name__)

_APK_NAME = re.compile(r"^Ultimate-(\d+(?:\.\d+)*)\.apk$", re.IGNORECASE)


def _apk_dir() -> str:
    return config_paths.PROJECT_ROOT


def find_latest_apk():
    """返回 (版本号, 路径)，没有返回 None。"""
    directory = _apk_dir()
    try:
        names = os.listdir(directory)
    except OSError:
        return None
    found = []
    for name in names:
        match = _APK_NAME.match(name)
        path = os.path.join(directory, name)
        if match and os.path.isfile(path):
            version = match.group(1)
            found.append((tuple(int(part) for part in version.split(".")), version, path))
    if not found:
        return None
    _key, version, path = max(found)
    return version, path


@android_app_bp.route("/latest", methods=["GET"])
def get_latest():
    latest = find_latest_apk()
    data = {"available": False}
    if latest:
        version, path = latest
        data = {"available": True, "version": version, "size": os.path.getsize(path)}
    return jsonify({"code": 200, "msg": "成功", "data": data})


@android_app_bp.route("/download", methods=["GET"])
def download():
    latest = find_latest_apk()
    if not latest:
        return jsonify({"code": 404, "msg": "电脑上没有安装包", "data": None}), 404
    _version, path = latest
    return send_file(
        path,
        mimetype="application/vnd.android.package-archive",
        as_attachment=True,
        download_name=os.path.basename(path),
        max_age=0,
    )
