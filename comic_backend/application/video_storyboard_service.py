"""本地视频的进度条预览图，按需截取。

播放时前端先要均匀分布的几十张，鼠标 / 手指停下来再要当前位置的那张。每张单独用 ffmpeg 跳过去截，
只读那附近的数据，截过的存在缓存目录里。以前整片生成好的雪碧图（storyboards 目录）继续用。
结果按「文件路径 + 大小 + 修改时间」做缓存键，文件换了自动重新截。
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import threading
from typing import Any, Dict, Optional

from core.constants import VIDEO_CACHE_DIR
from core.runtime_profile import is_mobile_core_profile
from infrastructure.logger import error_logger

from application.local_video_thumbnail_service import FFmpegLocalVideoThumbnailService, resolve_ffmpeg_path

FRAME_COUNT = 30
# 横屏 320×180，竖屏 180×320
FRAME_SCALE = "320:320:force_original_aspect_ratio=decrease:force_divisible_by=2"
# 最多留多少个视频的截图
MAX_FRAME_DIRS = 600
CAPTURE_WAIT_SECONDS = 20
MANIFEST_NAME = "storyboard.json"
STORYBOARD_VERSION = 2


def storyboard_root() -> str:
    return os.path.join(str(VIDEO_CACHE_DIR), "storyboards")


def frame_root() -> str:
    return os.path.join(str(VIDEO_CACHE_DIR), "frames")


def storyboard_key(video_path: str, version: int = STORYBOARD_VERSION) -> str:
    stat = os.stat(video_path)
    raw = f"{version}|{os.path.normcase(os.path.abspath(video_path))}|{stat.st_size}|{int(stat.st_mtime)}"
    return hashlib.sha1(raw.encode("utf-8")).hexdigest()[:20]


class VideoStoryboardService:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._frame_locks: Dict[str, threading.Lock] = {}
        self._failed: set = set()
        # 机械硬盘同时跳好几个位置反而更慢
        self._slots = threading.BoundedSemaphore(2)

    @staticmethod
    def supported() -> bool:
        return not is_mobile_core_profile() and bool(resolve_ffmpeg_path())

    def describe(self, video_path: str) -> Dict[str, Any]:
        """ready：有以前生成的雪碧图；frames：按需截图。"""
        if not video_path or not os.path.isfile(video_path):
            return {"status": "missing"}
        key = storyboard_key(video_path)
        manifest = self.load_manifest(key)
        if manifest:
            return {"status": "ready", **manifest}
        if not self.supported():
            return {"status": "unsupported"}
        return {"status": "frames", "key": key, "count": FRAME_COUNT}

    def load_manifest(self, key: str) -> Optional[Dict[str, Any]]:
        path = os.path.join(storyboard_root(), key, MANIFEST_NAME)
        try:
            with open(path, "r", encoding="utf-8") as handle:
                data = json.load(handle)
        except (OSError, ValueError):
            return None
        return data if isinstance(data, dict) and data.get("sheets") else None

    def sheet_path(self, key: str, index: int) -> Optional[str]:
        if not key.isalnum():
            return None
        path = os.path.join(storyboard_root(), key, f"sheet-{int(index):03d}.jpg")
        return path if os.path.isfile(path) else None

    def frame_path(self, video_path: str, milliseconds: int, exact: bool = False) -> Optional[str]:
        """某个时间点的截图，没有就现截；截不到返回 None。"""
        if not video_path or not os.path.isfile(video_path) or not self.supported():
            return None
        # 按 0.1 秒取整，挨得很近的位置共用一张
        tick = max(0, int(milliseconds)) // 100
        folder = os.path.join(frame_root(), storyboard_key(video_path))
        path = os.path.join(folder, f"{tick:07d}{'x' if exact else ''}.jpg")
        if os.path.isfile(path):
            return path
        with self._lock:
            if path in self._failed:
                return None
            frame_lock = self._frame_locks.setdefault(path, threading.Lock())
        try:
            # 同一张只截一次，后来的等前面的截完
            with frame_lock:
                if os.path.isfile(path):
                    return path
                if not self._slots.acquire(timeout=CAPTURE_WAIT_SECONDS):
                    return None
                try:
                    self._capture(video_path, tick / 10, folder, path, exact)
                    return path
                except Exception as exc:  # noqa: BLE001
                    error_logger.warning(f"截取进度条预览图失败 {video_path} @{tick / 10}s: {exc}")
                    with self._lock:
                        self._failed.add(path)
                    return None
                finally:
                    self._slots.release()
        finally:
            with self._lock:
                self._frame_locks.pop(path, None)

    def _capture(self, video_path: str, seconds: float, folder: str, path: str, exact: bool) -> None:
        if not os.path.isdir(folder):
            os.makedirs(folder, exist_ok=True)
            self._prune(os.path.dirname(folder))
        FFmpegLocalVideoThumbnailService().capture_frame(video_path, seconds, path, scale=FRAME_SCALE, exact=exact)

    @staticmethod
    def _prune(root: str) -> None:
        dirs = [entry for entry in os.scandir(root) if entry.is_dir()]
        if len(dirs) <= MAX_FRAME_DIRS:
            return
        dirs.sort(key=lambda entry: entry.stat().st_mtime)
        for entry in dirs[: len(dirs) - MAX_FRAME_DIRS]:
            shutil.rmtree(entry.path, ignore_errors=True)


video_storyboard_service = VideoStoryboardService()
