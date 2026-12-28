package com.ultimate.remote;

import android.annotation.SuppressLint;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.ActivityInfo;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BitmapRegionDecoder;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.ColorMatrix;
import android.graphics.ColorMatrixColorFilter;
import android.graphics.Paint;
import android.graphics.PointF;
import android.graphics.Rect;
import android.graphics.ImageDecoder;
import android.graphics.drawable.AnimatedImageDrawable;
import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.BatteryManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.util.LruCache;
import android.view.GestureDetector;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageButton;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.SeekBar;
import android.widget.TextView;

import androidx.annotation.NonNull;
import androidx.annotation.RequiresApi;
import androidx.recyclerview.widget.LinearLayoutManager;
import androidx.recyclerview.widget.RecyclerView;
import androidx.viewpager2.widget.ViewPager2;

import com.davemorrissey.labs.subscaleview.ImageSource;
import com.davemorrissey.labs.subscaleview.SubsamplingScaleImageView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.TreeSet;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * 原生漫画查看器（盖在网页上面的一层），平板优先。
 * - 翻页：一次一页；横屏（或设成总是）两页并排，封面单独、横版大图单独，可移位一页；可从右往左翻；
 *   四种缩放（适应屏幕 / 宽度 / 高度 / 原始大小），放大后点翻页区先在页内移动再翻页
 * - 条漫：一页接一页往下滚，可调页间距和两侧留白，可双指放大
 * - 菜单：页面缩略图条、进度条、上下章、常用开关；设置面板（横屏侧边栏 / 竖屏底部）里是全部选项
 * - 点按区域五种布局可反向、自动翻页 / 自动滚动、裁白边、背景色、单独亮度、夜间调暗、护眼暖色、黑白、
 *   锁定方向、常显页码时间电量、音量键 / 键盘翻页、每本漫画单独记住模式和方向
 * - 动图：先显示第一帧静态图，只给当前页下载原图播放（Android 9 起；8 只有第一帧）
 * - 书签：右上角给这一页加或去掉，缩略图上有标记，快捷栏里能看全部
 * 进度、阅读时长、书签和网页阅读器存在同一个地方。
 */
@SuppressLint("ViewConstructor")
final class ReaderOverlay extends FrameLayout {
    private static final int[] BG_COLORS = {Color.BLACK, 0xFF2B2B2B, 0xFFF4F4F4};

    private final NativeHost host;
    private final String comicId;
    private final int requestedPage;
    private final boolean preview;
    private final SharedPreferences prefs;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService work = Executors.newFixedThreadPool(2);
    private final PageCache cache;
    private final File spreadDir;
    private final File cropDir;
    private final long openedAt = SystemClock.elapsedRealtime();

    // 数据
    private String title = "";
    private final List<String> pages = new ArrayList<>();
    private final Map<String, String> animUrls = new HashMap<>(); // 动图页：第一帧静态图的地址 -> 原动图的地址
    private final List<Float> ratios = new ArrayList<>(); // 高 / 宽，0 表示不知道
    private final List<Integer> chapters = new ArrayList<>(); // 每章第一页
    private final List<String> chapterTitles = new ArrayList<>();
    private int page = 1;
    private int savedPage;
    private boolean closed;
    private volatile String note = "";

    // 读完确认：停在最后一会儿就问，翻回去自己收起；答了「还没有」这次不再问
    private static final int DONE_TICK_MS = 500;
    private static final int DONE_TICKS = 3;
    private volatile String readingStatus = ""; // 电脑上记的阅读状态，空的（没取到）不问
    private volatile int declaredTotal;         // 预览库一共几页：没下完时最后一页不是真的最后一页
    private boolean doneDismissed;
    private boolean doneBusy;
    private int doneTicks;
    private View doneCard;

    private final TreeSet<Integer> bookmarks = new TreeSet<>();
    private boolean bookmarkBusy;
    private int bookmarkRound; // 改之前、改之后各加一：和保存同时进行的查询，结果可能是旧的，不用

    // 设置（native_reader）
    private boolean perComic;
    private boolean scrollMode;
    private boolean rtl;
    private int spreadMode;      // 0 横屏时 1 总是 2 关闭
    private boolean coverAlone;
    private boolean shift;       // 双页移位一页（这本单独记）
    private int scaleType;       // 0 适应屏幕 1 宽度 2 高度 3 原始
    private boolean crop;
    private boolean animate;
    private int tapLayout;       // 0 左右 1 L 形 2 Kindle 3 边缘 4 关闭
    private boolean tapInvert;
    private boolean volumeKeys;
    private int bg;              // 0 黑 1 灰 2 白
    private int orient;          // 0 跟随 1 横屏 2 竖屏
    private boolean pageInfo;
    private boolean brightnessOn;
    private int brightness;      // 1..100
    private int dim;             // 0..70 夜间调暗
    private int warm;            // 0..60 护眼暖色
    private boolean gray;
    private int gap;             // 条漫页间距 dp
    private int side;            // 条漫两侧留白 %
    private int autoSpeed;       // 1..10

    // 界面
    private final FrameLayout content;
    private final View dimView;
    private final View warmView;
    private final TextView infoView;
    private final ProgressBar loading;
    private final ProgressBar animLoading;
    private final TextView message;
    private final FrameLayout menu;
    private final TextView titleView;
    private final TextView subtitleView;
    private final TextView pageView;
    private final TextView noteView;
    private final SeekBar seekBar;
    private final TextView totalView;
    private final View prevChapterButton;
    private final View nextChapterButton;
    private final ImageButton bookmarkButton;
    private final RecyclerView thumbs;
    private final LinearLayoutManager thumbLayout;
    private final ThumbAdapter thumbAdapter = new ThumbAdapter();
    private final LruCache<String, Bitmap> thumbBitmaps = new LruCache<String, Bitmap>(24 * 1024 * 1024) {
        @Override
        protected int sizeOf(String key, Bitmap value) {
            return value.getAllocationByteCount();
        }
    };
    private final LinearLayout chips;
    private View sheet;
    private SettingsSheet settings;
    private TapZoneView zoneHint;

    private ViewPager2 pager;
    private final List<int[]> spreads = new ArrayList<>();
    private RecyclerView strip;
    private ZoomFrame zoom;
    private LinearLayoutManager stripLayout;
    private final LruCache<String, Bitmap> stripBitmaps;

    private boolean autoRunning;
    private float autoCarry;

