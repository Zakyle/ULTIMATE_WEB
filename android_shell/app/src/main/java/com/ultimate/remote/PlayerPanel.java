package com.ultimate.remote;

import android.content.Context;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.List;
import java.util.Locale;

/**
 * 播放器的设置面板，照着网页 PlayerPanel.vue 画：右下角浮出的深色圆角卡片，
 * 「⋯」进去是根菜单，各个子页面有返回箭头；倍速面板挂在右上角。
 */
final class PlayerPanel {
    private static final String[][] PLAY_MODES = {
            {"next", "顺序播放", "播完自动播放下一集"},
            {"loop", "单集循环", "播完从头重播这一集"},
            {"pause", "播完暂停", "播完停在最后"}};
    private static final Object[][] SLEEP_OPTIONS = {
            {"off", "不开启"}, {"episode", "播完当前这集"}, {15, "15 分钟后"}, {30, "30 分钟后"},
            {45, "45 分钟后"}, {60, "60 分钟后"}, {90, "90 分钟后"}};
    private static final int[] SEEK_STEPS = {5, 10, 15, 30};
    private static final String[][] KERNELS = {
            {"auto", "自动", "先用系统解码器（省电），放不了自动换 mpv"},
            {"media3", "系统解码（Media3）", "硬件解码，省电，HDR 由系统处理"},
            {"mpv", "mpv", "格式最全，能显示 ASS 特效字幕"}};

    private final PlayerOverlay p;
    private final Context c;
    private final Card card;
    private final ScrollView scroll;
    private final LinearLayout body;
    private String page = "";
    private boolean fromMore;
    private boolean open;
    private int padSide;

