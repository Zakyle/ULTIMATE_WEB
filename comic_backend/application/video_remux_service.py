"""给 iOS App 用：把苹果播放器不认的视频（mkv / avi 等）实时换成 HLS（fMP4 分段）。

- mkv 里的 H.264 / H.265 原样搬运：分段位置取自 mkv 自带的索引（Cues），不用先扫一遍文件。
- 其他情况现场转成 H.264，每 6 秒一段，能用显卡就用显卡。
- 一个 ffmpeg 从要看的位置往后一直输出，按关键帧切成分段存进缓存目录；手机不取就停下来等，跳转时从新位置重开。
- 没人看了就关掉 ffmpeg，再过一会儿删掉分段；所有分段合计不超过 1 GB。原文件只读。
"""
from __future__ import annotations

import atexit
import bisect
import os
import shutil
import struct
import subprocess
import sys
import threading
import time
from typing import Any, BinaryIO, Dict, Iterator, List, Optional, Tuple

from core.constants import VIDEO_CACHE_DIR
from infrastructure.logger import error_logger

from application.local_video_thumbnail_service import resolve_ffmpeg_path
from application.video_media_info_service import video_media_info_service
from application.video_storyboard_service import storyboard_key

SEGMENT_SECONDS = 6.0
MAX_KEYFRAME_GAP = 60.0
# 比手机正在要的多准备几段
AHEAD_SEGMENTS = 4
SEGMENT_WAIT_SECONDS = 40
IDLE_STOP_SECONDS = 90
IDLE_DELETE_SECONDS = 600
MAX_CACHE_BYTES = 1024 ** 3
# 时间戳整体往后挪，避免 B 帧让开头变成负数（HLS 的时间戳不必从 0 开始）
TIMESTAMP_OFFSET = 10
_NO_WINDOW = subprocess.CREATE_NO_WINDOW if sys.platform == "win32" else 0


def remux_root() -> str:
    return os.path.join(str(VIDEO_CACHE_DIR), "remux")


# ---------- mkv 索引


def _read_vint(handle: BinaryIO, keep_marker: bool) -> Optional[int]:
    first = handle.read(1)
    if not first or not first[0]:
        return None
    length = 9 - first[0].bit_length()
    value = first[0] if keep_marker else first[0] & ((1 << (8 - length)) - 1)
    rest = handle.read(length - 1)
    if len(rest) != length - 1:
        return None
    for byte in rest:
        value = (value << 8) | byte
    return value


def _elements(handle: BinaryIO, end: int) -> Iterator[Tuple[int, int, int]]:
    """依次给出 (编号, 内容起点, 内容长度)。"""
    position = handle.tell()
    while position < end:
        handle.seek(position)
        element_id = _read_vint(handle, True)
        size = _read_vint(handle, False)
        if element_id is None or size is None:
            return
        start = handle.tell()
        yield element_id, start, size
        position = start + size


def _uint(handle: BinaryIO, start: int, size: int) -> int:
    handle.seek(start)
    return int.from_bytes(handle.read(min(size, 8)), "big")


def matroska_keyframes(path: str) -> List[float]:
    """mkv 索引里视频关键帧的时间（秒）；没有索引返回空。"""
    with open(path, "rb") as handle:
        file_end = os.path.getsize(path)
        segment = next(((s, n) for i, s, n in _elements(handle, file_end) if i == 0x18538067), None)
        if not segment:
            return []
        base = segment[0]
        segment_end = min(file_end, base + segment[1])
        scale, video_track, cues = 1_000_000, 0, None
        handle.seek(base)
        for element_id, start, size in _elements(handle, segment_end):
            if element_id == 0x1F43B675:  # Cluster：后面全是画面数据
                break
            handle.seek(start)
            if element_id == 0x114D9B74:  # SeekHead
                for _, seek_start, seek_size in list(_elements(handle, start + size)):
                    target, where = 0, -1
                    handle.seek(seek_start)
                    for child, s, n in _elements(handle, seek_start + seek_size):
                        if child == 0x53AB:
                            target = _uint(handle, s, n)
                        elif child == 0x53AC:
                            where = _uint(handle, s, n)
                    if target == 0x1C53BB6B and where >= 0:
                        cues = base + where
            elif element_id == 0x1549A966:  # Info
                for child, s, n in _elements(handle, start + size):
                    if child == 0x2AD7B1:
                        scale = _uint(handle, s, n)
            elif element_id == 0x1654AE6B:  # Tracks
                for child, s, n in list(_elements(handle, start + size)):
                    number = kind = 0
                    handle.seek(s)
                    for field, fs, fn in _elements(handle, s + n):
                        if field == 0xD7:
                            number = _uint(handle, fs, fn)
                        elif field == 0x83:
                            kind = _uint(handle, fs, fn)
                    if kind == 1 and not video_track:
                        video_track = number
            elif element_id == 0x1C53BB6B:  # Cues
                cues = handle.tell()
                handle.seek(start)
                return _read_cues(handle, start + size, scale, video_track)
        if cues is None or cues >= file_end:
            return []
        handle.seek(cues)
        element_id, size = _read_vint(handle, True), _read_vint(handle, False)
        if element_id != 0x1C53BB6B or not size:
            return []
        return _read_cues(handle, handle.tell() + size, scale, video_track)


