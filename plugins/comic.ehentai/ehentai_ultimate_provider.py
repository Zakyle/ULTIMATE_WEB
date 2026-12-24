"""E-Hentai 漫画元数据插件。

能力
  catalog.search    关键词搜索：搜索页取画廊链接，再用官方 gdata 接口批量拿元数据
  catalog.detail    按 album_id（gid_token）或画廊链接取一本的元数据
  catalog.by_code   同上，额外接受任意画廊链接 / 关键词（关键词时取搜索第一条）
  asset.cover.fetch  把一本的封面存成 JPEG（只有封面：本插件不能取正文图片）
  transport.http.request  宿主下载封面时借用本插件的请求栈（代理、Referer）
  health.query.status

站点
  默认 e-hentai.org，不需要登录。配置成 exhentai 并填了 Cookie（ipb_member_id、ipb_pass_hash、igneous）时走 exhentai.org。
  exhentai 对无效 / 过期的 Cookie 返回空白页：这时记下该 Cookie 已失效，自动退回 e-hentai 匿名查询，
  健康状态里报 session_cookie_expired，前端据此弹出「Cookie 已失效」提醒。
  填了镜像站（mirror_url）时，搜索页优先从镜像取。登录 Cookie 绝不发给镜像站；元数据仍走官方接口。
  镜像打不开、跳到别的网站或返回的不是搜索页时，自动改用上面的官方站点，10 分钟内不再重试镜像。

请求节流
  E-Hentai 对短时间内的密集请求会临时封 IP，所以所有请求共用一个节流器，默认间隔 1 秒。
  真被封了就记下解封时间，到点之前直接报错、不再发请求（封禁期间继续访问会延长封禁）。
"""
from __future__ import annotations

import ast
import hashlib
import io
import json
import math
import os
import re
import sys
import threading
import time
from typing import Any, Dict, List, Optional, Tuple
from urllib.parse import urlencode, urlsplit

_PLUGIN_DIR = os.path.dirname(os.path.abspath(__file__))
if _PLUGIN_DIR not in sys.path:
    sys.path.insert(0, _PLUGIN_DIR)

from ehentai_parser import (  # noqa: E402
    is_search_page,
    normalize_gallery,
    parse_gallery_id,
    parse_search_page,
)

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

PLUGIN_ID = "comic.ehentai"
EH_BASE = "https://e-hentai.org"
EX_BASE = "https://exhentai.org"
API_URL = "https://api.e-hentai.org/api.php"
DEFAULT_USER_AGENT = (
    "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 "
    "(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"
)
DEFAULT_TIMEOUT = 30
DEFAULT_RETRY = 3
DEFAULT_SLEEP = 1.0
GDATA_BATCH = 25
LOGIN_COOKIES = ("ipb_member_id", "ipb_pass_hash")
RESOURCE_HOSTS = ("e-hentai.org", "exhentai.org", "ehgt.org", "hath.network")
SESSION_EXPIRED_HINT = (
    "ExHentai 登录 Cookie 已失效（exhentai.org 返回空白页）。已自动改用 e-hentai.org 匿名查询，"
    "只在 ExHentai 上的作品会查不到；请在浏览器重新登录后，把新的 ipb_member_id / ipb_pass_hash / igneous 填到插件配置里。"
)

MIRROR_RETRY_AFTER = 600.0
# 被拦截但没说多久解封时，先停这么久
BLOCKED_RETRY_AFTER = 600.0

_THROTTLE_LOCK = threading.Lock()
_LAST_REQUEST_AT = [0.0]
# 已确认失效的登录 Cookie（只存哈希）
_EXPIRED_SESSIONS: set = set()
_EXPIRED_SESSIONS_LOCK = threading.Lock()
# 用不了的镜像站：{地址: (什么时候再试, 原因)}
_MIRROR_DOWN: Dict[str, Tuple[float, str]] = {}
# 被封到什么时候：site 是网页，api 是元数据接口
_BLOCKED_UNTIL: Dict[str, float] = {}


class BlockedError(RuntimeError):
    """被 E-Hentai 拦截。宿主看到 retry_after_seconds 就会停下整批查询。"""

    def __init__(self, seconds: float):
        self.retry_after_seconds = max(1.0, float(seconds))
        minutes = math.ceil(self.retry_after_seconds / 60)
        super().__init__(f"请求过快，被 E-Hentai 临时拦截，约 {minutes} 分钟后再试")