    PlayerPanel(PlayerOverlay overlay) {
        p = overlay;
        c = overlay.getContext();
        card = new Card(c);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackground(Vp.rect(Vp.PANEL_BG, Vp.dp(c, Vp.RADIUS_LG), Vp.dp(c, 1), Vp.PANEL_BORDER));
        card.setClickable(true);
        card.setElevation(Vp.dp(c, 12));
        card.setClipToOutline(true);
        scroll = new ScrollView(c);
        scroll.setVerticalScrollBarEnabled(false);
        scroll.setOverScrollMode(View.OVER_SCROLL_NEVER);
        body = new LinearLayout(c);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(Vp.dp(c, 8), Vp.dp(c, 8), Vp.dp(c, 8), Vp.dp(c, 8));
        scroll.addView(body, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        card.addView(scroll, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
    }

    String page() {
        return open ? page : "";
    }

    boolean isOpen() {
        return open;
    }

    boolean inMore() {
        return open && ("more".equals(page) || fromMore);
    }

    void show(FrameLayout wrap, String next, boolean viaMore, int pad) {
        boolean wasOpen = open;
        page = next;
        fromMore = viaMore;
        open = true;
        padSide = pad;
        if (card.getParent() == null) wrap.addView(card);
        wrap.setVisibility(View.VISIBLE);
        relayout(wrap, pad);
        render();
        scroll.scrollTo(0, 0);
        if (!wasOpen) {
            card.setAlpha(0f);
            card.setTranslationY(Vp.dp(c, 8));
            card.animate().alpha(1f).translationY(0).setDuration(180).start();
        }
    }

    void hide(FrameLayout wrap) {
        open = false;
        card.animate().cancel();
        card.animate().alpha(0f).translationY(Vp.dp(c, 8)).setDuration(150).withEndAction(() -> {
            if (!open) {
                wrap.setVisibility(View.GONE);
                wrap.removeView(card);
            }
        }).start();
    }

    /** 返回键：子页面回上一层；已经在第一层就返回 false（由外面关面板） */
    boolean back() {
        if ("subtitleStyle".equals(page)) {
            go("subtitle", fromMore);
            return true;
        }
        if (fromMore && !"more".equals(page)) {
            go("more", false);
            return true;
        }
        return false;
    }

    private void go(String next, boolean viaMore) {
        page = next;
        fromMore = viaMore;
        View wrap = (View) card.getParent();
        if (wrap instanceof FrameLayout) relayout((FrameLayout) wrap, padSide);
        render();
        scroll.scrollTo(0, 0);
        p.refreshChrome();
    }

    /** 位置：右下角（离底 112、离顶 56），倍速面板挂右上角；宽 300（选集 320、信息 340），屏幕窄就缩 */
    void relayout(FrameLayout wrap, int pad) {
        padSide = pad;
        if (!open) return;
        int width = "info".equals(page) ? 340 : "playlist".equals(page) ? 320 : 300;
        int available = (wrap.getWidth() > 0 ? wrap.getWidth() : c.getResources().getDisplayMetrics().widthPixels) - pad * 2;
        int w = Math.min(Vp.dp(c, width), available);
        int h = wrap.getHeight() > 0 ? wrap.getHeight() : c.getResources().getDisplayMetrics().heightPixels;
        boolean speed = "speed".equals(page);
        int top = Vp.dp(c, speed ? 88 : 56);
        int bottom = Vp.dp(c, speed ? 24 : 112);
        if (h - top - bottom < Vp.dp(c, 200)) {
            top = Vp.dp(c, 12);
            bottom = Vp.dp(c, 12);
        }
        card.maxHeight = h - top - bottom;
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(w, ViewGroup.LayoutParams.WRAP_CONTENT,
                Gravity.END | (speed ? Gravity.TOP : Gravity.BOTTOM));
        lp.rightMargin = pad;
        if (speed) lp.topMargin = top;
        else lp.bottomMargin = bottom;
        card.setLayoutParams(lp);
    }

    void refresh() {
        if (!open) return;
        int y = scroll.getScrollY();
        render();
        scroll.post(() -> scroll.scrollTo(0, y));
    }

    // ================================================================ 页面

    private void render() {
        body.removeAllViews();
        String title = title();
        if (!title.isEmpty()) head(title);
        switch (page) {
            case "more":
                more();
                break;
            case "speed":
                speed();
                break;
            case "playlist":
                playlist();
                break;
            case "quality":
                quality();
                break;
            case "mode":
                mode();
                break;
            case "skip":
                skip();
                break;
            case "picture":
                picture();
                break;
            case "subtitle":
                subtitle();
                break;
            case "subtitleStyle":
                subtitleStyle();
                break;
            case "audio":
                audio();
                break;
            case "sleep":
                sleep();
                break;
            case "info":
                info();
                break;
            case "settings":
                settings();
                break;
            case "kernel":
                kernel();
                break;
            case "enhance":
                enhance();
                break;
            case "abloop":
                abloop();
                break;
            default:
                break;
        }
    }

    private String title() {
        switch (page) {
            case "speed":
                return "倍速";
            case "playlist":
                return "选集";
            case "quality":
                return "画质";
            case "mode":
                return "播放模式";
            case "skip":
                return "片头片尾";
            case "picture":
                return "画面";
            case "subtitle":
                return "字幕";
            case "subtitleStyle":
                return "字幕设置";
            case "audio":
                return "音轨";
            case "sleep":
                return "定时关闭";
            case "info":
                return "视频信息";
            case "settings":
                return "更多设置";
            case "kernel":
                return "播放内核";
            case "enhance":
                return "画质增强";
            case "abloop":
                return "A-B 循环";
            default:
                return "";
        }
    }

    /** .pp-head：15 号粗体，子页面左边有返回箭头 */
    private void head(String title) {
        LinearLayout row = new LinearLayout(c);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(Vp.dp(c, 6), Vp.dp(c, 4), Vp.dp(c, 10), Vp.dp(c, 8));
        if (fromMore || "subtitleStyle".equals(page)) {
            Vp.Btn backBtn = new Vp.Btn(c, R.drawable.vp_arrow_left, 32, 20, v -> back());
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(Vp.dp(c, 32), Vp.dp(c, 32));
            lp.rightMargin = Vp.dp(c, 4);
            row.addView(backBtn, lp);
        } else {
            row.setPadding(Vp.dp(c, 10), Vp.dp(c, 8), Vp.dp(c, 10), Vp.dp(c, 8));
        }
        row.addView(Vp.bold(Vp.text(c, title, 15, Vp.WHITE)));
        body.addView(row);
    }

    private void add(View v) {
        if (v.getLayoutParams() == null) {
            v.setLayoutParams(new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        }
        body.addView(v);
    }

    private ImageView check() {
        return Vp.rowIcon(c, R.drawable.vp_check, 18, 1f, Vp.accent);
    }

    /** 可选的一行（.pp-row--option）：选中时文字强调色加粗，右边打勾 */
    private LinearLayout option(String label, String desc, boolean on, View.OnClickListener click) {
        LinearLayout row = Vp.row(c, click);
        row.addView(Vp.rowText(c, label, desc, on), Vp.grow());
        if (on) row.addView(check());
        return row;
    }

    /** 进下一层的一行（.pp-row--link）：图标 + 文字 + 值 + 箭头 */
    private LinearLayout link(int icon, String label, String value, boolean chevron, View.OnClickListener click) {
        LinearLayout row = Vp.row(c, click);
        if (icon != 0) {
            ImageView i = Vp.rowIcon(c, icon, 19, 0.85f, Vp.WHITE);
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) i.getLayoutParams();
            lp.rightMargin = Vp.dp(c, 12);
            row.addView(i, lp);
        }
        row.addView(Vp.rowLabel(c, label, false), Vp.grow());
        if (value != null && !value.isEmpty()) {
            TextView v = Vp.value(c, value);
            v.setPadding(Vp.dp(c, 8), 0, Vp.dp(c, 4), 0);
            row.addView(v);
        }
        if (chevron) row.addView(Vp.rowIcon(c, R.drawable.vp_chevron, 17, 0.5f, Vp.WHITE));
        return row;
    }

    private LinearLayout switchRow(String label, String desc, boolean on, View.OnClickListener click) {
        LinearLayout row = Vp.row(c, null);
        row.addView(Vp.rowText(c, label, desc, false), Vp.grow());
        Vp.Switch s = new Vp.Switch(c, on, click);
        LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) s.getLayoutParams();
        lp.leftMargin = Vp.dp(c, 12);
        row.addView(s, lp);
        return row;
    }

    private Vp.Chips chips(int columns) {
        Vp.Chips g = new Vp.Chips(c, columns);
        add(g);
        return g;
    }

    // ---- 根菜单（⋯）

    private void more() {
        List<String> brief = p.infoChips();
        String infoBrief = brief.size() > 2 ? brief.get(0) + " · " + brief.get(1) : String.join(" · ", brief);
        add(link(R.drawable.vp_info, "视频信息", infoBrief, true, v -> go("info", true)));
        boolean skipOn = p.skip.optBoolean("enabled") && (p.skip.optDouble("intro", 0) > 0 || p.skip.optDouble("outro", 0) > 0);
        add(link(R.drawable.vp_skip, "片头片尾", skipOn ? "已开启" : "", true, v -> go("skip", true)));
        add(link(R.drawable.vp_loop, "A-B 循环", p.abSummary(), true, v -> go("abloop", true)));
        List<String> enhance = new java.util.ArrayList<>();
        if (p.kernel != null && p.kernel.supportsEnhance()) {
            if (!"off".equals(p.enhanceScale())) enhance.add(PlayerOverlay.scaleLabel(p.enhanceScale()));
            if (p.enhanceInterp()) enhance.add("补帧");
        }
        if (p.info.optBoolean("hdr") && p.hdrStatus().startsWith("系统直接")) enhance.add(0, "HDR");
        add(link(R.drawable.vp_enhance, "画质增强", String.join(" · ", enhance), true, v -> go("enhance", true)));
        add(link(R.drawable.vp_picture, "画面", p.aspectLabel(), true, v -> go("picture", true)));
        String sleep = p.sleepRemaining();
        if (sleep.isEmpty() && "episode".equals(String.valueOf(p.sleepMode))) sleep = "播完这集";
        add(link(R.drawable.vp_timer, "定时关闭", sleep, true, v -> go("sleep", true)));
        add(link(R.drawable.vp_settings, "播放内核", kernelValue(), true, v -> go("kernel", true)));
        add(link(R.drawable.vp_settings, "更多设置", "", true, v -> go("settings", true)));
    }

    private String kernelValue() {
        String current = p.kernel == null ? "" : "mpv".equals(p.kernel.name()) ? "mpv" : "Media3";
        return "auto".equals(p.prefs.getString("kernel", "auto")) ? "自动 · " + current : current;
    }

    // ---- 倍速

    private void speed() {
        Vp.Chips g = chips(4);
        for (double r : PlayerOverlay.RATES) {
            g.addView(Vp.chip(c, PlayerOverlay.rateLabel(r) + "x", Math.abs(r - p.rate) < 0.001, v -> p.setRate(r)));
        }
        add(Vp.note(c, "触屏长按画面临时倍速，按住左右移动换倍数"));
    }

    // ---- 选集（.pp-episode）

    private void playlist() {
        JSONArray episodes = p.info.optJSONArray("episodes");
        int current = p.info.optInt("currentEpisode", -1);
        if (episodes == null) return;
        View currentView = null;
        for (int i = 0; i < episodes.length(); i++) {
            JSONObject ep = episodes.optJSONObject(i);
            if (ep == null) continue;
            int index = ep.optInt("index", i);
            boolean on = index == current;
            LinearLayout row = new LinearLayout(c);
            row.setGravity(Gravity.CENTER_VERTICAL);
            row.setMinimumHeight(Vp.dp(c, 44));
            row.setPadding(Vp.dp(c, 12), Vp.dp(c, 8), Vp.dp(c, 12), Vp.dp(c, 8));
            int radius = Vp.dp(c, Vp.RADIUS_MD);
            row.setBackground(new android.graphics.drawable.RippleDrawable(ColorStateList.valueOf(Vp.HOVER),
                    Vp.rect(on ? Vp.alpha(Vp.accent, 0.25f) : 0x0DFFFFFF, radius, on ? Vp.dp(c, 1) : 0, Vp.accent),
                    Vp.rect(Color.WHITE, radius)));
            row.setOnClickListener(v -> p.selectEpisode(index));
            String label = ep.optString("label");
            TextView idx = Vp.bold(Vp.text(c, label.isEmpty() ? String.valueOf(index) : label, 14, on ? Vp.accent : Vp.WHITE));
            idx.setMinWidth(Vp.dp(c, 30));
            row.addView(idx);
            TextView name = Vp.text(c, ep.optString("name"), 14, on ? Vp.WHITE : Vp.TEXT_90);
            name.setPadding(Vp.dp(c, 10), 0, 0, 0);
            row.addView(name, Vp.grow());
            LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT);
            lp.bottomMargin = Vp.dp(c, 6);
            row.setLayoutParams(lp);
            add(row);
            if (on) currentView = row;
        }
        View target = currentView;
        if (target != null) scroll.post(() -> scroll.scrollTo(0, Math.max(0, target.getTop() - Vp.dp(c, 60))));
    }

