"""Small Windows-only desktop launcher for the development and packaged app.

The launcher owns the backend and frontend processes so closing this window
also stops the services started by it. Its UI mirrors the web application's
blue-gray surfaces and uses the web brand image when Pillow is available.
"""

from __future__ import annotations

import argparse
import copy
import json
import os
import queue
import re
import shutil
import socket
import subprocess
import sys
import threading
import tempfile
import time
import urllib.parse
import urllib.request
import webbrowser
from collections import deque
from dataclasses import dataclass
from pathlib import Path
from typing import Dict, Iterable, Optional


APP_TITLE = "Ultimate Web 控制中心"
MAX_LOG_LINES = 4000
STARTUP_TIMEOUT_SECONDS = 45
HEALTH_CHECK_INTERVAL_SECONDS = 3

THEMES = {
    "dark": {
        "page": "#0f1116",
        "surface": "#171a21",
        "surface_2": "#1e222b",
        "surface_hover": "#252a35",
        "text": "#e9ecf2",
        "text_muted": "#9aa3b5",
        "text_faint": "#646d80",
        "brand": "#6b8afd",
        "brand_hover": "#7f9bff",
        "brand_pressed": "#5674e8",
        "brand_soft": "#1f2741",
        "brand_text": "#a9bbff",
        "border": "#262b36",
        "border_strong": "#353c4b",
        "log": "#0b0d12",
        "log_text": "#b9c2d3",
        "success": "#3ddc97",
        "success_soft": "#163027",
        "success_halo": "#1b3b30",
        "warning": "#f5b544",
        "warning_halo": "#3d3220",
        "danger": "#ff6b7a",
        "danger_soft": "#2c1a20",
        "danger_hover": "#3a1f27",
        "danger_pressed": "#24151a",
        "danger_border": "#4a2630",
        "danger_halo": "#3e2128",
        "teal": "#4fd1c5",
        "teal_soft": "#123331",
    },
    "light": {
        "page": "#f3f5f9",
        "surface": "#ffffff",
        "surface_2": "#f4f6fa",
        "surface_hover": "#e9edf4",
        "text": "#141922",
        "text_muted": "#5b6475",
        "text_faint": "#9aa2b1",
        "brand": "#4f6ef7",
        "brand_hover": "#6380ff",
        "brand_pressed": "#3f5be0",
        "brand_soft": "#e8edff",
        "brand_text": "#3d5bd9",
        "border": "#e3e7ee",
        "border_strong": "#cfd6e2",
        "log": "#f8f9fc",
        "log_text": "#353d4c",
        "success": "#12a26a",
        "success_soft": "#e4f6ee",
        "success_halo": "#cdeedd",
        "warning": "#d48806",
        "warning_halo": "#fbe8c4",
        "danger": "#e5484d",
        "danger_soft": "#fdeeef",
        "danger_hover": "#fbe0e2",
        "danger_pressed": "#f8d2d5",
        "danger_border": "#f5c8cc",
        "danger_halo": "#f9d6d8",
        "teal": "#0f9f94",
        "teal_soft": "#dff4f2",
    },
}

THEME_MODES = (("light", "浅色"), ("dark", "深色"), ("system", "跟随系统"))
DEFAULT_THEME_MODE = "system"
SYSTEM_THEME_POLL_MS = 2000

# 当前生效的调色板；切换主题时原地更新，所有控件重建时重新读取
COLORS = dict(THEMES["dark"])


def _system_prefers_dark() -> bool:
    """读取 Windows「应用模式」设置；读不到时按浅色处理。"""
    if os.name != "nt":
        return False
    try:
        import winreg

        with winreg.OpenKey(
            winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize"
        ) as key:
            value, _ = winreg.QueryValueEx(key, "AppsUseLightTheme")
            return int(value) == 0
    except (ImportError, OSError, ValueError):
        return False


def _normalize_theme_mode(mode: object) -> str:
    value = str(mode or "").strip().lower()
    return value if value in {key for key, _ in THEME_MODES} else DEFAULT_THEME_MODE


def _resolve_theme(mode: object, system_dark=None) -> str:
    """把用户选择（light / dark / system）解析成实际调色板名。"""
    mode = _normalize_theme_mode(mode)
    if mode == "system":
        prefers_dark = _system_prefers_dark() if system_dark is None else bool(system_dark)
        return "dark" if prefers_dark else "light"
    return mode


def _launcher_settings_path(config_path: Path) -> Path:
    return config_path.parent / "launcher_settings.json"


def _read_launcher_settings(path: Path) -> dict:
    try:
        with open(path, "r", encoding="utf-8") as stream:
            data = json.load(stream)
        return data if isinstance(data, dict) else {}
    except (OSError, ValueError):
        return {}


