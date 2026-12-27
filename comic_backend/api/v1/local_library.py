"""本地库维护接口：监视文件夹（自动导入）与失效文件清理。"""

from flask import Blueprint, jsonify, request

from application.local_library_watch_service import get_local_library_watch_service
from application.source_replace_service import source_replace_service
from infrastructure.logger import error_logger

local_library_bp = Blueprint("local_library", __name__)


def success_response(data=None, msg="成功"):
    return jsonify({"code": 200, "msg": msg, "data": data})


def error_response(code, msg):
    return jsonify({"code": code, "msg": msg, "data": None})


def _service():
    return get_local_library_watch_service()


def _handle(action, label):
    try:
        return success_response(action())
    except ValueError as exc:
        return error_response(400, str(exc))
    except RuntimeError as exc:
        return error_response(409, str(exc))
    except Exception as exc:
        error_logger.error(f"{label}失败: {exc}", exc_info=True)
        return error_response(500, "服务器内部错误")


@local_library_bp.route("/watch", methods=["GET"])
def get_watch_overview():
    return _handle(lambda: _service().get_overview(), "读取监视文件夹")


@local_library_bp.route("/watch/settings", methods=["PUT"])
def update_watch_settings():
    data = request.json or {}
    auto_sync = data.get("auto_sync")
    interval = data.get("interval_minutes")
    auto_process = data.get("auto_process_videos")
    return _handle(
        lambda: _service().update_settings(
            auto_sync=None if auto_sync is None else bool(auto_sync),
            interval_minutes=None if interval is None else int(interval),
            auto_process_videos=None if auto_process is None else bool(auto_process),
        ),
        "更新自动同步设置",
    )


@local_library_bp.route("/watch/folders", methods=["POST"])
def add_watch_folder():
    data = request.json or {}
    return _handle(
        lambda: _service().add_folder(
            data.get("content_type"),
            data.get("path"),
            grouping_mode=data.get("grouping_mode") or "",
            video_kind=data.get("video_kind") or "",
        ),
        "添加监视文件夹",
    )


@local_library_bp.route("/watch/folders/<folder_id>", methods=["PUT"])
def update_watch_folder(folder_id):
    data = request.json or {}
    return _handle(
        lambda: _service().update_folder(
            folder_id,
            enabled=data.get("enabled"),
            grouping_mode=data.get("grouping_mode"),
            video_kind=data.get("video_kind"),
        ),
        "更新监视文件夹",
    )


@local_library_bp.route("/watch/folders/<folder_id>", methods=["DELETE"])
def remove_watch_folder(folder_id):
    def action():
        _service().remove_folder(folder_id)
        return {"id": folder_id}

    return _handle(action, "移除监视文件夹")


@local_library_bp.route("/watch/folders/<folder_id>/sync", methods=["POST"])
def sync_watch_folder(folder_id):
    return _handle(lambda: _service().sync_folder(folder_id), "同步监视文件夹")


@local_library_bp.route("/watch/folders/<folder_id>/comic-layout", methods=["GET"])
def open_comic_layout(folder_id):
    return _handle(lambda: _service().open_comic_layout(folder_id), "读取漫画文件夹分组")


@local_library_bp.route("/watch/folders/<folder_id>/comic-layout", methods=["POST"])
def save_comic_layout(folder_id):
    data = request.json or {}
    return _handle(
        lambda: _service().save_comic_layout(
            folder_id,
            str(data.get("session_id") or ""),
            data.get("assignments") or {},
            data.get("tag_assignments") or {},
        ),
        "保存漫画文件夹分组",
    )


@local_library_bp.route("/watch/folders/<folder_id>/comic-layout/preview", methods=["POST"])
def preview_comic_layout(folder_id):
    data = request.json or {}
    return _handle(
        lambda: _service().preview_comic_layout(
            folder_id,
            str(data.get("session_id") or ""),
            data.get("assignments") or {},
            data.get("tag_assignments") or {},
        ),
        "预览漫画文件夹分组",
    )


@local_library_bp.route("/watch/folders/<folder_id>/comic-layout", methods=["DELETE"])
def reset_comic_layout(folder_id):
    return _handle(lambda: _service().reset_comic_layout(folder_id), "恢复漫画文件夹自动分组")


@local_library_bp.route("/watch/sync", methods=["POST"])
def sync_all_watch_folders():
    return _handle(lambda: _service().sync_all(), "同步全部监视文件夹")


@local_library_bp.route("/videos/process-existing", methods=["POST"])
def process_existing_videos():
    """把还没封面 / 还能补全信息的本地视频排进后台处理队列。"""
    def action():
        queued = _service().enqueue_existing_videos()
        return {"queued": queued, "processing": _service().get_processing_status()}

    return _handle(action, "处理现有本地视频")


@local_library_bp.route("/browse", methods=["GET"])
def browse_source():
    """替换文件时选文件：列出电脑上一个文件夹里的子文件夹和视频 / 压缩包。"""
    return _handle(
        lambda: source_replace_service.browse(request.args.get("content_type", ""), request.args.get("path", "")),
        "列出文件夹",
    )


@local_library_bp.route("/source", methods=["GET"])
def describe_source():
    return _handle(
        lambda: source_replace_service.describe(request.args.get("content_type", ""), request.args.get("id", "")),
        "读取当前文件",
    )


@local_library_bp.route("/source/replace", methods=["POST"])
def replace_source():
    data = request.json or {}
    return _handle(
        lambda: source_replace_service.replace(
            data.get("content_type", ""),
            str(data.get("id") or ""),
            data.get("path", ""),
            episode_index=int(data.get("episode_index") or 0),
            password=str(data.get("password") or ""),
            confirm=bool(data.get("confirm")),
        ),
        "替换文件",
    )


@local_library_bp.route("/missing", methods=["GET"])
def list_missing():
    content_type = request.args.get("content_type", "comic")
    refresh = str(request.args.get("refresh", "")).strip().lower() in {"1", "true", "yes"}
    return _handle(lambda: _service().scan_missing(content_type, use_cache=not refresh), "检测失效文件")


@local_library_bp.route("/missing/cleanup", methods=["POST"])
def cleanup_missing():
    data = request.json or {}
    ids = data.get("ids")
    if ids is not None and not isinstance(ids, list):
        return error_response(400, "参数 ids 格式错误")
    if ids is None and not data.get("all"):
        return error_response(400, "请指定要清理的条目，或传 all=true 清理全部")
    return _handle(
        lambda: _service().cleanup_missing(data.get("content_type", "comic"), ids=ids),
        "清理失效内容",
    )
