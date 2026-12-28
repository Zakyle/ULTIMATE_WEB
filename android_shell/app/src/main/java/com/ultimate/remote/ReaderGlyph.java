package com.ultimate.remote;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RectF;
import android.view.View;

import androidx.annotation.NonNull;

/**
 * 阅读设置、快捷栏里的小图：单页、双页、横屏双页、条漫、翻页方向、点按区域、颜色、屏幕方向等。
 * 选中（activated）时用强调色。
 */
final class ReaderGlyph extends View {
    static final int SINGLE = 0;
    static final int DOUBLE = 1;
    static final int AUTO_DOUBLE = 2;   // 横着的屏幕里两页
    static final int STRIP = 3;          // 条漫
    static final int LTR = 4;            // 从左往右
    static final int RTL = 5;            // 从右往左
    static final int TAPS = 6;           // 点按区域，layout / invert 见 setTaps
    static final int SWATCH = 7;         // 颜色圆点
    static final int ORIENT_FREE = 8;
    static final int ORIENT_LAND = 9;
    static final int ORIENT_PORT = 10;
    static final int SUN = 11;
    static final int CROP = 12;
    static final int PLAY = 13;
    static final int STOP = 14;
    static final int SLIDERS = 15;
    static final int FIT_SCREEN = 16;
    static final int FIT_WIDTH = 17;
    static final int FIT_HEIGHT = 18;
    static final int ORIGINAL = 19;
    static final int MANGA = 20;         // 预设：日漫（两页 + 向左箭头）
    static final int COMIC = 21;         // 预设：美漫（两页 + 向右箭头）
    static final int CUSTOM = 22;        // 预设：自己存的（星）
    static final int ADD = 23;
    static final int BOOKMARK = 24;

    private final int kind;
    private int color;
    private int tapLayout;
    private boolean tapInvert;
    private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint line = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF r = new RectF();
    private final Path path = new Path();

    ReaderGlyph(Context c, int kind) {
        super(c);
        this.kind = kind;
        line.setStyle(Paint.Style.STROKE);
        line.setStrokeCap(Paint.Cap.ROUND);
        line.setStrokeJoin(Paint.Join.ROUND);
    }

    static ReaderGlyph swatch(Context c, int color) {
        ReaderGlyph g = new ReaderGlyph(c, SWATCH);
        g.color = color;
        return g;
    }

    static ReaderGlyph taps(Context c, int layout, boolean invert) {
        ReaderGlyph g = new ReaderGlyph(c, TAPS);
        g.tapLayout = layout;
        g.tapInvert = invert;
        return g;
    }

    @Override
    public void setActivated(boolean activated) {
        super.setActivated(activated);
        invalidate();
    }

    private int ink() {
        return isActivated() ? Ui.ACCENT : 0xE6FFFFFF;
    }

    private int pageColor() {
        return isActivated() ? 0xFFE8F6FF : 0xB3FFFFFF;
    }

