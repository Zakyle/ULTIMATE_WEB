import struct
import subprocess

import pytest

from application import video_font_service as fonts
from application.local_video_thumbnail_service import resolve_ffmpeg_path
from application.video_font_service import VideoFontService, read_font


def make_font(path, family, weight=400):
    raw = family.encode("utf-16-be")
    name = struct.pack(">HHH", 0, 1, 18) + struct.pack(">6H", 3, 1, 0x409, 1, len(raw), 0) + raw
    os2 = struct.pack(">HHH", 0, 0, weight)
    start = 12 + 32
    tables = struct.pack(">4sIII", b"OS/2", 0, start, len(os2)) + struct.pack(">4sIII", b"name", 0, start + len(os2), len(name))
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(b"\x00\x01\x00\x00" + struct.pack(">4H", 2, 0, 0, 0) + tables + os2 + name)
    return path


@pytest.fixture
def system(tmp_path, monkeypatch):
    folder = tmp_path / "system"
    make_font(folder / "a.ttf", "Microsoft YaHei")
    make_font(folder / "b.ttf", "方正兰亭")
    make_font(folder / "c.ttf", "方正兰亭", 700)
    (folder / "broken.ttf").write_bytes(b"\x00\x01\x00\x00oops")
    monkeypatch.setattr(fonts, "system_font_dirs", lambda: [str(folder)])
    return folder


def test_read_font_names(tmp_path):
    face = read_font(str(make_font(tmp_path / "x.ttf", "Source Han", 500)))
    assert face == {"names": {"source han"}, "weight": 500, "variable": False}
    (tmp_path / "bad.ttf").write_bytes(b"nope")
    assert read_font(str(tmp_path / "bad.ttf")) is None


def test_find_installed_and_default(system):
    service = VideoFontService()
    result = service.find(["@方正兰亭", "没有这个"])
    assert [f["name"] for f in result["fonts"]] == ["b.ttf", "a.ttf"] and result["default"] == "microsoft yahei"
    assert [f["name"] for f in service.find(["方正兰亭"], bold=True)["fonts"]] == ["b.ttf", "c.ttf", "a.ttf"]
    assert service.path(result["fonts"][0]["id"]) == str(system / "b.ttf")
    assert service.path("nope") is None


@pytest.mark.skipif(not resolve_ffmpeg_path(), reason="没有 ffmpeg")
def test_font_inside_video_wins(system, tmp_path, monkeypatch):
    monkeypatch.setattr(fonts, "VIDEO_CACHE_DIR", str(tmp_path / "cache"))
    font = make_font(tmp_path / "方正.TTF", "方正兰亭")
    video = tmp_path / "v.mkv"
    subprocess.run([resolve_ffmpeg_path(), "-loglevel", "error", "-f", "lavfi", "-i", "color=s=64x64:d=1",
                    "-attach", font, "-metadata:s:t", "mimetype=application/x-truetype-font",
                    "-metadata:s:t", "filename=方正.TTF", video], check=True)
    service = VideoFontService()
    result = service.find(["方正兰亭"], str(video))
    path = service.path(result["fonts"][0]["id"])
    assert "cache" in path and open(path, "rb").read() == font.read_bytes()
