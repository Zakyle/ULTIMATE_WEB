import json
import sys
from pathlib import Path


BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

from api.v1 import config as config_api


def _session(root: Path, name: str, phase: str) -> Path:
    path = root / "comic_local_import_workspace" / name
    path.mkdir(parents=True)
    (path / "meta.json").write_text(json.dumps({"phase": phase}), encoding="utf-8")
    (path / "tree.json").write_bytes(b"x" * 20)
    return path


def test_clear_cache_root_keeps_recoverable_imports(tmp_path, monkeypatch):
    cache = tmp_path / "cache"
    cache.mkdir()
    monkeypatch.setattr(config_api, "CACHE_ROOT_DIR", str(cache))

    (cache / "cover_thumbnails").mkdir()
    (cache / "cover_thumbnails" / "a.webp").write_bytes(b"x" * 100)
    (cache / "actor_works_1.json").write_bytes(b"x" * 10)

    active = _session(cache, "s-active", "ready_for_mark")
    done = _session(cache, "s-done", "completed")

    result = config_api._clear_cache_root()

    assert active.exists()
    assert not done.exists()
    assert not (cache / "cover_thumbnails").exists()
    assert not (cache / "actor_works_1.json").exists()
    assert result["kept"] == 1
    assert result["size_bytes"] == 100 + 10 + 20 + len(json.dumps({"phase": "completed"}))


def test_clear_cache_root_leaves_animated_webp_for_its_own_item(tmp_path, monkeypatch):
    from application import animated_webp

    cache = tmp_path / "cache"
    anim = cache / "comic" / "anim"
    anim.mkdir(parents=True)
    (anim / "k.webp").write_bytes(b"x" * 50)
    (cache / "comic" / "other.bin").write_bytes(b"x" * 7)
    monkeypatch.setattr(config_api, "CACHE_ROOT_DIR", str(cache))
    monkeypatch.setattr(animated_webp, "cache_dir", lambda: str(anim))

    result = config_api._clear_cache_root()

    assert (anim / "k.webp").exists()
    assert not (cache / "comic" / "other.bin").exists()
    assert result["size_bytes"] == 7
