"""只给 Ultimate 桌面端用的接口：查本地文件的真实路径（外部播放器播放、在资源管理器中显示）。

桌面端启动后端时生成一个随机口令放进环境变量 ULTIMATE_DESKTOP_TOKEN，
桌面窗口请求时带上 X-Ultimate-Desktop-Token。没有这个环境变量（浏览器 / 手机 / 控制中心启动的服务）
时接口一律 404，不会把本机路径暴露给局域网里的其他设备。
"""
from __future__ import annotations

import hmac
import os

from flask import Blueprint, jsonify, request

from infrastructure.logger import error_logger

desktop_bp = Blueprint("desktop", __name__)


def _desktop_token_ok() -> bool:
    expected = str(os.environ.get("ULTIMATE_DESKTOP_TOKEN", "") or "")
    provided = str(request.headers.get("X-Ultimate-Desktop-Token", "") or "")
    return bool(expected) and hmac.compare_digest(expected, provided)


def _not_found():
    return jsonify({"code": 404, "msg": "Not Found", "data": None}), 404


def _video_path(video_id: str, episode: int) -> str:
    from application.video_app_service import VideoAppService

    path = VideoAppService().resolve_local_video_file_path(video_id, episode_index=episode)
    return os.path.abspath(path) if path and os.path.isfile(path) else ""


def _resolve_comic_path(comic_id: str) -> str:
    """软引用导入的漫画指向原始文件 / 文件夹，其余是库里的图片目录。"""
    from utils.file_parser import file_parser

    record = file_parser._find_comic_record(comic_id) or {}
    if str(record.get("storage_mode", "")).lower().startswith("soft"):
        source = str(record.get("import_source", "") or "").strip()
        if source and os.path.exists(source):
            return os.path.abspath(source)
    try:
        directory = file_parser._get_comic_dir(comic_id)
    except Exception:  # noqa: BLE001
        directory = ""
    return os.path.abspath(directory) if directory and os.path.isdir(directory) else ""


@desktop_bp.route("/local-path", methods=["GET"])
def get_local_path():
    if not _desktop_token_ok():
        return _not_found()
    kind = str(request.args.get("type", "")).strip()
    item_id = str(request.args.get("id", "")).strip()
    episode = request.args.get("episode", default=0, type=int) or 0
    if not item_id or kind not in {"video", "comic"}:
        return jsonify({"code": 400, "msg": "参数错误", "data": None}), 400
    try:
        path = _video_path(item_id, episode) if kind == "video" else _resolve_comic_path(item_id)
    except Exception as exc:  # noqa: BLE001
        error_logger.error(f"桌面端查询本地路径失败: {exc}")
        path = ""
    if not path:
        return jsonify({"code": 404, "msg": "没有找到本地文件", "data": None}), 404
    return jsonify({"code": 200, "msg": "成功", "data": {"path": path, "is_dir": os.path.isdir(path)}})


# ---------- 后台活动汇总：桌面端用来显示任务栏进度、弹完成通知 ----------

_TASK_RUNNING = {"pending", "processing"}
_DOWNLOAD_RUNNING = {"active", "waiting"}


def _import_tasks() -> list:
    from infrastructure.task_manager import task_manager

    items = []
    for task in task_manager.get_all_tasks(30):
        data = task.to_dict()
        status = str(data.get("status") or "")
        items.append({
            "id": f"import:{data.get('task_id')}",
            "kind": "video_import" if data.get("content_type") == "video" else "comic_import",
            "title": str(data.get("title") or data.get("keyword") or "导入任务"),
            "running": status in _TASK_RUNNING,
            "ok": status == "completed",
            "failed": status in {"failed", "cancelled"},
            "progress": max(0.0, min(1.0, float(data.get("progress") or 0) / 100.0)),
            "message": str(data.get("error_msg") or data.get("message") or ""),
        })
    return items


def _post_processing() -> list:
    from application.local_library_watch_service import get_local_library_watch_service

    status = get_local_library_watch_service().get_processing_status()
    pending = int(status.get("queued") or 0) + (1 if status.get("running_id") else 0)
    if not pending:
        return []
    # 没有可靠的总数，用「不确定进度」显示
    return [{
        "id": "post-processing",
        "kind": "video_processing",
        "title": f"处理新导入的视频（剩 {pending} 个）",
        "running": True,
        "ok": False,
        "failed": False,
        "progress": None,
        "message": "",
    }]


def _downloads() -> list:
    from protocol.host_service import get_protocol_host_service

    host = get_protocol_host_service()
    items = []
    for engine in host.list_download_engines():
        if (engine.get("status") or {}).get("configured") is False:
            continue
        if "download.task.list" not in (engine.get("capabilities") or []):
            continue
        try:
            _plugin_id, _label, payload = host.execute_download_capability(
                engine.get("plugin_id"), "download.task.list", {}
            )
        except Exception:  # noqa: BLE001 - 下载器没开着很正常
            continue
        for task in (payload or {}).get("tasks") or []:
            status = str(task.get("status") or "")
            items.append({
                "id": f"download:{engine.get('plugin_id')}:{task.get('gid')}",
                "kind": "download",
                "title": str(task.get("name") or "下载任务"),
                "running": status in _DOWNLOAD_RUNNING,
                "ok": status == "complete",
                "failed": status == "error",
                "progress": float(task.get("progress") or 0),
                "message": str(task.get("error_message") or ""),
            })
    return items


@desktop_bp.route("/activity", methods=["GET"])
def get_activity():
    if not _desktop_token_ok():
        return _not_found()
    items = []
    for source in (_import_tasks, _post_processing, _downloads):
        try:
            items.extend(source())
        except Exception as exc:  # noqa: BLE001 - 一类任务查不到不影响其他
            error_logger.warning(f"桌面端活动汇总失败 {source.__name__}: {exc}")
    return jsonify({"code": 200, "msg": "成功", "data": {"tasks": items}})