    @Override
    protected void onDraw(@NonNull Canvas canvas) {
        float w = getWidth();
        float h = getHeight();
        float u = Math.min(w, h);       // 以高为基准画，居中
        float cx = w / 2f;
        float cy = h / 2f;
        float stroke = Math.max(2f, u * 0.06f);
        line.setStrokeWidth(stroke);
        line.setColor(ink());
        fill.setColor(pageColor());
        float pw = u * 0.42f;          // 一页的宽
        float ph = u * 0.78f;          // 一页的高
        float radius = u * 0.05f;
        switch (kind) {
            case SINGLE:
                page(canvas, cx - pw / 2, cy - ph / 2, pw, ph, radius);
                break;
            case DOUBLE:
                page(canvas, cx - pw - u * 0.02f, cy - ph / 2, pw, ph, radius);
                page(canvas, cx + u * 0.02f, cy - ph / 2, pw, ph, radius);
                break;
            case AUTO_DOUBLE: {
                // 一个横着的屏幕，里面两页；左下角小竖屏里一页
                float sw = u * 1.3f, sh = u * 0.8f;
                r.set(cx - sw / 2, cy - sh / 2, cx + sw / 2, cy + sh / 2);
                canvas.drawRoundRect(r, radius * 2, radius * 2, line);
                float qw = sh * 0.36f, qh = sh * 0.7f;
                page(canvas, cx - qw - u * 0.02f, cy - qh / 2, qw, qh, radius);
                page(canvas, cx + u * 0.02f, cy - qh / 2, qw, qh, radius);
                break;
            }
            case STRIP: {
                float sw = u * 0.42f;
                float top = cy - u * 0.42f;
                for (int i = 0; i < 3; i++) {
                    r.set(cx - sw / 2, top + i * u * 0.29f, cx + sw / 2, top + i * u * 0.29f + u * 0.25f);
                    canvas.drawRoundRect(r, radius, radius, fill);
                }
                break;
            }
            case LTR:
            case RTL: {
                page(canvas, cx - pw / 2, cy - ph / 2, pw, ph, radius);
                arrow(canvas, cx, cy, u * 0.9f, kind == RTL ? -1 : 1);
                break;
            }
            case MANGA:
            case COMIC: {
                float qw = pw * 0.8f, qh = ph * 0.82f;
                page(canvas, cx - qw - u * 0.02f, cy - qh / 2 - u * 0.06f, qw, qh, radius);
                page(canvas, cx + u * 0.02f, cy - qh / 2 - u * 0.06f, qw, qh, radius);
                float y = cy + qh / 2 + u * 0.06f;
                float len = u * 0.7f;
                int dir = kind == MANGA ? -1 : 1;
                canvas.drawLine(cx - len / 2, y, cx + len / 2, y, line);
                float tip = cx + dir * len / 2;
                canvas.drawLine(tip, y, tip - dir * u * 0.12f, y - u * 0.1f, line);
                canvas.drawLine(tip, y, tip - dir * u * 0.12f, y + u * 0.1f, line);
                break;
            }
            case TAPS:
                taps(canvas, w, h, radius);
                break;
            case SWATCH: {
                fill.setColor(color);
                canvas.drawCircle(cx, cy, u * 0.38f, fill);
                line.setColor(isActivated() ? Ui.ACCENT : 0x4DFFFFFF);
                canvas.drawCircle(cx, cy, u * 0.38f, line);
                break;
            }
            case ORIENT_FREE:
                device(canvas, cx - u * 0.18f, cy, u * 0.34f, u * 0.6f, radius);
                device(canvas, cx + u * 0.3f, cy + u * 0.1f, u * 0.5f, u * 0.3f, radius);
                break;
            case ORIENT_LAND:
                device(canvas, cx, cy, u * 0.95f, u * 0.6f, radius);
                break;
            case ORIENT_PORT:
                device(canvas, cx, cy, u * 0.5f, u * 0.85f, radius);
                break;
            case SUN: {
                canvas.drawCircle(cx, cy, u * 0.17f, line);
                for (int i = 0; i < 8; i++) {
                    double a = Math.PI / 4 * i;
                    float x1 = cx + (float) Math.cos(a) * u * 0.29f, y1 = cy + (float) Math.sin(a) * u * 0.29f;
                    float x2 = cx + (float) Math.cos(a) * u * 0.4f, y2 = cy + (float) Math.sin(a) * u * 0.4f;
                    canvas.drawLine(x1, y1, x2, y2, line);
                }
                break;
            }
            case CROP: {
                float a = u * 0.36f, b = u * 0.18f;
                // 四个角
                corner(canvas, cx - a, cy - a, b, b);
                corner(canvas, cx + a, cy - a, -b, b);
                corner(canvas, cx - a, cy + a, b, -b);
                corner(canvas, cx + a, cy + a, -b, -b);
                r.set(cx - a * 0.55f, cy - a * 0.55f, cx + a * 0.55f, cy + a * 0.55f);
                canvas.drawRoundRect(r, radius, radius, fill);
                break;
            }
            case PLAY: {
                path.reset();
                path.moveTo(cx - u * 0.2f, cy - u * 0.3f);
                path.lineTo(cx + u * 0.32f, cy);
                path.lineTo(cx - u * 0.2f, cy + u * 0.3f);
                path.close();
                fill.setColor(ink());
                canvas.drawPath(path, fill);
                break;
            }
            case STOP:
                fill.setColor(ink());
                r.set(cx - u * 0.25f, cy - u * 0.25f, cx + u * 0.25f, cy + u * 0.25f);
                canvas.drawRoundRect(r, radius, radius, fill);
                break;
            case SLIDERS: {
                for (int i = 0; i < 3; i++) {
                    float y = cy - u * 0.28f + i * u * 0.28f;
                    canvas.drawLine(cx - u * 0.38f, y, cx + u * 0.38f, y, line);
                    float knob = cx + (i == 1 ? -u * 0.15f : u * 0.15f);
                    fill.setColor(ink());
                    canvas.drawCircle(knob, y, u * 0.09f, fill);
                }
                break;
            }
            case FIT_SCREEN:
            case FIT_WIDTH:
            case FIT_HEIGHT:
            case ORIGINAL: {
                // 屏幕框 + 里面的页面大小
                float sw = u * 0.9f, sh = u * 0.8f;
                r.set(cx - sw / 2, cy - sh / 2, cx + sw / 2, cy + sh / 2);
                line.setColor(0x80FFFFFF);
                canvas.drawRoundRect(r, radius * 2, radius * 2, line);
                float qw, qh;
                if (kind == FIT_SCREEN) { qh = sh * 0.86f; qw = qh * 0.7f; }
                else if (kind == FIT_WIDTH) { qw = sw * 0.86f; qh = sh * 1.05f; }
                else if (kind == FIT_HEIGHT) { qh = sh * 0.86f; qw = qh * 0.7f; }
                else { qw = sw * 0.45f; qh = sh * 0.55f; }
                canvas.save();
                canvas.clipRect(r);
                page(canvas, cx - qw / 2, cy - qh / 2 + (kind == FIT_WIDTH ? sh * 0.12f : 0), qw, qh, radius);
                canvas.restore();
                line.setColor(ink());
                if (kind == FIT_WIDTH) canvas.drawLine(cx - sw / 2 + stroke, cy - sh * 0.55f, cx + sw / 2 - stroke, cy - sh * 0.55f, line);
                if (kind == FIT_HEIGHT) canvas.drawLine(cx + sw * 0.4f, cy - sh * 0.43f, cx + sw * 0.4f, cy + sh * 0.43f, line);
                break;
            }
            case CUSTOM: {
                path.reset();
                for (int i = 0; i < 10; i++) {
                    double a = -Math.PI / 2 + Math.PI / 5 * i;
                    float rr = i % 2 == 0 ? u * 0.38f : u * 0.16f;
                    float x = cx + (float) Math.cos(a) * rr, y = cy + (float) Math.sin(a) * rr;
                    if (i == 0) path.moveTo(x, y);
                    else path.lineTo(x, y);
                }
                path.close();
                fill.setColor(ink());
                canvas.drawPath(path, fill);
                break;
            }
            case BOOKMARK: {
                path.reset();
                path.moveTo(cx - u * 0.24f, cy - u * 0.38f);
                path.lineTo(cx + u * 0.24f, cy - u * 0.38f);
                path.lineTo(cx + u * 0.24f, cy + u * 0.38f);
                path.lineTo(cx, cy + u * 0.18f);
                path.lineTo(cx - u * 0.24f, cy + u * 0.38f);
                path.close();
                canvas.drawPath(path, line);
                break;
            }
            case ADD:
                line.setColor(0x99FFFFFF);
                canvas.drawLine(cx - u * 0.22f, cy, cx + u * 0.22f, cy, line);
                canvas.drawLine(cx, cy - u * 0.22f, cx, cy + u * 0.22f, line);
                break;
            default:
                break;
        }
    }

