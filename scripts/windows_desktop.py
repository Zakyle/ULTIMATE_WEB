"""Ultimate 桌面端（Windows）。

把网页界面装进一个原生窗口（WebView2，也就是系统自带的 Edge 内核），同时在后台托管后端 / 前端服务：
- 启动时先显示加载页，服务就绪后切到主界面；服务意外退出会自动重启
- 关闭窗口默认缩到托盘，服务继续运行，手机 / 平板仍可通过局域网访问；托盘菜单里退出才真正停止
- 只允许运行一个：再次打开会把已有窗口调到前台
- 托盘「手机 / 平板访问」显示局域网地址和二维码
- 标题栏跟随网页里的浅色 / 深色主题；记住窗口大小和位置；外部链接用系统浏览器打开

服务的启动参数、配置文件位置等复用 windows_launcher（控制中心）里的实现，两者行为一致。
"""

from __future__ import annotations

import argparse
import base64
import secrets
import ctypes
import ctypes.wintypes
import html
import json
import logging
import os
import socket
import ssl
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request
import webbrowser
from concurrent.futures import Future, ThreadPoolExecutor
from logging.handlers import RotatingFileHandler
from pathlib import Path
from typing import Dict, List, Optional

sys.path.insert(0, str(Path(__file__).resolve().parent))
import windows_launcher as wl  # noqa: E402
from desktop_settings import ServiceSettings  # noqa: E402
import desktop_titlebar  # noqa: E402

APP_NAME = "Ultimate"
APP_USER_MODEL_ID = "com.ultimateweb.desktop"
STARTUP_TIMEOUT_SECONDS = 90
HEALTH_POLL_SECONDS = 0.15
MAX_AUTO_RESTARTS = 3
AUTO_RESTART_WINDOW_SECONDS = 300
SERVICE_LOG_MAX_BYTES = 5 * 1024 * 1024
AUTOSTART_VALUE_NAME = "UltimateWeb"
VIDEO_EXTENSIONS = {
    ".mp4", ".mkv", ".avi", ".mov", ".wmv", ".flv", ".webm", ".m4v", ".ts", ".m2ts", ".mpg", ".mpeg", ".rmvb", ".3gp",
}

LIGHT_BG = "#f4f5f7"
DARK_BG = "#0b0b0e"

# 右键菜单只保留编辑类条目（浏览器自带的「后退 / 刷新 / 另存为 / 打印 / 检查」在应用里没有意义）
CONTEXT_MENU_ALLOWED = {
    "cut", "copy", "paste", "pasteAndMatchStyle", "selectAll", "undo", "redo",
    "copyLinkLocation", "copyImage", "copyImageLocation", "emoji", "spellCheck",
}

log = logging.getLogger("ultimate.desktop")


# ---------------------------------------------------------------- 路径与设置

def _profile_suffix() -> str:
    """ULTIMATE_DESKTOP_PROFILE：开发 / 测试时和正在用的桌面端隔离（设置、日志、WebView 数据、单实例锁都分开）。"""
    raw = str(os.environ.get("ULTIMATE_DESKTOP_PROFILE", "") or "").strip()
    safe = "".join(ch for ch in raw if ch.isalnum() or ch in "-_")
    return f"-{safe}" if safe else ""


def state_dir() -> Path:
    base = os.environ.get("LOCALAPPDATA") or str(Path.home() / "AppData" / "Local")
    path = Path(base) / "UltimateWeb" / f"desktop{_profile_suffix()}"
    path.mkdir(parents=True, exist_ok=True)
    return path


def logs_dir() -> Path:
    path = state_dir() / "logs"
    path.mkdir(parents=True, exist_ok=True)
    return path


class Settings:
    DEFAULTS = {
        "close_to_tray": True,
        "tray_hint_shown": False,
        "shortcuts_initialized": False,
        "window": {},
    }

    def __init__(self, path: Path):
        self.path = path
        self.data = dict(self.DEFAULTS)
        try:
            loaded = json.loads(path.read_text(encoding="utf-8"))
            if isinstance(loaded, dict):
                self.data.update(loaded)
        except (OSError, ValueError):
            pass
        self._lock = threading.Lock()

    def get(self, key, default=None):
        return self.data.get(key, default)

    def set(self, key, value) -> None:
        with self._lock:
            self.data[key] = value
            try:
                self.path.write_text(json.dumps(self.data, ensure_ascii=False, indent=2), encoding="utf-8")
            except OSError as exc:
                log.warning("保存桌面端设置失败: %s", exc)


def setup_logging() -> None:
    handler = RotatingFileHandler(logs_dir() / "desktop.log", maxBytes=2 * 1024 * 1024, backupCount=2, encoding="utf-8")
    handler.setFormatter(logging.Formatter("%(asctime)s %(levelname)s %(message)s"))
    root = logging.getLogger()
    root.setLevel(logging.INFO)
    root.addHandler(handler)
    if not getattr(sys, "frozen", False):
        root.addHandler(logging.StreamHandler())


# ---------------------------------------------------------------- 单实例

class SingleInstance:
    """命名互斥量保证只运行一个；已有实例在本机端口上监听「show」请求，把窗口调到前台。"""

    MUTEX_NAME = "Local\\UltimateWebDesktop"

    def __init__(self):
        self.handle = None
        self.port_file = state_dir() / "instance.json"
        self._server: Optional[socket.socket] = None

    def acquire(self) -> bool:
        kernel32 = ctypes.windll.kernel32
        kernel32.CreateMutexW.restype = ctypes.c_void_p
        self.handle = kernel32.CreateMutexW(None, False, self.MUTEX_NAME + _profile_suffix())
        return kernel32.GetLastError() != 183  # ERROR_ALREADY_EXISTS

    def notify_existing(self) -> bool:
        try:
            port = int(json.loads(self.port_file.read_text(encoding="utf-8"))["port"])
            with socket.create_connection(("127.0.0.1", port), timeout=2) as conn:
                conn.sendall(b"show")
            return True
        except (OSError, ValueError, KeyError, TypeError):
            return False

    def listen(self, on_show) -> None:
        server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        server.bind(("127.0.0.1", 0))
        server.listen(4)
        self._server = server
        self.port_file.write_text(json.dumps({"port": server.getsockname()[1], "pid": os.getpid()}), encoding="utf-8")

        def loop():
            while True:
                try:
                    conn, _ = server.accept()
                except OSError:
                    return
                with conn:
                    try:
                        if conn.recv(16).strip() == b"show":
                            on_show()
                    except OSError:
                        pass

        threading.Thread(target=loop, name="single-instance", daemon=True).start()

    def close(self) -> None:
        if self._server is not None:
            try:
                self._server.close()
            except OSError:
                pass
        try:
            self.port_file.unlink()
        except OSError:
            pass


# ---------------------------------------------------------------- 服务托管

def _local_port_closed(url: str) -> bool:
    """本机端口上没有程序在听。

    Windows 连本机没开的端口不会马上报错，要重试约 2 秒；有程序在听的话几毫秒就能连上（哪怕它正忙）。
    先这样看一眼，启动时就不用为「服务还没开」白等好几个超时。"""
    parts = urllib.parse.urlsplit(url)
    if parts.hostname not in ("127.0.0.1", "localhost", "::1"):
        return False
    try:
        port = parts.port or (443 if parts.scheme == "https" else 80)
        with socket.create_connection((parts.hostname, port), timeout=0.2):
            return False
    except (OSError, ValueError):
        return True


def _probe(url: Optional[str], timeout: float = 1.5) -> bool:
    if not url:
        return True
    if _local_port_closed(url):
        return False
    try:
        context = ssl._create_unverified_context() if url.startswith("https://") else None  # 本机自签证书
        request = urllib.request.Request(url, headers={"User-Agent": "UltimateDesktop/1.0"})
        with urllib.request.urlopen(request, timeout=timeout, context=context) as response:
            return 200 <= response.status < 500
    except Exception:
        return False


