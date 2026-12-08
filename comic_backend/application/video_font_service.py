"""特效字幕（ASS）要用的字体：按字幕里写的字体名，依次在视频内嵌的字体、视频旁边的字体文件夹、电脑已安装的字体里找。"""
from __future__ import annotations

import hashlib
import os
import struct
import subprocess
import sys
import threading
from typing import Any, Dict, Iterable, List, Optional

from core.constants import VIDEO_CACHE_DIR
from infrastructure.logger import error_logger

from application.local_video_thumbnail_service import resolve_ffmpeg_path
from application.video_media_info_service import video_media_info_service

FONT_EXTS = (".ttf", ".otf", ".ttc", ".otc")
FONT_DIRS = ("fonts", "font", "字体")
# 字幕里的字体找不到、或字体里缺字时用；不用可变字体（默认是最细的一档）
DEFAULT_FAMILIES = ("microsoft yahei", "source han sans sc", "source han sans cn", "noto sans cjk sc", "simhei", "microsoft jhenghei")
MAX_FONT_BYTES = 80 * 1024 * 1024
# 1 家族名、4 全名、6 PostScript 名、16 排版家族名
_NAME_IDS = (1, 4, 6, 16)


def _read_face(handle, offset: int) -> Optional[Dict[str, Any]]:
    handle.seek(offset)
    head = handle.read(12)
    if len(head) < 12 or head[:4] not in (b"\x00\x01\x00\x00", b"OTTO", b"true"):
        return None
    tables = {}
    for _ in range(struct.unpack(">H", head[4:6])[0]):
        record = handle.read(16)
        tables[record[:4]] = struct.unpack(">II", record[8:16])
    if b"name" not in tables:
        return None
    start, length = tables[b"name"]
    handle.seek(start)
    data = handle.read(min(length, 1 << 20))
    count, strings = struct.unpack(">HH", data[2:6])
    names = set()
    for i in range(count):
        platform, encoding, _lang, name_id, size, at = struct.unpack(">6H", data[6 + i * 12:18 + i * 12])
        if name_id not in _NAME_IDS:
            continue
        raw = data[strings + at:strings + at + size]
        if platform in (0, 3):
            # 微软平台的 GBK / Big5 编码（老字体）
            codec = {3: "gb18030", 4: "big5"}.get(encoding, "utf-16-be") if platform == 3 else "utf-16-be"
            if codec != "utf-16-be":
                raw = raw.replace(b"\x00", b"")
        else:
            codec = "mac-roman"
        names.add(raw.decode(codec, errors="ignore").strip().lower())
    weight = 400
    if b"OS/2" in tables:
        handle.seek(tables[b"OS/2"][0] + 4)
        weight = struct.unpack(">H", handle.read(2))[0]
    return {"names": names - {""}, "weight": weight, "variable": b"fvar" in tables}


def read_font(path: str) -> Optional[Dict[str, Any]]:
    """{names, weight, variable}，名字都是小写；读不懂的返回 None。"""
    try:
        with open(path, "rb") as handle:
            head = handle.read(12)
            if head[:4] == b"ttcf":
                count = min(struct.unpack(">I", head[8:12])[0], 64)
                offsets = struct.unpack(f">{count}I", handle.read(4 * count))
            else:
                offsets = (0,)
            faces = [face for face in (_read_face(handle, offset) for offset in offsets) if face]
    except (OSError, struct.error):
        return None
    if not faces:
        return None
    return {"names": set().union(*(f["names"] for f in faces)), "weight": faces[0]["weight"],
            "variable": any(f["variable"] for f in faces)}


def system_font_dirs() -> List[str]:
    home = os.path.expanduser("~")
    if sys.platform == "win32":
        return [os.path.join(os.environ.get("WINDIR", r"C:\Windows"), "Fonts"),
                os.path.join(os.environ.get("LOCALAPPDATA", home), "Microsoft", "Windows", "Fonts")]
    return ["/usr/share/fonts", "/usr/local/share/fonts", "/system/fonts", "/System/Library/Fonts", "/Library/Fonts",
            os.path.join(home, ".fonts"), os.path.join(home, ".local/share/fonts"), os.path.join(home, "Library/Fonts")]


def _font_files(folders: Iterable[str]) -> List[str]:
    found = []
    for folder in folders:
        for root, _dirs, names in os.walk(folder):
            found += [os.path.join(root, name) for name in names if name.lower().endswith(FONT_EXTS)]
    return found


