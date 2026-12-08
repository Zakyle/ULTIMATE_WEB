import re
import subprocess
import time

import pytest

from application import video_media_info_service as media_info
from application.local_video_thumbnail_service import resolve_ffmpeg_path
from application.video_media_info_service import VideoMediaInfoService, parse_ffmpeg_info, to_vtt

FFMPEG_OUTPUT = """
Input #0, mov,mp4,m4a,3gp,3g2,mj2, from 'RCT-625.mp4':
  Metadata:
    major_brand     : isom
  Duration: 02:06:25.03, start: 0.000000, bitrate: 9402 kb/s
  Stream #0:0[0x1](und): Video: h264 (High) (avc1 / 0x31637661), yuv420p(progressive), 1920x1080 [SAR 1:1 DAR 16:9], 9202 kb/s, 29.97 fps, 29.97 tbr, 30k tbn (default)
      Metadata:
        handler_name    : VideoHandler
  Stream #0:1[0x2](jpn): Audio: aac (LC) (mp4a / 0x6134706D), 48000 Hz, stereo, fltp, 192 kb/s (default)
      Metadata:
        title           : Main
  Stream #0:2[0x3](chi): Audio: ac3, 48000 Hz, 5.1(side), fltp, 384 kb/s
  Stream #0:3(eng): Subtitle: mov_text (tx3g / 0x67337874), 0 kb/s
  Stream #0:4: Video: mjpeg (Baseline), yuvj420p(pc), 800x538, 90k tbr, 90k tbn (attached pic)
At least one output file must be specified
"""


def test_parse_ffmpeg_info_reads_streams():
    info = parse_ffmpeg_info(FFMPEG_OUTPUT)
    assert round(info["duration"]) == 2 * 3600 + 6 * 60 + 25
    assert info["bitrate"] == 9402
    assert info["container"].startswith("mov")
    assert info["video"] == {"index": 0, "codec": "h264", "pix_fmt": "yuv420p", "width": 1920, "height": 1080,
                             "fps": 29.97, "bitrate": 9202, "hdr": False}
    assert [a["codec"] for a in info["audio"]] == ["aac", "ac3"]
    assert info["audio"][0]["language"] == "日语" and info["audio"][0]["title"] == "Main"
    assert info["audio"][0]["default"] is True
    assert info["audio"][1]["channels"].startswith("5.1")
    assert info["subtitles"][0]["language"] == "英语"


def test_srt_to_vtt():
    srt = "1\r\n00:00:01,000 --> 00:00:02,500\r\n你好\r\n\r\n2\r\n00:00:03,000 --> 00:00:04,000\r\n第二句\r\n"
    vtt = to_vtt(srt, "srt")
    assert vtt.startswith("WEBVTT\n\n00:00:01.000 --> 00:00:02.500\n你好")
    assert "\n2\n" not in vtt


def test_ass_to_vtt_strips_override_tags():
    ass = (
        "[Script Info]\nTitle: x\n\n[Events]\n"
        "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
        "Dialogue: 0,0:00:01.50,0:00:03.00,Default,,0,0,0,,{\\pos(10,10)}第一行\\N第二行, 带逗号\n"
    )
    vtt = to_vtt(ass, "ass")
    assert "00:00:01.500 --> 00:00:03.000\n第一行\n第二行, 带逗号" in vtt


def test_find_subtitles_matches_video_stem(tmp_path):
    video = tmp_path / "ABC-123.mp4"
    video.write_bytes(b"x")
    (tmp_path / "ABC-123.chs.srt").write_text("1\n00:00:01,000 --> 00:00:02,000\nhi\n", encoding="utf-8")
    (tmp_path / "ABC-123.ass").write_text("[Events]\n", encoding="utf-8")
    (tmp_path / "OTHER.srt").write_text("", encoding="utf-8")
    subs = VideoMediaInfoService.find_subtitles(str(video))
    assert [s["name"] for s in subs] == ["ABC-123.ass", "ABC-123.chs.srt"]
    assert subs[1]["label"] == "简体中文"
    assert VideoMediaInfoService().subtitle_text(str(video), 1).startswith("WEBVTT")
    assert VideoMediaInfoService().subtitle_text(str(video), 5) is None


