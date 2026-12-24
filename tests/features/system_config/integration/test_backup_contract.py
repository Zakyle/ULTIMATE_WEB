from __future__ import annotations

import pytest
import requests


def _call(runtime, method, path, **body):
    response = requests.request(method, f"{runtime['base_url']}/api/v1{path}", json=body or None, timeout=30)
    assert response.status_code == 200
    return response.json()


@pytest.mark.integration
def test_backup_create_list_and_restore(integration_runtime):
    """
    用例描述:
    - 用例目的: 验证备份能整体恢复到某个时间，恢复错了还能再恢复回来。
    - 测试步骤:
      1. 存一个播放位置，手动备份。
      2. 改掉播放位置，恢复刚才那份。
      3. 再恢复「恢复前自动存的」那份。
    - 预期结果:
      1. 列表里有这份备份。
      2. 播放位置回到备份时的值。
      3. 播放位置回到恢复前的值。
    - 历史变更:
      - 2026-12-24: 备份改为按时间点整体存取，重写用例。
    """
    key = "video:backup-contract:1"

    def seconds():
        return _call(integration_runtime, "GET", f"/video/positions?keys={key}")["data"]["items"][key]["seconds"]

    _call(integration_runtime, "PUT", "/video/position", key=key, seconds=11)
    created = _call(integration_runtime, "POST", "/backup/create")
    assert created["code"] == 200
    newest = created["data"]["snapshots"][0]
    assert newest["kind"] == "manual" and newest["in_local"] and newest["size_bytes"] > 0

    _call(integration_runtime, "PUT", "/video/position", key=key, seconds=99)
    restored = _call(integration_runtime, "POST", "/backup/restore", name=newest["name"])
    assert restored["code"] == 200
    assert seconds() == 11

    assert _call(integration_runtime, "POST", "/backup/restore", name=restored["data"]["before"])["code"] == 200
    assert seconds() == 99


@pytest.mark.integration
def test_backup_rejects_invalid_input(integration_runtime):
    """
    用例描述:
    - 用例目的: 验证恢复和另存位置的参数校验。
    - 测试步骤: 用不存在 / 带路径的名称恢复；把另存位置设成不存在的文件夹。
    - 预期结果: 业务 code=400，另存位置不变。
    - 历史变更:
      - 2026-12-24: 重写用例。
    """
    for name in ("", "../user_config.json", "20200101_000000.zip"):
        assert _call(integration_runtime, "POST", "/backup/restore", name=name)["code"] == 400
    assert _call(integration_runtime, "PUT", "/backup/settings", extra_dir="Z:/no-such-folder-e2e")["code"] == 400
    assert _call(integration_runtime, "GET", "/backup/list")["data"]["extra_dir"] == ""
