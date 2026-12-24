"""「重新获取全部」查到哪了：中途被网站拦截或关了程序，下次点从没查过的接着来。"""
from __future__ import annotations

import time
from typing import Iterable, Set

from core.constants import METADATA_REFETCH_JSON_FILE
from infrastructure.persistence.repositories import JsonDocumentRepository

# 隔太久就当重新开始
RESUME_WITHIN_SECONDS = 7 * 24 * 3600


def blocked_seconds(error: BaseException | None) -> float:
    """插件报「被网站拦截」时会带 retry_after_seconds；不是这种错误返回 0。"""
    seen: Set[int] = set()
    while error is not None and id(error) not in seen:
        seen.add(id(error))
        try:
            seconds = float(getattr(error, "retry_after_seconds", 0) or 0)
        except (TypeError, ValueError):
            seconds = 0.0
        if seconds > 0:
            return seconds
        error = error.__cause__ or error.__context__
    return 0.0


class MetadataRefetchState:
    def __init__(self, storage: JsonDocumentRepository | None = None):
        self._storage = storage or JsonDocumentRepository(METADATA_REFETCH_JSON_FILE, "runs", root_type="dict")

    def done_ids(self, kind: str) -> Set[str]:
        run = self._storage.read_document()["runs"].get(kind)
        if not isinstance(run, dict) or time.time() - float(run.get("at") or 0) > RESUME_WITHIN_SECONDS:
            return set()
        return {str(item) for item in run.get("done") or []}

    def save(self, kind: str, done: Iterable[str]) -> None:
        ids = sorted({str(item) for item in done})

        def update(document):
            document["runs"][kind] = {"at": int(time.time()), "done": ids}
            return document

        self._storage.atomic_update_document(update)

    def clear(self, kind: str) -> None:
        def update(document):
            return document if document["runs"].pop(kind, None) is not None else None

        self._storage.atomic_update_document(update)
