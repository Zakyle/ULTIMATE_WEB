import os
import subprocess

import pytest

from application import video_storyboard_service as sb
from application.local_video_thumbnail_service import resolve_ffmpeg_path
from domain.config.entity import UserConfig

needs_ffmpeg = pytest.mark.skipif(not resolve_ffmpeg_path(), reason="需要 ffmpeg")


@pytest.fixture
def clip(tmp_path, monkeypatch):
    video = tmp_path / "clip.mp4"
    subprocess.run(
        [resolve_ffmpeg_path(), "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi",
         "-i", "testsrc2=size=360x640:rate=10", "-t", "20", "-c:v", "libx264", "-preset", "ultrafast",
         "-g", "100", str(video)],
        check=True,
    )
    monkeypatch.setattr(sb, "storyboard_root", lambda: str(tmp_path / "storyboards"))
    monkeypatch.setattr(sb, "frame_root", lambda: str(tmp_path / "frames"))
    return video


@needs_ffmpeg
def test_frames_are_captured_once_and_cached(clip, monkeypatch):
    service = sb.VideoStoryboardService()
    assert service.describe(str(clip))["status"] == "frames"
    path = service.frame_path(str(clip), 5040)
    from PIL import Image

    with Image.open(path) as image:
        assert image.size == (180, 320)
    # 精确截取和取关键帧的是两张
    exact = service.frame_path(str(clip), 5040, exact=True)
    assert exact != path and open(exact, "rb").read() != open(path, "rb").read()
    # 最后一帧之后也能截到
    assert service.frame_path(str(clip), 20000, exact=True)

    monkeypatch.setattr(service, "_capture", lambda *a: pytest.fail("不该再截"))
    assert service.frame_path(str(clip), 5060) == path


@needs_ffmpeg
def test_batch_captures_together_and_shares_cache(clip, monkeypatch):
    service = sb.VideoStoryboardService()
    single = service.frame_path(str(clip), 1000, exact=True)
    batches = []
    real = service._capture_batch
    monkeypatch.setattr(service, "_capture_batch", lambda v, todo, *a: (batches.append(len(todo)), real(v, todo, *a)))
    # 单张截取也截不到的（远远越过片尾）不在结果里；已经有的不再截；
    # 落在最后一帧之后的那张单独补上，其余的时间不能错位
    assert service.frame_path(str(clip), 60000, exact=True) is None
    got = service.frame_paths(str(clip), [1000, 5000, 60000, 20000, 15000], exact=True)
    assert batches == [3] and got[1000] == single and set(got) == {1000, 5000, 20000, 15000}
    for ms in (5000, 15000):
        fresh = single + f".{ms}.jpg"
        service._capture(str(clip), ms / 1000, str(clip.parent), fresh, True)
        from PIL import Image, ImageChops

        with Image.open(fresh) as a, Image.open(got[ms]) as b:
            assert ImageChops.difference(a.convert("L"), b.convert("L")).getextrema()[1] < 40
    # 第二次全部走缓存，也没留下半成品
    assert service.frame_paths(str(clip), [1000, 5000, 15000], exact=True) and batches == [3]
    assert not list((clip.parent / "frames").rglob("*.part"))


@needs_ffmpeg
def test_batch_on_broken_file(tmp_path, clip, monkeypatch):
    broken = tmp_path / "broken.mp4"
    broken.write_bytes(b"x")
    service = sb.VideoStoryboardService()
    assert service.frame_paths(str(broken), [0, 1000]) == {}
    monkeypatch.setattr(service, "_capture_batch", lambda *a: pytest.fail("不该再截"))
    assert service.frame_paths(str(broken), [0, 1000]) == {}
    assert service.frame_paths(str(tmp_path / "none.mp4"), [0]) == {}


@needs_ffmpeg
def test_failed_frame_is_not_retried(tmp_path, clip, monkeypatch):
    broken = tmp_path / "broken.mp4"
    broken.write_bytes(b"x")
    service = sb.VideoStoryboardService()
    assert service.frame_path(str(broken), 0) is None
    real = service._capture
    monkeypatch.setattr(service, "_capture", lambda *a: pytest.fail("不该再截"))
    assert service.frame_path(str(broken), 0) is None
    # 过了一阵子再试一次：上次可能只是硬盘太忙
    tries = []
    monkeypatch.setattr(service, "_capture", lambda *a: (tries.append(1), real(*a)))
    monkeypatch.setattr(sb, "FAILED_RETRY_SECONDS", 0)
    assert service.frame_path(str(broken), 0) is None and tries == [1]


