from __future__ import annotations

import base64
import json
import os
import shutil
import threading
import time
from typing import Any, Dict, Iterable, List, Sequence, Tuple

from application.persisted_content_metadata import resolve_data_relative_path
from core.constants import (
    CACHE_ROOT_DIR,
    COMIC_DIR,
    COMIC_RECOMMENDATION_CACHE_DIR,
    DATA_DIR,
    LOCAL_PICTURES_DIR,
    LOGS_DIR,
    META_DIR,
    RECOMMENDATION_CACHE_DIR,
    STATIC_DIR,
    VIDEO_DIR,
    VIDEO_RECOMMENDATION_CACHE_DIR,
)
from core.host_platform_fallback import infer_existing_host_comic_dir
from infrastructure.logger import error_logger
from infrastructure.persistence.repositories import (
    ComicJsonRepository,
    RecommendationJsonRepository,
    VideoJsonRepository,
    VideoRecommendationJsonRepository,
)
from infrastructure.recommendation_cache_manager import recommendation_cache_manager


_USAGE_CACHE_TTL_SECONDS = 20.0
_usage_cache_lock = threading.Lock()
_usage_cache: Dict[str, Tuple[float, Dict[str, Any]]] = {}


def invalidate_storage_usage_cache() -> None:
    with _usage_cache_lock:
        _usage_cache.clear()
        _source_usage_cache.clear()


def format_storage_size(size_bytes: int) -> str:
    try:
        size = max(0, int(size_bytes or 0))
    except (TypeError, ValueError):
        size = 0

    units = ("B", "KB", "MB", "GB", "TB")
    value = float(size)
    unit_index = 0
    while value >= 1024 and unit_index < len(units) - 1:
        value /= 1024
        unit_index += 1

    if unit_index == 0:
        return f"{int(value)} B"
    if value >= 100:
        return f"{value:.0f} {units[unit_index]}"
    if value >= 10:
        return f"{value:.1f} {units[unit_index]}"
    return f"{value:.2f} {units[unit_index]}"


def _empty_usage(reason: str = "") -> Dict[str, Any]:
    return {
        "size_bytes": 0,
        "file_count": 0,
        "is_symlink": False,
        "excluded_reason": reason,
    }


def _is_inside_data_dir(abs_path: str) -> bool:
    if not abs_path:
        return False
    try:
        data_root = os.path.abspath(DATA_DIR)
        target = os.path.abspath(abs_path)
        return os.path.commonpath([data_root, target]) == data_root
    except Exception:
        return False


def _resolve_static_or_media_url(raw_url: str) -> str:
    url = str(raw_url or "").strip()
    if not url:
        return ""

    if url.startswith("/media/"):
        relative = url[len("/media/") :].lstrip("/").replace("/", os.sep)
        candidate = os.path.abspath(os.path.join(DATA_DIR, relative))
        return candidate if _is_inside_data_dir(candidate) else ""

    if url.startswith("/static/"):
        relative = url[len("/static/") :].lstrip("/").replace("/", os.sep)
        candidate = os.path.abspath(os.path.join(STATIC_DIR, relative))
        return candidate if _is_inside_data_dir(candidate) else ""

    return ""


def _resolve_data_candidate(raw_path: str) -> str:
    value = str(raw_path or "").strip()
    if not value:
        return ""

    if value.startswith(("http://", "https://", "blob:", "data:")):
        return ""

    url_path = _resolve_static_or_media_url(value)
    if url_path:
        return url_path

    if os.path.isabs(value):
        try:
            candidate = os.path.abspath(os.path.expandvars(os.path.expanduser(value)))
        except Exception:
            return ""
        return candidate if _is_inside_data_dir(candidate) else ""

    relative_candidate = resolve_data_relative_path(value)
    return relative_candidate if relative_candidate and _is_inside_data_dir(relative_candidate) else ""


def get_path_usage(abs_path: str) -> Dict[str, Any]:
    path = str(abs_path or "").strip()
    if not path:
        return _empty_usage("missing")

    try:
        normalized = os.path.abspath(os.path.expandvars(os.path.expanduser(path)))
    except Exception:
        return _empty_usage("invalid_path")

    if not _is_inside_data_dir(normalized):
        return _empty_usage("outside_data_dir")

    now = time.monotonic()
    cache_key = os.path.normcase(normalized)
    with _usage_cache_lock:
        cached = _usage_cache.get(cache_key)
        if cached and (now - cached[0]) <= _USAGE_CACHE_TTL_SECONDS:
            return dict(cached[1])

    usage = _calculate_path_usage(normalized)
    with _usage_cache_lock:
        _usage_cache[cache_key] = (now, dict(usage))
    return usage


def _calculate_path_usage(abs_path: str) -> Dict[str, Any]:
    if not os.path.exists(abs_path):
        return _empty_usage("missing")

    if os.path.islink(abs_path):
        usage = _empty_usage("symlink")
        usage["is_symlink"] = True
        return usage

    if os.path.isfile(abs_path):
        try:
            return {
                "size_bytes": int(os.path.getsize(abs_path)),
                "file_count": 1,
                "is_symlink": False,
                "excluded_reason": "",
            }
        except OSError:
            return _empty_usage("unreadable")

    if not os.path.isdir(abs_path):
        return _empty_usage("unsupported_path")

    file_count = 0
    total_size = 0
    skipped_symlink = False
    for dirpath, dirnames, filenames in os.walk(abs_path, followlinks=False):
        safe_dirnames = []
        for dirname in dirnames:
            child_dir = os.path.join(dirpath, dirname)
            if os.path.islink(child_dir):
                skipped_symlink = True
                continue
            safe_dirnames.append(dirname)
        dirnames[:] = safe_dirnames

        for filename in filenames:
            file_path = os.path.join(dirpath, filename)
            if os.path.islink(file_path):
                skipped_symlink = True
                continue
            if not os.path.isfile(file_path):
                continue
            try:
                total_size += int(os.path.getsize(file_path))
                file_count += 1
            except OSError:
                continue

    return {
        "size_bytes": total_size,
        "file_count": file_count,
        "is_symlink": False,
        "excluded_reason": "contains_symlink" if skipped_symlink else "",
    }


