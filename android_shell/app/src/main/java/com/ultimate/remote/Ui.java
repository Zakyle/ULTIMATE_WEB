package com.ultimate.remote;

import android.content.Context;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.List;

/** 原生播放器和查看器共用的小控件：深色半透明、圆角，平板上按钮够大好点。 */
final class Ui {
    static final int TEXT = Color.WHITE;
    static final int TEXT_2 = 0xB3FFFFFF;
    static final int PANEL = 0xF0202022;
    static final int CHIP = 0x33FFFFFF;
    static final int ACCENT = 0xFF4CC2FF;

    private Ui() {
    }

    static int dp(Context c, float value) {
        return Math.round(TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, value, c.getResources().getDisplayMetrics()));
    }

    static GradientDrawable round(int color, float radiusPx) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(radiusPx);
        return d;
    }

    static TextView text(Context c, String value, float sp, int color, boolean bold) {
        TextView t = new TextView(c);
        t.setText(value);
        t.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        t.setTextColor(color);
        t.setSingleLine(true);
        t.setEllipsize(android.text.TextUtils.TruncateAt.END);
        if (bold) t.setTypeface(Typeface.DEFAULT_BOLD);
        return t;
    }

    /** 文字小按钮（字幕、倍速这类） */
    static TextView chip(Context c, String label, View.OnClickListener click) {
        TextView t = text(c, label, 14, TEXT, false);
        t.setGravity(Gravity.CENTER);
        int h = dp(c, 14);
        t.setPadding(h, 0, h, 0);
        t.setMinHeight(dp(c, 40));
        t.setBackground(round(CHIP, dp(c, 20)));
        t.setOnClickListener(click);
        return t;
    }

    static ImageButton icon(Context c, int res, int sizeDp, View.OnClickListener click) {
        ImageButton b = new ImageButton(c);
        b.setImageResource(res);
        b.setBackground(round(0x00000000, dp(c, sizeDp)));
        b.setScaleType(android.widget.ImageView.ScaleType.FIT_CENTER);
        int pad = dp(c, sizeDp / 5f);
        b.setPadding(pad, pad, pad, pad);
        b.setOnClickListener(click);
        b.setLayoutParams(new LinearLayout.LayoutParams(dp(c, sizeDp), dp(c, sizeDp)));
        return b;
    }

    static LinearLayout.LayoutParams wrap() {
        return new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
    }

    static FrameLayout.LayoutParams frame(int w, int h, int gravity) {
        return new FrameLayout.LayoutParams(w, h, gravity);
    }

    static String time(double seconds) {
        if (!(seconds >= 0) || Double.isInfinite(seconds)) seconds = 0;
        long s = (long) seconds;
        long h = s / 3600;
        long m = (s % 3600) / 60;
        long r = s % 60;
        return h > 0 ? String.format(java.util.Locale.US, "%d:%02d:%02d", h, m, r)
                : String.format(java.util.Locale.US, "%d:%02d", m, r);
    }

    /** 带十分之一秒：1:23.4（A-B 循环微调用） */
    static String timePrecise(double seconds) {
        if (!(seconds >= 0) || Double.isInfinite(seconds)) seconds = 0;
        long tenths = Math.round(seconds * 10);
        return time(tenths / 10) + "." + (tenths % 10);
    }

    /** 选项面板里的一行 */
    static final class Option {
        final String label;
        final String detail;
        final boolean checked;
        final boolean enabled;
        final Runnable action;

        Option(String label, String detail, boolean checked, Runnable action) {
            this(label, detail, checked, true, action);
        }

        Option(String label, String detail, boolean checked, boolean enabled, Runnable action) {
            this.label = label;
            this.detail = detail;
            this.checked = checked;
            this.enabled = enabled;
            this.action = action;
        }
    }

    /**
     * 右侧弹出的选项面板（平板上像侧边栏）。点外面或选了一项就关掉。
     * host 是要盖住的那一层；返回面板根视图，调用方可以自己移走。
     */
    static View sheet(FrameLayout host, String title, List<Option> options, Runnable onClose) {
        Context c = host.getContext();
        FrameLayout scrim = new FrameLayout(c);
        scrim.setBackgroundColor(0x66000000);
        scrim.setClickable(true);

        LinearLayout panel = new LinearLayout(c);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setBackground(round(PANEL, dp(c, 16)));
        int pad = dp(c, 12);
        panel.setPadding(pad, pad, pad, pad);
        panel.setClickable(true);

        TextView head = text(c, title, 16, TEXT, true);
        head.setPadding(dp(c, 8), dp(c, 4), dp(c, 8), dp(c, 10));
        panel.addView(head);

        LinearLayout list = new LinearLayout(c);
        list.setOrientation(LinearLayout.VERTICAL);
        ScrollView scroll = new ScrollView(c);
        scroll.addView(list);
        panel.addView(scroll, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        Runnable close = () -> {
            host.removeView(scrim);
            if (onClose != null) onClose.run();
        };
        for (Option option : options) {
            LinearLayout row = new LinearLayout(c);
            row.setOrientation(LinearLayout.VERTICAL);
            row.setPadding(dp(c, 12), dp(c, 10), dp(c, 12), dp(c, 10));
            row.setBackground(round(option.checked ? 0x334CC2FF : 0x00000000, dp(c, 10)));
            TextView label = text(c, (option.checked ? "✓  " : "") + option.label, 15,
                    option.enabled ? (option.checked ? ACCENT : TEXT) : 0x66FFFFFF, option.checked);
            row.addView(label);
            if (option.detail != null && !option.detail.isEmpty()) {
                TextView detail = text(c, option.detail, 12, TEXT_2, false);
                detail.setSingleLine(false);
                detail.setMaxLines(2);
                row.addView(detail);
            }
            if (option.enabled) {
                row.setOnClickListener(v -> {
                    close.run();
                    if (option.action != null) option.action.run();
                });
            }
            list.addView(row, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        }

        int width = Math.min(dp(c, 360), Math.round(host.getWidth() * 0.9f));
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(width > 0 ? width : dp(c, 340),
                ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.END | Gravity.CENTER_VERTICAL);
        int margin = dp(c, 16);
        lp.setMargins(margin, margin, margin, margin);
        scrim.addView(panel, lp);
        scrim.setOnClickListener(v -> close.run());
        host.addView(scrim, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        return scrim;
    }
}
