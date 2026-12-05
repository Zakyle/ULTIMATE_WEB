"""javtrailers.com 预览视频源（纯解析，不发请求）。

javtrailers 把 DMM 官方预告片镜像到 media.javtrailers.com，不需要登录、不带过期签名，
清晰度最高 1080p，所以作为主力预览源；找不到时插件再退回 JavDB 自己的预览。

页面地址是 DMM 的 content id：SNOS-166 -> /video/snos00166。部分厂牌的 content id 带数字前缀
（如 118abp00123），猜不中时用站内搜索 /search/{番号} 找对应卡片。
DMM 源站（cc3001.dmm.co.jp）对海外 / 国内 IP 返回 403，只认 javtrailers 自己的镜像地址。
"""
from __future__ import annotations

import json
import re
from typing import List, Optional

BASE_URL = "https://javtrailers.com"
MEDIA_HOSTS = ("media.javtrailers.com",)
SOURCE_LABEL = "javtrailers"

_CODE_PATTERN = re.compile(r"^([A-Za-z]+)[-_ ]?0*(\d+)$")
_MEDIA_URL_PATTERN = re.compile(r"https?://[^\s\"'<>\\]+?\.(?:m3u8|mp4)(?:\?[^\s\"'<>\\]*)?", re.IGNORECASE)
_LD_JSON_PATTERN = re.compile(r"<script[^>]*application/ld\+json[^>]*>(.*?)</script>", re.IGNORECASE | re.DOTALL)
_SEARCH_CARD_PATTERN = re.compile(
    r'href="/video/([A-Za-z0-9_]+)"[^>]*>(?:(?!href="/video/).)*?alt="([^"]+?)\s+jav"',
    re.IGNORECASE | re.DOTALL,
)


def normalize_code(code: str) -> str:
    """SNOS-166 / snos00166 / SNOS 166 统一成 SNOS166，用来比较番号。"""
    text = re.sub(r"[^A-Za-z0-9]", "", str(code or "")).upper()
    match = re.match(r"^([A-Z]+)0*(\d+)$", text)
    return f"{match.group(1)}{int(match.group(2))}" if match else text


def guess_slug(code: str) -> str:
    """最常见的 content id：小写字母前缀 + 5 位补零编号。认不出的番号返回空串（直接走搜索）。"""
    match = _CODE_PATTERN.match(str(code or "").strip())
    if not match:
        return ""
    prefix, number = match.group(1).lower(), int(match.group(2))
    return f"{prefix}{number:05d}"


def video_page_url(slug: str) -> str:
    return f"{BASE_URL}/video/{slug}"


def search_page_url(code: str) -> str:
    from urllib.parse import quote

    return f"{BASE_URL}/search/{quote(str(code or '').strip())}"


def _unescape(html: str) -> str:
    return str(html or "").replace("\\u002F", "/").replace("\\/", "/")


def page_code(html: str) -> str:
    """详情页 ld+json VideoObject 的 name 形如 "SNOS-166 Jav"，取出番号。"""
    for block in _LD_JSON_PATTERN.findall(str(html or "")):
        try:
            payload = json.loads(block)
        except Exception:
            continue
        items = payload if isinstance(payload, list) else [payload]
        for item in items:
            if isinstance(item, dict) and str(item.get("@type") or "") == "VideoObject":
                name = str(item.get("name") or "").strip()
                return re.sub(r"\s+jav$", "", name, flags=re.IGNORECASE).strip()
    return ""


def extract_preview_url(html: str, slug: str = "") -> str:
    """从详情页取预览视频地址：只要 javtrailers 镜像；同一 slug 优先，m3u8（多清晰度）优先于 mp4。"""
    candidates: List[str] = []
    for url in _MEDIA_URL_PATTERN.findall(_unescape(html)):
        lowered = url.lower()
        if not any(host in lowered for host in MEDIA_HOSTS):
            continue
        if url not in candidates:
            candidates.append(url)
    if not candidates:
        return ""

    slug_lower = str(slug or "").lower()

    def rank(url: str) -> tuple:
        lowered = url.lower()
        return (
            0 if slug_lower and slug_lower in lowered else 1,
            0 if ".m3u8" in lowered else 1,
        )

    return sorted(candidates, key=rank)[0]


def parse_video_page(html: str, code: str, slug: str = "") -> str:
    """番号对得上才返回预览地址，避免猜错 slug 时拿到别的片子。"""
    found_code = page_code(html)
    if found_code and normalize_code(found_code) != normalize_code(code):
        return ""
    if not found_code and slug and guess_slug(code) != slug:
        return ""
    return extract_preview_url(html, slug)


def find_slug_in_search(html: str, code: str) -> Optional[str]:
    target = normalize_code(code)
    for slug, card_code in _SEARCH_CARD_PATTERN.findall(str(html or "")):
        if normalize_code(card_code) == target:
            return slug
    return None