_SOURCE_USAGE_CACHE_TTL_SECONDS = 300.0
_source_usage_cache: Dict[str, Tuple[float, Dict[str, Any]]] = {}


def get_source_path_usage(abs_path: str) -> Dict[str, Any]:
    """统计 data 目录之外的真实来源（引用导入漫画的原文件夹 / 压缩包）。

    只用于详情页展示“原文件有多大”，不计入存储概览，也不会被清理。
    不跟随软连接；结果缓存 5 分钟，避免反复扫描外部大目录。
    """
    path = str(abs_path or "").strip()
    if not path:
        return _empty_usage("missing")
    try:
        normalized = os.path.abspath(os.path.expandvars(os.path.expanduser(path)))
    except Exception:
        return _empty_usage("invalid_path")

    now = time.monotonic()
    cache_key = os.path.normcase(normalized)
    with _usage_cache_lock:
        cached = _source_usage_cache.get(cache_key)
        if cached and (now - cached[0]) <= _SOURCE_USAGE_CACHE_TTL_SECONDS:
            return dict(cached[1])

    usage = _calculate_path_usage(normalized)
    with _usage_cache_lock:
        _source_usage_cache[cache_key] = (now, dict(usage))
    return usage


def _payload_from_item(item: Any) -> Dict[str, Any]:
    if isinstance(item, dict):
        return dict(item)
    payload: Dict[str, Any] = {}
    if hasattr(item, "to_dict"):
        try:
            payload = dict(item.to_dict() or {})
        except Exception:
            payload = {}
    for key in (
        "storage_size_bytes",
        "storage_size_label",
        "storage_file_count",
        "storage_size_scope",
        "storage_is_soft_ref",
        "storage_excluded_reason",
    ):
        value = getattr(item, key, None)
        if value is not None:
            payload[key] = value
    return payload


def _apply_storage_fields(item: Any, fields: Dict[str, Any]) -> Any:
    if isinstance(item, dict):
        item.update(fields)
        return item
    for key, value in fields.items():
        try:
            setattr(item, key, value)
        except Exception:
            pass
    return item


def _dedupe_parent_paths(paths: Iterable[str]) -> List[str]:
    normalized_paths: List[str] = []
    seen = set()
    for raw_path in paths or []:
        path = str(raw_path or "").strip()
        if not path:
            continue
        try:
            normalized = os.path.abspath(path)
        except Exception:
            continue
        if not _is_inside_data_dir(normalized):
            continue
        if not os.path.exists(normalized):
            continue
        key = os.path.normcase(normalized)
        if key in seen:
            continue
        seen.add(key)
        normalized_paths.append(normalized)

    normalized_paths.sort(key=lambda item: len(os.path.normcase(item)))
    deduped: List[str] = []
    for candidate in normalized_paths:
        candidate_key = os.path.normcase(candidate)
        covered = False
        for existing in deduped:
            existing_key = os.path.normcase(existing)
            try:
                if os.path.commonpath([existing_key, candidate_key]) == existing_key:
                    covered = True
                    break
            except Exception:
                continue
        if not covered:
            deduped.append(candidate)
    return deduped


def _combine_path_usage(paths: Sequence[str], fallback_reason: str = "missing") -> Dict[str, Any]:
    safe_paths = _dedupe_parent_paths(paths)
    if not safe_paths:
        return _empty_usage(fallback_reason)

    total_size = 0
    total_files = 0
    reasons = []
    symlink_skipped = False
    for path in safe_paths:
        usage = get_path_usage(path)
        total_size += int(usage.get("size_bytes") or 0)
        total_files += int(usage.get("file_count") or 0)
        reason = str(usage.get("excluded_reason") or "").strip()
        if reason:
            reasons.append(reason)
        symlink_skipped = symlink_skipped or bool(usage.get("is_symlink"))

    return {
        "size_bytes": total_size,
        "file_count": total_files,
        "is_symlink": symlink_skipped,
        "excluded_reason": ",".join(dict.fromkeys(reasons)),
    }


def _storage_fields_from_usage(
    usage: Dict[str, Any],
    *,
    path_kind: str = "",
    scope: str = "managed",
    reason: str = "",
) -> Dict[str, Any]:
    size_bytes = int(usage.get("size_bytes") or 0)
    excluded_reason = reason or str(usage.get("excluded_reason") or "").strip()
    return {
        "storage_size_bytes": size_bytes,
        "storage_size_label": format_storage_size(size_bytes),
        "storage_file_count": int(usage.get("file_count") or 0),
        "storage_path_kind": str(path_kind or "").strip(),
        "storage_size_scope": scope,
        "storage_is_soft_ref": scope == "soft_ref",
        "storage_excluded_reason": excluded_reason,
    }


def _comic_local_paths(payload: Dict[str, Any]) -> Tuple[List[str], str]:
    path_kind = str(payload.get("storage_path_kind") or "").strip()
    paths: List[str] = []

    stored_relative = str(payload.get("storage_path_relative") or "").strip()
    if stored_relative:
        paths.append(resolve_data_relative_path(stored_relative))

    comic_id = str(payload.get("id") or "").strip()
    if comic_id:
        try:
            host_dir = infer_existing_host_comic_dir(
                comic_id,
                payload,
                comic_root=COMIC_DIR,
                local_root=LOCAL_PICTURES_DIR,
            )
            if host_dir:
                paths.append(host_dir)
        except Exception:
            pass

        try:
            from utils.file_parser import file_parser

            comic_dir = file_parser._get_comic_dir(comic_id)
            if comic_dir:
                paths.append(comic_dir)
        except Exception:
            pass

    return paths, path_kind


