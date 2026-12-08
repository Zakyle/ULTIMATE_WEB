import os
import subprocess
import time

import pytest

from application import video_remux_service as remux
from application.local_video_thumbnail_service import resolve_ffmpeg_path
from application.video_remux_service import RemuxPlan, VideoRemuxService, group_boundaries, matroska_keyframes

FFMPEG = resolve_ffmpeg_path()
needs_ffmpeg = pytest.mark.skipif(not FFMPEG, reason="没有 ffmpeg")


def make_video(path, video_args, seconds=40, audio="aac"):
    subprocess.run(
        [FFMPEG, "-v", "error", "-y", "-f", "lavfi", "-i", f"testsrc=s=320x180:r=25:d={seconds}",
         "-f", "lavfi", "-i", f"sine=d={seconds}", *video_args, "-c:a", audio, str(path)],
        check=True, timeout=120,
    )
    return str(path)


def decode(service, path, indexes, tmp_path):
    """把几段拼起来解码：返回 (帧数, 第一帧时间, 报错)。"""
    session = service.session(path)
    data = open(session.get_init(), "rb").read()
    for index in indexes:
        data += open(session.get_segment(index), "rb").read()
    joined = tmp_path / "joined.mp4"
    joined.write_bytes(data)
    done = subprocess.run(
        [FFMPEG, "-v", "info", "-copyts", "-i", str(joined), "-map", "0:v", "-vf", "showinfo", "-f", "null", "-"],
        capture_output=True, text=True, encoding="utf-8", errors="replace", timeout=60, check=False,
    )
    times = [float(line.split("pts_time:")[1].split()[0]) for line in done.stderr.splitlines() if "pts_time:" in line]
    return times


@pytest.fixture
def service(tmp_path, monkeypatch):
    monkeypatch.setattr(remux, "VIDEO_CACHE_DIR", str(tmp_path / "cache"))
    service = VideoRemuxService()
    yield service
    service.stop_all()


def test_group_boundaries():
    assert group_boundaries([0, 2, 4, 6, 8, 13], 20) == [0.0, 6, 13]
    assert group_boundaries([], 20) == []
    assert group_boundaries([0, 100], 200) == []


@needs_ffmpeg
@pytest.mark.parametrize("codec", ["libx264", "libx265"])
def test_mkv_is_copied_and_seekable(tmp_path, service, codec):
    path = make_video(tmp_path / "a.mkv", ["-c:v", codec, "-preset", "ultrafast", "-bf", "2", "-g", "50", "-pix_fmt", "yuv420p"])
    keyframes = matroska_keyframes(path)
    assert len(keyframes) >= 15 and keyframes[0] < 0.1
    plan = RemuxPlan(path)
    assert plan.copy and len(plan.boundaries) == 7
    playlist = service.playlist(path, "k/", "?episode=2")
    assert "k/init.mp4?episode=2" in playlist and "k/6.m4s?episode=2" in playlist and playlist.endswith("#EXT-X-ENDLIST\n")

    # 先跳到中间，再回开头：时间要和整片的位置一致，段与段之间不缺帧
    base = remux.TIMESTAMP_OFFSET
    middle = decode(service, path, [4, 5], tmp_path)
    assert abs(middle[0] - base - plan.boundaries[4]) < 0.1
    assert abs(len(middle) - (plan.boundaries[6] - plan.boundaries[4]) * 25) <= 2
    start = decode(service, path, [0, 1], tmp_path)
    assert abs(start[0] - base) < 0.15
    everything = decode(service, path, range(7), tmp_path)
    assert abs(len(everything) - 1000) <= 2


@needs_ffmpeg
def test_avi_is_transcoded(tmp_path, service):
    path = make_video(tmp_path / "a.avi", ["-c:v", "mpeg4"], seconds=20, audio="mp3")
    plan = RemuxPlan(path)
    assert not plan.copy and plan.boundaries == [0, 6, 12, 18]
    later = decode(service, path, [2], tmp_path)
    assert abs(later[0] - remux.TIMESTAMP_OFFSET - 12) < 0.1
    assert abs(len(decode(service, path, range(4), tmp_path)) - 500) <= 2


@needs_ffmpeg
def test_missing_segment_and_cleanup(tmp_path, service):
    path = make_video(tmp_path / "a.mkv", ["-c:v", "libx264", "-g", "50"], seconds=15)
    session = service.session(path)
    assert session.get_segment(99) is None
    assert session.get_segment(0)
    service.reap(time.monotonic() + remux.IDLE_STOP_SECONDS + 5)
    assert not session.running
    time.sleep(0.5)
    service.reap(time.monotonic() + remux.IDLE_DELETE_SECONDS + 5)
    assert not os.path.exists(session.folder)


@needs_ffmpeg
def test_reads_stop_when_far_enough_ahead(tmp_path, service):
    path = make_video(tmp_path / "a.mkv", ["-c:v", "libx264", "-preset", "ultrafast", "-g", "25"], seconds=120)
    session = service.session(path)
    session.get_segment(0)
    time.sleep(2)
    assert not os.path.isfile(session.segment_path(remux.AHEAD_SEGMENTS + 3))
    assert session.get_segment(remux.AHEAD_SEGMENTS + 1)


@needs_ffmpeg
def test_hls_routes(tmp_path, service, monkeypatch):
    import werkzeug
    from flask import Flask

    from api.v1 import video as video_api

    path = make_video(tmp_path / "a.mkv", ["-c:v", "libx264", "-g", "50"], seconds=15)
    monkeypatch.setattr(remux, "video_remux_service", service)
    monkeypatch.setattr(video_api.video_service, "resolve_local_video_file_path", lambda *_args, **_kwargs: path)
    if not hasattr(werkzeug, "__version__"):
        monkeypatch.setattr(werkzeug, "__version__", "3", raising=False)
    app = Flask(__name__)
    app.register_blueprint(video_api.video_bp, url_prefix="/v")
    client = app.test_client()
    playlist = client.get("/v/local-hls/X/index.m3u8?episode=2")
    assert playlist.mimetype == "application/vnd.apple.mpegurl"
    parts = [line.split('"')[1] if "URI=" in line else line for line in playlist.text.splitlines() if "episode=2" in line]
    for part in parts:
        resp = client.get(f"/v/local-hls/X/{part}")
        assert resp.status_code == 200 and len(resp.data) > 500
        resp.close()
    key = parts[0].split("/")[0]
    assert client.get(f"/v/local-hls/X/{key}/ffmpeg.log").status_code == 404
    assert client.get("/v/local-hls/X/wrong/0.m4s").status_code == 404