@needs_ffmpeg
def test_hdr_frames_are_converted_to_normal_brightness(tmp_path, clip, monkeypatch):
    from PIL import Image, ImageStat

    video = tmp_path / "hdr.mp4"
    # 标成 HDR（PQ、BT.2020）的纯色：直接当普通视频看颜色会发灰
    subprocess.run(
        [resolve_ffmpeg_path(), "-hide_banner", "-loglevel", "error", "-y", "-f", "lavfi",
         "-i", "color=c=0x906050:size=320x180:rate=10", "-t", "2",
         "-vf", "format=yuv420p10le,setparams=color_primaries=bt2020:color_trc=smpte2084:colorspace=bt2020nc:range=tv",
         "-c:v", "libx265", "-x265-params", "log-level=error:colorprim=bt2020:transfer=smpte2084:colormatrix=bt2020nc",
         "-tag:v", "hvc1", str(video)],
        check=True,
    )
    service = sb.VideoStoryboardService()
    assert service._is_hdr(str(video)) and not service._is_hdr(str(clip))
    path = service.frame_path(str(video), 1000)
    batch = service.frame_paths(str(video), [500, 1500])
    assert path.endswith("h.jpg") and len(batch) == 2

    def saturation(file):
        with Image.open(file) as image:
            return ImageStat.Stat(image.convert("HSV")).mean[1]

    monkeypatch.setattr(service, "_is_hdr", lambda _p: False)
    plain = service.frame_path(str(video), 1000)
    assert saturation(path) > saturation(plain) + 15 and abs(saturation(path) - saturation(batch[500])) < 3
    # 换不了的按原样截，不能没有图
    monkeypatch.setattr(service, "_is_hdr", lambda _p: True)
    monkeypatch.setattr(sb, "HDR_TO_SDR", ",nosuchfilter")
    assert service.frame_path(str(video), 200)


@needs_ffmpeg
def test_old_storyboards_are_removed_and_frames_kept(clip, tmp_path):
    folder = tmp_path / "storyboards" / sb.storyboard_key(str(clip))
    folder.mkdir(parents=True)
    (folder / "sheet-000.jpg").write_bytes(b"x")
    service = sb.VideoStoryboardService()
    frame = service.frame_path(str(clip), 0)
    assert service.describe(str(clip))["status"] == "frames"
    service.remove_old_storyboards()
    assert not (tmp_path / "storyboards").exists() and os.path.isfile(frame)
    service.remove_old_storyboards()  # 没有了也不报错


def test_preview_count_setting():
    config = UserConfig.from_dict({"debug_mode": False})
    assert config.video_preview_count == 10
    assert config.update(video_preview_count=20) and config.to_dict()["video_preview_count"] == 20
    assert not config.update(video_preview_count=0)
    assert UserConfig.from_dict({"video_preview_count": "x"}).video_preview_count == 10


@needs_ffmpeg
def test_import_captures_one_cover_and_writes_in_batch(clip, tmp_path, monkeypatch):
    from application.video_app_service import VideoAppService
    from domain.video.entity import Video

    class Repo:
        writes = 0
        videos = {"LOCALV_1": Video.from_dict({
            "id": "LOCALV_1", "title": "t", "video_kind": "general", "local_source_path": str(clip),
        })}

        def get_by_id(self, video_id):
            return self.videos.get(video_id)

        def update_many_by_ids(self, ids, mutate):
            self.writes += 1
            for video_id in ids:
                mutate(self.videos[video_id])

    service = VideoAppService.__new__(VideoAppService)
    service._video_repo = repo = Repo()
    monkeypatch.setattr(service, "_is_local_video_id", lambda _id: True, raising=False)
    monkeypatch.setattr(service, "_can_enrich_local_video", lambda _v: False, raising=False)
    monkeypatch.setattr(service, "_needs_maker_backfill", lambda _v: False, raising=False)
    monkeypatch.setattr(service, "_build_local_thumbnail_capability", lambda _v: {"can_generate": True}, raising=False)
    monkeypatch.setattr(service, "resolve_local_video_file_path", lambda *_a: str(clip), raising=False)
    cover = tmp_path / "cover.jpg"
    monkeypatch.setattr(
        service, "_build_preview_cover_save_paths", lambda *_a: (str(cover), "/media/cover.jpg"), raising=False
    )

    pending = {}
    assert service.auto_process_local_video("LOCALV_1", pending=pending)["thumbnail"]
    video = repo.videos["LOCALV_1"]
    assert cover.is_file() and repo.writes == 0 and not video.cover_path_local
    service.apply_processed_fields(pending)
    assert (video.cover_path_local, video.media_width, repo.writes) == ("/media/cover.jpg", 360, 1)
    assert video.thumbnail_images_local == []
    assert service._is_auto_frame_cover(video) and not service.needs_post_import_processing(video)
    assert Video.from_dict(video.to_dict()).local_cover_thumbnail_index == service.AUTO_COVER_INDEX

    # 处理期间用户选了封面：不覆盖
    video.cover_path_local = "/media/mine.jpg"
    service.apply_processed_fields(pending)
    assert video.cover_path_local == "/media/mine.jpg"