def _comic_preview_paths(payload: Dict[str, Any]) -> Tuple[List[str], str]:
    path_kind = str(payload.get("storage_path_kind") or "").strip() or "preview_cache_dir"
    paths: List[str] = []
    stored_relative = str(payload.get("storage_path_relative") or "").strip()
    if stored_relative:
        paths.append(resolve_data_relative_path(stored_relative))

    comic_id = str(payload.get("id") or "").strip()
    if comic_id:
        try:
            paths.append(recommendation_cache_manager._get_comic_cache_dir(comic_id))
        except Exception:
            pass
    return paths, path_kind


def _video_asset_paths(payload: Dict[str, Any]) -> List[str]:
    paths: List[str] = []
    for field_name in (
        "cover_path",
        "cover_path_local",
        "preview_video_local",
        "local_video_path",
    ):
        paths.append(_resolve_data_candidate(payload.get(field_name)))

    for url in payload.get("thumbnail_images_local") or []:
        paths.append(_resolve_data_candidate(url))
    return paths


def _video_local_paths(payload: Dict[str, Any]) -> Tuple[List[str], str]:
    path_kind = str(payload.get("storage_path_kind") or "").strip()
    paths: List[str] = []

    stored_relative = str(payload.get("storage_path_relative") or "").strip()
    if stored_relative:
        paths.append(resolve_data_relative_path(stored_relative))

    local_asset_dir = str(payload.get("local_asset_dir_name") or "").strip()
    if local_asset_dir:
        paths.append(_resolve_data_candidate(local_asset_dir))

    paths.extend(_video_asset_paths(payload))
    paths.append(_resolve_data_candidate(payload.get("local_source_path")))
    return paths, path_kind


def _video_preview_paths(payload: Dict[str, Any]) -> Tuple[List[str], str]:
    path_kind = str(payload.get("storage_path_kind") or "").strip() or "preview_asset_dir"
    paths: List[str] = []
    stored_relative = str(payload.get("storage_path_relative") or "").strip()
    if stored_relative:
        paths.append(resolve_data_relative_path(stored_relative))
    paths.extend(_video_asset_paths(payload))
    return paths, path_kind


_PREVIEW_FILE_NAMES = {f"preview{ext}" for ext in (".mp4", ".webm", ".mov", ".m4v", ".m3u8")}


def _is_inside(root: str, candidate: str) -> bool:
    try:
        root_abs = os.path.normcase(os.path.abspath(root))
        cand_abs = os.path.normcase(os.path.abspath(candidate))
        return cand_abs != root_abs and os.path.commonpath([root_abs, cand_abs]) == root_abs
    except Exception:
        return False


def preview_asset_path_from_url(preview_url: str, *, allowed_root: str) -> str:
    """把 preview_video_local 映射成可删除的预览资源：HLS 目录或单个 preview.* 文件。"""
    abs_path = _resolve_data_candidate(preview_url)
    if not abs_path or not _is_inside(allowed_root, abs_path):
        return ""
    parent = os.path.dirname(abs_path)
    if os.path.basename(parent).lower() == "hls" and _is_inside(allowed_root, parent):
        return parent
    if os.path.basename(abs_path).lower() in _PREVIEW_FILE_NAMES:
        return abs_path
    return ""


def _protected_video_files(videos: Sequence[Any]) -> set:
    protected = set()
    for video in videos or []:
        payload = _payload_from_item(video)
        for field_name in ("local_video_path", "local_source_path"):
            candidate = _resolve_data_candidate(payload.get(field_name))
            if candidate:
                protected.add(os.path.normcase(os.path.abspath(candidate)))
    return protected


def collect_local_video_preview_assets(videos: Sequence[Any]) -> List[str]:
    """本地库视频的预览片段：记录里引用的 + 素材目录下遗留的 hls/ 与 preview.*。"""
    root = str(VIDEO_DIR)
    protected = _protected_video_files(videos)
    found: List[str] = []

    def add(path: str) -> None:
        if not path or not os.path.exists(path) or os.path.islink(path):
            return
        if os.path.normcase(os.path.abspath(path)) in protected:
            return
        found.append(os.path.abspath(path))

    for video in videos or []:
        payload = _payload_from_item(video)
        add(preview_asset_path_from_url(payload.get("preview_video_local"), allowed_root=root))

    # 下载失败 / 记录被重置后遗留在 video/<平台>/<素材目录>/ 下的预览资源
    if os.path.isdir(root):
        try:
            platform_dirs = [entry for entry in os.scandir(root) if entry.is_dir(follow_symlinks=False)]
        except OSError:
            platform_dirs = []
        for platform_entry in platform_dirs:
            try:
                asset_dirs = [entry for entry in os.scandir(platform_entry.path) if entry.is_dir(follow_symlinks=False)]
            except OSError:
                continue
            for asset_entry in asset_dirs:
                try:
                    children = list(os.scandir(asset_entry.path))
                except OSError:
                    continue
                for child in children:
                    name = child.name.lower()
                    if name == "hls" and child.is_dir(follow_symlinks=False):
                        add(child.path)
                    elif name in _PREVIEW_FILE_NAMES and child.is_file(follow_symlinks=False):
                        add(child.path)
    return _dedupe_parent_paths(found)


def _remove_path(path: str) -> None:
    if os.path.isdir(path) and not os.path.islink(path):
        shutil.rmtree(path, ignore_errors=True)
    elif os.path.isfile(path):
        os.remove(path)


def _video_repo_factory():
    return VideoJsonRepository()


