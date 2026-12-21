"""漫画里的动图（GIF）转成动态 WebP 存起来，手机、平板看动图快很多。

这类 GIF 常有几十上百 MB，转成 WebP 画面看不出差别，一般只剩十分之一左右。

- 打开一本漫画时在后台把里面的动图挨个转好（一次一张、低优先级），正在看的那张优先；
- 转好前照常给原图；
- 只给说明自己能显示 WebP 的客户端（请求头 Accept 里有 image/webp），旧版 App 还是拿 GIF；
- 转出来没小多少的（本来就不大的动图）记下来，以后直接给原图；
- 转好的总共超过 LIMIT_BYTES 时删最久没看的（存储管理里单独一项，也能手动清）。
"""

from __future__ import annotations

import hashlib
import os
import shutil
import subprocess
import sys
import threading
from collections import OrderedDict
from typing import Callable, Optional, Tuple

from core.constants import COMIC_CACHE_DIR
from infrastructure.logger import app_logger, error_logger

# 小于这个的不转：本来就快
MIN_BYTES = 2 * 1024 * 1024
# 转出来比原图的这个比例还大，不如直接给原图
KEEP_RATIO = 0.7
TIMEOUT_SECONDS = 900
# 转好的 WebP 最多留这么多，超了删最久没看的
LIMIT_BYTES = 3 * 1024 * 1024 * 1024

# 返回 (文件路径或内存流, mimetype)
Loader = Callable[[], Tuple[object, str]]

_lock = threading.Lock()
_wake = threading.Condition(_lock)
_urgent: "OrderedDict[str, Loader]" = OrderedDict()
_queued: "OrderedDict[str, Loader]" = OrderedDict()
_running: Optional[str] = None
_worker: Optional[threading.Thread] = None
_ffmpeg_missing = False


def cache_dir() -> str:
    return os.path.join(os.fspath(COMIC_CACHE_DIR), "anim")


def file_key(path: str) -> str:
    """本地文件：路径、大小、修改时间变了就重新转。"""
    st = os.stat(path)
    return _hash(f"file|{os.path.abspath(path)}|{st.st_size}|{st.st_mtime_ns}")


def softref_key(comic_id: str, page_num: int, version: str) -> str:
    """压缩包里的图：version 是这一页文件名的校验值（页面地址里的 v）。"""
    return _hash(f"softref|{comic_id}|{page_num}|{version}")


def _hash(text: str) -> str:
    return hashlib.sha1(text.encode("utf-8", "replace")).hexdigest()


def _paths(key: str) -> Tuple[str, str]:
    folder = cache_dir()
    return os.path.join(folder, f"{key}.webp"), os.path.join(folder, f"{key}.skip")


def cached(key: str) -> Optional[str]:
    path, _skip = _paths(key)
    return path if os.path.isfile(path) else None


def touch(path: str) -> None:
    """看过一次就更新时间：超上限时先删最久没看的。"""
    try:
        os.utime(path, None)
    except OSError:
        pass


def prune(limit: int = None) -> int:
    """转好的总大小超过上限时，从最久没看的删起，删到上限的八成。返回删掉的字节数。"""
    limit = LIMIT_BYTES if limit is None else limit
    folder = cache_dir()
    try:
        entries = [entry for entry in os.scandir(folder) if entry.is_file() and entry.name.endswith(".webp") and ".part." not in entry.name]
    except OSError:
        return 0
    files = []
    for entry in entries:
        try:
            st = entry.stat()
        except OSError:
            continue
        files.append((st.st_mtime, st.st_size, entry.path))
    total = sum(size for _mtime, size, _path in files)
    if total <= limit:
        return 0
    freed = 0
    for _mtime, size, path in sorted(files):
        if total <= limit * 0.8:
            break
        try:
            os.remove(path)
        except OSError:
            continue
        total -= size
        freed += size
    if freed:
        app_logger.info(f"动图 WebP 缓存超过上限，删掉最久没看的 {freed / 1048576:.0f} MB")
    return freed