    private void page(Canvas canvas, float x, float y, float pw, float ph, float radius) {
        r.set(x, y, x + pw, y + ph);
        canvas.drawRoundRect(r, radius, radius, fill);
    }

    private void device(Canvas canvas, float cx, float cy, float dw, float dh, float radius) {
        r.set(cx - dw / 2, cy - dh / 2, cx + dw / 2, cy + dh / 2);
        canvas.drawRoundRect(r, radius * 2, radius * 2, line);
    }

    private void corner(Canvas canvas, float x, float y, float dx, float dy) {
        canvas.drawLine(x, y, x + dx, y, line);
        canvas.drawLine(x, y, x, y + dy, line);
    }

    private void arrow(Canvas canvas, float cx, float cy, float len, int dir) {
        float y = cy;
        float start = cx - dir * len / 2;
        float tip = cx + dir * len / 2;
        float u = len / 0.9f;
        Paint over = new Paint(line);
        over.setColor(isActivated() ? Ui.ACCENT : 0xFFFFFFFF);
        // 箭头画在页面上，先描一圈深色免得看不清
        Paint halo = new Paint(over);
        halo.setColor(0xCC000000);
        halo.setStrokeWidth(over.getStrokeWidth() * 2.4f);
        for (Paint p : new Paint[]{halo, over}) {
            canvas.drawLine(start, y, tip, y, p);
            canvas.drawLine(tip, y, tip - dir * u * 0.14f, y - u * 0.12f, p);
            canvas.drawLine(tip, y, tip - dir * u * 0.14f, y + u * 0.12f, p);
        }
    }

    /** 屏幕框里画出上一页（蓝）、下一页（绿）、菜单（灰）的区域 */
    private void taps(Canvas canvas, float w, float h, float radius) {
        float sh = h * 0.92f;
        float sw = Math.min(w * 0.92f, sh * 0.72f);
        float left = (w - sw) / 2, top = (h - sh) / 2;
        int n = 24;
        float cw = sw / n, ch = sh / n;
        Paint cell = new Paint();
        for (int i = 0; i < n; i++) {
            for (int j = 0; j < n; j++) {
                int z = ReaderOverlay.zone(tapLayout, tapInvert, false, (i + 0.5f) / n, (j + 0.5f) / n);
                cell.setColor(z < 0 ? 0xCC4CC2FF : z > 0 ? 0xCC45D483 : 0x26FFFFFF);
                canvas.drawRect(left + i * cw, top + j * ch, left + (i + 1) * cw + 0.5f, top + (j + 1) * ch + 0.5f, cell);
            }
        }
        r.set(left, top, left + sw, top + sh);
        line.setColor(isActivated() ? Ui.ACCENT : 0x4DFFFFFF);
        line.setStrokeWidth(Math.max(1.5f, h * 0.03f));
        canvas.drawRoundRect(r, radius, radius, line);
    }
}