def clear_local_video_previews() -> Dict[str, Any]:
    """删除本地库视频的预览片段，并清空对应记录的 preview_video_local。

    只动 hls/ 目录和 preview.* 文件，不碰封面、截图、视频源文件。
    """
    repo = _video_repo_factory()
    videos = [item for item in repo.get_all() if not bool(getattr(item, "is_deleted", False))]
    assets = collect_local_video_preview_assets(videos)
    usage = _combine_path_usage(assets, fallback_reason="")

    for path in assets:
        try:
            _remove_path(path)
        except Exception as exc:
            error_logger.error(f"删除本地预览片段失败: {path}, error={exc}")

    reset_count = 0
    for video in videos:
        if not str(getattr(video, "preview_video_local", "") or "").strip():
            continue
        video.preview_video_local = ""
        if repo.save(video):
            reset_count += 1

    invalidate_storage_usage_cache()
    return {
        "deleted_file_count": int(usage.get("file_count") or 0),
        "freed_size_bytes": int(usage.get("size_bytes") or 0),
        "removed_asset_count": len(assets),
        "reset_video_count": reset_count,
    }


def _decode_softref_locator(locator: str) -> Dict[str, Any]:
    raw = str(locator or "").strip()
    if not raw.startswith("softref://"):
        return {}
    encoded = raw[len("softref://"):]
    if not encoded:
        return {}
    try:
        padding = "=" * ((4 - len(encoded) % 4) % 4)
        payload = json.loads(base64.urlsafe_b64decode((encoded + padding).encode("ascii")).decode("utf-8"))
        return payload if isinstance(payload, dict) else {}
    except Exception:
        return {}


def _external_abs_path(raw_path: Any) -> str:
    """只接受 data 目录之外、真实存在的绝对路径（引用导入的原文件 / 原目录 / 压缩包）。"""
    value = str(raw_path or "").strip()
    if not value or value.startswith(("softref://", "http://", "https://", "/media/", "/static/")):
        return ""
    try:
        candidate = os.path.abspath(os.path.expandvars(os.path.expanduser(value)))
    except Exception:
        return ""
    if not os.path.isabs(value) or _is_inside_data_dir(candidate):
        return ""
    return candidate if os.path.exists(candidate) else ""


def comic_soft_ref_source_paths(payload: Dict[str, Any]) -> List[str]:
    if str(payload.get("storage_mode") or "").strip().lower() != "soft_ref":
        return []
    locator = str(payload.get("soft_ref_locator") or payload.get("import_source") or "").strip()
    decoded = _decode_softref_locator(locator)
    if str(decoded.get("kind", "")).strip().lower() == "archive_dir":
        archive_path = _external_abs_path(decoded.get("top_archive_path"))
        if archive_path:
            return [archive_path]
    for candidate in (payload.get("import_source"), locator):
        path = _external_abs_path(candidate)
        if path:
            return [path]
    return []


def video_soft_ref_source_paths(payload: Dict[str, Any]) -> List[str]:
    paths: List[str] = []
    display = payload.get("display") if isinstance(payload.get("display"), dict) else {}
    for episode in display.get("local_episodes") or []:
        if isinstance(episode, dict):
            paths.append(_external_abs_path(episode.get("source_path")))
    paths.append(_external_abs_path(payload.get("local_source_path")))
    return [path for path in paths if path]


def _dedupe_external_paths(paths: Iterable[str]) -> List[str]:
    unique: Dict[str, str] = {}
    for path in paths or []:
        if path:
            unique.setdefault(os.path.normcase(os.path.abspath(path)), os.path.abspath(path))
    ordered = sorted(unique.values(), key=lambda item: len(os.path.normcase(item)))
    kept: List[str] = []
    for candidate in ordered:
        key = os.path.normcase(candidate)
        if any(os.path.commonpath([os.path.normcase(root), key]) == os.path.normcase(root) for root in kept if _same_drive(root, candidate)):
            continue
        kept.append(candidate)
    return kept


def _same_drive(a: str, b: str) -> bool:
    return os.path.splitdrive(os.path.abspath(a))[0].lower() == os.path.splitdrive(os.path.abspath(b))[0].lower()


def soft_ref_usage(paths: Iterable[str]) -> Dict[str, Any]:
    total_size = 0
    total_files = 0
    for path in _dedupe_external_paths(paths):
        usage = get_source_path_usage(path)
        total_size += int(usage.get("size_bytes") or 0)
        total_files += int(usage.get("file_count") or 0)
    return {"size_bytes": total_size, "file_count": total_files, "is_symlink": False, "excluded_reason": ""}


def item_soft_ref_paths(payload: Dict[str, Any], content_type: str) -> List[str]:
    if str(content_type or "").strip().lower() == "comic":
        return comic_soft_ref_source_paths(payload)
    return video_soft_ref_source_paths(payload)


def _has_external_source(payload: Dict[str, Any]) -> bool:
    for field_name in ("local_source_path", "import_source"):
        raw_value = str(payload.get(field_name) or "").strip()
        if not raw_value or raw_value.startswith(("http://", "https://", "/media/", "/static/")):
            continue
        if os.path.isabs(raw_value):
            try:
                if not _is_inside_data_dir(os.path.abspath(os.path.expandvars(os.path.expanduser(raw_value)))):
                    return True
            except Exception:
                return True
        elif str(payload.get("storage_path_kind") or "").strip().lower() == "source":
            return True
    return False


