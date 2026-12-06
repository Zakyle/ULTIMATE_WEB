from __future__ import annotations

from typing import Any, Dict, List

from infrastructure.common.result import ServiceResult

from .comic_app_service import ComicAppService
from .video_app_service import VideoAppService


class DatabaseOrganizeService:
    """Unified database organize actions dispatcher by mode/action."""

    def __init__(self, comic_service: ComicAppService = None, video_service: VideoAppService = None):
        self._comic_service = comic_service or ComicAppService()
        self._video_service = video_service or VideoAppService()

    @staticmethod
    def _normalize_mode(raw_mode: str) -> str:
        mode = str(raw_mode or "").strip().lower()
        return "video" if mode == "video" else "comic"

    def get_options(self, mode: str) -> ServiceResult:
        normalized_mode = self._normalize_mode(mode)
        if normalized_mode == "comic":
            options: List[Dict[str, Any]] = [
                {
                    "action": "repair_cover",
                    "name": "修复封面",
                    "description": "修复封面路径并回写本地实际页数。",
                    "confirm_message": "将修复封面并同步页数，是否继续？",
                    "implemented": True,
                },
                {
                    "action": "deduplicate_by_title",
                    "name": "查重并移入回收站",
                    "description": "按清洗标题+章节信息查重，重复项移入回收站。",
                    "confirm_message": "将执行查重并把重复内容移入回收站，是否继续？",
                    "implemented": True,
                },
                {
                    "action": "enrich_local_metadata",
                    "name": "LOCAL补全信息",
                    "description": "为还没补全过的本地漫画按标题联网（E-Hentai 等）匹配，补来源链接、评分、作者和分类 / 语言标签；对不上的跳过。",
                    "confirm_message": "将按标题联网补全还没补全过的本地漫画信息，是否继续？",
                    "implemented": True,
                },
                {
                    "action": "refetch_local_metadata",
                    "name": "按标题重新获取全部本地漫画",
                    "description": "已补全过的也重新匹配：更新来源链接和评分，补空着的作者、日文标题和系列。",
                    "confirm_message": (
                        "将按标题逐本联网重新匹配全部本地漫画（每本间隔约 0.5 秒，漫画多时要几分钟）。\n\n"
                        "来源链接和评分会被更新；作者、日文标题、系列只在本地为空时补，不覆盖已有内容。"
                        "标题对不上的漫画保持原样，不会补错。是否继续？"
                    ),
                    "implemented": True,
                },
                {
                    "action": "normalize_names",
                    "name": "整理作者名和标签",
                    "description": "作者「[名字 (别名)]」拆成名字和别名；标签去掉「1. 」「2. 」序号，去掉后同名的标签会合并。",
                    "confirm_message": "将改写本地库漫画的作者名，并重命名 / 合并带序号的标签，是否继续？",
                    "implemented": True,
                },
                {
                    "action": "refresh_persisted_metadata",
                    "name": "修复存储信息（搬家 / 升级后用）",
                    "description": "不联网、不改内容。为本地库和预览库补齐存储位置、来源平台和展示配置；搬过数据目录、从旧版本升级，或封面显示不对时跑一次。",
                    "confirm_message": "将为本地库和预览库的漫画补齐存储位置、来源平台和展示配置。不联网，不会改动标题、作者、标签等内容，可以重复执行。是否继续？",
                    "implemented": True,
                },
            ]
        else:
            options = [
                {
                    "action": "deduplicate_by_code",
                    "name": "查重并移入回收站",
                    "description": "按视频 code 查重，重复项移入回收站。",
                    "confirm_message": "将执行视频 code 查重并把重复内容移入回收站，是否继续？",
                    "implemented": True,
                },
                {
                    "action": "enrich_local_metadata",
                    "name": "LOCAL补全信息",
                    "description": "为 LOCAL 视频按协议声明的搜索平台顺序补全标题、作者、标签与预览资源。",
                    "confirm_message": "将联网补全 LOCAL 视频信息，是否继续？",
                    "implemented": True,
                },
                {
                    "action": "refetch_local_metadata",
                    "name": "按番号重新获取全部本地视频",
                    "description": "已补全过的也重新获取：去掉男优、补 JavDB 评分，并更新标题、片商、标签和预览资源。",
                    "confirm_message": (
                        "将按番号逐个联网重新获取全部本地视频的信息（每个间隔约 1.5 秒，视频多时要几分钟）。\n\n"
                        "会用远端数据覆盖标题、演员、片商、系列和标签，手动改过的这些字段会被覆盖；"
                        "版本标签和自评不受影响。远端没获取到的视频保持原样。\n\n"
                        "JavDB Cookie 失效时，需要登录才能看的影片（无码、FC2 等）会获取不到，建议先更新 Cookie。是否继续？"
                    ),
                    "implemented": True,
                },
                {
                    "action": "refresh_persisted_metadata",
                    "name": "修复存储信息（搬家 / 升级后用）",
                    "description": "不联网、不改内容。为本地库和预览库补齐存储位置、来源平台和封面比例；搬过数据目录、从旧版本升级，或封面比例显示不对时跑一次。",
                    "confirm_message": "将为本地库和预览库的视频补齐存储位置、来源平台和封面比例。不联网，不会改动标题、演员、标签等内容，可以重复执行。是否继续？",
                    "implemented": True,
                },
            ]

        return ServiceResult.ok(
            {
                "mode": normalized_mode,
                "options": options,
            },
            "Organize options fetched",
        )

    @staticmethod
    def _summary_for_repair_cover(data: Dict[str, Any]) -> str:
        home = (data or {}).get("home") or {}
        rec = (data or {}).get("recommendation") or {}
        updated_cover_paths = int(home.get("updated_cover_paths", 0)) + int(rec.get("updated_cover_paths", 0))
        rewritten_pages = int(home.get("rewritten_total_pages", 0))
        return f"修复封面完成：修复封面 {updated_cover_paths}，回写页数 {rewritten_pages}"

    def run(self, mode: str, action: str) -> ServiceResult:
        normalized_mode = self._normalize_mode(mode)
        normalized_action = str(action or "").strip().lower()

        if normalized_mode == "video":
            if normalized_action == "deduplicate_by_code":
                return self._video_service.organize_deduplicate_by_code()
            if normalized_action == "enrich_local_metadata":
                return self._video_service.organize_enrich_local_metadata()
            if normalized_action == "refetch_local_metadata":
                return self._video_service.organize_enrich_local_metadata(force=True)
            if normalized_action == "refresh_persisted_metadata":
                return self._video_service.organize_refresh_persisted_metadata()
            return ServiceResult.error(f"不支持的视频整理动作: {normalized_action}")

        if normalized_action == "repair_cover":
            result = self._comic_service.organize_database_v2()
            if result.success:
                data = result.data if isinstance(result.data, dict) else {}
                if "summary" not in data:
                    data["summary"] = self._summary_for_repair_cover(data)
                result.data = data
            return result

        if normalized_action == "deduplicate_by_title":
            return self._comic_service.organize_deduplicate_by_title()

        if normalized_action == "enrich_local_metadata":
            return self._comic_service.organize_enrich_local_metadata()

        if normalized_action == "refetch_local_metadata":
            return self._comic_service.organize_enrich_local_metadata(force=True)

        if normalized_action == "refresh_persisted_metadata":
            return self._comic_service.organize_refresh_persisted_metadata()

        if normalized_action == "normalize_names":
            return self._comic_service.organize_normalize_names()

        return ServiceResult.error(f"不支持的整理动作: {normalized_action}")
