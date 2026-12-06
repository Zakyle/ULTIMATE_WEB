import importlib
import json
import sys
from pathlib import Path

import pytest

ROOT_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT_DIR / "scripts"))
settings = importlib.import_module("desktop_settings")


def _form(**overrides):
    form = {
        "host": "0.0.0.0",
        "frontend_port": "5173",
        "https": True,
        "cert": "",
        "key": "",
        "backend_port": "5000",
        "private_port": "5000",
        "normal_port": "5001",
        "data_dir": "./../UltimateData",
        "private_data_dir": "UltimateData_private",
        "migrate": False,
    }
    form.update(overrides)
    return form


def test_form_round_trips_existing_config(tmp_path):
    old = {
        "backend": {"host": "127.0.0.1", "port": 5000, "ssl_enabled": True},
        "frontend": {"host": "0.0.0.0", "port": 5173, "ssl_enabled": False, "extra": "keep"},
        "storage": {"data_dir": "D:/Library"},
        "other": {"untouched": True},
    }
    form = settings.form_from_config(old)
    assert form["https"] is False and form["data_dir"] == "D:/Library" and form["auth_enabled"] is False

    config, migrations = settings.build_config(tmp_path, old, {**form, "frontend_port": "6000", "host": "127.0.0.1"}, False)
    assert migrations == []
    assert config["frontend"]["port"] == 6000 and config["frontend"]["host"] == "127.0.0.1"
    # 表单之外的字段原样保留，后端地址固定本机
    assert config["frontend"]["extra"] == "keep" and config["other"] == {"untouched": True}
    assert config["backend"]["host"] == "127.0.0.1" and config["backend"]["ssl_enabled"] is True
    assert old["frontend"]["port"] == 5173  # 不改原对象


@pytest.mark.parametrize(
    "overrides, message",
    [
        ({"frontend_port": "abc"}, "访问端口必须是数字"),
        ({"backend_port": "70000"}, "后端端口必须在 1 到 65535 之间"),
        ({"frontend_port": "5000"}, "不能相同"),
        ({"data_dir": ""}, "正常空间目录不能为空"),
    ],
)
def test_invalid_forms_are_rejected(tmp_path, overrides, message):
    with pytest.raises(ValueError, match=message):
        settings.build_config(tmp_path, {}, _form(**overrides), True)


def test_migration_requires_restart_and_distinct_dirs(tmp_path):
    old_dir = tmp_path / "old"
    old = {"storage": {"data_dir": str(old_dir)}, "auth": {"private_data_dir": "UltimateData_private"}}
    new_dir = tmp_path / "new"
    form = _form(data_dir=str(new_dir), migrate=True)

    with pytest.raises(ValueError, match="保存并重启"):
        settings.build_config(tmp_path, old, form, False)

    config, migrations = settings.build_config(tmp_path, old, form, True)
    assert config["storage"]["data_dir"] == str(new_dir)
    assert [(src, dst) for src, dst, _label in migrations][0] == (old_dir.resolve(), new_dir.resolve())

    with pytest.raises(ValueError, match="互相包含"):
        settings.build_config(tmp_path, old, _form(data_dir=str(old_dir / "inner"), migrate=True), True)

    with pytest.raises(ValueError, match="同一个目录"):
        settings.build_config(tmp_path, old, _form(data_dir=str(new_dir), private_data_dir=str(new_dir)), True)


def test_write_config_is_atomic_and_readable(tmp_path):
    path = tmp_path / "cfg" / "server_config.json"
    settings.write_config(path, {"frontend": {"port": 1234}})
    assert json.loads(path.read_text(encoding="utf-8")) == {"frontend": {"port": 1234}}
    assert [p.name for p in path.parent.iterdir()] == ["server_config.json"]
