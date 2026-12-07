"""本地视频的「进度条预览图」（storyboard 雪碧图）。

播放器悬停进度条时，原来是用第二个 <video> 去 seek，每次都要发 Range 请求再解码关键帧，
鼠标一快就跟不上。这里提前用 ffmpeg 把整片按固定间隔截成小图、拼成几张大图，
前端只要切 background-position，悬停就是即时的。

生成方式：ffmpeg 只解码关键帧（-skip_frame nokey），一遍读完整个文件，
10 分钟 / 560MB 的视频不到 1 秒；2 小时的片子主要花在读盘上。
结果按「文件路径 + 大小 + 修改时间」做缓存键，文件换了自动重新生成。
"""
from __future__ import annotations

import hashlib
import json
import os
import shutil
import subprocess
import sys
import threading
from collections import deque
from typing import Any, Dict, Optional

from core.constants import VIDEO_CACHE_DIR
from core.runtime_profile import is_mobile_core_profile
from infrastructure.logger import app_logger, error_logger

from application.local_video_thumbnail_service import FFmpegLocalVideoThumbnailService, resolve_ffmpeg_path

# 每格放进这个正方形里（横屏 320×180，竖屏 180×320），竖屏片的大图才不会过高
TILE_SIZE = 320
COLUMNS = 10
ROWS = 10
MAX_TILES = 300
MIN_INTERVAL = 1.0
MANIFEST_NAME = "storyboard.json"
FORMAT_VERSION = 2


def storyboard_root() -> str:
    return os.path.join(str(VIDEO_CACHE_DIR), "storyboards")


def storyboard_key(video_path: str, version: int = FORMAT_VERSION) -> str:
    stat = os.stat(video_path)
    raw = f"{version}|{os.path.normcase(os.path.abspath(video_path))}|{stat.st_size}|{int(stat.st_mtime)}"
    return hashlib.sha1(raw.encode("utf-8")).hexdigest()[:20]


def pick_interval(duration: float) -> float:
    """最多 MAX_TILES 张；短片每秒一张。"""
    return round(max(MIN_INTERVAL, float(duration) / MAX_TILES), 3)


def _count_padding_tiles(last_sheet: str, tile_w: int, tile_h: int) -> int:
    """tile 滤镜会用黑块补满最后一张图，从末尾往前数纯黑格子。"""
    try:
        from PIL import Image
    except ImportError:
        return 0
    try:
        with Image.open(last_sheet) as image:
            gray = image.convert("L")
            padding = 0
            for index in range(COLUMNS * ROWS - 1, -1, -1):
                col, row = index % COLUMNS, index // COLUMNS
                # 往里缩几像素：JPEG 8x8 块会把相邻格子的颜色渗到边上
                inset = 6
                box = (col * tile_w + inset, row * tile_h + inset, (col + 1) * tile_w - inset, (row + 1) * tile_h - inset)
                histogram = gray.crop(box).histogram()
                pixels = sum(histogram) or 1
                mean = sum(value * count for value, count in enumerate(histogram)) / pixels
                if mean > 6:
                    break
                padding += 1
            return padding
    except OSError:
        return 0