def _read_cues(handle: BinaryIO, end: int, scale: int, video_track: int) -> List[float]:
    times = set()
    for element_id, start, size in _elements(handle, end):
        if element_id != 0xBB:
            continue
        ticks, tracks = None, []
        handle.seek(start)
        for child, s, n in _elements(handle, start + size):
            if child == 0xB3:
                ticks = _uint(handle, s, n)
            elif child == 0xB7:
                handle.seek(s)
                tracks += [_uint(handle, fs, fn) for field, fs, fn in _elements(handle, s + n) if field == 0xF7]
        if ticks is not None and video_track in tracks:
            times.add(ticks * scale / 1e9)
    return sorted(times)


# ---------- 分段方案


def group_boundaries(keyframes: List[float], duration: float) -> List[float]:
    """每段从关键帧开始，至少 6 秒。索引太稀疏返回空。"""
    result = [0.0]
    for t in keyframes:
        if t - result[-1] >= SEGMENT_SECONDS and duration - t > 1:
            result.append(t)
    gaps = [b - a for a, b in zip(result, result[1:] + [duration])]
    return result if keyframes and max(gaps) <= MAX_KEYFRAME_GAP else []


class RemuxPlan:
    def __init__(self, path: str):
        info = video_media_info_service.probe(path)
        video = info.get("video")
        self.path = path
        self.duration = float(info.get("duration") or 0)
        if not video or self.duration <= 0:
            raise ValueError("读不出视频信息")
        matroska = str(info.get("container") or "").startswith("matroska")
        codec = video.get("codec")
        self.boundaries: List[float] = []
        # 苹果不支持 10 位的 H.264
        if matroska and (codec == "hevc" or (codec == "h264" and "10" not in str(video.get("pix_fmt") or ""))):
            try:
                self.boundaries = group_boundaries(matroska_keyframes(path), self.duration)
            except (OSError, ValueError) as exc:
                error_logger.warning(f"读取 mkv 索引失败 {path}: {exc}")
        self.copy = bool(self.boundaries)
        self.video_index = int(video["index"])
        self.hevc = codec == "hevc"
        if not self.copy:
            count = max(1, int((self.duration - 1) // SEGMENT_SECONDS) + 1)
            self.boundaries = [i * SEGMENT_SECONDS for i in range(count)]
        audio = info.get("audio") or []
        chosen = next((a for a in audio if a.get("default")), audio[0] if audio else None)
        self.audio_index = int(chosen["index"]) if chosen else -1
        self.copy_audio = bool(chosen) and matroska and chosen.get("codec") == "aac"

    def playlist(self, prefix: str, query: str) -> str:
        ends = self.boundaries[1:] + [self.duration]
        durations = [end - start for start, end in zip(self.boundaries, ends)]
        lines = ["#EXTM3U", "#EXT-X-VERSION:7", f"#EXT-X-TARGETDURATION:{int(max(durations)) + 1}",
                 "#EXT-X-PLAYLIST-TYPE:VOD", "#EXT-X-INDEPENDENT-SEGMENTS", f'#EXT-X-MAP:URI="{prefix}init.mp4{query}"']
        for index, seconds in enumerate(durations):
            lines += [f"#EXTINF:{seconds:.3f},", f"{prefix}{index}.m4s{query}"]
        return "\n".join(lines + ["#EXT-X-ENDLIST", ""])

    def command(self, ffmpeg: str, index: int) -> List[str]:
        start = self.boundaries[index]
        args = [ffmpeg, "-hide_banner", "-loglevel", "error", "-nostdin", "-copyts"]
        if start > 0:
            args += ["-ss", f"{start:.3f}"]
        args += ["-i", self.path, "-map", f"0:{self.video_index}"]
        if self.audio_index >= 0:
            args += ["-map", f"0:{self.audio_index}"]
        args += ["-sn", "-dn", "-map_chapters", "-1", "-map_metadata", "-1"]
        if self.copy:
            args += ["-c:v", "copy"] + (["-tag:v", "hvc1"] if self.hevc else [])
        else:
            args += ["-pix_fmt", "yuv420p", "-bf", "0", "-force_key_frames", f"expr:gte(t,{start:.3f}+n_forced*{SEGMENT_SECONDS})"]
            if nvenc_available(ffmpeg):
                args += ["-c:v", "h264_nvenc", "-preset", "p5", "-cq", "21", "-b:v", "0", "-forced-idr", "1"]
            else:
                args += ["-c:v", "libx264", "-preset", "veryfast", "-crf", "20"]
        if self.audio_index >= 0:
            args += ["-c:a", "copy"] if self.copy_audio else ["-c:a", "aac", "-b:a", "192k", "-ac", "2"]
        return args + ["-output_ts_offset", str(TIMESTAMP_OFFSET), "-max_muxing_queue_size", "4096",
                       "-movflags", "+frag_keyframe+empty_moov+default_base_moof+frag_discont",
                       "-use_editlist", "0", "-avoid_negative_ts", "disabled", "-f", "mp4", "pipe:1"]


_nvenc: Optional[bool] = None


def nvenc_available(ffmpeg: str) -> bool:
    global _nvenc
    if _nvenc is None:
        try:
            _nvenc = subprocess.run(
                [ffmpeg, "-v", "quiet", "-f", "lavfi", "-i", "color=s=640x360:d=0.2", "-c:v", "h264_nvenc", "-f", "null", "-"],
                timeout=20, check=False, capture_output=True, creationflags=_NO_WINDOW,
            ).returncode == 0
        except (OSError, subprocess.SubprocessError):
            _nvenc = False
    return _nvenc


# ---------- 拆 ffmpeg 输出的 fMP4


def _read_exact(stream: BinaryIO, size: int) -> bytes:
    data = bytearray()
    while len(data) < size:
        chunk = stream.read(size - len(data))
        if not chunk:
            raise EOFError
        data += chunk
    return bytes(data)


def read_box(stream: BinaryIO) -> Tuple[bytes, bytes]:
    """读一个完整的盒子：(类型, 整个盒子)。"""
    header = _read_exact(stream, 8)
    size, kind = struct.unpack(">I4s", header)
    if size == 1:
        header += _read_exact(stream, 8)
        size = struct.unpack(">Q", header[8:])[0]
    return kind, header + _read_exact(stream, size - len(header))


def _children(data: bytes, start: int = 8) -> Iterator[Tuple[bytes, bytes]]:
    position = start
    while position + 8 <= len(data):
        size, kind = struct.unpack_from(">I4s", data, position)
        if size < 8:
            return
        yield kind, data[position:position + size]
        position += size


def _child(data: bytes, *path: bytes) -> bytes:
    for name in path:
        data = next((box for kind, box in _children(data) if kind == name), b"")
    return data


def video_track(moov: bytes) -> Tuple[int, int]:
    """(视频轨编号, 时间单位)"""
    for kind, trak in _children(moov):
        if kind == b"trak" and _child(trak, b"mdia", b"hdlr")[16:20] == b"vide":
            tkhd, mdhd = _child(trak, b"tkhd"), _child(trak, b"mdia", b"mdhd")
            return (struct.unpack_from(">I", tkhd, 28 if tkhd[8] else 20)[0],
                    struct.unpack_from(">I", mdhd, 28 if mdhd[8] else 20)[0])
    raise ValueError("没有视频轨")


def fragment_time(moof: bytes, track: int, timescale: int) -> Optional[float]:
    """这一片里第一帧画面的显示时间；没有画面返回 None。"""
    for kind, traf in _children(moof):
        if kind != b"traf" or struct.unpack_from(">I", _child(traf, b"tfhd"), 12)[0] != track:
            continue
        tfdt, trun = _child(traf, b"tfdt"), _child(traf, b"trun")
        if not tfdt or not trun:
            return None
        ticks = struct.unpack_from(">Q" if tfdt[8] else ">I", tfdt, 12)[0]
        flags = struct.unpack_from(">I", trun, 8)[0] & 0xFFFFFF
        offset = 16 + (4 if flags & 0x1 else 0) + (4 if flags & 0x4 else 0)
        if flags & 0x800:
            offset += sum(4 for bit in (0x100, 0x200, 0x400) if flags & bit)
            ticks += struct.unpack_from(">i", trun, offset)[0]
        return ticks / timescale
    return None


# ---------- 一个视频的转换过程


class RemuxSession:
    def __init__(self, plan: RemuxPlan, folder: str, on_segment=lambda: None):
        self.plan = plan
        self.folder = folder
        self.last_access = time.monotonic()
        self._on_segment = on_segment
        self._cond = threading.Condition()
        self._proc: Optional[subprocess.Popen] = None
        self._generation = 0
        self._current = -1
        self._wanted = 0
        os.makedirs(folder, exist_ok=True)

    def init_path(self) -> str:
        return os.path.join(self.folder, "init.mp4")

    def segment_path(self, index: int) -> str:
        return os.path.join(self.folder, f"{index}.m4s")

    def get_init(self) -> Optional[str]:
        return self._get(self.init_path(), 0)

    def get_segment(self, index: int) -> Optional[str]:
        if not 0 <= index < len(self.plan.boundaries):
            return None
        return self._get(self.segment_path(index), index)

    def _get(self, path: str, index: int) -> Optional[str]:
        is_init = path == self.init_path()
        deadline = time.monotonic() + SEGMENT_WAIT_SECONDS
        with self._cond:
            self.last_access = time.monotonic()
            if not is_init:
                self._wanted = index
                self._cond.notify_all()
            if os.path.isfile(path):
                return path
            if not (self._proc and (is_init or self._current <= index <= self._current + 2)):
                self._start(index)
            generation = self._generation
            while not os.path.isfile(path):
                remaining = deadline - time.monotonic()
                # 中途被别的请求改到另一个位置、或者 ffmpeg 已经结束，就不用等了
                if remaining <= 0 or generation != self._generation or not self._proc:
                    break
                self._cond.wait(min(remaining, 1))
            return path if os.path.isfile(path) else None

    def _start(self, index: int) -> None:
        self._kill()
        ffmpeg = resolve_ffmpeg_path()
        if not ffmpeg:
            raise RuntimeError("找不到 ffmpeg")
        self._current = self._wanted = index
        with open(os.path.join(self.folder, "ffmpeg.log"), "wb") as log:
            self._proc = subprocess.Popen(
                self.plan.command(ffmpeg, index), stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=log,
                creationflags=_NO_WINDOW,
            )
        threading.Thread(target=self._read, args=(self._proc, self._generation, index), daemon=True).start()

    def _kill(self) -> None:
        self._generation += 1
        if self._proc:
            self._proc.kill()
            self._proc = None
        self._cond.notify_all()

    def stop(self) -> None:
        with self._cond:
            self._kill()

    @property
    def running(self) -> bool:
        return self._proc is not None

    def _read(self, proc: subprocess.Popen, generation: int, first: int) -> None:
        index = first
        part = os.path.join(self.folder, f"{generation}.part")
        out = None
        try:
            head = b""
            track, timescale = 0, 1
            moof = b""
            while True:
                try:
                    kind, box = read_box(proc.stdout)
                except EOFError:
                    break
                if kind in (b"ftyp", b"moov"):
                    head += box
                    if kind == b"moov":
                        track, timescale = video_track(box)
                        self._publish(generation, head, self.init_path())
                elif kind == b"moof":
                    moof = box
                elif kind == b"mdat" and moof:
                    shown = fragment_time(moof, track, timescale)
                    target = index
                    if shown is not None:
                        target = bisect.bisect_right(self.plan.boundaries, shown - TIMESTAMP_OFFSET + 0.02) - 1
                        # 原样搬运时 ffmpeg 会从更早的关键帧开始，多出来的不要
                        if target < first:
                            moof = b""
                            continue
                    if target > index and out:
                        out.close()
                        out = None
                        if not self._finish(generation, part, index, target):
                            return
                    index = max(index, target)
                    if out is None:
                        out = open(part, "wb")
                    out.write(moof + box)
                    moof = b""
            # 读完了；被杀掉的不算，最后一段可能不完整
            if out and proc.wait(timeout=10) == 0:
                out.close()
                out = None
                self._finish(generation, part, index, index + 1)
        except Exception as exc:  # noqa: BLE001
            if generation == self._generation:
                error_logger.error(f"视频换封装失败 {self.plan.path}: {exc}")
        finally:
            if out:
                out.close()
            proc.kill()
            proc.stdout.close()
            proc.wait()
            try:
                os.remove(part)
            except OSError:
                pass
            with self._cond:
                if generation == self._generation:
                    self._proc = None
                    self._log_failure(proc.returncode)
                self._cond.notify_all()

    def _log_failure(self, code: int) -> None:
        if code == 0:
            return
        try:
            with open(os.path.join(self.folder, "ffmpeg.log"), encoding="utf-8", errors="replace") as log:
                error_logger.error(f"视频换封装失败 {self.plan.path}: {log.read()[-800:]}")
        except OSError:
            pass

    def _publish(self, generation: int, data: bytes, path: str) -> None:
        with self._cond:
            if generation == self._generation and not os.path.isfile(path):
                with open(path + ".tmp", "wb") as out:
                    out.write(data)
                os.replace(path + ".tmp", path)
            self._cond.notify_all()

    def _finish(self, generation: int, part: str, index: int, following: int) -> bool:
        """写好一段；准备得够多了就在这里等，ffmpeg 的输出没人读会自己停住。"""
        with self._cond:
            if generation != self._generation:
                return False
            path = self.segment_path(index)
            if not os.path.isfile(path):
                os.replace(part, path)
            self._current = following
            self._cond.notify_all()
            self._on_segment()
            while generation == self._generation and self._current > self._wanted + AHEAD_SEGMENTS:
                self._cond.wait(5)
            return generation == self._generation


class VideoRemuxService:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._sessions: Dict[str, RemuxSession] = {}
        self._reaper: Optional[threading.Thread] = None
        self._roots: set = set()

    @staticmethod
    def supported() -> bool:
        return bool(resolve_ffmpeg_path())

    def session(self, path: str) -> RemuxSession:
        key = storyboard_key(path)
        with self._lock:
            existing = self._sessions.get(key)
            if existing:
                existing.last_access = time.monotonic()
                return existing
            # 缓存目录跟当前空间有关，后台线程里取不到，所以在这里定下来
            root = remux_root()
            if root not in self._roots:
                self._roots.add(root)
                # 上次退出时没来得及删的
                shutil.rmtree(root, ignore_errors=True)
            if self._reaper is None:
                atexit.register(self.stop_all)
                self._reaper = threading.Thread(target=self._reap_loop, daemon=True)
                self._reaper.start()
            created = RemuxSession(RemuxPlan(path), os.path.join(root, key), self._trim)
            self._sessions[key] = created
            return created

    def playlist(self, path: str, prefix: str, query: str) -> str:
        return self.session(path).plan.playlist(prefix, query)

    def stop_all(self) -> None:
        for session in list(self._sessions.values()):
            session.stop()

    def reap(self, now: Optional[float] = None) -> None:
        now = time.monotonic() if now is None else now
        with self._lock:
            for key, session in list(self._sessions.items()):
                idle = now - session.last_access
                if idle > IDLE_STOP_SECONDS and session.running:
                    session.stop()
                if idle > IDLE_DELETE_SECONDS:
                    del self._sessions[key]
                    shutil.rmtree(session.folder, ignore_errors=True)

    def _reap_loop(self) -> None:
        while True:
            time.sleep(15)
            try:
                self.reap()
            except Exception as exc:  # noqa: BLE001
                error_logger.error(f"清理换封装缓存失败: {exc}")

    def _trim(self) -> None:
        """总量超过上限时，从最早的分段删起。"""
        files: List[Any] = []
        for session in list(self._sessions.values()):
            for name in os.listdir(session.folder):
                if name.endswith(".m4s"):
                    path = os.path.join(session.folder, name)
                    try:
                        stat = os.stat(path)
                    except OSError:
                        continue
                    files.append((stat.st_mtime, stat.st_size, path))
        total = sum(item[1] for item in files)
        # 刚写好的几段手机马上要用，不删
        for _, size, path in sorted(files)[:-(AHEAD_SEGMENTS + 2)]:
            if total <= MAX_CACHE_BYTES:
                return
            try:
                os.remove(path)
                total -= size
            except OSError:
                # 正在传给手机，下次再删
                pass


video_remux_service = VideoRemuxService()
