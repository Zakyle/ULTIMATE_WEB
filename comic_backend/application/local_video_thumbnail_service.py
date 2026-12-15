from __future__ import annotations

import os
import re
import shutil
import subprocess
import sys
import time
from typing import Any, Dict, List, Tuple

from core.constants import PROJECT_ROOT
from core.runtime_profile import get_runtime_profile, is_mobile_core_profile


DEFAULT_LOCAL_VIDEO_THUMBNAIL_COUNT = 10
DEFAULT_LOCAL_VIDEO_THUMBNAIL_WIDTH = 480
CAPTURE_TIMEOUT_SECONDS = 60
# 短视频可能整段只有一两个关键帧，要精确到帧；长视频取最近的关键帧，少读盘、少解码
EXACT_SEEK_MAX_DURATION = 120


def _current_platform_key() -> str:
    if sys.platform.startswith("win"):
        return "windows"
    if sys.platform == "darwin":
        return "darwin"
    return "linux"


def _ffmpeg_binary_name() -> str:
    return "ffmpeg.exe" if _current_platform_key() == "windows" else "ffmpeg"


def _normalize_candidate_path(raw_value: str) -> str:
    candidate = os.path.abspath(os.path.expandvars(os.path.expanduser(str(raw_value or "").strip())))
    if os.path.isdir(candidate):
        candidate = os.path.join(candidate, _ffmpeg_binary_name())
    return candidate


def _iter_ffmpeg_candidates() -> List[str]:
    binary_name = _ffmpeg_binary_name()
    platform_key = _current_platform_key()
    candidates: List[str] = []

    for env_key in ("ULTIMATE_FFMPEG_PATH", "FFMPEG_PATH"):
        env_value = str(os.environ.get(env_key, "") or "").strip()
        if env_value:
            candidates.append(_normalize_candidate_path(env_value))

    repo_relative_candidates = [
        os.path.join(PROJECT_ROOT, "tools", "ffmpeg", platform_key, binary_name),
        os.path.join(PROJECT_ROOT, "build", "runtime_tools", "ffmpeg", platform_key, binary_name),
        os.path.join(PROJECT_ROOT, "runtime_tools", "ffmpeg", platform_key, binary_name),
    ]
    candidates.extend([os.path.abspath(path) for path in repo_relative_candidates])

    frozen_exe = getattr(sys, "executable", "")
    if frozen_exe:
        exe_dir = os.path.abspath(os.path.dirname(frozen_exe))
        bundle_candidates = [
            os.path.join(exe_dir, "tools", "ffmpeg", binary_name),
            os.path.join(exe_dir, "..", "tools", "ffmpeg", binary_name),
        ]
        candidates.extend([os.path.abspath(path) for path in bundle_candidates])

    resolved_from_path = shutil.which("ffmpeg")
    if resolved_from_path:
        candidates.append(os.path.abspath(resolved_from_path))

    seen = set()
    normalized_candidates: List[str] = []
    for candidate in candidates:
        lowered = os.path.normcase(str(candidate or "").strip())
        if not lowered or lowered in seen:
            continue
        seen.add(lowered)
        normalized_candidates.append(candidate)
    return normalized_candidates


def resolve_ffmpeg_path() -> str:
    for candidate in _iter_ffmpeg_candidates():
        if os.path.isfile(candidate):
            return candidate
    return ""


def probe_local_video_thumbnail_runtime() -> Dict[str, Any]:
    runtime_profile = get_runtime_profile()
    platform_key = _current_platform_key()

    if is_mobile_core_profile():
        return {
            "supported": False,
            "provider": "ffmpeg_seek",
            "platform": platform_key,
            "runtime_profile": runtime_profile,
            "reason": "当前运行时未启用本地视频缩略图能力",
            "ffmpeg_path": "",
        }

    ffmpeg_path = resolve_ffmpeg_path()
    if not ffmpeg_path:
        return {
            "supported": False,
            "provider": "ffmpeg_seek",
            "platform": platform_key,
            "runtime_profile": runtime_profile,
            "reason": "未找到 ffmpeg 运行时",
            "ffmpeg_path": "",
        }

    return {
        "supported": True,
        "provider": "ffmpeg_seek",
        "platform": platform_key,
        "runtime_profile": runtime_profile,
        "reason": "",
        "ffmpeg_path": ffmpeg_path,
    }


