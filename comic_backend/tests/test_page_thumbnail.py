"""页面小图：thumb=1 给「缩略图」面板，thumb=2 给详情页的「内容预览」。"""

import io

from PIL import Image

from application.page_thumbnail import build_page_thumbnail


def _page(width, height):
    data = io.BytesIO()
    Image.effect_noise((width, height), 60).convert("RGB").save(data, "JPEG", quality=95)
    data.seek(0)
    return data


def test_preview_size_is_larger_but_far_smaller_than_the_page():
    page = _page(1600, 2400)
    original = len(page.getvalue())
    small = Image.open(build_page_thumbnail(page, "1"))
    page.seek(0)
    output = build_page_thumbnail(page, "2")
    assert small.size == (240, 360)
    assert Image.open(output).size == (480, 720)
    assert len(output.getvalue()) < original / 5


def test_long_strip_shows_only_its_beginning():
    assert Image.open(build_page_thumbnail(_page(800, 9000), "2")).size == (480, 960)


def test_unknown_size_falls_back_and_broken_file_is_none():
    assert Image.open(build_page_thumbnail(_page(600, 900), "true")).size == (240, 360)
    broken = io.BytesIO(b"not an image")
    assert build_page_thumbnail(broken, "2") is None
    assert broken.tell() == 0
