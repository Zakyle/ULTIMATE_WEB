import io
import os
import tempfile

from PIL import Image, ImageDraw

from application import animated_webp
from application.local_video_thumbnail_service import resolve_ffmpeg_path


def _gif(path, frames=12, size=320):
    images = []
    for index in range(frames):
        image = Image.new("RGB", (size, size))
        draw = ImageDraw.Draw(image)
        # 平滑渐变：GIF 只能抖动着存，体积大；WebP 小得多
        for y in range(size):
            draw.line([(0, y), (size, y)], fill=((y + index * 9) % 256, (y * 2) % 256, 255 - y % 256))
        draw.ellipse([index * 10, 60, index * 10 + 80, 140], fill=(250, 220, 200))
        images.append(image.convert("P", dither=Image.Dither.FLOYDSTEINBERG))
    images[0].save(path, save_all=True, append_images=images[1:], duration=80, loop=0)


def _setup(monkeypatch, folder):
    monkeypatch.setattr(animated_webp, "cache_dir", lambda: folder)
    monkeypatch.setattr(animated_webp, "MIN_BYTES", 0)
    # 合成的小图压缩空间不如真动图大（真动图 70 MB 能压到 5 MB）
    monkeypatch.setattr(animated_webp, "KEEP_RATIO", 0.95)


def test_gif_becomes_smaller_animated_webp(monkeypatch):
    if not resolve_ffmpeg_path():
        return
    with tempfile.TemporaryDirectory() as folder:
        _setup(monkeypatch, folder)
        source = os.path.join(folder, "page.gif")
        _gif(source)
        key = animated_webp.file_key(source)
        assert animated_webp.cached(key) is None
        path = animated_webp.convert(key, lambda: (source, "image/gif"))
        assert path and animated_webp.cached(key) == path
        assert os.path.getsize(path) < os.path.getsize(source) * animated_webp.KEEP_RATIO
        with Image.open(path) as webp:
            assert webp.format == "WEBP"
            assert getattr(webp, "n_frames", 1) == 12
        # 没有留下临时文件
        assert sorted(os.listdir(folder)) == sorted(["page.gif", os.path.basename(path)])


def test_stream_source_and_small_gif_is_skipped(monkeypatch):
    if not resolve_ffmpeg_path():
        return
    with tempfile.TemporaryDirectory() as folder:
        _setup(monkeypatch, folder)
        source = os.path.join(folder, "page.gif")
        _gif(source)
        data = open(source, "rb").read()
        monkeypatch.setattr(animated_webp, "MIN_BYTES", len(data) + 1)
        key = animated_webp.softref_key("C1", 3, "abcd1234")
        assert animated_webp.convert(key, lambda: (io.BytesIO(data), "image/gif")) is None
        assert animated_webp.skipped(key)
        # 记下不转之后不再排队
        animated_webp.schedule(key, lambda: (io.BytesIO(data), "image/gif"))
        assert key not in animated_webp._queued and key not in animated_webp._urgent
        assert not any(name.endswith((".source.gif", ".part.webp")) for name in os.listdir(folder))


def test_key_changes_when_file_changes():
    with tempfile.TemporaryDirectory() as folder:
        source = os.path.join(folder, "page.gif")
        _gif(source, frames=2, size=40)
        first = animated_webp.file_key(source)
        _gif(source, frames=3, size=40)
        assert animated_webp.file_key(source) != first
    assert animated_webp.softref_key("C1", 1, "a") != animated_webp.softref_key("C1", 2, "a")


def test_prune_removes_least_recently_viewed_over_limit(monkeypatch):
    import tempfile
    import time

    with tempfile.TemporaryDirectory() as folder:
        monkeypatch.setattr(animated_webp, "cache_dir", lambda: folder)
        now = time.time()
        for index in range(5):
            path = os.path.join(folder, f"k{index}.webp")
            with open(path, "wb") as out:
                out.write(b"x" * 100)
            os.utime(path, (now - 100 + index, now - 100 + index))
        with open(os.path.join(folder, "k9.skip"), "w") as out:
            out.write("")
        # 最旧的 k0 刚被看过
        animated_webp.touch(os.path.join(folder, "k0.webp"))

        assert animated_webp.prune(limit=1000) == 0
        freed = animated_webp.prune(limit=300)
        left = sorted(name for name in os.listdir(folder))
        # 删到上限的八成（240）以下：最久没看的 k1、k2、k3 删掉，刚看过的 k0 留着
        assert freed == 300
        assert left == ["k0.webp", "k4.webp", "k9.skip"]
