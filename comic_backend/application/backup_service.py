"""数据备份：把库、标签、清单、进度、设置等数据文件按时间点打包，可以整体恢复到某个时间。

- 每分钟看一次，内容变了才存新的一份，两份之间至少隔 10 分钟。
- 一份是一个 zip（几百 KB）：<META_DIR>/backup/snapshots/20261224_153000.zip
- 保留：最近 2 小时的都留，24 小时内每小时一份，30 天内每天一份，半年内每周一份；手动备份和「恢复前」的多留一阵。
- 可以指定另一个文件夹（最好在别的盘），每份都再存一份过去；那个盘不在时等它回来再补。
- 不含：漫画和视频文件、封面、缓存，以及插件的登录 Cookie 和配对信息（不把凭据多存一份）。
"""
from __future__ import annotations

import hashlib
import json
import os
import re
import shutil
import threading
import zipfile
from datetime import datetime, timedelta
from typing import Any, Dict, Iterable, List, Optional, Set

from core.storage_layout import get_current_space_mode, get_meta_dir, set_current_space_mode
from infrastructure.common.result import ServiceResult
from infrastructure.logger import app_logger, error_logger

WATCH_FOLDERS_FILE = "local_watch_folders.json"
BACKUP_FILES = (
    "comics_database.json",
    "recommendations_database.json",
    "videos_database.json",
    "video_recommendations_database.json",
    "tags_database.json",
    "lists_database.json",
    "actors_database.json",
    "authors_database.json",
    "reading_history_database.json",
    "playback_positions.json",
    "comic_bookmarks.json",
    "user_config.json",
    "ui_state_database.json",
    WATCH_FOLDERS_FILE,
)
COUNTED = {
    "comics": ("comics_database.json", "comics"),
    "videos": ("videos_database.json", "videos"),
    "tags": ("tags_database.json", "tags"),
    "lists": ("lists_database.json", "lists"),
}
MANIFEST = "manifest.json"
SETTINGS_FILE = "backup_settings.json"
EXTRA_FOLDER = "Ultimate备份"
KINDS = ("auto", "manual", "restore")
NAME_PATTERN = re.compile(r"^(\d{8}_\d{6})(?:-(manual|restore))?\.zip$")

CHECK_SECONDS = 60
MIN_INTERVAL = timedelta(minutes=10)
KEEP_ALL_FOR = timedelta(hours=2)
HOURLY_FOR = timedelta(hours=24)
DAILY_FOR = timedelta(days=30)
WEEKLY_FOR = timedelta(weeks=26)
MAX_KEPT_BY_HAND = 20
# 旧版的三级备份（每个库各存几份）：新备份攒够这么久后删掉
OLD_TIERS_KEEP = timedelta(days=7)


def snapshot_time(name: str) -> Optional[datetime]:
    match = NAME_PATTERN.match(name or "")
    if not match:
        return None
    try:
        return datetime.strptime(match.group(1), "%Y%m%d_%H%M%S")
    except ValueError:
        return None


def snapshot_kind(name: str) -> str:
    match = NAME_PATTERN.match(name or "")
    return (match.group(2) if match else "") or "auto"


def names_to_keep(names: Iterable[str], now: datetime) -> Set[str]:
    """每个时间段留最新的一份；最新的一份永远留着。"""
    dated = sorted(((snapshot_time(name), name) for name in names if snapshot_time(name)), reverse=True)
    keep: Set[str] = {dated[0][1]} if dated else set()
    seen: Set[tuple] = set()
    by_hand = 0
    for when, name in dated:
        age = now - when
        if snapshot_kind(name) != "auto":
            by_hand += 1
            if by_hand <= MAX_KEPT_BY_HAND and age <= WEEKLY_FOR:
                keep.add(name)
            continue
        if age <= KEEP_ALL_FOR:
            keep.add(name)
            continue
        if age <= HOURLY_FOR:
            bucket = ("hour", when.strftime("%Y%m%d%H"))
        elif age <= DAILY_FOR:
            bucket = ("day", when.strftime("%Y%m%d"))
        elif age <= WEEKLY_FOR:
            bucket = ("week", *when.isocalendar()[:2])
        else:
            continue
        if bucket not in seen:
            seen.add(bucket)
            keep.add(name)
    return keep


