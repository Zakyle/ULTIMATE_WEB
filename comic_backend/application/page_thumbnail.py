"""阅读器「缩略图」面板用的小图：按需缩小，不落盘，靠浏览器缓存。"""

import io
from typing import Optional

from PIL import Image, ImageOps

THUMB_WIDTH = 240
THUMB_MAX_HEIGHT = 480


def build_page_thumbnail(source) -> Optional[io.BytesIO]:
    """source 为文件路径或可读流；解不开就返回 None，由调用方改发原图。

    条漫单页可能非常长，超过 2:1 的只取开头一段，避免缩成一条细线。
    """
    try:
        with Image.open(source) as image:
            image.draft("RGB", (THUMB_WIDTH * 2, THUMB_MAX_HEIGHT * 2))
            image = ImageOps.exif_transpose(image)
            width, height = image.size
            if height > width * 2:
                image = image.crop((0, 0, width, width * 2))
            if image.mode not in ("RGB", "L"):
                image = image.convert("RGB")
            image.thumbnail((THUMB_WIDTH, THUMB_MAX_HEIGHT), Image.Resampling.BILINEAR)
            output = io.BytesIO()
            image.save(output, "JPEG", quality=78)
            output.seek(0)
            return output
    except Exception:
        if hasattr(source, "seek"):
            source.seek(0)
        return None
