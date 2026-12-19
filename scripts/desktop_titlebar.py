"""主窗口自绘标题栏：保留系统窗口框（拖边改大小、阴影、贴靠分屏都照旧），只把顶部标题栏那一条收进网页。

做法：
- 子类化窗口过程，处理 WM_NCCALCSIZE：系统算完非客户区后把顶边还原，标题栏高度就归网页了，
  左右下三边的缩放边框和 DWM 阴影保留；最大化时窗口会超出屏幕一个边框宽，补回去。
- WebView2 打开 IsNonClientRegionSupportEnabled 后，网页里 `app-region: drag` 的区域
  按标题栏处理：拖动、双击最大化、拖到屏幕边缘分屏都是系统原生行为。
- 最小化 / 最大化 / 关闭按钮由网页自己画，经 js_api 调回来。

全部在 WinForms 界面线程里调用（WebView2 就绪回调里）。任何一步失败都不装，退回系统标题栏。
"""
from __future__ import annotations

import ctypes
import logging
from ctypes import wintypes

log = logging.getLogger("ultimate.desktop")

WM_NCCALCSIZE = 0x0083
WM_NCDESTROY = 0x0082
WM_STYLECHANGING = 0x007C
WM_WINDOWPOSCHANGING = 0x0046
WM_WINDOWPOSCHANGED = 0x0047
SM_CYCAPTION = 4
SM_CYFRAME = 33
SM_CXPADDEDBORDER = 92
SWP_FRAMECHANGED = 0x0020
SWP_NOMOVE = 0x0002
SWP_NOSIZE = 0x0001
SWP_NOZORDER = 0x0004
SWP_NOACTIVATE = 0x0010
GWL_STYLE = -16
WS_CAPTION = 0x00C00000
WS_THICKFRAME = 0x00040000
WS_SYSMENU = 0x00080000

LRESULT = ctypes.c_ssize_t
SUBCLASSPROC = ctypes.WINFUNCTYPE(
    LRESULT, wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM, ctypes.c_size_t, ctypes.c_size_t
)


class NCCALCSIZE_PARAMS(ctypes.Structure):
    _fields_ = [("rgrc", wintypes.RECT * 3), ("lppos", ctypes.c_void_p)]


class STYLESTRUCT(ctypes.Structure):
    _fields_ = [("styleOld", wintypes.DWORD), ("styleNew", wintypes.DWORD)]


class WINDOWPOS(ctypes.Structure):
    _fields_ = [
        ("hwnd", wintypes.HWND), ("hwndInsertAfter", wintypes.HWND),
        ("x", ctypes.c_int), ("y", ctypes.c_int), ("cx", ctypes.c_int), ("cy", ctypes.c_int), ("flags", wintypes.UINT),
    ]


_SUBCLASS_ID = 0x554C5446  # 'ULTF'
_installed: dict = {}  # hwnd -> 回调（要一直持有引用，否则被回收后窗口过程会崩）
_no_system_buttons: set = set()  # 开了系统材质、不让系统画窗口按钮的 hwnd


def _api():
    user32 = ctypes.windll.user32
    comctl32 = ctypes.windll.comctl32
    comctl32.DefSubclassProc.restype = LRESULT
    comctl32.DefSubclassProc.argtypes = [wintypes.HWND, wintypes.UINT, wintypes.WPARAM, wintypes.LPARAM]
    comctl32.SetWindowSubclass.restype = wintypes.BOOL
    comctl32.SetWindowSubclass.argtypes = [wintypes.HWND, SUBCLASSPROC, ctypes.c_size_t, ctypes.c_size_t]
    comctl32.RemoveWindowSubclass.restype = wintypes.BOOL
    comctl32.RemoveWindowSubclass.argtypes = [wintypes.HWND, SUBCLASSPROC, ctypes.c_size_t]
    user32.GetWindowLongPtrW.restype = ctypes.c_ssize_t
    user32.GetWindowLongPtrW.argtypes = [wintypes.HWND, ctypes.c_int]
    user32.IsZoomed.argtypes = [wintypes.HWND]
    user32.IsIconic.argtypes = [wintypes.HWND]
    user32.GetWindowRect.argtypes = [wintypes.HWND, ctypes.POINTER(wintypes.RECT)]
    user32.GetDpiForWindow.argtypes = [wintypes.HWND]
    user32.GetSystemMetricsForDpi.argtypes = [ctypes.c_int, wintypes.UINT]
    user32.SetWindowPos.argtypes = [
        wintypes.HWND, wintypes.HWND, ctypes.c_int, ctypes.c_int, ctypes.c_int, ctypes.c_int, wintypes.UINT
    ]
    return user32, comctl32


