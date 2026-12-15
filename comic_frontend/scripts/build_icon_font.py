"""生成安卓 / 非 Windows 设备用的图标替代字体 ulw-icons.woff2。

桌面布局的图标用的是 Windows 自带的 Segoe Fluent Icons（私有区码位，例如 &#xE721;），
安卓等系统没有这个字体，图标会变成空白。这里把用到的每个码位换成微软开源的
Fluent UI System Icons（@fluentui/svg-icons，MIT）里样子相近的图标，
放在同样的码位上，打成一个小字体，CSS 里排在 Segoe 后面兜底。

用法（需要 fonttools 和 brotli；图标包是前端的开发依赖）：
    pip install fonttools brotli
    python comic_frontend/scripts/build_icon_font.py
新增了图标码位时，在 GLYPHS 里补一行再跑一次；脚本会列出源码里用到但没对上的码位。
"""
import pathlib
import re
import sys

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.svgLib.path import parse_path

ROOT = pathlib.Path(__file__).resolve().parents[1]
ICONS = ROOT / 'node_modules' / '@fluentui' / 'svg-icons' / 'icons'
OUT = ROOT / 'src' / 'assets' / 'fonts' / 'ulw-icons.woff2'
UPM = 2048

# Segoe Fluent Icons 码位 → Fluent UI System Icons 名字（默认 regular，带 :filled 的用实心）
GLYPHS = {
    0xE700: 'navigation',
    0xE703: 'plug_connected',
    0xE706: 'weather_sunny',
    0xE708: 'weather_moon',
    0xE70A: 'tablet',
    0xE70D: 'chevron_down',
    0xE70E: 'chevron_up',
    0xE70F: 'edit',
    0xE710: 'add',
    0xE711: 'dismiss',
    0xE712: 'more_horizontal',
    0xE713: 'settings',
    0xE714: 'video',
    0xE718: 'pin',
    0xE71B: 'link',
    0xE71C: 'filter',
    0xE721: 'search',
    0xE722: 'camera',
    0xE724: 'send',
    0xE72A: 'arrow_right',
    0xE72B: 'arrow_left',
    0xE72C: 'arrow_clockwise',
    0xE72D: 'share',
    0xE72E: 'lock_closed',
    0xE734: 'star',
    0xE735: 'star:filled',
    0xE736: 'book_open',
    0xE738: 'subtract',
    0xE73A: 'checkbox_checked',
    0xE73E: 'checkmark',
    0xE73F: 'full_screen_minimize',
    0xE740: 'full_screen_maximize',
    0xE74A: 'arrow_up',
    0xE74C: 'code',
    0xE74D: 'delete',
    0xE753: 'cloud',
    0xE768: 'play',
    0xE769: 'pause',
    0xE76B: 'chevron_left',
    0xE76C: 'chevron_right',
    0xE771: 'paint_brush',
    0xE774: 'globe',
    0xE777: 'arrow_reset',
    0xE77A: 'pin_off',
    0xE77B: 'person_circle',
    0xE783: 'error_circle',
    0xE790: 'color',
    0xE7A7: 'arrow_undo',
    0xE7B3: 'eye',
    0xE7BA: 'warning',
    0xE7C3: 'document',
    0xE7ED: 'alert',
    0xE7F4: 'desktop',
    0xE80F: 'home',
    0xE81C: 'history',
    0xE81E: 'layer',
    0xE823: 'clock',
    0xE838: 'folder_open',
    0xE890: 'eye',
    0xE895: 'arrow_sync',
    0xE896: 'arrow_download',
    0xE897: 'question_circle',
    0xE8A1: 'book_open',
    0xE8A3: 'zoom_in',
    0xE8A5: 'document_text',
    0xE8A7: 'open',
    0xE8A9: 'grid',
    0xE8AB: 'arrow_swap',
    0xE8AC: 'rename',
    0xE8B1: 'arrow_shuffle',
    0xE8B3: 'select_all_on',
    0xE8B5: 'arrow_import',
    0xE8B7: 'folder',
    0xE8B9: 'image',
    0xE8BB: 'dismiss',
    0xE8C8: 'copy',
    0xE8CB: 'arrow_sort',
    0xE8DE: 'folder_arrow_right',
    0xE8E5: 'document_arrow_up',
    0xE8EA: 'phone',
    0xE8EC: 'tag',
    0xE8F1: 'library',
    0xE8FD: 'text_bullet_list_ltr',
    0xE91B: 'image_edit',
    0xE921: 'subtract',
    0xE922: 'maximize',
    0xE923: 'square_multiple',
    0xE930: 'checkmark_circle',
    0xE946: 'info',
    0xE968: 'server',
    0xE9D9: 'document_bullet_list',
    0xE9F5: 'task_list_ltr',
    0xEA39: 'dismiss_circle',
    0xEA86: 'puzzle_piece',
    0xEA8F: 'alert',
    0xEA99: 'broom',
    0xEB51: 'heart',
    0xEB52: 'heart:filled',
    0xEB9F: 'image',
    0xECA5: 'apps',
    0xEDA2: 'hard_drive',
    0xF3B1: 'sign_out',
}

