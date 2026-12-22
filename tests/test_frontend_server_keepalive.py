"""前端服务：长连接、压缩、assets 长期缓存。真的开一个服务来测。"""

from __future__ import annotations

import gzip
import http.client
import threading

from flask import Response, request
from werkzeug.serving import make_server

from test_frontend_server_proxy_auth import _load_frontend_server


def _serve(monkeypatch, tmp_path):
    server_module = _load_frontend_server()
    assets = tmp_path / "assets"
    assets.mkdir()
    (assets / "index-abc.js").write_bytes(b"console.log(1);" * 500)
    (tmp_path / "index.html").write_text("<html></html>", encoding="utf-8")
    monkeypatch.setenv("FRONTEND_DIST_DIR", str(tmp_path))
    # 本机访问不压缩：测试里当成外面来的
    monkeypatch.setattr(server_module, "_wants_gzip",
                        lambda: "gzip" in request.headers.get("Accept-Encoding", "") and not request.headers.get("Range"))
    app = server_module.create_app()

    @app.route("/health/stream")
    def stream():
        return Response(iter([b"a" * 10, b"", b"b" * 5]))

    @app.route("/health/short")
    def short():
        return Response(iter([b"abc"]), headers={"Content-Length": "10"})

    @app.route("/health/post", methods=["POST"])
    def post():
        return {"size": len(request.get_data())}

    @app.route("/health/json")
    def text():
        response = Response(b'{"a":"' + b"x" * 5000 + b'"}', content_type="application/json")
        server_module._gzip_proxy_response(response)
        return response

    server = make_server("127.0.0.1", 0, app, threaded=True, request_handler=server_module.KeepAliveRequestHandler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    return server


def _get(conn, path, method="GET", body=None, **headers):
    conn.request(method, path, body=body, headers={k.replace("_", "-"): v for k, v in headers.items()})
    response = conn.getresponse()
    return response, response.read()


def test_one_connection_serves_many_requests(monkeypatch, tmp_path):
    server = _serve(monkeypatch, tmp_path)
    try:
        conn = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=5)
        _get(conn, "/health")
        used = conn.sock
        assert used is not None
        response, body = _get(conn, "/health/stream")
        assert response.getheader("Transfer-Encoding") == "chunked" and body == b"a" * 10 + b"b" * 5
        response, body = _get(conn, "/", method="HEAD")
        assert response.status == 200 and body == b""
        response, _ = _get(conn, "/")
        etag = response.getheader("ETag")
        response, body = _get(conn, "/", If_None_Match=etag)
        assert response.status == 304 and body == b""
        response, _ = _get(conn, "/api")
        assert response.status == 404
        response, body = _get(conn, "/health")
        assert b"frontend-proxy" in body
        assert conn.sock is used
        # 带正文的还是回完就断开
        response, body = _get(conn, "/health/post", method="POST", body=b"12345")
        assert b"5" in body and response.getheader("Connection") == "close"
    finally:
        server.shutdown()


def test_short_body_closes_connection(monkeypatch, tmp_path):
    server = _serve(monkeypatch, tmp_path)
    try:
        conn = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=5)
        try:
            _get(conn, "/health/short")
            raise AssertionError("应该报没收全")
        except http.client.IncompleteRead as error:
            assert error.partial == b"abc"
    finally:
        server.shutdown()


def test_assets_are_compressed_and_cached(monkeypatch, tmp_path):
    server = _serve(monkeypatch, tmp_path)
    try:
        conn = http.client.HTTPConnection("127.0.0.1", server.server_port, timeout=5)
        plain, original = _get(conn, "/assets/index-abc.js")
        assert plain.getheader("Content-Encoding") is None and "immutable" in plain.getheader("Cache-Control")
        packed, body = _get(conn, "/assets/index-abc.js", Accept_Encoding="gzip")
        assert packed.getheader("Content-Encoding") == "gzip" and "immutable" in packed.getheader("Cache-Control")
        assert packed.getheader("Content-Type").startswith("text/javascript")
        assert len(body) < len(original) and gzip.decompress(body) == original
        # 缺的文件回的是入口网页，不能长期缓存
        missing, _ = _get(conn, "/assets/gone.js", Accept_Encoding="gzip")
        assert "immutable" not in (missing.getheader("Cache-Control") or "")
        api, body = _get(conn, "/health/json", Accept_Encoding="gzip")
        assert api.getheader("Content-Encoding") == "gzip" and len(gzip.decompress(body)) == 5008
        assert int(api.getheader("Content-Length")) == len(body)
    finally:
        server.shutdown()
