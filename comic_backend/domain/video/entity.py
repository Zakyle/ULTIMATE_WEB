"""
视频实体
"""

from dataclasses import dataclass, field
from typing import Any, Dict, List, Optional
from domain.base.entity import BaseContent
from core.enums import ContentType
from core.score_scale import normalize_score


@dataclass
class Video(BaseContent):
    content_type: ContentType = ContentType.VIDEO
    
    code: str = ""
    date: str = ""
    series: str = ""
    magnets: List[dict] = field(default_factory=list)
    thumbnail_images: List[str] = field(default_factory=list)
    preview_video: str = ""
    cover_path_local: str = ""
    thumbnail_images_local: List[str] = field(default_factory=list)
    local_cover_thumbnail_index: int = -1
    local_cover_asset_version: str = ""
    preview_video_local: str = ""
    local_video_path: str = ""
    local_source_path: str = ""
    local_asset_dir_name: str = ""
    local_source_filename: str = ""
    source_origin: str = ""
    source_updated_time: str = ""
    local_metadata_enriched: bool = False
    # 远端来源页（如 JavDB 详情页），拿到过平台详情时记下，详情页据此给出跳转
    source_page_url: str = ""
    # 来源站自己的评分（JavDB 为 0~5 分）和评分人数，首页卡片封面上展示；0 表示没拿到
    source_rating: float = 0.0
    source_rating_count: int = 0
    # 我的使用数据：点开详情的次数、累计实际播放秒数、最后一次点开时间（综合评分用）
    view_count: int = 0
    watch_seconds: int = 0
    last_view_time: str = ""
    # 版本标签（LTX去码 / 普通去码 / 无码）的手动设置；None = 按本地文件名自动识别
    version_badges: Optional[List[str]] = None
    actor_refs: List[Dict[str, Any]] = field(default_factory=list)
    # 分类：空 = 影片，general = 普通视频（不联网、按文件夹浏览），见 application/video_kind.py
    video_kind: str = ""
    library_folder: str = ""
    # 时长（秒）和显示尺寸，普通视频的筛选、排序用
    media_duration: float = 0.0
    media_width: int = 0
    media_height: int = 0
    # 文件大小（字节）；media_parts：大小和时长是按几个分P算的，数量变了要重算
    media_size: int = 0
    media_parts: int = 0

    @property
    def actors(self) -> List[str]:
        return self._actors
    
    @actors.setter
    def actors(self, value: List[str]):
        self._actors = BaseContent._normalize_unique_values(value or [])
    
    _actors: List[str] = field(default_factory=list, repr=False)
    
    @classmethod
    def from_dict(cls, data: dict) -> "Video":
        return cls(
            id=data.get("id", ""),
            title=data.get("title", ""),
            title_jp=data.get("title_jp", ""),
            creator=data.get("creator", "") or "",
            desc=data.get("desc", ""),
            cover_path=data.get("cover_path", ""),
            total_units=data.get("total_units", 0),
            current_unit=data.get("current_unit", 1),
            score=normalize_score(data.get("score")),
            tag_ids=BaseContent._normalize_unique_values(data.get("tag_ids") or []),
            list_ids=BaseContent._normalize_unique_values(data.get("list_ids") or []),
            create_time=data.get("create_time", ""),
            last_access_time=data.get("last_access_time", ""),
            is_deleted=data.get("is_deleted", False),
            platform=data.get("platform", ""),
            plugin_id=data.get("plugin_id", ""),
            plugin_name=data.get("plugin_name", ""),
            display=dict(data.get("display") or {}),
            storage_path_relative=data.get("storage_path_relative", ""),
            storage_path_kind=data.get("storage_path_kind", ""),
            custom_order=BaseContent._normalize_custom_order(data.get("custom_order")),
            content_type=ContentType.VIDEO,
            code=data.get("code", ""),
            date=data.get("date", ""),
            series=data.get("series", ""),
            magnets=data.get("magnets", []),
            thumbnail_images=data.get("thumbnail_images", []),
            preview_video=data.get("preview_video", ""),
            cover_path_local=data.get("cover_path_local", ""),
            thumbnail_images_local=data.get("thumbnail_images_local", []),
            local_cover_thumbnail_index=(
                int(data.get("local_cover_thumbnail_index"))
                if data.get("local_cover_thumbnail_index") is not None
                else -1
            ),
            local_cover_asset_version=data.get("local_cover_asset_version", ""),
            preview_video_local=data.get("preview_video_local", ""),
            local_video_path=data.get("local_video_path", ""),
            local_source_path=data.get("local_source_path", ""),
            local_asset_dir_name=data.get("local_asset_dir_name", ""),
            local_source_filename=data.get("local_source_filename", ""),
            source_origin=data.get("source_origin", ""),
            source_updated_time=data.get("source_updated_time", ""),
            local_metadata_enriched=bool(data.get("local_metadata_enriched", False)),
            source_page_url=str(data.get("source_page_url", "") or ""),
            source_rating=normalize_source_rating(data.get("source_rating")),
            source_rating_count=normalize_source_rating_count(data.get("source_rating_count")),
            view_count=normalize_source_rating_count(data.get("view_count")),
            watch_seconds=normalize_source_rating_count(data.get("watch_seconds")),
            last_view_time=str(data.get("last_view_time", "") or ""),
            version_badges=_normalize_version_badges(data.get("version_badges")),
            actor_refs=[
                dict(item or {})
                for item in (data.get("actor_refs") or [])
                if isinstance(item, dict)
            ],
            video_kind=str(data.get("video_kind", "") or ""),
            library_folder=str(data.get("library_folder", "") or ""),
            media_duration=float(data.get("media_duration") or 0),
            media_width=int(data.get("media_width") or 0),
            media_height=int(data.get("media_height") or 0),
            media_size=int(data.get("media_size") or 0),
            media_parts=int(data.get("media_parts") or 0),
            _actors=BaseContent._normalize_unique_values(data.get("actors") or [])
        )
    
    def to_dict(self) -> dict:
        base_dict = super().to_dict()
        base_dict.update({
            "platform": self.platform,
            "plugin_id": self.plugin_id,
            "plugin_name": self.plugin_name,
            "display": dict(self.display or {}),
            "storage_path_relative": self.storage_path_relative,
            "storage_path_kind": self.storage_path_kind,
            "code": self.code,
            "date": self.date,
            "series": self.series,
            "magnets": self.magnets,
            "thumbnail_images": self.thumbnail_images,
            "preview_video": self.preview_video,
            "cover_path_local": self.cover_path_local,
            "thumbnail_images_local": self.thumbnail_images_local,
            "local_cover_thumbnail_index": (
                int(self.local_cover_thumbnail_index)
                if self.local_cover_thumbnail_index is not None
                else -1
            ),
            "local_cover_asset_version": self.local_cover_asset_version,
            "preview_video_local": self.preview_video_local,
            "local_video_path": self.local_video_path,
            "local_source_path": self.local_source_path,
            "local_asset_dir_name": self.local_asset_dir_name,
            "local_source_filename": self.local_source_filename,
            "source_origin": self.source_origin,
            "source_updated_time": self.source_updated_time,
            "local_metadata_enriched": bool(self.local_metadata_enriched),
            "source_page_url": self.source_page_url,
            "source_rating": self.source_rating,
            "source_rating_count": self.source_rating_count,
            "view_count": self.view_count,
            "watch_seconds": self.watch_seconds,
            "last_view_time": self.last_view_time,
            "version_badges": None if self.version_badges is None else list(self.version_badges),
            "actor_refs": [
                dict(item or {})
                for item in (self.actor_refs or [])
                if isinstance(item, dict)
            ],
            "video_kind": self.video_kind,
            "library_folder": self.library_folder,
            "media_duration": self.media_duration,
            "media_width": self.media_width,
            "media_height": self.media_height,
            "media_size": self.media_size,
            "media_parts": self.media_parts,
            "actors": self._actors
        })
        return base_dict
    


