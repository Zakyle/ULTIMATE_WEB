from typing import Any, List, Dict, Set
from concurrent.futures import ThreadPoolExecutor, as_completed
import os
import time
import requests
from PIL import Image
from io import BytesIO
from domain.author import AuthorSubscription, AuthorRepository
from infrastructure.persistence.repositories import AuthorJsonRepository
from infrastructure.persistence.repositories.comic_repository_impl import ComicJsonRepository
from infrastructure.persistence.repositories.recommendation_repository_impl import RecommendationJsonRepository
from infrastructure.common.result import ServiceResult
from infrastructure.logger import app_logger, error_logger
from core.utils import get_current_time, generate_id
from core.constants import CACHE_ROOT_DIR
from core.runtime_profile import is_third_party_enabled, get_runtime_profile
from application.author_search_terms import (
    collect_aliases,
    discover_tag,
    merge_albums,
    normalize_search_name,
    split_terms,
    dedupe,
)
from application.author_work_versions import describe_version, language_name, merge_versions, search_title
from application.comic_library_match import local_comic_keys, remote_work_keys
from application.base.content_app_service import BaseCreatorAppService
from core.enums import ContentType
from protocol.gateway import get_protocol_gateway
from protocol.platform_meta import split_prefixed_id


class AuthorAppService(BaseCreatorAppService):
    _third_party_disabled_message: str = "当前运行模式未启用第三方集成"
    _entity_name: str = "作者"
    _content_type: ContentType = ContentType.COMIC
    _max_search_name_length: int = 200
    # 语言版本的查找结果存多久；网站上删掉的作品靠它过期后更新
    _version_cache_seconds: int = 30 * 24 * 3600
    # 每搜一页，最多按标题单独查几部（每部约 2 秒）
    _max_title_lookups: int = 10
    
    def __init__(self, author_repo: AuthorRepository = None):
        self._author_repo = author_repo or AuthorJsonRepository()
        self._comic_repo = ComicJsonRepository()
        self._recommendation_repo = RecommendationJsonRepository()

    @classmethod
    def _get_external_api(cls):
        if not is_third_party_enabled():
            raise RuntimeError(
                f"{cls._third_party_disabled_message}: {get_runtime_profile()}"
            )
        from protocol import adapter_api as external_api
        return external_api

    @classmethod
    def _get_search_platform_descriptors(cls) -> List[Dict]:
        descriptors: List[Dict] = []
        try:
            gateway = get_protocol_gateway()
            for manifest in gateway.list_manifests(media_type="comic", capability="catalog.search"):
                adapter_name = str(manifest.config_key or manifest.plugin_id or "").strip()
                if not adapter_name:
                    continue

                identity = dict(getattr(manifest, "identity", {}) or {})
                platform_label = str(identity.get("platform_label") or "").strip()
                if not platform_label:
                    for alias in getattr(manifest, "identity_aliases", []) or []:
                        alias_value = str(alias or "").strip()
                        if alias_value:
                            platform_label = alias_value.upper()
                            break
                if not platform_label:
                    continue

                descriptors.append(
                    {
                        "plugin_id": manifest.plugin_id,
                        "platform": platform_label,
                        "adapter_name": adapter_name,
                        "order": getattr(manifest, "order", 100),
                    }
                )
        except Exception as e:
            error_logger.error(f"加载作者搜索平台协议失败: {e}")
        return descriptors

    def _is_stale(self, author: AuthorSubscription) -> bool:
        """搜索要好几秒，期间用户可能取消了订阅或改了搜索用名，这时不能再拿旧数据写回去。"""
        current = self._author_repo.get_by_id(author.id)
        return not current or current.search_name != author.search_name

    def _library_aliases(self) -> Dict[str, List[str]]:
        items = []
        for repo, _source in self._library_presence_repos():
            try:
                items.extend(repo.get_all())
            except Exception as e:
                error_logger.error(f"读取作者别名失败: {e}")
        return collect_aliases(items)

    @staticmethod
    def _terms_of(name: str, search_name: str, aliases: List[str]) -> List[str]:
        return split_terms(search_name) or dedupe([name, *aliases])

    def _resolve_search_terms(self, creator_name: str) -> List[str]:
        """订阅里填了搜索用名就用它，否则用作者名和库里的别名。"""
        author = self._author_repo.get_by_name(creator_name)
        search_name = author.search_name if author else ""
        aliases = [] if search_name else self._library_aliases().get(creator_name, [])
        return self._terms_of(creator_name, search_name, aliases)

    def _merge_works(self, current: List[Dict], incoming: List[Dict]) -> List[Dict]:
        """同一部作品有中文版就只留中文版，没有才留一个；后面几页翻到更合适的版本时替换前面的。"""
        return merge_versions(current, incoming)

    def _cached_versions(self, key: str):
        """(存着的作品列表, 是否还有效)"""
        cached = self._cache_manager.get_persistent(key, "author_versions")
        if not isinstance(cached, dict):
            return [], False
        return list(cached.get("albums") or []), time.time() - float(cached.get("at") or 0) < self._version_cache_seconds

    def _save_versions(self, key: str, albums: List[Dict], at: float = 0) -> None:
        self._cache_manager.set_persistent(key, {"at": at or time.time(), "albums": albums}, "author_versions")

    def _chinese_versions(self, external_api, adapter_name: str, term: str, page: int) -> List[Dict]:
        """这个标签下的中文版作品。

        作品多时中文版可能排在很后面，所以第一次全部拉下来存着；之后只看最新一页，接不上才重新拉。
        """
        key = f"author_chinese_{adapter_name}_{term.lower()}"
        known, valid = self._cached_versions(key)
        if valid and page > 1:
            return known

        def search(start: int, pages: int) -> Dict:
            return external_api.search_albums(
                f'{term} language:"chinese$"',
                page=start,
                max_pages=pages,
                adapter_name=adapter_name,
                fast_mode=pages == 1,
            )

        try:
            if valid:
                latest = search(1, 1)
                albums = latest.get("albums") or []
                known_ids = {album.get("album_id") for album in known}
                fresh = [album for album in albums if album.get("album_id") not in known_ids]
                if len(fresh) < len(albums) or not albums:
                    if fresh:
                        known = fresh + known
                        # 保留原来的时间，到期照样整个重拉
                        at = float(self._cache_manager.get_persistent(key, "author_versions").get("at") or 0)
                        self._save_versions(key, known, at)
                    return known
            result = search(1, 5)
            albums = list(result.get("albums") or [])
            if result.get("has_next"):
                albums.extend(search(6, 5).get("albums") or [])
            self._save_versions(key, albums)
            return albums
        except Exception as e:
            # 只影响挑版本，翻到后面的页时还会再换
            error_logger.error(f"在平台 {adapter_name} 查找「{term}」的中文版失败: {e}")
            return known

    def _lookup_by_title(self, external_api, creator_name: str, works: List[Dict], partial_terms: Dict) -> List[Dict]:
        """只找到英语或其他语言版本的作品，按标题单独查一次有没有中文版或原版。"""
        found: List[Dict] = []
        searched = 0
        for work in works:
            adapter_name, partial = partial_terms.get(work.get("platform"), ("", {}))
            term = partial.get(work.get("id"))
            title = search_title(work.get("title"))
            if work["version"]["lang"] not in ("en", "other") or not term or len(title) < 2:
                continue
            key = f"author_title_{adapter_name}_{term.lower()}_{title.lower()}"
            albums, valid = self._cached_versions(key)
            if not valid:
                if searched >= self._max_title_lookups:
                    continue
                searched += 1
                try:
                    albums = external_api.search_albums(
                        f'{term} "{title}"', page=1, max_pages=1, adapter_name=adapter_name, fast_mode=True
                    ).get("albums") or []
                except Exception as e:
                    error_logger.error(f"在平台 {adapter_name} 按标题查找「{title}」失败: {e}")
                    continue
                self._save_versions(key, albums)
            found.extend(self._build_work(creator_name, work["platform"], album) for album in albums)
        return found

    def _search_platform(self, external_api, adapter_name: str, terms: List[str], page: int, max_pages: int) -> Dict:
        """在一个平台上逐个词搜索并合并；日文名认出罗马字标签后，用标签补搜一遍。"""
        queue = list(terms)
        known = {term.lower() for term in queue}
        batches: List[List[Dict]] = []
        # 没看全的标签搜索：{作品编号: 标签}，这些作品可能还有别的语言版本排在后面
        partial: Dict[str, str] = {}
        chinese: List[Dict] = []
        has_next = False
        failed = False
        for term in queue:  # 认出来的标签会接在后面
            try:
                result = external_api.search_albums(
                    term,
                    page=page,
                    max_pages=max_pages,
                    adapter_name=adapter_name,
                    fast_mode=True,
                )
            except Exception as e:
                failed = True
                error_logger.error(f"在平台 {adapter_name} 搜索「{term}」失败: {e}")
                continue
            albums = result.get("albums") or []
            term_has_next = bool(result.get("has_next", False))
            has_next = has_next or term_has_next
            batches.append(albums)
            # 一页就看全了的不用再找
            tagged = any(str(tag).startswith("language:") for album in albums for tag in album.get("raw_tags") or [])
            if term_has_next and tagged and ":" in term and "language:" not in term.lower():
                chinese.extend(self._chinese_versions(external_api, adapter_name, term, page))
                for album in albums:
                    partial.setdefault(str(album.get("album_id", "")), term)
            tag = self._tag_for_term(adapter_name, term, albums)
            if tag and tag.lower() not in known:
                known.add(tag.lower())
                queue.append(tag)
        return {
            "albums": merge_albums(batches) if batches else [],
            "chinese": chinese,
            "partial": partial,
            "has_next": has_next,
            "failed": failed,
        }

    def _tag_for_term(self, adapter_name: str, term: str, albums: List[Dict]) -> str:
        """记住认出来的标签：翻到后面几页、或标题命中的本子被删掉时，仍然用同一个标签。"""
        if ":" in term:
            return ""
        cache_key = f"author_tag_{adapter_name}_{term.lower()}"
        tag = discover_tag(term, albums)
        if tag:
            self._cache_manager.set_persistent(cache_key, tag, "author_tag")
            return tag
        return str(self._cache_manager.get_persistent(cache_key, "author_tag") or "")

    def _sync_author_latest_work(self, author: AuthorSubscription, works: List[Dict]) -> None:
        if self._is_stale(author):
            return
        self._sync_latest_work(self._author_repo, author, works)
    
    def _search_works(self, creator_name: str, page: int = 1, max_pages: int = 1) -> Dict:
        """搜索作者作品 - 支持分页
        
        Args:
            creator_name: 作者名称
            page: 起始页码
            max_pages: 最大搜索页数
            
        Returns:
            Dict: {
                "works": List[Dict],  # 作品列表
                "has_more": bool,     # 是否还有更多
                "page": int,          # 当前页码
                "failed": bool,       # 没有一个平台查成功
                "raw_ids": List[str]  # 合并语言版本之前的全部编号，新的在前，检查更新用
            }
        """
        works = []
        raw_ids = []
        has_more = False
        searched_any = False
        
        try:
            external_api = self._get_external_api()
            terms = self._resolve_search_terms(creator_name)
            platforms_to_search = self._get_search_platform_descriptors()
            platform_albums = {}
            lookup_works = []
            partial_terms = {}
            max_result_count = 0
            
            for descriptor in platforms_to_search:
                try:
                    plat = str(descriptor.get("platform") or "").strip()
                    adapter_name = str(descriptor.get("adapter_name") or "").strip()
                    if not plat or not adapter_name:
                        continue
                    result = self._search_platform(external_api, adapter_name, terms, page, max_pages)
                    albums = result["albums"]
                    searched_any = searched_any or bool(albums) or not result["failed"]
                    has_more = has_more or result["has_next"]
                    lookup_works.extend(self._build_work(creator_name, plat, album) for album in result["chinese"])
                    partial_terms[plat] = (adapter_name, result["partial"])
                    
                    if albums:
                        platform_albums[plat] = albums
                        if len(albums) > max_result_count:
                            max_result_count = len(albums)
                except Exception as e:
                    error_logger.error(f"搜索作者 {creator_name} 在平台 {plat} 的作品失败: {e}")
                    continue
            
            for i in range(max_result_count):
                for descriptor in platforms_to_search:
                    plat = str(descriptor.get("platform") or "").strip()
                    if plat in platform_albums and i < len(platform_albums[plat]):
                        works.append(self._build_work(creator_name, plat, platform_albums[plat][i]))

            raw_ids = [work["id"] for work in works]
            works = merge_versions([], works, lookup_works)
            originals = self._lookup_by_title(external_api, creator_name, works, partial_terms)
            if originals:
                works = merge_versions(works, [], originals)

        except Exception as e:
            error_logger.error(f"搜索作者 {creator_name} 作品失败: {e}")
        
        return {
            "works": works,
            "has_more": has_more,
            "page": page,
            "failed": not searched_any,
            "raw_ids": raw_ids
        }

    def _build_work(self, creator_name: str, plat: str, album: Dict) -> Dict:
        work_id = str(album.get("album_id", ""))
        cover_url = album.get("cover_url", "")
        if os.path.exists(os.path.join(self._get_cover_cache_dir(plat), f"{work_id}.jpg")):
            cover_url = self._build_cover_url(work_id, plat)
        return {
            "id": work_id,
            "title": album.get("title", ""),
            "author": creator_name,
            "cover_url": cover_url,
            "pages": album.get("pages", 0),
            "language": language_name(album),
            "date": str(album.get("date") or ""),
            "has_detail": False,
            "is_new": True,
            "platform": plat,
            "version": describe_version(album),
        }
    
    def _library_presence_repos(self):
        return [
            (self._comic_repo, "local"),
            (self._recommendation_repo, "preview"),
        ]

    @staticmethod
    def _manifest_presence_scope(manifest, fallback: str = "") -> str:
        plugin_id = str(getattr(manifest, "plugin_id", "") or "").strip().lower() if manifest is not None else ""
        return plugin_id or str(fallback or "").strip().lower()

    def _build_library_presence_index(self) -> Dict[str, List[Dict[str, str]]]:
        """本地文件夹导入的没有网站编号，另外按来源页和标题认；预览库只认编号。"""
        index = super()._build_library_presence_index()
        try:
            comics = self._comic_repo.get_all() or []
        except Exception as e:
            error_logger.error(f"读取本地漫画用于订阅标注失败: {e}")
            return index
        for comic in comics:
            comic_id = str(getattr(comic, "id", "") or "").strip()
            if not comic_id or getattr(comic, "is_deleted", False):
                continue
            for key in local_comic_keys(comic):
                index.setdefault(key, [{"source": "local", "id": comic_id}])
        return index

    def _entity_presence_keys(self, entity) -> List[str]:
        keys = super()._entity_presence_keys(entity)
        raw_id = str(getattr(entity, "id", "") or "").strip()
        if raw_id and not raw_id.upper().startswith("LOCAL"):
            try:
                platform, original_id, manifest = split_prefixed_id(raw_id, media_type="comic")
            except Exception:
                platform, original_id, manifest = "", "", None
            original_id = str(original_id or "").strip()
            scope = self._manifest_presence_scope(manifest, platform)
            if original_id and original_id != raw_id and scope:
                keys.append(f"pid:{scope}:{original_id}")
        return keys

    def _work_presence_keys(self, work: Dict[str, Any]) -> List[str]:
        keys = super()._work_presence_keys(work)
        work_id = str((work or {}).get("id", "") or "").strip()
        platform = str((work or {}).get("platform", "") or "").strip()
        if work_id and platform:
            try:
                from protocol.platform_meta import resolve_platform_manifest

                manifest = resolve_platform_manifest(platform, media_type="comic")
            except Exception:
                manifest = None
            scope = self._manifest_presence_scope(manifest, platform)
            if scope:
                keys.append(f"pid:{scope}:{work_id}")
        keys.extend(remote_work_keys(work or {}))
        return keys

    def _get_existing_content_ids(self) -> Set[str]:
        """获取已存在的漫画ID集合"""
        def _normalize_existing_id(raw_id: str) -> str:
            normalized_raw_id = str(raw_id or "").strip()
            if not normalized_raw_id:
                return ""
            _platform, original_id, _manifest = split_prefixed_id(
                normalized_raw_id,
                media_type="comic",
            )
            normalized_original_id = str(original_id or "").strip()
            return normalized_original_id or normalized_raw_id

        return self._collect_existing_content_ids(
            (
                (self._comic_repo, "主页"),
                (self._recommendation_repo, "推荐页"),
            ),
            normalize_existing_id=_normalize_existing_id,
        )
    
    def _download_cover(self, content_id: str, cover_url: str, platform: str) -> str:
        """下载作者作品封面"""
        if not cover_url:
            return ""

        platform_key = self._normalize_platform(platform)
        cache_dir = self._get_cover_cache_dir(platform_key)
        local_path = os.path.join(cache_dir, f"{content_id}.jpg")

        if os.path.exists(local_path):
            return self._build_cover_url(content_id, platform_key)
        
        try:
            headers = {
                'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36'
            }
            response = requests.get(cover_url, headers=headers, timeout=10)
            response.raise_for_status()
            
            os.makedirs(cache_dir, exist_ok=True)
            
            with Image.open(BytesIO(response.content)) as img:
                if img.mode in ('RGBA', 'P'):
                    img = img.convert('RGB')
                img.save(local_path, 'JPEG', quality=85)

            return self._build_cover_url(content_id, platform_key)
        except Exception as e:
            error_logger.error(f"下载作者作品封面失败 {content_id}: {e}")
            return cover_url
    
    def _get_cache_key_prefix(self) -> str:
        """获取缓存键前缀"""
        return "author_works"
    
    def get_all_authors(self) -> ServiceResult:
        """获取所有作者（主页+推荐页）"""
        try:
            author_set = set()
            
            comics = self._comic_repo.get_all()
            for comic in comics:
                if comic.author and comic.author.strip():
                    author_set.add(comic.author.strip())
            
            recommendations = self._recommendation_repo.get_all()
            for rec in recommendations:
                if rec.author and rec.author.strip():
                    author_set.add(rec.author.strip())
            
            subscribed_authors = self._author_repo.get_all()
            subscribed_author_names = {a.name for a in subscribed_authors}
            
            all_authors = []
            for name in sorted(author_set):
                is_subscribed = name in subscribed_author_names
                all_authors.append({
                    "name": name,
                    "is_subscribed": is_subscribed,
                    "subscription": next((a.to_dict() for a in subscribed_authors if a.name == name), None)
                })
            
            app_logger.info(f"获取所有作者成功，共 {len(all_authors)} 个")
            return ServiceResult.ok(all_authors)
        except Exception as e:
            error_logger.error(f"获取所有作者失败: {e}")
            return ServiceResult.error("获取所有作者失败")
    
    def get_subscription_list(self) -> ServiceResult:
        result = self._get_subscription_list_impl(self._author_repo)
        if result.success and result.data:
            aliases = self._library_aliases()
            for item in result.data:
                item["aliases"] = aliases.get(item["name"], [])
                item["search_terms"] = self._terms_of(item["name"], item["search_name"], item["aliases"])
        return result
    
    def subscribe_author(self, name: str, search_name: str = "") -> ServiceResult:
        normalized = normalize_search_name(search_name)
        if len(normalized) > self._max_search_name_length:
            return ServiceResult.error(self._search_name_too_long())
        result = self._subscribe_by_name_impl(
            self._author_repo,
            AuthorSubscription,
            name,
            "author",
        )
        if result.success and normalized:
            named = self.set_author_search_name(result.data["id"], normalized)
            if not named.success:
                return ServiceResult.error("已订阅，但搜索用名没有保存")
            result.data = named.data
        return result

    def _search_name_too_long(self) -> str:
        return f"搜索用名不能超过 {self._max_search_name_length} 个字"

    def unsubscribe_author(self, author_id: str) -> ServiceResult:
        author = self._author_repo.get_by_id(author_id)
        result = self._unsubscribe_by_id_impl(self._author_repo, author_id)
        if result.success and author and author.search_name:
            # 缓存是按搜索用名搜来的，取消订阅后这个名字不再生效
            self.clear_works_cache_impl(author.name)
        return result

    def set_author_search_name(self, author_id: str, search_name: str) -> ServiceResult:
        """设置搜索用名（空 = 恢复用作者名）。换了名字，旧的作品缓存和更新基线都作废。"""
        try:
            author = self._author_repo.get_by_id(author_id)
            if not author:
                return ServiceResult.error("订阅不存在")

            normalized = normalize_search_name(search_name)
            if len(normalized) > self._max_search_name_length:
                return ServiceResult.error(self._search_name_too_long())
            if normalized == author.name:
                normalized = ""
            if normalized == author.search_name:
                return ServiceResult.ok(author.to_dict(), "搜索用名没有变化")

            author.search_name = normalized
            author.last_check_time = ""
            author.last_work_id = ""
            author.last_work_title = ""
            author.new_work_count = 0
            if not self._author_repo.save(author):
                return ServiceResult.error("保存搜索用名失败")
            self.clear_works_cache_impl(author.name)
            return ServiceResult.ok(author.to_dict(), "已保存搜索用名")
        except Exception as e:
            error_logger.error(f"保存搜索用名失败: {e}")
            return ServiceResult.error("保存搜索用名失败")
    
    def check_author_updates(self, author_id: str = None) -> ServiceResult:
        try:
            if author_id:
                authors = [self._author_repo.get_by_id(author_id)]
                authors = [a for a in authors if a]
            else:
                authors = self._author_repo.get_all()
            
            if not authors:
                return ServiceResult.ok({"updated_authors": [], "total_new_works": 0})
            
            updated_authors = []
            total_new_works = 0
            authors_to_save = []
            
            for author in authors:
                try:
                    cache_key = f"{self._get_cache_key_prefix()}_{author.name}"
                    cached_works = self._cache_manager.get_persistent(cache_key, self._get_cache_key_prefix())
                    
                    search_result = self._search_works(author.name, page=1, max_pages=3)
                    works = search_result.get("works", [])
                    if self._is_stale(author):
                        continue

                    if not works:
                        failed = bool(search_result.get("failed"))
                        if not cached_works:
                            self._remember_empty_search(cache_key, failed)
                        if not failed:
                            author.update_check_info(
                                author.last_work_id, author.last_work_title, int(author.new_work_count or 0)
                            )
                            authors_to_save.append(author)
                        continue
                    
                    # 旧版本存的列表没有语言和上传日期，直接换成新的
                    mergeable = isinstance(cached_works, list) and bool(cached_works) and all(
                        isinstance(work, dict) and work.get("version") and "language" in work for work in cached_works
                    )
                    if mergeable:
                        works = self._merge_works(works, cached_works)
                    latest_work = works[0]
                    latest_work_id = latest_work.get("id", "")
                    latest_work_title = latest_work.get("title", "")
                    
                    # 合并语言版本后，列表第一部不一定是网站上最新的那条，所以单独记着上次看到的最新编号
                    raw_ids = search_result.get("raw_ids") or []
                    cached_meta = self._cache_manager.get_persistent(f"{cache_key}_meta", self._get_cache_key_prefix())
                    baseline_id = str((cached_meta or {}).get("seen_id") or "")
                    if not baseline_id and isinstance(cached_works, list) and cached_works and isinstance(cached_works[0], dict):
                        baseline_id = str(cached_works[0].get("id", "") or "")
                    if not baseline_id:
                        baseline_id = str(author.last_work_id or "")
                    fresh_ids = {
                        work["id"] for work in self._collect_new_works([{"id": raw_id} for raw_id in raw_ids], baseline_id)
                    }
                    # 只多了别的语言版本、显示的还是原来那部时，不算新作品
                    fresh_works = [work for work in works if work["id"] in fresh_ids]
                    new_count = len(fresh_works)
                    has_update = new_count > 0
                    if fresh_ids or not mergeable:
                        self._reset_works_cache(cache_key, works, seen_id=raw_ids[0] if raw_ids else "")

                    # 未读数累加：上次检查出的新作品还没看时，再次检查不能把它清零
                    author.update_check_info(
                        latest_work_id,
                        latest_work_title,
                        int(author.new_work_count or 0) + new_count,
                    )
                    authors_to_save.append(author)
                    
                    if has_update:
                        updated_authors.append({
                            "author": author.to_dict(),
                            "new_works": fresh_works[:20]
                        })
                        total_new_works += new_count
                        
                except Exception as e:
                    error_logger.error(f"检查作者 {author.name} 更新失败: {e}")
                    continue
            
            authors_to_save = [author for author in authors_to_save if not self._is_stale(author)]
            if authors_to_save:
                # 批量刷新合并为一次整库写，避免逐个订阅者重复写回
                if hasattr(self._author_repo, "save_many"):
                    self._author_repo.save_many(authors_to_save)
                else:
                    for author in authors_to_save:
                        self._author_repo.save(author)

            app_logger.info(f"检查作者更新完成，{len(updated_authors)} 个作者有更新，共 {total_new_works} 个新作品")
            return ServiceResult.ok({
                "updated_authors": updated_authors,
                "total_new_works": total_new_works
            })
        except Exception as e:
            error_logger.error(f"检查作者更新失败: {e}")
            return ServiceResult.error("检查作者更新失败")
    
    def _remember_empty_search(self, cache_key: str, failed: bool) -> None:
        """记下「搜过，没有作品」，订阅列表据此提示去填搜索用名。"""
        prefix = self._get_cache_key_prefix()
        self._cache_manager.set_persistent(cache_key, [], prefix)
        self._cache_manager.set_persistent(
            f"{cache_key}_meta",
            {"has_more": False, "next_page": 1, "all_fetched": True, "failed": failed},
            prefix,
        )

    def get_author_new_works(self, author_id: str) -> ServiceResult:
        try:
            author = self._author_repo.get_by_id(author_id)
            if not author:
                return ServiceResult.error("订阅不存在")
            
            works = []
            try:
                self._get_external_api()
                works = self._search_works(author.name, page=1, max_pages=3)["works"]
            except Exception as e:
                error_logger.error(f"搜索作者 {author.name} 作品失败: {e}")
            
            if not works:
                return ServiceResult.ok({"author": author.to_dict(), "new_works": []})
            
            new_works = []
            if not author.last_work_id:
                new_works = works[:5]
            else:
                found_last = False
                for work in works:
                    if work.get("id") == author.last_work_id:
                        found_last = True
                        break
                    new_works.append(work)
                
                if not found_last:
                    new_works = works[:5]
            
            if new_works:
                try:
                    external_api = self._get_external_api()
                    for work in new_works:
                        try:
                            detail = external_api.get_album_by_id(work["id"])
                            if detail and detail.get("albums"):
                                album = detail["albums"][0]
                                work["author"] = album.get("author", author.name)
                                work["cover_url"] = album.get("cover_url", "")
                                work["pages"] = album.get("pages", 0)
                        except Exception as e:
                            error_logger.error(f"获取作品 {work['id']} 详情失败: {e}")
                except Exception as e:
                    error_logger.error(f"获取作品详情失败: {e}")
            
            return ServiceResult.ok({
                "author": author.to_dict(),
                "new_works": new_works
            })
        except Exception as e:
            error_logger.error(f"获取作者新作品失败: {e}")
            return ServiceResult.error("获取作者新作品失败")
    
    def clear_author_new_count(self, author_id: str) -> ServiceResult:
        try:
            author = self._author_repo.get_by_id(author_id)
            if not author:
                return ServiceResult.error("订阅不存在")
            
            author.clear_new_count()
            self._author_repo.save(author)
            
            return ServiceResult.ok({"id": author_id}, "已清除")
        except Exception as e:
            error_logger.error(f"清除新作品计数失败: {e}")
            return ServiceResult.error("清除新作品计数失败")
    
    def get_author_works_paginated(
        self,
        author_id: str,
        offset: int = 0,
        limit: int = 5,
        cache_only: bool = False,
        force_refresh: bool = False
    ) -> ServiceResult:
        """分页获取作者作品"""
        try:
            author = self._author_repo.get_by_id(author_id)
            if not author:
                return ServiceResult.error("订阅不存在")
            
            if cache_only:
                result = self.get_cached_works_paginated_impl(author, offset, limit)
            else:
                result = self.get_works_paginated_impl(
                    author,
                    offset,
                    limit,
                    force_refresh=force_refresh
                )
            
            if result.success:
                data = result.data
                data["author"] = data.pop("creator")
                if int(offset or 0) == 0:
                    self._sync_author_latest_work(author, data.get("works", []))
            
            return result
        except Exception as e:
            error_logger.error(f"获取作者作品失败: {e}")
            return ServiceResult.error("获取作者作品失败")
    
    def search_author_works_by_name(self, author_name: str, offset: int = 0, limit: int = 5) -> ServiceResult:
        """根据作者名搜索作品（不需要订阅）"""
        result = self.search_works_by_name_impl(author_name, offset, limit)
        if result.success and int(offset or 0) == 0:
            author = self._author_repo.get_by_name(author_name)
            if author:
                self._sync_author_latest_work(author, (result.data or {}).get("works", []))
        return result
    
    def clear_author_cover_cache(self) -> ServiceResult:
        """清理作者作品封面缓存"""
        import shutil

        cleared_count = 0
        freed_size = 0

        try:
            if os.path.exists(CACHE_ROOT_DIR):
                for dirpath, _, filenames in os.walk(CACHE_ROOT_DIR):
                    for filename in filenames:
                        filepath = os.path.join(dirpath, filename)
                        try:
                            if os.path.isfile(filepath):
                                freed_size += os.path.getsize(filepath)
                                cleared_count += 1
                        except Exception:
                            continue
                shutil.rmtree(CACHE_ROOT_DIR, ignore_errors=True)
            os.makedirs(CACHE_ROOT_DIR, exist_ok=True)

            app_logger.info(f"清理作者封面缓存完成: 清理 {cleared_count} 个文件, 释放 {freed_size} 字节")
            return ServiceResult.ok({
                "cleared_count": cleared_count,
                "freed_size_bytes": freed_size,
                "freed_size_mb": round(freed_size / (1024 * 1024), 2)
            })
        except Exception as e:
            error_logger.error(f"清理作者封面缓存失败: {e}")
            return ServiceResult.error("清理作者封面缓存失败")
    
    def clear_author_works_cache(self, author_name: str = None) -> ServiceResult:
        """清理作者作品缓存"""
        return self.clear_works_cache_impl(author_name)
    
    def get_works_batch_detail(self, ids: List[str]) -> ServiceResult:
        try:
            external_api = self._get_external_api()
            works = []
            
            def fetch_single_detail(work_id):
                try:
                    detail = external_api.get_album_by_id(work_id)
                    if detail and detail.get("albums"):
                        album = detail["albums"][0]
                        return {
                            "id": str(album.get("album_id", "")),
                            "title": album.get("title", ""),
                            "author": album.get("author", ""),
                            "cover_url": album.get("cover_url", ""),
                            "pages": album.get("pages", 0),
                            "has_detail": True
                        }
                except Exception as e:
                    error_logger.error(f"获取作品 {work_id} 详情失败: {e}")
                
                return {
                    "id": work_id,
                    "title": "获取失败",
                    "author": "",
                    "cover_url": "",
                    "pages": 0,
                    "has_detail": False
                }
            
            with ThreadPoolExecutor(max_workers=5) as executor:
                future_to_id = {executor.submit(fetch_single_detail, work_id): work_id for work_id in ids}
                results = {}
                for future in as_completed(future_to_id):
                    work_id = future_to_id[future]
                    try:
                        results[work_id] = future.result()
                    except Exception as e:
                        error_logger.error(f"获取作品 {work_id} 详情失败: {e}")
                        results[work_id] = {
                            "id": work_id,
                            "title": "获取失败",
                            "author": "",
                            "cover_url": "",
                            "pages": 0,
                            "has_detail": False
                        }
                
                for work_id in ids:
                    works.append(results.get(work_id, {
                        "id": work_id,
                        "title": "获取失败",
                        "author": "",
                        "cover_url": "",
                        "pages": 0,
                        "has_detail": False
                    }))
            
            return ServiceResult.ok({"works": works})
        except Exception as e:
            error_logger.error(f"批量获取作品详情失败: {e}")
            return ServiceResult.error("批量获取作品详情失败")
