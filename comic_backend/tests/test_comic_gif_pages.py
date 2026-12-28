"""动图页：能导入、平时给第一帧静态图、带 anim=1 才给原动图，页码移位后地址会变。"""

import io
import os
import sys
from pathlib import Path

import werkzeug
from flask import Flask
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from api.v1 import comic as comic_api
from test_comic_folder_archives import _Env

if not hasattr(werkzeug, "__version__"):
    werkzeug.__version__ = "test"


def _gif(transparent=False):
    size = (40, 60)
    if transparent:
        frames = [Image.new("RGBA", size, (0, 0, 0, 0)), Image.new("RGBA", size, (0, 0, 255, 255))]
    else:
        frames = [Image.new("RGB", size, color) for color in ((255, 0, 0), (0, 0, 255))]
    output = io.BytesIO()
    frames[0].save(output, "GIF", save_all=True, append_images=frames[1:], duration=40, loop=0)
    return output.getvalue()


class _Client:
    """把真实接口接到临时目录的阅读器上"""

    def __init__(self, reader):
        self._saved = (comic_api.softref_comic_reader, comic_api._get_teledrive_comic_pages)
        comic_api.softref_comic_reader = reader
        comic_api._get_teledrive_comic_pages = lambda _id: None
        app = Flask(__name__)
        app.register_blueprint(comic_api.comic_bp, url_prefix="/api/v1/comic")
        self.client = app.test_client()

    def __enter__(self):
        return self

    def __exit__(self, *_exc):
        comic_api.softref_comic_reader, comic_api._get_teledrive_comic_pages = self._saved

    def urls(self, comic_id):
        return self.client.get("/api/v1/comic/images", query_string={"comic_id": comic_id}).get_json()["data"]

    def page(self, comic_id, number, **args):
        response = self.client.get(
            "/api/v1/comic/image", query_string={"comic_id": comic_id, "page_num": number, **args}
        )
        assert response.status_code == 200
        data = response.data
        response.close()
        return response.mimetype, data


def _pixel(data):
    with Image.open(io.BytesIO(data)) as image:
        return image.format, image.size, image.convert("RGB").getpixel((5, 5))


def _near(actual, expected):
    return all(abs(a - b) < 12 for a, b in zip(actual, expected))


def test_gif_pages_show_first_frame_unless_animation_is_requested():
    with _Env() as env:
        work = env.source / "[作者A]" / "作品X"
        env.image("[作者A]/作品X/1.png")
        (work / "2.gif").write_bytes(_gif())
        (work / "3.GIF").write_bytes(_gif(transparent=True))
        env.zip("[作者A]/作品X/第9话.zip", [], extra={"1.gif": _gif()})
        _tree, works = env.scan()
        assert works["作品X"]["图片数量"] == 4
        locator = works["作品X"]["作品文件地址"]

        with _Client(env.reader) as client:
            urls = client.urls(locator)
            assert ["anim=1" in url for url in urls] == [False, True, True, True]

            for number in (2, 4):  # 文件夹里的、压缩包里的
                mimetype, data = client.page(locator, number)
                assert mimetype == "image/jpeg"
                kind, size, color = _pixel(data)
                assert (kind, size) == ("JPEG", (40, 60)) and _near(color, (255, 0, 0))
                assert client.page(locator, number, anim=1) == ("image/gif", _gif())

            # 透明的地方垫白底，不会变成黑的
            assert _near(_pixel(client.page(locator, 3)[1])[2], (255, 255, 255))
            # 缩略图优先
            assert client.page(locator, 2, anim=1, thumb=1)[0] == "image/jpeg"


def test_page_address_follows_the_image_when_pages_shift():
    with _Env() as env:
        for name in ("1.png", "3.png"):
            env.image(f"[作者A]/作品X/{name}")
        _tree, works = env.scan()
        locator = works["作品X"]["作品文件地址"]

        def version(url):
            return url.split("&v=")[1].split("&")[0]

        with _Client(env.reader) as client:
            before = [version(url) for url in client.urls(locator)]
            (Path(env.source) / "[作者A]" / "作品X" / "2.gif").write_bytes(_gif())
            env.reader.forget_page_index(locator)
            after = [version(url) for url in client.urls(locator)]
        assert [after[0], after[2]] == before
        assert after[1] not in before


def test_cover_of_a_gif_first_page_is_a_still_image():
    from application.page_thumbnail import build_still_frame

    assert _pixel(build_still_frame(io.BytesIO(_gif())).read())[0] == "JPEG"
    broken = io.BytesIO(b"GIF89a broken")
    assert build_still_frame(broken) is None
    assert broken.tell() == 0
