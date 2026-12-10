package com.ultimate.remote;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.graphics.drawable.RippleDrawable;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

/**
 * 原生播放器的样式：照着网页播放器（VideoPlayer.vue / PlayerPanel.vue）的尺寸、颜色、圆角来。
 * 网页里的 px 在这里就是 dp。
 */
final class Vp {
    static final int WHITE = Color.WHITE;
    static final int TEXT_92 = 0xEBFFFFFF;
    static final int TEXT_90 = 0xE6FFFFFF;
    static final int TEXT_55 = 0x8CFFFFFF;
    static final int TEXT_50 = 0x80FFFFFF;
    static final int PANEL_BG = 0xF21C1C20;      // rgba(28,28,32,.95)
    static final int PANEL_BORDER = 0x14FFFFFF;  // rgba(255,255,255,.08)
    static final int HOVER = 0x14FFFFFF;         // 按下时的底色
    static final int BTN_PRESS = 0x24FFFFFF;     // .vp-btn:hover .14
    static final int CHIP_BG = 0x0FFFFFFF;       // .06
    static final int CHIP_BORDER = 0x1FFFFFFF;   // .12
    static final int RADIUS_XS = 6;
    static final int RADIUS_SM = 8;
    static final int RADIUS_MD = 12;
    static final int RADIUS_LG = 16;

    /** 主题色（网页的 --brand-rgb），默认靛蓝 */
    static int accent = 0xFF6366F1;

    private Vp() {
    }