    // ---- 画质

    private void quality() {
        JSONArray qualities = p.info.optJSONArray("qualities");
        if (qualities == null) return;
        String current = String.valueOf(p.info.opt("quality"));
        for (int i = 0; i < qualities.length(); i++) {
            JSONObject q = qualities.optJSONObject(i);
            if (q == null) continue;
            Object value = q.opt("value");
            add(option(q.optString("name"), null, String.valueOf(value).equals(current), v -> p.selectQuality(value)));
        }
    }

    // ---- 播放模式

    private void mode() {
        for (String[] m : PLAY_MODES) add(option(m[1], m[2], m[0].equals(p.playMode), v -> p.setPlayMode(m[0])));
    }

    // ---- A-B 循环

    private void abloop() {
        LinearLayout status = new LinearLayout(c);
        status.setGravity(Gravity.CENTER_VERTICAL);
        status.setPadding(Vp.dp(c, 10), Vp.dp(c, 6), Vp.dp(c, 10), Vp.dp(c, 4));
        status.addView(Vp.text(c, p.abActive() ? "正在循环" : p.abA >= 0 ? "已定 A 点" : "未设置", 14, Vp.TEXT_92), Vp.grow());
        String range = p.abSummary();
        status.addView(Vp.bold(Vp.text(c, range.isEmpty() ? "—" : range, 13, p.abA >= 0 ? Vp.accent : Vp.TEXT_50)));
        add(status);

        Vp.Chips mark = chips(0);
        mark.addView(Vp.chip(c, "当前位置设为 A", false, v -> p.abMarkA()));
        mark.addView(Vp.chip(c, "当前位置设为 B", false, v -> p.abMarkB()));
        if (p.abA >= 0) mark.addView(Vp.chip(c, "跳到 A", false, v -> p.abJumpToA()));
        if (p.abA >= 0) mark.addView(Vp.chip(c, "取消循环", false, v -> p.abClear()));

        String[][] parts = {{"A", "微调 A 点"}, {"B", "微调 B 点"}};
        double[] steps = {-1, -0.1, 0.1, 1};
        for (String[] part : parts) {
            boolean isA = "A".equals(part[0]);
            if (isA ? p.abA < 0 : p.abB < 0) continue;
            add(Vp.sectionLabel(c, part[1]));
            Vp.Chips g = chips(4);
            for (double step : steps) {
                String label = (step > 0 ? "+" : "−") + (Math.abs(step) < 1 ? "0.1" : "1") + " 秒";
                g.addView(Vp.chip(c, label, false, v -> p.abNudge(isA, step)));
            }
        }

        add(Vp.sectionLabel(c, "循环次数"));
        Vp.Chips times = chips(4);
        int[] counts = {0, 3, 5, 10};
        for (int n : counts) {
            times.addView(Vp.chip(c, n == 0 ? "一直" : n + " 遍", p.abTimes == n, v -> p.setAbTimes(n)));
        }

        add(Vp.sectionLabel(c, "回到 A 点前停顿"));
        Vp.Chips pause = chips(4);
        int[] pauses = {0, 1000, 2000, 3000};
        for (int ms : pauses) {
            pause.addView(Vp.chip(c, ms == 0 ? "不停" : ms / 1000 + " 秒", p.abPauseMs == ms, v -> p.setAbPause(ms)));
        }

        add(Vp.sectionLabel(c, "练习速度"));
        Vp.Chips speed = chips(4);
        double[] rates = {0.5, 0.75, 1, 1.25};
        for (double r : rates) {
            speed.addView(Vp.chip(c, PlayerOverlay.rateLabel(r) + "x", Math.abs(r - p.rate) < 0.001, v -> p.setRate(r)));
        }

        add(Vp.note(c, "底部的「A-B」按钮：按一次定 A 点，再按一次定 B 点开始循环，第三次取消；长按打开这里。换集后自动清掉。"));
    }

