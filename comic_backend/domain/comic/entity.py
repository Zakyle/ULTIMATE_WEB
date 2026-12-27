from dataclasses import dataclass, field
from typing import List, Optional
from datetime import datetime

from domain.base.entity import BaseContent
from core.enums import ContentType
from core.score_scale import SCORE_SCALE, SCORE_SCALE_KEY, normalize_score


def _normalize_rating(value) -> Optional[float]:
    try:
        number = float(value)
    except (TypeError, ValueError):
        return None
    return round(number, 2) if 0 < number <= 5 else None


def _normalize_count(value) -> Optional[int]:
    if value is None or value == "":
        return None
    try:
        return max(0, int(float(value)))
    except (TypeError, ValueError):
        return None


def _normalize_badges(value) -> Optional[List[str]]:
    from application.comic_name_badges import normalize_comic_version_badges

    return normalize_comic_version_badges(value)


@dataclass
class Comic(BaseContent):
    content_type: ContentType = ContentType.COMIC
    import_source: str = ""
    storage_mode: str = ""
    soft_ref_locator: str = ""
    local_asset_dir_name: str = ""
    local_metadata_enriched: bool = False
    # 作者别名：导入时从「[社团 (作者)]」这类目录名的圆括号里提取
    author_alias: str = ""
    # 语义检索专用元数据（可由识图补全写入）：
    #   vibe    —— 整本的气质梗概，只喂向量
    #   catalog —— 收录速览 / 篇名清单，只喂关键词索引
    vibe: str = ""
    catalog: str = ""
    # 系列（原作）：空串时卡片 / 详情按标题里的「(原作)」自动识别，见 comic_title_parts
    series: str = ""
    # 远端来源（如 E-Hentai 画廊页）、来源评分（0~5，人数未知时 count 为 None）
    source_page_url: str = ""
    source_rating: Optional[float] = None
    source_rating_count: Optional[int] = None
    # 版本标签：None = 按标题自动识别；列表 = 手动设置（空列表 = 不显示），见 comic_name_badges
    version_badges: Optional[List[str]] = None
    # 首页综合评分用：点开详情的次数、阅读器里实际停留的秒数
    view_count: int = 0
    read_seconds: int = 0
    last_view_time: str = ""
    # 阅读状态：空 = 按页数推算；read / reading / unread 见 application/comic_reading_status.py
    read_mark: str = ""
    # 标题里的 [DL版] / [フルカラー] 已经转成过普通标签（只转一次，用户删掉标签后不会再加回来）
    title_marker_tags_applied: bool = False
    # 替换过文件就有：图片地址带上它，各设备不会再显示缓存的旧图
    source_version: str = ""

    @property
    def author(self) -> str:
        return self.creator
    
    @author.setter
    def author(self, value: str):
        self.creator = value
    
    @property
    def total_page(self) -> int:
        return self.total_units
    
    @total_page.setter
    def total_page(self, value: int):
        self.total_units = value
    
    @property
    def current_page(self) -> int:
        return self.current_unit
    
    @current_page.setter
    def current_page(self, value: int):
        self.current_unit = value
    
    @property
    def last_read_time(self) -> str:
        return self.last_access_time
    
    @last_read_time.setter
    def last_read_time(self, value: str):
        self.last_access_time = value
    
    @classmethod
    def from_dict(cls, data: dict) -> "Comic":
        return cls(
            id=data.get("id", ""),
            title=data.get("title", ""),
            title_jp=data.get("title_jp", ""),
            creator=data.get("author", data.get("creator", "")),
            desc=data.get("desc", ""),
            cover_path=data.get("cover_path", ""),
            total_units=data.get("total_page", data.get("total_units", 0)),
            current_unit=data.get("current_page", data.get("current_unit", 1)),
            score=normalize_score(data.get("score")),
            tag_ids=BaseContent._normalize_unique_values(data.get("tag_ids") or []),
            list_ids=BaseContent._normalize_unique_values(data.get("list_ids") or []),
            create_time=data.get("create_time", ""),
            last_access_time=data.get("last_read_time", data.get("last_access_time", "")),
            is_deleted=data.get("is_deleted", False),
            platform=data.get("platform", ""),
            plugin_id=data.get("plugin_id", ""),
            plugin_name=data.get("plugin_name", ""),
            display=dict(data.get("display") or {}),
            storage_path_relative=data.get("storage_path_relative", ""),
            storage_path_kind=data.get("storage_path_kind", ""),
            custom_order=BaseContent._normalize_custom_order(data.get("custom_order")),
            import_source=data.get("import_source", ""),
            storage_mode=data.get("storage_mode", ""),
            soft_ref_locator=data.get("soft_ref_locator", ""),
            local_asset_dir_name=data.get("local_asset_dir_name", ""),
            local_metadata_enriched=bool(data.get("local_metadata_enriched", False)),
            author_alias=str(data.get("author_alias") or "").strip(),
            vibe=str(data.get("vibe") or ""),
            catalog=str(data.get("catalog") or ""),
            series=str(data.get("series") or "").strip(),
            source_page_url=str(data.get("source_page_url") or "").strip(),
            source_rating=_normalize_rating(data.get("source_rating")),
            source_rating_count=_normalize_count(data.get("source_rating_count")),
            version_badges=_normalize_badges(data.get("version_badges")),
            view_count=_normalize_count(data.get("view_count")) or 0,
            read_seconds=_normalize_count(data.get("read_seconds")) or 0,
            last_view_time=str(data.get("last_view_time") or ""),
            read_mark=str(data.get("read_mark") or ""),
            title_marker_tags_applied=bool(data.get("title_marker_tags_applied", False)),
            source_version=str(data.get("source_version") or ""),
            content_type=ContentType.COMIC
        )
    
    def to_dict(self) -> dict:
        return {
            "id": self.id,
            "title": self.title,
            "title_jp": self.title_jp,
            "author": self.creator,
            "desc": self.desc,
            "cover_path": self.cover_path,
            "total_page": self.total_units,
            "current_page": self.current_unit,
            "score": normalize_score(self.score),
            SCORE_SCALE_KEY: SCORE_SCALE,
            "tag_ids": self.tag_ids,
            "list_ids": self.list_ids,
            "create_time": self.create_time,
            "last_read_time": self.last_access_time,
            "is_deleted": self.is_deleted,
            "platform": self.platform,
            "plugin_id": self.plugin_id,
            "plugin_name": self.plugin_name,
            "display": dict(self.display or {}),
            "storage_path_relative": self.storage_path_relative,
            "storage_path_kind": self.storage_path_kind,
            "custom_order": BaseContent._normalize_custom_order(self.custom_order),
            "import_source": self.import_source,
            "storage_mode": self.storage_mode,
            "soft_ref_locator": self.soft_ref_locator,
            "local_asset_dir_name": self.local_asset_dir_name,
            "local_metadata_enriched": bool(self.local_metadata_enriched),
            "author_alias": self.author_alias,
            "vibe": self.vibe,
            "catalog": self.catalog,
            "series": self.series,
            "source_page_url": self.source_page_url,
            "source_rating": self.source_rating,
            "source_rating_count": self.source_rating_count,
            "version_badges": list(self.version_badges) if self.version_badges is not None else None,
            "view_count": int(self.view_count or 0),
            "read_seconds": int(self.read_seconds or 0),
            "last_view_time": self.last_view_time,
            "read_mark": self.read_mark,
            "title_marker_tags_applied": bool(self.title_marker_tags_applied),
            "source_version": self.source_version,
        }

    def update_meta(self, meta: dict):
        super().update_meta(meta)
        if not isinstance(meta, dict):
            return
        if "vibe" in meta:
            self.vibe = str(meta.get("vibe") or "")
        if "catalog" in meta:
            self.catalog = str(meta.get("catalog") or "")
        if "author_alias" in meta:
            self.author_alias = str(meta.get("author_alias") or "").strip()
        if "series" in meta:
            self.series = str(meta.get("series") or "").strip()
        if "version_badges" in meta:
            raw = meta.get("version_badges")
            self.version_badges = None if raw in (None, "auto") else (_normalize_badges(raw) or [])
    
    def update_progress(self, page: int) -> bool:
        if 1 <= page <= self.total_units:
            from application.comic_reading_status import record_page

            record_page(self, page)
            self.last_access_time = datetime.now().strftime("%Y-%m-%dT%H:%M:%S")
            return True
        return False
