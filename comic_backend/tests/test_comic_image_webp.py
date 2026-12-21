import os
import tempfile

from flask import Flask

import api.v1.comic as comic_api
from application import animated_webp
from test_animated_webp import _gif

WEBP = "image/webp,image/*;q=0.9,*/*;q=0.5"


def _client(monkeypatch, folder, gif_path):
    monkeypatch.setattr(animated_webp, "cache_dir", lambda: folder)
    monkeypatch.setattr(comic_api.file_parser, "parse_comic_images", lambda _comic_id: [gif_path])
    monkeypatch.setattr(comic_api, "_get_teledrive_comic_pages", lambda _comic_id: None)
    monkeypatch.setattr(comic_api.softref_comic_reader, "is_soft_ref_content", lambda _comic_id: False)
    scheduled = []
    monkeypatch.setattr(animated_webp, "schedule", lambda key, loader, urgent=False: scheduled.append((key, urgent)))
    return _Client(), scheduled


class _Client:
    """直接在请求上下文里调接口（本机的 werkzeug 和 Flask 版本对不上，test_client 用不了）。"""

    def __init__(self):
        self.app = Flask(__name__)

    def get(self, url, headers=None):
        path, _, query = url.partition("?")
        view = comic_api.comic_images if path.endswith("/images") else comic_api.comic_image
        with self.app.test_request_context(path, query_string=query, headers=headers or {}):
            response = self.app.make_response(view())
        response.direct_passthrough = False
        return response


def test_animated_page_is_webp_once_converted_and_only_for_clients_that_ask(monkeypatch):
    with tempfile.TemporaryDirectory() as folder:
        gif_path = os.path.join(folder, "001.gif")
        _gif(gif_path, frames=3, size=60)
        client, scheduled = _client(monkeypatch, folder, gif_path)
        url = "/api/v1/comic/image?comic_id=C1&page_num=1&anim=1"

        # 还没转好：给 GIF，不让缓存，排到最前面转
        first = client.get(url, headers={"Accept": WEBP})
        assert first.mimetype == "image/gif"
        assert first.headers["Cache-Control"] == "no-store"
        assert first.headers["Vary"] == "Accept"
        key = animated_webp.file_key(gif_path)
        assert scheduled == [(key, True)]

        # 转好了（这里直接放一个文件代替 ffmpeg）
        with open(os.path.join(folder, f"{key}.webp"), "wb") as out:
            out.write(b"RIFF0000WEBPfake")
        second = client.get(url, headers={"Accept": WEBP})
        assert second.mimetype == "image/webp"
        assert second.data == b"RIFF0000WEBPfake"
        assert "max-age" in second.headers["Cache-Control"]

        # 旧版 App 不说能显示 WebP：还是原图
        old = client.get(url, headers={"Accept": "*/*"})
        assert old.mimetype == "image/gif"
        # 没带 anim 的还是第一帧静态图
        still = client.get("/api/v1/comic/image?comic_id=C1&page_num=1", headers={"Accept": WEBP})
        assert still.mimetype == "image/jpeg"
        for response in (first, second, old, still):
            response.close()


def test_opening_a_comic_queues_its_gif_pages(monkeypatch):
    with tempfile.TemporaryDirectory() as folder:
        gif_path = os.path.join(folder, "002.gif")
        _gif(gif_path, frames=2, size=40)
        client, scheduled = _client(monkeypatch, folder, gif_path)
        response = client.get("/api/v1/comic/images?comic_id=C1")
        assert response.get_json()["data"][0].endswith("&anim=1")
        assert scheduled == [(animated_webp.file_key(gif_path), False)]


def test_prefetch_only_gets_converted_webp(monkeypatch):
    with tempfile.TemporaryDirectory() as folder:
        gif_path = os.path.join(folder, "003.gif")
        _gif(gif_path, frames=2, size=40)
        client, scheduled = _client(monkeypatch, folder, gif_path)
        url = "/api/v1/comic/image?comic_id=C1&page_num=1&anim=1&prefetch=1"
        key = animated_webp.file_key(gif_path)

        # 还没转好：不给几十 MB 的 GIF，回 204，排到前面先转
        early = client.get(url, headers={"Accept": WEBP})
        assert early.status_code == 204
        assert early.headers["Cache-Control"] == "no-store"
        assert scheduled == [(key, True)]

        with open(os.path.join(folder, f"{key}.webp"), "wb") as out:
            out.write(b"RIFF0000WEBPfake")
        ready = client.get(url, headers={"Accept": WEBP})
        assert ready.status_code == 200
        assert ready.mimetype == "image/webp"
        # 不能显示 WebP 的客户端提前下也不给 GIF
        old = client.get(url, headers={"Accept": "*/*"})
        assert old.status_code == 204
        for response in (early, ready, old):
            response.close()
