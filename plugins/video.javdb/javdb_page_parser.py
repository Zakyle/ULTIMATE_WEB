"""JavDB 页面解析（纯函数，不发网络请求，便于离线测试）。

支持的页面：
  - 搜索 / 演员作品列表   /search?q=..&f=all、/actors/{id}
  - 影片详情             /v/{id}
  - 演员搜索             /search?q=..&f=actor
  - 登录页识别           /login（需要登录的内容会被重定向到这里，标题「登入」）

站点会按 locale cookie 输出繁体 / 简体 / 英文标签，字段标签三种都认。
"""
from __future__ import annotations

import re
from typing import Any, Dict, List, Optional, Tuple
from urllib.parse import urljoin

try:  # bs4 + lxml 在宿主依赖和插件依赖池里都有；lxml 不在时退回内置解析器
    from bs4 import BeautifulSoup
except Exception:  # pragma: no cover - 依赖缺失时在调用处给出可读错误
    BeautifulSoup = None  # type: ignore

PLATFORM = "JAVDB"
HOST_ID_PREFIX = "JAVDB"


class JavdbLoginRequired(RuntimeError):
    """目标页面需要登录（未配置 Cookie 或 Cookie 已失效）。"""


def _soup(html: str):
    if BeautifulSoup is None:
        raise RuntimeError("JavDB 插件缺少 beautifulsoup4 依赖")
    try:
        return BeautifulSoup(html or "", "lxml")
    except Exception:
        return BeautifulSoup(html or "", "html.parser")


def _text(node, separator: str = " ") -> str:
    if node is None:
        return ""
    return re.sub(r"\s+", " ", node.get_text(separator, strip=True)).strip()


def _abs(url: str, base_url: str) -> str:
    raw = str(url or "").strip()
    if not raw:
        return ""
    if raw.startswith("//"):
        return f"https:{raw}"
    if raw.startswith(("http://", "https://", "magnet:")):
        return raw
    return urljoin(base_url.rstrip("/") + "/", raw.lstrip("/"))


def _img_src(img) -> str:
    if img is None:
        return ""
    for attr in ("data-src", "src", "data-original"):
        value = str(img.get(attr) or "").strip()
        if value and not value.startswith("data:"):
            return value
    return ""


def _parse_rating(text: str) -> Tuple[float, int]:
    """'4.43分, 由2288人評價' / '4.43, by 2288 users' -> (4.43, 2288)"""
    raw = str(text or "")
    rating_match = re.search(r"(\d+(?:\.\d+)?)", raw)
    count_match = re.search(r"(\d[\d,]*)\s*(?:人|users?)", raw)
    rating = float(rating_match.group(1)) if rating_match else 0.0
    count = int(count_match.group(1).replace(",", "")) if count_match else 0
    return (rating if 0 <= rating <= 5 else 0.0), count


def _score_from_rating(rating: float) -> Optional[float]:
    # 宿主评分是 0-10 分制，javdb 是 5 分制
    return round(rating * 2, 1) if rating > 0 else None


def normalize_code(code: str) -> str:
    return "".join(ch for ch in str(code or "").upper() if ch.isalnum())


def video_id_from_href(href: str) -> str:
    match = re.search(r"/v/([A-Za-z0-9]+)", str(href or ""))
    return match.group(1) if match else ""


def is_login_page(html: str, final_url: str = "") -> bool:
    if re.search(r"/(?:login|users/sign_in)(?:[/?#]|$)", str(final_url or "")):
        return True
    soup = _soup(html)
    title = _text(soup.title)
    head = re.split(r"\s*[|｜]\s*", title, maxsplit=1)[0].strip().lower()
    if head in {"登入", "登录", "登錄", "login", "log in", "sign in"}:
        return True
    return bool(soup.select_one("form[action*='/auth/signin'] input[type=password]")) and not soup.select_one(
        "div.movie-list, nav.movie-panel-info, h2.title strong"
    )


def is_empty_result_page(html: str) -> bool:
    soup = _soup(html)
    return bool(soup.select_one(".empty-message")) and not soup.select_one("div.movie-list div.item")


# ---------------------------------------------------------------------------
# 列表（搜索结果 / 演员作品）
# ---------------------------------------------------------------------------

