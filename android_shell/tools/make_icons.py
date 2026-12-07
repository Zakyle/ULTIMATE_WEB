"""按 scripts/generate_app_icons.py 的品牌标生成安卓启动图标。

- mipmap-*/ic_launcher.png：圆角方块（Android 7 及以下、部分桌面不支持自适应图标时用）
- mipmap-*/ic_launcher_background.png / ic_launcher_foreground.png：自适应图标两层
  背景 = 满铺渐变 + 高光，前景 = 白色「U」（同时作为 Android 13 主题图标的单色层）

用法：python android_shell/tools/make_icons.py
"""
from __future__ import annotations

import sys
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "scripts"))
import generate_app_icons as brand  # noqa: E402

RES = ROOT / "android_shell" / "app" / "src" / "main" / "res"
# 密度 -> 传统图标边长 / 自适应图层边长（108dp）
DENSITIES = {"mdpi": (48, 108), "hdpi": (72, 162), "xhdpi": (96, 216), "xxhdpi": (144, 324), "xxxhdpi": (192, 432)}


def adaptive_layers(size: int) -> tuple[Image.Image, Image.Image]:
    work = size * 2
    background = brand._linear_gradient(work).convert("RGBA")
    white = Image.new("RGBA", (work, work), (255, 255, 255, 255))
    background = Image.composite(white, background, brand._highlight(work))

    # 自适应图标只有中间 72/108 一定可见，字号按「可见区域 = 原来的方块」换算
    foreground = Image.new("RGBA", (work, work), (0, 0, 0, 0))
    draw = ImageDraw.Draw(foreground)
    font = brand._load_font(round(work * 72 / 108 * brand.FONT_RATIO))
    left, top, right, bottom = draw.textbbox((0, 0), "U", font=font)
    x = (work - (right - left)) / 2 - left
    y = (work - (bottom - top)) / 2 - top
    draw.text((x, y), "U", font=font, fill=(255, 255, 255, 255))

    resize = lambda im: im.resize((size, size), Image.Resampling.LANCZOS)  # noqa: E731
    return resize(background.convert("RGB")), resize(foreground)


def main() -> int:
    for density, (legacy, layer) in DENSITIES.items():
        folder = RES / f"mipmap-{density}"
        folder.mkdir(parents=True, exist_ok=True)
        brand.render_icon(legacy).save(folder / "ic_launcher.png", optimize=True)
        background, foreground = adaptive_layers(layer)
        background.save(folder / "ic_launcher_background.png", optimize=True)
        foreground.save(folder / "ic_launcher_foreground.png", optimize=True)
    print(f"icons written to {RES}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
