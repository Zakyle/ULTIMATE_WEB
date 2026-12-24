"""数据备份：查看、立即备份、恢复到某个时间、设置另存位置。"""
from flask import Blueprint, jsonify, request

from application.backup_service import get_backup_service
from infrastructure.logger import error_logger

backup_bp = Blueprint('backup', __name__)


def _reply(data=None, message="成功", code=200):
    return jsonify({"code": code, "msg": message, "data": data})


@backup_bp.route('/list', methods=['GET'])
def list_backups():
    try:
        return _reply(get_backup_service().overview())
    except Exception as exc:
        error_logger.error(f"获取备份列表失败: {exc}")
        return _reply(message="获取备份列表失败", code=500)


@backup_bp.route('/create', methods=['POST'])
def create_backup():
    try:
        service = get_backup_service()
        name = service.create("manual")
        if not name:
            return _reply(message="还没有可备份的数据", code=400)
        return _reply(service.overview(), "已备份")
    except Exception as exc:
        error_logger.error(f"手动备份失败: {exc}")
        return _reply(message=f"备份失败：{exc}", code=500)


@backup_bp.route('/restore', methods=['POST'])
def restore_backup():
    try:
        result = get_backup_service().restore((request.get_json(silent=True) or {}).get("name"))
        return _reply(result.data, result.message, 200 if result.success else 400)
    except Exception as exc:
        error_logger.error(f"恢复备份失败: {exc}")
        return _reply(message="恢复备份失败", code=500)


@backup_bp.route('/settings', methods=['PUT'])
def update_settings():
    try:
        result = get_backup_service().set_extra_dir((request.get_json(silent=True) or {}).get("extra_dir"))
        return _reply(result.data, result.message, 200 if result.success else 400)
    except Exception as exc:
        error_logger.error(f"保存备份设置失败: {exc}")
        return _reply(message="保存失败", code=500)
