import subprocess

import pytest

from application import video_storyboard_service as sb
from application.local_video_thumbnail_service import resolve_ffmpeg_path


def test_pick_interval_caps_tile_count():
    assert sb.pick_interval(30) == 1.0
    assert sb.pick_interval(600) == 2.0
    assert sb.pick_interval(7200) == 24.0


@pytest.mark.skipif(not resolve_ffmpeg_path(), reason="需要 ffmpeg")
def test_generate_storyboard_sheets(tmp_path, monkeypatch):
    video = tmp_path / "clip.mp4"
    subprocess.run(
        [resolve_ffmpeg_path(), "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi",
         "-i", "testsrc2=size=320x180:rate=10", "-t", "130", "-c:v", "libx264", "-preset", "ultrafast",
         "-g", "20", str(video)],
        check=True,
    )
    monkeypatch.setattr(sb, "storyboard_root", lambda: str(tmp_path / "storyboards"))

    old_dir = tmp_path / "storyboards" / sb.storyboard_key(str(video), 1)
    old_dir.mkdir(parents=True)

    service = sb.VideoStoryboardService()
    manifest = service.generate(str(video))

    assert not old_dir.exists()

    assert manifest["interval"] == 1.0
    assert manifest["sheets"] == 2
    assert manifest["tile_width"] == 320 and manifest["tile_height"] == 180
    # 130 秒每秒一张，关键帧每 2 秒一个，最后一段可能少一两张，但不会把黑色补位算进去
    assert 125 <= manifest["count"] <= 131
    key = manifest["key"]
    assert service.sheet_path(key, 0) and service.sheet_path(key, 1)
    assert service.sheet_path(key, 2) is None
    assert service.sheet_path("../x", 0) is None
    assert service.load_manifest(key)["count"] == manifest["count"]
