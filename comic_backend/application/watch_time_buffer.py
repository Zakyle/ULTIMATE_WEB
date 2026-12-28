"""观看时长先记在小文件里，攒一阵再并进视频库。

播放时每 20 秒左右报一次，以前每次都要把整个视频库（几 MB）重写一遍。
这里只存还没并进去的秒数，键是 `local:<视频 id>` / `preview:<视频 id>`。
"""
from __future__ import annotations

from typing import Any, Dict

from core.constants import WATCH_TIME_JSON_FILE
from infrastructure.persistence.repositories import JsonDocumentRepository


class WatchTimeBuffer:
    def __init__(self, storage: JsonDocumentRepository | None = None):
        self._storage = storage or JsonDocumentRepository(WATCH_TIME_JSON_FILE, "pending", root_type="dict")

    def pending(self) -> Dict[str, int]:
        pending = self._storage.read_document()["pending"]
        return {str(key): int(value) for key, value in pending.items() if isinstance(value, (int, float)) and value > 0}

    def add(self, key: str, seconds: int) -> int:
        """返回这个视频一共还有多少秒没并进库里。"""
        return self._change({key: int(seconds)})[key]

    def settle(self, merged: Dict[str, int]) -> None:
        """已经并进库里的减掉。"""
        self._change({key: -int(seconds) for key, seconds in merged.items()})

    def _change(self, deltas: Dict[str, int]) -> Dict[str, int]:
        left: Dict[str, int] = {}

        def update(document: Dict[str, Any]) -> Dict[str, Any]:
            pending = document["pending"]
            for key, delta in deltas.items():
                old = pending.get(key)
                left[key] = max(0, (int(old) if isinstance(old, (int, float)) else 0) + delta)
                if left[key]:
                    pending[key] = left[key]
                else:
                    pending.pop(key, None)
            return document

        if not self._storage.atomic_update_document(update):
            raise RuntimeError("保存观看时长失败")
        return left
