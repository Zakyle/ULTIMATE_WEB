"""登录密钥：不能用公开代码里的默认值。"""
import core.session_secret as module
from core.session_secret import PUBLIC_DEFAULT, SECRET_FILE, session_secret


def test_generated_once_and_reused(tmp_path, monkeypatch):
    monkeypatch.setattr(module, "_this_run", "")
    first = session_secret(PUBLIC_DEFAULT, config_dir=str(tmp_path))
    assert len(first) == 64 and first != PUBLIC_DEFAULT
    assert (tmp_path / SECRET_FILE).read_text() == first
    # 重启后还是同一个，不用重新登录
    monkeypatch.setattr(module, "_this_run", "")
    assert session_secret("", config_dir=str(tmp_path)) == first
    assert [item.name for item in tmp_path.iterdir()] == [SECRET_FILE]


def test_own_secret_wins(tmp_path):
    assert session_secret("  my-own-secret ", config_dir=str(tmp_path)) == "my-own-secret"
    assert not list(tmp_path.iterdir())


def test_broken_file_is_replaced(tmp_path, monkeypatch):
    monkeypatch.setattr(module, "_this_run", "")
    (tmp_path / SECRET_FILE).write_text("short")
    value = session_secret("", config_dir=str(tmp_path))
    assert len(value) == 64 and (tmp_path / SECRET_FILE).read_text() == value


def test_unwritable_folder_never_falls_back_to_the_default(tmp_path, monkeypatch):
    monkeypatch.setattr(module, "_this_run", "")
    blocked = tmp_path / "file"
    blocked.write_text("x")
    first = session_secret("", config_dir=str(blocked))
    assert len(first) == 64
    # 两个空间的后端要用同一个
    assert session_secret("", config_dir=str(blocked)) == first == session_secret("", persist=False)
