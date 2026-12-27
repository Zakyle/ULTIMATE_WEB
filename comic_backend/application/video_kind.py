"""视频分类：影片 / 普通视频。

- 影片（video_kind 为空）：按番号联网补全资料，同番号的文件并到一起
- 普通视频（general）：没有网络资料，永远不联网；番号留空，所有按番号的补全、去重、合并自然不会碰它

普通视频按文件夹浏览：library_folder 存「同步文件夹名/子文件夹」，用 / 分隔，导入时定下来。
"""
from __future__ import annotations

import os
import re
from typing import Any, Dict, Iterable, List

MOVIE = "movie"
GENERAL = "general"

DURATIONS = {"short": (0, 300), "medium": (300, 1800), "long": (1800, None)}
RESOLUTIONS = {"sd": (0, 700), "720p": (700, 1000), "1080p": (1000, 1400), "2k": (1400, 2000), "4k": (2000, None)}
ORIENTATIONS = ("landscape", "portrait")


def _get(item: Any, key: str) -> Any:
    return item.get(key) if isinstance(item, dict) else getattr(item, key, None)


def normalize_kind(value: Any) -> str:
    """存库用：普通视频存 general，影片存空串。"""
    return GENERAL if str(value or "").strip().lower() == GENERAL else ""


def is_general(item: Any) -> bool:
    return normalize_kind(_get(item, "video_kind")) == GENERAL


def normalize_folder(value: Any) -> str:
    return "/".join(part.strip() for part in re.split(r"[\\/]+", str(value or "")) if part.strip())


def in_folder(folder: Any, parent: str, *, direct: bool = False) -> bool:
    current = normalize_folder(folder)
    if current == parent:
        return True
    return not direct and (not parent or current.startswith(f"{parent}/"))


def is_path_inside(path: str, root: str) -> bool:
    if not path or not root:
        return False
    target = os.path.normcase(os.path.abspath(path))
    base = os.path.normcase(os.path.abspath(root))
    return target == base or target.startswith(base.rstrip("\\/") + os.sep)


def folder_for(directory: str, roots: Iterable[str] = ()) -> str:
    """文件所在目录 → 库里显示的文件夹。在某个根目录里就从根目录名开始，否则只取所在目录名。"""
    directory = os.path.abspath(str(directory or ""))
    inside = [os.path.abspath(root) for root in roots if root and is_path_inside(directory, root)]
    root = max(inside, key=len) if inside else directory
    name = os.path.basename(root.rstrip("\\/")) or os.path.splitdrive(root)[0] or root
    relative = os.path.relpath(directory, root)
    return normalize_folder(name if relative == "." else f"{name}/{relative}")


def media_fields(info: Dict[str, Any]) -> Dict[str, Any]:
    """从视频信息里取时长和显示尺寸（手机竖拍的视频带旋转标记，宽高要对调）。"""
    video = info.get("video") or {}
    width, height = int(video.get("width") or 0), int(video.get("height") or 0)
    if int(info.get("rotation") or 0) % 180:
        width, height = height, width
    return {"media_duration": round(float(info.get("duration") or 0), 1), "media_width": width, "media_height": height}


def _pick(values: Iterable[Any] | None, allowed: Iterable[str]) -> List[str]:
    chosen = {str(value or "").strip().lower() for value in values or []}
    return [name for name in allowed if name in chosen]


def _in_range(value: float, bounds: tuple) -> bool:
    low, high = bounds
    return value > 0 and value >= low and (high is None or value < high)


def normalize_filter(raw: Dict[str, Any] | None) -> Dict[str, Any]:
    """列表接口传来的分类条件；没有任何条件时返回空字典。"""
    raw = raw or {}
    kind = str(raw.get("kind") or "").strip().lower()
    result: Dict[str, Any] = {}
    if kind in (MOVIE, GENERAL):
        result["kind"] = kind
    folder = normalize_folder(raw.get("folder"))
    if folder:
        result["folder"] = folder
    if raw.get("folder_direct"):
        result["folder_direct"] = True
    for key, allowed in (("durations", DURATIONS), ("resolutions", RESOLUTIONS), ("orientations", ORIENTATIONS)):
        chosen = _pick(raw.get(key), allowed)
        if chosen:
            result[key] = chosen
    return result


def matches(item: Any, condition: Dict[str, Any]) -> bool:
    if not condition:
        return True
    kind = condition.get("kind")
    if kind and is_general(item) != (kind == GENERAL):
        return False
    if condition.get("folder") or condition.get("folder_direct"):
        if not in_folder(
            _get(item, "library_folder"), condition.get("folder", ""), direct=bool(condition.get("folder_direct"))
        ):
            return False
    width, height = float(_get(item, "media_width") or 0), float(_get(item, "media_height") or 0)
    duration = float(_get(item, "media_duration") or 0)
    if condition.get("durations") and not any(_in_range(duration, DURATIONS[n]) for n in condition["durations"]):
        return False
    if condition.get("resolutions"):
        # 按短边算：竖屏 1080×1920 也是 1080p
        if not any(_in_range(min(width, height), RESOLUTIONS[n]) for n in condition["resolutions"]):
            return False
    if condition.get("orientations"):
        if not width or not height or ("portrait" if height > width else "landscape") not in condition["orientations"]:
            return False
    return True


def list_folders(items: Iterable[Any], parent: str = "") -> List[Dict[str, Any]]:
    """parent 下一级的文件夹：名字、含子文件夹的视频数和总大小、最多 4 个用来拼封面的视频。"""
    parent = normalize_folder(parent)
    prefix = f"{parent}/" if parent else ""
    folders: Dict[str, Dict[str, Any]] = {}
    for item in items:
        folder = normalize_folder(_get(item, "library_folder"))
        if not folder.startswith(prefix) or folder == parent:
            continue
        name = folder[len(prefix):].split("/", 1)[0]
        entry = folders.setdefault(name, {"name": name, "path": prefix + name, "count": 0, "size": 0, "items": []})
        entry["count"] += 1
        entry["size"] += int(_get(item, "media_size") or 0)
        if len(entry["items"]) < 4:
            entry["items"].append(item)
    return sorted(
        folders.values(),
        key=lambda entry: [int(t) if t.isdecimal() else t for t in re.split(r"(\d+)", entry["name"].lower())],
    )