    // ---- 片头片尾

    private void skip() {
        add(switchRow("跳过片头片尾", "对这个视频的所有分集生效，进度条上会标出位置", p.skip.optBoolean("enabled"),
                v -> p.setSkip(patch("enabled", !p.skip.optBoolean("enabled")))));
        String[][] parts = {{"intro", "片头", "当前位置设为片头结束"}, {"outro", "片尾", "从当前位置开始算片尾"}};
        for (String[] part : parts) {
            double value = p.skip.optDouble(part[0], 0);
            LinearLayout headRow = new LinearLayout(c);
            headRow.setGravity(Gravity.CENTER_VERTICAL);
            headRow.setPadding(Vp.dp(c, 10), Vp.dp(c, 10), Vp.dp(c, 10), 0);
            headRow.addView(Vp.text(c, part[1], 14, Vp.TEXT_92), Vp.grow());
            headRow.addView(Vp.bold(Vp.text(c, value > 0 ? Ui.time(value) : "未设置", 13, value > 0 ? Vp.WHITE : Vp.TEXT_50)));
            add(headRow);
            Vp.Chips g = chips(0);
            g.addView(Vp.chip(c, "-5 秒", false, v -> p.setSkip(patch(part[0], Math.max(0, value - 5)))));
            g.addView(Vp.chip(c, "+5 秒", false, v -> p.setSkip(patch(part[0], value + 5))));
            g.addView(Vp.chip(c, part[2], true, v -> p.markSkip(part[0])));
            if (value > 0) g.addView(Vp.chip(c, "清除", false, v -> p.setSkip(patch(part[0], 0))));
        }
        add(Vp.note(c, "片头：从开头跳到这里；片尾：剩这么多时直接按「播放完」处理（连播下一集）。"));
    }

