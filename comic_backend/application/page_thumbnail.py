"""阅读器用的图：「缩略图」面板的小图、动图的第一帧。按需生成，不落盘，靠浏览器缓存。"""

import io
from typing import Optional

from PIL import Image, ImageOps

# thumb=1：「缩略图」面板；thumb=2：详情页的「内容预览」，格子大一些
THUMB_WIDTHS = {"1": 240, "2": 480}


def build_page_thumbnail(source, size: str = "1") -> Optional[io.BytesIO]:
    """source 为文件路径或可读流；size 是请求里 thumb 的值。解不开就返回 None，由调用方改发原图。

    条漫单页可能非常长，超过 2:1 的只取开头一段，避免缩成一条细线。
    """
    limit = THUMB_WIDTHS.get(str(size), THUMB_WIDTHS["1"])
    try:
        with Image.open(source) as image:
            image.draft("RGB", (limit * 2, limit * 4))
            image = ImageOps.exif_transpose(image)
            width, height = image.size
            if height > width * 2:
                image = image.crop((0, 0, width, width * 2))
            if image.mode not in ("RGB", "L"):
                image = image.convert("RGB")
            image.thumbnail((limit, limit * 2), Image.Resampling.BILINEAR)
            output = io.BytesIO()
            image.save(output, "JPEG", quality=78)
            output.seek(0)
            return output
    except Exception:
        if hasattr(source, "seek"):
            source.seek(0)
        return None


def build_still_frame(source) -> Optional[io.BytesIO]:
    """动图的第一帧，原尺寸 JPEG；透明的地方垫白底。解不开就返回 None。"""
    try:
        with Image.open(source) as image:
            frame = image.convert("RGBA")
        flat = Image.new("RGB", frame.size, (255, 255, 255))
        flat.paste(frame, mask=frame.getchannel("A"))
        output = io.BytesIO()
        flat.save(output, "JPEG", quality=92)
        output.seek(0)
        return output
    except Exception:
        if hasattr(source, "seek"):
            source.seek(0)
        return None
