"""本地视频的「视频信息」和外挂字幕。

- 视频信息：用 ffmpeg -i 读出容器 / 编码 / 分辨率 / 帧率 / 码率和音轨，播放器左下角和「视频信息」面板显示。
  只读文件头，很快；按「路径 + 大小 + 修改时间」缓存。
- 外挂字幕：和视频同目录、文件名以视频文件名开头的 .srt / .vtt / .ass / .ssa
  （如 abc.mp4 旁边的 abc.srt、abc.chs.ass），统一转成 WebVTT 给 <track> 用。
"""
from __future__ import annotations

import os
import re
import subprocess
import sys
import threading
from collections import OrderedDict
from typing import Any, Dict, List, Optional

from infrastructure.logger import error_logger

from application.local_video_thumbnail_service import resolve_ffmpeg_path

SUBTITLE_EXTS = (".srt", ".vtt", ".ass", ".ssa")
MAX_SUBTITLE_BYTES = 8 * 1024 * 1024
_CACHE_LIMIT = 128

_DURATION = re.compile(r"Duration:\s*(\d+):(\d+):(\d+(?:\.\d+)?)")
_TOTAL_BITRATE = re.compile(r"Duration:.*?bitrate:\s*(\d+)\s*kb/s")
_STREAM = re.compile(r"^\s*Stream #\d+:(\d+)(?:\[[^\]]*\])?(?:\((\w+)\))?:\s*(Video|Audio|Subtitle):\s*(.*)$")
_RESOLUTION = re.compile(r"\b(\d{2,5})x(\d{2,5})\b")
_FPS = re.compile(r"([\d.]+)\s*fps")
_KBPS = re.compile(r"(\d+)\s*kb/s")
_TITLE = re.compile(r"^\s*title\s*:\s*(.+)$")

LANG_NAMES = {
    "chi": "中文", "zho": "中文", "chs": "简体中文", "cht": "繁体中文", "sc": "简体中文", "tc": "繁体中文",
    "zh": "中文", "zh-cn": "简体中文", "zh-tw": "繁体中文", "zh-hans": "简体中文", "zh-hant": "繁体中文",
    "eng": "英语", "en": "英语", "jpn": "日语", "ja": "日语", "jp": "日语", "kor": "韩语", "ko": "韩语",
}


def _lang_label(code: str) -> str:
    code = str(code or "").strip().lower()
    return LANG_NAMES.get(code, code.upper() if code and code != "und" else "")


def _first_token(text: str) -> str:
    return re.split(r"[\s,(]", text.strip(), maxsplit=1)[0].lower()


def parse_ffmpeg_info(text: str) -> Dict[str, Any]:
    """解析 ffmpeg -i 的输出（stderr）。"""
    info: Dict[str, Any] = {"duration": 0.0, "bitrate": 0, "container": "", "video": None, "audio": [], "subtitles": []}
    match = _DURATION.search(text)
    if match:
        info["duration"] = int(match.group(1)) * 3600 + int(match.group(2)) * 60 + float(match.group(3))
    match = _TOTAL_BITRATE.search(text)
    if match:
        info["bitrate"] = int(match.group(1))
    container = re.search(r"Input #0,\s*([^,]+)", text)
    if container:
        info["container"] = container.group(1).strip()

    lines = text.splitlines()
    for i, line in enumerate(lines):
        stream = _STREAM.match(line)
        if not stream:
            continue
        index, lang, kind, rest = int(stream.group(1)), stream.group(2) or "", stream.group(3), stream.group(4)
        # 紧跟的 Metadata 里可能有 title
        title = ""
        for follow in lines[i + 1:i + 6]:
            if _STREAM.match(follow):
                break
            t = _TITLE.match(follow)
            if t:
                title = t.group(1).strip()
                break
        codec = _first_token(rest)
        kbps = _KBPS.search(rest)
        if kind == "Video":
            if info["video"] is not None or "attached pic" in rest:
                continue  # 只取第一路真正的视频（封面图也算 Video 流）
            res = _RESOLUTION.search(rest)
            fps = _FPS.search(rest)
            info["video"] = {
                "index": index,
                "codec": codec,
                "width": int(res.group(1)) if res else 0,
                "height": int(res.group(2)) if res else 0,
                "fps": round(float(fps.group(1)), 3) if fps else 0,
                "bitrate": int(kbps.group(1)) if kbps else 0,
                "hdr": "bt2020" in rest or "smpte2084" in rest or "arib-std-b67" in rest,
            }
        elif kind == "Audio":
            channels = re.search(r"\b(mono|stereo|[0-9.]+\(?[a-z]*\)?\s*channels|5\.1|7\.1)\b", rest)
            rate = re.search(r"(\d+)\s*Hz", rest)
            info["audio"].append({
                "index": index,
                "codec": codec,
                "lang": lang,
                "language": _lang_label(lang),
                "title": title,
                "channels": channels.group(1) if channels else "",
                "sample_rate": int(rate.group(1)) if rate else 0,
                "bitrate": int(kbps.group(1)) if kbps else 0,
                "default": "(default)" in rest,
            })
        else:
            info["subtitles"].append({
                "index": index, "codec": codec, "lang": lang, "language": _lang_label(lang), "title": title,
            })
    return info


