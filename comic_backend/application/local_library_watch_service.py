"""
本地库维护：监视文件夹自动导入 + 失效文件检测与清理。

监视文件夹
    用户登记若干本机目录（漫画 / 视频各自一组），后台按间隔重新扫描，把新增的作品 / 视频
    以「引用」方式导入（文件保留在原位置，库内只记录路径；已导入的会按来源路径自动跳过）。

失效检测
    逐条检查本地库里引用本机文件的条目：文件 / 目录不在了就算失效；视频若只是部分分P丢失，
    记为「部分失效」。所在的磁盘 / 网络位置没连上时标 offline：不计数、不自动提醒，「清理全部」也跳过。
    清理只删库记录（以及视频里丢失的分P），绝不动磁盘上的任何文件。

导入后自动处理（视频）
    本地导入 / 文件夹同步新进来的视频排进后台队列逐个处理：有番号先按番号补全信息，
    补全后仍没有封面就从视频里截一张。预览图和进度条截图到打开、播放时才生成。开关 auto_process_videos 默认开启。

状态文件按空间（normal / private）各存一份：<META_DIR>/local_watch_folders.json
"""

from __future__ import annotations

import base64
import json
import os
import threading
import time
import uuid
from collections import deque
from datetime import datetime
from typing import Any, Dict, List, Optional

from application import video_kind as kinds
from application.comic_import_layers import build_saved_layer_marks, merge_saved_layers
from core.constants import META_DIR
from core.storage_layout import get_current_space_mode, set_current_space_mode
from infrastructure.logger import app_logger, error_logger

STATE_FILENAME = "local_watch_folders.json"
CONTENT_TYPES = ("comic", "video")
DEFAULT_INTERVAL_MINUTES = 30
MIN_INTERVAL_MINUTES = 5
MAX_INTERVAL_MINUTES = 24 * 60
LOOP_TICK_SECONDS = 60
STARTUP_DELAY_SECONDS = 45
MISSING_CACHE_SECONDS = 20
OFFLINE_REASON = "所在磁盘或网络位置没连上"
# 导入后处理的结果攒够这么多条 / 这么久写一次库
PROCESS_BATCH_SIZE = 20
PROCESS_BATCH_SECONDS = 5
# 没导入的压缩包最多列这么多个
MAX_LISTED_ARCHIVES = 200

def _now() -> str:
    return datetime.now().strftime("%Y-%m-%dT%H:%M:%S")


def _normalize_path(raw: str) -> str:
    text = str(raw or "").strip().strip('"').strip("'")
    if not text:
        return ""
    try:
        return os.path.abspath(os.path.expandvars(os.path.expanduser(text)))
    except Exception:
        return text


# ---------------------------------------------------------------------------
# 服务
# ---------------------------------------------------------------------------