class ServiceManager:
    def __init__(self, root: Path, mode: str, *, attach_url: str = "", on_event=None):
        self.root = root
        self.mode = mode
        self.attach_url = attach_url
        self.on_event = on_event or (lambda *args: None)
        self.runtime_env = wl._read_runtime_env(root)
        # 和服务子进程看到的环境一致（runtime.env 覆盖系统环境），这样 SERVER_CONFIG_PATH 等设置两边都认
        config_env = {**os.environ, **self.runtime_env}
        self.config = wl._read_server_config(root, config_env)
        # url：前端服务地址（手机 / 浏览器用）；app_url：桌面窗口实际加载的地址
        self.url = attach_url or wl._frontend_url(root, config_env)
        self.app_url = self.url
        self.specs = [] if attach_url else wl.build_service_specs(root, mode)
        # 给后端的「桌面端口令」：只有桌面窗口拿得到，用来查本地文件路径（外部播放器、打开所在文件夹）
        self.desktop_token = "" if attach_url else secrets.token_urlsafe(24)
        self.direct = False
        self.direct_port: Optional[int] = None
        for spec in self.specs:
            spec.env["ULTIMATE_DESKTOP_TOKEN"] = self.desktop_token
            spec.env["ULTIMATE_DELETE_TO_RECYCLE_BIN"] = "1"
        self._plan_direct_connection()
        self.processes: Dict[str, subprocess.Popen] = {}
        self.log_files: Dict[str, object] = {}
        self.owned = False  # 服务是不是本程序启动的（是才在退出时停止）
        self.stopping = False
        self.restart_history: List[float] = []
        self._lock = threading.Lock()

    def _plan_direct_connection(self) -> None:
        """桌面窗口直接连本机后端（http，不经过前端服务转发），省掉一层 Python 转发和两次 TLS。

        只在打包版、没开登录（单后端）时这么做：开了登录有普通 / 私密两个后端，
        按 cookie 切换的逻辑在前端服务里，那种情况继续走前端服务。
        后端本来就只监听 127.0.0.1，本机明文 http 不会暴露到局域网；手机仍然走前端服务。
        """
        if self.attach_url or self.mode != "packaged":
            return
        ports = wl._space_ports(self.config)
        if ports.get("private") is not None:
            return
        self.direct_port = ports.get("normal")
        if not self.direct_port:
            return
        for spec in self.specs:
            spec.env["BACKEND_SSL_ENABLED"] = "false"
            if spec.key == "backend":
                spec.env["BACKEND_SERVE_FRONTEND"] = "true"

    def _standard_health_urls(self) -> List[str]:
        backend = self.config.get("backend") or {}
        protocol = wl._config_protocol(backend)
        urls = [wl._health_url("127.0.0.1", port, protocol) for port in wl._space_ports(self.config).values()]
        return [self.url] + [url for url in urls if url]

    # ---- 状态
    def health_urls(self) -> List[str]:
        if self.attach_url:
            return [self.url]
        if self.direct:
            return [self.url, f"http://127.0.0.1:{self.direct_port}/health"]
        return self._standard_health_urls()

    def all_healthy(self) -> bool:
        return all(_probe(url) for url in self.health_urls())

    def window_ready(self) -> bool:
        """桌面窗口能打开了。直连后端时不用等前端服务，它只给手机和浏览器用，晚一点好没关系。"""
        if self.direct:
            return _probe(f"http://127.0.0.1:{self.direct_port}/health")
        return self.all_healthy()

    # ---- 启停
    def ensure_started(self) -> None:
        if self.attach_url:
            return
        if all(_probe(url) for url in self._standard_health_urls()):
            # 控制中心已经把服务开着了（按配置的协议），直接用，退出时也不去停；
            # 这种情况拿不到桌面端口令，外部播放器等本机功能不可用
            log.info("检测到服务已在运行，直接连接: %s", self.url)
            self.owned = False
            self.desktop_token = ""
            return
        direct_backend = f"http://127.0.0.1:{self.direct_port}/health" if self.direct_port else ""
        if direct_backend and _probe(self.url) and _probe(direct_backend):
            # 上一次桌面端异常退出留下的服务（http 直连模式），接着用
            log.info("检测到上次留下的直连服务，接着使用")
            self.owned = False
            self.desktop_token = ""
            self.direct = True
            self.app_url = f"http://127.0.0.1:{self.direct_port}/"
            return
        if self.direct_port:
            self.direct = True
            self.app_url = f"http://127.0.0.1:{self.direct_port}/"
            log.info("桌面窗口直连后端: %s", self.app_url)
        with self._lock:
            if self.stopping:
                return  # 还没启动完用户就退出了，别再把服务拉起来
            self.owned = True
            for spec in self.specs:
                self._start(spec)
        threading.Thread(target=self._watch, name="service-watch", daemon=True).start()

    def _open_log(self, key: str):
        path = logs_dir() / f"{key}.log"
        try:
            if path.exists() and path.stat().st_size > SERVICE_LOG_MAX_BYTES:
                path.replace(path.with_suffix(".log.1"))
        except OSError:
            pass
        handle = open(path, "a", encoding="utf-8", errors="replace")
        handle.write(f"\n===== {time.strftime('%Y-%m-%d %H:%M:%S')} 启动 {key} =====\n")
        handle.flush()
        return handle

    def _start(self, spec) -> None:
        executable = Path(spec.command[0])
        if not executable.exists() and not executable.is_absolute():
            pass  # dev 模式下是 python / cmd，交给系统查找
        elif not executable.exists():
            raise FileNotFoundError(f"{spec.title}不存在: {executable}")
        previous = self.log_files.pop(spec.key, None)
        if previous:
            previous.close()
        log_file = self._open_log(spec.key)
        self.log_files[spec.key] = log_file
        process = subprocess.Popen(
            spec.command,
            cwd=str(spec.cwd),
            env=spec.env,
            stdin=subprocess.DEVNULL,
            stdout=log_file,
            stderr=subprocess.STDOUT,
            **wl._hidden_popen_kwargs(),
        )
        self.processes[spec.key] = process
        log.info("%s 已启动 PID=%s", spec.title, process.pid)

    def _kill(self, key: str) -> None:
        process = self.processes.pop(key, None)
        if process is None or process.poll() is not None:
            return
        # 服务可能自己派生子进程（ffmpeg 等），按进程树结束
        subprocess.run(
            ["taskkill", "/PID", str(process.pid), "/T", "/F"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=False,
            **wl._hidden_popen_kwargs(),
        )
        try:
            process.wait(timeout=5)
        except subprocess.TimeoutExpired:
            pass

    def stop(self) -> None:
        with self._lock:
            self.stopping = True
            if not self.owned:
                return
            for spec in reversed(self.specs):
                self._kill(spec.key)
            for handle in self.log_files.values():
                try:
                    handle.close()
                except OSError:
                    pass
            self.log_files.clear()
            log.info("服务已停止")

    def restart(self) -> None:
        with self._lock:
            if self.attach_url:
                return
            for spec in reversed(self.specs):
                self._kill(spec.key)
            self.stopping = False
            was_owned = self.owned
            self.owned = True
            for spec in self.specs:
                self._start(spec)
            if not was_owned:
                threading.Thread(target=self._watch, name="service-watch", daemon=True).start()

    def wait_ready(self, should_abort) -> bool:
        deadline = time.monotonic() + STARTUP_TIMEOUT_SECONDS
        while time.monotonic() < deadline:
            if should_abort():
                return False
            for spec in self.specs:
                process = self.processes.get(spec.key)
                if self.owned and process is not None and process.poll() is not None:
                    log.error("%s 启动后立即退出，退出码 %s", spec.title, process.returncode)
                    return False
            if self.window_ready():
                return True
            time.sleep(HEALTH_POLL_SECONDS)
        return False

    def _watch(self) -> None:
        """服务意外退出时自动拉起；短时间内反复崩溃就停下来，交给用户处理。"""
        while True:
            time.sleep(2)
            if self.stopping:
                return
            for spec in self.specs:
                process = self.processes.get(spec.key)
                if process is None or process.poll() is None:
                    continue
                now = time.monotonic()
                self.restart_history = [t for t in self.restart_history if now - t < AUTO_RESTART_WINDOW_SECONDS]
                if len(self.restart_history) >= MAX_AUTO_RESTARTS:
                    self.on_event("crashed", spec.title)
                    self.processes.pop(spec.key, None)
                    continue
                self.restart_history.append(now)
                log.warning("%s 意外退出（退出码 %s），自动重启", spec.title, process.returncode)
                self.on_event("restarting", spec.title)
                with self._lock:
                    if not self.stopping:
                        try:
                            self._start(spec)
                        except OSError as exc:
                            log.error("重启 %s 失败: %s", spec.title, exc)

    # ---- 局域网访问信息
    def lan_info(self) -> dict:
        frontend = self.config.get("frontend") or {}
        host = str(frontend.get("host") or "0.0.0.0")
        port = wl._port(frontend.get("port"), 5173)
        protocol = wl._config_protocol(frontend)
        auth = self.config.get("auth") or {}
        password_on = wl._config_bool(auth.get("enabled")) and bool(str(auth.get("password", "")).strip())
        return {
            "addresses": [f"{protocol}://{ip}:{port}/" for ip in lan_addresses()],
            "protocol": protocol,
            "port": port,
            "lan_enabled": host in {"0.0.0.0", "::", "[::]"} and not self.attach_url,
            "https": protocol == "https",
            "password_on": password_on,
        }


def lan_addresses() -> List[str]:
    found: List[str] = []
    try:
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as probe:
            probe.connect(("10.255.255.255", 1))  # 不会真的发包，只为拿到默认路由的网卡地址
            found.append(probe.getsockname()[0])
    except OSError:
        pass
    try:
        for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
            found.append(info[4][0])
    except OSError:
        pass
    result = []
    for ip in found:
        # 198.18.0.0/15 多是代理软件（TUN 模式）的虚拟网卡，手机连不到
        if ip.startswith(("127.", "169.254.", "0.", "198.18.", "198.19.")) or ip in result:
            continue
        result.append(ip)

    def rank(ip: str) -> int:
        # 家用路由器最常见的网段排在前面，二维码用第一个
        if ip.startswith("192.168."):
            return 0
        second = int(ip.split(".")[1]) if ip.count(".") == 3 else 0
        if ip.startswith("172.") and 16 <= second <= 31:
            return 1
        if ip.startswith("10."):
            return 2
        # 100.64.0.0/10：Tailscale 等组网的地址，出门在外也连得上，当备用地址最合适
        if ip.startswith("100.") and 64 <= second <= 127:
            return 4
        return 3

    return sorted(result, key=rank)


# ---------------------------------------------------------------- Windows 小工具

def apply_titlebar_theme(hwnd: int, dark: bool) -> None:
    try:
        dwm = ctypes.windll.dwmapi
        value = ctypes.c_int(1 if dark else 0)
        dwm.DwmSetWindowAttribute(ctypes.c_void_p(hwnd), 20, ctypes.byref(value), 4)  # DWMWA_USE_IMMERSIVE_DARK_MODE
    except (AttributeError, OSError):
        pass


def copy_to_clipboard(text: str) -> bool:
    user32 = ctypes.windll.user32
    kernel32 = ctypes.windll.kernel32
    kernel32.GlobalAlloc.restype = ctypes.c_void_p
    kernel32.GlobalLock.restype = ctypes.c_void_p
    kernel32.GlobalLock.argtypes = [ctypes.c_void_p]
    kernel32.GlobalUnlock.argtypes = [ctypes.c_void_p]
    user32.SetClipboardData.argtypes = [ctypes.c_uint, ctypes.c_void_p]
    data = (text + "\0").encode("utf-16-le")
    if not user32.OpenClipboard(None):
        return False
    try:
        user32.EmptyClipboard()
        handle = kernel32.GlobalAlloc(0x0002, len(data))  # GMEM_MOVEABLE
        pointer = kernel32.GlobalLock(handle)
        ctypes.memmove(pointer, data, len(data))
        kernel32.GlobalUnlock(handle)
        user32.SetClipboardData(13, handle)  # CF_UNICODETEXT
        return True
    finally:
        user32.CloseClipboard()


def autostart_command(root: Path) -> Optional[str]:
    if not getattr(sys, "frozen", False):
        return None
    return f'"{sys.executable}" --root "{root}" --mode packaged --minimized'


def autostart_enabled() -> bool:
    import winreg

    try:
        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Run") as key:
            winreg.QueryValueEx(key, AUTOSTART_VALUE_NAME)
            return True
    except OSError:
        return False


def set_autostart(root: Path, enabled: bool) -> bool:
    import winreg

    command = autostart_command(root)
    if enabled and not command:
        return False
    with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Run", 0, winreg.KEY_SET_VALUE) as key:
        if enabled:
            winreg.SetValueEx(key, AUTOSTART_VALUE_NAME, 0, winreg.REG_SZ, command)
        else:
            try:
                winreg.DeleteValue(key, AUTOSTART_VALUE_NAME)
            except OSError:
                pass
    return True


# ---------- 快捷方式（桌面 / 开始菜单） ----------

SHORTCUT_NAME = "Ultimate.lnk"
_CSIDL_PROGRAMS = 0x0002
_CSIDL_DESKTOPDIRECTORY = 0x0010


def _shell_folder(csidl: int) -> Optional[Path]:
    buf = ctypes.create_unicode_buffer(260)
    try:
        if ctypes.windll.shell32.SHGetFolderPathW(None, csidl, None, 0, buf) == 0 and buf.value:
            return Path(buf.value)
    except (AttributeError, OSError):
        pass
    return None


def desktop_shortcut_path() -> Optional[Path]:
    folder = _shell_folder(_CSIDL_DESKTOPDIRECTORY)
    return folder / SHORTCUT_NAME if folder else None


def start_menu_shortcut_path() -> Optional[Path]:
    folder = _shell_folder(_CSIDL_PROGRAMS)
    return folder / SHORTCUT_NAME if folder else None


def create_shortcut(link: Path) -> bool:
    """用 WScript.Shell 建 .lnk，路径走环境变量，避免引号转义问题。只在打包版里用。"""
    if not getattr(sys, "frozen", False):
        return False
    exe = Path(sys.executable).resolve()
    env = dict(os.environ)
    env.update({"ULW_LNK": str(link), "ULW_TARGET": str(exe), "ULW_DIR": str(exe.parent)})
    script = (
        "$s=(New-Object -ComObject WScript.Shell).CreateShortcut($env:ULW_LNK);"
        "$s.TargetPath=$env:ULW_TARGET;$s.WorkingDirectory=$env:ULW_DIR;"
        "$s.IconLocation=$env:ULW_TARGET+',0';$s.Description='Ultimate';$s.Save()"
    )
    try:
        link.parent.mkdir(parents=True, exist_ok=True)
        result = subprocess.run(
            ["powershell.exe", "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-Command", script],
            env=env, capture_output=True, timeout=20, creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
    except (OSError, subprocess.SubprocessError) as exc:
        log.warning("创建快捷方式失败 %s: %s", link, exc)
        return False
    if result.returncode != 0 or not link.exists():
        log.warning("创建快捷方式失败 %s: %s", link, result.stderr.decode("utf-8", "replace")[-300:])
        return False
    log.info("已创建快捷方式 %s", link)
    return True


# ---------- 任务栏图标上的进度条（ITaskbarList3，纯 ctypes 调 COM）

class _GUID(ctypes.Structure):
    _fields_ = [("Data1", ctypes.c_ulong), ("Data2", ctypes.c_ushort), ("Data3", ctypes.c_ushort), ("Data4", ctypes.c_ubyte * 8)]

    def __init__(self, text: str):
        super().__init__()
        ctypes.oledll.ole32.CLSIDFromString(ctypes.c_wchar_p(text), ctypes.byref(self))


class TaskbarProgress:
    """只能在创建它的线程里用（COM 单线程套间）。"""

    NOPROGRESS, INDETERMINATE, NORMAL, ERROR, PAUSED = 0, 1, 2, 4, 8
    _CLSID = "{56FDF344-FD6D-11d0-958A-006097C9A090}"
    _IID = "{EA1AFB91-9E28-4B86-90E9-9E9F8A5EEFAF}"

    def __init__(self) -> None:
        self._ptr = ctypes.c_void_p()
        ctypes.windll.ole32.CoInitializeEx(None, 2)  # COINIT_APARTMENTTHREADED
        clsid, iid = _GUID(self._CLSID), _GUID(self._IID)
        hr = ctypes.windll.ole32.CoCreateInstance(ctypes.byref(clsid), None, 1, ctypes.byref(iid), ctypes.byref(self._ptr))
        if hr != 0 or not self._ptr:
            raise OSError(f"CoCreateInstance(TaskbarList) 失败: {hr:#x}")
        self._call(3, ctypes.HRESULT)  # HrInit
        self.state = -1
        self.value = -1

    def _call(self, index: int, restype, *args, argtypes=()):
        vtable = ctypes.cast(self._ptr, ctypes.POINTER(ctypes.POINTER(ctypes.c_void_p))).contents
        prototype = ctypes.WINFUNCTYPE(restype, ctypes.c_void_p, *argtypes)
        return prototype(vtable[index])(self._ptr, *args)

    def set(self, hwnd: int, state: int, value: Optional[float] = None) -> None:
        if state != self.state:
            self._call(10, ctypes.HRESULT, ctypes.c_void_p(hwnd), state, argtypes=(ctypes.c_void_p, ctypes.c_int))
            self.state = state
        if state in (self.NORMAL, self.ERROR, self.PAUSED) and value is not None:
            permille = int(max(0.0, min(1.0, value)) * 1000)
            if permille != self.value:
                self._call(9, ctypes.HRESULT, ctypes.c_void_p(hwnd), permille, 1000,
                           argtypes=(ctypes.c_void_p, ctypes.c_ulonglong, ctypes.c_ulonglong))
                self.value = permille


# ---------- 磁力链接交给本机下载工具

def reveal_in_explorer(target: Path) -> None:
    """在资源管理器里打开所在文件夹并选中它。

    不能用 subprocess 传 ["explorer.exe", "/select,路径"]：路径带空格时整个参数会被加上引号，
    explorer 不认，直接打开「文档」。优先走系统接口 SHOpenFolderAndSelectItems（不经过命令行解析），
    失败再用手工拼好引号的命令行。
    """
    path = str(Path(target).resolve())
    ole32 = ctypes.windll.ole32
    shell32 = ctypes.windll.shell32
    shell32.ILCreateFromPathW.restype = ctypes.c_void_p
    shell32.ILCreateFromPathW.argtypes = [ctypes.c_wchar_p]
    shell32.SHOpenFolderAndSelectItems.argtypes = [ctypes.c_void_p, ctypes.c_uint, ctypes.c_void_p, ctypes.c_ulong]
    shell32.ILFree.argtypes = [ctypes.c_void_p]
    initialized = ole32.CoInitializeEx(None, 0x2) in (0, 1)  # COINIT_APARTMENTTHREADED；S_FALSE=已初始化
    pidl = shell32.ILCreateFromPathW(path)
    try:
        if pidl and shell32.SHOpenFolderAndSelectItems(pidl, 0, None, 0) == 0:
            return
    finally:
        if pidl:
            shell32.ILFree(pidl)
        if initialized:
            ole32.CoUninitialize()
    # 兜底：自己拼命令行，路径整体加引号
    subprocess.Popen(f'explorer.exe /select,"{path}"', **wl._hidden_popen_kwargs())


def magnet_handler_registered() -> bool:
    import winreg

    for root, key in (
        (winreg.HKEY_CURRENT_USER, r"Software\Classes\magnet\shell\open\command"),
        (winreg.HKEY_CLASSES_ROOT, r"magnet\shell\open\command"),
    ):
        try:
            with winreg.OpenKey(root, key) as handle:
                if str(winreg.QueryValueEx(handle, "")[0] or "").strip():
                    return True
        except OSError:
            continue
    return False


def find_nvidia_app() -> Optional[Path]:
    base = Path(os.environ.get("ProgramW6432") or os.environ.get("ProgramFiles") or "C:/Program Files")
    app = base / "NVIDIA Corporation" / "NVIDIA App" / "CEF" / "NVIDIA App.exe"
    return app if app.is_file() else None


def rtx_super_resolution_on() -> Optional[bool]:
    """NVIDIA App 里的「RTX 视频超分辨率」开着没有；读不到返回 None。"""
    import winreg

    root = r"SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}"
    for index in range(20):
        try:
            with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, rf"{root}\{index:04d}") as key:
                level = winreg.QueryValueEx(key, "_User_Global_VAL_SuperResolution")[0]
                enabled = winreg.QueryValueEx(key, "_User_Global_XEN_SuperResolution")[0]
                return bool(level) and bool(enabled & 1)
        except (OSError, TypeError):
            continue
    return None


def find_torrent_client() -> Optional[Path]:
    """没关联 magnet: 时，按卸载信息 / 常见目录找 qBittorrent（命令行参数直接接收磁力链接）。"""
    import winreg

    candidates: List[Path] = []
    uninstall_roots = (
        (winreg.HKEY_LOCAL_MACHINE, r"Software\Microsoft\Windows\CurrentVersion\Uninstall"),
        (winreg.HKEY_LOCAL_MACHINE, r"Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall"),
        (winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Uninstall"),
    )
    for root, key in uninstall_roots:
        try:
            with winreg.OpenKey(root, key) as handle:
                for index in range(winreg.QueryInfoKey(handle)[0]):
                    try:
                        with winreg.OpenKey(handle, winreg.EnumKey(handle, index)) as app:
                            name = str(winreg.QueryValueEx(app, "DisplayName")[0] or "")
                            if "qbittorrent" not in name.lower():
                                continue
                            for value_name in ("DisplayIcon", "InstallLocation"):
                                try:
                                    raw = str(winreg.QueryValueEx(app, value_name)[0] or "").strip().strip('"')
                                except OSError:
                                    continue
                                raw = raw.split('",')[0].split(",")[0].strip('"')
                                path = Path(raw)
                                candidates.append(path if path.suffix.lower() == ".exe" else path / "qbittorrent.exe")
                    except OSError:
                        continue
        except OSError:
            continue
    for base in (os.environ.get("ProgramFiles"), os.environ.get("ProgramFiles(x86)"), os.environ.get("LOCALAPPDATA")):
        if base:
            candidates.append(Path(base) / "qBittorrent" / "qbittorrent.exe")
            candidates.append(Path(base) / "Programs" / "qBittorrent" / "qbittorrent.exe")
    return next((path for path in candidates if path.is_file()), None)


def system_prefers_dark() -> bool:
    try:
        return bool(wl._system_prefers_dark())
    except Exception:
        return False


# ---------------------------------------------------------------- 页面模板

def _icon_data_uri(root: Path) -> str:
    path = wl._brand_image_path(root)
    if not path:
        return ""
    try:
        return "data:image/png;base64," + base64.b64encode(path.read_bytes()).decode("ascii")
    except OSError:
        return ""


BASE_CSS = """
:root { color-scheme: light dark; --bg: #f4f5f7; --card: #ffffff; --text: #0d1017; --muted: #5c6370;
  --soft: #9098a5; --brand: #5b57e6; --brand-soft: rgba(91,87,230,.12); --border: rgba(16,24,40,.08);
  --danger: #d94452; --warn-bg: rgba(250,173,20,.14); --warn: #9a6400; }
@media (prefers-color-scheme: dark) { :root { --bg: #0b0b0e; --card: #16161b; --text: #f4f4f6; --muted: #a3a6b0;
  --soft: #6d7180; --brand: #8584ff; --brand-soft: rgba(133,132,255,.16); --border: rgba(255,255,255,.08);
  --danger: #ff6b78; --warn-bg: rgba(250,173,20,.12); --warn: #f5c15c; } }
* { box-sizing: border-box; }
html, body { margin: 0; height: 100%; background: var(--bg); color: var(--text);
  font-family: "Microsoft YaHei UI", "Segoe UI", sans-serif; -webkit-font-smoothing: antialiased; user-select: none; }
button { font: inherit; cursor: pointer; border: 0; border-radius: 10px; padding: 8px 16px; font-weight: 600;
  background: var(--brand-soft); color: var(--brand); transition: filter .15s, transform .1s; }
button:hover { filter: brightness(1.08); } button:active { transform: scale(.97); }
button.primary { background: var(--brand); color: #fff; }
"""

SPLASH_HTML = """<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><style>{css}
.wrap {{ height: 100%; display: flex; flex-direction: column; align-items: center; justify-content: center; gap: 18px; }}
.logo {{ width: 88px; height: 88px; border-radius: 22px; box-shadow: 0 12px 32px rgba(91,87,230,.25);
  animation: float 2.4s ease-in-out infinite; }}
@keyframes float {{ 50% {{ transform: translateY(-6px); }} }}
.name {{ font-size: 22px; font-weight: 700; letter-spacing: .5px; }}
.status {{ color: var(--muted); font-size: 13px; min-height: 18px; }}
.bar {{ width: 180px; height: 4px; border-radius: 99px; background: var(--brand-soft); overflow: hidden; }}
.bar i {{ display: block; width: 40%; height: 100%; border-radius: 99px; background: var(--brand);
  animation: slide 1.1s ease-in-out infinite; }}
@keyframes slide {{ from {{ transform: translateX(-100%); }} to {{ transform: translateX(260%); }} }}
.error {{ display: none; flex-direction: column; align-items: center; gap: 12px; }}
.error p {{ margin: 0; color: var(--danger); font-size: 13px; max-width: 420px; text-align: center; line-height: 1.6; }}
.error .actions {{ display: flex; gap: 10px; }}
body.failed .bar {{ display: none; }} body.failed .error {{ display: flex; }} body.failed .logo {{ animation: none; }}
</style></head><body><div class="wrap">
<img class="logo" src="{icon}" alt="">
<div class="name">Ultimate</div>
<div class="bar"><i></i></div>
<div class="status" id="status">正在启动服务…</div>
<div class="error"><p id="error"></p><div class="actions">
<button class="primary" onclick="pywebview.api.retry()">重试</button>
<button onclick="pywebview.api.open_logs()">查看日志</button></div></div>
</div><script>
function setStatus(text) {{ document.getElementById('status').textContent = text; }}
function setError(text) {{ document.body.classList.add('failed'); document.getElementById('error').textContent = text;
  setStatus(''); }}
function clearError() {{ document.body.classList.remove('failed'); }}
</script></body></html>"""

MOBILE_HTML = """<!doctype html><html lang="zh-CN"><head><meta charset="utf-8"><style>{css}
body {{ padding: 24px 26px; }}
h1 {{ margin: 0 0 4px; font-size: 18px; }}
.sub {{ margin: 0 0 18px; color: var(--muted); font-size: 13px; }}
.main {{ display: flex; gap: 20px; align-items: center; }}
.qr {{ flex: none; padding: 10px; border-radius: 16px; background: #fff; line-height: 0; }}
.addr {{ display: flex; flex-direction: column; gap: 8px; min-width: 0; }}
.url {{ font: 600 16px "Cascadia Mono", Consolas, monospace; color: var(--brand); word-break: break-all; user-select: text; }}
.others {{ font-size: 12px; color: var(--soft); user-select: text; }}
.notes {{ margin-top: 18px; display: flex; flex-direction: column; gap: 8px; }}
.note {{ padding: 10px 12px; border-radius: 10px; background: var(--card); border: 1px solid var(--border);
  font-size: 12.5px; line-height: 1.65; color: var(--muted); }}
.note b {{ color: var(--text); }}
.note.warn {{ background: var(--warn-bg); border-color: transparent; color: var(--warn); }}
.empty {{ color: var(--danger); font-size: 13px; }}
.extra {{ margin-top: 16px; display: flex; flex-direction: column; gap: 6px; font-size: 12.5px; color: var(--muted); }}
.extra textarea {{ font: 13px "Cascadia Mono", Consolas, monospace; padding: 8px 10px; border-radius: 10px;
  border: 1px solid var(--border); background: var(--card); color: var(--text); resize: vertical; user-select: text; }}
</style></head><body>
<h1>手机 / 平板访问</h1>
<p class="sub">手机和电脑连同一个 Wi-Fi，用相机扫码或在浏览器里输入地址。电脑上的 Ultimate 需要保持运行（可以缩在托盘）。</p>
{body}
</body></html>"""


def normalize_extra_address(text: str, protocol: str, port: int) -> str:
    """用户填的外网 / 组网地址：没写协议用本机服务的协议，没写端口用本机服务的端口。"""
    value = str(text or "").strip().rstrip("/")
    if not value:
        return ""
    if "://" not in value:
        host = value.split("/")[0]
        has_port = "]:" in host if host.startswith("[") else ":" in host
        value = f"{protocol}://{host}" + ("" if has_port else f":{port}")
    scheme, _, rest = value.partition("://")
    host = rest.split("/")[0]
    if scheme.lower() not in ("http", "https") or not host:
        return ""
    return f"{scheme.lower()}://{host}/"


def qr_payload(info: dict, extras: List[str]) -> str:
    """二维码内容：第一个地址是主地址；其他地址放在 #also= 后面，App 扫了拿第一个当备用地址。

    旧版 App 只认前面的地址，# 后面的不影响。外网 / 组网地址排在前面（出门也连得上），再是其他网卡的地址。
    """
    addresses = info["addresses"]
    primary = addresses[0]
    def rank(url: str) -> int:
        host = url.split("://", 1)[-1].split(":")[0]
        parts = host.split(".")
        if host.startswith("100.") and len(parts) == 4 and parts[1].isdigit() and 64 <= int(parts[1]) <= 127:
            return 0
        return 1
    also = [url for url in extras if url != primary]
    also += sorted((url for url in addresses[1:] if url not in also), key=rank)
    if not also:
        return primary
    return primary + "#also=" + ",".join(url.rstrip("/") for url in also)


def build_mobile_html(info: dict, extras: Optional[List[str]] = None) -> str:
    import segno

    extras = list(extras or [])

    if not info["lan_enabled"]:
        body = '<p class="empty">当前配置只允许本机访问（前端服务没有监听局域网），请在「管理 → 服务设置」里打开「允许手机等局域网设备访问」。</p>'
        return MOBILE_HTML.format(css=BASE_CSS, body=body)
    if not info["addresses"]:
        body = '<p class="empty">没有找到可用的局域网地址，请确认电脑已连接网络。</p>'
        return MOBILE_HTML.format(css=BASE_CSS, body=body)
    primary = info["addresses"][0]
    qr = segno.make(qr_payload(info, extras), error="m").svg_inline(scale=4, border=1, dark="#111111", light="#ffffff")
    others = "".join(f"<div>{html.escape(url)}</div>" for url in info["addresses"][1:])
    notes = []
    if not info["password_on"]:
        notes.append('<div class="note warn"><b>未设置访问密码：</b>同一网络里的任何设备都能打开你的库。'
                     '建议在网页「系统设置」里设置「项目密码」。</div>')
    if info["https"]:
        notes.append('<div class="note"><b>首次打开会提示「连接不是私密连接」：</b>这是电脑自己生成的证书，'
                     'iPhone 点「显示详细信息 → 访问此网站」，安卓 Chrome 点「高级 → 继续前往」即可。</div>')
    notes.append('<div class="note"><b>安卓手机 / 平板：</b>装 Ultimate 安卓版后点「扫码连接」扫这个码，'
                 '之后打开 App 就直接连到这台电脑。</div>')
    notes.append('<div class="note"><b>出门也想连：</b>二维码里带着这台电脑的其他地址（组网、外网），'
                 'App 扫码后自动设成备用地址，家里的地址连不上时换过去。</div>')
    notes.append('<div class="note"><b>iPhone / iPad：</b>用 Safari 打开上面的地址，点分享按钮 →「添加到主屏幕」（有「作为网页 App 打开」开关时保持打开），之后像 App 一样从桌面打开。电脑地址变了需要重新添加，建议在路由器里给电脑固定 IP。</div>')
    copy_js = html.escape(f"pywebview.api.copy_text({json.dumps(primary)}).then(() => {{ this.textContent = '已复制' }})")
    others_block = f'<div class="others">其他地址：{others}</div>' if others else ""
    extra_value = html.escape("\n".join(url.rstrip("/") for url in extras))
    save_js = html.escape("pywebview.api.set_mobile_extra_addresses(document.getElementById('extra').value)")
    extra_block = (
        '<div class="extra"><label for="extra">外网 / 组网地址（可选，一行一个，比如 nas.example.com 或 100.64.0.5）</label>'
        f'<textarea id="extra" rows="2" spellcheck="false">{extra_value}</textarea>'
        f'<div><button onclick="{save_js}">保存并更新二维码</button></div></div>'
    )
    body = (
        f'<div class="main"><div class="qr">{qr}</div><div class="addr">'
        f'<div class="url">{html.escape(primary)}</div>'
        f'<div><button class="primary" onclick="{copy_js}">复制地址</button></div>'
        f'{others_block}</div></div>{extra_block}<div class="notes">{"".join(notes)}</div>'
    )
    return MOBILE_HTML.format(css=BASE_CSS, body=body)


# ---------------------------------------------------------------- 主程序


# ---------------------------------------------------------------- 托盘菜单

# 托盘右键菜单：系统原生菜单太简陋，而且托盘线程比 WebView 先起、窗口没有 DPI 感知，缩放下发虚。
# 这里用一个无边框的 WebView 小窗口画菜单（圆角、图标、开关、跟随深浅色），出问题时退回原生菜单。
TRAY_MENU_WIDTH = 236
_ROW_HEIGHTS = {"item": 30, "toggle": 30, "sep": 7}

TRAY_MENU_ICONS = {
    "open": '<path d="M3 5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/><path d="M3 9h18"/>',
    "browser": '<circle cx="12" cy="12" r="9"/><path d="M3 12h18"/><path d="M12 3a14 14 0 0 1 0 18a14 14 0 0 1 0-18"/>',
    "mobile": '<rect x="6" y="2" width="12" height="20" rx="2.5"/><path d="M11 18h2"/>',
    "restart": '<path d="M20 11a8 8 0 1 0-2.3 5.7"/><path d="M20 4v7h-7"/>',
    "logs": '<path d="M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"/>',
    "settings": '<path d="M4 6h10M18 6h2M4 12h4M12 12h8M4 18h12M20 18h0"/><circle cx="16" cy="6" r="2"/><circle cx="10" cy="12" r="2"/><circle cx="18" cy="18" r="2"/>',
    "quit": '<path d="M12 3v9"/><path d="M6.4 6.6a8 8 0 1 0 11.2 0"/>',
}

TRAY_MENU_HTML = r"""<!doctype html>
<html><head><meta charset="utf-8">
<style>
:root { color-scheme: light; --bg: #ffffff; --fg: #1f2023; --muted: #7b7f88; --hover: #f1f2f5; --line: #e8e9ee;
  --border: #dcdde3; --accent: #6d5dfc; --danger: #e5484d; --track: #d4d6dd; }
html.dark { color-scheme: dark; --bg: #1d1e22; --fg: #ececf0; --muted: #8d919b; --hover: #2a2b31; --line: #2e3036;
  --border: #34363d; --accent: #8b7dff; --danger: #ff6b6f; --track: #45474f; }
* { box-sizing: border-box; margin: 0; padding: 0; }
html, body { height: 100%; overflow: hidden; background: var(--bg); }
body { font: 12px/1.2 "Segoe UI Variable Text", "Segoe UI", "Microsoft YaHei UI", sans-serif; color: var(--fg);
  user-select: none; -webkit-user-select: none; cursor: default; border: 1px solid var(--border); border-radius: 8px; padding: 4px; }
.sep { height: 7px; display: flex; align-items: center; padding: 0 6px; }
.sep::after { content: ""; flex: 1; height: 1px; background: var(--line); }
.row { height: 30px; display: flex; align-items: center; gap: 9px; padding: 0 9px; border-radius: 5px; }
.row:hover:not(.disabled) { background: var(--hover); }
.row.disabled { opacity: .4; }
.row svg { width: 15px; height: 15px; flex: none; fill: none; stroke: currentColor; stroke-width: 1.8;
  stroke-linecap: round; stroke-linejoin: round; color: var(--muted); }
.row .label { flex: 1; white-space: nowrap; }
.row.primary .label { font-weight: 600; }
.row.primary svg { color: var(--accent); }
.row.danger, .row.danger svg { color: var(--danger); }
.switch { width: 26px; height: 15px; border-radius: 8px; background: var(--track); position: relative; flex: none;
  transition: background .15s; }
.switch::after { content: ""; position: absolute; top: 2px; left: 2px; width: 11px; height: 11px; border-radius: 50%;
  background: #fff; box-shadow: 0 1px 2px rgba(0,0,0,.25); transition: transform .15s; }
.switch.on { background: var(--accent); }
.switch.on::after { transform: translateX(11px); }
.toggle .label { padding-left: 2px; }
</style></head>
<body><div id="menu"></div>
<script>
const ICONS = __ICONS__;
let current = null;
function esc(text) { const d = document.createElement('div'); d.textContent = text == null ? '' : String(text); return d.innerHTML; }
function renderMenu(state) {
  current = state;
  document.documentElement.classList.toggle('dark', !!state.dark);
  const html = [];
  for (const row of state.rows) {
    if (row.type === 'sep') {
      html.push('<div class="sep"></div>');
    } else if (row.type === 'toggle') {
      html.push(`<div class="row toggle${row.disabled ? ' disabled' : ''}" data-key="${row.key}"><span class="label">${esc(row.label)}</span>`
        + `<span class="switch ${row.checked ? 'on' : ''}"></span></div>`);
    } else {
      const cls = ['row', row.primary ? 'primary' : '', row.danger ? 'danger' : '', row.disabled ? 'disabled' : ''].join(' ');
      html.push(`<div class="${cls}" data-key="${row.key}"><svg viewBox="0 0 24 24">${ICONS[row.icon] || ''}</svg>`
        + `<span class="label">${esc(row.label)}</span></div>`);
    }
  }
  document.getElementById('menu').innerHTML = html.join('');
}
document.addEventListener('click', (event) => {
  const row = event.target.closest('.row');
  if (!row || row.classList.contains('disabled') || !window.pywebview) return;
  if (row.classList.contains('toggle')) row.querySelector('.switch').classList.toggle('on');
  window.pywebview.api.choose(row.dataset.key);
});
document.addEventListener('keydown', (event) => { if (event.key === 'Escape' && window.pywebview) window.pywebview.api.close(); });
document.addEventListener('contextmenu', (event) => event.preventDefault());
window.addEventListener('blur', () => { if (window.pywebview) window.pywebview.api.close(); });
</script></body></html>"""


TRAY_MENU_TITLE = "Ultimate 托盘菜单"


def _find_own_window(title: str) -> int:
    """本进程里标题为 title 的顶层窗口句柄（跨线程读 WinForms 的 Handle 不可靠）。"""
    user32 = ctypes.windll.user32
    pid = os.getpid()
    found: List[int] = []

    @ctypes.WINFUNCTYPE(ctypes.c_bool, ctypes.wintypes.HWND, ctypes.wintypes.LPARAM)
    def callback(hwnd, _lparam):
        owner = ctypes.wintypes.DWORD()
        user32.GetWindowThreadProcessId(hwnd, ctypes.byref(owner))
        if owner.value == pid:
            buffer = ctypes.create_unicode_buffer(128)
            user32.GetWindowTextW(hwnd, buffer, 128)
            if buffer.value == title:
                found.append(int(hwnd))
                return False
        return True

    user32.EnumWindows(callback, 0)
    return found[0] if found else 0


class TrayMenuApi:
    def __init__(self, menu: "TrayMenu"):
        self._menu = menu

    def choose(self, key):
        self._menu.choose(str(key or ""))

    def close(self):
        self._menu.hide()


class TrayMenu:
    """托盘右键弹出的自绘菜单窗口。第一次右键时创建，之后隐藏 / 显示复用。"""

    def __init__(self, app: "DesktopApp"):
        self.app = app
        self.window = None
        self.hwnd = 0
        self.ready = threading.Event()
        self.visible = False
        self._shown_once = False
        self._hidden_at = 0.0
        self._lock = threading.Lock()

    # ---- 菜单内容
    def rows(self) -> List[dict]:
        app = self.app
        attach = bool(app.services.attach_url)
        packaged = getattr(sys, "frozen", False)
        rows = [
            {"type": "item", "key": "open", "label": "打开 Ultimate", "icon": "open", "primary": True},
            {"type": "item", "key": "browser", "label": "在浏览器中打开", "icon": "browser"},
            {"type": "item", "key": "mobile", "label": "手机 / 平板访问", "icon": "mobile"},
            {"type": "sep"},
            {"type": "item", "key": "restart", "label": "重启服务", "icon": "restart", "disabled": attach},
            {"type": "item", "key": "logs", "label": "打开日志文件夹", "icon": "logs"},
        ]
        rows.append({"type": "item", "key": "settings", "label": "服务设置", "icon": "settings"})
        rows += [
            {"type": "sep"},
            {"type": "toggle", "key": "close_to_tray", "label": "关闭窗口时缩到托盘",
             "checked": bool(app.settings.get("close_to_tray", True))},
        ]
        if packaged:
            rows += [
                {"type": "toggle", "key": "autostart", "label": "开机自动启动", "checked": autostart_enabled()},
                {"type": "toggle", "key": "shortcut", "label": "桌面快捷方式", "checked": app._desktop_shortcut_exists()},
            ]
        rows += [
            {"type": "sep"},
            {"type": "item", "key": "quit", "label": "退出 Ultimate", "icon": "quit", "danger": True},
        ]
        return rows

    @staticmethod
    def height(rows: List[dict]) -> int:
        return sum(_ROW_HEIGHTS.get(row["type"], 30) for row in rows) + 8 + 2  # 上下内边距 + 边框

    def _dark(self) -> bool:
        return self.app.preferred_dark if self.app.preferred_dark is not None else system_prefers_dark()

    # ---- 窗口
    def _ensure_window(self) -> bool:
        import webview

        if self.window is not None:
            return self.ready.wait(5)
        page = TRAY_MENU_HTML.replace("__ICONS__", json.dumps(TRAY_MENU_ICONS))
        self.window = webview.create_window(
            TRAY_MENU_TITLE, html=page, js_api=TrayMenuApi(self), width=TRAY_MENU_WIDTH, height=400,
            frameless=True, easy_drag=False, resizable=False, on_top=True, hidden=True, shadow=True,
            background_color=DARK_BG if self._dark() else "#ffffff",
        )
        self.window.events.loaded += self._on_loaded
        return self.ready.wait(8)

    def prepare(self) -> None:
        with self._lock:
            try:
                self._ensure_window()
            except Exception as exc:  # noqa: BLE001
                log.warning("预建托盘菜单失败: %s", exc)

    def _on_loaded(self) -> None:
        if self.ready.is_set():
            return
        try:
            native = self.window.native
            self.hwnd = _find_own_window(TRAY_MENU_TITLE) or int(native.Handle.ToInt32())
            log.info("托盘菜单窗口已创建 hwnd=%s", self.hwnd)
            user32 = ctypes.windll.user32
            # 工具窗口：不进任务栏、不出现在 Alt+Tab
            GWL_EXSTYLE, WS_EX_TOOLWINDOW, WS_EX_APPWINDOW = -20, 0x80, 0x40000
            style = user32.GetWindowLongW(self.hwnd, GWL_EXSTYLE)
            user32.SetWindowLongW(self.hwnd, GWL_EXSTYLE, (style | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW)
            # Win11 圆角
            value = ctypes.c_int(2)  # DWMWCP_ROUND
            ctypes.windll.dwmapi.DwmSetWindowAttribute(self.hwnd, 33, ctypes.byref(value), 4)
            native.Deactivate += lambda *_args: self.hide()
        except Exception as exc:  # noqa: BLE001
            log.warning("托盘菜单窗口初始化不完整: %s", exc)
        self.ready.set()

    def popup(self) -> bool:
        """在鼠标位置弹出菜单；返回 False 时调用方退回原生菜单。"""
        # 菜单窗口还没加载好（刚启动）就先用系统菜单，不让托盘线程卡住等它
        if not self.ready.is_set() or not self.hwnd:
            if self.window is None:
                threading.Thread(target=self.prepare, name="tray-menu", daemon=True).start()
            return False
        if not self._lock.acquire(blocking=False):
            return True
        try:
            # 菜单开着时再点托盘图标：失焦先把它关了，这次点击就当作「关闭」
            if time.monotonic() - self._hidden_at < 0.3:
                return True
            try:
                rows = self.rows()
                state = {"rows": rows, "dark": self._dark()}
                self.window.evaluate_js(f"renderMenu({json.dumps(state, ensure_ascii=False)})")
                self._place(self.height(rows))
                self.visible = True
                return True
            except Exception as exc:  # noqa: BLE001
                log.warning("托盘菜单弹出失败，改用系统菜单: %s", exc)
                return False
        finally:
            self._lock.release()

    def _place(self, height: int) -> None:
        user32 = ctypes.windll.user32
        point = ctypes.wintypes.POINT()
        user32.GetCursorPos(ctypes.byref(point))

        class MONITORINFO(ctypes.Structure):
            _fields_ = [("cbSize", ctypes.c_ulong), ("rcMonitor", ctypes.wintypes.RECT),
                        ("rcWork", ctypes.wintypes.RECT), ("dwFlags", ctypes.c_ulong)]

        info = MONITORINFO()
        info.cbSize = ctypes.sizeof(MONITORINFO)
        user32.MonitorFromPoint.argtypes = [ctypes.wintypes.POINT, ctypes.wintypes.DWORD]
        user32.MonitorFromPoint.restype = ctypes.c_void_p
        user32.GetMonitorInfoW.argtypes = [ctypes.c_void_p, ctypes.POINTER(MONITORINFO)]
        monitor = user32.MonitorFromPoint(point, 2)  # MONITOR_DEFAULTTONEAREST
        user32.GetMonitorInfoW(monitor, ctypes.byref(info))
        scale = 1.0
        try:
            dpi_x, dpi_y = ctypes.c_uint(), ctypes.c_uint()
            get_dpi = ctypes.windll.shcore.GetDpiForMonitor
            get_dpi.argtypes = [ctypes.c_void_p, ctypes.c_int, ctypes.POINTER(ctypes.c_uint), ctypes.POINTER(ctypes.c_uint)]
            get_dpi(monitor, 0, ctypes.byref(dpi_x), ctypes.byref(dpi_y))
            scale = max(1.0, dpi_x.value / 96)
        except (AttributeError, OSError):
            pass
        width_px, height_px = int(TRAY_MENU_WIDTH * scale), int(height * scale)
        work = info.rcWork
        # 默认出现在鼠标左上方（任务栏在底部时），贴着工作区边缘不出屏
        x = min(max(point.x - width_px, work.left + 4), work.right - width_px - 4)
        y = point.y - height_px if point.y - height_px >= work.top else point.y
        y = min(max(y, work.top + 4), work.bottom - height_px - 4)
        # 64 位下句柄参数必须声明类型，否则 HWND_TOPMOST(-1) 按 32 位传进去，调用直接失败
        set_window_pos = user32.SetWindowPos
        set_window_pos.argtypes = [ctypes.wintypes.HWND, ctypes.wintypes.HWND, ctypes.c_int, ctypes.c_int,
                                   ctypes.c_int, ctypes.c_int, ctypes.c_uint]
        set_window_pos.restype = ctypes.wintypes.BOOL
        HWND_TOPMOST, SWP_SHOWWINDOW = ctypes.wintypes.HWND(-1), 0x0040
        if not self._shown_once:
            # 第一次要经过 pywebview 的 show()，让 WinForms 认为窗口可见；它会异步把窗口挪回初始位置和大小，
            # 所以下面反复确认位置。之后隐藏 / 显示都直接用 Win32，WinForms 不再插手。
            self._shown_once = True
            try:
                self.window.show()
            except Exception:  # noqa: BLE001
                pass
        rect = ctypes.wintypes.RECT()
        for _ in range(15):
            set_window_pos(self.hwnd, HWND_TOPMOST, x, y, width_px, height_px, SWP_SHOWWINDOW)
            time.sleep(0.03)
            user32.GetWindowRect(self.hwnd, ctypes.byref(rect))
            if (rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top) == (x, y, width_px, height_px):
                break
        user32.SetForegroundWindow(self.hwnd)

    def hide(self) -> None:
        if not self.visible or not self.hwnd:
            return
        self.visible = False
        self._hidden_at = time.monotonic()
        ctypes.windll.user32.ShowWindow(self.hwnd, 0)  # SW_HIDE

    def choose(self, key: str) -> None:
        app = self.app
        toggles = {"close_to_tray", "autostart", "shortcut"}
        if key not in toggles:
            self.hide()
        actions = {
            "open": app.show_main,
            "browser": lambda: webbrowser.open(app.services.url),
            "mobile": app.open_mobile_access,
            "restart": app.restart_services,
            "logs": lambda: os.startfile(str(logs_dir())),
            "settings": app.open_settings,
            "quit": app.quit,
            "close_to_tray": lambda: app.settings.set("close_to_tray", not app.settings.get("close_to_tray", True)),
            "autostart": lambda: app._toggle_autostart(app.tray, None),
            "shortcut": lambda: app._toggle_desktop_shortcut(app.tray, None),
        }
        action = actions.get(key)
        if action is None or (key == "restart" and app.services.attach_url):
            return
        threading.Thread(target=action, name=f"tray-{key}", daemon=True).start()

    def destroy(self) -> None:
        if self.window is not None:
            try:
                self.window.destroy()
            except Exception:  # noqa: BLE001
                pass
            self.window = None


class DesktopApp:
    def __init__(self, root: Path, mode: str, *, attach_url: str = "", start_minimized: bool = False, debug: bool = False,
                 reset_lock: bool = False):
        self.reset_lock = reset_lock
        self.root = root.resolve()
        self.mode = mode
        self.debug = debug
        self.start_minimized = start_minimized
        self.settings = Settings(state_dir() / "settings.json")
        self.services = ServiceManager(self.root, mode, attach_url=attach_url, on_event=self._on_service_event)
        self.instance = SingleInstance()
        self.window = None
        self.mobile_window = None
        self.tray = None
        self.exiting = False
        self.app_loaded = False
        self.preferred_dark: Optional[bool] = None
        self._boot_thread: Optional[threading.Thread] = None
        self._early_start: Optional[Future] = None
        self.hwnd = 0
        self.mini_window = None
        self._mini_locked = False  # 锁屏时藏起来的，解锁后要放回来
        self._activity_thread: Optional[threading.Thread] = None
        self.tray_menu = TrayMenu(self)
        self.service_settings = ServiceSettings(self)

    # ---- 窗口
    def _initial_geometry(self) -> dict:
        saved = self.settings.get("window") or {}
        geometry = {"width": 1360, "height": 880, "x": None, "y": None, "maximized": False}
        try:
            width, height = int(saved.get("width", 0)), int(saved.get("height", 0))
            if width >= 900 and height >= 600:
                geometry.update(width=width, height=height)
            x, y = saved.get("x"), saved.get("y")
            if x is not None and y is not None and self._on_screen(int(x), int(y)):
                geometry.update(x=int(x), y=int(y))
            geometry["maximized"] = bool(saved.get("maximized"))
        except (TypeError, ValueError):
            pass
        return geometry

    @staticmethod
    def _on_screen(x: int, y: int) -> bool:
        user32 = ctypes.windll.user32
        left, top = user32.GetSystemMetrics(76), user32.GetSystemMetrics(77)  # 虚拟屏幕
        width, height = user32.GetSystemMetrics(78), user32.GetSystemMetrics(79)
        return left - 50 <= x <= left + width - 200 and top - 10 <= y <= top + height - 120

    def _remember_geometry(self) -> None:
        window = self.window
        if window is None or getattr(window.native, "is_fullscreen", False):
            return  # 全屏时的尺寸不记，保留进入全屏前的位置
        try:
            native = window.native
            maximized = str(native.WindowState) == "Maximized"
            bounds = native.RestoreBounds if maximized else native.Bounds
            scale = max(1.0, ctypes.windll.user32.GetDpiForWindow(native.Handle.ToInt32()) / 96)
            self.settings.set("window", {
                "x": int(bounds.X), "y": int(bounds.Y),
                "width": int(bounds.Width / scale), "height": int(bounds.Height / scale),
                "maximized": maximized,
            })
        except Exception as exc:  # 窗口已销毁等
            log.debug("记录窗口位置失败: %s", exc)

    def show_main(self) -> None:
        if self.window is None or self.exiting:
            return
        try:
            self.window.show()
            if str(self.window.native.WindowState) == "Minimized":
                self.window.restore()
            hwnd = self.window.native.Handle.ToInt32()
            ctypes.windll.user32.SetForegroundWindow(hwnd)
        except Exception as exc:
            log.debug("显示窗口失败: %s", exc)

    # ---- 自绘标题栏：网页画的最小化 / 最大化 / 关闭按钮
    custom_titlebar = False
    backdrop = False  # 窗口背景是否用了系统材质（网页背景可以半透明）

    def window_maximized(self) -> bool:
        try:
            return str(self.window.native.WindowState) == "Maximized"
        except Exception:  # noqa: BLE001
            return False

    def _push_window_state(self) -> None:
        if self.window is None or not self.app_loaded:
            return
        state = json.dumps({"maximized": self.window_maximized()})
        try:
            self.window.evaluate_js(f"window.dispatchEvent(new CustomEvent('ultimate:window', {{ detail: {state} }}))")
        except Exception as exc:  # noqa: BLE001
            log.debug("同步窗口状态失败: %s", exc)

    def window_command(self, command: str) -> None:
        window = self.window
        if window is None:
            return
        if command == "minimize":
            window.minimize()
        elif command == "toggle_maximize":
            if self.window_maximized():
                window.restore()
            else:
                window.maximize()
        elif command == "close":
            # 和点系统关闭按钮一样：按设置缩到托盘或退出
            if self._on_closing():
                window.destroy()

    def _on_closing(self):
        if self.exiting:
            return True
        self._remember_geometry()
        if not self.settings.get("close_to_tray", True) or self.tray is None:
            threading.Thread(target=self.quit, daemon=True).start()
            return False
        self.window.hide()
        self._notify_away("tray")
        if not self.settings.get("tray_hint_shown"):
            self.settings.set("tray_hint_shown", True)
            self._notify("Ultimate 仍在后台运行", "手机和平板可以继续访问。要彻底退出，请右键托盘图标选择「退出」。")
        return False

    def _notify_away(self, how: str) -> None:
        """告诉网页窗口收起来了（tray / minimize），设了锁屏码的由它决定锁不锁。"""
        if self.window is None or not self.app_loaded:
            return

        def push() -> None:
            try:
                self.window.evaluate_js(f"window.dispatchEvent(new CustomEvent('ulw-desktop-away', {{ detail: {json.dumps(how)} }}))")
            except Exception as exc:  # noqa: BLE001
                log.debug("通知窗口收起失败: %s", exc)

        # 在关闭事件里直接执行会和界面线程互相等
        threading.Thread(target=push, name="window-away", daemon=True).start()

    # ---- 启动流程
    def _splash(self) -> str:
        return SPLASH_HTML.format(css=BASE_CSS, icon=_icon_data_uri(self.root))

    def _set_status(self, text: str) -> None:
        if self.window is not None and not self.app_loaded:
            self.window.evaluate_js(f"window.setStatus && setStatus({json.dumps(text)})")

    def _set_error(self, text: str) -> None:
        if self.window is not None:
            self.window.evaluate_js(f"window.setError && setError({json.dumps(text)})")

    def boot(self) -> None:
        if self._boot_thread and self._boot_thread.is_alive():
            return
        self._boot_thread = threading.Thread(target=self._boot, name="boot", daemon=True)
        self._boot_thread.start()

    def _boot(self) -> None:
        try:
            self._set_status("正在启动服务…")
            # 第一次启动时，建窗口的同时服务已经在启动了（见 run），这里等它；之后的重试、重启就地启动
            early, self._early_start = self._early_start, None
            if early is not None:
                early.result()
            else:
                self.services.ensure_started()
            self._set_status("正在加载资料库…")
            if not self.services.wait_ready(lambda: self.exiting):
                if not self.exiting:
                    self._set_error("服务没有在预期时间内就绪。可能是端口被占用，或数据目录不可用。")
                return
        except Exception as exc:
            log.exception("启动服务失败")
            self._set_error(f"启动服务失败：{exc}")
            return
        self.app_loaded = True
        log.info("服务就绪，加载 %s", self.services.app_url)
        self.window.load_url(self.services.app_url)
        try:
            self.hwnd = _find_own_window(self.window.title) or int(self.window.native.Handle.ToInt32())
        except Exception:  # noqa: BLE001
            self.hwnd = 0
        # 托盘菜单窗口提前建好：WebView 第一次加载要几秒，等到右键时再建会来不及
        threading.Thread(target=self.tray_menu.prepare, name="tray-menu", daemon=True).start()
        if self.services.desktop_token and not (self._activity_thread and self._activity_thread.is_alive()):
            self._activity_thread = threading.Thread(target=self._watch_activity, name="activity", daemon=True)
            self._activity_thread.start()

    # ---- 后台任务：任务栏进度 + 完成通知
    ACTIVITY_INTERVAL = 3.0
    _KIND_LABEL = {"comic_import": "漫画导入", "video_import": "视频导入", "download": "下载", "video_processing": "视频处理"}

    def _fetch_activity(self) -> Optional[List[dict]]:
        url = self.services.app_url.rstrip("/") + "/api/v1/desktop/activity"
        request = urllib.request.Request(url, headers={"X-Ultimate-Desktop-Token": self.services.desktop_token})
        context = ssl._create_unverified_context() if url.startswith("https") else None
        try:
            with urllib.request.urlopen(request, timeout=5, context=context) as resp:
                payload = json.loads(resp.read().decode("utf-8"))
        except (OSError, ValueError):
            return None
        tasks = ((payload or {}).get("data") or {}).get("tasks")
        return tasks if isinstance(tasks, list) else None

    def _watch_activity(self) -> None:
        try:
            taskbar: Optional[TaskbarProgress] = TaskbarProgress()
        except OSError as exc:
            log.warning("任务栏进度不可用: %s", exc)
            taskbar = None
        previous: Dict[str, dict] = {}
        first = True
        while not self.exiting:
            tasks = self._fetch_activity()
            if tasks is not None:
                current = {str(task.get("id")): task for task in tasks if isinstance(task, dict)}
                if not first:
                    self._announce_changes(previous, current)
                previous = {key: task for key, task in current.items() if task.get("running")}
                first = False
                if taskbar is not None and self.hwnd:
                    self._update_taskbar(taskbar, list(previous.values()))
            time.sleep(self.ACTIVITY_INTERVAL)
        if taskbar is not None and self.hwnd:
            try:
                taskbar.set(self.hwnd, TaskbarProgress.NOPROGRESS)
            except OSError:
                pass

    def _update_taskbar(self, taskbar: TaskbarProgress, running: List[dict]) -> None:
        hwnd = self.hwnd
        if not hwnd:
            return
        try:
            if not running:
                taskbar.set(hwnd, TaskbarProgress.NOPROGRESS)
                return
            measured = [float(task["progress"]) for task in running if isinstance(task.get("progress"), (int, float))]
            if measured and len(measured) == len(running):
                taskbar.set(hwnd, TaskbarProgress.NORMAL, sum(measured) / len(measured))
            else:
                taskbar.set(hwnd, TaskbarProgress.INDETERMINATE)
        except OSError as exc:
            log.debug("更新任务栏进度失败: %s", exc)

    def _announce_changes(self, previous: Dict[str, dict], current: Dict[str, dict]) -> None:
        """上一轮还在跑、这一轮结束了的任务弹通知；窗口在前台时不打扰（网页里本来就看得到）。"""
        if self.hwnd and ctypes.windll.user32.GetForegroundWindow() == self.hwnd:
            return
        for key, before in previous.items():
            after = current.get(key)
            label = self._KIND_LABEL.get(str(before.get("kind")), "任务")
            title = str(before.get("title") or "")[:60]
            if after is None:
                if before.get("kind") == "video_processing":
                    self._notify("新导入的视频处理完了", "封面、信息和进度条预览图都已经准备好。")
                continue
            if after.get("running"):
                continue
            if after.get("ok"):
                self._notify(f"{label}完成", title)
            elif after.get("failed"):
                message = str(after.get("message") or "")[:80]
                self._notify(f"{label}失败", f"{title}\n{message}".strip())

    # ---- 从资源管理器拖进窗口：把真实路径转给网页（导入页用来填路径）
    def _on_page_loaded(self) -> None:
        if not self.app_loaded or self.window is None:
            return
        if self.reset_lock:
            # 忘了锁屏码：带 --reset-lock 启动，清掉再重新加载
            self.reset_lock = False
            log.info("清除锁屏码")
            self.window.evaluate_js(
                "['ulw.lock','ulw.lock.fail'].forEach(function (key) { localStorage.removeItem(key) }); location.reload()"
            )
            return
        try:
            from webview.dom import DOMEventHandler

            document = self.window.dom.document
            # dragover 必须阻止默认行为，drop 才会触发；debounce 避免拖动过程中频繁回调 Python
            document.events.dragover += DOMEventHandler(lambda _event: None, prevent_default=True, debounce=1000)
            # 同时挡住「把文件拖进来就直接在窗口里打开」的默认行为
            document.events.drop += DOMEventHandler(self._on_drop, prevent_default=True)
        except Exception as exc:  # noqa: BLE001
            log.warning("注册拖放失败: %s", exc)

    def _on_drop(self, event) -> None:
        files = ((event or {}).get("dataTransfer") or {}).get("files") or []
        paths = [str(item.get("pywebviewFullPath")) for item in files if isinstance(item, dict) and item.get("pywebviewFullPath")]
        if not paths or self.window is None:
            return
        payload = json.dumps(paths, ensure_ascii=False)
        self.window.evaluate_js(f"window.dispatchEvent(new CustomEvent('ulw-desktop-drop', {{ detail: {payload} }}))")

    def _on_service_event(self, kind: str, title: str) -> None:
        if kind == "restarting":
            self._notify("服务已自动重启", f"{title}意外退出，已经重新启动。")
        elif kind == "crashed":
            self._notify("服务反复退出", f"{title}短时间内多次退出，已停止自动重启。可在托盘菜单里「重启服务」或查看日志。")

    def _notify(self, title: str, message: str) -> None:
        if self.tray is not None:
            try:
                self.tray.notify(message, title)
            except Exception:
                pass

    # ---- 托盘
    def _build_tray(self):
        import pystray
        from PIL import Image

        icon_path = wl._brand_image_path(self.root)
        image = Image.open(icon_path).convert("RGBA") if icon_path else Image.new("RGBA", (64, 64), (91, 87, 230, 255))
        item = pystray.MenuItem
        packaged = getattr(sys, "frozen", False)
        menu = pystray.Menu(
            item("打开 Ultimate", lambda: self.show_main(), default=True),
            item("在浏览器中打开", lambda: webbrowser.open(self.services.url)),
            item("手机 / 平板访问…", lambda: self.open_mobile_access()),
            pystray.Menu.SEPARATOR,
            item("重启服务", lambda: threading.Thread(target=self.restart_services, daemon=True).start(),
                 enabled=lambda _: not self.services.attach_url),
            item("打开日志文件夹", lambda: os.startfile(str(logs_dir()))),
            item("服务设置…", lambda: self.open_settings()),
            pystray.Menu.SEPARATOR,
            item("关闭窗口时缩到托盘", self._toggle_close_to_tray,
                 checked=lambda _: bool(self.settings.get("close_to_tray", True))),
            item("开机自动启动", self._toggle_autostart, checked=lambda _: autostart_enabled(), visible=packaged),
            item("桌面快捷方式", self._toggle_desktop_shortcut, checked=lambda _: self._desktop_shortcut_exists(),
                 visible=packaged),
            pystray.Menu.SEPARATOR,
            item("退出", lambda: threading.Thread(target=self.quit, daemon=True).start()),
        )
        app = self

        class TrayIcon(pystray.Icon):
            """右键弹自绘菜单；自绘菜单出问题时退回上面的系统菜单。"""

            def _on_notify(self, wparam, lparam):
                if lparam == 0x0205 and app.tray_menu.popup():  # WM_RBUTTONUP
                    return
                return super()._on_notify(wparam, lparam)

        return TrayIcon("UltimateWeb", image, APP_NAME, menu)

    def _toggle_close_to_tray(self, icon, _item) -> None:
        self.settings.set("close_to_tray", not self.settings.get("close_to_tray", True))
        icon.update_menu()

    def _toggle_autostart(self, icon, _item) -> None:
        try:
            set_autostart(self.root, not autostart_enabled())
        except OSError as exc:
            self._notify("设置开机启动失败", str(exc))
        icon.update_menu()

    def _desktop_shortcut_exists(self) -> bool:
        link = desktop_shortcut_path()
        return bool(link and link.exists())

    def _toggle_desktop_shortcut(self, icon, _item) -> None:
        link = desktop_shortcut_path()
        if link is None:
            return
        if link.exists():
            try:
                link.unlink()
            except OSError as exc:
                self._notify("删除快捷方式失败", str(exc))
        elif not create_shortcut(link):
            self._notify("创建快捷方式失败", "详情见日志文件夹里的 desktop.log。")
        icon.update_menu()

    def _init_shortcuts(self) -> None:
        """打包版第一次运行时放一个桌面快捷方式和开始菜单项；之后用户删了就不再自动加。"""
        if self.mode != "packaged" or self.services.attach_url or not getattr(sys, "frozen", False):
            return
        if self.settings.get("shortcuts_initialized"):
            return
        created = []
        for link in (desktop_shortcut_path(), start_menu_shortcut_path()):
            if link and (link.exists() or create_shortcut(link)):
                created.append(link)
        self.settings.set("shortcuts_initialized", True)
        if created and self.tray is not None:
            try:
                self.tray.update_menu()
            except Exception:
                pass

    # ---- 动作
    def restart_services(self) -> None:
        self.app_loaded = False
        self.window.load_html(self._splash())
        self.show_main()
        time.sleep(0.3)
        self._set_status("正在重启服务…")
        self.services.restart()
        self.boot()

    def retry(self) -> None:
        if self.window is not None:
            self.window.evaluate_js("window.clearError && clearError()")
        if self.services.owned:
            self.services.restart()
        self.boot()

    def set_fullscreen(self, on: bool, mini: bool = False) -> None:
        """网页进入 / 退出全屏（视频、阅读器）时，让窗口本身跟着全屏：盖住标题栏和任务栏。

        pywebview 不处理 WebView2 的网页全屏，网页全屏只会铺满窗口内容区。"""
        window = self.mini_window if mini else self.window
        if window is None:
            return
        try:
            native = window.native
            if bool(getattr(native, "is_fullscreen", False)) == bool(on):
                return
            if on:
                self._fullscreen_restore = {mini: str(native.WindowState) == "Maximized"}
                window.toggle_fullscreen()
            else:
                window.toggle_fullscreen()
                # pywebview 退出全屏总是回到普通窗口；原来是最大化的要还原成最大化
                if (getattr(self, "_fullscreen_restore", None) or {}).get(mini):
                    window.maximize()
        except Exception as exc:  # noqa: BLE001 - 窗口已关闭等
            log.debug("切换全屏失败: %s", exc)

    def open_mini_player(self, path: str, title: str = "") -> bool:
        """置顶小窗：单独的置顶窗口播放当前视频，主窗口可以继续浏览。path 是站内的 /mini-player?... 地址。"""
        import webview

        if not str(path or "").startswith("/mini-player") or not self.app_loaded:
            return False
        self._mini_locked = False
        url = self.services.app_url.rstrip("/") + path
        caption = f"{title} - 小窗" if title else "Ultimate 小窗"
        if self.mini_window is not None:
            try:
                self.mini_window.load_url(url)
                self.mini_window.set_title(caption)
                self.mini_window.show()
                self.mini_window.restore()
                return True
            except Exception:  # noqa: BLE001 - 窗口已经关掉了
                self.mini_window = None
        geometry = self.settings.get("mini_window") or {}
        width = int(geometry.get("width") or 560)
        height = int(geometry.get("height") or 340)
        window = webview.create_window(
            caption, url=url, width=width, height=height, min_size=(320, 200),
            on_top=True, background_color="#000000", js_api=self.api,
        )

        def on_closing():
            try:
                native = window.native
                scale = max(1.0, ctypes.windll.user32.GetDpiForWindow(native.Handle.ToInt32()) / 96)
                self.settings.set("mini_window", {
                    "width": int(native.Bounds.Width / scale), "height": int(native.Bounds.Height / scale),
                })
            except Exception:  # noqa: BLE001
                pass

        def on_closed():
            self.mini_window = None
            # 主窗口里的播放器按小窗最后的进度接着放
            if self.window is not None:
                try:
                    self.window.evaluate_js("window.dispatchEvent(new CustomEvent('ulw-mini-player-closed'))")
                except Exception:  # noqa: BLE001
                    pass

        window.events.closing += on_closing
        window.events.closed += on_closed
        self.mini_window = window
        return True

    def lock_mini_player(self, force: bool) -> None:
        """主窗口锁上了：小窗暂停并藏起来。自动锁的（force 为假）不打断正在放的，和手机上的小窗一样。"""
        window = self.mini_window
        if window is None:
            return
        try:
            playing = window.evaluate_js(
                "Array.from(document.querySelectorAll('video')).some((v) => !v.paused && !v.ended)")
            if playing and not force:
                return
            window.evaluate_js("document.querySelectorAll('video').forEach((v) => v.pause())")
            window.hide()
            self._mini_locked = True
        except Exception as exc:  # noqa: BLE001 - 窗口刚好关了
            log.debug("收起小窗失败: %s", exc)

    def unlock_mini_player(self) -> None:
        window, locked = self.mini_window, self._mini_locked
        self._mini_locked = False
        if window is None or not locked:
            return
        try:
            window.show()
        except Exception as exc:  # noqa: BLE001
            log.debug("放回小窗失败: %s", exc)

    def open_mobile_access(self) -> None:
        import webview

        content = build_mobile_html(self.services.lan_info(), self.settings.get("mobile_extra_addresses") or [])
        if self.mobile_window is not None:
            try:
                self.mobile_window.load_html(content)
                self.mobile_window.show()
                self.mobile_window.restore()
                return
            except Exception:
                self.mobile_window = None
        window = webview.create_window(
            "手机 / 平板访问", html=content, js_api=self.api, width=560, height=600, resizable=False,
            background_color=DARK_BG if system_prefers_dark() else LIGHT_BG, text_select=True,
        )

        def on_closed():
            self.mobile_window = None

        window.events.closed += on_closed
        self.mobile_window = window

    # ---- 设置（原控制中心的服务配置）
    def open_settings(self) -> None:
        """服务设置在网页「管理 → 服务设置」里：显示主窗口并跳过去。"""
        self.show_main()
        if self.window is None or not self.app_loaded:
            return
        try:
            self.window.evaluate_js(
                "window.dispatchEvent(new CustomEvent('ulw-desktop-navigate', { detail: '/service-settings' }))"
            )
        except Exception:  # noqa: BLE001
            pass

    def open_logs_folder(self) -> None:
        os.startfile(str(logs_dir()))

    def stop_services_for_settings(self) -> None:
        """迁移数据前停掉服务（文件不能被后端占着）。"""
        self.app_loaded = False
        if self.window is not None:
            try:
                self.window.load_html(self._splash())
            except Exception:  # noqa: BLE001
                pass
        self._set_status("正在迁移数据，服务已暂停…")
        self.services.owned = True
        self.services.stop()

    def reload_services(self) -> None:
        """按新的 server_config.json 换一套服务：端口、协议、直连方式都可能变了，所以重新规划。"""
        if self.services.attach_url:
            return
        self.app_loaded = False
        if self.window is not None:
            self.window.load_html(self._splash())
        self.show_main()
        time.sleep(0.3)
        self._set_status("正在按新设置重启服务…")
        self.services.owned = True
        self.services.stop()
        self.services = ServiceManager(self.root, self.mode, on_event=self._on_service_event)
        self.boot()

    def quit(self) -> None:
        if self.exiting and self.window is None:
            return
        self.exiting = True
        self._remember_geometry()
        if self.window is not None:
            try:
                self.window.hide()
            except Exception:
                pass
        self.services.stop()
        self._shutdown_ui()

    def _shutdown_ui(self) -> None:
        self.instance.close()
        self.tray_menu.destroy()
        if self.tray is not None:
            try:
                self.tray.stop()
            except Exception:
                pass
        for window in (self.mini_window, self.mobile_window, self.window):
            if window is not None:
                try:
                    window.destroy()
                except Exception:
                    pass
        self.window = None

    def dwm_dark(self) -> bool:
        """窗口本身（边框、系统材质）用不用深色。

        开着系统材质时一律用浅色：Windows 的深色亚克力 / 云母会把桌面压成近乎纯黑，网页再怎么调透明都看不出来。
        深色主题由网页在浅色材质上叠一层半透明的深色底完成，透出的壁纸颜色还在（和 WWPlayer 一样的做法）。"""
        if self.backdrop and self.settings.get("backdrop", "acrylic") != "none":
            return False
        return bool(self.preferred_dark)

    def set_theme(self, theme: str) -> None:
        self.preferred_dark = str(theme or "").lower() == "dark"
        if self.window is not None:
            try:
                apply_titlebar_theme(self.window.native.Handle.ToInt32(), self.dwm_dark())
            except Exception:
                pass

    # ---- 运行
    def run(self) -> int:
        import webview

        if not self.instance.acquire():
            if self.instance.notify_existing():
                return 0
            log.warning("检测到已有实例但无法联系，继续启动")

        try:
            ctypes.windll.shell32.SetCurrentProcessExplicitAppUserModelID(APP_USER_MODEL_ID)
        except (AttributeError, OSError):
            pass

        # 建窗口要一秒左右，服务启动也要几秒，两边同时进行
        starter = ThreadPoolExecutor(max_workers=1, thread_name_prefix="service-start")
        self._early_start = starting = starter.submit(self.services.ensure_started)
        starter.shutdown(wait=False)
        try:
            return self._run_window(webview)
        except BaseException:
            # 窗口没建起来（比如没装 WebView2）：别把服务留在后台
            starting.exception()
            self.services.stop()
            raise

    def _run_window(self, webview) -> int:
        install_webview_patches(self)
        webview.settings["OPEN_EXTERNAL_LINKS_IN_BROWSER"] = True
        webview.settings["ALLOW_DOWNLOADS"] = True
        # 本机前端用的是自己生成的 HTTPS 证书；外部链接都交给系统浏览器，窗口里只会加载本机地址
        webview.settings["IGNORE_SSL_ERRORS"] = True

        self.api = DesktopApi(self)
        geometry = self._initial_geometry()
        self.window = webview.create_window(
            APP_NAME,
            html=self._splash(),
            js_api=self.api,
            width=geometry["width"],
            height=geometry["height"],
            x=geometry["x"],
            y=geometry["y"],
            min_size=(900, 600),
            maximized=geometry["maximized"],
            hidden=self.start_minimized,
            background_color=DARK_BG if system_prefers_dark() else LIGHT_BG,
            text_select=True,
            zoomable=True,
        )
        self.window.events.closing += self._on_closing
        self.window.events.loaded += self._on_page_loaded
        self.window.events.maximized += lambda *_: self._push_window_state()
        self.window.events.restored += lambda *_: self._push_window_state()
        self.window.events.minimized += lambda *_: self._notify_away("minimize")

        self.tray = self._build_tray()
        threading.Thread(target=self.tray.run, name="tray", daemon=True).start()
        self.instance.listen(self.show_main)
        threading.Thread(target=self._init_shortcuts, name="shortcuts", daemon=True).start()

        storage = state_dir() / "webview2"
        icon = wl._launcher_icon_path(self.root)
        # WebView2 默认不接管键盘媒体键 / 系统媒体控制（Win11 音量弹窗里的播放暂停）；
        # 环境变量会覆盖 pywebview 自己设的参数，所以把它那条也带上
        os.environ.setdefault(
            "WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS",
            "--disable-features=ElasticOverscroll --enable-features=HardwareMediaKeyHandling",
        )
        webview.start(
            self.boot,
            private_mode=False,  # 保留登录状态、筛选、阅读设置等本地存储
            storage_path=str(storage),
            debug=self.debug,
            icon=str(icon) if icon else None,
        )
        # 窗口关闭（含异常关闭）后兜底停服务
        if not self.exiting:
            self.exiting = True
            self.services.stop()
        self.instance.close()
        return 0


class DesktopApi:
    """暴露给网页的接口（window.pywebview.api.*）。只放无副作用或只影响本窗口的操作。"""

    def __init__(self, app: DesktopApp):
        self._app = app

    def retry(self):
        self._app.retry()

    def open_logs(self):
        os.startfile(str(logs_dir()))

    def set_theme(self, theme):
        self._app.set_theme(theme)

    def open_mobile_access(self):
        self._app.open_mobile_access()

    def open_in_browser(self):
        webbrowser.open(self._app.services.url)

    def copy_text(self, text):
        return copy_to_clipboard(str(text or ""))

    def set_mobile_extra_addresses(self, text):
        """「手机 / 平板访问」里填的外网 / 组网地址，放进二维码给 App 当备用地址。"""
        info = self._app.services.lan_info()
        addresses = []
        for line in str(text or "").replace(",", "\n").splitlines():
            url = normalize_extra_address(line, info["protocol"], info["port"])
            if url and url not in addresses:
                addresses.append(url)
        self._app.settings.set("mobile_extra_addresses", addresses[:5])
        self._app.open_mobile_access()
        return addresses

    def info(self):
        return {"desktop": True, "version": os.environ.get("ULTIMATE_APP_VERSION", "")}

    # ---- 本机能力：服务和窗口在同一台电脑上，网页里拿到的路径都是这台电脑的路径
    def capabilities(self):
        player = self._app.settings.get("external_player") or ""
        return {
            # 有口令才能向后端查本地文件路径（服务是控制中心启动的就没有）
            "local_files": bool(self._app.services.desktop_token),
            "token": self._app.services.desktop_token,
            "external_player": Path(player).stem if player else "",
            "pick_folder": True,
            "magnet": True,
            # 主窗口去掉了系统标题栏，由网页画标题栏和窗口按钮
            "custom_titlebar": bool(self._app.custom_titlebar),
            # 窗口背景是系统的亚克力材质：网页把底色换成半透明
            "backdrop": bool(self._app.backdrop),
            "backdrop_kind": str(self._app.settings.get("backdrop", "acrylic")),
            # Windows 设置里的强调色色板（浅3…深3），网页的「跟随系统」强调色用它
            "accent_palette": desktop_titlebar.system_accent_palette(),
        }

    def window_command(self, command):
        self._app.window_command(str(command or ""))

    def window_state(self):
        return {"maximized": self._app.window_maximized()}

    def set_backdrop(self, kind):
        """网页设置里换窗口材质：acrylic / mica / none。记到桌面设置里，下次启动沿用。"""
        kind = str(kind or "")
        if kind not in desktop_titlebar.BACKDROP_TYPES:
            return {"ok": False}
        self._app.settings.set("backdrop", kind)
        window = self._app.window
        if not self._app.backdrop or window is None:
            return {"ok": False}
        hwnd = window.native.Handle.ToInt32()
        ok = bool(desktop_titlebar.apply_backdrop(hwnd, kind))
        # 「不透明」时窗口边框跟随网页主题；有材质时固定浅色材质
        apply_titlebar_theme(hwnd, self._app.dwm_dark())
        return {"ok": ok}

    # ---- 服务设置（网页「管理 → 服务设置」）
    def service_settings_state(self):
        return self._app.service_settings.state()

    def service_settings_save(self, form, restart=False):
        return self._app.service_settings.save(form or {}, bool(restart))

    def service_settings_pick(self, kind="folder", current=""):
        return self._app.service_settings.pick(folder=kind != "file", current=str(current or ""))

    def open_config_folder(self):
        self._app.service_settings.open_config_folder()

    def open_mini_player(self, path, title=""):
        return self._app.open_mini_player(str(path or ""), str(title or ""))

    def lock_mini_player(self, force=False):
        self._app.lock_mini_player(bool(force))

    def unlock_mini_player(self):
        self._app.unlock_mini_player()

    def set_fullscreen(self, on, mini=False):
        self._app.set_fullscreen(bool(on), bool(mini))

    def pick_folder(self, title=""):
        import webview

        window = self._app.window
        if window is None:
            return ""
        result = window.create_file_dialog(webview.FileDialog.FOLDER)
        if not result:
            return ""
        return str(result[0] if isinstance(result, (list, tuple)) else result)

    def open_local(self, path, action="open"):
        """action: play（外部播放器播放）/ reveal（在资源管理器中选中）。"""
        target = Path(str(path or "")).expanduser()
        if not str(path or "").strip() or not target.exists():
            return {"ok": False, "message": "文件不存在"}
        try:
            if action == "reveal":
                reveal_in_explorer(target)
            elif action == "play":
                if not target.is_file() or target.suffix.lower() not in VIDEO_EXTENSIONS:
                    return {"ok": False, "message": "不是视频文件"}
                player = self._app.settings.get("external_player") or ""
                if player and Path(player).is_file():
                    subprocess.Popen([player, str(target)], close_fds=True)
                else:
                    os.startfile(str(target))  # 系统默认的播放器
            else:
                return {"ok": False, "message": "不支持的操作"}
        except OSError as exc:
            log.warning("打开本地文件失败 %s: %s", target, exc)
            return {"ok": False, "message": str(exc)}
        return {"ok": True}

    def choose_external_player(self):
        import webview

        window = self._app.window
        if window is None:
            return None
        result = window.create_file_dialog(
            webview.FileDialog.OPEN, file_types=("播放器程序 (*.exe)", "所有文件 (*.*)"),
        )
        if not result:
            return None
        path = str(result[0] if isinstance(result, (list, tuple)) else result)
        if not path.lower().endswith(".exe"):
            return None
        self._app.settings.set("external_player", path)
        return Path(path).stem

    def reset_external_player(self):
        self._app.settings.set("external_player", "")
        return True

    def rtx_super_resolution(self):
        return rtx_super_resolution_on()

    def open_nvidia_app(self):
        """RTX 视频超分 / HDR 的开关在 NVIDIA App 里。"""
        app = find_nvidia_app()
        if app is None:
            return {"ok": False, "message": "没找到 NVIDIA App，请先到 NVIDIA 官网安装"}
        try:
            os.startfile(str(app))
        except OSError as exc:
            log.warning("打开 NVIDIA App 失败: %s", exc)
            return {"ok": False, "message": f"打开失败：{exc}"}
        return {"ok": True}

    def open_display_settings(self):
        try:
            os.startfile("ms-settings:display")
        except OSError as exc:
            return {"ok": False, "message": f"打开失败：{exc}"}
        return {"ok": True}

    def open_magnet(self, uri):
        """磁力链接交给本机下载工具：优先系统里关联了 magnet: 的程序，没有关联时直接找已安装的 qBittorrent。"""
        text = str(uri or "").strip()
        if not text.lower().startswith("magnet:?"):
            return {"ok": False, "message": "不是磁力链接"}
        try:
            if magnet_handler_registered():
                os.startfile(text)
                return {"ok": True}
            client = find_torrent_client()
            if client:
                subprocess.Popen([str(client), text], close_fds=True)
                return {"ok": True}
        except OSError as exc:
            log.warning("打开磁力链接失败: %s", exc)
            return {"ok": False, "message": f"打开失败：{exc}"}
        return {"ok": False, "message": "没找到能打开磁力链接的下载工具（可在 qBittorrent 设置里勾选「关联磁力链接」）"}


def install_webview_patches(app: DesktopApp) -> None:
    """调整 pywebview 默认的 WebView2 设置：开放快捷键和精简后的右键菜单，标题栏跟随网页主题。"""
    from webview.platforms import edgechromium, winforms

    original_ready = edgechromium.EdgeChrome.on_webview_ready

    def on_context_menu(_sender, args):
        try:
            items = args.MenuItems
            for index in reversed(range(items.Count)):
                if items[index].Name not in CONTEXT_MENU_ALLOWED:
                    items.RemoveAt(index)
            # 去掉多余的分隔线
            for index in reversed(range(items.Count)):
                is_sep = str(items[index].Kind) == "Separator"
                if is_sep and (index == 0 or index == items.Count - 1 or str(items[index - 1].Kind) == "Separator"):
                    items.RemoveAt(index)
            if items.Count == 0:
                args.Handled = True
        except Exception as exc:
            log.debug("过滤右键菜单失败: %s", exc)

    def on_webview_ready(self, sender, args):
        original_ready(self, sender, args)
        if not args.IsSuccess:
            return
        try:
            core = sender.CoreWebView2
            core.Settings.AreBrowserAcceleratorKeysEnabled = True  # F5 刷新、Ctrl+F 查找、Ctrl+滚轮缩放
            core.Settings.AreDefaultContextMenusEnabled = True
            core.ContextMenuRequested += on_context_menu
        except Exception as exc:
            log.warning("调整 WebView2 设置失败: %s", exc)
        _setup_custom_titlebar(sender)

    def _setup_custom_titlebar(control):
        """只给主窗口：网页里 app-region: drag 的地方当标题栏用，再去掉系统标题栏。"""
        try:
            # FindForm() 拿到的是 .NET 的 Form，没有 pywebview 挂上去的属性，按窗口句柄认主窗口
            form = control.FindForm()
            main_form = getattr(app.window, "native", None) if app.window is not None else None
            if form is None or main_form is None:
                return
            hwnd = int(form.Handle.ToInt64())
            if hwnd != int(main_form.Handle.ToInt64()):
                return
            control.CoreWebView2.Settings.IsNonClientRegionSupportEnabled = True
            app.custom_titlebar = desktop_titlebar.install(hwnd)
            log.info("自绘标题栏 %s", "已启用" if app.custom_titlebar else "未启用（用系统标题栏）")
            if app.custom_titlebar:
                _setup_backdrop(control, form, hwnd)
        except Exception as exc:  # noqa: BLE001  旧版 WebView2 运行时没有这个设置
            app.custom_titlebar = False
            log.warning("自绘标题栏不可用，用系统标题栏: %s", exc)

    def _setup_backdrop(control, form, hwnd):
        """窗口背景用 Windows 11 的亚克力材质：网页背景透明的地方透出桌面（模糊 + 主题色调）。"""
        try:
            from System.Drawing import Color

            if not desktop_titlebar.apply_backdrop(hwnd, app.settings.get("backdrop", "acrylic")):
                return
            form.BackColor = Color.Black  # 扩展进客户区的边框里，黑色像素由系统材质填充
            control.DefaultBackgroundColor = Color.Transparent
            app.backdrop = True
            apply_titlebar_theme(hwnd, app.dwm_dark())
            log.info("窗口材质：%s", app.settings.get("backdrop", "acrylic"))
        except Exception as exc:  # noqa: BLE001
            app.backdrop = False
            log.warning("窗口材质不可用: %s", exc)

    edgechromium.EdgeChrome.on_webview_ready = on_webview_ready

    form_class = winforms.BrowserView.BrowserForm
    original_theme = form_class.update_title_bar_theme

    def update_title_bar_theme(self):
        if app.preferred_dark is None and not app.backdrop:
            return original_theme(self)
        apply_titlebar_theme(self.Handle.ToInt32(), app.dwm_dark())

    try:
        form_class.update_title_bar_theme = update_title_bar_theme
    except (AttributeError, TypeError) as exc:
        log.warning("无法接管标题栏主题: %s", exc)


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Ultimate desktop app")
    if getattr(sys, "frozen", False):
        # Ultimate.exe 放在包根目录（旁边有 bin/）；兼容老位置 bin/ 里
        exe_dir = Path(sys.executable).resolve().parent
        default_root = exe_dir if (exe_dir / "bin").is_dir() else exe_dir.parent
    else:
        default_root = Path(__file__).resolve().parents[1]
    parser.add_argument("--root", default=str(default_root), help="Package or project root")
    parser.add_argument("--mode", choices=("dev", "packaged"), default="packaged" if getattr(sys, "frozen", False) else "dev")
    parser.add_argument("--url", default="", help="Attach to an already running frontend URL instead of starting services")
    parser.add_argument("--minimized", action="store_true", help="Start in the tray without showing the window")
    parser.add_argument("--reset-lock", action="store_true", help="Remove the lock screen code of the desktop window")
    parser.add_argument("--debug", action="store_true")
    return parser.parse_args()


def enable_dpi_awareness() -> None:
    """托盘线程在 WebView 之前创建窗口；不先设 DPI 感知，缩放屏上托盘菜单等会被拉伸发虚。
    和 WebView2 用的一致（系统 DPI 感知），窗口大小换算不受影响。"""
    try:
        ctypes.windll.user32.SetProcessDpiAwarenessContext(ctypes.c_void_p(-2))  # SYSTEM_AWARE
    except (AttributeError, OSError):
        try:
            ctypes.windll.shcore.SetProcessDpiAwareness(1)
        except (AttributeError, OSError):
            pass


def main() -> int:
    enable_dpi_awareness()
    setup_logging()
    args = parse_args()
    log.info("桌面端启动 root=%s mode=%s attach=%s", args.root, args.mode, args.url or "-")
    try:
        app = DesktopApp(Path(args.root), args.mode, attach_url=args.url, start_minimized=args.minimized, debug=args.debug,
                         reset_lock=args.reset_lock)
        return app.run()
    except Exception:
        log.exception("桌面端异常退出")
        raise


if __name__ == "__main__":
    raise SystemExit(main())