    ReaderOverlay(NativeHost host, String comicId, int requestedPage, boolean preview) {
        super(host.activity());
        this.host = host;
        this.comicId = comicId;
        this.requestedPage = requestedPage;
        this.preview = preview;
        Context c = getContext();
        prefs = c.getSharedPreferences("native_reader", Context.MODE_PRIVATE);
        loadPrefs();
        cache = new PageCache(c, host.pin());
        spreadDir = new File(c.getCacheDir(), "reader_spreads");
        cropDir = new File(c.getCacheDir(), "reader_crops");
        //noinspection ResultOfMethodCallIgnored
        spreadDir.mkdirs();
        //noinspection ResultOfMethodCallIgnored
        cropDir.mkdirs();
        int memory = (int) Math.min(Runtime.getRuntime().maxMemory() / 5, 256L * 1024 * 1024);
        stripBitmaps = new LruCache<String, Bitmap>(memory) {
            @Override
            protected int sizeOf(String key, Bitmap value) {
                return value.getAllocationByteCount();
            }
        };

        setClickable(true);
        setFocusable(true);

        content = new FrameLayout(c);
        addView(content, match());
        dimView = new View(c);
        dimView.setClickable(false);
        addView(dimView, match());
        warmView = new View(c);
        warmView.setClickable(false);
        addView(warmView, match());

        infoView = Ui.text(c, "", 12, 0xCCFFFFFF, false);
        infoView.setPadding(Ui.dp(c, 10), Ui.dp(c, 3), Ui.dp(c, 10), Ui.dp(c, 3));
        infoView.setBackground(Ui.round(0x80000000, Ui.dp(c, 10)));
        FrameLayout.LayoutParams infoLp = Ui.frame(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM | Gravity.END);
        infoLp.setMargins(0, 0, Ui.dp(c, 10), Ui.dp(c, 8));
        addView(infoView, infoLp);

        animLoading = new ProgressBar(c);
        animLoading.setVisibility(GONE);
        FrameLayout.LayoutParams animLp = Ui.frame(Ui.dp(c, 26), Ui.dp(c, 26), Gravity.TOP | Gravity.END);
        animLp.setMargins(0, Ui.dp(c, 14), Ui.dp(c, 14), 0);
        addView(animLoading, animLp);

        loading = new ProgressBar(c);
        addView(loading, Ui.frame(Ui.dp(c, 48), Ui.dp(c, 48), Gravity.CENTER));
        message = Ui.text(c, "", 15, Ui.TEXT_2, false);
        message.setSingleLine(false);
        message.setGravity(Gravity.CENTER);
        message.setVisibility(GONE);
        addView(message, Ui.frame(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));

        // ---- 菜单（点菜单区呼出）
        menu = new FrameLayout(c);
        menu.setVisibility(GONE);
        addView(menu, match());

        LinearLayout top = new LinearLayout(c);
        top.setOrientation(LinearLayout.HORIZONTAL);
        top.setGravity(Gravity.CENTER_VERTICAL);
        top.setPadding(Ui.dp(c, 8), Ui.dp(c, 10), Ui.dp(c, 12), Ui.dp(c, 10));
        top.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{0xF0101012, 0xD9101012}));
        top.setClickable(true);
        top.addView(Ui.icon(c, R.drawable.ic_back, 48, v -> close()));
        LinearLayout heading = new LinearLayout(c);
        heading.setOrientation(LinearLayout.VERTICAL);
        heading.setPadding(Ui.dp(c, 6), 0, Ui.dp(c, 12), 0);
        titleView = Ui.text(c, "", 17, Color.WHITE, true);
        subtitleView = Ui.text(c, "", 13, Ui.TEXT_2, false);
        heading.addView(titleView);
        heading.addView(subtitleView);
        top.addView(heading, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        bookmarkButton = Ui.icon(c, R.drawable.vp_bookmark, 48, v -> toggleBookmark());
        top.addView(bookmarkButton);
        top.addView(Ui.icon(c, R.drawable.vp_playlist, 48, v -> showChapters()));
        top.addView(Ui.icon(c, R.drawable.vp_settings, 48, v -> showSettings()));
        menu.addView(top, Ui.frame(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP));

        LinearLayout bottom = new LinearLayout(c);
        bottom.setOrientation(LinearLayout.VERTICAL);
        bottom.setPadding(Ui.dp(c, 16), Ui.dp(c, 10), Ui.dp(c, 16), Ui.dp(c, 14));
        bottom.setBackground(new GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP, new int[]{0xF0101012, 0xD9101012}));
        bottom.setClickable(true);
        noteView = Ui.text(c, "", 13, Ui.TEXT_2, false);
        noteView.setVisibility(GONE);
        bottom.addView(noteView);

        thumbs = new RecyclerView(c);
        thumbLayout = new LinearLayoutManager(c, LinearLayoutManager.HORIZONTAL, false);
        thumbs.setLayoutManager(thumbLayout);
        thumbs.setAdapter(thumbAdapter);
        thumbs.setClipToPadding(false);
        thumbs.setHorizontalScrollBarEnabled(false);
        LinearLayout.LayoutParams thumbsLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Ui.dp(c, 112));
        thumbsLp.bottomMargin = Ui.dp(c, 6);
        bottom.addView(thumbs, thumbsLp);

        LinearLayout seekRow = new LinearLayout(c);
        seekRow.setGravity(Gravity.CENTER_VERTICAL);
        prevChapterButton = Ui.icon(c, R.drawable.vp_prev, 44, v -> stepChapter(-1));
        seekRow.addView(prevChapterButton);
        pageView = Ui.text(c, "", 14, Color.WHITE, true);
        pageView.setMinWidth(Ui.dp(c, 44));
        pageView.setGravity(Gravity.CENTER);
        seekRow.addView(pageView);
        seekBar = new SeekBar(c);
        seekBar.setPadding(Ui.dp(c, 14), Ui.dp(c, 12), Ui.dp(c, 14), Ui.dp(c, 12));
        seekRow.addView(seekBar, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        totalView = Ui.text(c, "", 14, Ui.TEXT_2, false);
        totalView.setMinWidth(Ui.dp(c, 44));
        totalView.setGravity(Gravity.CENTER);
        seekRow.addView(totalView);
        nextChapterButton = Ui.icon(c, R.drawable.vp_next, 44, v -> stepChapter(1));
        seekRow.addView(nextChapterButton);
        bottom.addView(seekRow);

        chips = new LinearLayout(c);
        chips.setOrientation(LinearLayout.HORIZONTAL);
        android.widget.HorizontalScrollView chipScroll = new android.widget.HorizontalScrollView(c);
        chipScroll.setHorizontalScrollBarEnabled(false);
        chipScroll.addView(chips);
        LinearLayout.LayoutParams chipLp = new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT);
        chipLp.gravity = Gravity.CENTER_HORIZONTAL;
        chipLp.topMargin = Ui.dp(c, 4);
        bottom.addView(chipScroll, chipLp);
        menu.addView(bottom, Ui.frame(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM));

        seekBar.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override
            public void onProgressChanged(SeekBar bar, int progress, boolean fromUser) {
                if (!fromUser) return;
                pageView.setText(String.valueOf(progress + 1));
                thumbLayout.scrollToPositionWithOffset(progress, Math.max(0, thumbs.getWidth() / 2 - Ui.dp(getContext(), 36)));
            }

            @Override
            public void onStartTrackingTouch(SeekBar bar) {
            }

            @Override
            public void onStopTrackingTouch(SeekBar bar) {
                jump(bar.getProgress() + 1);
            }
        });

        applyLook();
        refreshMenu();
        work.execute(this::load);
    }

    private static FrameLayout.LayoutParams match() {
        return new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
    }

    // ================================================================ 设置

    String comicId() {
        return comicId;
    }

    int currentPage() {
        return page;
    }

    boolean isPreview() {
        return preview;
    }

    private void loadPrefs() {
        perComic = prefs.getBoolean("perComic", false);
        String mode = perComic ? prefs.getString("mode@" + comicId, null) : null;
        scrollMode = "scroll".equals(mode != null ? mode : prefs.getString("mode", "paged"));
        rtl = perComic && prefs.contains("rtl@" + comicId) ? prefs.getBoolean("rtl@" + comicId, false) : prefs.getBoolean("rtl", false);
        String spread = prefs.getString("spread", "auto");
        spreadMode = "always".equals(spread) ? 1 : "off".equals(spread) ? 2 : 0;
        coverAlone = prefs.getBoolean("cover", true);
        shift = prefs.getBoolean("shift@" + comicId, false);
        scaleType = prefs.getInt("scale", 0);
        crop = prefs.getBoolean("crop", false);
        animate = prefs.getBoolean("animate", true);
        tapLayout = prefs.getInt("tap", 0);
        tapInvert = prefs.getBoolean("tapInvert", false);
        volumeKeys = prefs.getBoolean("volume", true);
        bg = prefs.getInt("bg", 0);
        orient = prefs.getInt("orient", 0);
        pageInfo = prefs.getBoolean("pageInfo", true);
        brightnessOn = prefs.getBoolean("brightnessOn", false);
        brightness = prefs.getInt("brightness", 50);
        dim = prefs.getInt("dim", 0);
        warm = prefs.getInt("warm", 0);
        gray = prefs.getBoolean("gray", false);
        gap = prefs.getInt("gap", 0);
        side = prefs.getInt("side", 0);
        autoSpeed = prefs.getInt("autoSpeed", 4);
    }

    private void saveMode() {
        SharedPreferences.Editor e = prefs.edit();
        if (perComic) {
            e.putString("mode@" + comicId, scrollMode ? "scroll" : "paged").putBoolean("rtl@" + comicId, rtl);
        } else {
            e.putString("mode", scrollMode ? "scroll" : "paged").putBoolean("rtl", rtl);
        }
        e.apply();
    }

    private void resetPrefs() {
        SharedPreferences.Editor e = prefs.edit();
        for (String key : prefs.getAll().keySet()) {
            if (!key.contains("@") && !"zoneHint".equals(key) && !"presets".equals(key)) e.remove(key);
        }
        e.apply();
        loadPrefs();
        applyLook();
        rebuild();
    }

    /** 亮度、调暗、暖色、黑白、背景、方向、页码条 */
    private void applyLook() {
        int bgColor = BG_COLORS[Math.max(0, Math.min(2, bg))];
        setBackgroundColor(bgColor);
        content.setBackgroundColor(bgColor);
        dimView.setBackgroundColor(Color.argb(Math.round(dim / 100f * 255), 0, 0, 0));
        dimView.setVisibility(dim > 0 ? VISIBLE : GONE);
        warmView.setBackgroundColor(Color.argb(Math.round(warm / 100f * 255), 255, 140, 40));
        warmView.setVisibility(warm > 0 ? VISIBLE : GONE);
        if (gray) {
            ColorMatrix m = new ColorMatrix();
            m.setSaturation(0f);
            Paint p = new Paint();
            p.setColorFilter(new ColorMatrixColorFilter(m));
            content.setLayerType(LAYER_TYPE_HARDWARE, p);
        } else {
            content.setLayerType(LAYER_TYPE_NONE, null);
        }
        Window w = host.activity().getWindow();
        WindowManager.LayoutParams a = w.getAttributes();
        a.screenBrightness = brightnessOn ? Math.max(0.01f, brightness / 100f) : WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE;
        w.setAttributes(a);
        host.requestOrientation(orient == 1 ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                : orient == 2 ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT : ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED);
        refreshInfo();
    }

    private static final String[] MODE_NAMES = {"翻页", "条漫"};
    private static final String[] SPREAD_NAMES = {"横屏时", "总是", "关闭"};
    private static final String[] SCALE_NAMES = {"适应屏幕", "适应宽度", "适应高度", "原始大小"};
    private static final String[] TAP_NAMES = {"左右", "L 形", "Kindle", "边缘", "关闭"};
    private static final String[] ORIENT_NAMES = {"跟随系统", "锁定横屏", "锁定竖屏"};

    private static final String[] SETTING_TABS = {"阅读", "显示", "色彩", "操作"};
    private static final int TAB_READ = 0;
    private static final int TAB_LOOK = 1;
    private static final int TAB_COLOR = 2;
    private static final int TAB_TOUCH = 3;
    private static final int BUILTIN_PRESETS = 3;
    private static final int MAX_CUSTOM_PRESETS = 6;

    private void showSettings() {
        showSettings(TAB_READ);
    }

    private void showSettings(int tab) {
        if (settings != null && settings.isOpen()) return;
        stopAuto();
        settings = new SettingsSheet(this, "阅读设置", SETTING_TABS, tab, this::fillSettings, () -> {
            settings = null;
            refreshChips();
        });
    }

    /** 顶上常驻预设，下面按页签分四页（Mihon 的分页 + Panels 的预设） */
    private void fillSettings(SettingsSheet s) {
        s.pinned(() -> fillPresets(s));
        switch (s.tab()) {
            case TAB_LOOK:
                fillLook(s);
                break;
            case TAB_COLOR:
                fillColor(s);
                break;
            case TAB_TOUCH:
                fillTouch(s);
                break;
            default:
                fillRead(s);
        }
    }

    private SettingsSheet.Card card(int glyph, String name) {
        return new SettingsSheet.Card(new ReaderGlyph(getContext(), glyph), name);
    }

    private void setSpread(int mode) {
        spreadMode = mode;
        prefs.edit().putString("spread", mode == 1 ? "always" : mode == 2 ? "off" : "auto").apply();
        rebuild();
    }

    private void fillRead(SettingsSheet s) {
        s.cards("翻页方式", null, 2, new SettingsSheet.Card[]{
                card(ReaderGlyph.DOUBLE, "左右翻页"),
                card(ReaderGlyph.STRIP, "上下条漫"),
        }, scrollMode ? 1 : 0, i -> setScrollMode(i == 1));
        if (!scrollMode) {
            s.cards("翻页方向", "日漫一般从右往左", 2, new SettingsSheet.Card[]{
                    card(ReaderGlyph.LTR, "从左往右"),
                    card(ReaderGlyph.RTL, "从右往左"),
            }, rtl ? 1 : 0, i -> {
                rtl = i == 1;
                saveMode();
                rebuild();
            });
            // 卡片顺序：单页、横屏双页、总是双页；spreadMode：0 横屏时 1 总是 2 关闭
            int spreadIndex = spreadMode == 2 ? 0 : spreadMode == 0 ? 1 : 2;
            s.cards("每屏页数", "像翻开的书一样一屏两页；横版的跨页大图总是单独一屏", 3, new SettingsSheet.Card[]{
                    card(ReaderGlyph.SINGLE, "单页"),
                    card(ReaderGlyph.AUTO_DOUBLE, "横屏双页"),
                    card(ReaderGlyph.DOUBLE, "总是双页"),
            }, spreadIndex, i -> setSpread(i == 0 ? 2 : i == 1 ? 0 : 1));
            if (spreadMode != 2) {
                s.toggle("封面单独一屏", "第 1 页是封面时打开，之后 2-3、4-5 成对", coverAlone, on -> {
                    coverAlone = on;
                    prefs.edit().putBoolean("cover", on).apply();
                    rebuild();
                });
                s.toggle("这本移位一页", "跨页图被拆到两屏时打开；只对这一本生效", shift, on -> setShift(on));
            }
            s.cards("缩放", "适应宽度时，点翻页区会先在这一页里往下移，到底了才翻页", 4, new SettingsSheet.Card[]{
                    card(ReaderGlyph.FIT_SCREEN, "适应屏幕"),
                    card(ReaderGlyph.FIT_WIDTH, "适应宽度"),
                    card(ReaderGlyph.FIT_HEIGHT, "适应高度"),
                    card(ReaderGlyph.ORIGINAL, "原始大小"),
            }, scaleType, i -> {
                scaleType = i;
                prefs.edit().putInt("scale", i).apply();
                rebuild();
            });
            s.section("其他");
            s.toggle("翻页动画", "关掉后点击翻页直接切换，墨水屏或觉得晃眼时用", animate, on -> {
                animate = on;
                prefs.edit().putBoolean("animate", on).apply();
            });
        } else {
            s.section("条漫");
            s.slider("页间距", 0, 40, gap, v -> v == 0 ? "无" : v + " dp", null, v -> {
                gap = v;
                prefs.edit().putInt("gap", v).apply();
                rebuild();
            });
            s.slider("两侧留白", 0, 30, side, v -> v == 0 ? "无" : v + "%", null, v -> {
                side = v;
                prefs.edit().putInt("side", v).apply();
                rebuild();
            });
        }
        s.toggle("裁掉白边", "自动去掉页面四周的白边 / 黑边，小屏看得更大", crop, on -> {
            crop = on;
            prefs.edit().putBoolean("crop", on).apply();
            stripBitmaps.evictAll();
            rebuild();
        });
        s.toggle("每本漫画单独记住", "翻页方式和方向只对这一本生效，下次打开这本还是这样", perComic, on -> {
            perComic = on;
            prefs.edit().putBoolean("perComic", on).apply();
            saveMode();
        });
        s.slider(scrollMode ? "自动滚动速度" : "自动翻页速度", 1, 10, autoSpeed,
                v -> scrollMode ? String.valueOf(v) : String.format(Locale.US, "%.1f 秒一页", autoInterval(v) / 1000f), null, v -> {
                    autoSpeed = v;
                    prefs.edit().putInt("autoSpeed", v).apply();
                });
    }

    private void fillLook(SettingsSheet s) {
        Context c = getContext();
        String[] bgNames = {"黑色", "深灰", "白色"};
        SettingsSheet.Card[] swatches = new SettingsSheet.Card[bgNames.length];
        for (int i = 0; i < bgNames.length; i++) {
            swatches[i] = new SettingsSheet.Card(ReaderGlyph.swatch(c, BG_COLORS[i]), bgNames[i]);
        }
        s.cards("背景", "页面没铺满屏幕时露出来的颜色", 3, swatches, bg, i -> {
            bg = i;
            prefs.edit().putInt("bg", i).apply();
            applyLook();
            rebuild();
        });
        s.cards("屏幕方向", "只在看漫画时生效", 3, new SettingsSheet.Card[]{
                card(ReaderGlyph.ORIENT_FREE, ORIENT_NAMES[0]),
                card(ReaderGlyph.ORIENT_LAND, ORIENT_NAMES[1]),
                card(ReaderGlyph.ORIENT_PORT, ORIENT_NAMES[2]),
        }, orient, i -> {
            orient = i;
            prefs.edit().putInt("orient", i).apply();
            applyLook();
        });
        s.section("信息");
        s.toggle("常显页码、时间和电量", "右下角一小行", pageInfo, on -> {
            pageInfo = on;
            prefs.edit().putBoolean("pageInfo", on).apply();
            refreshInfo();
        });
    }

    /** 拖滑块时面板变淡、背景不压暗，边拖边看画面 */
    private void fillColor(SettingsSheet s) {
        s.seeThrough();
        s.section("亮度");
        s.toggle("单独设置亮度", "看漫画时用自己的亮度，关掉跟随系统", brightnessOn, on -> {
            brightnessOn = on;
            prefs.edit().putBoolean("brightnessOn", on).apply();
            applyLook();
        });
        if (brightnessOn) {
            s.slider("亮度", 1, 100, brightness, v -> v + "%", v -> {
                brightness = v;
                applyLook();
            }, v -> prefs.edit().putInt("brightness", v).apply());
        }
        s.slider("夜间调暗", 0, 70, dim, v -> v == 0 ? "关" : v + "%", v -> {
            dim = v;
            applyLook();
        }, v -> prefs.edit().putInt("dim", v).apply());
        s.section("色彩");
        s.slider("护眼暖色", 0, 60, warm, v -> v == 0 ? "关" : v + "%", v -> {
            warm = v;
            applyLook();
        }, v -> prefs.edit().putInt("warm", v).apply());
        s.toggle("黑白", "去掉颜色，看黑白漫画更干净", gray, on -> {
            gray = on;
            prefs.edit().putBoolean("gray", on).apply();
            applyLook();
        });
        if (brightnessOn || dim > 0 || warm > 0 || gray) {
            s.action("全部还原", "亮度跟随系统，关掉调暗、暖色和黑白", () -> {
                brightnessOn = false;
                dim = 0;
                warm = 0;
                gray = false;
                prefs.edit().putBoolean("brightnessOn", false).putInt("dim", 0).putInt("warm", 0).putBoolean("gray", false).apply();
                applyLook();
            });
        }
    }

    private void fillTouch(SettingsSheet s) {
        Context c = getContext();
        String[] tapHints = {"左右两边翻页", "左上上一页，右下下一页", "顶上菜单，左窄条上一页", "两边下一页，底部上一页", "只用滑动和按键"};
        SettingsSheet.Card[] taps = new SettingsSheet.Card[TAP_NAMES.length];
        for (int i = 0; i < TAP_NAMES.length; i++) {
            taps[i] = new SettingsSheet.Card(ReaderGlyph.taps(c, i, tapInvert), TAP_NAMES[i]);
        }
        s.cards("点按区域", "蓝色上一页、绿色下一页、灰色呼出菜单。现在：" + tapHints[tapLayout], 3, taps, tapLayout, i -> {
            tapLayout = i;
            prefs.edit().putInt("tap", i).apply();
            ui.post(() -> showZones(1800));
        });
        s.toggle("上一页和下一页互换", null, tapInvert, on -> {
            tapInvert = on;
            prefs.edit().putBoolean("tapInvert", on).apply();
            ui.post(() -> showZones(1800));
        });
        s.action("在屏幕上看看", "把各个区域标在画面上", () -> {
            if (settings != null) settings.close();
            showZones(2500);
        });
        s.section("按键");
        s.toggle("音量键翻页", "音量减下一页、音量加上一页；外接键盘的方向键、空格、翻页键一直可用", volumeKeys, on -> {
            volumeKeys = on;
            prefs.edit().putBoolean("volume", on).apply();
        });
        s.section("其他");
        s.action("恢复默认设置", "每本单独记住的方式、方向、移位和自己存的预设不变", this::resetPrefs);
    }

    // ---------------------------------------------------------------- 预设

    /** 一套阅读方式。内置的三个只管翻页方式和方向；自己存的还记双页、封面、缩放和裁白边 */
    private static final class Preset {
        final String name;
        final boolean custom;
        final boolean scroll;
        final boolean rtl;
        final int spread;
        final boolean cover;
        final int scale;
        final boolean crop;

        Preset(String name, boolean custom, boolean scroll, boolean rtl, int spread, boolean cover, int scale, boolean crop) {
            this.name = name;
            this.custom = custom;
            this.scroll = scroll;
            this.rtl = rtl;
            this.spread = spread;
            this.cover = cover;
            this.scale = scale;
            this.crop = crop;
        }

        JSONObject toJson() throws Exception {
            return new JSONObject().put("name", name).put("scroll", scroll).put("rtl", rtl).put("spread", spread)
                    .put("cover", cover).put("scale", scale).put("crop", crop);
        }

        static Preset from(JSONObject o) {
            return new Preset(o.optString("name", "预设"), true, o.optBoolean("scroll"), o.optBoolean("rtl"),
                    Math.max(0, Math.min(2, o.optInt("spread"))), o.optBoolean("cover", true),
                    Math.max(0, Math.min(3, o.optInt("scale"))), o.optBoolean("crop"));
        }
    }

    private List<Preset> presets() {
        List<Preset> list = new ArrayList<>();
        list.add(new Preset("日漫", false, false, true, 0, true, 0, false));
        list.add(new Preset("美漫", false, false, false, 0, true, 0, false));
        list.add(new Preset("条漫", false, true, false, 0, true, 0, false));
        for (JSONObject o : savedPresets()) list.add(Preset.from(o));
        return list;
    }

    private List<JSONObject> savedPresets() {
        List<JSONObject> out = new ArrayList<>();
        try {
            JSONArray saved = new JSONArray(prefs.getString("presets", "[]"));
            for (int i = 0; i < saved.length(); i++) {
                JSONObject o = saved.optJSONObject(i);
                if (o != null) out.add(o);
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    private void writePresets(List<JSONObject> list) {
        JSONArray out = new JSONArray();
        for (JSONObject o : list) out.put(o);
        prefs.edit().putString("presets", out.toString()).apply();
    }

    private boolean matches(Preset p) {
        if (p.scroll != scrollMode) return false;
        if (!p.custom) return p.scroll || p.rtl == rtl;
        if (p.crop != crop) return false;
        return p.scroll || (p.rtl == rtl && p.spread == spreadMode && p.cover == coverAlone && p.scale == scaleType);
    }

    private void fillPresets(SettingsSheet s) {
        List<Preset> list = presets();
        // 自己存的更具体，和现在一样的话优先标它
        int selected = -1;
        for (int i = list.size() - 1; i >= 0; i--) {
            if (matches(list.get(i))) {
                selected = i;
                break;
            }
        }
        Context c = getContext();
        boolean canAdd = list.size() - BUILTIN_PRESETS < MAX_CUSTOM_PRESETS;
        SettingsSheet.Card[] cards = new SettingsSheet.Card[list.size() + (canAdd ? 1 : 0)];
        for (int i = 0; i < list.size(); i++) {
            Preset p = list.get(i);
            int glyph = p.custom ? ReaderGlyph.CUSTOM : p.scroll ? ReaderGlyph.STRIP : p.rtl ? ReaderGlyph.MANGA : ReaderGlyph.COMIC;
            final int savedIndex = i - BUILTIN_PRESETS;
            cards[i] = new SettingsSheet.Card(new ReaderGlyph(c, glyph), p.name, p.custom ? () -> deletePreset(savedIndex, p.name) : null);
        }
        if (canAdd) cards[list.size()] = new SettingsSheet.Card(new ReaderGlyph(c, ReaderGlyph.ADD), "存为预设");
        s.cards("预设", list.size() > BUILTIN_PRESETS ? "一点就换一整套阅读方式；长按自己存的可以删除" : "一点就换一整套阅读方式",
                4, cards, selected, i -> {
                    if (i >= list.size()) savePreset();
                    else applyPreset(list.get(i));
                });
    }

    private void applyPreset(Preset p) {
        boolean cropChanged = p.custom && p.crop != crop;
        scrollMode = p.scroll;
        if (!p.scroll) rtl = p.rtl;
        if (p.custom) {
            spreadMode = p.spread;
            coverAlone = p.cover;
            scaleType = p.scale;
            crop = p.crop;
            prefs.edit().putString("spread", spreadMode == 1 ? "always" : spreadMode == 2 ? "off" : "auto")
                    .putBoolean("cover", coverAlone).putInt("scale", scaleType).putBoolean("crop", crop).apply();
        }
        saveMode();
        if (cropChanged) stripBitmaps.evictAll();
        rebuild();
        flash(p.name);
    }

    private android.app.AlertDialog openDialog;

    private android.app.AlertDialog.Builder dialog() {
        return new android.app.AlertDialog.Builder(host.activity(), android.R.style.Theme_DeviceDefault_Dialog_Alert) {
            @Override
            public android.app.AlertDialog show() {
                openDialog = super.show();
                return openDialog;
            }
        };
    }

    /** 锁屏时：对话框是单独的窗口，会盖在锁屏上面 */
    void dismissDialog() {
        if (openDialog != null && openDialog.isShowing()) openDialog.dismiss();
        openDialog = null;
    }

    private void savePreset() {
        Context c = host.activity();
        android.widget.EditText input = new android.widget.EditText(c);
        input.setSingleLine(true);
        input.setText("我的预设 " + (savedPresets().size() + 1));
        input.selectAll();
        FrameLayout box = new FrameLayout(c);
        box.setPadding(Ui.dp(c, 20), Ui.dp(c, 8), Ui.dp(c, 20), 0);
        box.addView(input);
        dialog().setTitle("把现在的设置存为预设")
                .setMessage("记下翻页方式、方向、每屏页数、封面、缩放和裁白边")
                .setView(box)
                .setPositiveButton("保存", (d, w) -> {
                    String name = input.getText().toString().trim();
                    if (name.isEmpty()) name = "我的预设";
                    try {
                        List<JSONObject> list = savedPresets();
                        list.add(new Preset(name, true, scrollMode, rtl, spreadMode, coverAlone, scaleType, crop).toJson());
                        writePresets(list);
                    } catch (Exception ignored) {
                    }
                    if (settings != null) settings.refill();
                    flash("已存为「" + name + "」");
                })
                .setNegativeButton("取消", null)
                .show();
    }

    private void deletePreset(int index, String name) {
        dialog().setTitle("删除预设「" + name + "」？")
                .setPositiveButton("删除", (d, w) -> {
                    List<JSONObject> list = savedPresets();
                    if (index >= 0 && index < list.size()) list.remove(index);
                    writePresets(list);
                    if (settings != null) settings.refill();
                })
                .setNegativeButton("取消", null)
                .show();
    }

    // ================================================================ 取数据（后台线程）

    private void load() {
        try {
            if (preview) loadPreview();
            else loadComic();
        } catch (Exception e) {
            ui.post(() -> fail(e.getMessage() == null ? "打不开这本漫画" : e.getMessage()));
        }
    }

    private void loadComic() throws Exception {
        Object payload = Http.api(host, "GET", "/v1/comic/images?comic_id=" + Http.encode(comicId), null, 120);
        JSONArray images;
        if (payload instanceof JSONObject) {
            JSONObject obj = (JSONObject) payload;
            if (obj.optJSONObject("password_required") != null && obj.optJSONObject("password_required").length() > 0) {
                // 压缩包要密码：网页阅读器里有输密码的界面
                ui.post(() -> openInWeb("这本漫画的压缩包要密码，改用网页阅读器"));
                return;
            }
            images = Http.array(obj.opt("images"));
        } else {
            images = Http.array(payload);
        }
        int count = images.length();
        if (count == 0) throw new IllegalStateException("这本漫画没有可以显示的页面");
        JSONObject detail = Http.object(host, "/v1/comic/detail?comic_id=" + Http.encode(comicId));
        readingStatus = detail.optString("reading_status");
        JSONArray dims = Http.array(Http.object(host, "/v1/comic/page_dims?comic_id=" + Http.encode(comicId)).opt("dims"));
        List<String> urls = new ArrayList<>();
        List<Float> rs = new ArrayList<>();
        Map<String, String> anims = new HashMap<>();
        for (int i = 1; i <= count; i++) {
            String url = host.origin() + "/api/v1/comic/image?comic_id=" + Http.encode(comicId) + "&page_num=" + i;
            Uri given = Uri.parse(images.optString(i - 1));
            // v 用来区分图片：中间加减图片后页码会移位，没有它会拿出本机缓存里旧的那张
            String version = given.isHierarchical() ? given.getQueryParameter("v") : null;
            if (version != null) url += "&v=" + Http.encode(version);
            urls.add(url);
            if (given.isHierarchical() && given.getQueryParameter("anim") != null) anims.put(url, url + "&anim=1");
            rs.add(ratio(dims, i - 1));
        }
        JSONArray chapterList = detail.optJSONArray("chapters");
        List<Integer> ch = new ArrayList<>();
        List<String> chTitles = new ArrayList<>();
        if (chapterList != null) {
            for (int i = 0; i < chapterList.length(); i++) {
                JSONObject item = chapterList.optJSONObject(i);
                if (item == null || item.optInt("start_page") <= 0) continue;
                ch.add(item.optInt("start_page"));
                chTitles.add(item.optString("title"));
            }
        }
        int start = requestedPage > 0 ? requestedPage : detail.optInt("current_page", 1);
        String name = detail.optString("title");
        ui.post(() -> ready(name, urls, anims, rs, ch, chTitles, start));
    }

    private static float ratio(JSONArray dims, int index) {
        JSONArray pair = dims.optJSONArray(index);
        if (pair == null || pair.length() < 2 || pair.optDouble(0) <= 0) return 0f;
        return (float) (pair.optDouble(1) / pair.optDouble(0));
    }

    private List<Integer> cachedPreviewPages() {
        JSONObject status = Http.object(host, "/v1/recommendation/cache/status?recommendation_id=" + Http.encode(comicId));
        JSONArray list = Http.array(status.opt("cached_pages"));
        Set<Integer> set = new HashSet<>();
        for (int i = 0; i < list.length(); i++) if (list.optInt(i) > 0) set.add(list.optInt(i));
        List<Integer> out = new ArrayList<>(set);
        java.util.Collections.sort(out);
        return out;
    }

    /** 预览库的漫画：先让电脑下载到缓存，边下边看 */
    private void loadPreview() throws Exception {
        JSONObject detail = Http.object(host, "/v1/recommendation/detail?recommendation_id=" + Http.encode(comicId));
        String name = detail.optString("title");
        int declared = detail.optInt("total_page");
        declaredTotal = declared;
        readingStatus = detail.optString("reading_status");
        List<Integer> cached = cachedPreviewPages();
        if (cached.isEmpty() || cached.size() < declared) {
            note = "正在下载到电脑缓存…";
            new Thread(() -> {
                try {
                    Http.api(host, "POST", "/v1/recommendation/cache/download", new JSONObject().put("recommendation_id", comicId), 1800);
                    note = "";
                } catch (Exception e) {
                    note = "下载失败，只显示已缓存的页面";
                }
            }, "ulw-preview-download").start();
            long started = SystemClock.elapsedRealtime();
            while (cached.isEmpty() && !closed && note.startsWith("正在") && SystemClock.elapsedRealtime() - started < 60_000) {
                Thread.sleep(500);
                cached = cachedPreviewPages();
            }
        }
        if (cached.isEmpty()) throw new IllegalStateException("还没有缓存好的页面，稍后再试");
        JSONArray dims = Http.array(Http.object(host, "/v1/recommendation/cache/page_dims?recommendation_id=" + Http.encode(comicId)).opt("dims"));
        List<String> urls = new ArrayList<>();
        List<Float> rs = new ArrayList<>();
        fillPreview(cached, dims, urls, rs);
        int start = requestedPage > 0 ? requestedPage : detail.optInt("current_page", 1);
        ui.post(() -> ready(name, urls, new HashMap<>(), rs, new ArrayList<>(), new ArrayList<>(), start));
        // 还在下：每秒看看又下好了几页
        while (!closed && note.startsWith("正在")) {
            Thread.sleep(1000);
            List<Integer> latest = cachedPreviewPages();
            String text = declared > 0 ? "正在下载到电脑缓存… " + latest.size() + "/" + declared : "正在下载到电脑缓存… " + latest.size() + " 页";
            List<String> moreUrls = new ArrayList<>();
            List<Float> moreRatios = new ArrayList<>();
            fillPreview(latest, dims, moreUrls, moreRatios);
            ui.post(() -> previewGrew(moreUrls, moreRatios, text));
        }
        ui.post(() -> previewGrew(null, null, note));
    }

    private void fillPreview(List<Integer> numbers, JSONArray dims, List<String> urls, List<Float> rs) {
        for (int n : numbers) {
            urls.add(host.origin() + "/api/v1/recommendation/cache/image?recommendation_id=" + Http.encode(comicId) + "&page_num=" + n);
            rs.add(ratio(dims, n - 1));
        }
    }

    private void previewGrew(List<String> urls, List<Float> rs, String text) {
        if (closed) return;
        noteView.setText(text);
        noteView.setVisibility(text == null || text.isEmpty() ? GONE : VISIBLE);
        if (urls == null || urls.size() <= pages.size()) return;
        pages.clear();
        pages.addAll(urls);
        ratios.clear();
        ratios.addAll(rs);
        rebuild();
    }

    private void fail(String text) {
        if (closed) return;
        loading.setVisibility(GONE);
        message.setText(text + "\n\n点左上角返回");
        message.setVisibility(VISIBLE);
        menu.setVisibility(VISIBLE);
    }

    private void openInWeb(String text) {
        host.toast(text);
        JSONObject out = new JSONObject();
        try {
            String path = (preview ? "/recommendation-reader/" : "/reader/") + comicId + "?web=1"
                    + (requestedPage > 0 ? "&page=" + requestedPage : "");
            out.put("path", path);
        } catch (Exception ignored) {
        }
        closed = true;
        stopAnimated();
        resetWindow();
        work.shutdownNow();
        cache.shutdown();
        host.emit("native.open", out);
        host.closeOverlay(this);
    }

    private void ready(String name, List<String> urls, Map<String, String> anims, List<Float> rs, List<Integer> ch, List<String> chTitles, int start) {
        if (closed) return;
        title = name;
        pages.clear();
        pages.addAll(urls);
        animUrls.clear();
        animUrls.putAll(anims);
        ratios.clear();
        ratios.addAll(rs);
        chapters.clear();
        chapters.addAll(ch);
        chapterTitles.clear();
        chapterTitles.addAll(chTitles);
        page = Math.max(1, Math.min(pages.size(), start));
        savedPage = page;
        loading.setVisibility(GONE);
        noteView.setText(note);
        noteView.setVisibility(note.isEmpty() ? GONE : VISIBLE);
        rebuild();
        loadBookmarks();
        ui.post(clockTick);
        ui.postDelayed(doneTick, DONE_TICK_MS);
        // 第一次用：标一下点按区域
        if (!prefs.getBoolean("zoneHint", false)) {
            prefs.edit().putBoolean("zoneHint", true).apply();
            ui.postDelayed(() -> showZones(2500), 400);
        }
    }

    // ================================================================ 排版

    private boolean landscape() {
        return getWidth() > getHeight();
    }

    private boolean spreadOn() {
        if (scrollMode || spreadMode == 2) return false;
        return spreadMode == 1 || landscape();
    }

    private float ratioOf(int number) {
        float r = number >= 1 && number <= ratios.size() ? ratios.get(number - 1) : 0f;
        return r > 0 ? r : 1.42f;
    }

    /** 横版大图（宽比高长）单独占一屏 */
    private boolean wide(int number) {
        return ratioOf(number) < 1f;
    }

    private void buildSpreads() {
        spreads.clear();
        int n = pages.size();
        boolean two = spreadOn();
        // 封面单独 + 移位 = 第 1 页和第 2 页成对；不单独 + 移位 = 第 1 页单独
        boolean firstAlone = coverAlone != shift;
        int i = 1;
        while (i <= n) {
            boolean alone = !two || wide(i) || (firstAlone && i == 1) || i == n || wide(i + 1);
            if (alone) {
                spreads.add(new int[]{i});
                i += 1;
            } else {
                spreads.add(new int[]{i, i + 1});
                i += 2;
            }
        }
    }

    private boolean hasPairs() {
        for (int[] s : spreads) if (s.length == 2) return true;
        return false;
    }

    private int spreadIndexOf(int number) {
        for (int i = 0; i < spreads.size(); i++) {
            for (int p : spreads.get(i)) if (p == number) return i;
        }
        return 0;
    }

    /** 换模式、旋转屏幕、下了新页：重新排版，停在当前页 */
    private void rebuild() {
        if (pages.isEmpty() || closed) return;
        stopAuto();
        stopAnimated();
        int keep = page;
        content.removeAllViews();
        pager = null;
        strip = null;
        zoom = null;
        stripLayout = null;
        if (scrollMode) {
            buildStrip(keep);
        } else {
            buildPager(keep);
        }
        thumbLayout.setReverseLayout(rtl && !scrollMode);
        thumbAdapter.notifyDataSetChanged();
        refreshMenu();
        queueAnimated();
    }

    private int lastWidth;
    private int lastHeight;

    @Override
    protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        boolean flipped = (w > h) != (lastWidth > lastHeight);
        lastWidth = w;
        lastHeight = h;
        // 平板转了方向：双页 / 单页要重新排；设置面板也要换位置
        if (flipped && !pages.isEmpty()) {
            post(this::rebuild);
            if (settings != null && settings.isOpen()) {
                settings.close();
                post(this::showSettings);
            }
        }
    }

    // ---------------------------------------------------------------- 页面文件（裁白边）

    /** 取一页的本机文件；开了裁白边时给裁好的版本（裁不出来就用原图） */
    private void prepared(String url, PageCache.Callback done) {
        cache.fetch(url, file -> {
            // 动图不裁：裁了静态图，播放时就对不上了
            if (file == null || !crop || animUrls.containsKey(url)) {
                done.done(file);
                return;
            }
            File out = new File(cropDir, PageCache.hash(url));
            if (out.exists()) {
                // 空文件表示「不用裁」
                done.done(out.length() > 0 ? out : file);
                return;
            }
            work.execute(() -> {
                File result = cropBorders(file, out);
                ui.post(() -> {
                    if (!closed) done.done(result);
                });
            });
        });
    }

    private static int luminance(int color) {
        return (Color.red(color) * 299 + Color.green(color) * 587 + Color.blue(color) * 114) / 1000;
    }

    private static boolean lineUniform(Bitmap b, int ref, boolean row, int index) {
        int length = row ? b.getWidth() : b.getHeight();
        int odd = 0;
        int limit = Math.max(1, length / 100);
        for (int i = 0; i < length; i++) {
            int px = row ? b.getPixel(i, index) : b.getPixel(index, i);
            if (Math.abs(luminance(px) - ref) > 30 && ++odd > limit) return false;
        }
        return true;
    }

    /** 找出四周和角上颜色一样（接近白或接近黑）的边，裁掉。返回裁好的文件或原文件。 */
    @SuppressWarnings("deprecation")
    private static File cropBorders(File src, File out) {
        try {
            BitmapFactory.Options bounds = new BitmapFactory.Options();
            bounds.inJustDecodeBounds = true;
            BitmapFactory.decodeFile(src.getPath(), bounds);
            int width = bounds.outWidth;
            int height = bounds.outHeight;
            if (width <= 0 || height <= 0) return markNoCrop(src, out);
            BitmapFactory.Options opts = new BitmapFactory.Options();
            opts.inSampleSize = 1;
            while (Math.max(width, height) / (opts.inSampleSize * 2) >= 500) opts.inSampleSize *= 2;
            Bitmap small = BitmapFactory.decodeFile(src.getPath(), opts);
            if (small == null) return markNoCrop(src, out);
            int w = small.getWidth();
            int h = small.getHeight();
            int ref = luminance(small.getPixel(0, 0));
            // 只裁白边或黑边：角上是中间色（画面铺满到边）就不动
            if (ref > 45 && ref < 210) {
                small.recycle();
                return markNoCrop(src, out);
            }
            int top = 0;
            while (top < h - 1 && lineUniform(small, ref, true, top)) top++;
            int bottom = h - 1;
            while (bottom > top && lineUniform(small, ref, true, bottom)) bottom--;
            int left = 0;
            while (left < w - 1 && lineUniform(small, ref, false, left)) left++;
            int right = w - 1;
            while (right > left && lineUniform(small, ref, false, right)) right--;
            small.recycle();
            float sx = width / (float) w;
            float sy = height / (float) h;
            int pad = 2;
            Rect r = new Rect(
                    Math.max(0, Math.round((left - pad) * sx)),
                    Math.max(0, Math.round((top - pad) * sy)),
                    Math.min(width, Math.round((right + 1 + pad) * sx)),
                    Math.min(height, Math.round((bottom + 1 + pad) * sy)));
            boolean little = r.width() > width * 0.97f && r.height() > height * 0.97f;
            boolean tooMuch = r.width() < width * 0.4f || r.height() < height * 0.4f;
            if (little || tooMuch) return markNoCrop(src, out);
            BitmapRegionDecoder decoder = BitmapRegionDecoder.newInstance(src.getPath(), false);
            BitmapFactory.Options ro = new BitmapFactory.Options();
            ro.inSampleSize = 1;
            while (r.height() / ro.inSampleSize > 6000 || r.width() / ro.inSampleSize > 6000) ro.inSampleSize *= 2;
            Bitmap region = decoder.decodeRegion(r, ro);
            decoder.recycle();
            if (region == null) return markNoCrop(src, out);
            File tmp = new File(out.getPath() + ".part");
            try (FileOutputStream stream = new FileOutputStream(tmp)) {
                region.compress(Bitmap.CompressFormat.JPEG, 92, stream);
            } finally {
                region.recycle();
            }
            return tmp.renameTo(out) ? out : src;
        } catch (Exception | OutOfMemoryError e) {
            return src;
        }
    }

    private static File markNoCrop(File src, File out) {
        try {
            //noinspection ResultOfMethodCallIgnored
            out.createNewFile();
        } catch (Exception ignored) {
        }
        return src;
    }

    // ---------------------------------------------------------------- 翻页

    private void buildPager(int keep) {
        buildSpreads();
        pager = new ViewPager2(getContext());
        pager.setLayoutDirection(rtl ? LAYOUT_DIRECTION_RTL : LAYOUT_DIRECTION_LTR);
        pager.setOffscreenPageLimit(1);
        pager.setAdapter(new PagedAdapter());
        pager.setCurrentItem(spreadIndexOf(keep), false);
        pager.registerOnPageChangeCallback(new ViewPager2.OnPageChangeCallback() {
            @Override
            public void onPageSelected(int position) {
                if (position < 0 || position >= spreads.size()) return;
                int[] s = spreads.get(position);
                pageChanged(s[s.length - 1] == page ? page : s[0]);
                preload(position);
                queueAnimated();
            }
        });
        content.addView(pager, match());
        preload(pager.getCurrentItem());
    }

    private void preload(int spreadIndex) {
        for (int i = spreadIndex - 1; i <= spreadIndex + 3; i++) {
            if (i < 0 || i >= spreads.size()) continue;
            for (int p : spreads.get(i)) cache.fetch(pages.get(p - 1), null);
        }
    }

    private final class PagedHolder extends RecyclerView.ViewHolder {
        final SubsamplingScaleImageView image;
        final AnimLayer anim;
        final ProgressBar spinner;
        String key = "";

        PagedHolder(FrameLayout root, SubsamplingScaleImageView image, AnimLayer anim, ProgressBar spinner) {
            super(root);
            this.image = image;
            this.anim = anim;
            this.spinner = spinner;
        }
    }

    private final class PagedAdapter extends RecyclerView.Adapter<PagedHolder> {
        @NonNull
        @Override
        public PagedHolder onCreateViewHolder(@NonNull ViewGroup parent, int viewType) {
            Context c = parent.getContext();
            FrameLayout root = new FrameLayout(c);
            root.setLayoutParams(new RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
            // 页面内容本身不跟着 RTL 镜像
            root.setLayoutDirection(LAYOUT_DIRECTION_LTR);
            SubsamplingScaleImageView image = new SubsamplingScaleImageView(c);
            image.setMinimumScaleType(SubsamplingScaleImageView.SCALE_TYPE_CENTER_INSIDE);
            image.setDoubleTapZoomStyle(SubsamplingScaleImageView.ZOOM_FOCUS_FIXED);
            image.setDoubleTapZoomScale(2.5f);
            image.setMaxScale(6f);
            image.setOrientation(SubsamplingScaleImageView.ORIENTATION_USE_EXIF);
            image.setBackgroundColor(BG_COLORS[bg]);
            GestureDetector taps = new GestureDetector(c, new GestureDetector.SimpleOnGestureListener() {
                @Override
                public boolean onSingleTapConfirmed(MotionEvent e) {
                    onTap(e.getX() / Math.max(1, image.getWidth()), e.getY() / Math.max(1, image.getHeight()));
                    return true;
                }
            });
            image.setOnTouchListener((v, e) -> {
                if (e.getActionMasked() == MotionEvent.ACTION_DOWN && autoRunning) stopAuto();
                taps.onTouchEvent(e);
                return false;
            });
            root.addView(image, match());
            AnimLayer anim = new AnimLayer(c, image);
            root.addView(anim, match());
            ProgressBar spinner = new ProgressBar(c);
            root.addView(spinner, Ui.frame(Ui.dp(c, 40), Ui.dp(c, 40), Gravity.CENTER));
            return new PagedHolder(root, image, anim, spinner);
        }

        @Override
        public void onBindViewHolder(@NonNull PagedHolder holder, int position) {
            int[] s = spreads.get(position);
            String key = s.length == 1 ? "p" + s[0] : "s" + s[0] + "-" + s[1] + (rtl ? "r" : "l");
            holder.key = key;
            holder.image.recycle();
            holder.spinner.setVisibility(VISIBLE);
            PageCache.Callback shown = file -> {
                if (!key.equals(holder.key)) return;
                show(holder, file);
            };
            if (s.length == 1) prepared(pages.get(s[0] - 1), shown);
            else loadSpread(s, shown);
        }

        private void show(PagedHolder holder, File file) {
            holder.spinner.setVisibility(GONE);
            if (file == null) {
                holder.image.recycle();
                host.toast("有一页没加载出来");
                return;
            }
            SubsamplingScaleImageView image = holder.image;
            image.setMinimumScaleType(SubsamplingScaleImageView.SCALE_TYPE_CENTER_INSIDE);
            image.setOnImageEventListener(new SubsamplingScaleImageView.DefaultOnImageEventListener() {
                @Override
                public void onReady() {
                    applyScale(image);
                }
            });
            image.setImage(ImageSource.uri(Uri.fromFile(file)));
        }

        @Override
        public void onViewRecycled(@NonNull PagedHolder holder) {
            holder.key = "";
            holder.anim.clear();
            holder.image.recycle();
        }

        @Override
        public int getItemCount() {
            return spreads.size();
        }
    }

    /** 适应宽度 / 高度 / 原始大小：图片准备好后设缩放和起始位置（从阅读方向的开头看起） */
    private void applyScale(SubsamplingScaleImageView image) {
        if (scaleType == 0) return;
        int vw = image.getWidth();
        int vh = image.getHeight();
        int sw = image.getSWidth();
        int sh = image.getSHeight();
        int o = image.getAppliedOrientation();
        if (o == 90 || o == 270) {
            int t = sw;
            sw = sh;
            sh = t;
        }
        if (vw <= 0 || vh <= 0 || sw <= 0 || sh <= 0) return;
        float fit = Math.min(vw / (float) sw, vh / (float) sh);
        float s = scaleType == 1 ? vw / (float) sw : scaleType == 2 ? vh / (float) sh : 1f;
        float halfW = vw / 2f / s;
        float halfH = vh / 2f / s;
        float cx = halfW * 2 >= sw ? sw / 2f : (rtl ? sw - halfW : halfW);
        float cy = halfH * 2 >= sh ? sh / 2f : halfH;
        image.setMinimumScaleType(SubsamplingScaleImageView.SCALE_TYPE_CUSTOM);
        image.setMinScale(Math.min(fit, s));
        image.setMaxScale(Math.max(6f, s * 3));
        image.setScaleAndCenter(s, new PointF(cx, cy));
    }

    private PagedHolder currentHolder() {
        if (pager == null || !(pager.getChildAt(0) instanceof RecyclerView)) return null;
        RecyclerView.ViewHolder h = ((RecyclerView) pager.getChildAt(0)).findViewHolderForAdapterPosition(pager.getCurrentItem());
        return h instanceof PagedHolder ? (PagedHolder) h : null;
    }

    private SubsamplingScaleImageView currentImage() {
        PagedHolder holder = currentHolder();
        return holder != null ? holder.image : null;
    }

    /** 放大着看时：先在这一页里往阅读方向挪一屏，挪到头了才翻页。返回 true 表示挪了。 */
    private boolean panPaged(int dir) {
        SubsamplingScaleImageView image = currentImage();
        if (image == null || !image.isReady()) return false;
        PointF center = image.getCenter();
        if (center == null) return false;
        float s = image.getScale();
        int sw = image.getSWidth();
        int sh = image.getSHeight();
        int o = image.getAppliedOrientation();
        if (o == 90 || o == 270) {
            int t = sw;
            sw = sh;
            sh = t;
        }
        float halfW = image.getWidth() / 2f / s;
        float halfH = image.getHeight() / 2f / s;
        float step = 0.85f;
        PointF target = null;
        if (dir > 0 && center.y + halfH < sh - 2) {
            target = new PointF(center.x, Math.min(sh - halfH, center.y + halfH * 2 * step));
        } else if (dir < 0 && center.y - halfH > 2) {
            target = new PointF(center.x, Math.max(halfH, center.y - halfH * 2 * step));
        } else {
            // 横向：从右往左看时往左挪是往前
            int forward = rtl ? -1 : 1;
            int h = dir * forward;
            if (h > 0 && center.x + halfW < sw - 2) {
                target = new PointF(Math.min(sw - halfW, center.x + halfW * 2 * step), dir > 0 ? halfH : sh - halfH);
            } else if (h < 0 && center.x - halfW > 2) {
                target = new PointF(Math.max(halfW, center.x - halfW * 2 * step), dir > 0 ? halfH : sh - halfH);
            }
        }
        if (target == null) return false;
        if (animate) {
            SubsamplingScaleImageView.AnimationBuilder a = image.animateCenter(target);
            if (a != null) a.withDuration(220).start();
        } else {
            image.setScaleAndCenter(s, target);
        }
        return true;
    }

    /** 两页拼成一张图（顺序按翻页方向），再交给分块解码 */
    private void loadSpread(int[] s, PageCache.Callback done) {
        String a = pages.get(s[0] - 1);
        String b = pages.get(s[1] - 1);
        File out = new File(spreadDir, PageCache.hash(a + "|" + b + "|" + rtl + "|" + crop) + ".jpg");
        if (out.length() > 0) {
            done.done(out);
            return;
        }
        prepared(a, fa -> prepared(b, fb -> {
            if (fa == null || fb == null) {
                done.done(null);
                return;
            }
            boolean reverse = rtl;
            work.execute(() -> {
                File result = merge(reverse ? fb : fa, reverse ? fa : fb, out) ? out : null;
                ui.post(() -> {
                    if (!closed) done.done(result);
                });
            });
        }));
    }

    private static boolean merge(File left, File right, File out) {
        Bitmap l = decodeLimited(left, 3000);
        Bitmap r = decodeLimited(right, 3000);
        if (l == null || r == null) return false;
        int height = Math.max(l.getHeight(), r.getHeight());
        int lw = Math.round(l.getWidth() * (height / (float) l.getHeight()));
        int rw = Math.round(r.getWidth() * (height / (float) r.getHeight()));
        Bitmap canvasBitmap = Bitmap.createBitmap(lw + rw, height, Bitmap.Config.ARGB_8888);
        Canvas canvas = new Canvas(canvasBitmap);
        canvas.drawColor(Color.BLACK);
        Paint paint = new Paint(Paint.FILTER_BITMAP_FLAG);
        canvas.drawBitmap(l, null, new Rect(0, 0, lw, height), paint);
        canvas.drawBitmap(r, null, new Rect(lw, 0, lw + rw, height), paint);
        l.recycle();
        r.recycle();
        File tmp = new File(out.getPath() + ".part");
        try (FileOutputStream stream = new FileOutputStream(tmp)) {
            canvasBitmap.compress(Bitmap.CompressFormat.JPEG, 92, stream);
        } catch (Exception e) {
            return false;
        } finally {
            canvasBitmap.recycle();
        }
        return tmp.renameTo(out);
    }

    /** 解码时按 2 的倍数缩小，高不超过 maxHeight */
    private static Bitmap decodeLimited(File file, int maxHeight) {
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(file.getPath(), bounds);
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null;
        BitmapFactory.Options opts = new BitmapFactory.Options();
        opts.inSampleSize = 1;
        while (bounds.outHeight / (opts.inSampleSize * 2) >= maxHeight) opts.inSampleSize *= 2;
        return BitmapFactory.decodeFile(file.getPath(), opts);
    }

    // ---------------------------------------------------------------- 动图

    /** 动图盖在第一帧静态图上面播放，跟着静态图缩放和移动；双页时左右各放一张 */
    private static final class AnimLayer extends View {
        static final int WHOLE = 0;
        static final int LEFT = 1;
        static final int RIGHT = 2;

        private final SubsamplingScaleImageView image;
        private final Drawable[] parts = new Drawable[3];

        AnimLayer(Context c, SubsamplingScaleImageView image) {
            super(c);
            this.image = image;
            image.setOnStateChangedListener(new SubsamplingScaleImageView.OnStateChangedListener() {
                @Override
                public void onScaleChanged(float newScale, int origin) {
                    follow();
                }

                @Override
                public void onCenterChanged(PointF newCenter, int origin) {
                    follow();
                }
            });
        }

        private void follow() {
            for (Drawable d : parts) if (d != null) postInvalidateOnAnimation();
        }

        void put(int part, Drawable d) {
            d.setBounds(0, 0, d.getIntrinsicWidth(), d.getIntrinsicHeight());
            d.setCallback(this);
            parts[part] = d;
            invalidate();
        }

        void clear() {
            for (int i = 0; i < parts.length; i++) {
                if (parts[i] != null) parts[i].setCallback(null);
                parts[i] = null;
            }
            invalidate();
        }

        @Override
        protected boolean verifyDrawable(@NonNull Drawable who) {
            return who == parts[WHOLE] || who == parts[LEFT] || who == parts[RIGHT] || super.verifyDrawable(who);
        }

        @Override
        protected void onDraw(@NonNull Canvas canvas) {
            if (!image.isReady()) return;
            PointF origin = image.sourceToViewCoord(0, 0);
            if (origin == null) return;
            float scale = image.getScale();
            for (int i = 0; i < parts.length; i++) {
                Drawable d = parts[i];
                if (d == null || d.getIntrinsicWidth() <= 0 || d.getIntrinsicHeight() <= 0) continue;
                // 双页拼图时两张高度一样、宽度按各自比例（见 merge）
                float h = image.getSHeight();
                float w = i == WHOLE ? image.getSWidth() : h * d.getIntrinsicWidth() / d.getIntrinsicHeight();
                float left = i == RIGHT ? image.getSWidth() - w : 0;
                canvas.save();
                canvas.translate(origin.x + left * scale, origin.y);
                canvas.scale(w * scale / d.getIntrinsicWidth(), h * scale / d.getIntrinsicHeight());
                d.draw(canvas);
                canvas.restore();
            }
        }
    }

    private final Runnable animStart = this::startAnimated;
    private int animToken;
    private final List<String> animFetching = new ArrayList<>();
    private final List<Runnable> animStops = new ArrayList<>();

    /** 换页后停掉旧的，停留一下再播这一页（快速翻过去的不下载） */
    private void queueAnimated() {
        if (animUrls.isEmpty() || Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return;
        stopAnimated();
        ui.postDelayed(animStart, 250);
    }

    private void stopAnimated() {
        animToken++;
        ui.removeCallbacks(animStart);
        for (String url : animFetching) cache.cancel(url);
        animFetching.clear();
        for (Runnable stop : animStops) stop.run();
        animStops.clear();
        animLoading.setVisibility(GONE);
    }

    private void startAnimated() {
        if (closed || pages.isEmpty() || Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return;
        int[] shown = {page};
        if (pager != null) {
            if (pager.getCurrentItem() >= spreads.size()) return;
            shown = spreads.get(pager.getCurrentItem());
        }
        int token = animToken;
        prefetchAnimated();
        for (int i = 0; i < shown.length; i++) {
            int number = shown[i];
            String url = number <= pages.size() ? animUrls.get(pages.get(number - 1)) : null;
            if (url == null) continue;
            int part = shown.length == 1 ? AnimLayer.WHOLE : (i == 0) != rtl ? AnimLayer.LEFT : AnimLayer.RIGHT;
            animFetching.add(url);
            animLoading.setVisibility(VISIBLE);
            cache.fetch(url, file -> {
                if (closed || token != animToken) return;
                if (file == null) {
                    animDone(url);
                    return;
                }
                work.execute(() -> {
                    AnimatedImageDrawable drawable = decodeAnimated(file);
                    ui.post(() -> {
                        if (closed || token != animToken) return;
                        animDone(url);
                        if (drawable != null) playAnimated(drawable, number, part);
                    });
                });
            });
        }
    }

    /** 下一屏（条漫是下一页）是动图时提前下电脑已经转好的 WebP */
    private void prefetchAnimated() {
        int[] next;
        if (pager != null) {
            int item = pager.getCurrentItem() + 1;
            if (item >= spreads.size()) return;
            next = spreads.get(item);
        } else {
            next = new int[]{page + 1};
        }
        for (int number : next) {
            String url = number >= 1 && number <= pages.size() ? animUrls.get(pages.get(number - 1)) : null;
            if (url != null) cache.prefetch(url);
        }
    }

    private void animDone(String url) {
        animFetching.remove(url);
        if (animFetching.isEmpty()) animLoading.setVisibility(GONE);
    }

    /** 不是动图（只有一帧）或者解不开时返回 null，继续显示静态图 */
    @RequiresApi(Build.VERSION_CODES.P)
    private static AnimatedImageDrawable decodeAnimated(File file) {
        try {
            Drawable d = ImageDecoder.decodeDrawable(ImageDecoder.createSource(file), (decoder, info, source) -> {
                int longest = Math.max(info.getSize().getWidth(), info.getSize().getHeight());
                if (longest > 2600) decoder.setTargetSampleSize(2);
            });
            return d instanceof AnimatedImageDrawable ? (AnimatedImageDrawable) d : null;
        } catch (Exception | OutOfMemoryError e) {
            return null;
        }
    }

    @RequiresApi(Build.VERSION_CODES.P)
    private void playAnimated(AnimatedImageDrawable drawable, int number, int part) {
        if (pager != null) {
            PagedHolder holder = currentHolder();
            if (holder == null) return;
            holder.anim.put(part, drawable);
            animStops.add(() -> {
                drawable.stop();
                holder.anim.clear();
            });
        } else if (strip != null) {
            RecyclerView.ViewHolder h = strip.findViewHolderForAdapterPosition(number - 1);
            if (!(h instanceof StripHolder)) return;
            StripHolder holder = (StripHolder) h;
            String url = holder.url;
            RecyclerView list = strip;
            setHeight(holder.image, stripWidth(), drawable.getIntrinsicHeight() / (float) drawable.getIntrinsicWidth());
            holder.playing = drawable;
            holder.image.setImageDrawable(drawable);
            animStops.add(() -> {
                drawable.stop();
                if (holder.playing != drawable) return; // 已经被回收给别的页用了
                holder.playing = null;
                holder.image.setImageBitmap(holder.still);
                // 这里可能正在滚动回调里，不能直接改列表
                if (holder.still == null && url.equals(holder.url)) list.post(() -> list.getAdapter().notifyItemChanged(number - 1));
            });
        }
        drawable.setRepeatCount(AnimatedImageDrawable.REPEAT_INFINITE);
        drawable.start();
    }

    // ---------------------------------------------------------------- 点按 / 翻页

    /** 点在 (fx, fy)（0..1）：-1 上一页、0 菜单、1 下一页 */
    private int zoneAt(float fx, float fy) {
        return zone(tapLayout, tapInvert, rtl && !scrollMode, fx, fy);
    }

    /** 点在 (fx, fy)（0～1）翻上一页 -1、下一页 1、菜单 0；flip：从右往左翻时左右对调 */
    static int zone(int tapLayout, boolean tapInvert, boolean flip, float fx, float fy) {
        float x = flip ? 1 - fx : fx;
        int r;
        switch (tapLayout) {
            case 1: // L 形：左上是上一页，右下是下一页
                if ((x < 0.33f && fy < 0.66f) || (fy < 0.33f && x < 0.66f)) r = -1;
                else if ((x > 0.66f && fy > 0.33f) || (fy > 0.66f && x > 0.33f)) r = 1;
                else r = 0;
                break;
            case 2: // Kindle：顶上一条菜单，左边一窄条上一页，其余下一页
                r = fy < 0.15f ? 0 : x < 0.3f ? -1 : 1;
                break;
            case 3: // 边缘：两边都是下一页，底部中间上一页
                r = x < 0.2f || x > 0.8f ? 1 : fy > 0.8f ? -1 : 0;
                break;
            case 4:
                r = 0;
                break;
            default: // 左右
                r = x < 0.3f ? -1 : x > 0.7f ? 1 : 0;
        }
        return tapInvert ? -r : r;
    }

    private void onTap(float fx, float fy) {
        if (menu.getVisibility() == VISIBLE) {
            hideMenu();
            return;
        }
        if (autoRunning) {
            stopAuto();
            return;
        }
        int zone = zoneAt(fx, fy);
        if (zone == 0) showMenu();
        else turn(zone);
    }

    /** 往阅读方向翻（dir = 1 下一页，-1 上一页） */
    private void turn(int dir) {
        if (pager != null) {
            if (panPaged(dir)) return;
            int target = pager.getCurrentItem() + dir;
            if (target >= 0 && target < spreads.size()) {
                pager.setCurrentItem(target, animate);
            } else if (dir > 0 && canAskDone()) {
                showDone();
            } else {
                host.toast(dir > 0 ? "已经是最后一页" : "已经是第一页");
            }
        } else {
            scrollScreen(dir);
        }
    }

    // ---------------------------------------------------------------- 条漫

    private void buildStrip(int keep) {
        Context c = getContext();
        strip = new RecyclerView(c);
        stripLayout = new LinearLayoutManager(c);
        strip.setLayoutManager(stripLayout);
        strip.setItemViewCacheSize(4);
        strip.setVerticalScrollBarEnabled(false);
        strip.setAdapter(new StripAdapter());
        zoom = new ZoomFrame(c, strip, (x, y) -> onTap(x / Math.max(1, getWidth()), y / Math.max(1, getHeight())));
        content.addView(zoom, match());
        int pad = Math.round(getWidth() * side / 100f);
        strip.setPadding(pad, 0, pad, 0);
        stripLayout.scrollToPositionWithOffset(keep - 1, 0);
        strip.addOnItemTouchListener(new RecyclerView.SimpleOnItemTouchListener() {
            @Override
            public boolean onInterceptTouchEvent(@NonNull RecyclerView rv, @NonNull MotionEvent e) {
                if (e.getActionMasked() == MotionEvent.ACTION_DOWN && autoRunning) stopAuto();
                return false;
            }
        });
        strip.addOnScrollListener(new RecyclerView.OnScrollListener() {
            @Override
            public void onScrolled(@NonNull RecyclerView rv, int dx, int dy) {
                // 屏幕上三分之一处的那一页算当前页
                View v = rv.findChildViewUnder(rv.getWidth() / 2f, rv.getHeight() / 3f);
                if (v == null) return;
                int position = rv.getChildAdapterPosition(v);
                if (position >= 0) pageChanged(position + 1);
            }
        });
    }

    private void scrollScreen(int direction) {
        if (strip == null) return;
        if (direction > 0 && !strip.canScrollVertically(1)) {
            if (canAskDone()) showDone();
            else host.toast("已经到底了");
            return;
        }
        int distance = Math.round(direction * strip.getHeight() * 0.85f);
        if (animate) strip.smoothScrollBy(0, distance);
        else strip.scrollBy(0, distance);
    }

    private int stripWidth() {
        int width = strip != null && strip.getWidth() > 0 ? strip.getWidth() : getWidth();
        int pad = strip != null ? strip.getPaddingLeft() + strip.getPaddingRight() : 0;
        return Math.max(1, width - pad);
    }

    private static final class StripHolder extends RecyclerView.ViewHolder {
        final ImageView image;
        String url = "";
        Bitmap still;      // 这一页的静态图
        Drawable playing;  // 正在这里播的动图

        StripHolder(ImageView image) {
            super(image);
            this.image = image;
        }
    }

    private final class StripAdapter extends RecyclerView.Adapter<StripHolder> {
        @NonNull
        @Override
        public StripHolder onCreateViewHolder(@NonNull ViewGroup parent, int viewType) {
            ImageView image = new ImageView(parent.getContext());
            image.setScaleType(ImageView.ScaleType.FIT_XY);
            image.setBackgroundColor(bg == 2 ? 0xFFE6E6E6 : 0xFF111111);
            RecyclerView.LayoutParams lp = new RecyclerView.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 100);
            lp.bottomMargin = Ui.dp(parent.getContext(), gap);
            image.setLayoutParams(lp);
            return new StripHolder(image);
        }

        @Override
        public void onBindViewHolder(@NonNull StripHolder holder, int position) {
            int width = stripWidth();
            String url = pages.get(position);
            holder.url = url;
            Bitmap hit = stripBitmaps.get(url);
            setHeight(holder.image, width, hit != null ? hit.getHeight() / (float) hit.getWidth() : ratioOf(position + 1));
            holder.playing = null;
            holder.still = hit;
            holder.image.setImageBitmap(hit);
            if (hit != null) return;
            prepared(url, file -> {
                if (file == null || !url.equals(holder.url)) return;
                work.execute(() -> {
                    Bitmap bitmap = decodeForWidth(file, width);
                    ui.post(() -> {
                        if (bitmap == null || closed) return;
                        stripBitmaps.put(url, bitmap);
                        if (!url.equals(holder.url)) return;
                        holder.still = bitmap;
                        if (holder.playing != null) return;
                        setHeight(holder.image, width, bitmap.getHeight() / (float) bitmap.getWidth());
                        holder.image.setImageBitmap(bitmap);
                    });
                });
            });
            // 往下多准备几页
            for (int i = position + 1; i <= position + 3 && i < pages.size(); i++) cache.fetch(pages.get(i), null);
        }

        @Override
        public void onViewRecycled(@NonNull StripHolder holder) {
            holder.url = "";
            holder.still = null;
            holder.playing = null;
            holder.image.setImageBitmap(null);
        }

        @Override
        public int getItemCount() {
            return pages.size();
        }
    }

    private static void setHeight(View view, int width, float ratio) {
        ViewGroup.LayoutParams lp = view.getLayoutParams();
        int height = Math.max(1, Math.round(width * ratio));
        if (lp.height != height) {
            lp.height = height;
            view.setLayoutParams(lp);
        }
    }

    /** 条漫按屏幕宽度解码（太长的图再缩一点，免得占满内存） */
    private static Bitmap decodeForWidth(File file, int width) {
        BitmapFactory.Options bounds = new BitmapFactory.Options();
        bounds.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(file.getPath(), bounds);
        if (bounds.outWidth <= 0) return null;
        BitmapFactory.Options opts = new BitmapFactory.Options();
        opts.inSampleSize = 1;
        while (bounds.outWidth / (opts.inSampleSize * 2) >= width
                || bounds.outHeight / opts.inSampleSize > 12000) {
            opts.inSampleSize *= 2;
        }
        return BitmapFactory.decodeFile(file.getPath(), opts);
    }

    // ---------------------------------------------------------------- 自动翻页 / 滚动

    private static long autoInterval(int speed) {
        return (11 - speed) * 1500L;
    }

    private final Runnable autoTick = new Runnable() {
        @Override
        public void run() {
            if (!autoRunning || closed) return;
            if (strip != null) {
                if (!strip.canScrollVertically(1)) {
                    stopAuto();
                    host.toast("已经到底了");
                    return;
                }
                // 速度 1..10 = 每秒 24..240 dp
                autoCarry += Ui.dp(getContext(), autoSpeed * 24) / 60f;
                int px = (int) autoCarry;
                autoCarry -= px;
                if (px > 0) strip.scrollBy(0, px);
                ui.postDelayed(this, 16);
            } else if (pager != null) {
                if (pager.getCurrentItem() >= spreads.size() - 1) {
                    stopAuto();
                    host.toast("已经是最后一页");
                    return;
                }
                pager.setCurrentItem(pager.getCurrentItem() + 1, animate);
                ui.postDelayed(this, autoInterval(autoSpeed));
            }
        }
    };

    private void startAuto() {
        if (pages.isEmpty()) return;
        autoRunning = true;
        autoCarry = 0;
        host.activity().getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        hideMenu();
        host.toast(scrollMode ? "自动滚动，点一下屏幕停止" : "自动翻页，点一下屏幕停止");
        ui.removeCallbacks(autoTick);
        ui.postDelayed(autoTick, scrollMode ? 16 : autoInterval(autoSpeed));
    }

    private void stopAuto() {
        if (!autoRunning) return;
        autoRunning = false;
        ui.removeCallbacks(autoTick);
        refreshChips();
    }

    // ================================================================ 读完确认

    private boolean canAskDone() {
        if (closed || pages.isEmpty() || readingStatus.isEmpty() || "read".equals(readingStatus) || doneDismissed) return false;
        if (preview && (!note.isEmpty() || pages.size() < declaredTotal)) return false;
        if (menu.getVisibility() == VISIBLE || sheet != null || (settings != null && settings.isOpen())) return false;
        if (pager != null) return !spreads.isEmpty() && pager.getCurrentItem() >= spreads.size() - 1;
        return strip != null && strip.getChildCount() > 0 && !strip.canScrollVertically(1);
    }

    private final Runnable doneTick = new Runnable() {
        @Override
        public void run() {
            if (closed) return;
            if (!doneBusy) {
                if (!canAskDone()) {
                    doneTicks = 0;
                    hideDone();
                } else if (++doneTicks >= DONE_TICKS) {
                    showDone();
                }
            }
            ui.postDelayed(this, DONE_TICK_MS);
        }
    };

    private void showDone() {
        if (doneCard != null) return;
        Context c = getContext();
        LinearLayout card = new LinearLayout(c);
        card.setGravity(Gravity.CENTER_VERTICAL);
        card.setPadding(Ui.dp(c, 18), Ui.dp(c, 12), Ui.dp(c, 12), Ui.dp(c, 12));
        card.setBackground(Ui.round(Ui.PANEL, Ui.dp(c, 18)));
        card.setElevation(Ui.dp(c, 8));
        card.setClickable(true);
        LinearLayout texts = new LinearLayout(c);
        texts.setOrientation(LinearLayout.VERTICAL);
        texts.addView(Ui.text(c, "这本读完了吗？", 16, Ui.TEXT, true));
        texts.addView(Ui.text(c, "标为已读后，进度不再变化", 12, Ui.TEXT_2, false));
        LinearLayout.LayoutParams textsLp = Ui.wrap();
        textsLp.rightMargin = Ui.dp(c, 18);
        card.addView(texts, textsLp);
        card.addView(Ui.chip(c, "还没有", v -> {
            doneDismissed = true;
            hideDone();
        }), Ui.wrap());
        TextView yes = Ui.chip(c, "读完了", v -> confirmDone());
        yes.setBackground(Ui.round(Ui.ACCENT, Ui.dp(c, 20)));
        yes.setTextColor(0xFF00131F);
        LinearLayout.LayoutParams yesLp = Ui.wrap();
        yesLp.leftMargin = Ui.dp(c, 8);
        card.addView(yes, yesLp);
        FrameLayout.LayoutParams lp = Ui.frame(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
        lp.bottomMargin = Ui.dp(c, 40);
        doneCard = card;
        addView(card, lp);
        card.setAlpha(0f);
        card.setTranslationY(Ui.dp(c, 16));
        card.animate().alpha(1f).translationY(0f).setDuration(180).start();
    }

    private void hideDone() {
        if (doneCard == null) return;
        removeView(doneCard);
        doneCard = null;
    }

    private void confirmDone() {
        if (doneBusy) return;
        doneBusy = true;
        if (doneCard != null) doneCard.setAlpha(0.6f);
        new Thread(() -> {
            boolean saved;
            try {
                JSONObject body = new JSONObject().put(preview ? "recommendation_id" : "comic_id", comicId).put("status", "read");
                Http.api(host, "PUT", preview ? "/v1/recommendation/reading-status" : "/v1/comic/reading-status", body, 20);
                saved = true;
            } catch (Exception e) {
                saved = false;
            }
            boolean ok = saved;
            ui.post(() -> {
                doneBusy = false;
                if (closed) return;
                if (ok) {
                    readingStatus = "read";
                    hideDone();
                    host.toast("已标为已读");
                } else {
                    if (doneCard != null) doneCard.setAlpha(1f);
                    host.toast("没有保存成功，请再试一次");
                }
            });
        }, "ulw-read-done").start();
    }

    // ================================================================ 书签

    private void loadBookmarks() {
        int round = bookmarkRound;
        new Thread(() -> {
            // 旧版电脑端没有这个接口，连不上时也保持原样
            JSONArray items = Http.object(host, "/v1/comic/bookmarks?comic_id=" + Http.encode(comicId)).optJSONArray("items");
            if (items == null) return;
            ui.post(() -> {
                if (!closed && round == bookmarkRound) showBookmarks(items);
            });
        }, "ulw-bookmarks").start();
    }

    private void showBookmarks(JSONArray items) {
        TreeSet<Integer> latest = new TreeSet<>();
        for (int i = 0; i < items.length(); i++) {
            JSONObject item = items.optJSONObject(i);
            if (item != null && item.optInt("page") > 0) latest.add(item.optInt("page"));
        }
        if (latest.equals(bookmarks)) return;
        bookmarks.clear();
        bookmarks.addAll(latest);
        refreshChips();
        refreshPageLabel();
    }

    /** 现在这一屏有书签的几页（双页时可能两页都有） */
    private List<Integer> markedHere() {
        List<Integer> marked = new ArrayList<>();
        for (String text : pageLabel().split("-")) {
            int number = Integer.parseInt(text);
            if (bookmarks.contains(number)) marked.add(number);
        }
        return marked;
    }

    /** 这一屏有书签就去掉，没有就给当前页加上 */
    private void toggleBookmark() {
        if (bookmarkBusy || pages.isEmpty()) return;
        bookmarkBusy = true;
        bookmarkRound++;
        List<Integer> marked = markedHere();
        boolean on = marked.isEmpty();
        if (on) marked.add(page);
        new Thread(() -> {
            JSONArray items = null;
            String error = "";
            try {
                for (int number : marked) {
                    JSONObject body = new JSONObject().put("comic_id", comicId).put("page", number).put("on", on);
                    Object data = Http.api(host, "PUT", "/v1/comic/bookmarks", body, 20);
                    items = Http.array(((JSONObject) data).opt("items"));
                }
            } catch (Exception e) {
                error = "书签没有保存成功，请再试一次";
            }
            JSONArray saved = items;
            String text = error;
            ui.post(() -> {
                bookmarkBusy = false;
                bookmarkRound++;
                if (closed) return;
                if (saved != null) showBookmarks(saved);
                if (!text.isEmpty()) host.toast(text);
                else flash(on ? "第 " + marked.get(0) + " 页已加书签" : "已去掉书签");
            });
        }, "ulw-bookmark").start();
    }

    private void showBookmarkList() {
        List<Ui.Option> options = new ArrayList<>();
        List<Integer> here = markedHere();
        for (int number : bookmarks) {
            // 换过文件、页数变少时，超出的不显示
            if (number > pages.size()) break;
            int chapter = -1;
            for (int i = 0; i < chapters.size(); i++) if (chapters.get(i) <= number) chapter = i;
            String name = chapter < 0 ? "" : chapterTitles.get(chapter).isEmpty() ? "第 " + (chapter + 1) + " 章" : chapterTitles.get(chapter);
            options.add(new Ui.Option("第 " + number + " 页", name, here.contains(number), () -> jump(number)));
        }
        if (options.isEmpty()) {
            host.toast("还没有书签，点右上角的书签按钮给这一页加上");
            return;
        }
        if (sheet != null) removeView(sheet);
        sheet = Ui.sheet(this, "书签", options, () -> sheet = null);
    }

    // ================================================================ 当前页 / 菜单

    private void pageChanged(int number) {
        if (number == page) return;
        page = number;
        refreshPageLabel();
        if (strip != null) queueAnimated();
        ui.removeCallbacks(saveSoon);
        ui.postDelayed(saveSoon, 1500);
    }

    private void jump(int number) {
        int target = Math.max(1, Math.min(pages.size(), number));
        page = target;
        stopAuto();
        if (pager != null) {
            pager.setCurrentItem(spreadIndexOf(target), false);
        } else if (stripLayout != null) {
            stripLayout.scrollToPositionWithOffset(target - 1, 0);
            queueAnimated();
        }
        refreshPageLabel();
        ui.removeCallbacks(saveSoon);
        ui.postDelayed(saveSoon, 1500);
    }

    private int chapterIndex() {
        int current = -1;
        for (int i = 0; i < chapters.size(); i++) if (chapters.get(i) <= page) current = i;
        return current;
    }

    private void stepChapter(int dir) {
        if (chapters.isEmpty()) return;
        int i = chapterIndex();
        int target = i + dir;
        if (dir < 0 && i >= 0 && page > chapters.get(i)) target = i; // 先回到本章开头
        if (target < 0 || target >= chapters.size()) {
            host.toast(dir > 0 ? "已经是最后一章" : "已经是第一章");
            return;
        }
        jump(chapters.get(target));
    }

    private String pageLabel() {
        if (pager != null && pager.getCurrentItem() < spreads.size()) {
            int[] s = spreads.get(pager.getCurrentItem());
            if (s.length == 2) return s[0] + "-" + s[1];
        }
        return String.valueOf(page);
    }

    private void refreshPageLabel() {
        pageView.setText(pageLabel());
        totalView.setText(String.valueOf(pages.size()));
        seekBar.setMax(Math.max(0, pages.size() - 1));
        seekBar.setProgress(page - 1);
        int ci = chapterIndex();
        String chapter = ci >= 0 ? (chapterTitles.get(ci).isEmpty() ? "第 " + (ci + 1) + " 章" : chapterTitles.get(ci)) : "";
        int percent = pages.isEmpty() ? 0 : Math.round(page * 100f / pages.size());
        subtitleView.setText((chapter.isEmpty() ? "" : chapter + " · ") + "第 " + pageLabel() + " / " + pages.size() + " 页 · " + percent + "%");
        boolean marked = !markedHere().isEmpty();
        bookmarkButton.setImageResource(marked ? R.drawable.vp_bookmark_on : R.drawable.vp_bookmark);
        bookmarkButton.setContentDescription(marked ? "去掉这一页的书签" : "给这一页加书签");
        bookmarkButton.setVisibility(pages.isEmpty() ? GONE : VISIBLE);
        if (menu.getVisibility() == VISIBLE) thumbAdapter.notifyDataSetChanged();
        refreshInfo();
    }

    /** 右下角：页码 · 时间 · 电量 */
    private void refreshInfo() {
        boolean show = pageInfo && !pages.isEmpty() && menu.getVisibility() != VISIBLE;
        infoView.setVisibility(show ? VISIBLE : GONE);
        if (!show) return;
        String time = new SimpleDateFormat("HH:mm", Locale.US).format(new Date());
        String battery = "";
        try {
            Intent b = getContext().registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
            if (b != null) {
                int level = b.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
                int scale = b.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
                if (level >= 0 && scale > 0) battery = "  " + Math.round(level * 100f / scale) + "%";
            }
        } catch (Exception ignored) {
        }
        infoView.setText(pageLabel() + " / " + pages.size() + "   " + time + battery);
    }

    private final Runnable clockTick = new Runnable() {
        @Override
        public void run() {
            if (closed) return;
            refreshInfo();
            ui.postDelayed(this, 30_000);
        }
    };

    private void refreshMenu() {
        titleView.setText(title);
        boolean hasChapters = chapters.size() > 1;
        prevChapterButton.setVisibility(hasChapters ? VISIBLE : GONE);
        nextChapterButton.setVisibility(hasChapters ? VISIBLE : GONE);
        seekBar.setLayoutDirection(rtl && !scrollMode ? LAYOUT_DIRECTION_RTL : LAYOUT_DIRECTION_LTR);
        thumbs.setVisibility(pages.isEmpty() ? GONE : VISIBLE);
        refreshChips();
        refreshPageLabel();
    }

    private static final int[] SPREAD_GLYPHS = {ReaderGlyph.AUTO_DOUBLE, ReaderGlyph.DOUBLE, ReaderGlyph.SINGLE};
    private static final String[] SPREAD_SHORT = {"横屏双页", "总是双页", "单页"};
    private static final int[] SCALE_GLYPHS = {ReaderGlyph.FIT_SCREEN, ReaderGlyph.FIT_WIDTH, ReaderGlyph.FIT_HEIGHT, ReaderGlyph.ORIGINAL};
    private static final int[] ORIENT_GLYPHS = {ReaderGlyph.ORIENT_FREE, ReaderGlyph.ORIENT_LAND, ReaderGlyph.ORIENT_PORT};

    private TextView flashView;

    /** 快捷栏的一个按钮：小图 + 现在的状态；on 时用强调色 */
    private void addQuick(int glyph, String label, boolean on, View.OnClickListener click) {
        Context c = getContext();
        LinearLayout item = new LinearLayout(c);
        item.setOrientation(LinearLayout.VERTICAL);
        item.setGravity(Gravity.CENTER_HORIZONTAL);
        item.setPadding(Ui.dp(c, 8), Ui.dp(c, 7), Ui.dp(c, 8), Ui.dp(c, 5));
        item.setMinimumWidth(Ui.dp(c, 70));
        item.setBackground(Ui.round(on ? 0x2E4CC2FF : 0x14FFFFFF, Ui.dp(c, 14)));
        ReaderGlyph icon = new ReaderGlyph(c, glyph);
        icon.setActivated(on);
        item.addView(icon, new LinearLayout.LayoutParams(Ui.dp(c, 44), Ui.dp(c, 26)));
        TextView text = Ui.text(c, label, 11, on ? Ui.ACCENT : Ui.TEXT_2, on);
        text.setSingleLine(true);
        LinearLayout.LayoutParams textLp = Ui.wrap();
        textLp.topMargin = Ui.dp(c, 3);
        item.addView(text, textLp);
        item.setOnClickListener(click);
        item.setContentDescription(label);
        LinearLayout.LayoutParams lp = Ui.wrap();
        lp.setMargins(Ui.dp(c, 3), 0, Ui.dp(c, 3), 0);
        chips.addView(item, lp);
    }

    /** 屏幕中间短暂提示一下切成了什么 */
    private void flash(String text) {
        Context c = getContext();
        if (flashView == null) {
            flashView = Ui.text(c, "", 17, Color.WHITE, true);
            flashView.setPadding(Ui.dp(c, 22), Ui.dp(c, 10), Ui.dp(c, 22), Ui.dp(c, 10));
            flashView.setBackground(Ui.round(0xD91A1A1E, Ui.dp(c, 22)));
            addView(flashView, Ui.frame(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));
        }
        TextView view = flashView;
        view.bringToFront();
        view.setText(text);
        view.animate().cancel();
        view.setVisibility(VISIBLE);
        view.setAlpha(1f);
        view.animate().alpha(0f).setStartDelay(900).setDuration(250).withEndAction(() -> view.setVisibility(GONE)).start();
    }

    /** 菜单底部的快捷栏：常用的一点就切，屏幕中间提示切成了什么；全部选项在设置里 */
    private void refreshChips() {
        chips.removeAllViews();
        addQuick(scrollMode ? ReaderGlyph.STRIP : ReaderGlyph.DOUBLE, scrollMode ? "条漫" : "翻页", false, v -> {
            setScrollMode(!scrollMode);
            flash(scrollMode ? "上下条漫" : "左右翻页");
        });
        if (!scrollMode) {
            addQuick(rtl ? ReaderGlyph.RTL : ReaderGlyph.LTR, rtl ? "从右往左" : "从左往右", false, v -> {
                rtl = !rtl;
                saveMode();
                rebuild();
                flash(rtl ? "从右往左" : "从左往右");
            });
            addQuick(SPREAD_GLYPHS[spreadMode], SPREAD_SHORT[spreadMode], spreadMode != 2, v -> {
                // 单页 → 横屏双页 → 总是双页 → 单页
                setSpread(spreadMode == 2 ? 0 : spreadMode == 0 ? 1 : 2);
                flash(SPREAD_SHORT[spreadMode]);
            });
            if (spreadOn() && hasPairs()) {
                addQuick(ReaderGlyph.DOUBLE, "移位一页", shift, v -> {
                    setShift(!shift);
                    flash(shift ? "这本移位一页" : "不移位");
                });
            }
            addQuick(SCALE_GLYPHS[scaleType], SCALE_NAMES[scaleType], false, v -> {
                scaleType = (scaleType + 1) % SCALE_NAMES.length;
                prefs.edit().putInt("scale", scaleType).apply();
                rebuild();
                flash(SCALE_NAMES[scaleType]);
            });
        }
        addQuick(ReaderGlyph.CROP, "裁白边", crop, v -> {
            crop = !crop;
            prefs.edit().putBoolean("crop", crop).apply();
            stripBitmaps.evictAll();
            rebuild();
            flash(crop ? "裁掉白边" : "不裁白边");
        });
        addQuick(ORIENT_GLYPHS[orient], ORIENT_NAMES[orient], orient != 0, v -> {
            orient = (orient + 1) % 3;
            prefs.edit().putInt("orient", orient).apply();
            applyLook();
            refreshChips();
            flash(ORIENT_NAMES[orient]);
        });
        int marks = bookmarks.headSet(pages.size() + 1).size();
        addQuick(ReaderGlyph.BOOKMARK, marks > 0 ? "书签 " + marks : "书签", false, v -> showBookmarkList());
        addQuick(ReaderGlyph.SUN, "亮度色彩", brightnessOn || dim > 0 || warm > 0 || gray, v -> showSettings(TAB_COLOR));
        addQuick(autoRunning ? ReaderGlyph.STOP : ReaderGlyph.PLAY, autoRunning ? "停止" : (scrollMode ? "自动滚动" : "自动翻页"), autoRunning, v -> {
            if (autoRunning) stopAuto();
            else startAuto();
        });
        addQuick(ReaderGlyph.SLIDERS, "设置", false, v -> showSettings());
    }

    private void setShift(boolean on) {
        shift = on;
        prefs.edit().putBoolean("shift@" + comicId, on).apply();
        rebuild();
    }

    private void showMenu() {
        refreshMenu();
        // 别的设备可能加了
        if (!pages.isEmpty()) loadBookmarks();
        menu.setVisibility(VISIBLE);
        menu.setAlpha(0f);
        menu.animate().alpha(1f).setDuration(120).start();
        infoView.setVisibility(GONE);
        thumbAdapter.notifyDataSetChanged();
        thumbs.post(() -> thumbLayout.scrollToPositionWithOffset(page - 1,
                Math.max(0, thumbs.getWidth() / 2 - Ui.dp(getContext(), 36))));
    }

    private void hideMenu() {
        menu.setVisibility(GONE);
        refreshInfo();
    }

    private void setScrollMode(boolean on) {
        scrollMode = on;
        saveMode();
        rebuild();
    }

    private void showChapters() {
        if (chapters.isEmpty()) {
            host.toast("这本漫画没有分章节");
            return;
        }
        List<Ui.Option> options = new ArrayList<>();
        int current = chapterIndex();
        for (int i = 0; i < chapters.size(); i++) {
            int start = chapters.get(i);
            int end = i + 1 < chapters.size() ? chapters.get(i + 1) - 1 : pages.size();
            String name = chapterTitles.get(i);
            options.add(new Ui.Option(name.isEmpty() ? "第 " + (i + 1) + " 章" : name,
                    "第 " + start + (end > start ? "-" + end : "") + " 页", i == current, () -> jump(start)));
        }
        if (sheet != null) removeView(sheet);
        sheet = Ui.sheet(this, "章节", options, () -> sheet = null);
    }

    // ---------------------------------------------------------------- 缩略图条

    private static final class ThumbHolder extends RecyclerView.ViewHolder {
        final ImageView image;
        final TextView number;
        final View mark;
        String url = "";

        ThumbHolder(FrameLayout root, ImageView image, TextView number, View mark) {
            super(root);
            this.mark = mark;
            this.image = image;
            this.number = number;
        }
    }

    private final class ThumbAdapter extends RecyclerView.Adapter<ThumbHolder> {
        @NonNull
        @Override
        public ThumbHolder onCreateViewHolder(@NonNull ViewGroup parent, int viewType) {
            Context c = parent.getContext();
            FrameLayout root = new FrameLayout(c);
            RecyclerView.LayoutParams lp = new RecyclerView.LayoutParams(Ui.dp(c, 72), ViewGroup.LayoutParams.MATCH_PARENT);
            lp.setMargins(Ui.dp(c, 3), 0, Ui.dp(c, 3), 0);
            root.setLayoutParams(lp);
            int border = Ui.dp(c, 2);
            root.setPadding(border, border, border, border);
            ImageView image = new ImageView(c);
            image.setScaleType(ImageView.ScaleType.CENTER_CROP);
            image.setBackgroundColor(0xFF2A2A2C);
            root.addView(image, match());
            TextView number = Ui.text(c, "", 11, Color.WHITE, true);
            number.setPadding(Ui.dp(c, 5), Ui.dp(c, 1), Ui.dp(c, 5), Ui.dp(c, 1));
            number.setBackground(Ui.round(0xB3000000, Ui.dp(c, 6)));
            FrameLayout.LayoutParams nlp = Ui.frame(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL);
            nlp.bottomMargin = Ui.dp(c, 4);
            root.addView(number, nlp);
            ImageView mark = new ImageView(c);
            mark.setImageResource(R.drawable.vp_bookmark_on);
            FrameLayout.LayoutParams mlp = Ui.frame(Ui.dp(c, 22), Ui.dp(c, 22), Gravity.TOP | Gravity.END);
            root.addView(mark, mlp);
            return new ThumbHolder(root, image, number, mark);
        }

        @Override
        public void onBindViewHolder(@NonNull ThumbHolder holder, int position) {
            Context c = holder.itemView.getContext();
            int number = position + 1;
            boolean current = number == page || (pager != null && pager.getCurrentItem() < spreads.size()
                    && contains(spreads.get(pager.getCurrentItem()), number));
            holder.itemView.setBackground(Ui.round(current ? Ui.ACCENT : 0x00000000, Ui.dp(c, 6)));
            holder.number.setText(String.valueOf(number));
            holder.mark.setVisibility(bookmarks.contains(number) ? VISIBLE : GONE);
            holder.itemView.setOnClickListener(v -> jump(number));
            String url = thumbUrl(pages.get(position));
            holder.url = url;
            Bitmap hit = thumbBitmaps.get(url);
            holder.image.setImageBitmap(hit);
            if (hit != null) return;
            cache.fetch(url, file -> {
                if (file == null || !url.equals(holder.url)) return;
                work.execute(() -> {
                    Bitmap bitmap = decodeLimited(file, 240);
                    ui.post(() -> {
                        if (bitmap == null || closed) return;
                        thumbBitmaps.put(url, bitmap);
                        if (url.equals(holder.url)) holder.image.setImageBitmap(bitmap);
                    });
                });
            });
        }

        @Override
        public void onViewRecycled(@NonNull ThumbHolder holder) {
            holder.url = "";
            holder.image.setImageBitmap(null);
        }

        @Override
        public int getItemCount() {
            return pages.size();
        }
    }

    private static boolean contains(int[] values, int value) {
        for (int v : values) if (v == value) return true;
        return false;
    }

    /** 电脑端的页面图接口带 thumb=1 时给小图 */
    private static String thumbUrl(String url) {
        return url + (url.contains("?") ? "&" : "?") + "thumb=1";
    }

    // ---------------------------------------------------------------- 点按区域示意

    private void showZones(long millis) {
        if (closed) return;
        if (zoneHint != null) removeView(zoneHint);
        zoneHint = new TapZoneView(getContext());
        addView(zoneHint, indexOfChild(menu), match());
        TapZoneView shown = zoneHint;
        shown.setAlpha(0f);
        shown.animate().alpha(1f).setDuration(150).start();
        ui.postDelayed(() -> shown.animate().alpha(0f).setDuration(250).withEndAction(() -> {
            removeView(shown);
            if (zoneHint == shown) zoneHint = null;
        }).start(), millis);
    }

    /** 按 zoneAt 画出各个区域：蓝色上一页、绿色下一页、灰色菜单 */
    private final class TapZoneView extends View {
        private final Paint fill = new Paint();
        private final Paint label = new Paint(Paint.ANTI_ALIAS_FLAG);

        TapZoneView(Context c) {
            super(c);
            label.setColor(Color.WHITE);
            label.setTextSize(Ui.dp(c, 20));
            label.setTextAlign(Paint.Align.CENTER);
            label.setFakeBoldText(true);
            label.setShadowLayer(Ui.dp(c, 3), 0, 0, Color.BLACK);
        }

        @Override
        protected void onDraw(@NonNull Canvas canvas) {
            int n = 30;
            float cw = getWidth() / (float) n;
            float ch = getHeight() / (float) n;
            float[][] sums = new float[3][3]; // x 合计、y 合计、个数
            for (int i = 0; i < n; i++) {
                for (int j = 0; j < n; j++) {
                    int z = zoneAt((i + 0.5f) / n, (j + 0.5f) / n);
                    fill.setColor(z < 0 ? 0x804CC2FF : z > 0 ? 0x8045D483 : 0x40FFFFFF);
                    canvas.drawRect(i * cw, j * ch, (i + 1) * cw, (j + 1) * ch, fill);
                    float[] s = sums[z + 1];
                    s[0] += (i + 0.5f) * cw;
                    s[1] += (j + 0.5f) * ch;
                    s[2] += 1;
                }
            }
            String[] names = {"上一页", "菜单", "下一页"};
            for (int k = 0; k < 3; k++) {
                if (sums[k][2] == 0) continue;
                canvas.drawText(names[k], sums[k][0] / sums[k][2], sums[k][1] / sums[k][2], label);
            }
        }
    }

    // ================================================================ 按键 / 返回 / 保存

    /** 音量键（可关）、键盘方向键 / 空格 / 翻页键（MainActivity 转过来）；返回 true 表示用掉了 */
    boolean onKey(KeyEvent event) {
        if (settings != null && settings.isOpen()) return false;
        int key = event.getKeyCode();
        int dir;
        switch (key) {
            case KeyEvent.KEYCODE_VOLUME_DOWN:
                if (!volumeKeys) return false;
                dir = 1;
                break;
            case KeyEvent.KEYCODE_VOLUME_UP:
                if (!volumeKeys) return false;
                dir = -1;
                break;
            case KeyEvent.KEYCODE_DPAD_RIGHT:
                dir = rtl && !scrollMode ? -1 : 1;
                break;
            case KeyEvent.KEYCODE_DPAD_LEFT:
                dir = rtl && !scrollMode ? 1 : -1;
                break;
            case KeyEvent.KEYCODE_DPAD_DOWN:
            case KeyEvent.KEYCODE_PAGE_DOWN:
            case KeyEvent.KEYCODE_SPACE:
                dir = event.isShiftPressed() ? -1 : 1;
                break;
            case KeyEvent.KEYCODE_DPAD_UP:
            case KeyEvent.KEYCODE_PAGE_UP:
                dir = -1;
                break;
            case KeyEvent.KEYCODE_MENU:
                if (event.getAction() == KeyEvent.ACTION_UP) {
                    if (menu.getVisibility() == VISIBLE) hideMenu();
                    else showMenu();
                }
                return true;
            default:
                return false;
        }
        if (event.getAction() == KeyEvent.ACTION_DOWN && (event.getRepeatCount() == 0 || key != KeyEvent.KEYCODE_VOLUME_DOWN && key != KeyEvent.KEYCODE_VOLUME_UP)) {
            stopAuto();
            turn(dir);
        }
        return true;
    }

    boolean onBack() {
        if (settings != null && settings.isOpen()) {
            settings.close();
            return true;
        }
        if (sheet != null) {
            removeView(sheet);
            sheet = null;
            return true;
        }
        if (autoRunning) {
            stopAuto();
            return true;
        }
        if (menu.getVisibility() == VISIBLE && !pages.isEmpty()) {
            hideMenu();
            return true;
        }
        if (zoom != null && zoom.scale() > 1f) {
            zoom.reset();
            return true;
        }
        close();
        return true;
    }

    private final Runnable saveSoon = this::save;

    /** 开着没关，期间在别的设备上读到了后面：回来时跟过去。只往后跟，免得刚才没存上时又退回去 */
    void onHostResume() {
        if (closed || pages.isEmpty() || page != savedPage) return;
        int from = page;
        new Thread(() -> {
            try {
                JSONObject detail = Http.object(host, preview
                        ? "/v1/recommendation/detail?recommendation_id=" + Http.encode(comicId)
                        : "/v1/comic/detail?comic_id=" + Http.encode(comicId));
                if ("read".equals(detail.optString("reading_status"))) return;
                int latest = detail.optInt("current_page");
                ui.post(() -> {
                    int target = Math.min(latest, pages.size());
                    if (closed || page != from || page != savedPage || target <= page) return;
                    savedPage = target;
                    jump(target);
                    flash("已跳到别的设备读到的第 " + target + " 页");
                });
            } catch (Exception ignored) {
                // 连不上就留在原处
            }
        }, "ulw-reader-resume").start();
    }

    private void save() {
        if (pages.isEmpty() || page == savedPage) return;
        savedPage = page;
        JSONObject body = new JSONObject();
        try {
            body.put(preview ? "recommendation_id" : "comic_id", comicId);
            body.put("current_page", page);
        } catch (Exception ignored) {
        }
        Http.send(host, "PUT", preview ? "/v1/recommendation/progress" : "/v1/comic/progress", body);
    }

    /** 亮度交还系统（方向由 closeOverlay 恢复） */
    private void resetWindow() {
        Window w = host.activity().getWindow();
        WindowManager.LayoutParams a = w.getAttributes();
        a.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE;
        w.setAttributes(a);
    }

    void close() {
        if (closed) return;
        ui.removeCallbacks(saveSoon);
        save();
        closed = true;
        stopAnimated();
        autoRunning = false;
        resetWindow();
        long seconds = (SystemClock.elapsedRealtime() - openedAt) / 1000;
        if (seconds >= 3 && !preview && !pages.isEmpty()) {
            JSONObject body = new JSONObject();
            try {
                body.put("comic_id", comicId);
                body.put("read_seconds", seconds);
            } catch (Exception ignored) {
            }
            Http.send(host, "POST", "/v1/comic/activity", body);
        }
        JSONObject out = new JSONObject();
        try {
            out.put("id", comicId);
            out.put("page", page);
            out.put("preview", preview);
        } catch (Exception ignored) {
        }
        host.emit("native.readerClosed", out);
        ui.removeCallbacksAndMessages(null);
        work.shutdownNow();
        cache.shutdown();
        stripBitmaps.evictAll();
        thumbBitmaps.evictAll();
        host.closeOverlay(this);
    }
}