class BackupService:
    def __init__(self, meta_dir: str, space_mode: str = "normal"):
        self._meta_dir = str(meta_dir)
        self._space_mode = str(space_mode or "normal")
        self._dir = os.path.join(self._meta_dir, "backup", "snapshots")
        self._lock = threading.RLock()
        self._stop = threading.Event()
        self._thread: Optional[threading.Thread] = None
        self._last_signature: Optional[tuple] = None
        self._last_digest = ""
        self._manifests: Dict[tuple, Dict[str, Any]] = {}
        self._extra_error = ""

    # ---------- 设置 ----------

    def _settings_path(self) -> str:
        return os.path.join(self._meta_dir, SETTINGS_FILE)

    def _extra_root(self) -> str:
        """用户选的文件夹；没设置返回空串。"""
        try:
            with open(self._settings_path(), "r", encoding="utf-8") as handle:
                return str(json.load(handle).get("extra_dir") or "").strip()
        except FileNotFoundError:
            return ""
        except Exception as exc:
            error_logger.error(f"读取备份设置失败: {exc}")
            return ""

    def _extra_dir(self) -> str:
        root = self._extra_root()
        return os.path.join(root, EXTRA_FOLDER, self._space_mode) if root else ""

    def set_extra_dir(self, value: Any) -> ServiceResult:
        path = str(value or "").strip().strip('"')
        if path:
            path = os.path.abspath(path)
            if not os.path.isdir(path):
                return ServiceResult.error("这个文件夹不存在")
            if os.path.normcase(path).startswith(os.path.normcase(os.path.abspath(self._meta_dir))):
                return ServiceResult.error("请选数据目录以外的文件夹，最好在另一块硬盘上")
            probe = os.path.join(path, EXTRA_FOLDER, self._space_mode)
            try:
                os.makedirs(probe, exist_ok=True)
                test_file = os.path.join(probe, ".write-test")
                with open(test_file, "w", encoding="utf-8") as handle:
                    handle.write("ok")
                os.remove(test_file)
            except OSError as exc:
                return ServiceResult.error(f"这个文件夹不能写入：{exc.strerror or exc}")
        with self._lock:
            os.makedirs(self._meta_dir, exist_ok=True)
            self._write_json(self._settings_path(), {"extra_dir": path})
            self._extra_error = ""
            self._mirror()
        return ServiceResult.ok(self.overview(), "已保存" if path else "已关闭另存")

    # ---------- 备份 ----------

    def _files(self) -> List[str]:
        return [name for name in BACKUP_FILES if os.path.isfile(os.path.join(self._meta_dir, name))]

    def _signature(self) -> tuple:
        result = []
        for name in self._files():
            stat = os.stat(os.path.join(self._meta_dir, name))
            result.append((name, stat.st_mtime_ns, stat.st_size))
        return tuple(result)

    @staticmethod
    def _names(folder: str) -> List[str]:
        try:
            return sorted(name for name in os.listdir(folder) if snapshot_time(name))
        except OSError:
            return []

    def _latest_digest(self) -> str:
        if not self._last_digest:
            names = self._names(self._dir)
            if names:
                self._last_digest = str(self._manifest(self._dir, names[-1]).get("digest") or "")
        return self._last_digest

    def create(self, kind: str = "auto") -> str:
        """存一份，返回文件名；自动备份时内容没变就不存，返回空串。"""
        if kind not in KINDS:
            raise ValueError("kind 无效")
        with self._lock:
            contents: Dict[str, bytes] = {}
            counts: Dict[str, int] = {}
            for name in self._files():
                with open(os.path.join(self._meta_dir, name), "rb") as handle:
                    raw = handle.read()
                document = json.loads(raw.decode("utf-8"))  # 坏文件不存进备份，也不拿它挤掉好的
                contents[name] = raw
                for key, (file_name, root) in COUNTED.items():
                    if file_name == name:
                        items = document.get(root) or []
                        counts[key] = sum(1 for item in items if isinstance(item, dict) and not item.get("is_deleted"))
            if not contents:
                return ""
            digest = hashlib.sha1()
            for name, raw in contents.items():
                digest.update(name.encode("utf-8") + b"\0" + hashlib.sha1(raw).digest())
            content_digest = digest.hexdigest()
            if kind == "auto" and content_digest == self._latest_digest():
                return ""

            now = datetime.now()
            os.makedirs(self._dir, exist_ok=True)
            suffix = "" if kind == "auto" else f"-{kind}"
            taken = {snapshot_time(existing) for existing in self._names(self._dir)}
            while now.replace(microsecond=0) in taken:  # 同一秒的分不出先后
                now += timedelta(seconds=1)
            name = f"{now:%Y%m%d_%H%M%S}{suffix}.zip"
            path = os.path.join(self._dir, name)
            manifest = {
                "created_at": now.isoformat(timespec="seconds"),
                "kind": kind,
                "digest": content_digest,
                "counts": counts,
                "files": sorted(contents),
            }
            temp_path = f"{path}.tmp"
            with zipfile.ZipFile(temp_path, "w", zipfile.ZIP_DEFLATED) as archive:
                archive.writestr(MANIFEST, json.dumps(manifest, ensure_ascii=False))
                for file_name, raw in contents.items():
                    archive.writestr(file_name, raw)
            os.replace(temp_path, path)
            self._last_digest = content_digest
            self._thin(self._dir)
            self._mirror()
            self._remove_old_tiers()
            return name

    def _thin(self, folder: str) -> None:
        names = self._names(folder)
        keep = names_to_keep(names, datetime.now())
        for name in names:
            if name not in keep:
                try:
                    os.remove(os.path.join(folder, name))
                except OSError as exc:
                    error_logger.warning(f"删除过期备份失败: {name}, {exc}")

    def _mirror(self) -> None:
        """把本机有、另存文件夹没有的补过去。盘不在时记下原因，下次再试。"""
        root = self._extra_root()
        if not root:
            self._extra_error = ""
            return
        target = self._extra_dir()
        try:
            if not os.path.isdir(root):
                raise OSError("找不到这个文件夹，可能是硬盘没接上")
            os.makedirs(target, exist_ok=True)
            existing = set(self._names(target))
            wanted = names_to_keep(existing | set(self._names(self._dir)), datetime.now())
            for name in self._names(self._dir):
                if name in wanted and name not in existing:
                    temp_path = os.path.join(target, f"{name}.tmp")
                    shutil.copy2(os.path.join(self._dir, name), temp_path)
                    os.replace(temp_path, os.path.join(target, name))
            self._thin(target)
            self._extra_error = ""
        except OSError as exc:
            message = str(exc.strerror or exc)
            if message != self._extra_error:
                error_logger.warning(f"备份另存失败: {target}, {message}")
            self._extra_error = message

    def _remove_old_tiers(self) -> None:
        names = self._names(self._dir)
        if not names or datetime.now() - snapshot_time(names[0]) < OLD_TIERS_KEEP:
            return
        parent = os.path.dirname(self._dir)
        for name in BACKUP_FILES:
            stem = os.path.splitext(name)[0]
            folder = os.path.join(parent, stem)
            if not os.path.isdir(folder):
                continue
            for file_name in os.listdir(folder):
                if file_name.startswith(f"{stem}_tier") and file_name.endswith((".bkp", ".time")):
                    try:
                        os.remove(os.path.join(folder, file_name))
                    except OSError:
                        pass
            try:
                os.rmdir(folder)
            except OSError:
                pass

    # ---------- 查看 / 恢复 ----------

    def _manifest(self, folder: str, name: str) -> Dict[str, Any]:
        path = os.path.join(folder, name)
        try:
            stat = os.stat(path)
            key = (path, stat.st_mtime_ns, stat.st_size)
            if key not in self._manifests:
                with zipfile.ZipFile(path) as archive:
                    self._manifests[key] = json.loads(archive.read(MANIFEST).decode("utf-8"))
            return self._manifests[key]
        except Exception as exc:
            error_logger.warning(f"备份文件打不开: {path}, {exc}")
            return {}

    def overview(self) -> Dict[str, Any]:
        extra = self._extra_dir()
        local_names, extra_names = set(self._names(self._dir)), set(self._names(extra)) if extra else set()
        snapshots = []
        for name in sorted(local_names | extra_names, reverse=True):
            folder = self._dir if name in local_names else extra
            manifest = self._manifest(folder, name)
            if not manifest:
                continue
            snapshots.append({
                "name": name,
                "created_at": snapshot_time(name).isoformat(timespec="seconds"),
                "kind": snapshot_kind(name),
                "size_bytes": os.path.getsize(os.path.join(folder, name)),
                "counts": manifest.get("counts") or {},
                "in_local": name in local_names,
                "in_extra": name in extra_names,
            })
        root = self._extra_root()
        data_drive = os.path.splitdrive(os.path.abspath(self._meta_dir))[0].lower()
        return {
            "snapshots": snapshots,
            "extra_dir": root,
            "extra_error": self._extra_error,
            "extra_same_drive": bool(root) and os.path.splitdrive(root)[0].lower() == data_drive,
        }

    def restore(self, name: Any) -> ServiceResult:
        name = str(name or "").strip()
        if not snapshot_time(name):
            return ServiceResult.error("备份名称无效")
        with self._lock:
            path = next(
                (p for p in (os.path.join(folder, name) for folder in (self._dir, self._extra_dir()) if folder) if os.path.isfile(p)),
                "",
            )
            if not path:
                return ServiceResult.error("这份备份已经不在了")
            try:
                with zipfile.ZipFile(path) as archive:
                    inside = set(archive.namelist())
                    documents = {
                        file_name: json.loads(archive.read(file_name).decode("utf-8"))
                        for file_name in BACKUP_FILES if file_name in inside
                    }
            except Exception as exc:
                error_logger.error(f"读取备份失败: {path}, {exc}")
                return ServiceResult.error("这份备份损坏了，没有做任何改动")
            if not documents or not all(isinstance(document, dict) for document in documents.values()):
                return ServiceResult.error("这份备份里没有可用的数据，没有做任何改动")
            try:
                before = self.create("restore")
            except Exception as exc:
                error_logger.error(f"恢复前备份失败: {exc}")
                return ServiceResult.error("恢复前没能备份现在的数据，已取消，没有做任何改动")

            failed = [file_name for file_name, document in documents.items() if not self._write_document(file_name, document)]
            app_logger.info(f"已恢复到备份 {name}，恢复前的数据存为 {before}，失败 {failed}")
            if failed:
                return ServiceResult.error(f"有 {len(failed)} 个文件没能写入：{'、'.join(failed)}。恢复前的数据已另存，可以再恢复回去")
            return ServiceResult.ok({"restored": name, "before": before}, "已恢复")

    def _write_document(self, file_name: str, document: Dict[str, Any]) -> bool:
        try:
            if file_name == WATCH_FOLDERS_FILE:
                from application.local_library_watch_service import get_local_library_watch_service

                get_local_library_watch_service().replace_state(document)
                return True
            from infrastructure.persistence.json_storage import JsonStorage

            return bool(JsonStorage(os.path.join(self._meta_dir, file_name)).write(document))
        except Exception as exc:
            error_logger.error(f"恢复 {file_name} 失败: {exc}")
            return False

    @staticmethod
    def _write_json(path: str, payload: Dict[str, Any]) -> None:
        temp_path = f"{path}.tmp"
        with open(temp_path, "w", encoding="utf-8") as handle:
            json.dump(payload, handle, ensure_ascii=False, indent=2)
        os.replace(temp_path, path)

    # ---------- 定时 ----------

    def tick(self) -> None:
        with self._lock:
            signature = self._signature()
            names = self._names(self._dir)
            last = snapshot_time(names[-1]) if names else None
            if signature != self._last_signature and (last is None or abs(datetime.now() - last) >= MIN_INTERVAL):
                self.create("auto")
                self._last_signature = signature
            elif self._extra_error:
                self._mirror()  # 硬盘接回来了就补上

    def start(self) -> None:
        if self._thread and self._thread.is_alive():
            return
        self._stop.clear()

        def loop() -> None:
            set_current_space_mode(self._space_mode)
            while True:
                try:
                    self.tick()
                except Exception as exc:
                    error_logger.error(f"自动备份失败: {exc}")
                if self._stop.wait(CHECK_SECONDS):
                    return

        self._thread = threading.Thread(target=loop, name=f"backup-{self._space_mode}", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()


_services: Dict[str, BackupService] = {}
_services_lock = threading.Lock()


def get_backup_service() -> BackupService:
    """当前空间的备份服务。"""
    mode = get_current_space_mode()
    meta_dir = os.path.abspath(get_meta_dir())
    with _services_lock:
        if meta_dir not in _services:
            _services[meta_dir] = BackupService(meta_dir, mode)
        return _services[meta_dir]


def init_backup_system() -> None:
    get_backup_service().start()


def shutdown_backup_system() -> None:
    for service in list(_services.values()):
        service.stop()