SIZES = (20, 24, 16, 28, 32, 48)
PATH_RE = re.compile(r'<path\b[^>]*\bd="([^"]+)"')


def find_svg(spec):
    name, _, style = spec.partition(':')
    style = style or 'regular'
    for size in SIZES:
        p = ICONS / f'{name}_{size}_{style}.svg'
        if p.exists():
            return p, size
    return None, None


def draw_glyph(svg_path, size):
    text = svg_path.read_text(encoding='utf-8')
    pen = TTGlyphPen(None)
    scale = UPM / size
    # SVG 是 y 向下，字体是 y 向上：翻转并铺满 0..UPM（和 Segoe 一样字形占满整个 em）
    tpen = TransformPen(Cu2QuPen(pen, max_err=1.0, reverse_direction=True), (scale, 0, 0, -scale, 0, UPM))
    for d in PATH_RE.findall(text):
        parse_path(d, tpen)
    return pen.glyph()


def used_codepoints():
    src = ROOT / 'src'
    pats = [re.compile(r'\\u([eEfF][0-9A-Fa-f]{3})'), re.compile(r'&#x([eEfF][0-9A-Fa-f]{3});'),
            re.compile(r"""['"]\\([eEfF][0-9A-Fa-f]{3})['"]""")]
    found = set()
    for p in src.rglob('*'):
        if p.suffix not in ('.vue', '.js', '.css'):
            continue
        t = p.read_text(encoding='utf-8', errors='replace')
        for pat in pats:
            found.update(int(g, 16) for g in pat.findall(t))
        found.update(ord(c) for c in t if 0xE000 <= ord(c) <= 0xF8FF)
    return found


def main():
    if not ICONS.exists():
        sys.exit(f'找不到 {ICONS}，先在 comic_frontend 里 npm install')
    missing = sorted(cp for cp in used_codepoints() if cp not in GLYPHS)
    if missing:
        print('源码里用到但没有对照的码位：', ' '.join(f'U+{cp:04X}' for cp in missing))

    order = ['.notdef']
    cmap, glyphs, metrics = {}, {}, {}
    empty = TTGlyphPen(None)
    glyphs['.notdef'] = empty.glyph()
    metrics['.notdef'] = (UPM, 0)
    bad = []
    for cp, spec in sorted(GLYPHS.items()):
        svg, size = find_svg(spec)
        if not svg:
            bad.append(f'U+{cp:04X}={spec}')
            continue
        gname = f'uni{cp:04X}'
        order.append(gname)
        glyphs[gname] = draw_glyph(svg, size)
        metrics[gname] = (UPM, 0)
        cmap[cp] = gname
    if bad:
        sys.exit('图标包里找不到：' + ', '.join(bad))

    fb = FontBuilder(UPM, isTTF=True)
    fb.setupGlyphOrder(order)
    fb.setupCharacterMap(cmap)
    fb.setupGlyf(glyphs)
    for g in order:
        metrics[g] = (UPM, glyphs[g].xMin if hasattr(glyphs[g], 'xMin') else 0)
    fb.setupHorizontalMetrics(metrics)
    fb.setupHorizontalHeader(ascent=UPM, descent=0)
    fb.setupNameTable({'familyName': 'Ultimate Icons', 'styleName': 'Regular'})
    fb.setupOS2(sTypoAscender=UPM, sTypoDescender=0, sTypoLineGap=0, usWinAscent=UPM, usWinDescent=0)
    fb.setupPost()
    fb.font.flavor = 'woff2'
    OUT.parent.mkdir(parents=True, exist_ok=True)
    fb.save(str(OUT))
    print(f'{len(cmap)} 个图标 → {OUT}（{OUT.stat().st_size // 1024} KB）')


if __name__ == '__main__':
    main()
