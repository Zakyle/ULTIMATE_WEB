"""替换文件：库里的视频 / 漫画换成更好的资源，记录（评分、标签、清单、进度、已读）不动，只换来源。

- 和文件名、格式、是文件夹还是压缩包都没关系，用户指哪个就换成哪个
- 磁盘上的文件一律不动。换下来的旧文件记进 local_watch_folders.json 的 replaced_sources，
  文件夹同步不会再把它当成新的导入
- 新文件已经自己成了一条（放进监视文件夹、先被同步进来了）：确认后去掉那一条
"""

from __future__ import annotations

import os
import string
import sys
import time
from typing import Any, Dict, Iterable, List, Optional, Tuple

from application.local_library_watch_service import get_local_library_watch_service
from domain.video import Video
from infrastructure.logger import app_logger

CONTENT_TYPES = ("comic", "video")
MAX_BROWSE_ENTRIES = 3000
SYNC_WAIT_SECONDS = 15


def path_key(path: Any) -> str:
    text = str(path or "").strip()
    return os.path.normcase(os.path.abspath(text)) if text else ""


def comic_source_path(locator: Any) -> str:
    """漫画引用的那个文件夹或压缩包在磁盘上的位置。"""
    from application.local_comic_import_service import LocalComicImportService

    text = str(locator or "").strip()
    if not LocalComicImportService._is_softref_locator(text):
        return text
    try:
        payload = LocalComicImportService._decode_softref_locator(text)
    except Exception:
        return ""
    return str(payload.get("top_archive_path") or payload.get("source_path") or "").strip()


def is_covered(path: Any, roots: Iterable[str]) -> bool:
    """path 就是 roots 里的某一个，或者在它里面。roots 是 path_key 处理过的。"""
    key = path_key(path)
    return bool(key) and any(key == root or key.startswith(root.rstrip("\\/") + os.sep) for root in roots if root)


def _clean_path(raw: Any) -> str:
    text = str(raw or "").strip().strip('"').strip("'")
    if not text:
        return ""
    return os.path.abspath(os.path.expandvars(os.path.expanduser(text)))


def _check_type(content_type: Any) -> str:
    value = str(content_type or "").strip().lower()
    if value not in CONTENT_TYPES:
        raise ValueError("content_type 必须是 comic 或 video")
    return value