def ban_seconds(text: str) -> float:
    """封禁页「The ban expires in 59 minutes and 30 seconds」→ 秒数；不是封禁页返回 0。"""
    if "temporarily banned" not in (text or ""):
        return 0.0
    units = {"day": 86400, "hour": 3600, "minute": 60, "second": 1}
    tail = text.split("ban expires in", 1)[1][:120] if "ban expires in" in text else ""
    seconds = sum(int(count) * units[unit] for count, unit in re.findall(r"(\d+)\s*(day|hour|minute|second)", tail))
    return float(seconds) or BLOCKED_RETRY_AFTER


def _check_blocked(scope: str) -> None:
    left = _BLOCKED_UNTIL.get(scope, 0.0) - time.monotonic()
    if left > 0:
        raise BlockedError(left)


def _block(scope: str, seconds: float) -> BlockedError:
    _BLOCKED_UNTIL[scope] = time.monotonic() + seconds
    return BlockedError(seconds)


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


def normalize_mirror(value: Any) -> str:
    """镜像站地址只留「协议 + 域名」；写法不对时返回空串。"""
    text = str(value or "").strip()
    if not text:
        return ""
    if "://" not in text:
        text = f"https://{text}"
    try:
        parts = urlsplit(text)
        port = parts.port
    except ValueError:
        return ""
    host = (parts.hostname or "").lower()
    if parts.scheme not in ("http", "https") or "." not in host:
        return ""
    base = f"{parts.scheme}://{host}" + (f":{port}" if port else "")
    return "" if base in (EH_BASE, EX_BASE) else base


def _mirror_problem(mirror: str) -> str:
    until, reason = _MIRROR_DOWN.get(mirror, (0.0, ""))
    return reason if time.monotonic() < until else ""


def parse_cookie_value(raw: Any) -> Dict[str, str]:
    """接受 dict / JSON / 浏览器扩展导出的列表 / 'a=b; c=d' 请求头。"""
    if isinstance(raw, dict):
        return {str(key).strip(): str(value).strip() for key, value in raw.items() if str(key).strip()}
    if isinstance(raw, list):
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
    cookies: Dict[str, str] = {}
    for part in text.replace("\n", ";").split(";"):
        if "=" not in part:
            continue
        key, value = part.split("=", 1)
        if key.strip():
            cookies[key.strip()] = value.strip()
    return cookies


def _has_login(cookies: Dict[str, str]) -> bool:
    return all(str((cookies or {}).get(key) or "").strip() for key in LOGIN_COOKIES)


def _session_fingerprint(cookies: Dict[str, str]) -> str:
    if not _has_login(cookies):
        return ""
    raw = "|".join(str(cookies.get(key) or "") for key in (*LOGIN_COOKIES, "igneous"))
    return hashlib.sha256(raw.encode("utf-8")).hexdigest()


def _is_session_expired(cookies: Dict[str, str]) -> bool:
    fingerprint = _session_fingerprint(cookies)
    with _EXPIRED_SESSIONS_LOCK:
        return bool(fingerprint) and fingerprint in _EXPIRED_SESSIONS


def _mark_session_expired(cookies: Dict[str, str]) -> None:
    fingerprint = _session_fingerprint(cookies)
    if fingerprint:
        with _EXPIRED_SESSIONS_LOCK:
            _EXPIRED_SESSIONS.add(fingerprint)


