"""本地视频的进度条预览图，按需截取。

播放时前端先要均匀分布的几十张（一批几张一起截），鼠标 / 手指停下来再要当前位置的那张。
都是用 ffmpeg 跳过去截，只读那附近的数据，截过的存在缓存目录里。以前整片生成好的雪碧图（storyboards 目录）不再用，启动时删掉。
结果按「文件路径 + 大小 + 修改时间」做缓存键，文件换了自动重新截。
"""
from __future__ import annotations

import hashlib
import os
import shutil
import threading
import time
from typing import Any, Dict, List, Optional

from core.constants import VIDEO_CACHE_DIR
from core.runtime_profile import is_mobile_core_profile
from infrastructure.logger import app_logger, error_logger

from application.local_video_thumbnail_service import FFmpegLocalVideoThumbnailService, resolve_ffmpeg_path

FRAME_COUNT = 30
# 横屏 320×180，竖屏 180×320
FRAME_SCALE = "320:320:force_original_aspect_ratio=decrease:force_divisible_by=2"
# HDR 画面直接存成 jpg 会发灰：先换成普通亮度范围
HDR_TO_SDR = ",zscale=t=linear:npl=203,format=gbrpf32le,zscale=p=bt709,tonemap=hable:desat=0,zscale=t=bt709:m=bt709:r=tv,format=yuv420p"
# 最多留多少个视频的截图
MAX_FRAME_DIRS = 600
CAPTURE_WAIT_SECONDS = 20
# 一次最多一起截几张：再多省不了多少时间，4K 视频每多一张就多占约 200MB 内存
FRAME_BATCH_SIZE = 6
# 截不出来的位置过多久再试：可能只是当时硬盘太忙、超时了
FAILED_RETRY_SECONDS = 600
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
        # 截不出来的位置和记下它的时间
        self._failed: Dict[str, float] = {}
        # 机械硬盘同时跳好几个位置反而更慢
        self._slots = threading.BoundedSemaphore(2)
        # 一批要占不少内存，同一时间只截一批
        self._batch_lock = threading.Lock()

    @staticmethod
    def supported() -> bool:
        return not is_mobile_core_profile() and bool(resolve_ffmpeg_path())

    def describe(self, video_path: str) -> Dict[str, Any]:
        """frames：按需截图。"""
        if not video_path or not os.path.isfile(video_path):
            return {"status": "missing"}
        if not self.supported():
            return {"status": "unsupported"}
        key = storyboard_key(video_path)
        try:
            # 清理时先删最久没看过的，不是最久没截过的
            os.utime(os.path.join(frame_root(), key))
        except OSError:
            pass
        return {"status": "frames", "key": key, "count": FRAME_COUNT, "batch_size": FRAME_BATCH_SIZE}

    def remove_old_storyboards(self) -> None:
        """删掉以前整片生成的雪碧图（每个视频几百 KB，加起来很占地方）。"""
        root = storyboard_root()
        if not os.path.isdir(root) or not self.supported():
            return
        shutil.rmtree(root, ignore_errors=True)
        app_logger.info(f"已删除旧的进度条预览图: {root}")

    def frame_path(self, video_path: str, milliseconds: int, exact: bool = False) -> Optional[str]:
        """某个时间点的截图，没有就现截；截不到返回 None。"""
        if not video_path or not os.path.isfile(video_path) or not self.supported():
            return None
        folder = os.path.join(frame_root(), storyboard_key(video_path))
        tick = self._tick(milliseconds)
        path = self._frame_file(folder, tick, exact, self._is_hdr(video_path))
        if os.path.isfile(path):
            return path
        with self._lock:
            if self._gave_up(path):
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
                        self._failed[path] = time.monotonic()
                    return None
                finally:
                    self._slots.release()
        finally:
            with self._lock:
                self._frame_locks.pop(path, None)

    @staticmethod
    def _tick(milliseconds: int) -> int:
        # 按 0.1 秒取整，挨得很近的位置共用一张
        return max(0, int(milliseconds)) // 100

    @staticmethod
    def _frame_file(folder: str, tick: int, exact: bool, hdr: bool = False) -> str:
        # 带 h 的是换过亮度范围的，以前截的发灰的那些不再用
        return os.path.join(folder, f"{tick:07d}{'x' if exact else ''}{'h' if hdr else ''}.jpg")

    def _gave_up(self, path: str) -> bool:
        """不久前刚试过、截不出来。调用时要拿着 _lock。"""
        failed_at = self._failed.get(path)
        if failed_at is None:
            return False
        if time.monotonic() - failed_at < FAILED_RETRY_SECONDS:
            return True
        del self._failed[path]
        return False

    @staticmethod
    def _is_hdr(video_path: str) -> bool:
        from application.video_media_info_service import video_media_info_service

        try:
            # 看过的有缓存；播放时播放器也会取一次
            return bool((video_media_info_service.probe(video_path).get("video") or {}).get("hdr"))
        except Exception:  # noqa: BLE001 - 认不出来就当普通视频
            return False

    def frame_paths(self, video_path: str, milliseconds: List[int], exact: bool = False) -> Dict[int, str]:
        """一次要几张：没截过的一起截。返回「毫秒数 → 文件」，截不到的不在里面。"""
        if not video_path or not os.path.isfile(video_path) or not self.supported():
            return {}
        folder = os.path.join(frame_root(), storyboard_key(video_path))
        hdr = self._is_hdr(video_path)
        wanted = {ms: self._frame_file(folder, self._tick(ms), exact, hdr) for ms in milliseconds[:FRAME_BATCH_SIZE]}

        def missing() -> Dict[str, float]:
            with self._lock:
                return {
                    path: self._tick(ms) / 10 for ms, path in wanted.items()
                    if not self._gave_up(path) and not os.path.isfile(path)
                }

        if missing() and self._batch_lock.acquire(timeout=CAPTURE_WAIT_SECONDS):
            try:
                # 等锁的时候别人可能已经截好了
                todo = missing()
                if todo and self._slots.acquire(timeout=CAPTURE_WAIT_SECONDS):
                    try:
                        self._capture_batch(video_path, todo, folder, exact)
                    except Exception as exc:  # noqa: BLE001
                        error_logger.warning(f"批量截取进度条预览图失败 {video_path}: {exc}")
                        return {ms: path for ms, path in wanted.items() if os.path.isfile(path)}
                    finally:
                        self._slots.release()
                    # 批量没截出来的（比如落在最后一帧之后）单独再试，还不行会记下来不再截
                    for path, seconds in missing().items():
                        self.frame_path(video_path, round(seconds * 1000), exact)
            finally:
                self._batch_lock.release()
        return {ms: path for ms, path in wanted.items() if os.path.isfile(path)}

    def _prepare_folder(self, folder: str) -> None:
        if not os.path.isdir(folder):
            os.makedirs(folder, exist_ok=True)
            self._prune(os.path.dirname(folder))

    def _capture_batch(self, video_path: str, todo: Dict[str, float], folder: str, exact: bool) -> None:
        self._prepare_folder(folder)
        FFmpegLocalVideoThumbnailService().capture_frames(
            video_path, [(seconds, path) for path, seconds in todo.items()],
            scale=FRAME_SCALE + (HDR_TO_SDR if self._is_hdr(video_path) else ""), exact=exact
        )

    def _capture(self, video_path: str, seconds: float, folder: str, path: str, exact: bool) -> None:
        self._prepare_folder(folder)
        service = FFmpegLocalVideoThumbnailService()
        if self._is_hdr(video_path):
            try:
                service.capture_frame(video_path, seconds, path, scale=FRAME_SCALE + HDR_TO_SDR, exact=exact)
                return
            except RuntimeError:
                pass  # 有些只是广色域、没标亮度曲线，换不了，按原样截
        service.capture_frame(video_path, seconds, path, scale=FRAME_SCALE, exact=exact)

    @staticmethod
    def _prune(root: str) -> None:
        dirs = [entry for entry in os.scandir(root) if entry.is_dir()]
        if len(dirs) <= MAX_FRAME_DIRS:
            return
        dirs.sort(key=lambda entry: entry.stat().st_mtime)
        for entry in dirs[: len(dirs) - MAX_FRAME_DIRS]:
            shutil.rmtree(entry.path, ignore_errors=True)


video_storyboard_service = VideoStoryboardService()