    private static JSONObject patch(String key, Object value) {
        JSONObject out = new JSONObject();
        try {
            out.put(key, value);
        } catch (Exception ignored) {
        }
        return out;
    }

    // ---- 画面

    private void picture() {
        add(Vp.sectionLabel(c, "画面比例"));
        Vp.Chips g = chips(4);
        for (String[] a : PlayerOverlay.ASPECTS) g.addView(Vp.chip(c, a[1], a[0].equals(p.aspect), v -> p.setAspect(a[0])));
        add(Vp.sectionLabel(c, "旋转 / 镜像"));
        Vp.Chips r = chips(0);
        r.addView(Vp.chip(c, "向左转", false, v -> p.rotatePicture(-90)));
        r.addView(Vp.chip(c, "向右转", false, v -> p.rotatePicture(90)));
        r.addView(Vp.chip(c, "左右镜像", p.mirror, v -> p.toggleMirror()));
        if (p.rotation != 0 || p.mirror) r.addView(Vp.chip(c, "复原", false, v -> p.resetPicture()));
    }

    // ---- 字幕

    private void subtitle() {
        add(option("关闭字幕", null, p.activeSub.isEmpty(), v -> p.selectSub("")));
        for (int i = 0; i < p.subList.length(); i++) {
            JSONObject sub = p.subList.optJSONObject(i);
            if (sub == null) continue;
            String id = sub.optString("id");
            String desc = id.equals(p.subLoading) ? "正在读取字幕，大文件要等一会儿…" : sub.optString("detail");
            LinearLayout row = option(sub.optString("label"), desc, id.equals(p.activeSub), v -> p.selectSub(id));
            if (sub.optBoolean("disabled")) {
                row.setEnabled(false);
                row.setAlpha(0.4f);
            }
            add(row);
        }
        add(link(R.drawable.vp_file, "打开本地字幕文件…", "", false, v -> p.loadSubFile()));
        add(link(R.drawable.vp_settings, "字幕设置", p.subPrefs.optInt("subScale", 100) + "%", true, v -> go("subtitleStyle", fromMore)));
        if (!p.activeSub.isEmpty()) {
            LinearLayout label = new LinearLayout(c);
            label.setGravity(Gravity.CENTER_VERTICAL);
            TextView section = Vp.sectionLabel(c, "字幕时间");
            label.addView(section);
            TextView value = Vp.bold(Vp.text(c, (p.subOffset > 0 ? "+" : "") + String.format(Locale.US, "%.1f", p.subOffset) + " 秒", 12, Vp.WHITE));
            value.setPadding(0, Vp.dp(c, 6), 0, 0);
            label.addView(value);
            add(label);
            Vp.Chips g = chips(0);
            g.addView(Vp.chip(c, "提前 0.5 秒", false, v -> p.setSubOffset(p.subOffset - 0.5)));
            g.addView(Vp.chip(c, "延后 0.5 秒", false, v -> p.setSubOffset(p.subOffset + 0.5)));
            if (p.subOffset != 0) g.addView(Vp.chip(c, "归零", false, v -> p.setSubOffset(0)));
        }
        if (p.subList.length() == 0) {
            add(Vp.note(c, "这个视频没有可选的字幕（印在画面上的字幕关不掉，也不会列在这里）。把 .srt / .ass / .vtt 字幕放在视频同目录、同名，就会出现在这里。"));
        }
    }

    // ---- 字幕设置（SUBTITLE_ITEMS）

