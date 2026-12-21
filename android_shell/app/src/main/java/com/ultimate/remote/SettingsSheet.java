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
 *
 * 可以分页（顶上一排页签）、在页签上面钉一块常驻内容（比如预设），选项可以是带小图的卡片。
 * 设成「透视」时拖滑块面板变淡，能看到后面画面的变化。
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

    /** 卡片：小图 + 名字；longPress 可空 */
    static final class Card {
        final View visual;
        final String name;
        final Runnable longPress;

        Card(View visual, String name) {
            this(visual, name, null);
        }

        Card(View visual, String name, Runnable longPress) {
            this.visual = visual;
            this.name = name;
            this.longPress = longPress;
        }
    }

    private final FrameLayout host;
    private final Context c;
    private final FrameLayout scrim;
    private final LinearLayout panel;
    private final LinearLayout pinned;
    private final LinearLayout tabBar;
    private final LinearLayout list;
    private final ScrollView scroll;
    private final Filler filler;
    private final Runnable onClose;
    private final String[] tabs;
    private LinearLayout target;
    private int tab;
    private boolean seeThrough;
    private boolean closed;

    SettingsSheet(FrameLayout host, String title, Filler filler, Runnable onClose) {
        this(host, title, null, 0, filler, onClose);
    }

    SettingsSheet(FrameLayout host, String title, String[] tabs, int tab, Filler filler, Runnable onClose) {
        this.host = host;
        this.c = host.getContext();
        this.filler = filler;
        this.onClose = onClose;
        this.tabs = tabs;
        this.tab = tab;
        boolean side = host.getWidth() >= host.getHeight();

        scrim = new FrameLayout(c);
        scrim.setBackgroundColor(0x4D000000);
        scrim.setClickable(true);
        scrim.setOnClickListener(v -> close());

        panel = new LinearLayout(c);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setClickable(true);
        float r = Ui.dp(c, 22);
        android.graphics.drawable.GradientDrawable bg = new android.graphics.drawable.GradientDrawable();
        bg.setColor(Ui.PANEL);
        bg.setCornerRadii(side ? new float[]{r, r, 0, 0, 0, 0, r, r} : new float[]{r, r, r, r, 0, 0, 0, 0});
        panel.setBackground(bg);
        panel.setPadding(Ui.dp(c, 8), Ui.dp(c, 8), Ui.dp(c, 8), Ui.dp(c, 8));

        LinearLayout head = new LinearLayout(c);
        head.setGravity(Gravity.CENTER_VERTICAL);
        head.setPadding(Ui.dp(c, 12), 0, 0, 0);
        TextView titleView = Ui.text(c, title, 18, Ui.TEXT, true);
        head.addView(titleView, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        head.addView(Ui.icon(c, R.drawable.vp_close, 44, v -> close()));
        panel.addView(head);

        pinned = new LinearLayout(c);
        pinned.setOrientation(LinearLayout.VERTICAL);
        pinned.setPadding(Ui.dp(c, 8), 0, Ui.dp(c, 8), 0);
        panel.addView(pinned);

        tabBar = new LinearLayout(c);
        tabBar.setPadding(Ui.dp(c, 3), Ui.dp(c, 3), Ui.dp(c, 3), Ui.dp(c, 3));
        tabBar.setBackground(Ui.round(0x1FFFFFFF, Ui.dp(c, 12)));
        LinearLayout.LayoutParams tabLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        tabLp.setMargins(Ui.dp(c, 8), Ui.dp(c, 10), Ui.dp(c, 8), Ui.dp(c, 4));
        tabBar.setVisibility(tabs == null ? View.GONE : View.VISIBLE);
        panel.addView(tabBar, tabLp);

        list = new LinearLayout(c);
        list.setOrientation(LinearLayout.VERTICAL);
        list.setPadding(Ui.dp(c, 8), 0, Ui.dp(c, 8), Ui.dp(c, 16));
        scroll = new ScrollView(c);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.addView(list);
        panel.addView(scroll, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f));

        FrameLayout.LayoutParams lp;
        if (side) {
            int width = Math.min(Ui.dp(c, 440), Math.round(host.getWidth() * 0.5f));
            lp = new FrameLayout.LayoutParams(width, ViewGroup.LayoutParams.MATCH_PARENT, Gravity.END);
        } else {
            lp = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Math.round(host.getHeight() * 0.62f), Gravity.BOTTOM);
        }
        scrim.addView(panel, lp);
        host.addView(scrim, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        refill();

        // 滑入
        if (side) panel.setTranslationX(lp.width);
        else panel.setTranslationY(lp.height);
        panel.animate().translationX(0).translationY(0).setDuration(200).start();
    }

    boolean isOpen() {
        return !closed;
    }

    int tab() {
        return tab;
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
        fillAll();
        scroll.post(() -> scroll.scrollTo(0, y));
    }

    private void fillAll() {
        pinned.removeAllViews();
        list.removeAllViews();
        seeThrough = false;
        target = list;
        buildTabs();
        filler.fill(this);
        // 透视：调色彩时不压暗背后的画面
        scrim.setBackgroundColor(seeThrough ? Color.TRANSPARENT : 0x4D000000);
    }

    private void buildTabs() {
        tabBar.removeAllViews();
        if (tabs == null) return;
        for (int i = 0; i < tabs.length; i++) {
            final int index = i;
            boolean on = i == tab;
            TextView t = Ui.text(c, tabs[i], 14, on ? Ui.TEXT : Ui.TEXT_2, on);
            t.setGravity(Gravity.CENTER);
            t.setMinHeight(Ui.dp(c, 36));
            if (on) t.setBackground(Ui.round(0x33FFFFFF, Ui.dp(c, 10)));
            t.setOnClickListener(v -> {
                if (index == tab) return;
                tab = index;
                fillAll();
                scroll.scrollTo(0, 0);
            });
            tabBar.addView(t, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        }
    }

    /** 这一页拖滑块时面板变淡，背景不压暗，能看到画面跟着变 */
    void seeThrough() {
        seeThrough = true;
    }

    /** 往页签上面那块常驻区域里填（每个页签都看得到） */
    void pinned(Runnable fill) {
        target = pinned;
        fill.run();
        target = list;
    }

    // ---------------------------------------------------------------- 行

    void section(String title) {
        TextView t = Ui.text(c, title, 13, Ui.ACCENT, true);
        t.setPadding(Ui.dp(c, 4), Ui.dp(c, target.getChildCount() == 0 ? 8 : 20), 0, Ui.dp(c, 6));
        target.addView(t);
    }

    private LinearLayout rowBox() {
        LinearLayout row = new LinearLayout(c);
        row.setOrientation(LinearLayout.VERTICAL);
        row.setPadding(Ui.dp(c, 14), Ui.dp(c, 11), Ui.dp(c, 14), Ui.dp(c, 11));
        row.setBackground(Ui.round(0x14FFFFFF, Ui.dp(c, 14)));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        lp.topMargin = Ui.dp(c, 5);
        target.addView(row, lp);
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

    /** 一组带小图的卡片（互斥），选中的描边高亮；columns 列一行，放不下换行 */
    void cards(String label, String desc, int columns, Card[] cards, int selected, IntPick pick) {
        if (label != null) section(label);
        if (desc != null && !desc.isEmpty()) {
            TextView d = Ui.text(c, desc, 12, Ui.TEXT_2, false);
            d.setSingleLine(false);
            d.setPadding(Ui.dp(c, 4), 0, Ui.dp(c, 4), Ui.dp(c, 4));
            target.addView(d);
        }
        LinearLayout line = null;
        for (int i = 0; i < cards.length; i++) {
            if (i % columns == 0) {
                line = new LinearLayout(c);
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
                lp.topMargin = Ui.dp(c, 6);
                target.addView(line, lp);
            }
            final int index = i;
            Card card = cards[i];
            boolean on = i == selected;
            LinearLayout box = new LinearLayout(c);
            box.setOrientation(LinearLayout.VERTICAL);
            box.setGravity(Gravity.CENTER_HORIZONTAL);
            box.setPadding(Ui.dp(c, 6), Ui.dp(c, 10), Ui.dp(c, 6), Ui.dp(c, 8));
            android.graphics.drawable.GradientDrawable shape = Ui.round(on ? 0x2E4CC2FF : 0x14FFFFFF, Ui.dp(c, 14));
            shape.setStroke(Ui.dp(c, on ? 2 : 1), on ? Ui.ACCENT : 0x1AFFFFFF);
            box.setBackground(shape);
            if (card.visual != null) {
                card.visual.setActivated(on);
                box.addView(card.visual, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(c, 40)));
            }
            TextView name = Ui.text(c, card.name, 13, on ? Ui.TEXT : Ui.TEXT_2, on);
            name.setGravity(Gravity.CENTER);
            name.setSingleLine(true);
            LinearLayout.LayoutParams nameLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            nameLp.topMargin = Ui.dp(c, 6);
            box.addView(name, nameLp);
            box.setOnClickListener(v -> {
                pick.pick(index);
                refill();
            });
            if (card.longPress != null) {
                box.setOnLongClickListener(v -> {
                    card.longPress.run();
                    return true;
                });
            }
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f);
            lp.setMargins(i % columns == 0 ? 0 : Ui.dp(c, 3), 0, i % columns == columns - 1 ? 0 : Ui.dp(c, 3), 0);
            line.addView(box, lp);
        }
        // 最后一行不满：补空位，卡片宽度和上面一样
        int rest = cards.length % columns;
        if (rest != 0 && line != null) {
            for (int i = rest; i < columns; i++) {
                LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(0, 1, 1f);
                lp.setMargins(Ui.dp(c, 3), 0, Ui.dp(c, 3), 0);
                line.addView(new View(c), lp);
            }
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
        TextView now = Ui.text(c, format.label(value), 14, Ui.ACCENT, true);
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
                // 透视：拖着的时候面板变淡，看得到后面画面的变化
                if (seeThrough) panel.animate().alpha(0.25f).setDuration(150).start();
            }

            @Override
            public void onStopTrackingTouch(SeekBar s) {
                if (seeThrough) panel.animate().alpha(1f).setDuration(150).start();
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