def skipped(key: str) -> bool:
    return os.path.isfile(_paths(key)[1])


def schedule(key: str, loader: Loader, urgent: bool = False) -> None:
    """排进后台转换；已经转好、不用转、正在转的不重复排。urgent：正在看的那张，插到最前面。"""
    if _ffmpeg_missing or cached(key) or skipped(key):
        return
    global _worker
    with _lock:
        if key == _running:
            return
        if urgent:
            _queued.pop(key, None)
            _urgent.pop(key, None)
            _urgent[key] = loader
        elif key not in _urgent and key not in _queued:
            _queued[key] = loader
        else:
            return
        if _worker is None or not _worker.is_alive():
            _worker = threading.Thread(target=_work, name="animated-webp", daemon=True)
            _worker.start()
        _wake.notify()


def _next_job() -> Tuple[str, Loader]:
    global _running
    with _lock:
        while not _urgent and not _queued:
            _wake.wait()
        # 最新点开的那张先转
        key, loader = _urgent.popitem(last=True) if _urgent else _queued.popitem(last=False)
        _running = key
        return key, loader


def _work() -> None:
    global _running
    while True:
        key, loader = _next_job()
        try:
            convert(key, loader)
        except Exception as exc:  # 一张转不了不影响别的
            error_logger.error(f"动图转 WebP 失败: {exc}")
        finally:
            with _lock:
                _running = None


def convert(key: str, loader: Loader) -> Optional[str]:
    """转一张，返回 WebP 路径；不用转或转不了返回 None（并记下来不再试）。"""
    global _ffmpeg_missing
    if cached(key):
        return cached(key)
    if skipped(key):
        return None
    from application.local_video_thumbnail_service import resolve_ffmpeg_path

    ffmpeg = resolve_ffmpeg_path()
    if not ffmpeg:
        _ffmpeg_missing = True
        return None
    folder = cache_dir()
    os.makedirs(folder, exist_ok=True)
    target, skip = _paths(key)
    source, _mimetype = loader()
    temp_source = None
    if isinstance(source, str):
        input_path = source
    else:
        temp_source = os.path.join(folder, f"{key}.source.gif")
        with open(temp_source, "wb") as out:
            shutil.copyfileobj(source, out)
        input_path = temp_source
    partial = os.path.join(folder, f"{key}.part.webp")
    try:
        original = os.path.getsize(input_path)
        if original < MIN_BYTES:
            _mark_skip(skip)
            return None
        command = [
            ffmpeg, "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
            "-i", input_path, "-an",
            "-c:v", "libwebp_anim", "-lossless", "0", "-quality", "75", "-compression_level", "4",
            "-loop", "0", "-f", "webp", partial,
        ]
        # 低优先级、不弹黑窗口：后台慢慢转，不抢看漫画、放视频的 CPU
        flags = (0x00004000 | subprocess.CREATE_NO_WINDOW) if sys.platform == "win32" else 0
        result = subprocess.run(command, capture_output=True, timeout=TIMEOUT_SECONDS, creationflags=flags)
        size = os.path.getsize(partial) if os.path.isfile(partial) else 0
        if result.returncode != 0 or size <= 0:
            app_logger.warning(f"动图转 WebP 没成功: {result.stderr.decode('utf-8', 'replace')[-300:]}")
            _mark_skip(skip)
            return None
        if size > original * KEEP_RATIO:
            _mark_skip(skip)
            return None
        os.replace(partial, target)
        app_logger.info(f"动图转好 WebP: {original / 1048576:.1f} MB -> {size / 1048576:.1f} MB")
        prune()
        return target if os.path.isfile(target) else None
    except subprocess.TimeoutExpired:
        _mark_skip(skip)
        return None
    finally:
        for leftover in (partial, temp_source):
            if leftover and os.path.isfile(leftover):
                try:
                    os.remove(leftover)
                except OSError:
                    pass


def _mark_skip(path: str) -> None:
    try:
        with open(path, "w", encoding="utf-8") as out:
            out.write("")
    except OSError:
        pass