    private void subtitleStyle() {
        JSONObject s = p.subPrefs;
        boolean mpv = p.kernel != null && p.kernel.supportsAss();
        if (mpv) {
            add(switchRow("显示特效", "ASS 字幕按原来的字体、位置和动画显示；关掉就用下面的样式", s.optBoolean("subEffects", true),
                    v -> p.setSubPref("subEffects", !s.optBoolean("subEffects", true))));
        }
        slider("字号", "subScale", 50, 220, 5, 100, "%");
        slider("离底部距离", "subPos", 0, 85, 1, 7, "%");
        String[][] colors = {{"#ffffff", "白"}, {"#ffe14d", "黄"}, {"#5ee6ff", "青"}, {"#7dff8a", "绿"}, {"#ffa6d5", "粉"}};
        add(Vp.sectionLabel(c, "文字颜色"));
        Vp.Chips g = chips(0);
        for (String[] color : colors) {
            TextView chip = Vp.chip(c, color[1], color[0].equalsIgnoreCase(s.optString("subColor", "#ffffff")), v -> p.setSubPref("subColor", color[0]));
            android.graphics.drawable.GradientDrawable swatch = Vp.rect(Color.parseColor(color[0]), Vp.dp(c, 7), Vp.dp(c, 1), 0x40FFFFFF);
            swatch.setSize(Vp.dp(c, 14), Vp.dp(c, 14));
            chip.setCompoundDrawablesRelativeWithIntrinsicBounds(swatch, null, null, null);
            chip.setCompoundDrawablePadding(Vp.dp(c, 6));
            g.addView(chip);
        }
        select("描边", "subEdge", "shadow", new String[][]{{"none", "无"}, {"shadow", "阴影"}, {"thin", "细描边"}, {"thick", "粗描边"}});
        slider("背景不透明度", "subBg", 0, 100, 5, 35, "%");
        select("字体", "subFont", "default", new String[][]{{"default", "默认"}, {"serif", "宋体"}, {"kai", "楷体"}});
        add(switchRow("粗体", null, s.optBoolean("subBold"), v -> p.setSubPref("subBold", !s.optBoolean("subBold"))));
        add(switchRow("自动显示字幕", "视频带字幕时自动打开；某个视频手动关过就不再自动打开", s.optBoolean("subAuto", true),
                v -> p.setSubPref("subAuto", !s.optBoolean("subAuto", true))));
        add(Vp.sectionLabel(c, "首选语言"));
        add(Vp.note(c, "有多条字幕时先用哪种"));
        Vp.Chips lang = chips(0);
        String[][] langs = {{"zh", "中文"}, {"ja", "日语"}, {"en", "英语"}, {"", "不限"}};
        for (String[] l : langs) lang.addView(Vp.chip(c, l[1], l[0].equals(s.optString("subLang", "zh")), v -> p.setSubPref("subLang", l[0])));
        Vp.Chips actions = chips(0);
        actions.addView(Vp.chip(c, "恢复默认", false, v -> p.resetSubPrefs()));
    }

    private void slider(String label, String key, int min, int max, int step, int fallback, String unit) {
        LinearLayout box = new LinearLayout(c);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(Vp.dp(c, 10), Vp.dp(c, 8), Vp.dp(c, 10), Vp.dp(c, 4));
        LinearLayout headRow = new LinearLayout(c);
        headRow.addView(Vp.text(c, label, 14, Vp.TEXT_92), Vp.grow());
        TextView value = Vp.bold(Vp.text(c, p.subPrefs.optInt(key, fallback) + unit, 13, Vp.WHITE));
        headRow.addView(value);
        box.addView(headRow);
        // 拖动时只改数值和预览，不重画整个面板（否则滑块会被换掉，拖不动）
        Vp.Slider slider = new Vp.Slider(c, min, max, step, p.subPrefs.optInt(key, fallback), v -> {
            value.setText(v + unit);
            p.setSubPrefQuiet(key, v);
        });
        box.addView(slider);
        add(box);
    }

    private void select(String label, String key, String fallback, String[][] options) {
        add(Vp.sectionLabel(c, label));
        Vp.Chips g = chips(0);
        for (String[] o : options) g.addView(Vp.chip(c, o[1], o[0].equals(p.subPrefs.optString(key, fallback)), v -> p.setSubPref(key, o[0])));
    }

    // ---- 音轨

    private void audio() {
        List<Kernel.Track> tracks = p.kernel != null ? p.kernel.audioTracks() : null;
        if (tracks != null && !tracks.isEmpty()) {
            for (Kernel.Track t : tracks) {
                add(option(t.label, null, t.selected, v -> {
                    p.kernel.selectAudio(t.id);
                    p.flash("音轨：" + t.label);
                    v.postDelayed(this::refresh, 300);
                }));
            }
            return;
        }
        JSONArray info = p.info.optJSONArray("audio");
        if (info != null && info.length() > 0) {
            for (int i = 0; i < info.length(); i++) {
                LinearLayout row = Vp.row(c, null);
                row.addView(Vp.rowText(c, info.optString(i), null, false), Vp.grow());
                add(row);
            }
            return;
        }
        add(Vp.note(c, "没有音轨信息。"));
    }

    // ---- 定时关闭