def calculate_content_storage_usage(
    item: Any,
    *,
    content_type: str,
    source: str,
) -> Dict[str, Any]:
    payload = _payload_from_item(item)
    content_key = str(content_type or "").strip().lower()
    source_key = str(source or "local").strip().lower()
    storage_mode = str(payload.get("storage_mode") or "").strip().lower()

    if storage_mode == "soft_ref":
        return _storage_fields_from_usage(
            _empty_usage("soft_ref"),
            path_kind=str(payload.get("storage_path_kind") or "").strip() or "soft_ref",
            scope="soft_ref",
            reason="soft_ref",
        )

    if content_key == "comic" and source_key == "preview":
        paths, path_kind = _comic_preview_paths(payload)
    elif content_key == "comic":
        paths, path_kind = _comic_local_paths(payload)
    elif content_key == "video" and source_key == "preview":
        paths, path_kind = _video_preview_paths(payload)
    else:
        paths, path_kind = _video_local_paths(payload)

    usage = _combine_path_usage(paths)
    if source_key == "local" and int(usage.get("size_bytes") or 0) <= 0 and _has_external_source(payload):
        return _storage_fields_from_usage(usage, path_kind=path_kind or "source", scope="external", reason="external_source")
    scope = "managed" if int(usage.get("size_bytes") or 0) > 0 or paths else "missing"
    return _storage_fields_from_usage(usage, path_kind=path_kind, scope=scope)


def annotate_content_storage_usage(
    items: Sequence[Any],
    *,
    content_type: str,
    source: str,
) -> Sequence[Any]:
    for item in items or []:
        fields = calculate_content_storage_usage(item, content_type=content_type, source=source)
        _apply_storage_fields(item, fields)
    return items


def annotate_comic_storage_usage(items: Sequence[Any], *, source: str = "local") -> Sequence[Any]:
    return annotate_content_storage_usage(items, content_type="comic", source=source)


def annotate_video_storage_usage(items: Sequence[Any], *, source: str = "local") -> Sequence[Any]:
    return annotate_content_storage_usage(items, content_type="video", source=source)


def _module_usage(paths: Sequence[str]) -> Dict[str, Any]:
    usage = _combine_path_usage(paths, fallback_reason="")
    return usage


def _module_payload(
    *,
    key: str,
    label: str,
    description: str,
    paths: Sequence[str],
    color: str,
    cache_type: str = "",
) -> Dict[str, Any]:
    usage = _module_usage(paths)
    size_bytes = int(usage.get("size_bytes") or 0)
    return {
        "key": key,
        "label": label,
        "description": description,
        "size_bytes": size_bytes,
        "size_label": format_storage_size(size_bytes),
        "file_count": int(usage.get("file_count") or 0),
        "color": color,
        "cache_type": cache_type,
        "clearable": bool(cache_type),
        "excluded_reason": str(usage.get("excluded_reason") or ""),
    }


def _usage_module_payload(
    *,
    key: str,
    label: str,
    description: str,
    usage: Dict[str, Any],
    color: str,
    cache_type: str = "",
) -> Dict[str, Any]:
    size_bytes = int(usage.get("size_bytes") or 0)
    return {
        "key": key,
        "label": label,
        "description": description,
        "size_bytes": size_bytes,
        "size_label": format_storage_size(size_bytes),
        "file_count": int(usage.get("file_count") or 0),
        "color": color,
        "cache_type": cache_type,
        "clearable": bool(cache_type),
        "excluded_reason": str(usage.get("excluded_reason") or ""),
    }


def _with_link_breakdown(
    module: Dict[str, Any], soft_usage: Dict[str, Any], trash_usage: Dict[str, Any], *, hard_hint: str
) -> Dict[str, Any]:
    hard_bytes = int(module.get("size_bytes") or 0)
    hard_files = int(module.get("file_count") or 0)
    soft_bytes = int(soft_usage.get("size_bytes") or 0)
    soft_files = int(soft_usage.get("file_count") or 0)
    trash_bytes = int(trash_usage.get("size_bytes") or 0)
    trash_files = int(trash_usage.get("file_count") or 0)
    total_bytes = hard_bytes + soft_bytes + trash_bytes
    module["size_bytes"] = total_bytes
    module["size_label"] = format_storage_size(total_bytes)
    module["file_count"] = hard_files + soft_files + trash_files
    module["breakdown"] = [
        {
            "key": "hard_link",
            "label": "托管",
            "hint": hard_hint,
            "size_bytes": hard_bytes,
            "size_label": format_storage_size(hard_bytes),
            "file_count": hard_files,
        },
        {
            "key": "soft_link",
            "label": "引用",
            "hint": "文件保留在原位置，不占 data 目录",
            "size_bytes": soft_bytes,
            "size_label": format_storage_size(soft_bytes),
            "file_count": soft_files,
        },
    ]
    if trash_files:
        module["breakdown"].append({
            "key": "trash",
            "label": "回收站引用",
            "hint": "回收站里的内容引用的原文件，保留在原位置",
            "size_bytes": trash_bytes,
            "size_label": format_storage_size(trash_bytes),
            "file_count": trash_files,
        })
    return module


def _soft_usage_with_trash(active: Sequence[Any], deleted: Sequence[Any], resolve) -> Tuple[Dict[str, Any], Dict[str, Any]]:
    """引用原文件的占用：(在库, 只被回收站内容引用)。"""
    active_paths = [path for item in active for path in resolve(_payload_from_item(item))]
    deleted_paths = [path for item in deleted for path in resolve(_payload_from_item(item))]
    soft = soft_ref_usage(active_paths)
    if not deleted_paths:
        return soft, _empty_usage()
    both = soft_ref_usage(active_paths + deleted_paths)
    return soft, {key: max(0, int(both[key]) - int(soft[key])) for key in ("size_bytes", "file_count")}


def _subtract_usage(module: Dict[str, Any], usage: Dict[str, Any]) -> Dict[str, Any]:
    size_bytes = max(0, int(module.get("size_bytes") or 0) - int(usage.get("size_bytes") or 0))
    module["size_bytes"] = size_bytes
    module["size_label"] = format_storage_size(size_bytes)
    module["file_count"] = max(0, int(module.get("file_count") or 0) - int(usage.get("file_count") or 0))
    return module


