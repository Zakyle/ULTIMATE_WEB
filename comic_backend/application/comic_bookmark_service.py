"""漫画书签：记下某一页，存在电脑上，各设备共用。

按漫画 id 存，预览库的漫画移到本地库后 id 不变，书签跟着过去。
"""
from __future__ import annotations

import time
from typing import Any, Dict, Iterable, List

from core.constants import COMIC_BOOKMARK_JSON_FILE
from infrastructure.persistence.repositories import JsonDocumentRepository

MAX_PER_COMIC = 500
MAX_PAGE = 100000
MAX_ID_LENGTH = 200


def _clean(items: Any) -> List[Dict[str, int]]:
    pages = {}
    for item in items if isinstance(items, list) else []:
        page = item.get("page") if isinstance(item, dict) else None
        if isinstance(page, int) and not isinstance(page, bool) and 1 <= page <= MAX_PAGE:
            pages[page] = {"page": page, "created_at": int(item.get("created_at") or 0)}
    return [pages[page] for page in sorted(pages)]


class ComicBookmarkService:
    def __init__(self, storage: JsonDocumentRepository | None = None):
        self._storage = storage or JsonDocumentRepository(COMIC_BOOKMARK_JSON_FILE, "bookmarks", root_type="dict")

    def list(self, comic_id: Any) -> List[Dict[str, int]]:
        return _clean(self._storage.read_document()["bookmarks"].get(str(comic_id or "").strip()))

    def set(self, comic_id: Any, page: Any, on: bool) -> List[Dict[str, int]]:
        """加或去掉一页的书签，返回这本漫画现在的全部书签（按页码排）。"""
        comic_id = str(comic_id or "").strip()
        if not comic_id or len(comic_id) > MAX_ID_LENGTH:
            raise ValueError("comic_id 无效")
        try:
            page = int(page)
        except (TypeError, ValueError):
            raise ValueError("page 无效") from None
        if not 1 <= page <= MAX_PAGE:
            raise ValueError("page 无效")
        result: List[Dict[str, int]] = []
        full = False

        def update(document: Dict[str, Any]) -> Dict[str, Any] | None:
            nonlocal result, full
            items = _clean(document["bookmarks"].get(comic_id))
            exists = any(item["page"] == page for item in items)
            if on and not exists:
                if len(items) >= MAX_PER_COMIC:
                    full = True
                    return None
                items.append({"page": page, "created_at": int(time.time() * 1000)})
            elif not on:
                items = [item for item in items if item["page"] != page]
            result = _clean(items)
            if result:
                document["bookmarks"][comic_id] = result
            else:
                document["bookmarks"].pop(comic_id, None)
            return document

        saved = self._storage.atomic_update_document(update)
        if full:
            raise ValueError(f"一本漫画最多 {MAX_PER_COMIC} 个书签")
        if not saved:
            raise RuntimeError("保存书签失败")
        return result

    def drop(self, comic_ids: Iterable[Any]) -> None:
        """漫画永久删除了，书签一起删。"""
        ids = {str(comic_id) for comic_id in comic_ids}
        if not ids.intersection(self._storage.read_document()["bookmarks"]):
            return

        def update(document: Dict[str, Any]) -> Dict[str, Any]:
            document["bookmarks"] = {key: value for key, value in document["bookmarks"].items() if key not in ids}
            return document

        self._storage.atomic_update_document(update)