    static int dp(Context c, float v) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, c.getResources().getDisplayMetrics()));
    }

    static int alpha(int color, float a) {
        return (Math.round(a * 255) << 24) | (color & 0xFFFFFF);
    }

    static GradientDrawable rect(int color, float radiusPx) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(radiusPx);
        return d;
    }

    static GradientDrawable rect(int color, float radiusPx, int strokePx, int strokeColor) {
        GradientDrawable d = rect(color, radiusPx);
        if (strokePx > 0) d.setStroke(strokePx, strokeColor);
        return d;
    }

    /** 按下时出现浅色底（网页的 hover），圆角同按钮 */
    static RippleDrawable pressable(Context c, int base, float radiusDp) {
        GradientDrawable content = rect(base, dp(c, radiusDp));
        GradientDrawable mask = rect(Color.WHITE, dp(c, radiusDp));
        return new RippleDrawable(ColorStateList.valueOf(BTN_PRESS), content, mask);
    }

    static TextView text(Context c, String value, float sp, int color) {
        TextView t = new TextView(c);
        t.setText(value);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        t.setTextColor(color);
        t.setIncludeFontPadding(false);
        t.setSingleLine(true);
        t.setEllipsize(TextUtils.TruncateAt.END);
        return t;
    }

    static TextView bold(TextView t) {
        t.setTypeface(Typeface.create(Typeface.DEFAULT, Typeface.BOLD));
        return t;
    }

    /** 网页里的 text-shadow: 0 0 2px rgba(0,0,0,.45), 0 1px 8px rgba(0,0,0,.55) */
    static TextView shadowed(TextView t) {
        t.setShadowLayer(dp(t.getContext(), 6), 0, dp(t.getContext(), 1), 0x8C000000);
        return t;
    }

    static ImageView icon(Context c, int res, int sizeDp) {
        ImageView v = new ImageView(c);
        v.setImageResource(res);
        v.setScaleType(ImageView.ScaleType.FIT_CENTER);
        v.setLayoutParams(new LinearLayout.LayoutParams(dp(c, sizeDp), dp(c, sizeDp)));
        return v;
    }

    /** .vp-btn：40×40，图标 24，圆角 12 */
    static final class Btn extends FrameLayout {
        final ImageView image;
        final TextView badge;
        private boolean on;

        Btn(Context c, int res, int boxDp, int iconDp, View.OnClickListener click) {
            super(c);
            image = new ImageView(c);
            image.setImageResource(res);
            image.setScaleType(ImageView.ScaleType.FIT_CENTER);
            addView(image, new FrameLayout.LayoutParams(dp(c, iconDp), dp(c, iconDp), Gravity.CENTER));
            badge = Vp.bold(text(c, "", 11, accent));
            badge.setVisibility(GONE);
            FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.END | Gravity.BOTTOM);
            lp.setMargins(0, 0, dp(c, 1), dp(c, 3));
            addView(badge, lp);
            setBackground(pressable(c, 0, boxDp >= 52 ? boxDp / 2f : RADIUS_MD));
            setOnClickListener(click);
            setLayoutParams(new LinearLayout.LayoutParams(dp(c, boxDp), dp(c, boxDp)));
            setOn(false);
        }

        void setIcon(int res) {
            image.setImageResource(res);
        }

        void setOn(boolean value) {
            on = value;
            tint();
        }

        @Override
        public void setEnabled(boolean enabled) {
            super.setEnabled(enabled);
            setAlpha(enabled ? 1f : 0.35f);
        }

        void tint() {
            image.setImageTintList(ColorStateList.valueOf(on ? accent : 0xF2FFFFFF));
        }
    }

    /** 文字按钮（画质） */
    static TextView textBtn(Context c, String label, View.OnClickListener click) {
        TextView t = bold(text(c, label, 13, 0xF2FFFFFF));
        t.setGravity(Gravity.CENTER);
        t.setPadding(dp(c, 10), 0, dp(c, 10), 0);
        t.setMinWidth(dp(c, 40));
        t.setBackground(pressable(c, 0, RADIUS_MD));
        t.setOnClickListener(click);
        t.setLayoutParams(new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, dp(c, 40)));
        return t;
    }

    // ================================================================ 面板里的控件（PlayerPanel.vue）

    /** .pp-row：最小高 46，内边距 8/10，圆角 12 */
    static LinearLayout row(Context c, View.OnClickListener click) {
        LinearLayout r = new LinearLayout(c);
        r.setOrientation(LinearLayout.HORIZONTAL);
        r.setGravity(Gravity.CENTER_VERTICAL);
        r.setMinimumHeight(dp(c, 46));
        r.setPadding(dp(c, 10), dp(c, 8), dp(c, 10), dp(c, 8));
        if (click != null) {
            r.setBackground(pressable(c, 0, RADIUS_MD));
            r.setOnClickListener(click);
        }
        r.setLayoutParams(new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        return r;
    }

    static TextView rowLabel(Context c, String label, boolean on) {
        TextView t = text(c, label, 15, on ? accent : TEXT_92);
        t.setLetterSpacing(0.04f);
        if (on) bold(t);
        return t;
    }

    /** 标签 + 下面一行小字 */
    static LinearLayout rowText(Context c, String label, String desc, boolean on) {
        LinearLayout box = new LinearLayout(c);
        box.setOrientation(LinearLayout.VERTICAL);
        box.addView(rowLabel(c, label, on));
        if (desc != null && !desc.isEmpty()) {
            TextView small = text(c, desc, 12, TEXT_50);
            small.setSingleLine(false);
            small.setLineSpacing(0, 1.2f);
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                    ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.topMargin = dp(c, 3);
            box.addView(small, lp);
        }
        return box;
    }

    static LinearLayout.LayoutParams grow() {
        return new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
    }

    static ImageView rowIcon(Context c, int res, int sizeDp, float opacity, int color) {
        ImageView v = icon(c, res, sizeDp);
        v.setAlpha(opacity);
        v.setImageTintList(ColorStateList.valueOf(color));
        return v;
    }

    static TextView value(Context c, String value) {
        TextView t = text(c, value, 13, TEXT_50);
        t.setMaxWidth(dp(c, 110));
        return t;
    }

    static TextView sectionLabel(Context c, String label) {
        TextView t = text(c, label, 12, TEXT_55);
        t.setSingleLine(false);
        t.setPadding(dp(c, 10), dp(c, 12), dp(c, 10), dp(c, 6));
        return t;
    }

    static TextView note(Context c, String value) {
        TextView t = text(c, value, 12, TEXT_50);
        t.setSingleLine(false);
        t.setLineSpacing(0, 1.4f);
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.setMargins(dp(c, 10), dp(c, 4), dp(c, 10), dp(c, 6));
        t.setLayoutParams(lp);
        return t;
    }

    /** .pp-chip */
    static TextView chip(Context c, String label, boolean on, View.OnClickListener click) {
        TextView t = text(c, label, 13, on ? WHITE : TEXT_90);
        if (on) bold(t);
        t.setGravity(Gravity.CENTER);
        t.setMinHeight(dp(c, 34));
        t.setPadding(dp(c, 12), 0, dp(c, 12), 0);
        int radius = dp(c, RADIUS_MD);
        GradientDrawable bg = on
                ? rect(alpha(accent, 0.22f), radius, dp(c, 1), accent)
                : rect(CHIP_BG, radius, dp(c, 1), CHIP_BORDER);
        t.setBackground(new RippleDrawable(ColorStateList.valueOf(HOVER), bg, rect(Color.WHITE, radius)));
        t.setOnClickListener(click);
        return t;
    }

    /** .pp-switch：40×23 */
    static final class Switch extends View {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private boolean on;

        Switch(Context c, boolean on, View.OnClickListener click) {
            super(c);
            this.on = on;
            setOnClickListener(click);
            setLayoutParams(new LinearLayout.LayoutParams(dp(c, 40), dp(c, 23)));
        }

        @Override
        protected void onDraw(Canvas canvas) {
            float h = getHeight();
            float w = getWidth();
            paint.setColor(isEnabled() ? (on ? accent : 0x38FFFFFF) : 0x18FFFFFF);
            canvas.drawRoundRect(new RectF(0, 0, w, h), h / 2, h / 2, paint);
            float pad = dp(getContext(), 2.5f);
            float r = (h - pad * 2) / 2;
            paint.setColor(isEnabled() ? WHITE : 0x99FFFFFF);
            canvas.drawCircle(on ? w - pad - r : pad + r, h / 2, r, paint);
        }
    }

    /** .pp-slider：标题行 + 4dp 轨道 + 18dp 白色圆点 */
    static final class Slider extends View {
        interface Listener {
            void onChange(int value);
        }

        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final int min;
        private final int max;
        private final int step;
        private final Listener listener;
        private int value;

        Slider(Context c, int min, int max, int step, int value, Listener listener) {
            super(c);
            this.min = min;
            this.max = max;
            this.step = step;
            this.value = value;
            this.listener = listener;
            setLayoutParams(new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, dp(c, 28)));
        }

        @Override
        protected void onDraw(Canvas canvas) {
            float r = dp(getContext(), 9);
            float left = r;
            float right = getWidth() - r;
            float cy = getHeight() / 2f;
            float x = left + (right - left) * (value - min) / (float) (max - min);
            float th = dp(getContext(), 2);
            paint.setColor(0x38FFFFFF);
            canvas.drawRoundRect(new RectF(left, cy - th, right, cy + th), th, th, paint);
            paint.setColor(accent);
            canvas.drawRoundRect(new RectF(left, cy - th, x, cy + th), th, th, paint);
            paint.setColor(0x66000000);
            canvas.drawCircle(x, cy + dp(getContext(), 1), r, paint);
            paint.setColor(WHITE);
            canvas.drawCircle(x, cy, r, paint);
        }

        @Override
        public boolean onTouchEvent(MotionEvent e) {
            if (e.getActionMasked() == MotionEvent.ACTION_DOWN) getParent().requestDisallowInterceptTouchEvent(true);
            float r = dp(getContext(), 9);
            float ratio = Math.max(0, Math.min(1, (e.getX() - r) / Math.max(1, getWidth() - 2 * r)));
            int next = min + Math.round(ratio * (max - min) / step) * step;
            if (next != value) {
                value = next;
                invalidate();
                listener.onChange(value);
            }
            return true;
        }
    }

    /** 一排可换行的 chip（.pp-chips），columns > 0 时按格子排（.pp-chips--grid） */
    static final class Chips extends ViewGroup {
        private final int columns;
        private final int gap;

        Chips(Context c, int columns) {
            super(c);
            this.columns = columns;
            this.gap = dp(c, 8);
            setPadding(dp(c, 8), dp(c, 4), dp(c, 8), dp(c, 8));
            setLayoutParams(new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        }

        @Override
        protected void onMeasure(int widthSpec, int heightSpec) {
            int width = MeasureSpec.getSize(widthSpec);
            int inner = width - getPaddingLeft() - getPaddingRight();
            int x = 0;
            int y = 0;
            int lineH = 0;
            int cell = columns > 0 ? (inner - gap * (columns - 1)) / columns : 0;
            for (int i = 0; i < getChildCount(); i++) {
                View child = getChildAt(i);
                if (columns > 0) {
                    child.measure(MeasureSpec.makeMeasureSpec(cell, MeasureSpec.EXACTLY), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));
                } else {
                    child.measure(MeasureSpec.makeMeasureSpec(inner, MeasureSpec.AT_MOST), MeasureSpec.makeMeasureSpec(0, MeasureSpec.UNSPECIFIED));
                }
                int w = child.getMeasuredWidth();
                if (x > 0 && x + w > inner) {
                    x = 0;
                    y += lineH + gap;
                    lineH = 0;
                }
                x += w + gap;
                lineH = Math.max(lineH, child.getMeasuredHeight());
            }
            setMeasuredDimension(width, getPaddingTop() + y + lineH + getPaddingBottom());
        }

        @Override
        protected void onLayout(boolean changed, int l, int t, int r, int b) {
            int inner = r - l - getPaddingLeft() - getPaddingRight();
            int x = 0;
            int y = 0;
            int lineH = 0;
            for (int i = 0; i < getChildCount(); i++) {
                View child = getChildAt(i);
                int w = child.getMeasuredWidth();
                if (x > 0 && x + w > inner) {
                    x = 0;
                    y += lineH + gap;
                    lineH = 0;
                }
                child.layout(getPaddingLeft() + x, getPaddingTop() + y, getPaddingLeft() + x + w, getPaddingTop() + y + child.getMeasuredHeight());
                x += w + gap;
                lineH = Math.max(lineH, child.getMeasuredHeight());
            }
        }
    }

    /** .vp-spinner：46dp，3dp 圆环，上方一截白色 */
    static final class Spinner extends View {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);

        Spinner(Context c) {
            super(c);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(dp(c, 3));
        }

        @Override
        protected void onDraw(Canvas canvas) {
            float s = paint.getStrokeWidth() / 2;
            RectF box = new RectF(s, s, getWidth() - s, getHeight() - s);
            paint.setColor(0x33FFFFFF);
            canvas.drawOval(box, paint);
            paint.setColor(WHITE);
            float angle = (System.currentTimeMillis() % 800) / 800f * 360f;
            canvas.drawArc(box, angle - 135, 90, false, paint);
            if (getVisibility() == VISIBLE) postInvalidateOnAnimation();
        }
    }
}