def _is_path_covered(candidate: str, roots: Sequence[str]) -> bool:
    try:
        candidate_abs = os.path.normcase(os.path.abspath(candidate))
    except Exception:
        return False
    for root in roots or []:
        try:
            root_abs = os.path.normcase(os.path.abspath(root))
            if os.path.commonpath([root_abs, candidate_abs]) == root_abs:
                return True
        except Exception:
            continue
    return False


def _unknown_data_root_paths(covered_roots: Sequence[str]) -> List[str]:
    if not os.path.isdir(DATA_DIR):
        return []

    paths: List[str] = []
    try:
        entries = list(os.scandir(DATA_DIR))
    except OSError:
        return []

    for entry in entries:
        if _is_path_covered(entry.path, covered_roots):
            continue
        if _is_path_covered(RECOMMENDATION_CACHE_DIR, [entry.path]) and entry.is_dir(follow_symlinks=False):
            # 预览缓存的子目录各自成模块，这里只补上子目录之外的散文件
            try:
                paths.extend(
                    child.path for child in os.scandir(entry.path) if not _is_path_covered(child.path, covered_roots)
                )
            except OSError:
                pass
            continue
        paths.append(entry.path)
    return paths


_IMAGE_EXTENSIONS = (".jpg", ".jpeg", ".png", ".webp", ".gif", ".bmp", ".avif")


def _video_image_usage() -> Dict[str, Any]:
    """data/video 里的封面和截图（预览片段目录 hls 单独统计，不算在内）。"""
    cache_key = "images:" + os.path.normcase(os.path.abspath(VIDEO_DIR))
    now = time.monotonic()
    with _usage_cache_lock:
        cached = _usage_cache.get(cache_key)
        if cached and (now - cached[0]) <= _USAGE_CACHE_TTL_SECONDS:
            return dict(cached[1])
    usage = _empty_usage()
    for dirpath, dirnames, filenames in os.walk(VIDEO_DIR, followlinks=False):
        dirnames[:] = [
            name for name in dirnames if name.lower() != "hls" and not os.path.islink(os.path.join(dirpath, name))
        ]
        for filename in filenames:
            path = os.path.join(dirpath, filename)
            if not filename.lower().endswith(_IMAGE_EXTENSIONS) or os.path.islink(path):
                continue
            try:
                usage["size_bytes"] += int(os.path.getsize(path))
                usage["file_count"] += 1
            except OSError:
                continue
    with _usage_cache_lock:
        _usage_cache[cache_key] = (now, dict(usage))
    return usage


def _anim_cache_dir() -> str:
    from application import animated_webp

    return animated_webp.cache_dir()


def video_cache_dir() -> str:
    """进度条截图、内嵌字幕等播放时生成的缓存。"""
    return os.path.join(str(CACHE_ROOT_DIR), "video")


def _program_paths() -> List[str]:
    """打包运行时的程序文件，以及桌面端窗口（WebView）的数据。源码运行时程序文件不统计。"""
    paths: List[str] = []
    dist_dir = str(os.environ.get("FRONTEND_DIST_DIR") or "").strip()
    root = os.path.dirname(os.path.abspath(dist_dir)) if dist_dir else ""
    if root and os.path.isfile(os.path.join(root, "stage_manifest.json")):
        data_root = os.path.abspath(DATA_DIR)
        data_name = os.path.normcase(os.path.basename(data_root))
        try:
            for entry in os.scandir(root):
                # 数据目录（含私密空间的 *_private）不算程序文件
                if _is_path_covered(data_root, [entry.path]) or os.path.normcase(entry.name).startswith(data_name):
                    continue
                paths.append(entry.path)
        except OSError:
            pass
    local_app_data = str(os.environ.get("LOCALAPPDATA") or "").strip()
    if local_app_data:
        paths.append(os.path.join(local_app_data, "UltimateWeb"))
    return paths


def _disk_space() -> Dict[str, Any]:
    try:
        usage = shutil.disk_usage(DATA_DIR)
    except OSError:
        return {}
    return {
        "free_bytes": usage.free,
        "free_label": format_storage_size(usage.free),
        "total_bytes": usage.total,
        "total_label": format_storage_size(usage.total),
    }


def _build_other_file_ranking(covered_roots: Sequence[str], limit: int) -> Tuple[List[Dict[str, Any]], int]:
    """Rank unmanaged data files without following symlinks."""
    candidates: List[Tuple[str, int]] = []
    total = 0
    for root in _unknown_data_root_paths(covered_roots):
        if os.path.islink(root):
            continue
        if os.path.isfile(root):
            file_paths = [root]
        elif os.path.isdir(root):
            file_paths = []
            for dirpath, dirnames, filenames in os.walk(root, followlinks=False):
                dirnames[:] = [
                    dirname for dirname in dirnames
                    if not os.path.islink(os.path.join(dirpath, dirname))
                ]
                file_paths.extend(
                    os.path.join(dirpath, filename)
                    for filename in filenames
                    if not os.path.islink(os.path.join(dirpath, filename))
                )
        else:
            continue

        for file_path in file_paths:
            if not os.path.isfile(file_path) or os.path.islink(file_path):
                continue
            try:
                size_bytes = int(os.path.getsize(file_path))
            except OSError:
                continue
            total += 1
            candidates.append((file_path, size_bytes))

    candidates.sort(key=lambda item: item[1], reverse=True)
    results = []
    for file_path, size_bytes in candidates[: max(1, int(limit or 10))]:
        relative_path = os.path.relpath(file_path, DATA_DIR).replace(os.sep, "/")
        results.append(
            {
                "id": relative_path,
                "title": os.path.basename(file_path),
                "size_bytes": size_bytes,
                "size_label": format_storage_size(size_bytes),
                "file_count": 1,
                "content_type": "file",
                "source": "other",
                "path_kind": "other_file",
                "relative_path": relative_path,
                "excluded_reason": "",
                "is_soft_ref": False,
                "platform": "",
                "cover_path": "",
            }
        )
    return results, total