class VideoFontService:
    def __init__(self) -> None:
        self._lock = threading.Lock()
        self._faces: Dict[str, Optional[Dict[str, Any]]] = {}
        self._paths: Dict[str, str] = {}
        self._system: Optional[List[str]] = None

    def find(self, names: Iterable[str], video_path: str = "", bold: bool = False) -> Dict[str, Any]:
        """返回 {fonts: [{id, name, size}], default}。default：找不到字体、缺字时用哪个。"""
        chosen: List[str] = []
        groups = [self._attached(video_path) + self._beside(video_path)] if video_path else []
        groups.append(self._installed())
        for name in dict.fromkeys(str(n).strip().lstrip("@").lower() for n in names):
            for files in groups:
                picked = self._pick(name, files, bold)
                if picked:
                    chosen += picked
                    break
        default = ""
        for family in DEFAULT_FAMILIES:
            files = [f for f in self._pick(family, self._installed(), False) if not self._face(f)["variable"]]
            if files:
                default = family
                chosen += files
                break
        return {"fonts": [self._entry(path) for path in dict.fromkeys(chosen)], "default": default}

    def path(self, font_id: str) -> Optional[str]:
        path = self._paths.get(font_id)
        return path if path and os.path.isfile(path) else None

    def _entry(self, path: str) -> Dict[str, Any]:
        stat = os.stat(path)
        font_id = hashlib.sha1(f"{path}|{stat.st_size}|{int(stat.st_mtime)}".encode("utf-8")).hexdigest()
        self._paths[font_id] = path
        return {"id": font_id, "name": os.path.basename(path), "size": stat.st_size}

    def _face(self, path: str) -> Optional[Dict[str, Any]]:
        if path not in self._faces:
            self._faces[path] = read_font(path)
        return self._faces[path]

    def _pick(self, name: str, files: List[str], bold: bool) -> List[str]:
        """同一个字体有好几档粗细时只要常规的，字幕里用到粗体再加一个粗的。"""
        matched = [f for f in files if (face := self._face(f)) and name in face["names"]]
        if not matched:
            return []
        picked = [min(matched, key=lambda f: abs(self._face(f)["weight"] - 400))]
        if bold:
            picked.append(min(matched, key=lambda f: abs(self._face(f)["weight"] - 700)))
        return picked

    def _installed(self) -> List[str]:
        with self._lock:
            if self._system is None:
                self._system = [f for f in _font_files(system_font_dirs()) if os.path.getsize(f) <= MAX_FONT_BYTES]
            return self._system

    @staticmethod
    def _beside(video_path: str) -> List[str]:
        folder = os.path.dirname(os.path.abspath(video_path))
        try:
            return _font_files(os.path.join(folder, name) for name in os.listdir(folder) if name.lower() in FONT_DIRS)
        except OSError:
            return []

    def _attached(self, video_path: str) -> List[str]:
        attachments = video_media_info_service.probe(video_path).get("fonts") or []
        if not attachments:
            return []
        key = video_media_info_service.cache_id(video_path)
        folder = os.path.join(str(VIDEO_CACHE_DIR), "subtitles", key, "fonts")
        # 文件名用流序号，不用视频里写的名字（可能带路径）
        targets = {item["index"]: os.path.join(folder, f"{item['index']}{item['ext']}") for item in attachments}
        missing = {index: path for index, path in targets.items() if not os.path.isfile(path)}
        if missing:
            os.makedirs(folder, exist_ok=True)
            command = [resolve_ffmpeg_path(), "-hide_banner", "-loglevel", "error", "-nostdin", "-y"]
            for index, path in missing.items():
                command += [f"-dump_attachment:{index}", path]
            kwargs: Dict[str, Any] = {}
            if sys.platform == "win32":
                kwargs["creationflags"] = getattr(subprocess, "CREATE_NO_WINDOW", 0)
            try:
                # 没有输出文件，ffmpeg 一定报错退出，看文件在不在就行
                subprocess.run(command + ["-i", os.path.abspath(video_path)], capture_output=True, timeout=60, check=False, **kwargs)
            except Exception as exc:  # noqa: BLE001
                error_logger.error(f"提取视频里的字体失败: {video_path}: {exc}")
        return [path for path in targets.values() if os.path.isfile(path)]


video_font_service = VideoFontService()