def test_find_subtitles_rejects_longer_number_and_reads_subs_folder(tmp_path):
    video = tmp_path / "ABC-12.mp4"
    video.write_bytes(b"x")
    (tmp_path / "ABC-123.srt").write_text("", encoding="utf-8")
    (tmp_path / "Subs").mkdir()
    (tmp_path / "Subs" / "ABC-12.eng.srt").write_text("", encoding="utf-8")
    assert [s["name"] for s in VideoMediaInfoService.find_subtitles(str(video))] == ["ABC-12.eng.srt"]


def test_parse_embedded_subtitles():
    info = parse_ffmpeg_info(
        "  Stream #0:2(zh-Hans): Subtitle: ass (default)\n    Metadata:\n      BPS : 1\n      a : 1\n      b : 1\n"
        "      c : 1\n      d : 1\n      title           : 简体\n"
        "  Stream #0:3(eng): Subtitle: hdmv_pgs_subtitle (pgssub), 1920x1080 (forced)\n"
    )
    first, second = info["subtitles"]
    assert (first["index"], first["language"], first["title"], first["default"], first["text"]) == (2, "简体中文", "简体", True, True)
    assert second["text"] is False and second["forced"] is True and second["title"] == ""


@pytest.mark.skipif(not resolve_ffmpeg_path(), reason="没有 ffmpeg")
@pytest.mark.parametrize("codec,suffix", [("mov_text", "mp4"), ("srt", "mkv"), ("ass", "mkv")])
def test_extract_embedded_subtitles(tmp_path, monkeypatch, codec, suffix):
    monkeypatch.setattr(media_info, "VIDEO_CACHE_DIR", str(tmp_path / "cache"))
    texts = ["你好", "second"]
    for i, text in enumerate(texts):
        (tmp_path / f"{i}.srt").write_text(f"1\n00:00:01,000 --> 00:00:02,000\n{text}\n", encoding="utf-8")
    video = tmp_path / f"v.{suffix}"
    subprocess.run(
        [resolve_ffmpeg_path(), "-loglevel", "error", "-f", "lavfi", "-i", "color=s=64x64:d=3", "-i", tmp_path / "0.srt",
         "-i", tmp_path / "1.srt", "-map", "0", "-map", "1", "-map", "2", "-c:s", codec, video],
        check=True,
    )
    service = VideoMediaInfoService()
    for stream, text in zip(service.probe(str(video))["subtitles"], texts):
        for _ in range(100):
            result = service.embedded_text(str(video), stream["index"])
            if result["status"] != "pending":
                break
            time.sleep(0.05)
        assert result["status"] == "ready"
        assert re.search(r"00:01\.000 --> (00:)?00:02\.000\n" + text, result["text"])
    assert service.embedded_text(str(video), 99)["status"] == "missing"


@pytest.mark.skipif(not resolve_ffmpeg_path(), reason="没有 ffmpeg")
def test_embedded_ass_keeps_effects(tmp_path, monkeypatch):
    monkeypatch.setattr(media_info, "VIDEO_CACHE_DIR", str(tmp_path / "cache"))
    (tmp_path / "s.ass").write_text(
        "[Script Info]\nScriptType: v4.00+\nPlayResX: 1920\nPlayResY: 1080\n\n[V4+ Styles]\n"
        "Format: Name, Fontname, Fontsize, PrimaryColour\nStyle: Default,方正兰亭,60,&H00FFFFFF\n\n[Events]\n"
        "Format: Layer, Start, End, Style, Name, MarginL, MarginR, MarginV, Effect, Text\n"
        "Dialogue: 0,0:00:00.50,0:00:02.00,Default,,0,0,0,,{\\pos(10,20)\\k30}特效\n", encoding="utf-8")
    video = tmp_path / "v.mkv"
    subprocess.run([resolve_ffmpeg_path(), "-loglevel", "error", "-f", "lavfi", "-i", "color=s=64x64:d=3",
                    "-i", tmp_path / "s.ass", "-c:s", "copy", video], check=True)
    service = VideoMediaInfoService()
    index = service.probe(str(video))["subtitles"][0]["index"]
    for _ in range(100):
        result = service.embedded_text(str(video), index, "ass")
        if result["status"] != "pending":
            break
        time.sleep(0.05)
    assert "{\\pos(10,20)\\k30}特效" in result["text"] and "方正兰亭" in result["text"] and "PlayResY: 1080" in result["text"]
    assert service.subtitle_text(str(video), 0, "ass") is None