class SourceReplaceService:
    # ---------- 选文件 ----------

    @staticmethod
    def _drives() -> List[str]:
        if sys.platform != "win32":
            return ["/"]
        import ctypes

        mask = ctypes.windll.kernel32.GetLogicalDrives()
        return [f"{letter}:\\" for index, letter in enumerate(string.ascii_uppercase) if mask >> index & 1]

    @staticmethod
    def _is_pickable(content_type: str, name: str) -> bool:
        from application.local_comic_import_service import LocalComicImportService
        from application.video_app_service import VideoAppService

        if content_type == "video":
            return VideoAppService._is_video_file_path(name)
        return LocalComicImportService._looks_like_archive_name(name)

    def browse(self, content_type: str, path: str = "") -> Dict[str, Any]:
        """列出电脑上一个文件夹里的子文件夹和能用的文件；path 为空时列盘符。"""
        content_type = _check_type(content_type)
        folder = _clean_path(path)
        if not folder:
            drives = self._drives()
            return {"path": "", "parent": None, "truncated": False, "files": [],
                    "dirs": [{"name": drive, "path": drive} for drive in drives]}
        if not os.path.isdir(folder):
            raise ValueError("文件夹不存在，或者所在的磁盘没连上")
        dirs: List[Dict[str, Any]] = []
        files: List[Dict[str, Any]] = []
        try:
            with os.scandir(folder) as entries:
                for entry in entries:
                    if entry.name.startswith((".", "$")) or entry.name == "System Volume Information":
                        continue
                    try:
                        if entry.is_dir():
                            dirs.append({"name": entry.name, "path": entry.path})
                        elif self._is_pickable(content_type, entry.name):
                            stat = entry.stat()
                            files.append({"name": entry.name, "path": entry.path, "size": stat.st_size,
                                          "modified": time.strftime("%Y-%m-%d %H:%M", time.localtime(stat.st_mtime))})
                    except OSError:
                        continue
        except PermissionError:
            raise ValueError("没有权限打开这个文件夹") from None
        except OSError as exc:
            raise ValueError(f"打不开这个文件夹：{exc.strerror or exc}") from None
        from application.video_app_service import VideoAppService

        for group in (dirs, files):
            group.sort(key=lambda item: VideoAppService._natural_filename_key(item["name"]))
        parent = os.path.dirname(folder)
        return {
            "path": folder,
            # 到了盘符，再往上是盘符列表
            "parent": "" if parent == folder else parent,
            "truncated": len(dirs) > MAX_BROWSE_ENTRIES or len(files) > MAX_BROWSE_ENTRIES,
            "dirs": dirs[:MAX_BROWSE_ENTRIES],
            "files": files[:MAX_BROWSE_ENTRIES],
        }

    def describe(self, content_type: str, item_id: str) -> Dict[str, Any]:
        """现在用的是哪个文件（视频有几个分P 就列几个），以及选文件时从哪个文件夹开始。"""
        content_type = _check_type(content_type)
        if content_type == "video":
            service, video = self._video(item_id)
            parts = [
                {"index": index, "name": name, "path": path, "exists": os.path.isfile(path)}
                for index, (path, name) in enumerate(self._video_parts(service, video), start=1)
            ]
            title = str(video.title or video.code or video.id)
        else:
            record = self._comic(item_id)
            path = comic_source_path(record.get("soft_ref_locator") or record.get("import_source"))
            parts = [{"index": 1, "name": os.path.basename(path.rstrip("\\/")) or path, "path": path, "exists": os.path.exists(path)}]
            title = str(record.get("title") or record.get("id") or "")
        start = os.path.dirname(parts[0]["path"]) if parts and parts[0]["path"] else ""
        while start and not os.path.isdir(start):
            upper = os.path.dirname(start)
            start = "" if upper == start else upper
        return {"id": str(item_id), "title": title, "parts": parts, "start_dir": start}

    # ---------- 替换 ----------

    def replace(self, content_type: str, item_id: str, path: str, *, episode_index: int = 0,
                password: str = "", confirm: bool = False) -> Dict[str, Any]:
        """返回 {replaced: True, …}；要先问用户的返回 {duplicates: […]} 或 {password_required: …}，这时什么都没改。"""
        content_type = _check_type(content_type)
        target = _clean_path(path)
        if not target:
            raise ValueError("请选择新的文件或文件夹")
        if not os.path.exists(target):
            raise ValueError("选的文件不存在，或者所在的磁盘没连上")
        watch = get_local_library_watch_service()
        # 同步正在按旧的来源扫：等它扫完，免得它又把旧文件导入一遍
        if not watch._sync_lock.acquire(timeout=SYNC_WAIT_SECONDS):
            raise RuntimeError("正在同步文件夹，请等它完成后再替换")
        try:
            if content_type == "video":
                result, old_paths, new_paths = self._replace_video(item_id, target, episode_index, confirm)
            else:
                result, old_paths, new_paths = self._replace_comic(item_id, target, password, confirm)
            if result.get("replaced"):
                watch.remember_replaced(content_type, old_paths, new_paths)
        finally:
            watch._sync_lock.release()
        if result.get("replaced"):
            app_logger.info(f"替换文件: type={content_type}, id={item_id}, old={old_paths}, new={new_paths}")
        return result

    # ---------- 视频 ----------

    @staticmethod
    def _video(item_id: str) -> Tuple[Any, Video]:
        from application.video_app_service import VideoAppService

        service = VideoAppService()
        video = service._video_repo.get_by_id(str(item_id or "").strip())
        if not isinstance(video, Video):
            raise ValueError("视频不存在")
        if video.is_deleted:
            raise ValueError("这个视频在回收站里，先恢复再替换")
        if not service._is_local_video_id(video.id):
            raise ValueError("只有本地导入的视频可以替换文件")
        return service, video

    @staticmethod
    def _video_parts(service: Any, video: Video) -> List[Tuple[str, str]]:
        parts = []
        for episode in service._get_local_episode_entries(video):
            path = service._get_episode_entry_path(video, episode)
            if path:
                parts.append((path, str(episode.get("name") or os.path.basename(path))))
        if not parts:
            path = service.resolve_local_video_file_path(video.id) or str(video.local_source_path or "").strip()
            if path:
                parts.append((path, os.path.basename(path)))
        return parts

    @staticmethod
    def _video_files(service: Any, target: str) -> List[str]:
        if os.path.isfile(target):
            if not service._is_video_file_path(target):
                raise ValueError("选的不是视频文件")
            return [target]
        names = [entry.name for entry in os.scandir(target) if entry.is_file() and service._is_video_file_path(entry.name)]
        if not names:
            raise ValueError("这个文件夹里没有视频文件（不看子文件夹）")
        return [os.path.join(target, name) for name in sorted(names, key=service._natural_filename_key)]

    def _replace_video(self, item_id: str, target: str, episode_index: int, confirm: bool):
        service, video = self._video(item_id)
        files = self._video_files(service, target)
        new_keys = {path_key(path) for path in files}
        current = self._video_parts(service, video)
        index = int(episode_index or 0)
        if index and not 1 <= index <= max(1, len(current)):
            raise ValueError("分P不存在")
        if index and len(current) > 1:
            replaced = [current[index - 1]]
            kept_before, kept_after = current[: index - 1], current[index:]
        else:
            replaced, kept_before, kept_after = current, [], []
        # 新文件放进监视文件夹后，可能已经自动追加成了这个视频的另一个分P：并到新位置上，不留两份
        fresh = [(path, os.path.basename(path)) for path in files]
        parts = [
            *(part for part in kept_before if path_key(part[0]) not in new_keys),
            *fresh,
            *(part for part in kept_after if path_key(part[0]) not in new_keys),
        ]

        duplicates = []
        for other in service._video_repo.get_all():
            if other.id == video.id or other.is_deleted or not service._is_local_video_id(other.id):
                continue
            others = self._video_parts(service, other)
            left = [part for part in others if path_key(part[0]) not in new_keys]
            if len(left) != len(others):
                duplicates.append((other, left))
        if duplicates and not confirm:
            return {
                "replaced": False,
                "duplicates": [
                    {"id": other.id, "title": other.title or other.code or other.id, "keeps_parts": len(left)}
                    for other, left in duplicates
                ],
            }, [], []

        def entries_for(video_id: str, items: List[Tuple[str, str]]) -> List[Dict[str, Any]]:
            entries = []
            for position, (path, name) in enumerate(items, start=1):
                entry = service._build_local_episode_entry(video_id, path, index=position)
                entry["name"] = name or entry["name"]
                entries.append(entry)
            return entries

        def write_parts(item: Video, items: List[Tuple[str, str]]) -> None:
            entries = entries_for(item.id, items)
            item.display = {**(item.display or {}), "local_episodes": entries}
            for field, value in service._resolve_import_episode_storage(entries).items():
                setattr(item, field, value)
            item.total_units = len(entries)
            item.current_unit = max(1, min(int(item.current_unit or 1), len(entries)))
            # 时长、画面、大小按新文件重新读
            item.media_duration, item.media_width, item.media_height, item.media_size, item.media_parts = 0.0, 0, 0, 0, 0

        auto_cover = service._is_auto_frame_cover(video)

        def apply(item: Video) -> bool:
            write_parts(item, parts)
            item.source_origin = item.source_origin or service.SOURCE_ORIGIN_LOCAL_IMPORT
            item.source_updated_time = time.strftime("%Y-%m-%dT%H:%M:%S")
            if not service._remote_thumbnail_urls(item):
                # 预览图是从旧文件里截的：清掉，下次打开详情页按新文件重新截
                item.thumbnail_images_local = []
                item.thumbnail_images = []
            return True

        if not service._video_repo.update_many_by_ids([video.id], apply):
            raise ValueError("保存失败，没有替换")
        gone = [other.id for other, left in duplicates if not left]
        if gone:
            service._video_repo.delete_many_by_ids(gone)
        for other, left in duplicates:
            if left:
                service._video_repo.update_many_by_ids([other.id], lambda item, left=left: write_parts(item, left) or True)

        self._refresh_video(service, video.id, auto_cover)
        old_paths = [path for path, _name in replaced if path_key(path) not in new_keys]
        return {
            "replaced": True,
            "id": video.id,
            "files": len(files),
            "parts": len(parts),
            "removed_ids": gone,
            "old_paths": old_paths,
        }, old_paths, files

    @staticmethod
    def _refresh_video(service: Any, video_id: str, auto_cover: bool) -> None:
        """按新文件读时长、大小；封面本来就是从视频里截的就重截。读不到也不影响替换。"""
        service._media_size_failed.discard(video_id)
        fields: Dict[str, Any] = {}
        try:
            fields.update(service.read_media_fields(service._video_repo.get_by_id(video_id)))
        except Exception as exc:
            app_logger.warning(f"替换后读取视频信息失败: id={video_id}, error={exc}")
        if auto_cover:
            try:
                fields.update(service.capture_local_cover(video_id))
            except Exception as exc:
                app_logger.warning(f"替换后重新截取封面失败，保留原来的: id={video_id}, error={exc}")

        def apply(item: Video) -> bool:
            for key, value in fields.items():
                setattr(item, key, value)
            return True

        if fields:
            service._video_repo.update_many_by_ids([video_id], apply)

    # ---------- 漫画 ----------

    @staticmethod
    def _comic(item_id: str) -> Dict[str, Any]:
        from application.local_comic_import_service import local_comic_import_service

        record = local_comic_import_service._db_storage.find_item(str(item_id or "").strip())
        if not isinstance(record, dict):
            raise ValueError("漫画不存在")
        if record.get("is_deleted"):
            raise ValueError("这本漫画在回收站里，先恢复再替换")
        if str(record.get("storage_mode") or "").strip().lower() != "soft_ref":
            raise ValueError("只有以「引用」方式导入（文件留在原位置）的漫画可以替换文件")
        return dict(record)

    @staticmethod
    def _read_comic_pages(target: str, password: str) -> Tuple[str, int, Optional[Dict[str, Any]]]:
        """返回（定位符，页数，要密码时的说明）。第一页真的读一遍，确认打得开。"""
        from application.local_comic_import_service import local_comic_import_service as importer
        from application.softref_comic_reader import (
            SoftRefPasswordRequiredError, SoftRefSourceMissingError, _SoftRefContext, softref_comic_reader as reader,
        )

        real = str(os.path.realpath(target))
        if os.path.isdir(real):
            locator = real
        elif importer._looks_like_archive_name(real):
            locator = importer._make_archive_softref_locator(
                source_path=os.path.dirname(real), top_archive_path=real, archive_chain=[], inner_path="."
            )
        else:
            raise ValueError("请选文件夹，或者 zip / cbz / rar / cbr / 7z 压缩包")
        payload = reader._decode_softref_locator(locator) if reader._is_softref_locator(locator) else {}

        def load() -> int:
            entries = reader._build_page_entries(_SoftRefContext(comic_id="", locator=locator, source_path=real), payload)
            if entries and entries[0].get("kind") == "archive_member":
                first = entries[0]
                reader._read_archive_member_bytes_by_chain(
                    str(first["top_archive_path"]), list(first.get("archive_chain") or []), str(first["member_name"])
                )
            return len(entries)

        saved = reader._load_password_store()
        try:
            try:
                count = load()
            except SoftRefPasswordRequiredError as exc:
                asked = {"archive_label": exc.archive_label, "message": "压缩包有密码，请输入"}
                if not password:
                    return locator, 0, asked
                store = reader._load_password_store()
                store.setdefault("archives", {})[exc.archive_fingerprint] = {
                    "password": password, "updated_at": reader._timestamp(),
                }
                reader._save_password_store(store)
                try:
                    count = load()
                except SoftRefPasswordRequiredError:
                    reader._save_password_store(saved)
                    return locator, 0, {**asked, "message": "密码不对，请重新输入"}
                except Exception:
                    reader._save_password_store(saved)
                    raise
        except SoftRefSourceMissingError as exc:
            raise ValueError(str(exc)) from None
        except ValueError:
            raise
        except Exception as exc:
            raise ValueError(f"压缩包打不开：{exc}") from None
        if count <= 0:
            raise ValueError("里面没有图片")
        return locator, count, None

    def _replace_comic(self, item_id: str, target: str, password: str, confirm: bool):
        from application.comic_reading_status import is_comic_finished
        from application.local_comic_import_service import local_comic_import_service as importer
        from application.persisted_content_metadata import normalize_data_relative_path
        from application.softref_comic_reader import softref_comic_reader as reader

        record = self._comic(item_id)
        comic_id = str(record["id"])
        locator, pages, asked = self._read_comic_pages(target, password)
        if asked:
            return {"replaced": False, "password_required": asked}, [], []
        new_path = comic_source_path(locator)
        new_key = path_key(new_path)
        duplicates = [
            {"id": str(item.get("id") or ""), "title": str(item.get("title") or item.get("id") or ""), "keeps_parts": 0}
            for item in importer._db_storage.read_document().get("comics", []) or []
            if isinstance(item, dict) and str(item.get("id") or "") != comic_id and not item.get("is_deleted")
            and str(item.get("storage_mode") or "") == "soft_ref"
            and path_key(comic_source_path(item.get("soft_ref_locator") or item.get("import_source"))) == new_key
        ]
        if duplicates and not confirm:
            return {"replaced": False, "duplicates": duplicates}, [], []
        gone = {item["id"] for item in duplicates}
        old_path = comic_source_path(record.get("soft_ref_locator") or record.get("import_source"))
        relative = normalize_data_relative_path(locator) if not importer._is_softref_locator(locator) else ""
        version = format(int(time.time()), "x")
        done = {"ok": False}

        def updater(data: Dict[str, Any]) -> Dict[str, Any]:
            comics = data.get("comics", []) or []
            for item in comics:
                if str(item.get("id") or "") != comic_id:
                    continue
                page = int(item.get("current_page") or 1)
                finished = is_comic_finished(item)
                item.update({
                    "import_source": locator,
                    "soft_ref_locator": locator,
                    "storage_path_relative": relative,
                    "storage_path_kind": "source",
                    "total_page": pages,
                    # 看完了的还算看完，看到一半的留在原来那一页
                    "current_page": pages if finished else max(1, min(page, pages)),
                    "source_version": version,
                })
                data["last_updated"] = time.strftime("%Y-%m-%d")
                done["ok"] = True
            if done["ok"] and gone:
                data["comics"] = [item for item in comics if str(item.get("id") or "") not in gone]
            return data

        if not importer._db_storage.atomic_update_document(updater) or not done["ok"]:
            raise ValueError("保存失败，没有替换")
        reader.forget_page_index(comic_id)
        # 封面本来就是第一页：换成新的第一页
        importer._generate_and_persist_softref_cover(comic_id)
        old_paths = [old_path] if old_path and path_key(old_path) != new_key else []
        return {
            "replaced": True,
            "id": comic_id,
            "pages": pages,
            "old_pages": int(record.get("total_page") or 0),
            "removed_ids": sorted(gone),
            "old_paths": old_paths,
        }, old_paths, [new_path]


source_replace_service = SourceReplaceService()