class FFmpegLocalVideoThumbnailService:
    DURATION_PATTERN = re.compile(r"Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)")

    def __init__(self, ffmpeg_path: str = ""):
        self.ffmpeg_path = str(ffmpeg_path or "").strip() or resolve_ffmpeg_path()
        if not self.ffmpeg_path:
            raise RuntimeError("找不到 ffmpeg 可执行文件")

    def _run(self, args: List[str], allow_non_zero: bool = False) -> subprocess.CompletedProcess:
        completed = subprocess.run(
            args,
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
            check=False,
            timeout=CAPTURE_TIMEOUT_SECONDS,
            # 低优先级、不弹窗，不和正在播放的视频抢 CPU
            creationflags=(0x00004000 | subprocess.CREATE_NO_WINDOW) if sys.platform == "win32" else 0,
        )
        if not allow_non_zero and completed.returncode != 0:
            stderr = (completed.stderr or "").strip()
            stdout = (completed.stdout or "").strip()
            message = stderr or stdout or "unknown ffmpeg error"
            raise RuntimeError(message)
        return completed

    def read_duration_seconds(self, video_path: str) -> float:
        completed = self._run(
            [
                self.ffmpeg_path,
                "-hide_banner",
                "-i",
                os.path.abspath(video_path),
            ],
            allow_non_zero=True,
        )
        text = "\n".join(
            part for part in ((completed.stdout or ""), (completed.stderr or "")) if str(part or "").strip()
        )
        match = self.DURATION_PATTERN.search(text)
        if not match:
            raise RuntimeError("无法从 ffmpeg 输出解析视频时长")

        hours = int(match.group(1))
        minutes = int(match.group(2))
        seconds = float(match.group(3))
        duration = (hours * 3600) + (minutes * 60) + seconds
        if duration <= 0:
            raise RuntimeError("视频时长必须大于 0")
        return duration

    @staticmethod
    def build_uniform_timestamps(duration_seconds: float, count: int) -> List[float]:
        normalized_count = max(1, int(count or 1))
        safe_duration = max(float(duration_seconds or 0.0), 0.1)
        timestamps: List[float] = []
        for index in range(normalized_count):
            timestamp = safe_duration * ((index + 0.5) / normalized_count)
            if safe_duration > 0.2:
                timestamp = min(max(timestamp, 0.1), safe_duration - 0.1)
            else:
                timestamp = max(0.0, min(timestamp, safe_duration))
            timestamps.append(round(timestamp, 3))
        return timestamps

    def capture_frame(
        self, video_path: str, seconds: float, output_path: str, *, scale: str, exact: bool = False
    ) -> None:
        """截一帧，只读目标位置附近的数据。exact=False 时取前面最近的关键帧。"""
        part = f"{os.path.abspath(output_path)}.part"
        try:
            self._capture_to(video_path, seconds, part, scale, exact)
            self._publish(part, output_path)
        finally:
            if os.path.exists(part):
                os.remove(part)

    @staticmethod
    def _publish(part: str, output_path: str) -> None:
        # 刚写完的文件可能正被杀毒软件占着，等一下再换名
        for attempt in range(10):
            try:
                os.replace(part, output_path)
                return
            except PermissionError:
                if attempt == 9:
                    raise
                time.sleep(0.1)

    def capture_frames(
        self, video_path: str, targets: List[Tuple[float, str]], *, scale: str, exact: bool = False
    ) -> None:
        """一个 ffmpeg 一次截几张（targets 是「秒数, 输出文件」）：省掉逐张启动进程、解析文件头的时间。

        每张各存各的文件，截不到的位置就没有那个文件，不影响别的。每个输入都要占一份解码内存，
        4K 视频一张约 200MB，一次别给太多。
        """
        source = os.path.abspath(video_path)
        args = [self.ffmpeg_path, "-hide_banner", "-loglevel", "error", "-nostdin", "-y"]
        for seconds, _ in targets:
            args += ["-threads", "1"]
            if not exact:
                args.append("-noaccurate_seek")
            args += ["-ss", f"{max(0.0, float(seconds)):.3f}", "-i", source]
        parts = []
        for index, (_, output_path) in enumerate(targets):
            # 名字和单张截取的分开，同时在截同一张也不会互相覆盖
            part = f"{os.path.abspath(output_path)}.batch.part"
            parts.append((part, output_path))
            args += [
                "-map", f"{index}:V:0", "-frames:v", "1", "-vf", f"scale={scale}",
                "-strict", "unofficial", "-q:v", "4", "-f", "image2", "-update", "1", part,
            ]
        try:
            self._run(args, allow_non_zero=True)
            for part, output_path in parts:
                if os.path.isfile(part) and os.path.getsize(part) > 0:
                    self._publish(part, output_path)
        finally:
            for part, _ in parts:
                if os.path.exists(part):
                    os.remove(part)

    def _capture_to(self, video_path: str, seconds: float, output_path: str, scale: str, exact: bool) -> None:
        for accurate in ((True, False) if exact else (False,)):
            args = [self.ffmpeg_path, "-hide_banner", "-loglevel", "error", "-nostdin", "-y"]
            if not accurate:
                args.append("-noaccurate_seek")
            args += [
                "-ss", f"{max(0.0, float(seconds)):.3f}", "-i", os.path.abspath(video_path),
                "-map", "0:V:0", "-frames:v", "1", "-vf", f"scale={scale}",
                # 有些视频的色彩范围 mjpeg 默认不收
                "-strict", "unofficial", "-q:v", "4", "-f", "image2", "-update", "1",
                output_path,
            ]
            completed = self._run(args, allow_non_zero=True)
            # 精确定位落在最后一帧之后会什么都不输出，退回关键帧
            if os.path.isfile(output_path) and os.path.getsize(output_path) > 0:
                return
        raise RuntimeError((completed.stderr or "").strip()[-300:] or f"没有截到画面: {seconds}")

    def generate_thumbnails(
        self,
        *,
        video_path: str,
        output_dir: str,
        count: int = DEFAULT_LOCAL_VIDEO_THUMBNAIL_COUNT,
        width: int = DEFAULT_LOCAL_VIDEO_THUMBNAIL_WIDTH,
    ) -> Dict[str, Any]:
        normalized_video_path = os.path.abspath(str(video_path or "").strip())
        if not os.path.isfile(normalized_video_path):
            raise RuntimeError("视频文件不存在")

        os.makedirs(output_dir, exist_ok=True)

        normalized_count = max(1, int(count or DEFAULT_LOCAL_VIDEO_THUMBNAIL_COUNT))
        normalized_width = max(160, int(width or DEFAULT_LOCAL_VIDEO_THUMBNAIL_WIDTH))
        duration_seconds = self.read_duration_seconds(normalized_video_path)
        timestamps = self.build_uniform_timestamps(duration_seconds, normalized_count)

        captured: List[float] = []
        last_error: Exception = RuntimeError("没有截到画面")
        for timestamp_seconds in timestamps:
            output_path = os.path.join(output_dir, f"thumb-{len(captured) + 1:04d}.jpg")
            try:
                self.capture_frame(
                    normalized_video_path,
                    timestamp_seconds,
                    output_path,
                    scale=f"{normalized_width}:-2",
                    exact=duration_seconds <= EXACT_SEEK_MAX_DURATION,
                )
            except Exception as exc:  # noqa: BLE001 - 个别位置损坏就跳过
                last_error = exc
                continue
            captured.append(timestamp_seconds)
        if not captured:
            raise last_error

        timestamps, normalized_count = captured, len(captured)
        default_cover_index = min(normalized_count - 1, max(0, normalized_count // 2))
        return {
            "provider": "ffmpeg_seek",
            "duration_seconds": duration_seconds,
            "timestamps": timestamps,
            "thumbnail_count": normalized_count,
            "default_cover_index": default_cover_index,
            "width": normalized_width,
        }