def _frame_thickness(user32, hwnd) -> int:
    dpi = user32.GetDpiForWindow(hwnd) or 96
    return user32.GetSystemMetricsForDpi(SM_CYFRAME, dpi) + user32.GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi)


def install(hwnd: int) -> bool:
    """给主窗口去掉系统标题栏。返回是否成功；失败时窗口保持原样。"""
    if not hwnd or hwnd in _installed:
        return bool(hwnd)
    try:
        user32, comctl32 = _api()
    except (AttributeError, OSError) as exc:
        log.warning("自绘标题栏不可用: %s", exc)
        return False

    # was_normal：上一次位置变化后是不是普通大小；restored_height：正在还原时系统给的正确高度，平时是 0
    state = {"was_normal": not (user32.IsZoomed(hwnd) or user32.IsIconic(hwnd)), "restored_height": 0}

    def proc(h, msg, wparam, lparam, _id, _ref):
        if msg == WM_NCCALCSIZE and wparam:
            style = user32.GetWindowLongPtrW(h, GWL_STYLE)
            # 全屏（pywebview 会去掉边框）等没有标题栏的状态，交给系统
            if not (style & WS_CAPTION and style & WS_THICKFRAME):
                return comctl32.DefSubclassProc(h, msg, wparam, lparam)
            params = NCCALCSIZE_PARAMS.from_address(lparam)
            top = params.rgrc[0].top
            result = comctl32.DefSubclassProc(h, msg, wparam, lparam)
            if result != 0:
                return result
            params.rgrc[0].top = top + (_frame_thickness(user32, h) if user32.IsZoomed(h) else 0)
            return 0
        if msg == WM_STYLECHANGING and h in _no_system_buttons and ctypes.c_int(wparam & 0xFFFFFFFF).value == GWL_STYLE:
            # 退出全屏等操作会让 WinForms 重写整套样式，把系统按钮带回来，和网页画的按钮叠在一起
            result = comctl32.DefSubclassProc(h, msg, wparam, lparam)
            STYLESTRUCT.from_address(lparam).styleNew &= ~WS_SYSMENU & 0xFFFFFFFF
            return result
        if msg == WM_WINDOWPOSCHANGED:
            normal = not (user32.IsZoomed(h) or user32.IsIconic(h))
            if normal and not state["was_normal"]:
                rect = wintypes.RECT()
                user32.GetWindowRect(h, ctypes.byref(rect))
                state["restored_height"] = rect.bottom - rect.top
            state["was_normal"] = normal
            try:
                return comctl32.DefSubclassProc(h, msg, wparam, lparam)
            finally:
                state["restored_height"] = 0
        if msg == WM_WINDOWPOSCHANGING and state["restored_height"]:
            # 还原窗口时 WinForms 按「内容区 + 系统标题栏」重设大小，标题栏已经算在内容区里，每还原一次就高一截
            pos = WINDOWPOS.from_address(lparam)
            caption = _frame_thickness(user32, h) + user32.GetSystemMetricsForDpi(SM_CYCAPTION, user32.GetDpiForWindow(h) or 96)
            if not pos.flags & SWP_NOSIZE and pos.cy == state["restored_height"] + caption:
                pos.cy = state["restored_height"]
        if msg == WM_NCDESTROY:
            comctl32.RemoveWindowSubclass(h, _installed.get(h, callback), _SUBCLASS_ID)
            _installed.pop(h, None)
            _no_system_buttons.discard(h)
        return comctl32.DefSubclassProc(h, msg, wparam, lparam)

    callback = SUBCLASSPROC(proc)
    if not comctl32.SetWindowSubclass(hwnd, callback, _SUBCLASS_ID, 0):
        log.warning("自绘标题栏：SetWindowSubclass 失败")
        return False
    _installed[hwnd] = callback
    # 让系统马上按新的非客户区重新排版
    user32.SetWindowPos(
        hwnd, None, 0, 0, 0, 0, SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE
    )
    return True