# 视频的 creator 字段表示「片商」（制作商），不再用第一位演员代替；演员只看 actors。
VIDEO_MAKER_DETAIL_KEYS = ("maker", "studio", "publisher", "label")


def _normalize_version_badges(value: Any) -> Optional[List[str]]:
    # 延迟导入：规则放在 application 层，实体只负责存
    from application.video_name_badges import normalize_version_badges

    return normalize_version_badges(value)


def normalize_source_rating(value: Any) -> float:
    try:
        rating = round(float(value or 0), 2)
    except (TypeError, ValueError):
        return 0.0
    return rating if 0 < rating <= 5 else 0.0


def normalize_source_rating_count(value: Any) -> int:
    try:
        count = int(float(value or 0))
    except (TypeError, ValueError):
        return 0
    return max(count, 0)


def video_source_rating_from_detail(detail: Any) -> tuple:
    """从插件详情里取来源站评分 (rating 0~5, 评分人数)；没有时返回 (0.0, 0)。"""
    if not isinstance(detail, dict):
        return 0.0, 0
    rating = normalize_source_rating(detail.get("rating"))
    if not rating:
        return 0.0, 0
    return rating, normalize_source_rating_count(detail.get("rating_count"))


def apply_source_rating_from_detail(entity: Any, detail: Any) -> bool:
    """把详情里的来源站评分写到实体上，有变化返回 True。"""
    if entity is None or not hasattr(entity, "source_rating"):
        return False
    rating, count = video_source_rating_from_detail(detail)
    if not rating:
        return False
    if rating == entity.source_rating and count == entity.source_rating_count:
        return False
    entity.source_rating = rating
    entity.source_rating_count = count
    return True


def video_maker_from_detail(detail: Any) -> str:
    """从插件返回的影片详情里取片商；没有片商时返回空字符串（不要回退到演员）。"""
    if not isinstance(detail, dict):
        return ""
    for key in VIDEO_MAKER_DETAIL_KEYS:
        value = str(detail.get(key) or "").strip()
        if value:
            return value
    return ""