def _item_title(payload: Dict[str, Any]) -> str:
    return str(
        payload.get("title")
        or payload.get("title_jp")
        or payload.get("code")
        or payload.get("id")
        or ""
    ).strip()


def _build_ranked_items(
    items: Sequence[Any],
    *,
    content_type: str,
    source: str,
    limit: int,
) -> List[Dict[str, Any]]:
    annotated = list(annotate_content_storage_usage(list(items or []), content_type=content_type, source=source))
    if source == "local":
        for item in annotated:
            payload = _payload_from_item(item)
            soft_paths = item_soft_ref_paths(payload, content_type)
            if not soft_paths:
                continue
            soft = soft_ref_usage(soft_paths)
            data_size = int(payload.get("storage_size_bytes") or 0)
            data_files = int(payload.get("storage_file_count") or 0)
            _apply_storage_fields(item, {
                "storage_size_bytes": data_size + int(soft["size_bytes"]),
                "storage_file_count": data_files + int(soft["file_count"]),
                "storage_is_soft_ref": True,
            })
    ranked = sorted(
        annotated,
        key=lambda item: int(_payload_from_item(item).get("storage_size_bytes") or 0),
        reverse=True,
    )
    results = []
    for item in ranked[: max(1, int(limit or 10))]:
        payload = _payload_from_item(item)
        size_bytes = int(payload.get("storage_size_bytes") or 0)
        results.append(
            {
                "id": str(payload.get("id") or ""),
                "title": _item_title(payload),
                "size_bytes": size_bytes,
                "size_label": format_storage_size(size_bytes),
                "file_count": int(payload.get("storage_file_count") or 0),
                "content_type": content_type,
                "source": source,
                "path_kind": str(payload.get("storage_path_kind") or ""),
                "excluded_reason": str(payload.get("storage_excluded_reason") or ""),
                "is_soft_ref": bool(payload.get("storage_is_soft_ref")),
                "platform": str(payload.get("platform") or payload.get("plugin_name") or payload.get("plugin_id") or ""),
                "cover_path": str(payload.get("cover_path_local") or payload.get("cover_path") or ""),
            }
        )
    return results


def _safe_repo_items(factory) -> List[Any]:
    try:
        return [item for item in factory().get_all() if not bool(getattr(item, "is_deleted", False))]
    except Exception as exc:
        error_logger.error(f"读取存储概览数据失败: {exc}")
        return []


def _load_deleted_items(factory) -> List[Any]:
    try:
        return [item for item in factory().get_all() if bool(getattr(item, "is_deleted", False))]
    except Exception as exc:
        error_logger.error(f"读取回收站数据失败: {exc}")
        return []


def _load_local_comic_items() -> List[Any]:
    return _safe_repo_items(ComicJsonRepository)


def _load_local_video_items() -> List[Any]:
    return _safe_repo_items(VideoJsonRepository)


def _load_storage_overview_items() -> Tuple[List[Any], List[Any], List[Any], List[Any]]:
    return (
        _safe_repo_items(ComicJsonRepository),
        _safe_repo_items(RecommendationJsonRepository),
        _safe_repo_items(VideoJsonRepository),
        _safe_repo_items(VideoRecommendationJsonRepository),
    )


def build_storage_ranking(category: str, limit: int = 12) -> Dict[str, Any]:
    normalized_category = str(category or "").strip().lower()
    covered_roots = [
        COMIC_DIR,
        VIDEO_DIR,
        COMIC_RECOMMENDATION_CACHE_DIR,
        VIDEO_RECOMMENDATION_CACHE_DIR,
        CACHE_ROOT_DIR,
        META_DIR,
        STATIC_DIR,
        LOGS_DIR,
    ]
    if normalized_category == "other":
        items, total = _build_other_file_ranking(covered_roots, limit)
        return {"category": "other", "items": items, "total": total}

    local_comics, preview_comics, local_videos, preview_videos = _load_storage_overview_items()
    category_map = {
        "local_comics": (local_comics, "comic", "local"),
        "local_videos": (local_videos, "video", "local"),
        "preview_comics": (preview_comics, "comic", "preview"),
        "preview_videos": (preview_videos, "video", "preview"),
    }
    if normalized_category not in category_map:
        normalized_category = "local_comics"

    items, content_type, source = category_map[normalized_category]
    return {
        "category": normalized_category,
        "items": _build_ranked_items(items, content_type=content_type, source=source, limit=limit),
        "total": len(items),
    }