    private void sleep() {
        String current = String.valueOf(p.sleepMode);
        for (Object[] opt : SLEEP_OPTIONS) {
            boolean on = String.valueOf(opt[0]).equals(current) || (opt[0] instanceof Integer && p.sleepMode instanceof Number
                    && ((Number) p.sleepMode).intValue() == (Integer) opt[0]);
            LinearLayout row = Vp.row(c, v -> p.setSleep(opt[0]));
            row.addView(Vp.rowLabel(c, (String) opt[1], on), Vp.grow());
            String left = p.sleepRemaining();
            if (on && !left.isEmpty()) {
                TextView value = Vp.value(c, "剩 " + left);
                value.setPadding(0, 0, Vp.dp(c, 8), 0);
                row.addView(value);
            }
            if (on) row.addView(check());
            add(row);
        }
    }

    // ---- 视频信息（.pp-info）

    private void info() {
        JSONObject i = p.info;
        addInfo("文件", i.optString("fileName"));
        long size = i.optLong("fileSize");
        if (size > 0) addInfo("大小", bytes(size));
        String container = i.optString("container");
        if (!container.isEmpty()) addInfo("封装", container.split(",")[0].toUpperCase(Locale.US));
        addInfo("时长", Ui.time(p.duration()));
        String codec = i.optString("codec");
        if (!codec.isEmpty()) addInfo("视频编码", codec.toUpperCase(Locale.US) + (i.optBoolean("hdr") ? " · HDR" : ""));
        int w = i.optInt("width");
        int h = i.optInt("height");
        addInfo("分辨率", w > 0 ? w + " × " + h : "—");
        double fps = i.optDouble("fps", 0);
        if (fps > 0) addInfo("帧率", (fps == Math.rint(fps) ? String.valueOf((long) fps) : String.format(Locale.US, "%.3f", fps).replaceAll("0+$", "")) + " fps");
        int kbps = i.optInt("kbps");
        if (kbps > 0) addInfo("码率", kbps + " kbps");
        JSONArray audio = i.optJSONArray("audio");
        if (audio != null) for (int a = 0; a < audio.length(); a++) addInfo("音轨 " + (a + 1), audio.optString(a));
        addInfo("显示尺寸", p.getWidth() + " × " + p.getHeight());
        double ahead = p.kernel != null ? Math.max(0, p.kernel.bufferedEnd() - p.position()) : 0;
        addInfo("已缓冲", String.format(Locale.US, "%.1f 秒", ahead));
        addInfo("播放内核", kernelDetail());
    }

    private void addInfo(String key, String value) {
        if (value == null || value.isEmpty()) return;
        LinearLayout row = new LinearLayout(c);
        row.setPadding(Vp.dp(c, 10), Vp.dp(c, 5), Vp.dp(c, 10), Vp.dp(c, 5));
        TextView k = Vp.text(c, key, 13, Vp.TEXT_50);
        k.setMinWidth(Vp.dp(c, 76));
        row.addView(k);
        TextView v = Vp.text(c, value, 13, Vp.TEXT_92);
        v.setSingleLine(false);
        v.setTextIsSelectable(false);
        row.addView(v, Vp.grow());
        add(row);
    }

    private static String bytes(long size) {
        String[] units = {"B", "KB", "MB", "GB", "TB"};
        double value = size;
        int i = 0;
        while (value >= 1024 && i < units.length - 1) {
            value /= 1024;
            i++;
        }
        return String.format(Locale.US, i >= 3 ? "%.2f %s" : "%.1f %s", value, units[i]);
    }

    // ---- 更多设置

    private void settings() {
        add(switchRow("进度条预览图", "拖动进度条时显示画面", p.hoverPreview, v -> p.toggleSwitch("hoverPreview")));
        add(switchRow("拖动时画面跟手", "松手前主画面就跳到那里；Wi-Fi 慢、拖起来卡可以关掉", p.followEnabled(), v -> p.toggleFollow()));
        add(switchRow("后台继续播放", "锁屏后继续出声，用耳机、锁屏画面或通知栏控制；不开的话一离开就暂停", p.backgroundEnabled(), v -> p.toggleBackground()));
        add(switchRow("显示视频参数", "全屏时左下角显示编码、分辨率、帧率、码率", p.showInfo, v -> p.toggleSwitch("showInfo")));
        add(switchRow("滑动手势", "左侧调亮度、右侧调音量，左右滑拖进度", p.gesturesOn, v -> p.toggleSwitch("gestures")));
        add(Vp.sectionLabel(c, "长按倍速（默认倍数）"));
        Vp.Chips g = chips(0);
        for (double r : PlayerOverlay.PRESS_RATES) {
            g.addView(Vp.chip(c, PlayerOverlay.rateLabel(r) + "x", Math.abs(r - p.pressRate) < 0.001, v -> p.setPressRate(r)));
        }
        add(Vp.sectionLabel(c, "快进 / 快退步长"));
        Vp.Chips s = chips(0);
        for (int step : SEEK_STEPS) s.addView(Vp.chip(c, step + " 秒", step == p.seekStep, v -> p.setSeekStep(step)));
    }