class MARGINS(ctypes.Structure):
    _fields_ = [("left", ctypes.c_int), ("right", ctypes.c_int), ("top", ctypes.c_int), ("bottom", ctypes.c_int)]


DWMWA_SYSTEMBACKDROP_TYPE = 38
# 系统材质：none 不透明；mica 云母（只取壁纸色调，不模糊其它窗口）；acrylic 亚克力（模糊身后的一切）
BACKDROP_TYPES = {"none": 1, "mica": 2, "acrylic": 3, "mica_alt": 4}


def apply_backdrop(hwnd: int, kind: str = "acrylic") -> bool:
    """窗口背景换成系统材质（Windows 11 22H2 起）。返回是否成功；旧系统上什么都不做。

    边框扩展进整个客户区后，网页透明的地方由系统材质填充。系统自己的最小化 / 最大化 / 关闭按钮
    也画在这块区域里，网页一透明就露出来和网页画的按钮叠在一起，所以去掉 WS_SYSMENU 让系统不画它们
    （任务栏点击最小化、Win+方向键贴靠、Alt+F4 都不受影响）。"""
    value_type = BACKDROP_TYPES.get(str(kind or ""), BACKDROP_TYPES["acrylic"])
    try:
        user32, _comctl32 = _api()
        dwm = ctypes.windll.dwmapi
        margins = MARGINS(-1, -1, -1, -1)
        if dwm.DwmExtendFrameIntoClientArea(ctypes.c_void_p(hwnd), ctypes.byref(margins)) != 0:
            return False
        user32.SetWindowLongPtrW.restype = ctypes.c_ssize_t
        user32.SetWindowLongPtrW.argtypes = [wintypes.HWND, ctypes.c_int, ctypes.c_ssize_t]
        _no_system_buttons.add(hwnd)
        style = user32.GetWindowLongPtrW(hwnd, GWL_STYLE)
        if style & WS_SYSMENU:
            user32.SetWindowLongPtrW(hwnd, GWL_STYLE, style & ~WS_SYSMENU)
            user32.SetWindowPos(
                hwnd, None, 0, 0, 0, 0, SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE
            )
        value = ctypes.c_int(value_type)
        return dwm.DwmSetWindowAttribute(ctypes.c_void_p(hwnd), DWMWA_SYSTEMBACKDROP_TYPE, ctypes.byref(value), 4) == 0
    except (AttributeError, OSError) as exc:
        log.info("窗口材质不可用: %s", exc)
        return False


def is_installed(hwnd: int) -> bool:
    return bool(hwnd) and hwnd in _installed


# ---------------------------------------------------------------- 系统强调色

def system_accent_palette() -> list:
    """读 Windows 设置里的强调色色板（8 个色阶：浅3 浅2 浅1 主色 深1 深2 深3 备用），读不到返回空列表。"""
    try:
        import winreg

        with winreg.OpenKey(winreg.HKEY_CURRENT_USER, r"Software\Microsoft\Windows\CurrentVersion\Explorer\Accent") as key:
            data, _ = winreg.QueryValueEx(key, "AccentPalette")
        raw = bytes(data)
        if len(raw) < 28:
            return []
        return ["#%02x%02x%02x" % (raw[i], raw[i + 1], raw[i + 2]) for i in range(0, min(len(raw), 32), 4)]
    except OSError:
        return []
