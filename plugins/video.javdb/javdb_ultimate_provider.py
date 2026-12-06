"""JavDB 视频元数据插件（网页解析）。

能力
  catalog.search    关键词 / 番号搜索            /search?q=..&f=all
  catalog.detail    影片详情（标题、封面、演员、标签、预览图、磁链）  /v/{id}
                    预览视频优先取 javtrailers.com 的镜像（javtrailers_source.py），取不到再用 JavDB 自己的
  catalog.by_code   按番号精确匹配并返回详情（本地视频补全主要用它）
  person.search     演员搜索                      /search?q=..&f=actor
  person.works      演员作品分页                  /actors/{id}?page=N
  transport.http.request  宿主下载预览视频/图片时借用本插件的请求栈（代理、Cookie、浏览器指纹）
  playback.proxy.url      /api/v1/video/proxy2 播放 JavDB 资源；m3u8 会把分片地址改写回代理
  health.query.status

登录
  多数影片不登录也能看；FC2 等内容需要登录才能搜到 / 打开详情。页面被重定向到登录页时
  抛出明确的「需要登录」错误，绝不把登录页当成影片返回（以前的「登入」标题问题）。

请求
  有 curl_cffi 时用它模拟浏览器指纹（更不容易被 Cloudflare 拦），否则用 requests；
  请求之间按配置间隔节流，失败按次数重试并轮换备用域名。
"""
from __future__ import annotations

import ast
import base64
import hashlib
import json
import re
import os
import sys
import threading
import time
from typing import Any, Dict, List, Optional
from types import SimpleNamespace
from urllib.parse import parse_qs, quote, urljoin, urlsplit

_PLUGIN_DIR = os.path.dirname(os.path.abspath(__file__))
if _PLUGIN_DIR not in sys.path:
    sys.path.insert(0, _PLUGIN_DIR)

from javdb_page_parser import (  # noqa: E402
    HOST_ID_PREFIX,
    JavdbLoginRequired,
    is_empty_result_page,
    is_login_page,
    normalize_code,
    parse_actor_name,
    parse_actor_search,
    parse_detail,
    parse_movie_list,
)
import javtrailers_source  # noqa: E402

try:  # noqa: E402
    from protocol.base import ProtocolProvider
except Exception:  # pragma: no cover - 脱离宿主单独测试时
    class ProtocolProvider:  # type: ignore
        def __init__(self, manifest: Dict[str, Any], manifest_path: str):
            self.manifest = dict(manifest or {})
            self.manifest_path = str(manifest_path or "")

try:  # noqa: E402
    from curl_cffi import requests as _curl_requests  # type: ignore
except Exception:  # pragma: no cover
    _curl_requests = None

import requests as _requests  # noqa: E402

# 旧版插件用 domain_index 选域名，这里保持同样的顺序兼容已有配置
DOMAINS = ["javdb.com", "javdb570.com", "javdb372.com"]
DEFAULT_USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
)
DEFAULT_TIMEOUT = 30
DEFAULT_RETRY = 3
DEFAULT_SLEEP = 0.8
SESSION_COOKIE = "_jdb_session"
LOGIN_HINT = "JavDB 需要登录才能查看该内容：请在插件配置里填入浏览器登录后的 Cookie（至少包含 _jdb_session）。"
SESSION_EXPIRED_HINT = (
    "JavDB 登录 Cookie 已失效（带着它访问会被跳到登录页）。普通影片已自动改为不登录查询；"
    "需要登录的影片（如无码、FC2）请在浏览器重新登录 JavDB 后，把新的 Cookie 填到插件配置里。"
)

PLUGIN_ID = "video.javdb"
# 这些站点的资源需要带 JavDB 的 Referer/Cookie 才能拿到（预览视频、封面、预览图）
JAVDB_RESOURCE_HOSTS = ("javdb", "jdbstatic.com")
JAVTRAILERS_HOSTS = ("javtrailers.com",)
JAVTRAILERS_CACHE_TTL = 6 * 3600
JAVTRAILERS_MISS_TTL = 30 * 60
M3U8_CONTENT_TYPES = ("mpegurl", "x-mpegurl")