def _summary_from_item(item, base_url: str) -> Optional[Dict[str, Any]]:
    link = item.select_one("a.box") or item.select_one("a[href*='/v/']")
    if link is None:
        return None
    video_id = video_id_from_href(link.get("href"))
    if not video_id:
        return None

    title_node = item.select_one("div.video-title")
    code_node = title_node.select_one("strong") if title_node is not None else None
    code = _text(code_node).replace(" ", "")
    full_title = _text(title_node)
    title = full_title[len(_text(code_node)):].strip() if code_node is not None and full_title.startswith(_text(code_node)) else full_title
    title = title or str(link.get("title") or "").strip()

    cover = _abs(_img_src(item.select_one("div.cover img") or item.select_one("img")), base_url)
    rating, rating_count = _parse_rating(_text(item.select_one("div.score span.value") or item.select_one("div.score")))
    date = _text(item.select_one("div.meta"))
    badges = [_text(tag) for tag in item.select("div.tags span.tag") if _text(tag)]
    cover_badge = _text(item.select_one("div.cover span[class*='tag']"))
    if cover_badge:
        badges.insert(0, cover_badge)

    display_title = f"{code} {title}".strip() if code and title and not title.upper().startswith(code.upper()) else (title or code)
    return {
        "video_id": video_id,
        "id": video_id,
        "code": code,
        "title": display_title,
        "cover_url": cover,
        "thumbnail_url": cover,
        "date": date,
        "rating": rating,
        "rating_count": rating_count,
        "score": _score_from_rating(rating),
        "badges": badges,
        "platform": PLATFORM,
        "host_id": f"{HOST_ID_PREFIX}{video_id}",
        "source_url": _abs(f"/v/{video_id}", base_url),
    }


def parse_movie_list(html: str, base_url: str) -> Dict[str, Any]:
    soup = _soup(html)
    items = soup.select("div.movie-list div.item") or soup.select("div.item")
    videos: List[Dict[str, Any]] = []
    seen = set()
    for item in items:
        summary = _summary_from_item(item, base_url)
        if summary and summary["video_id"] not in seen:
            seen.add(summary["video_id"])
            videos.append(summary)
    return {
        "videos": videos,
        "has_next": bool(soup.select_one("nav.pagination a.pagination-next")),
    }


# ---------------------------------------------------------------------------
# 详情
# ---------------------------------------------------------------------------

_FIELD_LABELS = {
    "code": ("番號", "番号", "id", "識別碼", "识别码"),
    "date": ("日期", "發行日期", "发行日期", "released date", "release date"),
    "duration": ("時長", "时长", "長度", "长度", "duration"),
    "director": ("導演", "导演", "director"),
    "maker": ("片商", "製作商", "制作商", "maker"),
    "publisher": ("發行", "发行", "發行商", "发行商", "publisher"),
    "series": ("系列", "series"),
    "rating": ("評分", "评分", "rating"),
    "tags": ("類別", "类别", "tags", "genre", "genres"),
    "actors": ("演員", "演员", "actor", "actors", "actor(s)"),
}


def _label_key(label: str) -> str:
    normalized = re.sub(r"[\s:：]+$", "", str(label or "").strip()).lower()
    for key, names in _FIELD_LABELS.items():
        if normalized in names:
            return key
    return ""


def _actor_gender(link) -> str:
    """演员链接的性别标记：female / male / 空（没标）。"""
    link_classes = {str(name).lower() for name in (link.get("class") or [])}
    if "actor-female" in link_classes or "female" in link_classes:
        return "female"
    if "actor-male" in link_classes or "male" in link_classes:
        return "male"
    symbol = link.find_next_sibling()
    if symbol is not None and symbol.name == "strong":
        symbol_classes = {str(name).lower() for name in (symbol.get("class") or [])}
        if "female" in symbol_classes:
            return "female"
        if "male" in symbol_classes:
            return "male"
    return ""


