"""漫画页面宽高查询。

阅读器在图片加载前用宽高为每一页预留占位，使跳页 / 恢复阅读进度一次定位准确、
页面不再随图片加载而跳动。这里只读取图片文件头（Pillow 的 Image.open 是惰性的），
不解码像素，并按 (路径, 大小, mtime) 签名缓存结果。
"""

from __future__ import annotations

import os
import threading
from collections import OrderedDict
from concurrent.futures import ThreadPoolExecutor
from typing import List, Optional, Sequence, Tuple

from PIL import Image

from infrastructure.logger import error_logger


PageDim = Optional[List[int]]

# EXIF Orientation 为 5-8 时图片需要旋转 90°，浏览器会按 EXIF 显示，宽高需要互换
_ROTATED_ORIENTATIONS = {5, 6, 7, 8}
_EXIF_ORIENTATION_TAG = 0x0112
_EXIF_FORMATS = {"JPEG", "MPO"}


def read_image_size(path: str) -> PageDim:
    try:
        with Image.open(path) as image:
            width, height = image.size
            if image.format in _EXIF_FORMATS:
                try:
                    orientation = image.getexif().get(_EXIF_ORIENTATION_TAG)
                except Exception:
                    orientation = None
                if orientation in _ROTATED_ORIENTATIONS:
                    width, height = height, width
    except Exception:
        return None
    if width <= 0 or height <= 0:
        return None
    return [int(width), int(height)]


def _signature(paths: Sequence[str]) -> Tuple:
    parts = []
    for path in paths:
        try:
            stat = os.stat(path)
            parts.append((path, stat.st_size, stat.st_mtime_ns))
        except OSError:
            parts.append((path, -1, -1))
    return tuple(parts)


class PageDimensionService:
    MAX_ENTRIES = 256
    MAX_WORKERS = 8

    def __init__(self) -> None:
        self._cache: "OrderedDict[str, Tuple[Tuple, List[PageDim]]]" = OrderedDict()
        self._lock = threading.Lock()

    def get_dims(self, cache_key: str, image_paths: Sequence[str]) -> List[PageDim]:
        paths = [str(path) for path in (image_paths or [])]
        if not paths:
            return []

        signature = _signature(paths)
        with self._lock:
            cached = self._cache.get(cache_key)
            if cached is not None and cached[0] == signature:
                self._cache.move_to_end(cache_key)
                return list(cached[1])

        try:
            if len(paths) <= 4:
                dims = [read_image_size(path) for path in paths]
            else:
                with ThreadPoolExecutor(max_workers=min(self.MAX_WORKERS, len(paths))) as pool:
                    dims = list(pool.map(read_image_size, paths))
        except Exception as exc:
            error_logger.warning(f"读取页面宽高失败: {cache_key}, {exc}")
            return [None] * len(paths)

        with self._lock:
            self._cache[cache_key] = (signature, dims)
            self._cache.move_to_end(cache_key)
            while len(self._cache) > self.MAX_ENTRIES:
                self._cache.popitem(last=False)
        return list(dims)

    def clear(self) -> None:
        with self._lock:
            self._cache.clear()


page_dimension_service = PageDimensionService()
