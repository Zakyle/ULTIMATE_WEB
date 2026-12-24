"""视频看到第几秒，存在电脑上，各设备共用。

键由网页定：`video:<视频 id>:<第几集>`、预览库的 `video_recommendation:…` 等，这里只当字符串存。
看完或回到开头记 0（不删），别的设备据此清掉自己那份旧的。
legacy：以前只存在各设备本机的进度，第一次传上来的。不知道是什么时候看的，只在没有正式记录时采用，互相之间取看得更远的。
"""
from __future__ import annotations

import math
import time
from typing import Any, Dict, Iterable

from core.constants import PLAYBACK_POSITION_JSON_FILE
from infrastructure.persistence.repositories import JsonDocumentRepository

MAX_POSITIONS = 3000
MAX_KEY_LENGTH = 300


class PlaybackPositionService:
    def __init__(self, storage: JsonDocumentRepository | None = None):
        self._storage = storage or JsonDocumentRepository(PLAYBACK_POSITION_JSON_FILE, "positions", root_type="dict")

    def get(self, keys: Iterable[Any]) -> Dict[str, Dict[str, Any]]:
        positions = self._storage.read_document()["positions"]
        return {str(key): dict(positions[str(key)]) for key in keys if isinstance(positions.get(str(key)), dict)}

    def all(self) -> Dict[str, Dict[str, Any]]:
        return self._storage.read_document()["positions"]

    def save(self, key: Any, seconds: Any, *, legacy: bool = False) -> Dict[str, Any]:
        """返回存下来的那条（legacy 没被采用时是原有的）。"""
        key = str(key or "").strip()
        if not key or len(key) > MAX_KEY_LENGTH:
            raise ValueError("key 无效")
        try:
            value = float(seconds)
        except (TypeError, ValueError):
            raise ValueError("seconds 无效") from None
        if not math.isfinite(value) or value < 0:
            raise ValueError("seconds 无效")
        entry: Dict[str, Any] = {"seconds": int(value), "updated_at": int(time.time() * 1000)}
        if legacy:
            entry["legacy"] = True
        result: Dict[str, Any] = {}

        def update(document: Dict[str, Any]) -> Dict[str, Any] | None:
            positions = document["positions"]
            old = positions.get(key)
            if legacy and isinstance(old, dict) and (not old.get("legacy") or int(old.get("seconds") or 0) >= entry["seconds"]):
                result.update(old)
                return document
            positions[key] = entry
            if len(positions) > MAX_POSITIONS:
                newest = sorted(positions.items(), key=lambda item: item[1].get("updated_at") or 0, reverse=True)
                document["positions"] = dict(newest[:MAX_POSITIONS])
            result.update(entry)
            return document

        if not self._storage.atomic_update_document(update):
            raise RuntimeError("保存播放进度失败")
        return result