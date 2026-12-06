"""桌面端「服务设置」：原来控制中心里的服务配置（手机 / 局域网访问、端口、HTTPS、数据目录与迁移）。

页面在网页「管理 → 服务设置」里，通过主窗口的 js_api 调到这里。

配置读写、路径解析、数据迁移都复用控制中心（windows_launcher）的函数，两边写出来的 server_config.json 一致。
"""
from __future__ import annotations

import copy
import json
import logging
import os
import tempfile
import threading
import time
from pathlib import Path
from typing import List, Tuple

import windows_launcher as wl

log = logging.getLogger("ultimate.desktop")

Migration = Tuple[Path, Path, str]


# ---------------------------------------------------------------- 配置

def form_from_config(config: dict) -> dict:
    backend = config.get("backend") or {}
    frontend = config.get("frontend") or {}
    auth = config.get("auth") or {}
    storage = config.get("storage") or {}
    return {
        "host": str(frontend.get("host") or "0.0.0.0"),
        "frontend_port": wl._port(frontend.get("port"), 5173),
        "https": wl._config_bool(frontend.get("ssl_enabled"), True),
        "cert": str(frontend.get("ssl_cert_path") or ""),
        "key": str(frontend.get("ssl_key_path") or ""),
        "backend_port": wl._port(backend.get("port"), 5000),
        "private_port": wl._port(auth.get("private_port"), 5000),
        "normal_port": wl._port(auth.get("normal_port"), 5001),
        "data_dir": str(storage.get("data_dir") or "./../UltimateData"),
        "private_data_dir": str(auth.get("private_data_dir") or "UltimateData_private"),
        "auth_enabled": wl._space_ports(config).get("private") is not None,
        "migrate": False,
    }


def _form_port(form: dict, key: str, label: str) -> int:
    raw = str(form.get(key, "")).strip()
    try:
        value = int(raw)
    except ValueError:
        raise ValueError(f"{label}必须是数字：{raw or '（空）'}") from None
    if not 1 <= value <= 65535:
        raise ValueError(f"{label}必须在 1 到 65535 之间：{value}")
    return value


def build_config(root: Path, old: dict, form: dict, restart: bool) -> Tuple[dict, List[Migration]]:
    """按表单生成新配置和要做的数据迁移；表单不合法时抛 ValueError（消息直接给用户看）。"""
    ports = {
        "frontend_port": _form_port(form, "frontend_port", "访问端口"),
        "backend_port": _form_port(form, "backend_port", "后端端口"),
        "private_port": _form_port(form, "private_port", "隐私空间端口"),
        "normal_port": _form_port(form, "normal_port", "正常空间端口"),
    }
    host = str(form.get("host") or "").strip() or "0.0.0.0"
    data_dir = str(form.get("data_dir") or "").strip()
    private_data_dir = str(form.get("private_data_dir") or "").strip()
    if not data_dir:
        raise ValueError("正常空间目录不能为空")

    config = copy.deepcopy(old)
    backend = config.setdefault("backend", {})
    frontend = config.setdefault("frontend", {})
    auth = config.setdefault("auth", {})
    # 后端只给本机用（由访问入口转发），地址和证书由程序管，只开放端口
    backend["host"] = "127.0.0.1"
    backend["port"] = ports["backend_port"]
    frontend.update({
        "host": host,
        "port": ports["frontend_port"],
        "ssl_enabled": bool(form.get("https")),
        "ssl_cert_path": str(form.get("cert") or "").strip(),
        "ssl_key_path": str(form.get("key") or "").strip(),
    })
    auth["private_port"] = ports["private_port"]
    auth["normal_port"] = ports["normal_port"]
    config.setdefault("storage", {})["data_dir"] = data_dir
    auth["private_data_dir"] = private_data_dir

    used = [ports["frontend_port"]] + [port for port in wl._space_ports(config).values() if port]
    if len(used) != len(set(used)):
        raise ValueError("访问端口和后端端口不能相同")

    old_normal = wl._resolve_data_path(root, (old.get("storage") or {}).get("data_dir"))
    new_normal = wl._resolve_data_path(root, data_dir)
    old_private = wl._resolve_private_data_path(root, old)
    new_private = wl._resolve_private_data_path(root, config)
    if new_normal == new_private:
        raise ValueError("正常空间和隐私空间不能使用同一个目录")
    migrations: List[Migration] = []
    if form.get("migrate"):
        if old_normal != new_normal:
            migrations.append((old_normal, new_normal, "正常空间数据"))
        if old_private != new_private:
            migrations.append((old_private, new_private, "隐私空间数据"))
        if migrations and not restart:
            raise ValueError("迁移数据需要重启服务，请用「保存并重启」")
        for source, target, _label in migrations:
            if wl._paths_overlap(source, target):
                raise ValueError("新旧目录不能互相包含")
    return config, migrations