    // ---- 画质增强

    private void enhance() {
        LinearLayout hdr = Vp.row(c, null);
        hdr.addView(Vp.rowText(c, "HDR", p.hdrStatus(), false), Vp.grow());
        add(hdr);
        boolean mpv = p.kernel != null && p.kernel.supportsEnhance();
        add(Vp.sectionLabel(c, "超分辨率"));
        Vp.Chips g = chips(0);
        java.util.List<String> scales = new java.util.ArrayList<>(java.util.Arrays.asList("off", "lanczos"));
        if (MpvKernel.hasAnime4k(c)) scales.add("anime4k");
        for (String s : scales) {
            TextView chip = Vp.chip(c, PlayerOverlay.scaleLabel(s), mpv && s.equals(p.enhanceScale()), v -> p.setEnhanceScale(s));
            chip.setEnabled(mpv);
            if (!mpv) chip.setAlpha(0.4f);
            g.addView(chip);
        }
        add(Vp.note(c, "高质量缩放：放大时更锐利、少锯齿。"
                + (MpvKernel.hasAnime4k(c) ? "动画超分（Anime4K）：线条更干净，适合动画，比较耗电发热。" : "")
                + "4K 片源本身够清晰，不用开。"));
        float hz = p.getDisplay() != null ? p.getDisplay().getRefreshRate() : 60f;
        boolean allowed = p.interpAllowed();
        String desc = allowed
                ? "按屏幕刷新率（" + Math.round(hz) + "Hz）平滑过渡相邻画面，24 帧的片看起来更顺；不会插出新画面"
                : "这个视频是 4K 或本来就是高帧率，开补帧容易掉帧花屏，不对它生效";
        LinearLayout interp = switchRow("补帧", desc, mpv && allowed && p.enhanceInterp(), v -> p.toggleInterp());
        if (!mpv || !allowed) {
            interp.setAlpha(0.4f);
            interp.getChildAt(1).setEnabled(false);
        }
        add(interp);
        if (!mpv) {
            add(Vp.note(c, "超分和补帧要用 mpv 内核才能开（系统解码做不了）。"));
            Vp.Chips k = chips(0);
            k.addView(Vp.chip(c, "换用 mpv", true, v -> {
                p.prefs.edit().putString("kernel", "mpv").apply();
                p.switchKernel("mpv", "已换用 mpv");
                refresh();
            }));
        }
    }

    // ---- 播放内核（只有安卓有）

    private void kernel() {
        String mode = p.prefs.getString("kernel", "auto");
        for (String[] k : KERNELS) {
            add(option(k[1], k[2], k[0].equals(mode), v -> {
                p.prefs.edit().putString("kernel", k[0]).apply();
                String want = "mpv".equals(k[0]) ? "mpv" : "media3".equals(k[0]) ? "media3" : null;
                if (want != null && p.kernel != null && !want.equals(p.kernel.name())) {
                    p.switchKernel(want, "已换用 " + ("mpv".equals(want) ? "mpv" : "系统解码"));
                }
                refresh();
            }));
        }
        add(Vp.note(c, "当前在用：" + kernelDetail() + "。两个内核用同一套界面和设置。"));
        boolean legacy = "gpu".equals(p.prefs.getString("mpvRenderer", "next"));
        add(switchRow("mpv 用旧版渲染器", "排查问题用：gpu-next 出现花屏、画面卡住、颜色不对时打开对比", legacy, v -> {
            p.prefs.edit().putString("mpvRenderer", legacy ? "next" : "gpu").apply();
            if (p.kernel != null && "mpv".equals(p.kernel.name())) {
                p.switchKernel("mpv", legacy ? "已换回 gpu-next 渲染器" : "已换用旧版渲染器");
            }
            refresh();
        }));
    }

    private String kernelDetail() {
        if (p.kernel == null) return "—";
        if (p.kernel instanceof MpvKernel) {
            MpvKernel m = (MpvKernel) p.kernel;
            return "mpv（" + m.renderer() + (m.softwareDecode() ? "，软件解码" : "") + "）";
        }
        return "系统解码（Media3）";
    }

    /** 面板卡片：内容太高时限高，里面滚动 */
    private static final class Card extends LinearLayout {
        int maxHeight = Integer.MAX_VALUE;

        Card(Context c) {
            super(c);
        }

        @Override
        protected void onMeasure(int widthSpec, int heightSpec) {
            int limit = MeasureSpec.getSize(heightSpec);
            if (MeasureSpec.getMode(heightSpec) == MeasureSpec.UNSPECIFIED) limit = maxHeight;
            else limit = Math.min(limit, maxHeight);
            super.onMeasure(widthSpec, MeasureSpec.makeMeasureSpec(Math.max(0, limit), MeasureSpec.AT_MOST));
        }
    }
}
