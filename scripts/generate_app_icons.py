"""按网页侧边栏的品牌标（.brand-mark）生成应用图标，保证控制中心、exe、安卓、浏览器标签页图标一致。

侧边栏样式（comic_frontend/src/layouts/MainLayout.vue .brand-mark）：
  32px 圆角方块，圆角 10px；
  背景 = radial-gradient(circle at 30% 20%, rgba(255,255,255,.45), transparent 55%)
         叠在 linear-gradient(135deg, #ff9a3c 0%, #ff4f6d 45%, #5b57e6 100%) 上；
  中间白色粗体「U」，字号 17px。

输出到 comic_frontend/public：
  app-icon.png       1024px，透明圆角（控制中心窗口/标题图、安卓图标源）
  app-icon-192.png   标签页 favicon
  apple-touch-icon.png  180px，iOS 主屏幕图标（不透明直角，圆角由系统裁）
  ultimate_web.ico   Windows exe / 窗口图标（16~256 多尺寸）

用法：python scripts/generate_app_icons.py
"""
from __future__ import annotations

import math
import sys
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageFont

ROOT_DIR = Path(__file__).resolve().parents[1]
PUBLIC_DIR = ROOT_DIR / "comic_frontend" / "public"

# 与 CSS 保持一致的比例（以 32px 的侧边栏图标为基准）
BASE = 32
RADIUS_RATIO = 10 / BASE
FONT_RATIO = 17 / BASE
GRADIENT_STOPS = [(0.0, (0xFF, 0x9A, 0x3C)), (0.45, (0xFF, 0x4F, 0x6D)), (1.0, (0x5B, 0x57, 0xE6))]
HIGHLIGHT_CENTER = (0.30, 0.20)
HIGHLIGHT_ALPHA = 0.45
HIGHLIGHT_EXTENT = 0.55  # 相对「到最远角距离」的比例，对应 CSS 的 transparent 55%

# 网页字体栈里 Windows 实际落到 Segoe UI，800 字重对应 Black
FONT_CANDIDATES = [
    "C:/Windows/Fonts/seguibl.ttf",
    "C:/Windows/Fonts/segoeuib.ttf",
    "C:/Windows/Fonts/arialbd.ttf",
    "/System/Library/Fonts/SFNS.ttf",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
]


def _lerp(a: float, b: float, t: float) -> float:
    return a + (b - a) * t


def _gradient_color(t: float) -> tuple:
    t = max(0.0, min(1.0, t))
    for (p0, c0), (p1, c1) in zip(GRADIENT_STOPS, GRADIENT_STOPS[1:]):
        if t <= p1:
            local = (t - p0) / (p1 - p0) if p1 > p0 else 0.0
            return tuple(round(_lerp(c0[i], c1[i], local)) for i in range(3))
    return GRADIENT_STOPS[-1][1]


def _linear_gradient(size: int) -> Image.Image:
    # CSS 135deg：从左上到右下，投影到对角线方向
    image = Image.new("RGB", (size, size))
    pixels = image.load()
    for y in range(size):
        for x in range(size):
            t = (x + y) / (2 * (size - 1))
            pixels[x, y] = _gradient_color(t)
    return image


def _highlight(size: int) -> Image.Image:
    cx, cy = HIGHLIGHT_CENTER[0] * size, HIGHLIGHT_CENTER[1] * size
    farthest = max(math.hypot(cx - x, cy - y) for x in (0, size) for y in (0, size))
    extent = farthest * HIGHLIGHT_EXTENT
    alpha = Image.new("L", (size, size), 0)
    pixels = alpha.load()
    for y in range(size):
        for x in range(size):
            d = math.hypot(x - cx, y - cy)
            if d < extent:
                pixels[x, y] = round(255 * HIGHLIGHT_ALPHA * (1 - d / extent))
    return alpha


def _load_font(px: int) -> ImageFont.FreeTypeFont:
    for candidate in FONT_CANDIDATES:
        if Path(candidate).is_file():
            return ImageFont.truetype(candidate, px)
    return ImageFont.load_default()


def render_icon(size: int = 1024, rounded: bool = True) -> Image.Image:
    """渲染一张带透明圆角的品牌图标（RGBA）。"""
    work = size * 2 if size < 512 else size  # 小尺寸超采样，边缘更平滑
    tile = _linear_gradient(work).convert("RGBA")
    white = Image.new("RGBA", (work, work), (255, 255, 255, 255))
    tile = Image.composite(white, tile, _highlight(work))

    draw = ImageDraw.Draw(tile)
    font = _load_font(round(work * FONT_RATIO))
    # 按字形实际外框居中（CSS grid place-items:center 对齐的是行框，视觉上基本一致）
    left, top, right, bottom = draw.textbbox((0, 0), "U", font=font)
    x = (work - (right - left)) / 2 - left
    y = (work - (bottom - top)) / 2 - top
    draw.text((x, y), "U", font=font, fill=(255, 255, 255, 255))

    mask = Image.new("L", (work, work), 0 if rounded else 255)
    ImageDraw.Draw(mask).rounded_rectangle(
        (0, 0, work - 1, work - 1), radius=round(work * RADIUS_RATIO), fill=255
    )
    tile.putalpha(ImageChops.multiply(tile.getchannel("A"), mask))
    if work != size:
        tile = tile.resize((size, size), Image.Resampling.LANCZOS)
    return tile


def main() -> int:
    PUBLIC_DIR.mkdir(parents=True, exist_ok=True)
    master = render_icon(1024)
    master.save(PUBLIC_DIR / "app-icon.png", optimize=True)
    master.resize((192, 192), Image.Resampling.LANCZOS).save(PUBLIC_DIR / "app-icon-192.png", optimize=True)
    render_icon(720, rounded=False).resize((180, 180), Image.Resampling.LANCZOS).convert("RGB").save(
        PUBLIC_DIR / "apple-touch-icon.png", optimize=True
    )
    ico_sizes = [16, 20, 24, 32, 40, 48, 64, 128, 256]
    # 小尺寸单独渲染（比直接缩小 1024 图更清楚）
    frames = [render_icon(s) for s in ico_sizes]
    # 用 BMP 帧：Tk 的 iconbitmap 和 Win32 LoadImage 读不了 PNG 压缩的小尺寸帧，会退回系统默认图标
    frames[-1].save(
        PUBLIC_DIR / "ultimate_web.ico",
        format="ICO",
        sizes=[(s, s) for s in ico_sizes],
        append_images=frames[:-1],
        bitmap_format="bmp",
    )
    print(f"icons written to {PUBLIC_DIR}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