class EhentaiProvider(ProtocolProvider):
    # ---------- 配置 ----------

    def normalize_config(self, payload: Dict[str, Any]) -> Dict[str, Any]:
        raw = dict(payload or {})
        cookies = parse_cookie_value(raw.get("cookies"))
        cookies.update(parse_cookie_value(raw.get("cookie_string")))
        cookies.setdefault("nw", "1")  # 跳过「内容警告」页
        site = str(raw.get("site") or "").strip().lower()
        use_ex = _as_bool(raw.get("use_exhentai"), site in {"exhentai", "ex", "exhentai.org"})
        return {
            "enabled": _as_bool(raw.get("enabled"), True),
            "use_exhentai": use_ex,
            "site": "exhentai" if use_ex else "e-hentai",
            "cookies": cookies,
            "mirror_url": normalize_mirror(raw.get("mirror_url")),
            "import_content_tags": _as_bool(raw.get("import_content_tags"), False),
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
        public["has_session_cookie"] = _has_login(cookies)
        return public

    def get_query_status(self, config: Dict[str, Any]) -> Dict[str, Any]:
        normalized = self.normalize_config(config)
        cookies = normalized.get("cookies") or {}
        enabled = bool(normalized.get("enabled"))
        has_login = _has_login(cookies)
        expired = has_login and _is_session_expired(cookies)
        wants_ex = normalized.get("site") == "exhentai"
        mirror = normalized.get("mirror_url") or ""
        mirror_problem = _mirror_problem(mirror) if mirror else ""
        if not enabled:
            message = "E-Hentai 插件未启用。"
        elif mirror_problem:
            message = f"镜像站 {mirror} 用不了：{mirror_problem}。已自动改用 {self._site_base(normalized)}。"
        elif mirror:
            message = ""
        elif wants_ex and not has_login:
            message = "选择了 ExHentai 但没填登录 Cookie：已改用 e-hentai.org 查询。"
        elif expired:
            message = SESSION_EXPIRED_HINT
        else:
            message = ""
        return {
            "configured": enabled,
            "message": message,
            "missing_fields": [],
            "site": mirror if mirror and not mirror_problem else self._site_base(normalized),
            "mirror_url": mirror,
            "mirror_problem": mirror_problem,
            "has_session_cookie": has_login,
            "session_cookie_expired": expired,
            # 只给哈希前缀：前端据此记住「这个 Cookie 的失效提示已看过」，换了 Cookie 会重新提示
            "session_fingerprint": _session_fingerprint(cookies)[:12],
            "cookie_keys": sorted(cookies.keys()),
        }

    @staticmethod
    def _site_base(config: Dict[str, Any]) -> str:
        cookies = dict(config.get("cookies") or {})
        if config.get("site") == "exhentai" and _has_login(cookies) and not _is_session_expired(cookies):
            return EX_BASE
        return EH_BASE

    # ---------- 网络 ----------

    def _throttle(self, interval: float) -> None:
        if interval <= 0:
            return
        with _THROTTLE_LOCK:
            wait = _LAST_REQUEST_AT[0] + interval - time.monotonic()
            if wait > 0:
                time.sleep(wait)
            _LAST_REQUEST_AT[0] = time.monotonic()

    def _send(self, config: Dict[str, Any], method: str, url: str, **kwargs):
        self._throttle(float(config.get("sleep_time") if config.get("sleep_time") is not None else DEFAULT_SLEEP))
        headers = dict(kwargs.pop("headers", None) or {})
        headers.setdefault("User-Agent", str(config.get("user_agent") or DEFAULT_USER_AGENT))
        proxy = str(config.get("proxy") or "").strip()
        kwargs.setdefault("proxies", {"http": proxy, "https": proxy} if proxy else None)
        kwargs.setdefault("timeout", int(config.get("timeout") or DEFAULT_TIMEOUT))
        if _curl_requests is not None:
            return _curl_requests.request(method, url, headers=headers, impersonate="chrome", **kwargs)
        return _requests.request(method, url, headers=headers, **kwargs)

    def _get_mirror_html(self, config: Dict[str, Any], path_and_query: str) -> str:
        """从镜像站取搜索页；用不了时记下原因并返回空串。不带任何 Cookie，也不跟着跳去别的网站。"""
        mirror = str(config.get("mirror_url") or "")
        if not mirror or _mirror_problem(mirror):
            return ""
        try:
            response = self._send(config, "GET", f"{mirror}{path_and_query}", allow_redirects=False)
            status = int(getattr(response, "status_code", 0) or 0)
            text = getattr(response, "text", "") or ""
            if 300 <= status < 400:
                target = urlsplit(str((getattr(response, "headers", None) or {}).get("location") or "")).netloc
                reason = f"它把程序的访问转到了 {target or '别的页面'}，可能只允许浏览器打开"
            elif status != 200:
                reason = f"HTTP {status}"
            elif not is_search_page(text):
                reason = "返回的不是 E-Hentai 搜索页"
            else:
                _MIRROR_DOWN.pop(mirror, None)
                return text
        except Exception as exc:
            reason = f"网络错误：{exc}"
        _MIRROR_DOWN[mirror] = (time.monotonic() + MIRROR_RETRY_AFTER, reason)
        return ""

    def _get_html(self, config: Dict[str, Any], path_and_query: str) -> Tuple[str, str]:
        """GET 站内页面，返回 (html, 实际使用的官方站点)。exhentai 空白页 → 记失效并退回 e-hentai。"""
        mirrored = self._get_mirror_html(config, path_and_query)
        if mirrored:
            # 作品的来源页仍记官方地址，镜像以后没了也还能打开
            return mirrored, self._site_base(config)
        _check_blocked("site")
        cookies = dict(config.get("cookies") or {})
        base = self._site_base(config)
        last_error = ""
        limited = False
        for attempt in range(int(config.get("retry_times") or DEFAULT_RETRY)):
            try:
                response = self._send(config, "GET", f"{base}{path_and_query}", cookies=cookies, allow_redirects=True)
            except Exception as exc:
                last_error = f"网络错误：{exc}"
                continue
            status = int(getattr(response, "status_code", 0) or 0)
            text = getattr(response, "text", "") or ""
            if base == EX_BASE and status == 200 and not text.strip():
                _mark_session_expired(cookies)
                base = EH_BASE
                continue
            if status == 404:
                raise LookupError("E-Hentai 上没有这个页面（404）")
            banned = ban_seconds(text)
            if banned:
                raise _block("site", banned)
            limited = status in (403, 429, 503)
            if limited:
                time.sleep(min(6.0, 2.0 * (attempt + 1)))
                continue
            if status >= 400:
                last_error = f"HTTP {status}"
                continue
            return text, base
        if limited:
            raise _block("site", BLOCKED_RETRY_AFTER)
        raise RuntimeError(f"E-Hentai 请求失败：{last_error or '未知错误'}")

    def _gdata(self, config: Dict[str, Any], galleries: List[Tuple[int, str]], site_base: str) -> List[Dict[str, Any]]:
        albums: List[Dict[str, Any]] = []
        _check_blocked("api")
        for start in range(0, len(galleries), GDATA_BATCH):
            batch = galleries[start:start + GDATA_BATCH]
            body = {"method": "gdata", "gidlist": [[gid, token] for gid, token in batch], "namespace": 1}
            last_error = ""
            payload: Optional[Dict[str, Any]] = None
            for attempt in range(int(config.get("retry_times") or DEFAULT_RETRY)):
                try:
                    response = self._send(config, "POST", API_URL, json=body)
                    status = int(getattr(response, "status_code", 0) or 0)
                    banned = ban_seconds(getattr(response, "text", "") or "")
                    if banned:
                        raise _block("api", banned)
                    if status >= 400:
                        last_error = f"HTTP {status}"
                        time.sleep(min(6.0, 2.0 * (attempt + 1)))
                        continue
                    payload = response.json()
                    break
                except BlockedError:
                    raise
                except Exception as exc:
                    last_error = str(exc)
            if payload is None:
                raise RuntimeError(f"E-Hentai 元数据接口请求失败：{last_error or '未知错误'}")
            by_gid = {}
            for meta in payload.get("gmetadata") or []:
                album = normalize_gallery(
                    meta, site_base, import_content_tags=bool(config.get("import_content_tags"))
                )
                if album:
                    by_gid[album["gid"]] = album
            albums.extend(by_gid[gid] for gid, _ in batch if gid in by_gid)
        return albums

    def _resource_request(self, config: Dict[str, Any], url: str, *, method: str = "GET",
                          headers: Optional[Dict[str, Any]] = None, stream: bool = False,
                          timeout: Optional[int] = None, allow_redirects: bool = True):
        request_headers = {
            str(key): str(value) for key, value in dict(headers or {}).items()
            if str(key).strip() and value not in (None, "")
        }
        host = urlsplit(str(url or "")).netloc.lower()
        cookies = None
        if any(marker in host for marker in RESOURCE_HOSTS):
            base = self._site_base(config)
            request_headers.setdefault("Referer", f"{base}/")
            if base == EX_BASE:
                cookies = dict(config.get("cookies") or {})
        return self._send(
            config, str(method or "GET").upper(), url,
            headers=request_headers, cookies=cookies, stream=stream,
            timeout=int(timeout or config.get("timeout") or DEFAULT_TIMEOUT), allow_redirects=allow_redirects,
        )

    # ---------- 能力 ----------

    def execute(self, capability: str, params: Dict[str, Any], context: Dict[str, Any], config: Dict[str, Any]) -> Any:
        normalized = self.normalize_config(config)
        params = dict(params or {})
        if capability == "health.query.status":
            # probe：保存配置后真的访问一次镜像站，马上知道能不能用
            if params.get("probe") and normalized.get("enabled") and normalized.get("mirror_url"):
                _MIRROR_DOWN.pop(normalized["mirror_url"], None)
                self._get_mirror_html(normalized, "/")
            return self.get_query_status(config)
        if not normalized.get("enabled"):
            raise RuntimeError("E-Hentai 插件未启用。")
        if capability == "catalog.search":
            return self._search(normalized, params)
        if capability == "catalog.detail":
            return self._detail(normalized, params)
        if capability == "catalog.by_code":
            return self._by_code(normalized, params)
        if capability == "asset.cover.fetch":
            return self._fetch_cover(normalized, params)
        if capability == "transport.http.request":
            url = str(params.get("url") or "").strip()
            if not url:
                raise ValueError("transport.http.request 缺少 url")
            return self._resource_request(
                normalized, url, method=str(params.get("method") or "GET"),
                headers=dict(params.get("headers") or {}), stream=bool(params.get("stream")),
                timeout=params.get("timeout"), allow_redirects=params.get("allow_redirects") is not False,
            )
        raise ValueError(f"不支持的能力: {capability}")

    def _search(self, config: Dict[str, Any], params: Dict[str, Any]) -> Dict[str, Any]:
        keyword = str(params.get("keyword") or params.get("query") or "").strip()
        if not keyword:
            return {"albums": [], "page": 1, "has_next": False, "total": 0}
        page = int(_as_number(params.get("page"), 1, 1, 50))
        max_pages = 1 if params.get("fast_mode") else int(_as_number(params.get("max_pages"), 1, 1, 5))

        # E-Hentai 用「上一页最后一条的 gid」做游标翻页：第 N 页要从第一页一路翻过去
        cursor = ""
        galleries: List[Tuple[int, str]] = []
        site_base = EH_BASE
        has_next = False
        total = 0
        current = 1
        while current < page + max_pages:
            query = {"f_search": keyword}
            if cursor:
                query["next"] = cursor
            html, site_base = self._get_html(config, f"/?{urlencode(query)}")
            parsed = parse_search_page(html)
            total = parsed["total"]
            if current >= page:
                galleries.extend(item for item in parsed["galleries"] if item not in galleries)
            cursor = parsed["next_cursor"]
            has_next = bool(cursor)
            if not has_next:
                break
            current += 1
        albums = self._gdata(config, galleries, site_base) if galleries else []
        return {"albums": albums, "page": page, "has_next": has_next, "total": total}

    def _detail(self, config: Dict[str, Any], params: Dict[str, Any]) -> Dict[str, Any]:
        gallery = parse_gallery_id(params.get("album_id") or params.get("id") or params.get("url"))
        if not gallery:
            raise ValueError("catalog.detail 需要 album_id（gid_token）或画廊链接")
        site_base = self._site_base(config)
        return {"albums": self._gdata(config, [gallery], site_base)}

    def _fetch_cover(self, config: Dict[str, Any], params: Dict[str, Any]) -> Dict[str, Any]:
        from PIL import Image

        save_path = str(params.get("save_path") or "").strip()
        if not save_path:
            raise ValueError("asset.cover.fetch 缺少 save_path")
        albums = self._detail(config, {"album_id": params.get("album_id")})["albums"]
        url = str(albums[0].get("cover_url") or "") if albums else ""
        if not url:
            return {"detail": {}, "success": False}
        response = self._resource_request(config, url)
        status = int(getattr(response, "status_code", 0) or 0)
        if status != 200:
            raise RuntimeError(f"封面下载失败：HTTP {status}")
        os.makedirs(os.path.dirname(os.path.abspath(save_path)), exist_ok=True)
        # 原图可能是 webp / png，宿主按 .jpg 提供
        temp_path = f"{save_path}.part"
        with Image.open(io.BytesIO(response.content)) as image:
            image.convert("RGB").save(temp_path, "JPEG", quality=90)
        os.replace(temp_path, save_path)
        return {"detail": {"cover_url": url}, "success": True}

    def _by_code(self, config: Dict[str, Any], params: Dict[str, Any]) -> Dict[str, Any]:
        value = params.get("code") or params.get("url") or params.get("album_id") or params.get("keyword")
        if parse_gallery_id(value):
            albums = self._detail(config, {"album_id": value})["albums"]
        else:
            albums = self._search(config, {"keyword": value, "fast_mode": True})["albums"][:1]
        return albums[0] if albums else {}
