package com.ultimate.remote;

import android.content.Context;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Typeface;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONObject;

/**
 * 字幕（.vp-subs）：每行一个圆角底块，样式跟网页的「字幕设置」一样——
 * 字号（随画面宽度）、离底部距离、颜色、阴影 / 细描边 / 粗描边、背景不透明度、字体、粗体。
 */
final class VpSubtitles extends LinearLayout {
    private String text = "";
    private float sizePx = 18;
    private int color = Color.WHITE;
    private int background = 0x59000000;
    private String edge = "shadow";
    private Typeface typeface = Typeface.DEFAULT;
    private int posPercent = 7;
    private int scale = 100;
    private int minBottomPx;
    private boolean small;

    VpSubtitles(Context c) {
        super(c);
        setOrientation(VERTICAL);
        setGravity(Gravity.CENTER_HORIZONTAL | Gravity.BOTTOM);
    }

    /** prefs：网页的 subPrefs */
    void setPrefs(JSONObject prefs) {
        if (prefs == null) prefs = new JSONObject();
        color = parse(prefs.optString("subColor", "#ffffff"));
        background = Math.round(prefs.optInt("subBg", 35) / 100f * 255) << 24;
        edge = prefs.optString("subEdge", "shadow");
        String font = prefs.optString("subFont", "default");
        Typeface base = "serif".equals(font) || "kai".equals(font) ? Typeface.SERIF : Typeface.DEFAULT;
        typeface = Typeface.create(base, prefs.optBoolean("subBold", false) ? Typeface.BOLD : Typeface.NORMAL);
        posPercent = prefs.optInt("subPos", 7);
        scale = prefs.optInt("subScale", 100);
        onHostSize();
    }

    private static int parse(String value) {
        try {
            return Color.parseColor(value);
        } catch (Exception e) {
            return Color.WHITE;
        }
    }

    /** 跟网页一样：字号 = clamp(15, 48, 宽 × 0.0125 + 9.5) × 字号比例 */
    private void applySize() {
        View parent = (View) getParent();
        float density = getResources().getDisplayMetrics().density;
        int width = parent != null && parent.getWidth() > 0 ? parent.getWidth() : getResources().getDisplayMetrics().widthPixels;
        float base = small ? 12 : Math.max(15, Math.min(48, width / density * 0.0125f + 9.5f));
        sizePx = base * scale / 100f * density;
    }

    /** 小窗里字小一些 */
    void setSmall(boolean on) {
        small = on;
        onHostSize();
    }

    /** 控制栏出现时字幕上移，不被挡住（网页是 max(位置, 150px)） */
    void setMinBottom(int px) {
        minBottomPx = px;
        reposition();
    }

    private void reposition() {
        ViewGroup.LayoutParams lp = getLayoutParams();
        if (!(lp instanceof MarginLayoutParams)) return;
        View parent = (View) getParent();
        int h = parent != null ? parent.getHeight() : 0;
        int bottom = Math.max(Math.round(h * posPercent / 100f), minBottomPx);
        MarginLayoutParams m = (MarginLayoutParams) lp;
        if (m.bottomMargin != bottom) {
            m.bottomMargin = bottom;
            setLayoutParams(m);
        }
    }

    void setText(String value) {
        String next = value == null ? "" : value;
        if (next.equals(text)) return;
        text = next;
        rebuild();
    }

    void onHostSize() {
        applySize();
        rebuild();
        reposition();
    }

    private TextView line(String value, boolean stroke) {
        TextView t = new TextView(getContext());
        t.setIncludeFontPadding(false);
        t.setText(value);
        t.setTextSize(TypedValue.COMPLEX_UNIT_PX, sizePx);
        t.setTypeface(typeface);
        t.setGravity(Gravity.CENTER);
        t.setLineSpacing(0, 1.1f);
        int padH = Vp.dp(getContext(), 8);
        int padV = Vp.dp(getContext(), 1);
        t.setPadding(padH, padV, padH, padV);
        if (stroke) {
            Paint p = t.getPaint();
            p.setStyle(Paint.Style.STROKE);
            p.setStrokeJoin(Paint.Join.ROUND);
            p.setStrokeWidth(sizePx * ("thick".equals(edge) ? 0.2f : 0.1f));
            t.setTextColor(Color.BLACK);
        } else {
            t.setTextColor(color);
            if ("shadow".equals(edge)) t.setShadowLayer(Vp.dp(getContext(), 3), 0, Vp.dp(getContext(), 1), Color.BLACK);
        }
        return t;
    }

    private void rebuild() {
        removeAllViews();
        if (text.isEmpty()) return;
        boolean stroke = "thin".equals(edge) || "thick".equals(edge);
        for (String value : text.split("\n")) {
            if (value.trim().isEmpty()) continue;
            FrameLayout box = new FrameLayout(getContext());
            if (Color.alpha(background) > 0) box.setBackground(Vp.rect(background, Vp.dp(getContext(), 4)));
            // 描边画在文字下面（paint-order: stroke fill），不吃掉笔画
            if (stroke) box.addView(line(value, true));
            box.addView(line(value, false));
            LayoutParams lp = new LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.topMargin = Vp.dp(getContext(), 2);
            addView(box, lp);
        }
    }
}
