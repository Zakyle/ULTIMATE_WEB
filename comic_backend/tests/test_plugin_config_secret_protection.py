"""插件配置保存时 secret 字段（密码/密钥）空值保护测试。

场景：前端回显时 secret 字段被清空（serialize_public_config 置空），
用户打开/关闭任意开关保存配置时若不做保护，会把已配置的密码覆盖为空，
导致下载引擎连接失败。本测试验证 save_updates 对空 secret 提交保留旧值。
用仓库自带的 Aria2 插件（download.aria2，secret 字段是 RPC Secret）。
"""
import sys
from pathlib import Path

import pytest

BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from protocol.config_service import PluginConfigService


class FakeConfigStore:
    def __init__(self, initial: dict = None):
        self.data = dict(initial or {})
        self.saved_keys = []

    def get_plugin_config(self, config_key, reload: bool = False) -> dict:
        return dict(self.data.get(str(config_key or "").strip(), {}) or {})

    def set_plugin_config(self, config_key: str, payload: dict):
        self.data[str(config_key or "").strip()] = dict(payload or {})
        self.saved_keys.append(str(config_key or "").strip())

    def reset_runtime_caches(self, keys):
        pass


def _make_service(initial: dict):
    service = PluginConfigService()
    service._config_store = FakeConfigStore(initial)
    return service


ARIA_OLD = {"enabled": True, "rpc_url": "http://127.0.0.1:6800/jsonrpc", "secret": "rpc-secret"}


def test_empty_secret_preserves_old_value_and_saves_other_fields():
    """提交空 secret（前端回显）时保留已配置的值，其他字段照常保存"""
    service = _make_service({"aria2": dict(ARIA_OLD)})
    service.save_updates({
        "adapter": "aria2",
        "config": {"enabled": False, "rpc_url": "http://127.0.0.1:6801/jsonrpc", "secret": ""},
    })
    saved = service._config_store.data["aria2"]
    assert saved["secret"] == "rpc-secret"
    assert saved["enabled"] is False
    assert saved["rpc_url"] == "http://127.0.0.1:6801/jsonrpc"


def test_new_secret_overwrites_old_value():
    """用户主动填写新值时正常更新"""
    service = _make_service({"aria2": dict(ARIA_OLD)})
    service.save_updates({
        "adapter": "aria2",
        "config": {"secret": "new-secret-888"},
    })
    saved = service._config_store.data["aria2"]
    assert saved["secret"] == "new-secret-888"


def test_empty_secret_with_no_old_value_stays_empty():
    """首次配置时无旧值，空 secret 不填默认"""
    service = _make_service({})
    service.save_updates({
        "adapter": "aria2",
        "config": {"rpc_url": "http://127.0.0.1:6800/jsonrpc", "secret": ""},
    })
    saved = service._config_store.data["aria2"]
    assert saved["secret"] == ""