_THROTTLE_LOCK = threading.Lock()
# 已确认失效的 _jdb_session（只存哈希）。JavDB 对过期会话连公开页面都跳登录页，
# 确认失效后同一个会话不再带上，直接匿名请求，避免每次都多打一次登录页
_EXPIRED_SESSIONS: set = set()
_EXPIRED_SESSIONS_LOCK = threading.Lock()


def _session_fingerprint(cookies: Dict[str, str]) -> str:
    value = str((cookies or {}).get(SESSION_COOKIE) or "")
    return hashlib.sha256(value.encode("utf-8")).hexdigest() if value else ""


def _is_session_expired(cookies: Dict[str, str]) -> bool:
    fingerprint = _session_fingerprint(cookies)
    with _EXPIRED_SESSIONS_LOCK:
        return bool(fingerprint) and fingerprint in _EXPIRED_SESSIONS


def _mark_session_expired(cookies: Dict[str, str]) -> None:
    fingerprint = _session_fingerprint(cookies)
    if fingerprint:
        with _EXPIRED_SESSIONS_LOCK:
            _EXPIRED_SESSIONS.add(fingerprint)


def _without_session(cookies: Dict[str, str]) -> Dict[str, str]:
    return {key: value for key, value in (cookies or {}).items() if key != SESSION_COOKIE}
_LAST_REQUEST_AT = [0.0]
# 番号 -> (过期时间, 预览地址)；空地址表示 javtrailers 没有，短时间内不再重复查
_JAVTRAILERS_CACHE: Dict[str, tuple] = {}
_JAVTRAILERS_CACHE_LOCK = threading.Lock()


def _as_bool(value: Any, default: bool) -> bool:
    if value is None or value == "":
        return default
    if isinstance(value, bool):
        return value
    return str(value).strip().lower() in {"1", "true", "yes", "on"}


def _as_number(value: Any, default: float, minimum: float, maximum: float) -> float:
    try:
        number = float(value)
    except Exception:
        return default
    return max(minimum, min(maximum, number))


def parse_cookie_value(raw: Any) -> Dict[str, str]:
    """接受 dict / JSON / Python 字面量 / 'a=b; c=d' 请求头 / 只有 _jdb_session 的值。"""
    if isinstance(raw, dict):
        return {str(key).strip(): str(value).strip() for key, value in raw.items() if str(key).strip()}
    if isinstance(raw, list):  # 浏览器扩展导出的 [{name, value}, ...]
        return {
            str(item.get("name")).strip(): str(item.get("value") or "").strip()
            for item in raw
            if isinstance(item, dict) and str(item.get("name") or "").strip()
        }
    text = str(raw or "").strip()
    if not text:
        return {}
    if text[0] in "{[":
        for loader in (json.loads, ast.literal_eval):
            try:
                return parse_cookie_value(loader(text))
            except Exception:
                continue
    if text.lower().startswith("cookie:"):
        text = text.split(":", 1)[1].strip()
    if "=" not in text:
        return {SESSION_COOKIE: text}
    cookies: Dict[str, str] = {}
    for part in text.replace("\n", ";").split(";"):
        if "=" not in part:
            continue
        key, value = part.split("=", 1)
        if key.strip():
            cookies[key.strip()] = value.strip()
    return cookies


def _resolve_domain(raw_domain: Any, domain_index: Any) -> str:
    text = str(raw_domain or "").strip()
    if text:
        if "://" not in text:
            text = f"https://{text}"
        parts = urlsplit(text)
        return f"{parts.scheme or 'https'}://{parts.netloc or parts.path}".rstrip("/")
    try:
        index = int(domain_index)
    except Exception:
        index = 0
    if not 0 <= index < len(DOMAINS):
        index = 0
    return f"https://{DOMAINS[index]}"