def _write_launcher_settings(path: Path, settings: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8") as stream:
        json.dump(settings, stream, ensure_ascii=False, indent=2)
        stream.write("\n")


UI_FONT = "Microsoft YaHei UI"
MONO_FONT_CANDIDATES = ("Cascadia Mono", "Cascadia Code", "Consolas")

# 状态 → 指示灯颜色
STATUS_TONES = {
    "运行中": "success",
    "启动中": "warning",
    "启动失败": "danger",
    "已退出": "danger",
}


@dataclass
class ServiceSpec:
    key: str
    title: str
    command: list[str]
    cwd: Path
    env: Dict[str, str]


def _read_runtime_env(root: Path) -> Dict[str, str]:
    values: Dict[str, str] = {}
    path = root / "runtime.env"
    if not path.exists():
        return values
    for raw_line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw_line.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        key, value = line.split("=", 1)
        values[key.strip()] = value.strip()
    return values


def _default_config_dir(env: Optional[Dict[str, str]] = None) -> Path:
    values = env or os.environ
    configured = str(values.get("ULTIMATE_CONFIG_DIR", "")).strip()
    if configured:
        return Path(os.path.expandvars(os.path.expanduser(configured))).resolve()
    if os.name == "nt":
        base = values.get("APPDATA") or values.get("LOCALAPPDATA") or str(Path.home() / "AppData" / "Roaming")
        return Path(base) / "ULTIMATE_WEB"
    return Path(values.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "ULTIMATE_WEB"


def _active_config_path(root: Path, env: Optional[Dict[str, str]] = None) -> Path:
    values = env or os.environ
    explicit = str(values.get("SERVER_CONFIG_PATH", "")).strip()
    if explicit:
        return Path(os.path.expandvars(os.path.expanduser(explicit))).resolve()

    config_dir = _default_config_dir(values)
    override = config_dir / "config_dir.override.json"
    try:
        payload = json.loads(override.read_text(encoding="utf-8"))
        persisted = str((payload or {}).get("config_dir", "")).strip()
        if persisted:
            config_dir = Path(os.path.expandvars(os.path.expanduser(persisted))).resolve()
    except (OSError, ValueError, TypeError):
        pass

    active = config_dir / "server_config.json"
    if active.exists():
        return active
    for legacy in (root / "server_config.json", root / "comic_backend" / "server_config.json", Path.cwd() / "server_config.json"):
        if legacy.exists():
            return legacy.resolve()
    return active


def _read_server_config(root: Path, env: Optional[Dict[str, str]] = None) -> dict:
    candidates = [_active_config_path(root, env), root / "server_config.json", Path.cwd() / "server_config.json"]
    for path in candidates:
        if not path.exists():
            continue
        try:
            return json.loads(path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            continue
    return {}


def _frontend_url(root: Path, env: Optional[Dict[str, str]] = None) -> str:
    config = _read_server_config(root, env)
    frontend = config.get("frontend") or {}
    port = int(frontend.get("port") or 5173)
    host = str(frontend.get("host") or "127.0.0.1")
    protocol = "https" if frontend.get("ssl_enabled", True) is not False else "http"
    if host in {"0.0.0.0", "::", "[::]"}:
        host = "127.0.0.1"
    return f"{protocol}://{host}:{port}/"


def _service_port(url: str) -> tuple[str, int]:
    parsed = urllib.parse.urlparse(url)
    return parsed.hostname or "127.0.0.1", int(parsed.port or (443 if parsed.scheme == "https" else 80))


def _port(value: object, fallback: int) -> int:
    try:
        parsed = int(str(value).strip())
    except (TypeError, ValueError):
        return fallback
    return parsed if 1 <= parsed <= 65535 else fallback


def _config_bool(value: object, default: bool = False) -> bool:
    if isinstance(value, bool):
        return value
    if value is None:
        return default
    return str(value).strip().lower() not in {"", "0", "false", "no", "off"}


def _resolve_data_path(root: Path, configured: object) -> Path:
    raw = os.path.expandvars(os.path.expanduser(str(configured or "").strip()))
    if not raw:
        raw = "./../UltimateData"
    path = Path(raw)
    return path.resolve() if path.is_absolute() else (root / path).resolve()


def _resolve_private_data_path(root: Path, config: dict) -> Path:
    normal = _resolve_data_path(root, (config.get("storage") or {}).get("data_dir"))
    configured = str((config.get("auth") or {}).get("private_data_dir", "")).strip()
    if not configured:
        return normal.parent / f"{normal.name}_private"
    normalized = configured.replace("\\", "/").strip()
    if normalized in {"../UltimateData_private", "./../UltimateData_private"}:
        return (normal.parent / "UltimateData_private").resolve()
    raw = Path(os.path.expandvars(os.path.expanduser(configured)))
    return raw.resolve() if raw.is_absolute() else (normal.parent / raw).resolve()


def _space_ports(config: dict) -> dict[str, Optional[int]]:
    backend = config.get("backend") or {}
    auth = config.get("auth") or {}
    auth_enabled = _config_bool(auth.get("enabled")) and bool(str(auth.get("password", "")).strip())
    if not auth_enabled:
        return {"private": None, "normal": _port(backend.get("port"), 5000)}
    return {
        "private": _port(auth.get("private_port"), 5000),
        "normal": _port(auth.get("normal_port"), 5001),
    }


def _config_protocol(section: object) -> str:
    return "https" if _config_bool((section or {}).get("ssl_enabled"), True) else "http"


def _health_url(host: str, port: Optional[int], protocol: str) -> Optional[str]:
    if port is None:
        return None
    normalized_host = host or "127.0.0.1"
    if normalized_host in {"0.0.0.0", "::", "[::]"}:
        normalized_host = "127.0.0.1"
    return f"{protocol}://{normalized_host}:{port}/health"


def _is_health_log_line(line: str) -> bool:
    normalized = str(line or "")
    return '"GET /health ' in normalized or '"HEAD /health ' in normalized


def _fit_window(window, preferred_width: int, preferred_height: int, minimum_width: int, minimum_height: int) -> None:
    """Size and center a window without exceeding the current display."""
    window.update_idletasks()
    screen_width = max(int(window.winfo_screenwidth()), 640)
    screen_height = max(int(window.winfo_screenheight()), 480)
    available_width = max(320, screen_width - 64)
    available_height = max(240, screen_height - 96)
    width = min(preferred_width, available_width)
    height = min(preferred_height, available_height)
    width = max(minimum_width if available_width >= minimum_width else available_width, width)
    height = max(minimum_height if available_height >= minimum_height else available_height, height)
    x = max(0, (screen_width - width) // 2)
    y = max(0, (screen_height - height) // 2)
    window.geometry(f"{width}x{height}+{x}+{y}")
    window.minsize(min(minimum_width, available_width), min(minimum_height, available_height))


def _paths_overlap(path_a: Path, path_b: Path) -> bool:
    try:
        return os.path.commonpath([str(path_a), str(path_b)]) in {str(path_a), str(path_b)}
    except ValueError:
        return False


def _copy_tree_without_symlinks(source: Path, target: Path, progress=None) -> tuple[int, int]:
    """Copy real files only; symlinks are deliberately excluded from migration."""
    if not source.exists():
        target.mkdir(parents=True, exist_ok=True)
        return 0, 0
    if _paths_overlap(source, target):
        raise ValueError("源目录和目标目录不能互相包含")
    target.mkdir(parents=True, exist_ok=True)
    files = 0
    copied_bytes = 0
    for directory, dirnames, filenames in os.walk(source, followlinks=False):
        current = Path(directory)
        dirnames[:] = [name for name in dirnames if not (current / name).is_symlink()]
        relative = current.relative_to(source)
        output_dir = target / relative
        output_dir.mkdir(parents=True, exist_ok=True)
        for filename in filenames:
            source_file = current / filename
            if source_file.is_symlink() or not source_file.is_file():
                continue
            destination = output_dir / filename
            shutil.copy2(source_file, destination)
            files += 1
            copied_bytes += destination.stat().st_size
            if progress:
                progress(files, copied_bytes)
    return files, copied_bytes


def _brand_image_path(root: Path) -> Optional[Path]:
    """Find the web brand image in both development and PyInstaller layouts."""
    bundled_root = Path(getattr(sys, "_MEIPASS", ""))
    candidates = (
        root / "comic_frontend" / "public" / "app-icon.png",
        root / "assets" / "app-icon.png",
        bundled_root / "assets" / "app-icon.png",
        Path(__file__).resolve().parents[1] / "comic_frontend" / "public" / "app-icon.png",
    )
    return next((path for path in candidates if path.is_file()), None)


def _launcher_icon_path(root: Path) -> Optional[Path]:
    """Find the Windows icon in source and PyInstaller layouts."""
    bundled_root = Path(getattr(sys, "_MEIPASS", ""))
    candidates = (
        root / "comic_frontend" / "public" / "ultimate_web.ico",
        bundled_root / "assets" / "ultimate_web.ico",
        Path(__file__).resolve().parents[1] / "comic_frontend" / "public" / "ultimate_web.ico",
    )
    return next((path for path in candidates if path.is_file()), None)


def _configure_windows_app_identity() -> None:
    """Set the app identity before Tk creates its first native window."""
    if os.name != "nt":
        return
    try:
        import ctypes

        ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID("com.ultimateweb.controlcenter")
    except (AttributeError, OSError):
        pass


def _apply_windows_window_icon(window, icon_path: Optional[Path]) -> None:
    """Apply both Tk and native Win32 icons for development and packaged runs."""
    if os.name != "nt" or icon_path is None:
        return
    if icon_path is not None:
        try:
            window.iconbitmap(default=str(icon_path))
        except Exception:
            pass
    try:
        import ctypes

        user32 = ctypes.windll.user32
        user32.LoadImageW.restype = ctypes.c_void_p
        user32.LoadImageW.argtypes = [ctypes.c_void_p, ctypes.c_wchar_p, ctypes.c_uint, ctypes.c_int, ctypes.c_int, ctypes.c_uint]
        user32.SendMessageW.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_size_t, ctypes.c_void_p]
        hwnd = ctypes.c_void_p(window.winfo_id())
        load_from_file = 0x00000010
        image_icon = 1
        for icon_kind, size in ((1, 32), (0, 16)):
            handle = user32.LoadImageW(None, str(icon_path), image_icon, size, size, load_from_file)
            if handle:
                user32.SendMessageW(hwnd, 0x0080, icon_kind, handle)
    except (AttributeError, OSError, TypeError):
        pass


def _hidden_popen_kwargs() -> dict:
    if os.name != "nt":
        return {}
    startupinfo = subprocess.STARTUPINFO()
    startupinfo.dwFlags |= subprocess.STARTF_USESHOWWINDOW
    startupinfo.wShowWindow = subprocess.SW_HIDE
    return {
        "creationflags": subprocess.CREATE_NO_WINDOW,
        "startupinfo": startupinfo,
    }


def _package_env(root: Path) -> Dict[str, str]:
    env = os.environ.copy()
    env.update(_read_runtime_env(root))
    env["BACKEND_DEBUG"] = "false"
    env["BACKEND_HOST"] = "127.0.0.1"
    env["BACKEND_SERVE_FRONTEND"] = "false"
    env["FRONTEND_DIST_DIR"] = str(root / "frontend_dist")
    env["ULTIMATE_PLUGIN_ROOTS"] = str(root / "plugins")
    env["ULTIMATE_USER_PLUGIN_ROOT"] = str(root / "plugins")
    dependency_root = root / "runtime_deps" / "python"
    dependency_candidates = sorted(
        (path for path in dependency_root.glob("py*/*") if path.is_dir()),
        key=lambda path: path.as_posix(),
    )
    env["ULTIMATE_PLUGIN_DEP_ROOTS"] = str(dependency_candidates[0] if dependency_candidates else dependency_root)
    env["BACKEND_PLUGIN_DEP_ROOTS"] = env["ULTIMATE_PLUGIN_DEP_ROOTS"]
    env["ULTIMATE_PLUGIN_DEP_MANIFEST"] = str(root / "runtime_deps" / "dependency_pool_manifest.json")

    path_parts = []
    for candidate in (root / "tools" / "archive", root / "tools" / "ffmpeg"):
        if candidate.exists():
            path_parts.append(str(candidate))
    if path_parts:
        env["PATH"] = os.pathsep.join(path_parts + [env.get("PATH", "")])
    return env


def _dev_env(root: Path) -> Dict[str, str]:
    env = os.environ.copy()
    env.setdefault("BACKEND_RUNTIME_PROFILE", "full")
    env.setdefault("BACKEND_ENABLE_THIRD_PARTY", "true")
    env["BACKEND_HOST"] = "127.0.0.1"
    env["PYTHONUNBUFFERED"] = "1"
    local_ffmpeg = root / "tools" / "ffmpeg" / "windows" / "ffmpeg.exe"
    if not env.get("ULTIMATE_FFMPEG_PATH") and local_ffmpeg.exists():
        env["ULTIMATE_FFMPEG_PATH"] = str(local_ffmpeg)
    return env


def _resolve_python() -> str:
    if sys.executable:
        return sys.executable
    return "python"


def build_service_specs(root: Path, mode: str, backend_exe: str = "", frontend_exe: str = "") -> list[ServiceSpec]:
    if mode == "packaged":
        env = _package_env(root)
        backend_path = root / "bin" / (backend_exe or "ultimate_backend_windows.exe")
        frontend_path = root / "bin" / (frontend_exe or "ultimate_frontend_windows.exe")
        return [
            ServiceSpec("backend", "后端服务", [str(backend_path)], root, env.copy()),
            ServiceSpec("frontend", "前端服务", [str(frontend_path)], root, env.copy()),
        ]

    env = _dev_env(root)
    return [
        ServiceSpec("backend", "后端服务", [_resolve_python(), "-u", "app.py"], root / "comic_backend", env.copy()),
        ServiceSpec(
            "frontend",
            "前端服务",
            ["cmd.exe", "/d", "/s", "/c", "npm.cmd run dev"],
            root / "comic_frontend",
            env.copy(),
        ),
    ]


def _enable_windows_dpi_awareness() -> None:
    """声明 DPI 感知，必须在创建第一个 Tk 窗口之前调用。

    不声明时 Windows 会把按 96 DPI 绘制的窗口整体位图拉伸到 125%/150%，
    文字和边框都会发虚。这里用「系统 DPI 感知」：Tk 不处理 WM_DPICHANGED，
    按显示器感知反而会在跨屏拖动时尺寸错乱。
    """
    if os.name != "nt":
        return
    try:
        import ctypes

        try:
            ctypes.windll.shcore.SetProcessDpiAwareness(1)
            return
        except (AttributeError, OSError):
            pass
        ctypes.windll.user32.SetProcessDPIAware()
    except (AttributeError, OSError):
        pass


def _apply_windows_dark_titlebar(window, dark: bool = True) -> None:
    """让原生标题栏跟随界面明暗（Win10 20H1+ / Win11）。"""
    if os.name != "nt":
        return
    try:
        import ctypes

        window.update_idletasks()
        hwnd = ctypes.windll.user32.GetParent(window.winfo_id())
        value = ctypes.c_int(1 if dark else 0)
        for attribute in (20, 19):  # DWMWA_USE_IMMERSIVE_DARK_MODE（新/旧编号）
            result = ctypes.windll.dwmapi.DwmSetWindowAttribute(
                hwnd, attribute, ctypes.byref(value), ctypes.sizeof(value)
            )
            if result == 0:
                break
    except (AttributeError, OSError):
        pass


class _ShapeFactory:
    """用 PIL 超采样绘制抗锯齿的圆角块、圆点和开关；缺少 PIL 时返回 None，由调用方退回纯色。"""

    SUPERSAMPLE = 4

    def __init__(self, master):
        self.master = master
        self.cache: dict = {}
        try:
            from PIL import Image, ImageDraw, ImageTk

            self.Image, self.ImageDraw, self.ImageTk = Image, ImageDraw, ImageTk
        except ImportError:
            self.Image = None

    @property
    def available(self) -> bool:
        return self.Image is not None

    def _remember(self, key, factory):
        image = self.cache.get(key)
        if image is None:
            if len(self.cache) > 600:
                # 正在显示的图片由控件自身持有引用，清缓存不会让它们消失
                self.cache.clear()
            image = factory()
            self.cache[key] = image
        return image

    def _finish(self, canvas, width: int, height: int):
        resampling = getattr(self.Image, "Resampling", self.Image)
        return self.ImageTk.PhotoImage(canvas.resize((width, height), resampling.LANCZOS), master=self.master)

    def rounded(self, width, height, radius, fill, background, outline=None, border=0):
        if not self.available:
            return None
        width, height = max(int(width), 1), max(int(height), 1)
        key = ("rounded", width, height, int(radius), fill, background, outline, int(border))

        def build():
            k = self.SUPERSAMPLE
            canvas = self.Image.new("RGB", (width * k, height * k), background)
            draw = self.ImageDraw.Draw(canvas)
            r = max(0, min(int(radius), width // 2, height // 2)) * k
            box = (0, 0, width * k - 1, height * k - 1)
            if outline and border:
                draw.rounded_rectangle(box, radius=r, fill=outline)
                inset = int(border) * k
                draw.rounded_rectangle(
                    (inset, inset, width * k - 1 - inset, height * k - 1 - inset),
                    radius=max(r - inset, 0),
                    fill=fill,
                )
            else:
                draw.rounded_rectangle(box, radius=r, fill=fill)
            return self._finish(canvas, width, height)

        return self._remember(key, build)

    def dot(self, diameter, color, background, halo=None):
        if not self.available:
            return None
        diameter = max(int(diameter), 2)
        key = ("dot", diameter, color, background, halo)

        def build():
            k = self.SUPERSAMPLE
            size = diameter * k
            canvas = self.Image.new("RGB", (size, size), background)
            draw = self.ImageDraw.Draw(canvas)
            if halo:
                draw.ellipse((0, 0, size - 1, size - 1), fill=halo)
                inset = size // 4
                draw.ellipse((inset, inset, size - 1 - inset, size - 1 - inset), fill=color)
            else:
                draw.ellipse((0, 0, size - 1, size - 1), fill=color)
            return self._finish(canvas, diameter, diameter)

        return self._remember(key, build)

    def switch(self, width, height, on, track_on, track_off, knob, background):
        if not self.available:
            return None
        width, height = int(width), int(height)
        key = ("switch", width, height, bool(on), track_on, track_off, knob, background)

        def build():
            k = self.SUPERSAMPLE
            canvas = self.Image.new("RGB", (width * k, height * k), background)
            draw = self.ImageDraw.Draw(canvas)
            draw.rounded_rectangle(
                (0, 0, width * k - 1, height * k - 1),
                radius=height * k // 2,
                fill=track_on if on else track_off,
            )
            pad = max(2, height // 7) * k
            knob_size = height * k - pad * 2
            left = width * k - pad - knob_size if on else pad
            draw.ellipse((left, pad, left + knob_size, pad + knob_size), fill=knob)
            return self._finish(canvas, width, height)

        return self._remember(key, build)

    def rounded_photo(self, path: Path, size: int, radius: int, background):
        if not self.available:
            return None
        try:
            k = self.SUPERSAMPLE
            source = self.Image.open(path).convert("RGBA")
            resampling = getattr(self.Image, "Resampling", self.Image)
            side = min(source.size)
            left = (source.width - side) // 2
            top = (source.height - side) // 2
            source = source.crop((left, top, left + side, top + side)).resize((size * k, size * k), resampling.LANCZOS)
            mask = self.Image.new("L", (size * k, size * k), 0)
            self.ImageDraw.Draw(mask).rounded_rectangle((0, 0, size * k - 1, size * k - 1), radius=radius * k, fill=255)
            # 图片自带的透明圆角和这里的圆角取交集，避免透明角落被填成黑色
            from PIL import ImageChops

            mask = ImageChops.multiply(mask, source.getchannel("A"))
            canvas = self.Image.new("RGB", (size * k, size * k), background)
            canvas.paste(source.convert("RGB"), (0, 0), mask)
            return self._finish(canvas, size, size)
        except (OSError, ValueError):
            return None


class RoundedPanel:
    """圆角卡片：底层是一张按实际尺寸重绘的圆角图，内容放在 body 里，尺寸随内容自动撑开。"""

    def __init__(self, app, master, *, bg, fill, radius, border=None, border_width=1, padding=(16, 14)):
        tk = app.tk
        self.app = app
        self.bg = bg
        self.fill = fill
        self.radius = radius
        self.border = border
        self.border_width = border_width
        self.frame = tk.Frame(master, bg=bg, bd=0, highlightthickness=0)
        self._backdrop = tk.Label(self.frame, bd=0, bg=bg, highlightthickness=0)
        self._backdrop.place(x=0, y=0, relwidth=1, relheight=1)
        pad_x, pad_y = padding
        self.body = tk.Frame(self.frame, bg=fill, bd=0, highlightthickness=0)
        self.body.pack(fill="both", expand=True, padx=pad_x, pady=pad_y)
        self._backdrop.lower()
        self._size = (0, 0)
        self.frame.bind("<Configure>", self._redraw, add="+")
        if not app.shapes.available:
            # 无 PIL：退回直角卡片，用 highlight 画边框
            self.frame.configure(bg=fill, highlightthickness=border_width if border else 0, highlightbackground=border or fill)

    def _redraw(self, event=None) -> None:
        width, height = self.frame.winfo_width(), self.frame.winfo_height()
        if width < 4 or height < 4:
            return
        self._size = (width, height)
        image = self.app.shapes.rounded(
            width,
            height,
            self.radius,
            self.fill,
            self.bg,
            outline=self.border,
            border=self.border_width if self.border else 0,
        )
        if image is not None:
            self._backdrop.configure(image=image)
            self._backdrop.image = image

    def set_border(self, color) -> None:
        if color == self.border:
            return
        self.border = color
        if self.app.shapes.available:
            self._redraw()
        else:
            self.frame.configure(highlightbackground=color or self.fill)


class PillButton:
    """圆角按钮：Label + 抗锯齿背景图，支持悬停、按下和禁用。"""

    SIZES = {
        "sm": {"font": 9, "pad": (12, 6), "radius": 8},
        "md": {"font": 10, "pad": (16, 8), "radius": 9},
        "lg": {"font": 11, "pad": (22, 10), "radius": 11},
    }

    def __init__(self, app, master, text, command, *, variant="secondary", bg, size="md", min_width=0, bold=None):
        tk = app.tk
        from tkinter import font as tkfont

        self.app = app
        self.command = command
        self.variant = variant
        self.bg = bg
        self.enabled = True
        self.hover = False
        self.pressed = False
        spec = self.SIZES[size]
        weight = "bold" if (bold if bold is not None else variant == "primary") else "normal"
        self.font = tkfont.Font(root=app.window, family=UI_FONT, size=spec["font"], weight=weight)
        self.pad_x, self.pad_y = (app.s(value) for value in spec["pad"])
        self.radius = app.s(spec["radius"])
        self.min_width = app.s(min_width)
        self.widget = tk.Label(
            master,
            text=text,
            compound="center",
            bd=0,
            highlightthickness=0,
            bg=bg,
            font=self.font,
            cursor="hand2",
            padx=0,
            pady=0,
        )
        self.widget.bind("<Enter>", self._on_enter)
        self.widget.bind("<Leave>", self._on_leave)
        self.widget.bind("<ButtonPress-1>", self._on_press)
        self.widget.bind("<ButtonRelease-1>", self._on_release)
        self.set_text(text)

    # pack / grid 直接转发给底层 Label
    def pack(self, **kwargs):
        self.widget.pack(**kwargs)
        return self

    def grid(self, **kwargs):
        self.widget.grid(**kwargs)
        return self

    def _palette(self):
        P = COLORS
        variants = {
            # (底色, 悬停, 按下, 文字, 边框)
            "primary": (P["brand"], P["brand_hover"], P["brand_pressed"], "#ffffff", None),
            "secondary": (P["surface_2"], P["surface_hover"], P["surface"], P["text"], P["border_strong"]),
            "ghost": (self.bg, P["surface_hover"], P["surface_2"], P["text_muted"], None),
            "selected": (P["brand_soft"], P["brand_soft"], P["brand_soft"], P["brand_text"], None),
            "danger": (P["danger_soft"], P["danger_hover"], P["danger_pressed"], P["danger"], P["danger_border"]),
        }
        return variants[self.variant]

    def _render(self) -> None:
        base, hover, pressed, text_color, border = self._palette()
        fill = base
        if self.enabled and self.pressed:
            fill = pressed
        elif self.enabled and self.hover:
            fill = hover
        if not self.enabled:
            text_color = COLORS["text_faint"]
            fill = COLORS["surface_2"] if self.variant != "ghost" else self.bg
            border = COLORS["border"] if self.variant != "ghost" else None
        text = self.widget.cget("text")
        width = max(self.font.measure(text) + self.pad_x * 2, self.min_width)
        height = self.font.metrics("linespace") + self.pad_y * 2
        image = self.app.shapes.rounded(width, height, self.radius, fill, self.bg, outline=border, border=1 if border else 0)
        if image is not None:
            self.widget.configure(image=image, fg=text_color, activeforeground=text_color)
            self.widget.image = image
        else:
            self.widget.configure(bg=fill, fg=text_color, padx=self.pad_x, pady=self.pad_y)
        self.widget.configure(cursor="hand2" if self.enabled else "arrow")

    def set_text(self, text: str) -> None:
        self.widget.configure(text=text)
        self._render()

    def set_variant(self, variant: str) -> None:
        if variant != self.variant:
            self.variant = variant
            self._render()

    def set_enabled(self, enabled: bool) -> None:
        enabled = bool(enabled)
        if enabled != self.enabled:
            self.enabled = enabled
            self.pressed = False
            self._render()

    def _on_enter(self, event=None):
        self.hover = True
        self._render()

    def _on_leave(self, event=None):
        self.hover = False
        self.pressed = False
        self._render()

    def _on_press(self, event=None):
        if self.enabled:
            self.pressed = True
            self._render()

    def _on_release(self, event=None):
        was_pressed = self.pressed
        self.pressed = False
        self._render()
        if was_pressed and self.enabled and self.hover and self.command:
            self.command()


class ToggleSwitch:
    """开关：绑定 BooleanVar，点击开关或文字都能切换。"""

    def __init__(self, app, master, variable, *, bg):
        self.app = app
        self.variable = variable
        self.bg = bg
        self.width, self.height = app.s(38), app.s(22)
        self.widget = app.tk.Label(master, bd=0, highlightthickness=0, bg=bg, cursor="hand2")
        self.widget.bind("<Button-1>", self.toggle)
        variable.trace_add("write", lambda *_: self._render())
        self._render()

    def toggle(self, event=None):
        self.variable.set(not bool(self.variable.get()))

    def _render(self):
        on = bool(self.variable.get())
        image = self.app.shapes.switch(
            self.width, self.height, on, COLORS["brand"], COLORS["border_strong"], "#ffffff", self.bg
        )
        if image is not None:
            self.widget.configure(image=image)
            self.widget.image = image
        else:
            self.widget.configure(
                text="开" if on else "关",
                fg="#ffffff",
                bg=COLORS["brand"] if on else COLORS["border_strong"],
                width=3,
            )


class LauncherApp:
    def __init__(self, root: Path, mode: str, *, open_browser: bool, backend_exe: str = "", frontend_exe: str = ""):
        import tkinter as tk
        from tkinter import ttk

        self.tk = tk
        self.root = root.resolve()
        self.mode = mode
        self.open_browser = open_browser
        self.runtime_env = _read_runtime_env(self.root)
        self.config_path = _active_config_path(self.root, self.runtime_env)
        self.config = _read_server_config(self.root, self.runtime_env)
        self.url = _frontend_url(self.root, self.runtime_env)
        self.events: queue.Queue[tuple] = queue.Queue()
        self.processes: Dict[str, subprocess.Popen[str]] = {}
        self.specs = build_service_specs(self.root, mode, backend_exe, frontend_exe)
        self.starting = False
        self.stopping = False
        self.closing = False
        self.browser_opened = False
        self.log_lines = 0
        self.brand_image = None
        self.status_indicators = {}
        self.space_status_vars = {}
        self.space_indicators = {}
        self.health_polling = True
        self.action_buttons = {}
        self.suppressed_exit_keys = set()
        self.space_state: Dict[str, tuple] = {}
        # 日志按条保存，切换主题重建界面时可以原样重放
        self.log_entries: deque = deque(maxlen=MAX_LOG_LINES)
        self.settings_path = _launcher_settings_path(self.config_path)
        self.settings = _read_launcher_settings(self.settings_path)
        self.theme_mode = _normalize_theme_mode(self.settings.get("theme"))
        self.theme = _resolve_theme(self.theme_mode)
        COLORS.clear()
        COLORS.update(THEMES[self.theme])

        self.window_icon_path = _launcher_icon_path(self.root)
        _configure_windows_app_identity()
        _enable_windows_dpi_awareness()
        self.window = tk.Tk()
        self.window.withdraw()
        # Tk 已按真实 DPI 设置了字体缩放；像素尺寸（间距、圆角、窗口大小）统一经 s() 换算
        self.scale = max(1.0, float(self.window.winfo_fpixels("1i")) / 96.0)
        self.shapes = _ShapeFactory(self.window)
        self._init_fonts()
        self.window.title(APP_TITLE)
        _fit_window(self.window, self.s(1040), self.s(740), self.s(860), self.s(600))
        self.window.protocol("WM_DELETE_WINDOW", self.close)
        self.status_vars = {spec.key: tk.StringVar(self.window, value="未启动") for spec in self.specs}
        self.status_labels = {}
        self.service_meta_vars = {}
        self.pid_vars = {spec.key: tk.StringVar(self.window, value="") for spec in self.specs}
        self.frontend_health_var = tk.StringVar(self.window, value="未检测")

        image_path = _brand_image_path(self.root)
        self.brand_image_path = image_path
        # Windows 上有 .ico 就只用 .ico：先 iconphoto 再 iconbitmap(default=...) 时 Tk 会退回系统默认图标
        use_native_icon = os.name == "nt" and self.window_icon_path is not None
        self.window_photo = None
        if image_path and not use_native_icon:
            try:
                from PIL import Image, ImageTk

                image = Image.open(image_path).convert("RGBA")  # 品牌图标带透明圆角
                resampling = getattr(Image, "Resampling", Image)
                image.thumbnail((64, 64), resampling.LANCZOS)
                self.window_photo = ImageTk.PhotoImage(image, master=self.window)
                self.window.iconphoto(True, self.window_photo)
            except (ImportError, OSError, AttributeError):
                # The launcher remains usable if an optional image dependency is absent.
                self.window_photo = None
        _apply_windows_window_icon(self.window, self.window_icon_path)

        self._build_ui()
        self.window.deiconify()
        self.window.after(SYSTEM_THEME_POLL_MS, self._watch_system_theme)

        self.log_line("控制中心已启动")
        self.log_line(f"访问地址: {self.url}")
        self.window.after(100, self.process_events)
        self.window.after(300, self.start_services)
        self.window.after(1200, self.poll_health)

    # ------------------------------------------------------------------ 主题
    def _build_ui(self) -> None:
        """按当前 COLORS 构建整个主窗口；切换主题时先清空再重建，运行状态从变量里恢复。"""
        from tkinter import ttk

        for child in self.window.winfo_children():
            if child.winfo_class() != "Toplevel":
                child.destroy()
        self.status_indicators = {}
        self.status_labels = {}
        self.space_indicators = {}
        self.action_buttons = {}
        self.theme_buttons = {}
        self.shapes.cache.clear()
        self.window.configure(bg=COLORS["page"])
        self.brand_image = None
        if self.brand_image_path:
            self.brand_image = self.shapes.rounded_photo(self.brand_image_path, self.s(44), self.s(12), COLORS["page"])
        self._init_ttk_styles(ttk)
        self._build_main_layout(self.tk, ttk)

        for spec in self.specs:
            self.set_status(spec.key, self.status_vars[spec.key].get())
        for key, (ok, text) in self.space_state.items():
            self._set_space_status(key, ok, text)
        self.log.configure(state="normal")
        for entry in self.log_entries:
            self._insert_log_entry(entry)
        self.log.see("end")
        self.log.configure(state="disabled")
        self.log_count_label.configure(text=f"{self.log_lines} 行" if self.log_lines else "")
        _apply_windows_dark_titlebar(self.window, self.theme == "dark")

    def set_theme_mode(self, mode: str) -> None:
        mode = _normalize_theme_mode(mode)
        if mode != self.theme_mode:
            self.theme_mode = mode
            self.settings["theme"] = mode
            try:
                _write_launcher_settings(self.settings_path, self.settings)
            except OSError as exc:
                self.log_line(f"主题设置保存失败: {exc}")
        self._apply_theme()
        self._refresh_theme_switch()

    def _apply_theme(self) -> None:
        theme = _resolve_theme(self.theme_mode)
        if theme == self.theme:
            return
        self.theme = theme
        COLORS.clear()
        COLORS.update(THEMES[theme])
        self._build_ui()
        self._refresh_native_frame()

    def _refresh_native_frame(self) -> None:
        """DWM 改了标题栏颜色后不一定立刻重绘，轻推一下窗口尺寸让它刷新。"""
        try:
            self.window.update_idletasks()
            width, height = self.window.winfo_width(), self.window.winfo_height()
            self.window.geometry(f"{width + 1}x{height}")
            self.window.update_idletasks()
            self.window.geometry(f"{width}x{height}")
        except Exception:
            pass

    def _watch_system_theme(self) -> None:
        if self.closing:
            return
        if self.theme_mode == "system":
            self._apply_theme()
        self.window.after(SYSTEM_THEME_POLL_MS, self._watch_system_theme)

    def _build_theme_switch(self, master) -> None:
        P = COLORS
        group = self._panel(master, bg="page", fill="surface", border="border", radius=11, padding=(4, 4))
        group.frame.pack(side="right", padx=(0, self.s(12)))
        for mode, title in THEME_MODES:
            button = PillButton(
                self,
                group.body,
                title,
                lambda value=mode: self.set_theme_mode(value),
                variant="ghost",
                bg=P["surface"],
                size="sm",
            )
            button.pack(side="left", padx=(0 if mode == THEME_MODES[0][0] else self.s(2), 0))
            self.theme_buttons[mode] = button
        self._refresh_theme_switch()

    def _refresh_theme_switch(self) -> None:
        for mode, button in getattr(self, "theme_buttons", {}).items():
            button.set_variant("selected" if mode == self.theme_mode else "ghost")

    # ------------------------------------------------------------------ 外观
    def s(self, value: float) -> int:
        """把 96 DPI 下的设计尺寸换算成当前屏幕的像素。"""
        return int(round(value * self.scale))

    def _init_fonts(self) -> None:
        from tkinter import font as tkfont

        families = set(tkfont.families(self.window))
        mono = next((name for name in MONO_FONT_CANDIDATES if name in families), "Courier New")
        ui = UI_FONT if UI_FONT in families else "Segoe UI"
        self.fonts = {
            "title": (ui, 16, "bold"),
            "subtitle": (ui, 9),
            "section": (ui, 11, "bold"),
            "body": (ui, 10),
            "body_bold": (ui, 10, "bold"),
            "small": (ui, 9),
            "tiny": (ui, 8),
            "tiny_bold": (ui, 8, "bold"),
            "status": (ui, 14, "bold"),
            "url": (mono, 15),
            "mono": (mono, 9),
            "mono_small": (mono, 8),
        }

    def _init_ttk_styles(self, ttk) -> None:
        style = ttk.Style(self.window)
        style.theme_use("clam")
        layout = [(
            "Vertical.Scrollbar.trough",
            {"children": [("Vertical.Scrollbar.thumb", {"expand": "1", "sticky": "nswe"})], "sticky": "ns"},
        )]
        for name, trough in (("Log.Vertical.TScrollbar", COLORS["log"]), ("Page.Vertical.TScrollbar", COLORS["page"])):
            style.layout(name, layout)
            style.configure(
                name,
                troughcolor=trough,
                background=COLORS["border_strong"],
                bordercolor=trough,
                lightcolor=COLORS["border_strong"],
                darkcolor=COLORS["border_strong"],
                arrowsize=self.s(8),
                gripcount=0,
                relief="flat",
                borderwidth=0,
            )
            style.map(name, background=[("active", COLORS["text_faint"]), ("pressed", COLORS["text_muted"])])

    def _label(self, master, text="", *, font="body", fg="text", bg="surface", **kwargs):
        return self.tk.Label(
            master,
            text=text,
            font=self.fonts[font],
            fg=COLORS.get(fg, fg),
            bg=COLORS.get(bg, bg),
            bd=0,
            highlightthickness=0,
            **kwargs,
        )

    def _set_dot(self, label, color: str, background: str, size: int = 10, halo: Optional[str] = None) -> None:
        if label is None:
            return
        image = self.shapes.dot(self.s(size), color, background, halo=halo)
        if image is not None:
            label.configure(image=image)
            label.image = image
        else:
            label.configure(text="●", fg=color, font=self.fonts["tiny"])

    def _tag(self, master, text: str, *, fg: str, fill: str, bg: str):
        """小胶囊标签（LOCAL API / WEB 之类）。"""
        from tkinter import font as tkfont

        font = tkfont.Font(root=self.window, font=self.fonts["tiny_bold"])
        width = font.measure(text) + self.s(16)
        height = font.metrics("linespace") + self.s(6)
        label = self.tk.Label(master, text=text, compound="center", font=font, fg=fg, bg=bg, bd=0, highlightthickness=0)
        image = self.shapes.rounded(width, height, height // 2, fill, bg)
        if image is not None:
            label.configure(image=image)
            label.image = image
        else:
            label.configure(bg=fill, padx=self.s(8))
        return label

    def _panel(self, master, *, bg="page", fill="surface", border="border", radius=14, padding=(18, 16)):
        return RoundedPanel(
            self,
            master,
            bg=COLORS.get(bg, bg),
            fill=COLORS.get(fill, fill),
            radius=self.s(radius),
            border=COLORS.get(border, border) if border else None,
            padding=(self.s(padding[0]), self.s(padding[1])),
        )

    def _build_main_layout(self, tk, ttk) -> None:
        s = self.s
        P = COLORS
        outer = tk.Frame(self.window, bg=P["page"])
        outer.pack(fill="both", expand=True, padx=s(26), pady=(s(22), s(24)))

        # ── 顶栏：品牌 + 总体状态 + 配置
        header = tk.Frame(outer, bg=P["page"])
        header.pack(fill="x")
        if self.brand_image is not None:
            logo = tk.Label(header, image=self.brand_image, bg=P["page"], bd=0)
            logo.pack(side="left", padx=(0, s(14)))
        titles = tk.Frame(header, bg=P["page"])
        titles.pack(side="left", fill="y")
        self._label(titles, "Ultimate Web", font="title", bg="page").pack(anchor="w")
        self._label(
            titles, "本地服务控制中心  ·  关闭窗口即停止服务", font="small", fg="text_muted", bg="page"
        ).pack(anchor="w", pady=(s(2), 0))

        self.config_button = PillButton(self, header, "服务配置", self.open_config_dialog, variant="secondary", bg=P["page"])
        self.config_button.pack(side="right")
        self._build_theme_switch(header)

        overall = self._panel(header, bg="page", fill="surface", border="border", radius=16, padding=(14, 7))
        overall.frame.pack(side="right", padx=(0, s(14)))
        self.overall_dot = tk.Label(overall.body, bg=P["surface"], bd=0)
        self.overall_dot.pack(side="left", padx=(0, s(8)))
        self.overall_label = self._label(overall.body, "服务未运行", font="small", fg="text_muted")
        self.overall_label.pack(side="left")

        # ── 访问入口
        hero = self._panel(outer, radius=16, padding=(24, 20))
        hero.frame.pack(fill="x", pady=(s(20), s(16)))
        hero_left = tk.Frame(hero.body, bg=P["surface"])
        hero_left.pack(side="left", fill="x", expand=True)
        self._label(hero_left, "访问地址", font="tiny_bold", fg="text_faint").pack(anchor="w")
        self.hero_url_label = self._label(hero_left, self.url, font="url", fg="text", cursor="hand2")
        self.hero_url_label.pack(anchor="w", pady=(s(4), s(4)))
        self.hero_url_label.bind("<Button-1>", lambda event: self.open_browser_page())
        self.hero_hint_label = self._label(hero_left, self._access_hint(), font="small", fg="text_muted")
        self.hero_hint_label.pack(anchor="w")
        hero_actions = tk.Frame(hero.body, bg=P["surface"])
        hero_actions.pack(side="right")
        self.open_button = PillButton(self, hero_actions, "打开网页  ↗", self.open_browser_page, variant="primary", bg=P["surface"], size="lg")
        self.open_button.pack(side="right")
        self.copy_button = PillButton(self, hero_actions, "复制地址", self.copy_url, variant="secondary", bg=P["surface"], size="lg", min_width=104)
        self.copy_button.pack(side="right", padx=(0, s(10)))

        # ── 服务卡片
        section = tk.Frame(outer, bg=P["page"])
        section.pack(fill="x", pady=(0, s(10)))
        self._label(section, "服务", font="section", bg="page").pack(side="left")
        self._label(
            section, f"每 {HEALTH_CHECK_INTERVAL_SECONDS} 秒检测一次  ·  后端仅监听本机", font="tiny", fg="text_faint", bg="page"
        ).pack(side="left", padx=(s(12), 0), pady=(s(3), 0))
        self.restart_all_button = PillButton(self, section, "全部重启", self.restart, variant="ghost", bg=P["page"], size="sm")
        self.restart_all_button.pack(side="right")

        cards = tk.Frame(outer, bg=P["page"])
        cards.pack(fill="x", pady=(0, s(16)))
        cards.columnconfigure(0, weight=1, uniform="service")
        cards.columnconfigure(1, weight=1, uniform="service")
        for index, spec in enumerate(self.specs):
            card = self._panel(cards, radius=14, padding=(20, 18))
            card.frame.grid(row=0, column=index, sticky="nsew", padx=(0 if index == 0 else s(8), s(8) if index == 0 else 0))
            self._build_service_card(card.body, spec)

        # ── 日志
        log_card = self._panel(outer, fill="log", border="border", radius=14, padding=(18, 14))
        log_card.frame.pack(fill="both", expand=True)
        log_header = tk.Frame(log_card.body, bg=P["log"])
        log_header.pack(fill="x", pady=(0, s(10)))
        self._label(log_header, "运行日志", font="section", bg="log").pack(side="left")
        self.log_count_label = self._label(log_header, "", font="tiny", fg="text_faint", bg="log")
        self.log_count_label.pack(side="left", padx=(s(10), 0), pady=(s(3), 0))
        PillButton(self, log_header, "清空", self.clear_log, variant="ghost", bg=P["log"], size="sm").pack(side="right")
        self.address_label = self._label(log_header, self.url, font="mono_small", fg="text_faint", bg="log")
        self.address_label.pack(side="right", padx=(0, s(12)))

        log_body = tk.Frame(log_card.body, bg=P["log"])
        log_body.pack(fill="both", expand=True)
        self.log = tk.Text(
            log_body,
            background=P["log"],
            foreground=P["log_text"],
            insertbackground=P["text"],
            selectbackground=P["brand_soft"],
            selectforeground=P["text"],
            relief="flat",
            borderwidth=0,
            highlightthickness=0,
            font=self.fonts["mono"],
            wrap="word",
            padx=0,
            pady=0,
            spacing1=s(2),
            spacing3=s(2),
            height=8,
            cursor="arrow",
        )
        scrollbar = ttk.Scrollbar(log_body, orient="vertical", command=self.log.yview, style="Log.Vertical.TScrollbar")
        self.log.configure(yscrollcommand=scrollbar.set)
        scrollbar.pack(side="right", fill="y", padx=(s(8), 0))
        self.log.pack(side="left", fill="both", expand=True)
        self.log.tag_configure("ts", foreground=P["text_faint"])
        self.log.tag_configure("app", foreground=P["brand_text"])
        self.log.tag_configure("backend", foreground=P["brand"])
        self.log.tag_configure("frontend", foreground=P["teal"])
        self.log.tag_configure("msg", foreground=P["log_text"])
        self.log.tag_configure("warn", foreground=P["warning"])
        self.log.tag_configure("error", foreground=P["danger"])
        self.log.configure(state="disabled")

    def _build_service_card(self, body, spec: ServiceSpec) -> None:
        tk = self.tk
        s = self.s
        P = COLORS
        surface = P["surface"]

        head = tk.Frame(body, bg=surface)
        head.pack(fill="x")
        self._label(head, spec.title, font="section").pack(side="left")
        is_frontend = spec.key == "frontend"
        self._tag(
            head,
            "WEB 入口" if is_frontend else "LOCAL API",
            fg=P["teal"] if is_frontend else P["brand_text"],
            fill=P["teal_soft"] if is_frontend else P["brand_soft"],
            bg=surface,
        ).pack(side="right")

        status_row = tk.Frame(body, bg=surface)
        status_row.pack(fill="x", pady=(s(14), 0))
        indicator = tk.Label(status_row, bg=surface, bd=0)
        indicator.pack(side="left", padx=(0, s(10)))
        self.status_indicators[spec.key] = indicator
        status_label = self._label(status_row, textvariable=self.status_vars[spec.key], font="status", fg="text_faint")
        status_label.pack(side="left")
        self.status_labels[spec.key] = status_label
        self._label(status_row, textvariable=self.pid_vars[spec.key], font="mono_small", fg="text_faint").pack(
            side="right", pady=(s(4), 0)
        )

        meta_var = tk.StringVar(self.window, value=self._service_meta(spec.key))
        self.service_meta_vars[spec.key] = meta_var
        self._label(body, textvariable=meta_var, font="mono_small", fg="text_muted").pack(anchor="w", pady=(s(6), 0))

        tk.Frame(body, bg=P["border"], height=1).pack(fill="x", pady=(s(14), s(12)))

        details = tk.Frame(body, bg=surface)
        details.pack(fill="x")

        def detail_row(title: str, value_var, with_dot: bool, dot_key: Optional[str] = None):
            row = tk.Frame(details, bg=surface)
            row.pack(fill="x", pady=(0, s(7)))
            if with_dot:
                dot = tk.Label(row, bg=surface, bd=0)
                dot.pack(side="left", padx=(0, s(8)))
                self._set_dot(dot, P["text_faint"], surface, size=8)
                if dot_key:
                    self.space_indicators[dot_key] = dot
            self._label(row, title, font="small", fg="text_muted").pack(side="left")
            self._label(row, textvariable=value_var, font="small", fg="text").pack(side="right")

        if spec.key == "backend":
            for space_key, title in (("private", "隐私空间"), ("normal", "正常空间")):
                value = tk.StringVar(self.window, value="未检测")
                self.space_status_vars[space_key] = value
                detail_row(title, value, True, space_key)
        else:
            frontend = self.config.get("frontend") or {}
            protocol = tk.StringVar(self.window, value="HTTPS" if _config_protocol(frontend) == "https" else "HTTP")
            detail_row("访问协议", protocol, False)
            detail_row("健康检查", self.frontend_health_var, False)

        actions = tk.Frame(body, bg=surface)
        actions.pack(fill="x", pady=(s(10), 0))
        for action, label, callback, variant in (
            ("start", "启动", lambda key=spec.key: self.start_service(key), "primary"),
            ("restart", "重启", lambda key=spec.key: self.restart_service(key), "secondary"),
            ("stop", "停止", lambda key=spec.key: self.stop_service(key), "danger"),
        ):
            button = PillButton(self, actions, label, callback, variant=variant, bg=surface, size="sm", min_width=68)
            button.pack(side="left", padx=(0, s(8)))
            self.action_buttons[(spec.key, action)] = button

    def _access_hint(self) -> str:
        host = str((self.config.get("frontend") or {}).get("host", "0.0.0.0")).strip()
        if host in {"0.0.0.0", "::", "[::]"}:
            return "局域网内的其他设备可通过「本机 IP + 端口」访问  ·  点击地址直接打开"
        return "当前仅本机可访问  ·  点击地址直接打开"

    def _refresh_url(self) -> None:
        self.address_label.configure(text=self.url)
        self.hero_url_label.configure(text=self.url)

    def copy_url(self) -> None:
        self.window.clipboard_clear()
        self.window.clipboard_append(self.url)
        button = self.copy_button
        button.set_text("已复制 ✓")

        def restore():
            # 期间若切换过主题，旧按钮已被销毁
            if button.widget.winfo_exists():
                button.set_text("复制地址")

        self.window.after(1400, restore)

    def _is_running(self, key: str) -> bool:
        process = self.processes.get(key)
        return process is not None and process.poll() is None

    def _refresh_overall_status(self) -> None:
        values = [self.status_vars[spec.key].get() for spec in self.specs]
        if values and all(value == "运行中" for value in values):
            text, tone = "全部服务运行中", "success"
        elif any(value in {"启动失败", "已退出"} for value in values):
            text, tone = "有服务异常", "danger"
        elif any(value == "启动中" for value in values):
            text, tone = "正在启动…", "warning"
        elif any(value == "运行中" for value in values):
            text, tone = "部分服务运行中", "warning"
        else:
            text, tone = "服务未运行", "text_faint"
        color = COLORS[tone]
        self.overall_label.configure(text=text, fg=color if tone != "text_faint" else COLORS["text_muted"])
        self._set_dot(self.overall_dot, color, COLORS["surface"], size=8)

    def _service_meta(self, key: str) -> str:
        if key == "frontend":
            section = self.config.get("frontend") or {}
            port = _port(section.get("port"), 5173)
            return f"{_config_protocol(section).upper()}  ·  :{port}"
        section = self.config.get("backend") or {}
        ports = _space_ports(self.config)
        active = [f"{name}:{port}" for name, port in ports.items() if port is not None]
        return f"端口  ·  {', '.join(active)}"

    def log_line(self, message: str) -> None:
        timestamp = time.strftime("%H:%M:%S")
        source, source_tag = "控制", "app"
        for key, title in (("backend", "后端"), ("frontend", "前端")):
            prefix = f"{key}: "
            if message.startswith(prefix):
                source, source_tag = title, key
                message = message[len(prefix):]
                break
        lowered = message.lower()
        if any(word in lowered for word in ("error", "traceback", "exception", "failed", "失败")):
            tone = "error"
        elif any(word in lowered for word in ("warn", "超时", "已退出")):
            tone = "warn"
        else:
            tone = "msg"
        entry = (timestamp, source, source_tag, message, tone)
        self.log_entries.append(entry)
        self.log.configure(state="normal")
        self._insert_log_entry(entry)
        self.log_lines += 1
        if self.log_lines > MAX_LOG_LINES:
            self.log.delete("1.0", "2.0")
            self.log_lines -= 1
        self.log.see("end")
        self.log.configure(state="disabled")
        self.log_count_label.configure(text=f"{self.log_lines} 行")

    def _insert_log_entry(self, entry: tuple) -> None:
        timestamp, source, source_tag, message, tone = entry
        self.log.insert("end", f"{timestamp}  ", ("ts",))
        self.log.insert("end", f"{source}  ", (source_tag,))
        self.log.insert("end", message + "\n", (tone,))

    def clear_log(self) -> None:
        self.log.configure(state="normal")
        self.log.delete("1.0", "end")
        self.log.configure(state="disabled")
        self.log_lines = 0
        self.log_entries.clear()
        self.log_count_label.configure(text="")

    def set_status(self, key: str, value: str) -> None:
        self.status_vars[key].set(value)
        tone = STATUS_TONES.get(value, "text_faint")
        color = COLORS[tone]
        halo = COLORS.get(f"{tone}_halo") if tone in {"success", "warning", "danger"} else None
        self._set_dot(self.status_indicators.get(key), color, COLORS["surface"], size=14 if halo else 10, halo=halo)
        label = self.status_labels.get(key)
        if label is not None:
            label.configure(fg=color if tone != "text_faint" else COLORS["text_muted"])
        running = self._is_running(key)
        process = self.processes.get(key)
        if key in self.pid_vars:
            self.pid_vars[key].set(f"PID {process.pid}" if running and process is not None else "")
        buttons = {action: self.action_buttons.get((key, action)) for action in ("start", "restart", "stop")}
        if buttons["start"] is not None:
            buttons["start"].set_enabled(not running)
        if buttons["restart"] is not None:
            buttons["restart"].set_enabled(running)
        if buttons["stop"] is not None:
            buttons["stop"].set_enabled(running)
        if hasattr(self, "overall_label"):
            self._refresh_overall_status()

    def start_service(self, key: str) -> None:
        if self.stopping or self.closing:
            return
        if key in self.processes and self.processes[key].poll() is None:
            self.log_line(f"{key}已经在运行")
            return
        spec = next((item for item in self.specs if item.key == key), None)
        if spec is None:
            return
        executable = Path(spec.command[0])
        executable_available = executable.exists() or shutil.which(spec.command[0]) is not None
        if not spec.cwd.exists() or not executable_available:
            self.set_status(spec.key, "启动失败")
            self.log_line(f"{spec.title}路径不存在或不可执行: {spec.cwd}")
            return
        try:
            self.suppressed_exit_keys.discard(key)
            process = subprocess.Popen(
                spec.command,
                cwd=str(spec.cwd),
                env=spec.env,
                stdin=subprocess.DEVNULL,
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                encoding="utf-8",
                errors="replace",
                bufsize=1,
                **_hidden_popen_kwargs(),
            )
            self.processes[spec.key] = process
            self.set_status(spec.key, "启动中")
            self.log_line(f"{spec.title}已启动，PID={process.pid}")
            threading.Thread(target=self._read_output, args=(spec.key, process), daemon=True).start()
            if key == "frontend":
                threading.Thread(target=self._wait_for_frontend, daemon=True).start()
        except OSError as exc:
            self.set_status(spec.key, "启动失败")
            self.log_line(f"{spec.title}启动失败: {exc}")

    def start_services(self) -> None:
        if self.starting or self.stopping or self.closing:
            return
        self.starting = True
        for spec in self.specs:
            self.start_service(spec.key)
        self.starting = False

    def stop_service(self, key: str) -> None:
        process = self.processes.pop(key, None)
        if process is None or process.poll() is not None:
            self.set_status(key, "已停止")
            return
        self.suppressed_exit_keys.add(key)
        self.log_line(f"正在停止{key}，PID={process.pid}")
        if os.name == "nt":
            try:
                subprocess.run(
                    ["taskkill", "/PID", str(process.pid), "/T", "/F"],
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                    check=False,
                    **_hidden_popen_kwargs(),
                )
            except OSError:
                process.terminate()
        else:
            process.terminate()
        self.set_status(key, "已停止")

    def stop_services(self) -> None:
        if self.stopping:
            return
        self.stopping = True
        for spec in self.specs:
            self.stop_service(spec.key)
        self.stopping = False

    def restart_service(self, key: str) -> None:
        if self.stopping or self.closing:
            return
        self.log_line(f"正在重启{key}...")
        self.stop_service(key)
        self.window.after(350, lambda: self.start_service(key))

    def _read_output(self, key: str, process: subprocess.Popen[str]) -> None:
        if process.stdout is None:
            return
        for line in process.stdout:
            if key == "frontend":
                match = re.search(r"https?://(?:localhost|127\.0\.0\.1|0\.0\.0\.0)(?::\d+)?/", line)
                if match:
                    self.events.put(("url", match.group(0)))
            self.events.put(("log", key, line.rstrip()))
        self.events.put(("exit", key, process.poll()))

    def _wait_for_frontend(self) -> None:
        deadline = time.monotonic() + STARTUP_TIMEOUT_SECONDS
        while time.monotonic() < deadline and not self.stopping:
            host, port = _service_port(self.url)
            try:
                with socket.create_connection((host, port), timeout=0.5):
                    self.events.put(("ready",))
                    return
            except OSError:
                time.sleep(0.25)
        self.events.put(("timeout",))

    @staticmethod
    def _probe_url(url: Optional[str]) -> tuple[bool, str]:
        if not url:
            return False, "未启用"
        try:
            request = urllib.request.Request(url, headers={"User-Agent": "UltimateWebLauncher/1.0"})
            context = None
            if url.startswith("https://"):
                import ssl

                context = ssl._create_unverified_context()
            with urllib.request.urlopen(request, timeout=1.5, context=context) as response:
                return 200 <= int(response.status) < 500, f"可用 · {response.status}"
        except Exception as exc:
            return False, "未连接"

    def _set_space_status(self, key: str, ok: bool, text: str) -> None:
        self.space_state[key] = (ok, text)
        value = self.space_status_vars.get(key)
        if value is not None:
            value.set(text)
        color = COLORS["success"] if ok else COLORS["danger"]
        if text == "未启用":
            color = COLORS["text_faint"]
        self._set_dot(self.space_indicators.get(key), color, COLORS["surface"], size=8)

    def poll_health(self) -> None:
        if self.closing:
            return
        config = self.config
        backend = config.get("backend") or {}
        backend_host = "127.0.0.1"
        backend_protocol = _config_protocol(backend)
        ports = _space_ports(config)
        checks = {
            "frontend": self.url.rstrip("/") + "/health",
            "private": _health_url(backend_host, ports.get("private"), backend_protocol),
            "normal": _health_url(backend_host, ports.get("normal"), backend_protocol),
        }
        for key, url in checks.items():
            threading.Thread(
                target=lambda check_key=key, check_url=url: self.events.put(
                    ("health", check_key, *self._probe_url(check_url))
                ),
                daemon=True,
            ).start()
        self.window.after(HEALTH_CHECK_INTERVAL_SECONDS * 1000, self.poll_health)

    def process_events(self) -> None:
        try:
            while True:
                event = self.events.get_nowait()
                kind = event[0]
                if kind == "log":
                    key, line = event[1], event[2]
                    self.set_status(key, "运行中")
                    if line and not _is_health_log_line(line):
                        self.log_line(f"{key}: {line}")
                elif kind == "exit":
                    key, code = event[1], event[2]
                    if key in self.suppressed_exit_keys:
                        self.suppressed_exit_keys.discard(key)
                    elif not self.stopping and not self.closing:
                        self.set_status(key, "已退出")
                        self.log_line(f"{key}已退出，代码={code}")
                elif kind == "ready":
                    self.set_status("frontend", "运行中")
                    self.log_line("前端服务已就绪")
                    if self.open_browser and not self.browser_opened:
                        self.open_browser_page()
                elif kind == "url":
                    self.url = event[1]
                    self._refresh_url()
                    self.log_line(f"前端实际地址: {self.url}")
                elif kind == "timeout":
                    self.log_line("等待前端服务超时，请查看上方日志")
                elif kind == "health":
                    key, ok, text = event[1], event[2], event[3]
                    if key == "frontend":
                        self.frontend_health_var.set(text)
                        if ok and self.status_vars["frontend"].get() != "运行中":
                            self.set_status("frontend", "运行中")
                        self._refresh_url()
                    else:
                        self._set_space_status(key, ok, text)
                elif kind == "config_progress":
                    label = getattr(self, "config_progress_label", None)
                    if label is not None and label.winfo_exists():
                        label.configure(text=event[1])
                elif kind == "config_result":
                    self._finish_config_save(event)
        except queue.Empty:
            pass
        if self.window.winfo_exists():
            self.window.after(100, self.process_events)

    def open_browser_page(self) -> None:
        self.browser_opened = True
        webbrowser.open(self.url)

    def restart(self) -> None:
        if self.stopping or self.closing:
            return
        self.log_line("正在重启全部服务...")
        self.stop_services()
        self.window.after(500, self.start_services)

    def _write_config(self, config: dict) -> None:
        self.config_path.parent.mkdir(parents=True, exist_ok=True)
        handle, temporary = tempfile.mkstemp(prefix="server_config.", suffix=".tmp", dir=str(self.config_path.parent))
        try:
            with os.fdopen(handle, "w", encoding="utf-8") as stream:
                json.dump(config, stream, ensure_ascii=False, indent=2)
                stream.write("\n")
                stream.flush()
                os.fsync(stream.fileno())
            os.replace(temporary, self.config_path)
        finally:
            if os.path.exists(temporary):
                os.remove(temporary)

    def _finish_config_save(self, event: tuple) -> None:
        _, success, config, restart_now, error, copied = event
        progress = getattr(self, "config_progress_window", None)
        if progress is not None and progress.winfo_exists():
            progress.destroy()
        self.config_progress_window = None
        self.config_progress_label = None
        if not success:
            self.log_line(f"配置迁移失败: {error}")
            from tkinter import messagebox

            messagebox.showerror("配置未保存", f"数据迁移失败，配置没有修改。\n\n{error}", parent=self.window)
            return
        try:
            self._write_config(config)
        except OSError as exc:
            self.log_line(f"配置保存失败: {exc}")
            from tkinter import messagebox

            messagebox.showerror("配置未保存", str(exc), parent=self.window)
            return
        self.config = config
        self.url = _frontend_url(self.root, self.runtime_env)
        self._refresh_url()
        self.hero_hint_label.configure(text=self._access_hint())
        for key, variable in self.service_meta_vars.items():
            variable.set(self._service_meta(key))
        self.log_line(f"配置已保存: {self.config_path}")
        if copied:
            self.log_line(f"数据迁移完成: {copied} 个文件")
        if restart_now:
            self.log_line("配置需要重启服务，正在重新启动...")
            self.window.after(300, self.start_services)

    def _migrate_config_data(self, config: dict, migrations: list[tuple[Path, Path, str]], restart_now: bool) -> None:
        copied = 0
        try:
            for source, target, label in migrations:
                self.events.put(("config_progress", f"正在迁移{label}: {source} → {target}"))
                files, _ = _copy_tree_without_symlinks(source, target)
                copied += files
            self.events.put(("config_result", True, config, restart_now, "", copied))
        except Exception as exc:
            self.events.put(("config_result", False, config, restart_now, str(exc), copied))

    def _save_config_from_dialog(self, dialog, fields: dict, restart_now: bool) -> None:
        from tkinter import messagebox

        try:
            ports = {}
            for key in ("frontend_port", "backend_port", "private_port", "normal_port"):
                value = int(fields[key].get().strip())
                if not 1 <= value <= 65535:
                    raise ValueError(f"端口必须在 1 到 65535 之间: {value}")
                ports[key] = value
        except ValueError as exc:
            messagebox.showerror("配置无效", str(exc), parent=dialog)
            return

        config = copy.deepcopy(self.config)
        backend = config.setdefault("backend", {})
        frontend = config.setdefault("frontend", {})
        auth = config.setdefault("auth", {})
        # The backend is an internal service. Keep its host and TLS settings
        # under program control; only its listening ports are user-configurable.
        backend["host"] = "127.0.0.1"
        backend["port"] = ports["backend_port"]
        frontend.update({
            "host": fields["frontend_host"].get().strip() or "0.0.0.0",
            "port": ports["frontend_port"],
            "ssl_enabled": bool(fields["frontend_ssl"].get()),
            "ssl_cert_path": fields["frontend_cert"].get().strip(),
            "ssl_key_path": fields["frontend_key"].get().strip(),
        })
        auth["private_port"] = ports["private_port"]
        auth["normal_port"] = ports["normal_port"]
        config.setdefault("storage", {})["data_dir"] = fields["data_dir"].get().strip()
        auth["private_data_dir"] = fields["private_data_dir"].get().strip()

        old_normal = _resolve_data_path(self.root, (self.config.get("storage") or {}).get("data_dir"))
        new_normal = _resolve_data_path(self.root, (config.get("storage") or {}).get("data_dir"))
        old_private = _resolve_private_data_path(self.root, self.config)
        new_private = _resolve_private_data_path(self.root, config)
        migrations = []
        if fields["migrate_data"].get() and old_normal != new_normal:
            migrations.append((old_normal, new_normal, "正常空间数据"))
        if fields["migrate_data"].get() and old_private != new_private:
            migrations.append((old_private, new_private, "隐私空间数据"))
        if migrations and not restart_now:
            messagebox.showerror("需要重启服务", "迁移数据前后必须重启服务，请使用“保存并重启”。", parent=dialog)
            return
        targets = [target for _, target, _ in migrations]
        if len(targets) != len(set(targets)) or (new_normal == new_private):
            messagebox.showerror("配置无效", "正常空间和隐私空间不能使用同一个目录。", parent=dialog)
            return
        for source, target, _ in migrations:
            if _paths_overlap(source, target):
                messagebox.showerror("配置无效", "源目录和目标目录不能互相包含。", parent=dialog)
                return

        dialog.destroy()
        if migrations:
            self.stop_services()
            progress = self.tk.Toplevel(self.window)
            progress.title("正在迁移数据")
            _fit_window(progress, self.s(560), self.s(170), self.s(440), self.s(150))
            progress.resizable(False, False)
            progress.configure(bg=COLORS["page"])
            progress.transient(self.window)
            _apply_windows_dark_titlebar(progress, self.theme == "dark")
            self.config_progress_window = progress
            self._label(progress, "正在迁移数据", font="section", bg="page").pack(anchor="w", padx=self.s(24), pady=(self.s(22), self.s(6)))
            label = self._label(
                progress,
                "请不要关闭控制中心。",
                font="small",
                fg="text_muted",
                bg="page",
                wraplength=self.s(500),
                justify="left",
            )
            label.pack(anchor="w", padx=self.s(24))
            self.config_progress_label = label
            self._label(progress, "源目录会保留，软链接不会被复制。", font="tiny", fg="text_faint", bg="page").pack(
                anchor="w", padx=self.s(24), pady=(self.s(8), 0)
            )
            threading.Thread(target=self._migrate_config_data, args=(config, migrations, restart_now), daemon=True).start()
            return
        if restart_now:
            self.stop_services()
        self._finish_config_save(("config_result", True, config, restart_now, "", 0))

    def open_config_dialog(self) -> None:
        from tkinter import filedialog, ttk

        tk = self.tk
        s = self.s
        P = COLORS
        dialog = tk.Toplevel(self.window)
        dialog.withdraw()
        dialog.title("服务配置")
        _fit_window(dialog, s(760), s(760), s(620), s(480))
        dialog.configure(bg=P["page"])
        dialog.transient(self.window)
        dialog.resizable(True, True)

        config = self.config
        backend = config.get("backend") or {}
        frontend = config.get("frontend") or {}
        auth = config.get("auth") or {}
        storage = config.get("storage") or {}
        fields = {}

        body = tk.Frame(dialog, bg=P["page"])
        body.pack(fill="both", expand=True, padx=s(24), pady=(s(20), s(18)))
        body.columnconfigure(0, weight=1)
        body.rowconfigure(1, weight=1)

        header = tk.Frame(body, bg=P["page"])
        header.grid(row=0, column=0, sticky="ew", pady=(0, s(14)))
        self._label(header, "服务配置", font="title", bg="page").pack(anchor="w")
        self._label(header, "调整访问入口、端口与数据目录，保存后可按需重启服务。", font="small", fg="text_muted", bg="page").pack(
            anchor="w", pady=(s(3), s(6))
        )
        self._label(
            header,
            f"当前配置文件：{self.config_path}",
            font="mono_small",
            fg="text_faint",
            bg="page",
            wraplength=s(680),
            justify="left",
        ).pack(anchor="w")

        content = tk.Frame(body, bg=P["page"])
        content.grid(row=1, column=0, sticky="nsew")
        content.columnconfigure(0, weight=1)
        content.rowconfigure(0, weight=1)
        canvas = tk.Canvas(content, background=P["page"], highlightthickness=0, bd=0)
        scrollbar = ttk.Scrollbar(content, orient="vertical", command=canvas.yview, style="Page.Vertical.TScrollbar")
        canvas.configure(yscrollcommand=scrollbar.set)
        canvas.grid(row=0, column=0, sticky="nsew")
        scrollbar.grid(row=0, column=1, sticky="ns", padx=(s(8), 0))
        form = tk.Frame(canvas, bg=P["page"])
        form_window = canvas.create_window((0, 0), window=form, anchor="nw")

        def update_scroll_region(event=None):
            canvas.configure(scrollregion=canvas.bbox("all"))

        def resize_form(event):
            canvas.itemconfigure(form_window, width=event.width)

        form.bind("<Configure>", update_scroll_region)
        canvas.bind("<Configure>", resize_form)
        dialog.bind("<MouseWheel>", lambda wheel: canvas.yview_scroll(int(-wheel.delta / 120), "units"))

        surface = P["surface"]
        section_number = 0

        def section(title: str, subtitle: str):
            nonlocal section_number
            section_number += 1
            card = self._panel(form, radius=14, padding=(20, 16))
            card.frame.pack(fill="x", pady=(0, s(12)))
            head = tk.Frame(card.body, bg=surface)
            head.pack(fill="x", pady=(0, s(12)))
            self._tag(head, f"{section_number:02d}", fg=P["brand_text"], fill=P["brand_soft"], bg=surface).pack(
                side="left", anchor="n", pady=(s(2), 0)
            )
            text = tk.Frame(head, bg=surface)
            text.pack(side="left", padx=(s(10), 0))
            self._label(text, title, font="body_bold").pack(anchor="w")
            self._label(text, subtitle, font="tiny", fg="text_faint").pack(anchor="w", pady=(s(2), 0))
            grid = tk.Frame(card.body, bg=surface)
            grid.pack(fill="x")
            grid.columnconfigure(1, weight=1)
            grid.next_row = 0
            return grid

        def row(parent, label: str, key: str, value: str, browse: bool = False, hint: str = ""):
            index = parent.next_row
            parent.next_row += 2
            self._label(parent, label, font="small", fg="text_muted").grid(
                row=index, column=0, sticky="w", padx=(0, s(16)), pady=(s(5), 0)
            )
            parent.columnconfigure(0, minsize=s(104))
            line = tk.Frame(parent, bg=surface)
            line.grid(row=index, column=1, sticky="ew", pady=(s(5), 0))
            line.columnconfigure(0, weight=1)
            field = self._panel(line, bg="surface", fill="surface_2", border="border_strong", radius=8, padding=(11, 7))
            field.frame.grid(row=0, column=0, sticky="ew")
            variable = tk.StringVar(dialog, value=value)
            fields[key] = variable
            entry = tk.Entry(
                field.body,
                textvariable=variable,
                bg=P["surface_2"],
                fg=P["text"],
                insertbackground=P["text"],
                selectbackground=P["brand"],
                selectforeground="#ffffff",
                disabledbackground=P["surface_2"],
                relief="flat",
                bd=0,
                highlightthickness=0,
                font=self.fonts["body"],
            )
            entry.pack(fill="x")
            entry.bind("<FocusIn>", lambda event, panel=field: panel.set_border(P["brand"]))
            entry.bind("<FocusOut>", lambda event, panel=field: panel.set_border(P["border_strong"]))
            if browse:
                PillButton(
                    self,
                    line,
                    "浏览…",
                    lambda var=variable: var.set(filedialog.askdirectory(parent=dialog) or var.get()),
                    variant="secondary",
                    bg=surface,
                    size="sm",
                ).grid(row=0, column=1, padx=(s(8), 0))
            if hint:
                self._label(parent, hint, font="tiny", fg="text_faint").grid(
                    row=index + 1, column=1, sticky="w", pady=(s(4), s(4))
                )
            else:
                tk.Frame(parent, bg=surface, height=s(6)).grid(row=index + 1, column=1)

        def check(parent, variable, text: str, hint: str = ""):
            index = parent.next_row
            parent.next_row += 1
            option = tk.Frame(parent, bg=surface)
            option.grid(row=index, column=0, columnspan=2, sticky="ew", pady=(s(8), s(6)))
            toggle = ToggleSwitch(self, option, variable, bg=surface)
            toggle.widget.pack(side="left", anchor="n", pady=(s(1), 0))
            text_box = tk.Frame(option, bg=surface)
            text_box.pack(side="left", padx=(s(12), 0))
            title = self._label(text_box, text, font="body", cursor="hand2")
            title.pack(anchor="w")
            title.bind("<Button-1>", toggle.toggle)
            if hint:
                self._label(text_box, hint, font="tiny", fg="text_faint").pack(anchor="w", pady=(s(2), 0))

        frontend_card = section("访问入口", "浏览器访问的地址与 HTTPS 设置")
        row(frontend_card, "监听地址", "frontend_host", str(frontend.get("host", "0.0.0.0")), hint="0.0.0.0 表示允许局域网设备访问")
        row(frontend_card, "端口", "frontend_port", str(_port(frontend.get("port"), 5173)))
        fields["frontend_ssl"] = tk.BooleanVar(dialog, value=_config_bool(frontend.get("ssl_enabled"), True))
        check(frontend_card, fields["frontend_ssl"], "启用 HTTPS", "开启后浏览器入口使用 HTTPS；证书留空时由程序自动生成")
        row(frontend_card, "证书路径", "frontend_cert", str(frontend.get("ssl_cert_path", "")), True, "可留空，使用自动生成的自签名证书")
        row(frontend_card, "私钥路径", "frontend_key", str(frontend.get("ssl_key_path", "")), True)

        backend_card = section("后端服务", "只监听本机，由访问入口统一转发，无需配置 IP 或证书")
        row(backend_card, "单空间端口", "backend_port", str(_port(backend.get("port"), 5000)))
        row(backend_card, "隐私空间端口", "private_port", str(_port(auth.get("private_port"), 5000)))
        row(backend_card, "正常空间端口", "normal_port", str(_port(auth.get("normal_port"), 5001)))

        storage_card = section("数据目录", "正常空间与隐私空间使用相互独立的目录")
        row(storage_card, "正常空间目录", "data_dir", str(storage.get("data_dir", "./../UltimateData")), True)
        row(storage_card, "隐私空间目录", "private_data_dir", str(auth.get("private_data_dir", "UltimateData_private")), True)
        fields["migrate_data"] = tk.BooleanVar(dialog, value=False)
        check(storage_card, fields["migrate_data"], "把现有数据迁移到新目录", "源目录会保留，软链接跳过；迁移前后需要重启服务")

        tk.Frame(body, bg=P["border"], height=1).grid(row=2, column=0, sticky="ew", pady=(s(12), s(14)))
        footer = tk.Frame(body, bg=P["page"])
        footer.grid(row=3, column=0, sticky="ew")
        self._label(footer, "修改端口或目录后，建议「保存并重启」。", font="tiny", fg="text_faint", bg="page").pack(side="left")
        PillButton(
            self, footer, "保存并重启", lambda: self._save_config_from_dialog(dialog, fields, True), variant="primary", bg=P["page"]
        ).pack(side="right")
        PillButton(
            self, footer, "仅保存", lambda: self._save_config_from_dialog(dialog, fields, False), variant="secondary", bg=P["page"]
        ).pack(side="right", padx=(0, s(8)))
        PillButton(self, footer, "取消", dialog.destroy, variant="ghost", bg=P["page"]).pack(side="right", padx=(0, s(8)))
        dialog.bind("<Escape>", lambda event: dialog.destroy())

        _apply_windows_dark_titlebar(dialog, self.theme == "dark")
        dialog.deiconify()
        dialog.grab_set()

    def close(self) -> None:
        if self.stopping or self.closing:
            return
        self.closing = True
        self.stop_services()
        self.log_line("服务已停止，正在退出")
        self.window.after(150, self.window.destroy)

    def run(self) -> int:
        self.window.mainloop()
        return 0


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Ultimate Web Windows control center")
    parser.add_argument("--root", default=".", help="Project or package root")
    parser.add_argument("--mode", choices=("dev", "packaged"), default="dev")
    parser.add_argument("--backend-exe", default="")
    parser.add_argument("--frontend-exe", default="")
    parser.add_argument("--open-browser", action="store_true")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    app = LauncherApp(Path(args.root), args.mode, open_browser=args.open_browser, backend_exe=args.backend_exe, frontend_exe=args.frontend_exe)
    return app.run()


if __name__ == "__main__":
    raise SystemExit(main())