class LocalLibraryWatchService:
    def __init__(self, space_mode: str = "normal"):
        self._space_mode = str(space_mode or "normal")
        self._state_lock = threading.RLock()
        self._sync_lock = threading.Lock()
        self._stop = threading.Event()
        self._thread: Optional[threading.Thread] = None
        self._running_folder_id = ""
        self._missing_cache: Dict[str, Any] = {}
        # 导入后自动处理队列（单线程顺序执行，避免同时跑多个 ffmpeg / 频繁请求刮削站）
        self._process_lock = threading.Lock()
        self._process_queue: deque = deque()
        self._process_pending: set = set()
        self._process_wakeup = threading.Event()
        self._process_thread: Optional[threading.Thread] = None
        self._process_running_id = ""
        self._process_stats = {"done": 0, "enriched": 0, "thumbnails": 0, "last_finished_at": ""}

    # ---------- 状态 ----------

    def _state_path(self) -> str:
        return os.path.join(str(META_DIR), STATE_FILENAME)

    def _default_state(self) -> Dict[str, Any]:
        return {
            "auto_sync": True,
            "interval_minutes": DEFAULT_INTERVAL_MINUTES,
            "last_auto_sync_at": "",
            "auto_process_videos": True,
            "folders": [],
            # 「替换文件」换下来的旧文件：[{content_type, path}]，同步时不再导入
            "replaced_sources": [],
        }

    def _read_state(self) -> Dict[str, Any]:
        path = self._state_path()
        state = self._default_state()
        try:
            if os.path.isfile(path):
                with open(path, "r", encoding="utf-8") as handle:
                    payload = json.load(handle)
                if isinstance(payload, dict):
                    state.update({key: payload[key] for key in state if key in payload})
        except Exception as exc:
            error_logger.error(f"读取监视文件夹配置失败: {exc}")
        state["folders"] = [folder for folder in state.get("folders") or [] if isinstance(folder, dict)]
        state["replaced_sources"] = [
            item for item in state.get("replaced_sources") or []
            if isinstance(item, dict) and item.get("content_type") in CONTENT_TYPES and item.get("path")
        ]
        return state

    def _write_state(self, state: Dict[str, Any]) -> None:
        path = self._state_path()
        os.makedirs(os.path.dirname(path), exist_ok=True)
        temp_path = f"{path}.tmp"
        with open(temp_path, "w", encoding="utf-8") as handle:
            json.dump(state, handle, ensure_ascii=False, indent=2)
        os.replace(temp_path, path)

    def remember_replaced(self, content_type: str, old_paths: List[str], new_paths: List[str]) -> None:
        """换下来的旧文件以后同步不再导入；又换回来用的从名单里去掉。"""
        used = {os.path.normcase(os.path.abspath(path)) for path in new_paths if path}
        with self._state_lock:
            state = self._read_state()
            kept = {
                (item["content_type"], os.path.normcase(item["path"])): item
                for item in state["replaced_sources"]
                if os.path.normcase(item["path"]) not in used
            }
            for path in old_paths:
                full = os.path.abspath(path)
                kept[(content_type, os.path.normcase(full))] = {"content_type": content_type, "path": full}
            if list(kept.values()) != state["replaced_sources"]:
                state["replaced_sources"] = list(kept.values())
                self._write_state(state)
        self._missing_cache.clear()

    def _replaced_paths(self, content_type: str) -> List[str]:
        """同步时要跳过的旧文件。已经删掉的顺便从名单里去掉（磁盘没连上的留着），以后同一位置放了新文件还能导入。"""
        roots: Dict[str, bool] = {}
        with self._state_lock:
            state = self._read_state()
            kept = [
                item for item in state["replaced_sources"]
                if os.path.exists(item["path"]) or self._root_offline(item["path"], roots)
            ]
            if len(kept) != len(state["replaced_sources"]):
                state["replaced_sources"] = kept
                self._write_state(state)
        return [item["path"] for item in kept if item["content_type"] == content_type]

    def replace_state(self, state: Dict[str, Any]) -> None:
        """恢复备份时整体换掉设置和已导入记录。"""
        with self._state_lock:
            self._write_state(state)

    def _update_folder(self, folder_id: str, patch: Dict[str, Any]) -> Optional[Dict[str, Any]]:
        with self._state_lock:
            state = self._read_state()
            for folder in state["folders"]:
                if folder.get("id") == folder_id:
                    folder.update(patch)
                    self._write_state(state)
                    return dict(folder)
        return None

    def get_overview(self) -> Dict[str, Any]:
        with self._state_lock:
            state = self._read_state()
        return {
            "auto_sync": bool(state.get("auto_sync")),
            "interval_minutes": int(state.get("interval_minutes") or DEFAULT_INTERVAL_MINUTES),
            "last_auto_sync_at": str(state.get("last_auto_sync_at") or ""),
            "running_folder_id": self._running_folder_id,
            "auto_process_videos": bool(state.get("auto_process_videos", True)),
            "processing": self.get_processing_status(),
            "folders": [self._present_folder(folder) for folder in state["folders"]],
        }

    @staticmethod
    def _present_folder(folder: Dict[str, Any]) -> Dict[str, Any]:
        result = dict(folder)
        result["exists"] = os.path.isdir(str(folder.get("path") or ""))
        # 手动调整过的分组标记只在后端用，列表里只给个有没有
        result["custom_layout"] = bool(result.pop("layer_marks", None))
        return result

    def update_settings(
        self,
        auto_sync: Optional[bool] = None,
        interval_minutes: Optional[int] = None,
        auto_process_videos: Optional[bool] = None,
    ) -> Dict[str, Any]:
        with self._state_lock:
            state = self._read_state()
            if auto_sync is not None:
                state["auto_sync"] = bool(auto_sync)
            if auto_process_videos is not None:
                state["auto_process_videos"] = bool(auto_process_videos)
            if interval_minutes is not None:
                state["interval_minutes"] = max(MIN_INTERVAL_MINUTES, min(MAX_INTERVAL_MINUTES, int(interval_minutes)))
            self._write_state(state)
        return self.get_overview()

    def video_folder_paths(self) -> List[str]:
        with self._state_lock:
            return [str(f.get("path") or "") for f in self._read_state()["folders"] if f.get("content_type") == "video"]

    def _nested_video_folders(self, path: str) -> List[str]:
        """path 里面另外登记的视频文件夹：它们各管各的类型，外层不扫。"""
        key = os.path.normcase(path)
        return [p for p in self.video_folder_paths() if os.path.normcase(p) != key and kinds.is_path_inside(p, path)]

    def _apply_folder_kind(self, folder: Dict[str, Any]) -> None:
        from application.video_app_service import VideoAppService

        path = str(folder.get("path") or "")
        VideoAppService().set_folder_video_kind(path, folder.get("video_kind"), self._nested_video_folders(path))

    def add_folder(self, content_type: str, path: str, grouping_mode: str = "", video_kind: str = "") -> Dict[str, Any]:
        content_type = str(content_type or "").strip().lower()
        if content_type not in CONTENT_TYPES:
            raise ValueError("content_type 必须是 comic 或 video")
        normalized = _normalize_path(path)
        if not normalized:
            raise ValueError("请填写文件夹路径")
        if not os.path.isdir(normalized):
            raise ValueError("文件夹不存在，或不是服务端本机可访问的目录")
        with self._state_lock:
            state = self._read_state()
            key = os.path.normcase(normalized)
            for folder in state["folders"]:
                if folder.get("content_type") == content_type and os.path.normcase(str(folder.get("path") or "")) == key:
                    raise ValueError("该文件夹已在监视列表中")
            folder = {
                "id": uuid.uuid4().hex[:12],
                "content_type": content_type,
                "path": normalized,
                "enabled": True,
                "grouping_mode": str(grouping_mode or "smart").strip() or "smart",
                "video_kind": kinds.normalize_kind(video_kind) if content_type == "video" else "",
                "created_at": _now(),
                "last_sync_at": "",
                "last_status": "",
                "last_message": "",
                "last_imported": 0,
            }
            state["folders"].append(folder)
            self._write_state(state)
        if folder["video_kind"]:
            self._apply_folder_kind(folder)
        return self._present_folder(folder)

    def update_folder(
        self,
        folder_id: str,
        enabled: Optional[bool] = None,
        grouping_mode: Optional[str] = None,
        video_kind: Optional[str] = None,
    ) -> Dict[str, Any]:
        patch: Dict[str, Any] = {}
        if enabled is not None:
            patch["enabled"] = bool(enabled)
        if grouping_mode is not None:
            patch["grouping_mode"] = str(grouping_mode or "smart").strip() or "smart"
        if video_kind is not None:
            patch["video_kind"] = kinds.normalize_kind(video_kind)
        folder = self._update_folder(folder_id, patch)
        if folder is None:
            raise ValueError("监视文件夹不存在")
        if video_kind is not None and folder.get("content_type") == "video":
            self._apply_folder_kind(folder)
        return self._present_folder(folder)

    def remove_folder(self, folder_id: str) -> None:
        with self._state_lock:
            state = self._read_state()
            remaining = [folder for folder in state["folders"] if folder.get("id") != folder_id]
            if len(remaining) == len(state["folders"]):
                raise ValueError("监视文件夹不存在")
            state["folders"] = remaining
            self._write_state(state)

    # ---------- 同步 ----------

    def sync_folder(self, folder_id: str) -> Dict[str, Any]:
        with self._state_lock:
            folder = next((dict(item) for item in self._read_state()["folders"] if item.get("id") == folder_id), None)
        if folder is None:
            raise ValueError("监视文件夹不存在")
        if not self._sync_lock.acquire(timeout=1):
            raise RuntimeError("已有同步任务在进行，请稍后再试")
        try:
            return self._sync_folder_locked(folder)
        finally:
            self._sync_lock.release()

    def sync_all(self, *, only_enabled: bool = True) -> Dict[str, Any]:
        if not self._sync_lock.acquire(timeout=1):
            raise RuntimeError("已有同步任务在进行，请稍后再试")
        try:
            with self._state_lock:
                folders = [dict(item) for item in self._read_state()["folders"]]
            results = []
            for folder in folders:
                if only_enabled and not folder.get("enabled", True):
                    continue
                results.append(self._sync_folder_locked(folder))
            with self._state_lock:
                state = self._read_state()
                state["last_auto_sync_at"] = _now()
                self._write_state(state)
            self._missing_cache.clear()
            return {
                "results": results,
                "imported": sum(int(item.get("imported") or 0) for item in results),
                "failed": sum(1 for item in results if item.get("status") == "error"),
            }
        finally:
            self._sync_lock.release()

    def _sync_folder_locked(self, folder: Dict[str, Any]) -> Dict[str, Any]:
        folder_id = str(folder.get("id") or "")
        path = str(folder.get("path") or "")
        content_type = str(folder.get("content_type") or "")
        self._running_folder_id = folder_id
        started = time.perf_counter()
        skipped: List[Dict[str, str]] = []
        try:
            if not os.path.isdir(path):
                raise FileNotFoundError("文件夹不存在或当前无法访问")
            if content_type == "video":
                imported, message = self._sync_video_folder(
                    path,
                    str(folder.get("grouping_mode") or "smart"),
                    str(folder.get("video_kind") or ""),
                    self._nested_video_folders(path),
                    self._replaced_paths("video"),
                )
            else:
                imported, message, skipped = self._sync_comic_folder(
                    path, folder.get("layer_marks"), self._replaced_paths("comic")
                )
            status = "ok"
        except Exception as exc:
            imported, message, status = 0, str(exc) or "同步失败", "error"
            error_logger.error(f"监视文件夹同步失败: path={path}, error={exc}")
        finally:
            self._running_folder_id = ""
        elapsed = (time.perf_counter() - started) * 1000
        self._update_folder(
            folder_id,
            {
                "last_sync_at": _now(),
                "last_status": status,
                "last_message": message,
                "last_imported": imported,
                "skipped_archives": skipped[:MAX_LISTED_ARCHIVES],
                "skipped_archive_count": len(skipped),
            },
        )
        self._missing_cache.clear()
        app_logger.info(f"监视文件夹同步: type={content_type}, path={path}, status={status}, imported={imported}, elapsed_ms={elapsed:.0f}")
        return {"folder_id": folder_id, "status": status, "imported": imported, "message": message}

    @staticmethod
    def _sync_video_folder(
        path: str, grouping_mode: str, kind: str = "", exclude_dirs: List[str] = (), exclude_files: List[str] = ()
    ) -> tuple:
        from application.video_app_service import VideoAppService

        result = VideoAppService().import_local_videos_from_path(
            path,
            import_mode="softlink_ref",
            grouping_mode=grouping_mode,
            kind=kind,
            exclude_dirs=exclude_dirs,
            exclude_files=exclude_files,
        )
        if not result.success:
            raise RuntimeError(result.message or "视频导入失败")
        data = result.data or {}
        imported = int(data.get("imported_count") or 0)
        appended = int(data.get("appended_episode_count") or 0)
        attached = int(data.get("attached_source_count") or 0)
        new_videos = max(0, imported - attached)
        if not imported:
            return 0, "没有新视频"
        parts = [f"新增 {new_videos} 个视频"] if new_videos else []
        if attached:
            parts.append(f"{attached} 个视频追加分P")
        parts.append(f"共 {appended} 个文件")
        return imported, "，".join(parts)

    @classmethod
    def _skipped_archives(cls, root: str, tree: Dict[str, Any], items: List[Dict[str, Any]]) -> List[Dict[str, str]]:
        """没导入的压缩包和原因，路径写成相对监视文件夹的。

        本身就是一部作品的加密压缩包已经导入了（打开时会问密码），不算。
        """
        works = {
            os.path.normcase(str(cls._decode_softref(str(item["作品文件地址"])).get("top_archive_path") or ""))
            for item in items
            if str(item.get("作品文件地址") or "").startswith("softref://")
        }
        return [
            {"path": os.path.relpath(issue["path"], os.path.realpath(root)), "reason": issue["reason"]}
            for issue in tree.get("archive_issues") or []
            if not (issue.get("locked") and os.path.normcase(issue["path"]) in works)
        ]

    @classmethod
    def _sync_comic_folder(
        cls, path: str, layer_marks: Optional[Dict[str, Any]] = None, exclude_sources: List[str] = ()
    ) -> tuple:
        from application.local_comic_import_service import local_comic_import_service

        session = local_comic_import_service.create_session_from_path(path, import_mode="softlink_ref")
        session_id = str(session.get("session_id") or "")
        tree = session.get("tree") or {}
        skipped = cls._skipped_archives(path, tree, [])
        try:
            assignments, tag_assignments = merge_saved_layers(tree, layer_marks)
            if not assignments:
                return 0, "没有可导入的漫画" + cls._skipped_text(skipped), skipped
            items, _tree, _map = local_comic_import_service._build_session_export_payload(session_id, assignments, tag_assignments)
            skipped = cls._skipped_archives(path, tree, items)
            result = local_comic_import_service.commit_session_import(
                session_id, assignments, tag_assignments, exclude_sources=exclude_sources
            )
        except ValueError as exc:
            # 例如目录里一张图片都没有
            return 0, str(exc), skipped
        finally:
            try:
                local_comic_import_service.clear_session(session_id)
            except Exception:
                pass
        imported = int(result.get("imported_count") or 0)
        failed = int(result.get("failed_count") or 0)
        message = f"新增 {imported} 部漫画" if imported else "没有新漫画"
        if result.get("authors_updated"):
            message += f"，更新 {result['authors_updated']} 部的作者"
        if failed:
            message += f"，{failed} 部导入失败"
        return imported, message + cls._skipped_text(skipped), skipped

    @staticmethod
    def _skipped_text(skipped: List[Dict[str, str]]) -> str:
        return f"，{len(skipped)} 个压缩包没有导入" if skipped else ""

    # ---------- 漫画文件夹：手动调整分组 ----------

    def _comic_folder(self, folder_id: str) -> Dict[str, Any]:
        with self._state_lock:
            folder = next((dict(item) for item in self._read_state()["folders"] if item.get("id") == folder_id), None)
        if folder is None:
            raise ValueError("监视文件夹不存在")
        if folder.get("content_type") != "comic":
            raise ValueError("只有漫画文件夹可以调整分组")
        if not os.path.isdir(str(folder.get("path") or "")):
            raise ValueError("文件夹不存在或当前无法访问")
        return folder

    def open_comic_layout(self, folder_id: str) -> Dict[str, Any]:
        """扫一遍文件夹，返回目录树和现在生效的标记（手动调整过的 + 新目录按默认规则），供导入页编辑"""
        from application.local_comic_import_service import local_comic_import_service

        folder = self._comic_folder(folder_id)
        session = local_comic_import_service.create_session_from_path(folder["path"], import_mode="softlink_ref")
        session_id = str(session.get("session_id") or "")
        assignments, tag_assignments = merge_saved_layers(session.get("tree") or {}, folder.get("layer_marks"))
        local_comic_import_service._save_assignments_to_meta(session_id, assignments, tag_assignments)
        session["saved_assignments"] = assignments
        session["saved_tag_assignments"] = tag_assignments
        session["watch_folder"] = self._present_folder(folder)
        return session

    def save_comic_layout(
        self,
        folder_id: str,
        session_id: str,
        assignments: Dict[str, Any],
        tag_assignments: Any,
    ) -> Dict[str, Any]:
        """保存手动标记并按它导入一遍；返回按新标记已经不算作品的旧条目，由用户决定要不要移除"""
        from application.local_comic_import_service import local_comic_import_service as importer

        folder = self._comic_folder(folder_id)
        tree, _node_map = importer._load_session_tree_and_node_map(session_id)
        marks = build_saved_layer_marks(tree, assignments, tag_assignments)
        if not marks["assignments"]:
            raise ValueError("请至少标记一层作品或作者")
        tags = {node_id: True for node_id in marks["tags"]}
        if not self._sync_lock.acquire(timeout=1):
            raise RuntimeError("已有同步任务在进行，请稍后再试")
        self._running_folder_id = folder_id
        try:
            old_roles, old_tags = merge_saved_layers(tree, folder.get("layer_marks"))
            old_items, _tree, _map = importer._build_session_export_payload(session_id, old_roles, old_tags)
            items, _tree, _map = importer._build_session_export_payload(session_id, marks["assignments"], tags)
            authors_updated = importer.update_imported_authors(items, old_items)
            result = importer.commit_session_import(session_id, marks["assignments"], tags)
        finally:
            self._running_folder_id = ""
            self._sync_lock.release()
            try:
                importer.clear_session(session_id)
            except Exception:
                pass
        imported = int(result.get("imported_count") or 0)
        failed = int(result.get("failed_count") or 0)
        message = f"已按调整后的分组同步，新增 {imported} 部漫画" if imported else "已按调整后的分组同步，没有新漫画"
        if authors_updated:
            message += f"，更新 {authors_updated} 部的作者"
        if failed:
            message += f"，{failed} 部导入失败"
        skipped = self._skipped_archives(folder["path"], tree, items)
        message += self._skipped_text(skipped)
        self._update_folder(
            folder_id,
            {
                "layer_marks": {**marks, "updated_at": _now()},
                "last_sync_at": _now(),
                "last_status": "ok",
                "last_message": message,
                "last_imported": imported,
                "skipped_archives": skipped[:MAX_LISTED_ARCHIVES],
                "skipped_archive_count": len(skipped),
            },
        )
        self._missing_cache.clear()
        works = {os.path.normcase(os.path.abspath(str(item.get("作品文件地址") or ""))) for item in items}
        app_logger.info(f"调整漫画文件夹分组: path={folder['path']}, works={len(works)}, imported={imported}")
        return {
            "imported": imported,
            "failed": failed,
            "message": message,
            "stale": self._stale_comics(folder["path"], works),
        }

    def preview_comic_layout(self, folder_id: str, session_id: str, assignments: Dict[str, Any], tag_assignments: Any) -> Dict[str, Any]:
        """按当前标记会得到哪些作品（不导入）"""
        from application.local_comic_import_service import local_comic_import_service as importer

        folder = self._comic_folder(folder_id)
        tree, _node_map = importer._load_session_tree_and_node_map(session_id)
        marks = build_saved_layer_marks(tree, assignments, tag_assignments)
        tags = {node_id: True for node_id in marks["tags"]}
        items, _tree, _map = importer._build_session_export_payload(session_id, marks["assignments"], tags)
        works = [
            {
                "source": os.path.relpath(str(item.get("作品文件地址") or ""), folder["path"]),
                "author": str(item.get("作者名称") or ""),
                "tags": list(item.get("标签名称列表") or []),
                "images": int(item.get("图片数量") or 0),
            }
            for item in items
        ]
        works.sort(key=lambda item: item["source"])
        return {"items": works}

    def reset_comic_layout(self, folder_id: str) -> Dict[str, Any]:
        """丢掉手动标记，之后同步重新按默认规则判断"""
        self._comic_folder(folder_id)
        with self._state_lock:
            state = self._read_state()
            for folder in state["folders"]:
                if folder.get("id") == folder_id:
                    folder.pop("layer_marks", None)
                    self._write_state(state)
                    return self._present_folder(folder)
        raise ValueError("监视文件夹不存在")

    def _stale_comics(self, folder_path: str, works: set) -> List[Dict[str, Any]]:
        """这个文件夹里引用导入、文件还在、但按现在的分组已经不是作品的条目（比如被当成作品的分类文件夹）"""
        from application.local_comic_import_service import local_comic_import_service as importer

        root = os.path.normcase(os.path.abspath(folder_path)).rstrip("\\/") + os.sep
        stale: List[Dict[str, Any]] = []
        for comic in importer._db_storage.read_document().get("comics", []) or []:
            if not isinstance(comic, dict) or comic.get("is_deleted"):
                continue
            source = str(comic.get("import_source") or "").strip()
            if not source or source.startswith("softref://"):
                continue
            key = os.path.normcase(os.path.abspath(source))
            if not key.startswith(root) or key in works or not os.path.isdir(source):
                continue
            stale.append(
                {
                    "id": str(comic.get("id") or ""),
                    "title": str(comic.get("title") or ""),
                    "author": str(comic.get("author") or ""),
                    "source": os.path.relpath(source, folder_path),
                    "current_page": int(comic.get("current_page") or 0),
                    "total_page": int(comic.get("total_page") or 0),
                }
            )
        stale.sort(key=lambda item: item["source"])
        return stale

    # ---------- 导入后自动处理（视频） ----------

    def is_auto_process_enabled(self) -> bool:
        with self._state_lock:
            return bool(self._read_state().get("auto_process_videos", True))

    def get_processing_status(self) -> Dict[str, Any]:
        with self._process_lock:
            return {
                "running_id": self._process_running_id,
                "queued": len(self._process_queue),
                **self._process_stats,
            }

    def enqueue_video_post_processing(self, video_ids: List[str], force: bool = False) -> int:
        """把视频排进自动处理队列；开关关闭时（且非强制）不做任何事。返回新入队数量。"""
        if not force and not self.is_auto_process_enabled():
            return 0
        added = 0
        with self._process_lock:
            for raw_id in video_ids or []:
                video_id = str(raw_id or "").strip()
                if not video_id or video_id in self._process_pending:
                    continue
                self._process_pending.add(video_id)
                self._process_queue.append(video_id)
                added += 1
            if added and not (self._process_thread and self._process_thread.is_alive()):
                self._process_thread = threading.Thread(
                    target=self._process_loop, name=f"local-video-process-{self._space_mode}", daemon=True
                )
                self._process_thread.start()
        if added:
            self._process_wakeup.set()
        return added

    def enqueue_existing_videos(self) -> int:
        """把库里还没封面、或还能补全信息的本地视频全部排进队列（「处理现有视频」按钮）。"""
        from application.video_app_service import VideoAppService

        service = VideoAppService()
        service.repair_junk_local_video_titles()
        service.repair_video_creator_actor_duplicates()
        ids = [
            video.id
            for video in service._video_repo.get_all()
            if service.needs_post_import_processing(video)
        ]
        return self.enqueue_video_post_processing(ids, force=True)

    def _process_loop(self) -> None:
        set_current_space_mode(self._space_mode)
        from application.video_app_service import VideoAppService

        service = VideoAppService()
        adapters = None
        idle_rounds = 0
        # 处理结果攒一批再写库
        pending: Dict[str, Dict[str, Any]] = {}
        flushed_at = time.monotonic()
        while not self._stop.is_set():
            with self._process_lock:
                video_id = self._process_queue.popleft() if self._process_queue else ""
                self._process_running_id = video_id
            if not video_id:
                # 队列空了：适配器缓存作废（插件配置可能变了），等新任务；长时间空闲则退出线程
                adapters = None
                self._process_wakeup.clear()
                if not self._process_wakeup.wait(60):
                    idle_rounds += 1
                    if idle_rounds >= 5:
                        with self._process_lock:
                            if not self._process_queue:
                                self._process_thread = None
                                return
                continue
            idle_rounds = 0
            try:
                if adapters is None:
                    try:
                        adapters = service._build_video_metadata_adapters()
                    except Exception as exc:
                        error_logger.error(f"构建视频刮削适配器失败: {exc}")
                        adapters = {}
                result = service.auto_process_local_video(video_id, adapters=adapters, pending=pending)
                with self._process_lock:
                    self._process_stats["done"] += 1
                    self._process_stats["enriched"] += 1 if result.get("enriched") else 0
                    self._process_stats["thumbnails"] += 1 if result.get("thumbnail") else 0
                    self._process_stats["last_finished_at"] = _now()
            except Exception as exc:
                error_logger.error(f"本地视频导入后处理失败: id={video_id}, error={exc}")
            finally:
                if pending and (
                    not self._process_queue
                    or self._stop.is_set()
                    or len(pending) >= PROCESS_BATCH_SIZE
                    or time.monotonic() - flushed_at >= PROCESS_BATCH_SECONDS
                ):
                    try:
                        service.apply_processed_fields(pending)
                    except Exception as exc:
                        error_logger.error(f"写入本地视频处理结果失败: {exc}")
                    pending.clear()
                    flushed_at = time.monotonic()
                with self._process_lock:
                    self._process_pending.discard(video_id)
                    self._process_running_id = ""

    # ---------- 后台 ----------

    def start(self) -> None:
        if self._thread and self._thread.is_alive():
            return
        self._stop.clear()
        self._thread = threading.Thread(target=self._run_loop, name=f"local-watch-{self._space_mode}", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()

    def _migrate_video_creator_to_maker(self) -> None:
        """一次性迁移：视频「作者」改为表示片商。清掉以前填的第一位演员；
        有清理时（即第一次升级）且开启了导入后自动处理，就把这些本地视频排队补片商。"""
        from application.video_app_service import VideoAppService

        service = VideoAppService()
        if service.repair_video_creator_actor_duplicates() <= 0:
            return
        if not self.is_auto_process_enabled():
            return
        ids = [video.id for video in service._video_repo.get_all() if service._needs_maker_backfill(video)]
        if ids:
            self.enqueue_video_post_processing(ids)

    def _run_loop(self) -> None:
        set_current_space_mode(self._space_mode)
        if self._stop.wait(STARTUP_DELAY_SECONDS):
            return
        try:
            from application.video_app_service import VideoAppService

            VideoAppService().repair_junk_local_video_titles()
        except Exception as exc:
            error_logger.error(f"修复本地视频异常标题失败: {exc}")
        # 要下载图片，可能较慢，单独跑，不耽误下面的自动同步
        threading.Thread(target=self._repair_shared_video_assets, name="video-asset-repair", daemon=True).start()
        try:
            self._migrate_video_creator_to_maker()
        except Exception as exc:
            error_logger.error(f"视频片商迁移失败: {exc}")
        try:
            from application.comic_app_service import ComicAppService

            # 一次性：已有漫画标题里的 [DL版] / [フルカラー] 转成普通标签（之后只处理新导入的）
            ComicAppService().apply_title_marker_tags()
        except Exception as exc:
            error_logger.error(f"漫画标题标记转标签失败: {exc}")
        while not self._stop.is_set():
            try:
                self._maybe_auto_sync()
            except Exception as exc:
                error_logger.error(f"监视文件夹自动同步异常: {exc}")
            self._stop.wait(LOOP_TICK_SECONDS)

    def _repair_shared_video_assets(self) -> None:
        set_current_space_mode(self._space_mode)
        try:
            from application.video_app_service import VideoAppService

            VideoAppService().repair_shared_video_assets()
        except Exception as exc:
            error_logger.error(f"修复视频串图失败: {exc}")

    def _maybe_auto_sync(self) -> None:
        with self._state_lock:
            state = self._read_state()
        if not state.get("auto_sync") or not any(folder.get("enabled", True) for folder in state["folders"]):
            return
        interval = max(MIN_INTERVAL_MINUTES, int(state.get("interval_minutes") or DEFAULT_INTERVAL_MINUTES)) * 60
        last = str(state.get("last_auto_sync_at") or "")
        if last:
            try:
                if time.time() - datetime.strptime(last, "%Y-%m-%dT%H:%M:%S").timestamp() < interval:
                    return
            except ValueError:
                pass
        try:
            self.sync_all()
        except RuntimeError:
            # 手动同步正在进行，下一轮再试
            pass

    # ---------- 失效检测 ----------

    @staticmethod
    def _decode_softref(locator: str) -> Dict[str, Any]:
        encoded = locator[len("softref://"):]
        try:
            padding = "=" * ((4 - len(encoded) % 4) % 4)
            payload = json.loads(base64.urlsafe_b64decode((encoded + padding).encode("ascii")).decode("utf-8"))
            return payload if isinstance(payload, dict) else {}
        except Exception:
            return {}

    @staticmethod
    def _root_offline(path: str, roots: Dict[str, bool]) -> bool:
        """文件所在的磁盘（D:\\）或网络共享现在连不上：多半是没插好 / 没开机，不能当成文件被删。roots 记住查过的。"""
        drive = os.path.splitdrive(os.path.expandvars(str(path or "").strip()))[0]
        if not drive:
            return False
        if drive not in roots:
            roots[drive] = not os.path.exists(drive + os.sep)
        return roots[drive]

    def _comic_source_state(self, comic) -> Optional[tuple]:
        """返回（失效原因，源文件路径）；文件正常时原因是空串；不是本地文件的条目返回 None。"""
        from application.persisted_content_metadata import resolve_data_relative_path

        if str(getattr(comic, "storage_mode", "") or "").strip().lower() == "soft_ref":
            locator = str(getattr(comic, "soft_ref_locator", "") or getattr(comic, "import_source", "") or "").strip()
            if not locator:
                return "缺少源文件位置", ""
            if locator.startswith("softref://"):
                payload = self._decode_softref(locator)
                archive = str(payload.get("top_archive_path") or payload.get("source_path") or "").strip()
                return ("" if archive and os.path.isfile(archive) else "源压缩包已不存在"), archive
            return ("" if os.path.exists(locator) else "源文件夹已不存在"), locator

        relative = str(getattr(comic, "storage_path_relative", "") or "").strip()
        if not relative:
            return None
        absolute = resolve_data_relative_path(relative)
        if not absolute:
            return None
        return ("" if os.path.exists(absolute) else "漫画目录已不存在"), absolute

    def _scan_comics(self) -> List[Dict[str, Any]]:
        from infrastructure.persistence.repositories import ComicJsonRepository

        items = []
        roots: Dict[str, bool] = {}
        for comic in ComicJsonRepository().get_all():
            if getattr(comic, "is_deleted", False):
                continue
            state = self._comic_source_state(comic)
            if not state or not state[0]:
                continue
            offline = self._root_offline(state[1], roots)
            items.append({
                "id": comic.id,
                "title": comic.title or comic.id,
                "cover_path": getattr(comic, "cover_path", "") or "",
                "status": "missing",
                "reason": OFFLINE_REASON if offline else state[0],
                "offline": offline,
                "location": str(getattr(comic, "import_source", "") or getattr(comic, "storage_path_relative", "") or ""),
            })
        return items

    @staticmethod
    def _is_local_video(video) -> bool:
        display = getattr(video, "display", {}) or {}
        return bool(
            str(getattr(video, "source_origin", "") or "") == "local_import"
            or (isinstance(display, dict) and display.get("local_episodes"))
            or str(getattr(video, "local_source_path", "") or "").strip()
            or str(getattr(video, "local_video_path", "") or "").strip()
        )

    def _scan_videos(self, video_service=None) -> List[Dict[str, Any]]:
        from application.video_app_service import VideoAppService

        service = video_service or VideoAppService()
        items = []
        roots: Dict[str, bool] = {}
        for video in service._video_repo.get_all():
            if getattr(video, "is_deleted", False) or not self._is_local_video(video):
                continue
            display = getattr(video, "display", {}) or {}
            stored_episodes = display.get("local_episodes") if isinstance(display, dict) else []
            missing_indexes: List[int] = []
            total = 0
            first_location = ""
            offline = False
            if isinstance(stored_episodes, list) and stored_episodes:
                for index, episode in enumerate(stored_episodes, start=1):
                    if not isinstance(episode, dict):
                        continue
                    total += 1
                    if not first_location:
                        first_location = str(episode.get("source_path") or episode.get("relative_path") or "")
                    if not service._extract_local_episode_path(video, episode):
                        missing_indexes.append(index)
                        offline = offline or self._root_offline(episode.get("source_path"), roots)
            else:
                total = 1
                first_location = str(getattr(video, "local_source_path", "") or getattr(video, "local_video_path", "") or "")
                if not service.resolve_local_video_file_path(video.id):
                    missing_indexes.append(1)
                    offline = self._root_offline(first_location, roots)
            if not missing_indexes:
                continue
            all_missing = len(missing_indexes) >= total
            items.append({
                "id": video.id,
                "title": video.title or getattr(video, "code", "") or video.id,
                "cover_path": getattr(video, "cover_path_local", "") or getattr(video, "cover_path", "") or "",
                "status": "missing" if all_missing else "partial",
                "offline": offline,
                "reason": OFFLINE_REASON if offline else "视频文件已不存在" if all_missing else f"{len(missing_indexes)}/{total} 个分P文件已不存在",
                "missing_episodes": missing_indexes,
                "episode_count": total,
                "location": first_location,
            })
        return items

    def scan_missing(self, content_type: str, *, use_cache: bool = True) -> Dict[str, Any]:
        content_type = str(content_type or "").strip().lower()
        if content_type not in CONTENT_TYPES:
            raise ValueError("content_type 必须是 comic 或 video")
        cached = self._missing_cache.get(content_type)
        if use_cache and cached and time.time() - cached["at"] < MISSING_CACHE_SECONDS:
            return cached["payload"]
        items = self._scan_videos() if content_type == "video" else self._scan_comics()
        payload = {
            "content_type": content_type,
            "count": sum(1 for item in items if not item["offline"]),
            "offline_count": sum(1 for item in items if item["offline"]),
            "items": items,
            "checked_at": _now(),
        }
        self._missing_cache[content_type] = {"at": time.time(), "payload": payload}
        return payload

    def cleanup_missing(self, content_type: str, ids: Optional[List[str]] = None) -> Dict[str, Any]:
        """删除失效条目的库记录；部分失效的视频只去掉丢失的分P。磁盘文件一律不动。"""
        content_type = str(content_type or "").strip().lower()
        fresh = self.scan_missing(content_type, use_cache=False)
        wanted = {str(item) for item in ids} if ids is not None else None
        # 清理全部时跳过磁盘没连上的；单独选中的照办
        targets = [item for item in fresh["items"] if (not item["offline"] if wanted is None else item["id"] in wanted)]

        removed_ids: List[str] = []
        pruned_ids: List[str] = []
        if content_type == "comic":
            from infrastructure.persistence.repositories import ComicJsonRepository

            removed_ids = [item["id"] for item in targets]
            if removed_ids:
                ComicJsonRepository().delete_many_by_ids(removed_ids)
        else:
            from application.video_app_service import VideoAppService

            service = VideoAppService()
            for item in targets:
                if item["status"] == "missing":
                    removed_ids.append(item["id"])
                    continue
                if self._prune_video_episodes(service, item["id"], set(item.get("missing_episodes") or [])):
                    pruned_ids.append(item["id"])
            if removed_ids:
                service._video_repo.delete_many_by_ids(removed_ids)

        self._missing_cache.clear()
        app_logger.info(f"清理失效本地内容: type={content_type}, removed={len(removed_ids)}, pruned={len(pruned_ids)}")
        return {
            "removed_count": len(removed_ids),
            "pruned_count": len(pruned_ids),
            "removed_ids": removed_ids,
            "pruned_ids": pruned_ids,
            "remaining": self.scan_missing(content_type, use_cache=False)["count"],
        }

    @staticmethod
    def _prune_video_episodes(service, video_id: str, missing_indexes: set) -> bool:
        video = service._video_repo.get_by_id(video_id)
        if not video:
            return False
        display = dict(getattr(video, "display", {}) or {})
        episodes = [episode for episode in display.get("local_episodes") or [] if isinstance(episode, dict)]
        kept = [episode for index, episode in enumerate(episodes, start=1) if index not in missing_indexes]
        if not kept or len(kept) == len(episodes):
            return False
        rebuilt = []
        for position, episode in enumerate(kept, start=1):
            path = service._extract_local_episode_path(video, episode)
            entry = service._build_local_episode_entry(video.id, path, index=position) if path else dict(episode)
            entry["index"] = position
            entry["name"] = str(episode.get("name") or entry.get("name") or f"第 {position} 集")
            rebuilt.append(entry)
        display["local_episodes"] = rebuilt
        video.display = display
        video.total_units = len(rebuilt)
        video.current_unit = max(1, min(int(getattr(video, "current_unit", 1) or 1), len(rebuilt)))
        return bool(service._video_repo.save(video))


_SERVICES: Dict[str, LocalLibraryWatchService] = {}
_SERVICES_LOCK = threading.Lock()


def get_local_library_watch_service(space_mode: Optional[str] = None) -> LocalLibraryWatchService:
    mode = str(space_mode or get_current_space_mode() or "normal")
    with _SERVICES_LOCK:
        service = _SERVICES.get(mode)
        if service is None:
            service = LocalLibraryWatchService(space_mode=mode)
            _SERVICES[mode] = service
        return service