class JavdbProvider(ProtocolProvider):
    # ---------- 配置 ----------

    def normalize_config(self, payload: Dict[str, Any]) -> Dict[str, Any]:
        raw = dict(payload or {})
        cookies = parse_cookie_value(raw.get("cookies"))
        cookies.update(parse_cookie_value(raw.get("cookie_string")))
        cookies.setdefault("over18", "1")
        cookies.setdefault("locale", "zh")
        domain = _resolve_domain(raw.get("domain"), raw.get("domain_index"))
        try:
            domain_index = DOMAINS.index(urlsplit(domain).netloc)
        except ValueError:
            domain_index = 0
        return {
            "enabled": _as_bool(raw.get("enabled"), True),
            "javtrailers_preview": _as_bool(raw.get("javtrailers_preview"), True),
            "domain": domain,
            "domain_index": domain_index,
            "cookies": cookies,
            "proxy": str(raw.get("proxy") or "").strip(),
            "timeout": int(_as_number(raw.get("timeout"), DEFAULT_TIMEOUT, 5, 120)),
            "retry_times": int(_as_number(raw.get("retry_times"), DEFAULT_RETRY, 1, 10)),
            "sleep_time": _as_number(raw.get("sleep_time"), DEFAULT_SLEEP, 0, 10),
            "user_agent": str(raw.get("user_agent") or "").strip() or DEFAULT_USER_AGENT,
        }

    def serialize_public_config(self, config: Dict[str, Any]) -> Dict[str, Any]:
        normalized = self.normalize_config(config)
        public = dict(normalized)
        cookies = normalized.get("cookies") or {}
        public["cookies"] = ""  # 机密字段不回显；空提交时宿主保留旧值
        public["cookie_keys"] = sorted(cookies.keys())
        public["has_session_cookie"] = bool(cookies.get(SESSION_COOKIE))
        return public

    def get_query_status(self, config: Dict[str, Any]) -> Dict[str, Any]:
        normalized = self.normalize_config(config)
        cookies = normalized.get("cookies") or {}
        enabled = bool(normalized.get("enabled"))
        has_session = bool(cookies.get(SESSION_COOKIE))
        if not enabled:
            message = "JavDB 插件未启用。"
        elif not has_session:
            message = "未配置登录 Cookie：普通影片可正常查询，FC2 等需要登录的内容查不到。"
        elif _is_session_expired(cookies):
            message = SESSION_EXPIRED_HINT
        else:
            message = ""
        return {
            "configured": enabled,
            "message": message,
            "missing_fields": [],
            "has_session_cookie": has_session,
            "session_cookie_expired": has_session and _is_session_expired(cookies),
            # 只给哈希前缀：前端据此记住「这个 Cookie 的失效提示已看过」，换了 Cookie 会重新提示
            "session_fingerprint": _session_fingerprint(cookies)[:12],
            "cookie_keys": sorted(cookies.keys()),
            "domain": normalized.get("domain"),
        }

    # ---------- 网络 ----------

    def _throttle(self, interval: float) -> None:
        if interval <= 0:
            return
        with _THROTTLE_LOCK:
            wait = _LAST_REQUEST_AT[0] + interval - time.monotonic()
            if wait > 0:
                time.sleep(wait)
            _LAST_REQUEST_AT[0] = time.monotonic()

    def _domains(self, config: Dict[str, Any]) -> List[str]:
        primary = str(config.get("domain") or "").rstrip("/") or f"https://{DOMAINS[0]}"
        others = [f"https://{domain}" for domain in DOMAINS if f"https://{domain}" != primary]
        return [primary] + others

    def _fetch(self, config: Dict[str, Any], path: str) -> Dict[str, str]:
        """GET 一个站内路径，返回 {html, url, base_url}；登录页、拦截页转成可读错误。

        带着过期的 _jdb_session 时 JavDB 连公开页面也会跳登录页：这种情况去掉会话匿名重试一次，
        匿名能打开就用匿名结果并记下该会话已失效；匿名也打不开说明这部片本身需要登录，提示重新填 Cookie。
        """
        headers = {
            "User-Agent": str(config.get("user_agent") or DEFAULT_USER_AGENT),
            "Accept": "text/html,application/xhtml+xml,application/xml;q=0.9,image/webp,*/*;q=0.8",
            "Accept-Language": "zh-CN,zh;q=0.9,zh-TW;q=0.8,en;q=0.6",
        }
        configured_cookies = dict(config.get("cookies") or {})
        session_expired = _is_session_expired(configured_cookies)
        cookies = _without_session(configured_cookies) if session_expired else configured_cookies
        proxy = str(config.get("proxy") or "").strip()
        proxies = {"http": proxy, "https": proxy} if proxy else None
        timeout = int(config.get("timeout") or DEFAULT_TIMEOUT)
        retries = int(config.get("retry_times") or DEFAULT_RETRY)
        interval = float(config.get("sleep_time") if config.get("sleep_time") is not None else DEFAULT_SLEEP)

        def get(url: str, request_cookies: Dict[str, str]):
            self._throttle(interval)
            if _curl_requests is not None:
                return _curl_requests.get(
                    url, headers=headers, cookies=request_cookies, proxies=proxies,
                    timeout=timeout, impersonate="chrome", allow_redirects=True,
                )
            return _requests.get(
                url, headers=headers, cookies=request_cookies, proxies=proxies,
                timeout=timeout, allow_redirects=True,
            )

        last_error = ""
        domains = self._domains(config)
        for attempt in range(retries):
            base_url = domains[min(attempt, len(domains) - 1)] if attempt else domains[0]
            url = f"{base_url}{path}"
            try:
                response = get(url, cookies)
            except Exception as exc:
                last_error = f"网络错误：{exc}"
                continue

            status = int(getattr(response, "status_code", 0) or 0)
            final_url = str(getattr(response, "url", "") or url)
            html = response.text or ""
            if status == 404:
                raise LookupError("JavDB 上没有这个页面（404）")
            if status in (403, 429, 503) or "cf-chl" in html[:4000]:
                last_error = f"被站点拦截（HTTP {status}），可能触发了 Cloudflare 验证或请求过快"
                time.sleep(min(5.0, 1.5 * (attempt + 1)))
                continue
            if status >= 400:
                last_error = f"HTTP {status}"
                continue
            if is_login_page(html, final_url):
                if cookies.get(SESSION_COOKIE):
                    anonymous = self._fetch_anonymously(get, url, base_url, _without_session(cookies))
                    _mark_session_expired(configured_cookies)
                    if anonymous is not None:
                        return anonymous
                    raise JavdbLoginRequired(SESSION_EXPIRED_HINT)
                raise JavdbLoginRequired(SESSION_EXPIRED_HINT if session_expired else LOGIN_HINT)
            return {"html": html, "url": final_url, "base_url": base_url}

        raise RuntimeError(f"JavDB 请求失败：{last_error or '未知错误'}")

    @staticmethod
    def _fetch_anonymously(get, url: str, base_url: str, cookies: Dict[str, str]) -> Optional[Dict[str, str]]:
        """去掉会话 Cookie 再请求一次；打得开（不是登录页）就返回页面，否则返回 None。"""
        try:
            response = get(url, cookies)
        except Exception:
            return None
        status = int(getattr(response, "status_code", 0) or 0)
        final_url = str(getattr(response, "url", "") or url)
        html = response.text or ""
        if status >= 400 or "cf-chl" in html[:4000] or is_login_page(html, final_url):
            return None
        return {"html": html, "url": final_url, "base_url": base_url}

    # ---------- 资源请求 / 代理 ----------

    def _is_javdb_resource(self, config: Dict[str, Any], url: str) -> bool:
        host = urlsplit(str(url or "")).netloc.lower()
        if not host:
            return False
        configured = urlsplit(str(config.get("domain") or "")).netloc.lower()
        return any(marker in host for marker in JAVDB_RESOURCE_HOSTS) or (configured and configured in host)

    def _resource_request(
        self,
        config: Dict[str, Any],
        url: str,
        *,
        method: str = "GET",
        headers: Optional[Dict[str, Any]] = None,
        stream: bool = False,
        timeout: Optional[int] = None,
        allow_redirects: bool = True,
    ):
        """用插件自己的请求栈（代理 + 浏览器指纹）取资源；JavDB 自己的资源额外带 Referer 和 Cookie。"""
        request_headers = {
            str(key): str(value)
            for key, value in dict(headers or {}).items()
            if str(key).strip() and value not in (None, "")
        }
        request_headers.setdefault("User-Agent", str(config.get("user_agent") or DEFAULT_USER_AGENT))
        cookies: Dict[str, str] = {}
        host = urlsplit(str(url or "")).netloc.lower()
        if any(marker in host for marker in JAVTRAILERS_HOSTS):
            request_headers.setdefault("Referer", f"{javtrailers_source.BASE_URL}/")
        elif self._is_javdb_resource(config, url):
            domain = str(config.get("domain") or f"https://{DOMAINS[0]}").rstrip("/")
            request_headers.setdefault("Referer", f"{domain}/")
            cookies = dict(config.get("cookies") or {})
            if _is_session_expired(cookies):
                cookies = _without_session(cookies)
        proxy = str(config.get("proxy") or "").strip()
        proxies = {"http": proxy, "https": proxy} if proxy else None
        request_timeout = int(timeout or config.get("timeout") or DEFAULT_TIMEOUT)
        kwargs = dict(
            headers=request_headers,
            cookies=cookies or None,
            proxies=proxies,
            timeout=request_timeout,
            allow_redirects=allow_redirects,
            stream=stream,
        )
        http_method = str(method or "GET").upper()
        if _curl_requests is not None:
            return _curl_requests.request(http_method, url, impersonate="chrome", **kwargs)
        return _requests.request(http_method, url, **kwargs)

    @staticmethod
    def _decode_proxy_target(params: Dict[str, Any]) -> str:
        target = str(params.get("body_url") or "").strip()
        query_string = str(params.get("query_string") or "").strip()
        if not target and query_string:
            values = parse_qs(query_string).get("url", [])
            if values:
                encoded = values[0]
                try:
                    decoded = base64.b64decode(encoded, validate=True).decode("utf-8")
                    target = decoded if decoded.startswith(("http://", "https://")) else encoded
                except Exception:
                    target = encoded
        return target.strip()

    @staticmethod
    def _looks_like_m3u8(url: str, content_type: str = "") -> bool:
        lowered = str(content_type or "").lower()
        if any(marker in lowered for marker in M3U8_CONTENT_TYPES):
            return True
        return urlsplit(str(url or "")).path.lower().endswith(".m3u8")

    @staticmethod
    def build_proxy_url(target_url: str, proxy_base_path: str = "/api/v1/video") -> str:
        encoded = base64.b64encode(str(target_url).encode("utf-8")).decode("ascii")
        base = str(proxy_base_path or "/api/v1/video").rstrip("/")
        return f"{base}/proxy2?url={quote(encoded, safe='')}&plugin={PLUGIN_ID}"

    @classmethod
    def rewrite_m3u8(cls, text: str, playlist_url: str, proxy_base_path: str = "/api/v1/video") -> str:
        """把播放列表里的分片 / 子列表 / 密钥地址改成走代理（相对地址按列表地址补全）。"""

        def proxied(uri: str) -> str:
            uri = uri.strip()
            if not uri or uri.startswith("data:"):
                return uri
            return cls.build_proxy_url(urljoin(playlist_url, uri), proxy_base_path)

        lines = []
        for raw_line in str(text or "").splitlines():
            line = raw_line.strip()
            if not line:
                lines.append(raw_line)
            elif line.startswith("#"):
                lines.append(re.sub(r'URI="([^"]+)"', lambda m: f'URI="{proxied(m.group(1))}"', raw_line))
            else:
                lines.append(proxied(line))
        return "\n".join(lines) + "\n"

    def _http_request(self, config: Dict[str, Any], params: Dict[str, Any]):
        url = str(params.get("url") or "").strip()
        if not url:
            raise ValueError("transport.http.request 缺少 url")
        return self._resource_request(
            config,
            url,
            method=str(params.get("method") or "GET"),
            headers=dict(params.get("headers") or {}),
            stream=bool(params.get("stream")),
            timeout=params.get("timeout"),
            allow_redirects=params.get("allow_redirects") is not False,
        )

    def _proxy_url(self, config: Dict[str, Any], params: Dict[str, Any]):
        target_url = self._decode_proxy_target(params)
        if not target_url.startswith(("http://", "https://")):
            raise ValueError("proxy.url: 缺少有效的目标地址")
        incoming = dict(params.get("incoming_headers") or {})
        headers = {}
        if incoming.get("Range"):
            headers["Range"] = incoming["Range"]
        method = str(params.get("method") or "GET").upper()
        proxy_base_path = str(params.get("proxy_base_path") or "/api/v1/video")

        if self._looks_like_m3u8(target_url):
            response = self._resource_request(config, target_url, method=method, headers=headers)
            return self._maybe_rewrite_playlist(response, target_url, proxy_base_path)

        response = self._resource_request(config, target_url, method=method, headers=headers, stream=True)
        content_type = str(getattr(response, "headers", {}).get("Content-Type", "") or "")
        if self._looks_like_m3u8("", content_type):
            # 地址不带 .m3u8 但返回的是播放列表：读完后同样改写
            return self._maybe_rewrite_playlist(response, target_url, proxy_base_path)
        return response

    def _maybe_rewrite_playlist(self, response, target_url: str, proxy_base_path: str):
        status = int(getattr(response, "status_code", 0) or 0)
        content = getattr(response, "content", b"") or b""
        if status >= 400 or not content:
            return SimpleNamespace(
                status_code=status or 502,
                headers={"Content-Type": "text/plain; charset=utf-8"},
                content=content or f"upstream HTTP {status}".encode("utf-8"),
            )
        text = content.decode("utf-8", errors="replace")
        final_url = str(getattr(response, "url", "") or target_url)
        rewritten = self.rewrite_m3u8(text, final_url, proxy_base_path)
        return SimpleNamespace(
            status_code=status,
            headers={
                "Content-Type": "application/vnd.apple.mpegurl",
                "Cache-Control": "no-cache",
            },
            content=rewritten.encode("utf-8"),
        )

    # ---------- 能力 ----------

    def execute(self, capability: str, params: Dict[str, Any], context: Dict[str, Any], config: Dict[str, Any]) -> Any:
        normalized = self.normalize_config(config)
        params = dict(params or {})
        if capability == "health.query.status":
            return self.get_query_status(config)
        if not normalized.get("enabled"):
            raise RuntimeError("JavDB 插件未启用。")

        if capability == "catalog.search":
            return self._search(normalized, params)
        if capability == "catalog.detail":
            return self._detail(normalized, params)
        if capability == "catalog.by_code":
            return self._by_code(normalized, params)
        if capability == "person.search":
            return self._person_search(normalized, params)
        if capability == "person.works":
            return self._person_works(normalized, params)
        if capability == "transport.http.request":
            return self._http_request(normalized, params)
        if capability == "playback.proxy.url":
            return self._proxy_url(normalized, params)
        raise ValueError(f"不支持的能力: {capability}")

    @staticmethod
    def _page_range(params: Dict[str, Any]) -> range:
        page = int(_as_number(params.get("page"), 1, 1, 10000))
        max_pages = int(_as_number(params.get("max_pages"), 1, 1, 10))
        return range(page, page + max_pages)

    def _collect_pages(self, config: Dict[str, Any], params: Dict[str, Any], path_for_page) -> Dict[str, Any]:
        videos: List[Dict[str, Any]] = []
        seen = set()
        has_next = False
        pages = self._page_range(params)
        last_page = pages.start
        for page in pages:
            fetched = self._fetch(config, path_for_page(page))
            parsed = parse_movie_list(fetched["html"], fetched["base_url"])
            for video in parsed["videos"]:
                if video["video_id"] not in seen:
                    seen.add(video["video_id"])
                    videos.append(video)
            has_next = bool(parsed["has_next"])
            last_page = page
            if not has_next:
                break
        return {"videos": videos, "page": pages.start, "last_page": last_page, "has_next": has_next}

    def _search(self, config: Dict[str, Any], params: Dict[str, Any]) -> Dict[str, Any]:
        keyword = str(params.get("keyword") or params.get("query") or "").strip()
        if not keyword:
            raise ValueError("catalog.search 缺少 keyword")
        result = self._collect_pages(
            config, params, lambda page: f"/search?q={quote(keyword)}&f=all&page={page}"
        )
        result["keyword"] = keyword
        if not result["videos"] and not (config.get("cookies") or {}).get(SESSION_COOKIE):
            result["message"] = "没有结果。部分内容（如 FC2）需要配置登录 Cookie 才能搜到。"
        return result

    @staticmethod
    def _strip_prefix(video_id: str) -> str:
        raw = str(video_id or "").strip()
        if raw.upper().startswith(HOST_ID_PREFIX) and len(raw) > len(HOST_ID_PREFIX):
            return raw[len(HOST_ID_PREFIX):]
        return raw

    def _detail(self, config: Dict[str, Any], params: Dict[str, Any]) -> Dict[str, Any]:
        video_id = self._strip_prefix(params.get("video_id") or params.get("id") or "")
        if not video_id:
            raise ValueError("catalog.detail 缺少 video_id")
        fetched = self._fetch(config, f"/v/{quote(video_id)}")
        detail = parse_detail(fetched["html"], fetched["base_url"], video_id=video_id, final_url=fetched["url"])
        if self._apply_javtrailers_preview(config, detail):
            return detail
        if not detail.get("preview_video") and detail.get("preview_video_endpoint"):
            detail["preview_video"] = self._resolve_preview_endpoint(
                config, detail["preview_video_endpoint"], referer=fetched["url"]
            )
        if detail.get("preview_video"):
            detail["preview_video_source"] = "javdb"
        return detail

    def _apply_javtrailers_preview(self, config: Dict[str, Any], detail: Dict[str, Any]) -> bool:
        """javtrailers 有预览就用它（不过期、清晰度高），返回 True；否则保持 JavDB 的预览不动。"""
        if not config.get("javtrailers_preview", True):
            return False
        url = self._javtrailers_preview(config, str(detail.get("code") or ""))
        if not url:
            return False
        detail["preview_video"] = url
        detail["preview_video_source"] = javtrailers_source.SOURCE_LABEL
        detail.pop("preview_video_endpoint", None)
        detail.pop("preview_video_requires_login", None)
        return True

    def _javtrailers_get(self, config: Dict[str, Any], url: str) -> str:
        response = self._resource_request(config, url, headers={"Accept": "text/html"}, timeout=15)
        if int(getattr(response, "status_code", 0) or 0) != 200:
            return ""
        return str(getattr(response, "text", "") or "")

    def _javtrailers_preview(self, config: Dict[str, Any], code: str) -> str:
        """按番号找 javtrailers 预览：先猜 content id，不中再站内搜索。任何失败都返回空串，交给 JavDB 兜底。"""
        key = javtrailers_source.normalize_code(code)
        if not key:
            return ""
        now = time.time()
        with _JAVTRAILERS_CACHE_LOCK:
            cached = _JAVTRAILERS_CACHE.get(key)
            if cached and cached[0] > now:
                return cached[1]

        url = ""
        try:
            tried = set()
            slug = javtrailers_source.guess_slug(code)
            if slug:
                tried.add(slug)
                html = self._javtrailers_get(config, javtrailers_source.video_page_url(slug))
                url = javtrailers_source.parse_video_page(html, code, slug) if html else ""
            if not url:
                search_html = self._javtrailers_get(config, javtrailers_source.search_page_url(code))
                found = javtrailers_source.find_slug_in_search(search_html, code) if search_html else None
                if found and found not in tried:
                    html = self._javtrailers_get(config, javtrailers_source.video_page_url(found))
                    url = javtrailers_source.parse_video_page(html, code, found) if html else ""
        except Exception:
            # 网络错误不缓存，下次还会再试
            return ""

        ttl = JAVTRAILERS_CACHE_TTL if url else JAVTRAILERS_MISS_TTL
        with _JAVTRAILERS_CACHE_LOCK:
            _JAVTRAILERS_CACHE[key] = (now + ttl, url)
        return url

    def _resolve_preview_endpoint(self, config: Dict[str, Any], endpoint: str, referer: str = "") -> str:
        """新版详情页的预览视频要再请求 /v/{id}/preview_url，返回 {"url": 带签名的 m3u8}。

        签名带时间戳，存下来的旧链接过一段时间就会 403，所以每次刷新都要重新取。
        """
        try:
            response = self._resource_request(
                config,
                endpoint,
                method="GET",
                headers={
                    "Accept": "application/json, text/javascript, */*; q=0.01",
                    "X-Requested-With": "XMLHttpRequest",
                    "Referer": referer or endpoint,
                },
                stream=False,
                timeout=None,
                allow_redirects=False,
            )
        except Exception:
            return ""
        if int(getattr(response, "status_code", 0) or 0) != 200:
            return ""
        try:
            payload = response.json()
        except Exception:
            return ""
        url = str((payload or {}).get("url") or "").strip() if isinstance(payload, dict) else ""
        return urljoin(endpoint, url) if url else ""

    def _by_code(self, config: Dict[str, Any], params: Dict[str, Any]) -> Dict[str, Any]:
        code = str(params.get("code") or "").strip()
        if not code:
            raise ValueError("catalog.by_code 缺少 code")
        target = normalize_code(code)
        result = self._search(config, {"keyword": code, "page": 1, "max_pages": 1})
        match = next((video for video in result["videos"] if normalize_code(video.get("code")) == target), None)
        if match is None:
            return {}
        try:
            return self._detail(config, {"video_id": match["video_id"]})
        except JavdbLoginRequired:
            # 搜得到但详情要登录：至少返回列表里的标题 / 封面 / 日期；预览视频 javtrailers 不用登录
            partial = dict(match)
            self._apply_javtrailers_preview(config, partial)
            return partial

    def _person_search(self, config: Dict[str, Any], params: Dict[str, Any]) -> List[Dict[str, Any]]:
        name = str(params.get("actor_name") or params.get("keyword") or "").strip()
        if not name:
            raise ValueError("person.search 缺少 actor_name")
        fetched = self._fetch(config, f"/search?q={quote(name)}&f=actor")
        return parse_actor_search(fetched["html"], fetched["base_url"])

    def _person_works(self, config: Dict[str, Any], params: Dict[str, Any]) -> Dict[str, Any]:
        actor_id = str(params.get("actor_id") or "").strip().rstrip("/").split("/actors/")[-1]
        if not actor_id:
            raise ValueError("person.works 缺少 actor_id")
        actor_name = ""

        def path_for_page(page: int) -> str:
            return f"/actors/{quote(actor_id)}?page={page}" if page > 1 else f"/actors/{quote(actor_id)}"

        result = self._collect_pages(config, params, path_for_page)
        if result["videos"]:
            try:
                first = self._fetch(config, path_for_page(result["page"]))
                actor_name = parse_actor_name(first["html"])
            except Exception:
                actor_name = ""
        return {
            "actor_id": actor_id,
            "actor_name": actor_name,
            "works": result["videos"],
            "videos": result["videos"],
            "page": result["page"],
            "has_next": result["has_next"],
        }


__all__ = ["JavdbProvider", "parse_cookie_value", "is_empty_result_page"]