def _parse_actors(value_node, base_url: str) -> List[Dict[str, Any]]:
    actors: List[Dict[str, Any]] = []
    if value_node is None:
        return actors
    parsed: List[tuple] = []
    for link in value_node.select("a[href*='/actors/']"):
        name = _text(link)
        actor_id = str(link.get("href") or "").rstrip("/").split("/actors/")[-1].split("?")[0]
        if not name or not actor_id:
            continue
        parsed.append((link, name, actor_id, _actor_gender(link)))

    # 只要女优。JavDB 有两种标法：
    # - 新版：女优链接带 class="actor-female"，男优什么都不带
    # - 旧版：名字后面跟 <strong class="symbol female|male">♀/♂</strong>
    # 只要这一栏里有人被明确标成女优，没标女优的就都是男优；一个都没标时只去掉明确标成男优的，避免误删
    has_female_marker = any(gender == "female" for *_, gender in parsed)
    for link, name, actor_id, gender in parsed:
        if gender == "male" or (has_female_marker and gender != "female"):
            continue
        actors.append(
            {
                "actor_id": actor_id,
                "id": actor_id,
                "name": name,
                "gender": gender,
                "platform": PLATFORM,
                "url": _abs(f"/actors/{actor_id}", base_url),
            }
        )
    # 明确标为女优的排前面：宿主会把第一位演员当作「作者」
    return sorted(actors, key=lambda actor: 0 if actor["gender"] == "female" else 1)


def _parse_magnets(soup, base_url: str) -> List[Dict[str, Any]]:
    magnets: List[Dict[str, Any]] = []
    for item in soup.select("#magnets-content div.item"):
        link = item.select_one("div.magnet-name a[href^='magnet:']") or item.select_one("a[href^='magnet:']")
        if link is None:
            continue
        meta = _text(item.select_one("span.meta"))
        size_match = re.search(r"(\d+(?:\.\d+)?\s*[KMGT]i?B)", meta, flags=re.IGNORECASE)
        files_match = re.search(r"(\d+)\s*(?:個|个)?\s*(?:文件|files?)", meta, flags=re.IGNORECASE)
        tags = [_text(tag) for tag in item.select("div.tags span.tag") if _text(tag)]
        magnets.append(
            {
                "magnet": str(link.get("href") or "").strip(),
                "name": _text(item.select_one("span.name")) or _text(link),
                "size_text": size_match.group(1).replace(" ", "") if size_match else meta,
                "files": int(files_match.group(1)) if files_match else 0,
                "date": _text(item.select_one("span.time")),
                "tags": tags,
                "has_subtitle": any(tag in {"字幕", "Subtitle", "中字"} for tag in tags),
                "is_hd": any(tag in {"高清", "HD"} for tag in tags),
            }
        )
    return magnets