class VideoStoryboardService:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._queue: deque = deque()
        self._queued: set = set()
        self._failed: Dict[str, str] = {}
        self._worker: Optional[threading.Thread] = None

    # ---- 查询
    @staticmethod
    def supported() -> bool:
        return not is_mobile_core_profile() and bool(resolve_ffmpeg_path())

    def get_or_schedule(self, video_path: str) -> Dict[str, Any]:
        """有结果就返回清单，没有就排队生成并返回 pending。"""
        if not video_path or not os.path.isfile(video_path):
            return {"status": "missing"}
        if not self.supported():
            return {"status": "unsupported"}
        key = storyboard_key(video_path)
        manifest = self.load_manifest(key)
        if manifest:
            return {"status": "ready", **manifest}
        with self._lock:
            if key in self._failed:
                return {"status": "failed", "reason": self._failed[key]}
            if key not in self._queued:
                self._queued.add(key)
                self._queue.append((key, video_path))
                self._ensure_worker()
        return {"status": "pending", "key": key}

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

    # ---- 生成
    def _ensure_worker(self) -> None:
        if self._worker and self._worker.is_alive():
            return
        self._worker = threading.Thread(target=self._run_queue, name="video-storyboard", daemon=True)
        self._worker.start()

    def _run_queue(self) -> None:
        while True:
            with self._lock:
                if not self._queue:
                    self._worker = None
                    return
                key, video_path = self._queue.popleft()
            try:
                self.generate(video_path, key)
            except Exception as exc:  # noqa: BLE001 - 记录后继续处理队列
                error_logger.warning(f"生成进度条预览图失败 {video_path}: {exc}")
                with self._lock:
                    self._failed[key] = str(exc)[:200]
            finally:
                with self._lock:
                    self._queued.discard(key)

    def generate(self, video_path: str, key: Optional[str] = None) -> Dict[str, Any]:
        key = key or storyboard_key(video_path)
        ffmpeg = FFmpegLocalVideoThumbnailService()
        duration = ffmpeg.read_duration_seconds(video_path)
        interval = pick_interval(duration)

        root = storyboard_root()
        final_dir = os.path.join(root, key)
        work_dir = os.path.join(root, f".{key}.tmp")
        shutil.rmtree(work_dir, ignore_errors=True)
        os.makedirs(work_dir, exist_ok=True)

        args = [
            ffmpeg.ffmpeg_path, "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
            "-skip_frame", "nokey",
            "-i", os.path.abspath(video_path),
            "-an", "-sn", "-dn",
            "-vf", f"fps=1/{interval},scale={TILE_SIZE}:{TILE_SIZE}:force_original_aspect_ratio=decrease"
            f":force_divisible_by=2:flags=bicubic,tile={COLUMNS}x{ROWS}",
            "-fps_mode", "passthrough",
            "-q:v", "3",
            os.path.join(work_dir, "sheet-%03d.jpg"),
        ]
        kwargs: Dict[str, Any] = {"capture_output": True, "timeout": 900}
        if sys.platform.startswith("win"):
            # 低优先级、不弹窗，避免和正在播放的视频抢 CPU
            kwargs["creationflags"] = 0x00004000 | getattr(subprocess, "CREATE_NO_WINDOW", 0)
        completed = subprocess.run(args, **kwargs)
        sheets = sorted(name for name in os.listdir(work_dir) if name.startswith("sheet-") and name.endswith(".jpg"))
        if completed.returncode != 0 or not sheets:
            shutil.rmtree(work_dir, ignore_errors=True)
            message = (completed.stderr or b"").decode("utf-8", "replace").strip()[-300:]
            raise RuntimeError(message or "ffmpeg 没有输出预览图")

        # ffmpeg 从 1 开始编号，统一改成从 0 开始，方便前端按下标取
        renamed = []
        for index, name in enumerate(sheets):
            target = f"sheet-{index:03d}.jpg"
            if name != target:
                os.replace(os.path.join(work_dir, name), os.path.join(work_dir, target))
            renamed.append(target)

        tile_w, tile_h = TILE_SIZE, 0
        try:
            from PIL import Image

            with Image.open(os.path.join(work_dir, renamed[0])) as image:
                tile_w = image.width // COLUMNS
                tile_h = image.height // ROWS
        except Exception:  # noqa: BLE001
            tile_h = 0
        padding = _count_padding_tiles(os.path.join(work_dir, renamed[-1]), tile_w, tile_h) if tile_h else 0
        count = max(1, len(renamed) * COLUMNS * ROWS - padding)

        manifest = {
            "key": key,
            "duration": duration,
            "interval": interval,
            "count": count,
            "columns": COLUMNS,
            "rows": ROWS,
            "tile_width": tile_w,
            "tile_height": tile_h,
            "sheets": len(renamed),
        }
        with open(os.path.join(work_dir, MANIFEST_NAME), "w", encoding="utf-8") as handle:
            json.dump(manifest, handle)
        shutil.rmtree(final_dir, ignore_errors=True)
        os.replace(work_dir, final_dir)
        # 同一个文件旧规格（更小、更糊）的预览图不再用，删掉省空间
        for version in range(1, FORMAT_VERSION):
            shutil.rmtree(os.path.join(root, storyboard_key(video_path, version)), ignore_errors=True)
        app_logger.info(f"进度条预览图已生成 {os.path.basename(video_path)}: {count} 张 / {len(renamed)} 页")
        return manifest


video_storyboard_service = VideoStoryboardService()
