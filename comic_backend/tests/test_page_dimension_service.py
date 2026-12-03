import os
import sys
import time
from pathlib import Path

from PIL import Image


BACKEND_ROOT = Path(__file__).resolve().parents[1]
if str(BACKEND_ROOT) not in sys.path:
    sys.path.insert(0, str(BACKEND_ROOT))

import application.page_dimension_service as dims_module
from application.page_dimension_service import PageDimensionService, read_image_size


def _write(path, size, fmt="JPEG", orientation=None):
    image = Image.new("RGB", size, (200, 100, 50))
    kwargs = {}
    if orientation is not None:
        exif = Image.Exif()
        exif[0x0112] = orientation
        kwargs["exif"] = exif
    image.save(path, fmt, **kwargs)
    return str(path)


def test_read_image_size_handles_formats_and_exif_rotation(tmp_path):
    assert read_image_size(_write(tmp_path / "a.jpg", (800, 1200))) == [800, 1200]
    assert read_image_size(_write(tmp_path / "b.png", (640, 480), "PNG")) == [640, 480]
    assert read_image_size(_write(tmp_path / "c.webp", (300, 500), "WEBP")) == [300, 500]
    # Orientation 6 = 顺时针旋转 90°，浏览器显示时宽高互换
    assert read_image_size(_write(tmp_path / "d.jpg", (800, 1200), orientation=6)) == [1200, 800]
    assert read_image_size(_write(tmp_path / "e.jpg", (800, 1200), orientation=3)) == [800, 1200]


def test_read_image_size_returns_none_for_bad_files(tmp_path):
    broken = tmp_path / "broken.jpg"
    broken.write_bytes(b"not an image")
    assert read_image_size(str(broken)) is None
    assert read_image_size(str(tmp_path / "missing.jpg")) is None


def test_get_dims_keeps_order_and_caches_until_files_change(tmp_path, monkeypatch):
    paths = [
        _write(tmp_path / f"{index:03d}.jpg", (100 + index, 200 + index))
        for index in range(6)
    ]
    service = PageDimensionService()
    calls = {"count": 0}
    original = dims_module.read_image_size

    def counting(path):
        calls["count"] += 1
        return original(path)

    monkeypatch.setattr(dims_module, "read_image_size", counting)

    first = service.get_dims("comic:X", paths)
    assert first == [[100 + index, 200 + index] for index in range(6)]
    assert calls["count"] == 6

    assert service.get_dims("comic:X", paths) == first
    assert calls["count"] == 6  # 命中缓存，不再读文件

    # 替换其中一页：签名变化，重新读取
    time.sleep(0.01)
    _write(tmp_path / "002.jpg", (999, 333))
    os.utime(paths[2], ns=(time.time_ns(), time.time_ns() + 10_000_000))
    refreshed = service.get_dims("comic:X", paths)
    assert refreshed[2] == [999, 333]
    assert calls["count"] == 12


def test_get_dims_returns_none_for_unreadable_pages(tmp_path):
    good = _write(tmp_path / "001.jpg", (10, 20))
    bad = tmp_path / "002.jpg"
    bad.write_bytes(b"x")
    assert PageDimensionService().get_dims("comic:Y", [good, str(bad)]) == [[10, 20], None]
    assert PageDimensionService().get_dims("comic:Z", []) == []