class VideoMediaInfoService:
    def __init__(self) -> None:
        self._cache: "OrderedDict[str, Dict[str, Any]]" = OrderedDict()
        self._lock = threading.Lock()

    @staticmethod
    def _cache_key(path: str) -> str:
        stat = os.stat(path)
        return f"{os.path.normcase(os.path.abspath(path))}|{stat.st_size}|{int(stat.st_mtime)}"

    def probe(self, path: str) -> Dict[str, Any]:
        key = self._cache_key(path)
        with self._lock:
            if key in self._cache:
                self._cache.move_to_end(key)
                return self._cache[key]
        info: Dict[str, Any]
        ffmpeg = resolve_ffmpeg_path()
        if not ffmpeg:
            info = {"available": False}
        else:
            kwargs: Dict[str, Any] = {}
            if sys.platform == "win32":
                kwargs["creationflags"] = getattr(subprocess, "CREATE_NO_WINDOW", 0)
            try:
                completed = subprocess.run(
                    [ffmpeg, "-hide_banner", "-i", os.path.abspath(path)],
                    capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=20, check=False,
                    **kwargs,
                )
                info = parse_ffmpeg_info((completed.stderr or "") + "\n" + (completed.stdout or ""))
                info["available"] = True
            except Exception as exc:  # noqa: BLE001
                error_logger.error(f"读取视频信息失败: {path}: {exc}")
                info = {"available": False}
        info["size"] = os.path.getsize(path)
        info["file_name"] = os.path.basename(path)
        if not info.get("bitrate") and info.get("duration"):
            info["bitrate"] = int(info["size"] * 8 / 1000 / info["duration"])
        with self._lock:
            self._cache[key] = info
            while len(self._cache) > _CACHE_LIMIT:
                self._cache.popitem(last=False)
        return info

    # ---------- 外挂字幕

    @staticmethod
    def find_subtitles(video_path: str) -> List[Dict[str, Any]]:
        folder = os.path.dirname(os.path.abspath(video_path))
        stem = os.path.splitext(os.path.basename(video_path))[0].lower()
        try:
            names = sorted(os.listdir(folder))
        except OSError:
            return []
        found: List[Dict[str, Any]] = []
        for name in names:
            base, ext = os.path.splitext(name)
            if ext.lower() not in SUBTITLE_EXTS or not base.lower().startswith(stem):
                continue
            full = os.path.join(folder, name)
            if not os.path.isfile(full) or os.path.getsize(full) > MAX_SUBTITLE_BYTES:
                continue
            # abc.chs.srt -> 语言标记 chs
            tag = base[len(stem):].strip(" ._-[]()")
            label = _lang_label(tag) or tag or "字幕"
            found.append({"index": len(found), "name": name, "label": label, "format": ext.lower().lstrip("."), "path": full})
        return found

    def subtitle_vtt(self, video_path: str, index: int) -> Optional[str]:
        subs = self.find_subtitles(video_path)
        if index < 0 or index >= len(subs):
            return None
        sub = subs[index]
        text = read_text(sub["path"])
        return to_vtt(text, sub["format"])


def read_text(path: str) -> str:
    with open(path, "rb") as handle:
        raw = handle.read(MAX_SUBTITLE_BYTES)
    if raw.startswith((b"\xff\xfe", b"\xfe\xff")):
        return raw.decode("utf-16", errors="replace")
    for encoding in ("utf-8-sig", "gb18030", "big5", "shift_jis"):
        try:
            return raw.decode(encoding)
        except UnicodeDecodeError:
            continue
    return raw.decode("utf-8", errors="replace")


def _srt_to_vtt(text: str) -> str:
    body = re.sub(r"(\d{1,2}:\d{2}:\d{2}),(\d{1,3})", r"\1.\2", text.replace("\r\n", "\n").replace("\r", "\n"))
    # 去掉序号行（单独一行的数字后面紧跟时间轴）
    body = re.sub(r"(?m)^\d+\s*\n(?=\d{1,2}:\d{2}:\d{2}\.\d+\s*-->)", "", body)
    return "WEBVTT\n\n" + body.strip() + "\n"


def _ass_time(value: str) -> str:
    h, m, rest = value.strip().split(":")
    s, cs = (rest.split(".") + ["0"])[:2]
    return f"{int(h):02d}:{int(m):02d}:{int(s):02d}.{int(cs.ljust(2, '0')[:2]) * 10:03d}"


def _ass_to_vtt(text: str) -> str:
    cues: List[str] = []
    fields: List[str] = []
    in_events = False
    for line in text.replace("\r\n", "\n").split("\n"):
        stripped = line.strip()
        if stripped.startswith("["):
            in_events = stripped.lower() == "[events]"
            continue
        if not in_events:
            continue
        if stripped.lower().startswith("format:"):
            fields = [f.strip().lower() for f in stripped[7:].split(",")]
            continue
        if not stripped.lower().startswith("dialogue:") or not fields:
            continue
        parts = stripped[9:].split(",", len(fields) - 1)
        if len(parts) < len(fields):
            continue
        row = dict(zip(fields, parts))
        content = re.sub(r"\{[^}]*\}", "", row.get("text", ""))  # 去掉 {\pos(...)} 之类的特效标签
        content = content.replace("\\N", "\n").replace("\\n", "\n").replace("\\h", " ").strip()
        if not content:
            continue
        try:
            cues.append(f"{_ass_time(row['start'])} --> {_ass_time(row['end'])}\n{content}")
        except (KeyError, ValueError):
            continue
    return "WEBVTT\n\n" + "\n\n".join(cues) + "\n"


def to_vtt(text: str, fmt: str) -> str:
    fmt = (fmt or "").lower()
    if fmt == "vtt" or text.lstrip("﻿").startswith("WEBVTT"):
        return text.lstrip("﻿")
    if fmt in ("ass", "ssa"):
        return _ass_to_vtt(text)
    return _srt_to_vtt(text)


video_media_info_service = VideoMediaInfoService()