def parse_detail(html: str, base_url: str, video_id: str = "", final_url: str = "") -> Dict[str, Any]:
    if is_login_page(html, final_url):
        raise JavdbLoginRequired("JavDB 需要登录才能查看该影片")
    soup = _soup(html)

    video_id = video_id or video_id_from_href(final_url)
    heading = soup.select_one("h2.title")
    code = ""
    title = ""
    title_jp = ""
    if heading is not None:
        code_node = next((node for node in heading.select("strong") if "current-title" not in (node.get("class") or [])), None)
        code = _text(code_node).replace(" ", "")
        title = _text(heading.select_one("strong.current-title"))
        title_jp = _text(heading.select_one("span.origin-title"))
    title = title or title_jp

    fields: Dict[str, Any] = {}
    actors: List[Dict[str, Any]] = []
    tags: List[str] = []
    for block in soup.select("nav.movie-panel-info div.panel-block") or soup.select("div.panel-block"):
        label_node = block.select_one("strong")
        key = _label_key(_text(label_node))
        if not key:
            continue
        value_node = block.select_one("span.value")
        value = _text(value_node)
        if key == "code":
            fields["code"] = value.replace(" ", "")
        elif key == "duration":
            minutes = re.search(r"(\d+)", value)
            fields["duration"] = int(minutes.group(1)) if minutes else 0
        elif key == "rating":
            fields["rating"], fields["rating_count"] = _parse_rating(value)
        elif key == "tags":
            tags = [_text(link) for link in (value_node.select("a") if value_node is not None else []) if _text(link)]
        elif key == "actors":
            actors = _parse_actors(value_node, base_url)
        elif key in {"director", "maker", "publisher", "series"}:
            fields[key] = _text(value_node.select_one("a")) if value_node is not None and value_node.select_one("a") else value
        else:
            fields[key] = value

    code = fields.get("code") or code
    cover = _abs(_img_src(soup.select_one("img.video-cover")), base_url)
    if not cover:
        og = soup.select_one("meta[property='og:image']")
        cover = _abs(str(og.get("content") or "") if og is not None else "", base_url)

    thumbnails: List[str] = []
    for link in soup.select("div.preview-images a"):
        href = str(link.get("href") or "").strip()
        image = href if re.search(r"\.(?:jpe?g|png|webp)(?:\?|$)", href, flags=re.IGNORECASE) else _img_src(link.select_one("img"))
        image = _abs(image, base_url)
        if image and image != cover and image not in thumbnails and not re.search(r"/login", image):
            thumbnails.append(image)

    preview_node = soup.select_one("#preview-video source") or soup.select_one("video#preview-video")
    preview_video = _abs(str(preview_node.get("src") or "") if preview_node is not None else "", base_url)
    # 新版页面不再直接给 m3u8：<video data-url="/v/{id}/preview_url">，点击时才去取带签名的链接
    preview_endpoint = ""
    if not preview_video:
        lazy_node = (
            soup.select_one("video[data-movie-detail-target='previewVideo'][data-url]")
            or soup.select_one("video[data-url*='preview']")
        )
        if lazy_node is not None:
            preview_endpoint = _abs(str(lazy_node.get("data-url") or ""), base_url)
    # 未登录时 JavDB 只给一个跳登录页的占位链接，既没有 m3u8 也没有取链接的接口
    login_gate = soup.select_one("a.preview-video-container[data-auth-open], a.preview-video-container[href*='/login']")
    preview_requires_login = bool(not preview_video and not preview_endpoint and login_gate is not None)

    rating = float(fields.get("rating") or 0.0)
    display_title = f"{code} {title}".strip() if code and title and not title.upper().startswith(code.upper()) else (title or code)
    return {
        "video_id": video_id,
        "id": video_id,
        "code": code,
        "title": display_title,
        "title_jp": title_jp,
        "cover_url": cover,
        "thumbnail_url": cover,
        "date": fields.get("date", ""),
        "duration": int(fields.get("duration") or 0),
        "director": fields.get("director", ""),
        "maker": fields.get("maker", ""),
        "publisher": fields.get("publisher", ""),
        "series": fields.get("series", ""),
        "rating": rating,
        "rating_count": int(fields.get("rating_count") or 0),
        "score": _score_from_rating(rating),
        "tags": tags,
        "actors": [actor["name"] for actor in actors],
        "actor_refs": actors,
        "thumbnail_images": thumbnails,
        "preview_video": preview_video,
        "preview_video_endpoint": preview_endpoint,
        "preview_video_requires_login": preview_requires_login,
        "magnets": _parse_magnets(soup, base_url),
        "platform": PLATFORM,
        "host_id": f"{HOST_ID_PREFIX}{video_id}" if video_id else "",
        "source_url": _abs(f"/v/{video_id}", base_url) if video_id else final_url,
    }


# ---------------------------------------------------------------------------
# 演员
# ---------------------------------------------------------------------------

def parse_actor_search(html: str, base_url: str) -> List[Dict[str, Any]]:
    soup = _soup(html)
    actors: List[Dict[str, Any]] = []
    seen = set()
    for box in soup.select("div.actor-box"):
        link = box.select_one("a[href*='/actors/']")
        if link is None:
            continue
        actor_id = str(link.get("href") or "").rstrip("/").split("/actors/")[-1].split("?")[0]
        if not actor_id or actor_id in seen:
            continue
        seen.add(actor_id)
        name = _text(link.select_one("strong")) or str(link.get("title") or "").strip()
        actors.append(
            {
                "actor_id": actor_id,
                "id": actor_id,
                "name": name,
                "aliases": [alias.strip() for alias in str(link.get("title") or "").split(",") if alias.strip() and alias.strip() != name],
                "avatar": _abs(_img_src(link.select_one("img")), base_url),
                "platform": PLATFORM,
                "url": _abs(f"/actors/{actor_id}", base_url),
            }
        )
    return actors


def parse_actor_name(html: str) -> str:
    soup = _soup(html)
    node = soup.select_one("span.actor-section-name")
    if node is not None:
        return re.sub(r"\s*\d+\s*(?:部影片|movies?)\s*$", "", _text(node)).strip()
    title = _text(soup.title)
    return re.split(r"\s*[|｜]\s*", title, maxsplit=1)[0].strip()
