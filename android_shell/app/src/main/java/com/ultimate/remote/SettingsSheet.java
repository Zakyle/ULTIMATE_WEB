package com.ultimate.remote;

import android.content.Context;
import android.graphics.Color;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.CompoundButton;
import android.widget.FrameLayout;
import android.widget.HorizontalScrollView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.SeekBar;
import android.widget.Switch;
import android.widget.TextView;

/**
 * 设置面板：横屏时从右边滑出（侧边栏），竖屏时从底部升起。改了立刻生效，面板不关。
 * 内容由调用方的 Filler 填：每次改动后整个重填（保持滚动位置），这样联动的项（比如关了双页就藏起封面单独）自然更新。
 */
final class SettingsSheet {
    interface Filler {
        void fill(SettingsSheet sheet);
    }

    interface IntPick {
        void pick(int index);
    }

    interface BoolPick {
        void pick(boolean on);
    }

    interface SliderLabel {
        String label(int value);
    }

    private final FrameLayout host;
    private final Context c;
    private final FrameLayout scrim;
    private final LinearLayout list;
    private final ScrollView scroll;
    private final Filler filler;
    private final Runnable onClose;
    private boolean closed;

    SettingsSheet(FrameLayout host, String title, Filler filler, Runnable onClose) {
        this.host = host;
        this.c = host.getContext();
        this.filler = filler;
        this.onClose = onClose;
        boolean side = host.getWidth() >= host.getHeight();

        scrim = new FrameLayout(c);
        scrim.setBackgroundColor(0x4D000000);
        scrim.setClickable(true);
        scrim.setOnClickListener(v -> close());

        LinearLayout panel = new LinearLayout(c);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setClickable(true);
        float r = Ui.dp(c, 18);
        android.graphics.drawable.GradientDrawable bg = new android.graphics.drawable.GradientDrawable();
        bg.setColor(Ui.PANEL);
        bg.setCornerRadii(side ? new float[]{r, r, 0, 0, 0, 0, r, r} : new float[]{r, r, r, r, 0, 0, 0, 0});
        panel.setBackground(bg);
        panel.setPadding(Ui.dp(c, 8), Ui.dp(c, 8), Ui.dp(c, 8), Ui.dp(c, 8));

        LinearLayout head = new LinearLayout(c);
        head.setGravity(Gravity.CENTER_VERTICAL);
        head.setPadding(Ui.dp(c, 12), 0, 0, 0);
        TextView titleView = Ui.text(c, title, 17, Ui.TEXT, true);
        head.addView(titleView, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        head.addView(Ui.icon(c, R.drawable.vp_close, 44, v -> close()));
        panel.addView(head);

        list = new LinearLayout(c);
        list.setOrientation(LinearLayout.VERTICAL);
        list.setPadding(Ui.dp(c, 8), 0, Ui.dp(c, 8), Ui.dp(c, 16));
        scroll = new ScrollView(c);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.addView(list);
        panel.addView(scroll, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        FrameLayout.LayoutParams lp;
        if (side) {
            int width = Math.min(Ui.dp(c, 400), Math.round(host.getWidth() * 0.5f));
            lp = new FrameLayout.LayoutParams(width, ViewGroup.LayoutParams.MATCH_PARENT, Gravity.END);
        } else {
            lp = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Math.round(host.getHeight() * 0.6f), Gravity.BOTTOM);
        }
        scrim.addView(panel, lp);
        host.addView(scrim, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        refill();

        // 滑入
        if (side) panel.setTranslationX(lp.width);
        else panel.setTranslationY(lp.height);
        panel.animate().translationX(0).translationY(0).setDuration(180).start();
    }

    boolean isOpen() {
        return !closed;
    }

    void close() {
        if (closed) return;
        closed = true;
        host.removeView(scrim);
        if (onClose != null) onClose.run();
    }

    /** 改动后重填，停在原来的滚动位置 */
    void refill() {
        if (closed) return;
        int y = scroll.getScrollY();
        list.removeAllViews();
        filler.fill(this);
        scroll.post(() -> scroll.scrollTo(0, y));
    }

    // ---------------------------------------------------------------- 行

    void section(String title) {
        TextView t = Ui.text(c, title, 13, Ui.ACCENT, true);
        t.setPadding(Ui.dp(c, 4), Ui.dp(c, list.getChildCount() == 0 ? 4 : 20), 0, Ui.dp(c, 6));
        list.addView(t);
    }

    private LinearLayout rowBox() {
        LinearLayout row = new LinearLayout(c);
        row.setOrientation(LinearLayout.VERTICAL);
        row.setPadding(Ui.dp(c, 12), Ui.dp(c, 10), Ui.dp(c, 12), Ui.dp(c, 10));
        row.setBackground(Ui.round(0x14FFFFFF, Ui.dp(c, 10)));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = Ui.dp(c, 4);
        list.addView(row, lp);
        return row;
    }

    private void addCaption(LinearLayout row, String label, String desc) {
        row.addView(Ui.text(c, label, 15, Ui.TEXT, false));
        if (desc != null && !desc.isEmpty()) {
            TextView d = Ui.text(c, desc, 12, Ui.TEXT_2, false);
            d.setSingleLine(false);
            d.setMaxLines(3);
            row.addView(d);
        }
    }

    /** 一组互斥的选项（分段按钮），选中的高亮 */
    void choice(String label, String desc, String[] options, int selected, IntPick pick) {
        LinearLayout row = rowBox();
        addCaption(row, label, desc);
        LinearLayout segs = new LinearLayout(c);
        segs.setPadding(0, Ui.dp(c, 8), 0, 0);
        for (int i = 0; i < options.length; i++) {
            final int index = i;
            TextView seg = Ui.text(c, options[i], 14, i == selected ? Color.BLACK : Ui.TEXT, i == selected);
            seg.setGravity(Gravity.CENTER);
            seg.setMinHeight(Ui.dp(c, 38));
            seg.setPadding(Ui.dp(c, 12), 0, Ui.dp(c, 12), 0);
            seg.setBackground(Ui.round(i == selected ? Ui.ACCENT : Ui.CHIP, Ui.dp(c, 19)));
            seg.setOnClickListener(v -> {
                if (index == selected) return;
                pick.pick(index);
                refill();
            });
            LinearLayout.LayoutParams lp = Ui.wrap();
            lp.rightMargin = Ui.dp(c, 6);
            segs.addView(seg, lp);
        }
        HorizontalScrollView hs = new HorizontalScrollView(c);
        hs.setHorizontalScrollBarEnabled(false);
        hs.addView(segs);
        row.addView(hs);
    }

    void toggle(String label, String desc, boolean on, BoolPick pick) {
        LinearLayout row = rowBox();
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setGravity(Gravity.CENTER_VERTICAL);
        LinearLayout text = new LinearLayout(c);
        text.setOrientation(LinearLayout.VERTICAL);
        addCaption(text, label, desc);
        row.addView(text, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        @SuppressWarnings("UseSwitchCompatOrMaterialCode")
        Switch sw = new Switch(c);
        sw.setChecked(on);
        sw.setOnCheckedChangeListener((CompoundButton b, boolean value) -> {
            pick.pick(value);
            row.post(this::refill);
        });
        row.addView(sw);
        row.setOnClickListener(v -> sw.toggle());
    }

    /** 滑块：拖动时 live 实时调用（预览），松手后 done 调用（保存） */
    void slider(String label, int min, int max, int value, SliderLabel format, IntPick live, IntPick done) {
        LinearLayout row = rowBox();
        LinearLayout top = new LinearLayout(c);
        top.addView(Ui.text(c, label, 15, Ui.TEXT, false), new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        TextView now = Ui.text(c, format.label(value), 14, Ui.ACCENT, false);
        top.addView(now);
        row.addView(top);
        SeekBar bar = new SeekBar(c);
        bar.setMax(max - min);
        bar.setProgress(value - min);
        bar.setPadding(Ui.dp(c, 4), Ui.dp(c, 10), Ui.dp(c, 4), Ui.dp(c, 4));
        bar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar s, int progress, boolean fromUser) {
                if (!fromUser) return;
                now.setText(format.label(progress + min));
                if (live != null) live.pick(progress + min);
            }

            @Override
            public void onStartTrackingTouch(SeekBar s) {
            }

            @Override
            public void onStopTrackingTouch(SeekBar s) {
                if (done != null) done.pick(s.getProgress() + min);
            }
        });
        row.addView(bar);
    }

    /** 一个普通按钮行（比如「把设置恢复默认」） */
    void action(String label, String desc, Runnable run) {
        LinearLayout row = rowBox();
        addCaption(row, label, desc);
        row.setOnClickListener(v -> {
            run.run();
            refill();
        });
    }

    View root() {
        return scrim;
    }
}