def write_config(path: Path, config: dict) -> None:
    """原子写入：先写临时文件再替换，写到一半断电也不会留下坏配置。"""
    path.parent.mkdir(parents=True, exist_ok=True)
    handle, temporary = tempfile.mkstemp(prefix="server_config.", suffix=".tmp", dir=str(path.parent))
    try:
        with os.fdopen(handle, "w", encoding="utf-8") as stream:
            json.dump(config, stream, ensure_ascii=False, indent=2)
            stream.write("\n")
            stream.flush()
            os.fsync(stream.fileno())
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.remove(temporary)


# ---------------------------------------------------------------- 控制器

class ServiceSettings:
    """读写服务配置；保存并重启时交给 DesktopApp 换一套按新配置启动的服务。"""

    def __init__(self, app):
        self.app = app
        self._busy = threading.Lock()

    def _config_env(self) -> dict:
        return {**os.environ, **self.app.services.runtime_env}

    def config_path(self) -> Path:
        return wl._active_config_path(self.app.root, self._config_env())

    def _read_config(self) -> dict:
        return wl._read_server_config(self.app.root, self._config_env())

    def state(self) -> dict:
        services = self.app.services
        return {
            "form": form_from_config(self._read_config()),
            "config_path": str(self.config_path()),
            "attach": bool(services.attach_url),
            "url": services.url,
        }

    def save(self, form: dict, restart: bool) -> dict:
        if not self._busy.acquire(blocking=False):
            return {"ok": False, "message": "正在保存，请稍候"}
        try:
            if restart and self.app.services.attach_url:
                return {"ok": False, "message": "当前服务不是桌面端启动的，不能在这里重启"}
            try:
                config, migrations = build_config(self.app.root, self._read_config(), form, restart)
            except ValueError as exc:
                return {"ok": False, "message": str(exc)}
            if migrations:
                # 页面马上会换成启动画面，迁移进度显示在启动画面上
                threading.Thread(target=self._migrate_then_apply, args=(config, migrations), daemon=True).start()
                return {"ok": True, "message": "正在迁移数据，完成后自动重启服务"}
            try:
                write_config(self.config_path(), config)
            except OSError as exc:
                return {"ok": False, "message": f"配置保存失败：{exc}"}
            if restart:
                threading.Thread(target=self._restart_later, daemon=True).start()
                return {"ok": True, "message": "已保存，正在重启服务"}
            return {"ok": True, "message": "已保存，重启服务后生效"}
        finally:
            self._busy.release()

    def _restart_later(self) -> None:
        time.sleep(0.6)  # 让页面先显示保存结果
        self.app.reload_services()

    def _migrate_then_apply(self, config: dict, migrations: List[Migration]) -> None:
        time.sleep(0.6)
        self.app.stop_services_for_settings()
        status = self.app._set_status
        copied = 0
        try:
            for source, target, label in migrations:
                def report(files, _bytes, label=label):
                    if files % 200 == 0:
                        status(f"正在迁移{label}：已复制 {copied + files} 个文件")

                status(f"正在迁移{label}…")
                files, _ = wl._copy_tree_without_symlinks(source, target, report)
                copied += files
            write_config(self.config_path(), config)
        except Exception as exc:  # noqa: BLE001
            log.warning("数据迁移失败: %s", exc)
            status(f"数据迁移失败，配置没有修改：{exc}")
            time.sleep(3)
            self.app.reload_services()  # 服务按原配置重新启动
            return
        status(f"迁移完成，共复制 {copied} 个文件，正在重启服务")
        time.sleep(1)
        self.app.reload_services()

    def pick(self, *, folder: bool, current: str) -> str:
        import webview

        window = self.app.window
        if window is None:
            return ""
        directory = current if current and os.path.isdir(current) else (os.path.dirname(current) if current else "")
        if folder:
            result = window.create_file_dialog(webview.FileDialog.FOLDER, directory=directory or "")
        else:
            result = window.create_file_dialog(
                webview.FileDialog.OPEN, directory=directory or "",
                file_types=("证书 / 私钥 (*.pem;*.crt;*.cer;*.key)", "所有文件 (*.*)"),
            )
        if not result:
            return ""
        return str(result[0] if isinstance(result, (list, tuple)) else result)

    def open_config_folder(self) -> None:
        folder = self.config_path().parent
        if folder.is_dir():
            os.startfile(str(folder))