def build_storage_overview() -> Dict[str, Any]:
    local_comic_items = _load_local_comic_items()
    local_video_items = _load_local_video_items()
    local_preview_usage = _combine_path_usage(
        collect_local_video_preview_assets(local_video_items),
        fallback_reason="",
    )
    comic_soft_usage, comic_trash_usage = _soft_usage_with_trash(
        local_comic_items, _load_deleted_items(ComicJsonRepository), comic_soft_ref_source_paths
    )
    video_soft_usage, video_trash_usage = _soft_usage_with_trash(
        local_video_items, _load_deleted_items(VideoJsonRepository), video_soft_ref_source_paths
    )
    video_image_usage = _video_image_usage()
    program_usage = soft_ref_usage(_program_paths())
    modules = [
        _with_link_breakdown(
            _module_payload(
                key="local_comics",
                label="本地漫画",
                description="托管（已移入 data/comic）+ 引用（文件保留在原位置）",
                paths=[COMIC_DIR],
                color="#59a0ff",
            ),
            comic_soft_usage,
            comic_trash_usage,
            hard_hint="已移入 data/comic",
        ),
        _with_link_breakdown(
            _subtract_usage(_subtract_usage(
                _module_payload(
                    key="local_videos",
                    label="本地视频",
                    description="托管（已移入 data/video）+ 引用（文件保留在原位置）",
                    paths=[VIDEO_DIR],
                    color="#00a875",
                ),
                local_preview_usage,
            ), video_image_usage),
            video_soft_usage,
            video_trash_usage,
            hard_hint="已移入 data/video",
        ),
        _usage_module_payload(
            key="video_images",
            label="本地视频封面与截图",
            description="本地库视频的封面和详情页预览图",
            usage=video_image_usage,
            color="#5fbf7f",
        ),
        _usage_module_payload(
            key="local_video_previews",
            label="本地视频预览片段",
            description="本地库视频下载的预览片段（HLS），可清理，之后在详情页点“更新预览视频”会重新下载",
            usage=local_preview_usage,
            color="#2bb3a6",
            cache_type="local_video_preview",
        ),
        _module_payload(
            key="comic_preview_cache",
            label="漫画预览缓存",
            description="预览库已缓存的漫画页面，可安全清理后重新缓存",
            paths=[COMIC_RECOMMENDATION_CACHE_DIR],
            color="#f59a22",
            cache_type="comic_preview_cache",
        ),
        _module_payload(
            key="video_preview_page_cache",
            label="视频预览缓存",
            description="预览库视频的本地封面、截图与预览视频缓存",
            paths=[VIDEO_RECOMMENDATION_CACHE_DIR],
            color="#de5b6d",
            cache_type="video_preview_page_cache",
        ),
        _module_payload(
            key="video_cache",
            label="视频播放缓存",
            description="进度条截图和提取的内嵌字幕，清理后播放时会重新生成",
            paths=[video_cache_dir()],
            color="#b57bee",
            cache_type="video_cache",
        ),
        _module_payload(
            key="comic_anim_cache",
            label="漫画动图缓存",
            description="漫画里的动图转成的 WebP（手机、平板看动图更快），最多留 3 GB，超了删最久没看的；清理后看到时会重新转",
            paths=[_anim_cache_dir()],
            color="#e0719b",
            cache_type="comic_anim_cache",
        ),
        _subtract_usage(_subtract_usage(
            _module_payload(
                key="cache",
                label="临时数据缓存",
                description="订阅封面、缩略图、本地导入和同步的临时文件，可安全清理",
                paths=[CACHE_ROOT_DIR],
                color="#7a88ff",
                cache_type="cache",
            ),
            _module_usage([video_cache_dir()]),
        ), _module_usage([_anim_cache_dir()])),
        _module_payload(
            key="metadata_static",
            label="元数据与封面",
            description="数据库、日志、静态封面等应用运行资料",
            paths=[META_DIR, STATIC_DIR, LOGS_DIR],
            color="#8b98ad",
        ),
    ]
    if program_usage["size_bytes"]:
        modules.append(_usage_module_payload(
            key="program",
            label="程序与桌面端数据",
            description="程序文件，以及桌面端窗口的网页缓存和登录状态（在 data 目录之外）",
            usage=program_usage,
            color="#c2a36b",
        ))

    covered_roots = [
        COMIC_DIR,
        VIDEO_DIR,
        COMIC_RECOMMENDATION_CACHE_DIR,
        VIDEO_RECOMMENDATION_CACHE_DIR,
        CACHE_ROOT_DIR,
        META_DIR,
        STATIC_DIR,
        LOGS_DIR,
    ]
    unknown_usage = _combine_path_usage(_unknown_data_root_paths(covered_roots), fallback_reason="")
    module_total = sum(int(module.get("size_bytes") or 0) for module in modules)
    module_file_count = sum(int(module.get("file_count") or 0) for module in modules)
    soft_parts = (comic_soft_usage, video_soft_usage, comic_trash_usage, video_trash_usage)
    soft_total = sum(int(usage["size_bytes"]) for usage in soft_parts)
    soft_file_count = sum(int(usage["file_count"]) for usage in soft_parts)
    other_size = int(unknown_usage.get("size_bytes") or 0)
    other_file_count = int(unknown_usage.get("file_count") or 0)
    total_size = module_total + other_size
    total_file_count = module_file_count + other_file_count
    if other_size > 0 or other_file_count > 0:
        modules.append(
            {
                "key": "other",
                "label": "其他文件",
                "description": "data 目录内未归入常规模块的文件",
                "size_bytes": other_size,
                "size_label": format_storage_size(other_size),
                "file_count": other_file_count,
                "color": "#6e7b98",
                "cache_type": "",
                "clearable": False,
                "excluded_reason": "",
            }
        )

    program_size = int(program_usage["size_bytes"])
    data_size = total_size - soft_total - program_size
    return {
        "total": {
            "size_bytes": total_size,
            "size_label": format_storage_size(total_size),
            "file_count": total_file_count,
            "data_size_bytes": data_size,
            "data_size_label": format_storage_size(data_size),
            "soft_ref_size_bytes": soft_total,
            "soft_ref_size_label": format_storage_size(soft_total),
            "soft_ref_file_count": soft_file_count,
            "program_size_bytes": program_size,
            "program_size_label": format_storage_size(program_size),
        },
        "disk": _disk_space(),
        "modules": modules,
        "rankings": {},
        "notes": [
            "本地漫画/视频分“托管”（文件已移入 data 目录）和“引用”（文件保留在原位置）两部分统计，总量包含两者。",
            "引用的原文件不在 data 目录里，存储管理只统计、不会删除；缓存模块可以清理。",
        ],
    }
