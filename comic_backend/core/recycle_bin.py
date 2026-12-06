"""删除本地视频 / 漫画文件时移到 Windows 回收站，误删还能找回来。

只在环境变量 ULTIMATE_DELETE_TO_RECYCLE_BIN=1 时启用（Ultimate 桌面端启动后端时会设置），
其他情况（浏览器版、手机、测试）保持原来的直接删除。
移进回收站失败（网络盘、回收站被禁用、超过回收站容量等）时退回直接删除，行为和以前一致。
"""
from __future__ import annotations

import ctypes
import os
import shutil
import sys
from ctypes import wintypes

FO_DELETE = 0x0003
FOF_SILENT = 0x0004
FOF_NOCONFIRMATION = 0x0010
FOF_ALLOWUNDO = 0x0040
FOF_NOERRORUI = 0x0400


class _SHFILEOPSTRUCTW(ctypes.Structure):
    _fields_ = [
        ("hwnd", wintypes.HWND),
        ("wFunc", wintypes.UINT),
        ("pFrom", wintypes.LPCWSTR),
        ("pTo", wintypes.LPCWSTR),
        ("fFlags", ctypes.c_ushort),
        ("fAnyOperationsAborted", wintypes.BOOL),
        ("hNameMappings", ctypes.c_void_p),
        ("lpszProgressTitle", wintypes.LPCWSTR),
    ]


def recycle_bin_enabled() -> bool:
    if not sys.platform.startswith("win"):
        return False
    return str(os.environ.get("ULTIMATE_DELETE_TO_RECYCLE_BIN", "")).strip().lower() in {"1", "true", "yes", "on"}


def send_to_recycle_bin(path: str) -> bool:
    """成功移进回收站返回 True。"""
    if not path or not os.path.exists(path):
        return False
    operation = _SHFILEOPSTRUCTW()
    operation.wFunc = FO_DELETE
    # pFrom 要以两个 \0 结尾
    operation.pFrom = os.path.abspath(path) + "\0"
    operation.fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_SILENT | FOF_NOERRORUI
    try:
        result = ctypes.windll.shell32.SHFileOperationW(ctypes.byref(operation))
    except (AttributeError, OSError):
        return False
    return result == 0 and not operation.fAnyOperationsAborted and not os.path.exists(path)


def remove_path(path: str) -> str:
    """删除文件或目录；启用时先尝试回收站。返回 "recycled" / "deleted" / "missing"。"""
    if not path or not os.path.exists(path):
        return "missing"
    if recycle_bin_enabled() and send_to_recycle_bin(path):
        return "recycled"
    if os.path.isdir(path) and not os.path.islink(path):
        shutil.rmtree(path)
    else:
        os.remove(path)
    return "deleted"
