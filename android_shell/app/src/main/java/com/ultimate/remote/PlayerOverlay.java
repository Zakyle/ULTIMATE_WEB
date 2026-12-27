package com.ultimate.remote;

import android.annotation.SuppressLint;
import android.content.ContentValues;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.content.SharedPreferences;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.drawable.GradientDrawable;
import android.media.AudioManager;
import android.net.ConnectivityManager;
import android.net.Network;
import android.net.Uri;
import android.os.BatteryManager;
import android.os.Build;
import android.os.Environment;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.provider.MediaStore;
import android.util.Base64;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.Iterator;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.TimeUnit;

import okhttp3.Request;
import okhttp3.Response;

/**
 * 原生播放器：界面照着网页播放器（VideoPlayer.vue 全屏时的样子）画，Media3 / mpv 两个内核共用这一套界面。
 * 网页的播放器一开始播放就把视频交过来（player.open），这边每秒把进度报回去（player.time）；
 * 续播、存进度、片头片尾、定时关闭、连播都还是网页在管，这里改了设置用 player.set 告诉网页记下来。
 */
@SuppressLint("ViewConstructor")
final class PlayerOverlay extends FrameLayout implements Kernel.Listener {
    static final double[] RATES = {0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4};
    static final double[] PRESS_RATES = {1.5, 2, 3, 4};
    static final String[][] ASPECTS = {{"fit", "适应"}, {"fill", "填充"}, {"stretch", "拉伸"}, {"16:9", "16:9"},
            {"4:3", "4:3"}, {"21:9", "21:9"}, {"1:1", "1:1"}};
    private static final long IDLE_MS = 2600;
    private static final long FLASH_MS = 1000;
    // 手势参数和网页 useTouchGestures.js 一样
    private static final int MOVE_THRESHOLD_DP = 10;
    private static final long PRESS_DELAY = 450;
    private static final long DOUBLE_TAP_MS = 260;
    private static final double SEEK_SPAN_SECONDS = 360;
    private static final int PRESS_STEP_DP = 44;

    final NativeHost host;
    final SharedPreferences prefs;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final File fontsDir;
    private final File assDir;

    Kernel kernel;
    private boolean autoSwitched;
    private boolean triedFallback;
    JSONObject info = new JSONObject();
    private String url = "";
    boolean closed;

    // ---- 和网页同步的设置
    double rate = 1;
    String aspect = "fit";
    int rotation;
    boolean mirror;
    String playMode = "next";
    JSONObject skip = new JSONObject();
    int seekStep = 10;
    double pressRate = 2;
    boolean hoverPreview = true;
    boolean showInfo = true;
    boolean gesturesOn = true;
    JSONObject subPrefs = new JSONObject();
    Object sleepMode = "off";
    long sleepEndsAt;

    // ---- A-B 循环（只在这一集里有效，换集清掉）
    double abA = -1;
    double abB = -1;
    /** 循环几遍，0 = 一直循环 */
    int abTimes;
    int abDone;
    /** 每次回到 A 之前停顿多少毫秒（跟练时留口气） */
    int abPauseMs;
    private boolean abWaiting;
    private TextView abBtn;

    // ---- 网页给的字幕
    JSONArray subList = new JSONArray();
    String activeSub = "";
    String subLoading = "";
    double subOffset;
    private double[] cueStart = new double[0];
    private double[] cueEnd = new double[0];
    private String[] cueText = new String[0];
    private int assKey;
    private File assFile;
    boolean assWanted;

    // ---- 进度上报
    private long lastTickAt;
    private double watched;
    private long lastEmitAt;
    private long clockAt;

    // ---- 界面
    private final FrameLayout videoHost;
    private final VpSubtitles subtitles;
    private final Vp.Spinner spinner;
    private final FrameLayout bigPlay;
    private final TextView feedback;
    private final LinearLayout hud;
    private final View shadeTop;
    private final View shadeBottom;
    private final LinearLayout top;
    private final LinearLayout bottom;
    private final TextView clock;
    private final TextView netSpeed;
    private final TextView statusTitle;
    private final Battery battery;
    private final Vp.Btn pipBtn;
    private final Vp.Btn speedBtn;
    private final LinearLayout chips;
    private final Vp.Btn audioBtn;
    private final Vp.Btn subBtn;
    private final Vp.Btn modeBtn;
    private final Vp.Btn moreBtn;
    private final TextView timeView;
    private final TextView durationView;
    final VpProgress progress;
    private final Vp.Btn prevBtn;
    private final Vp.Btn backStepBtn;
    private final Vp.Btn playBtn;
    private final Vp.Btn fwdStepBtn;
    private final Vp.Btn nextBtn;
    private final TextView qualityBtn;
    // 窗口里只有这一行：播放、时间、进度条、全屏
    private final LinearLayout meta;
    private final LinearLayout main;
    private final Vp.Btn inlinePlay;
    private final Vp.Btn inlineFull;
    private final Vp.Btn playlistBtn;
    private final Vp.Btn lockFloat;
    private final FrameLayout panelWrap;
    final PlayerPanel panel;

    private boolean idle;
    private boolean locked;
    private boolean scrubbing;
    private boolean pip;
    /** 放在详情页的窗口里：只留播放 / 暂停、进度条和全屏 */
    private boolean inline;
    private boolean loading = true;
    private int padSide;
    private int padTop;
    private int padBottom;
    private long rxLast = -1;
    private long rxAt;

    PlayerOverlay(NativeHost host) {
        super(host.activity());
        this.host = host;
        Context c = getContext();
        prefs = c.getSharedPreferences("native_player", Context.MODE_PRIVATE);
        fontsDir = new File(c.getCacheDir(), "player_fonts");
        assDir = new File(c.getCacheDir(), "player_ass");
        //noinspection ResultOfMethodCallIgnored
        fontsDir.mkdirs();
        //noinspection ResultOfMethodCallIgnored
        assDir.mkdirs();
        setBackgroundColor(Color.BLACK);
        setClickable(true);
        setFocusable(true);
        setClipChildren(false);
        padSide = Vp.dp(c, 22);
        padTop = Vp.dp(c, 6);
        padBottom = Vp.dp(c, 14);

        videoHost = new FrameLayout(c);
        addView(videoHost, match());

        subtitles = new VpSubtitles(c);
        addView(subtitles, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM));

        spinner = new Vp.Spinner(c);
        addView(spinner, new FrameLayout.LayoutParams(Vp.dp(c, 46), Vp.dp(c, 46), Gravity.CENTER));

        // .vp-big-play：72dp 圆，半透明黑底，细白边
        bigPlay = new FrameLayout(c);
        bigPlay.setBackground(Vp.rect(0x80000000, Vp.dp(c, 36), Vp.dp(c, 1), 0x4DFFFFFF));
        ImageView bigIcon = Vp.icon(c, R.drawable.vp_play, 32);
        bigIcon.setTranslationX(Vp.dp(c, 2));
        bigPlay.addView(bigIcon, new FrameLayout.LayoutParams(Vp.dp(c, 32), Vp.dp(c, 32), Gravity.CENTER));
        bigPlay.setOnClickListener(v -> togglePlay());
        addView(bigPlay, new FrameLayout.LayoutParams(Vp.dp(c, 72), Vp.dp(c, 72), Gravity.CENTER));

        // .vp-feedback：顶部正中，20 号粗字带阴影
        feedback = Vp.shadowed(Vp.bold(Vp.text(c, "", 20, Vp.WHITE)));
        feedback.setVisibility(GONE);
        FrameLayout.LayoutParams fbLp = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT,
                ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP | Gravity.CENTER_HORIZONTAL);
        fbLp.topMargin = Vp.dp(c, 46);
        addView(feedback, fbLp);

        hud = new LinearLayout(c);
        hud.setVisibility(GONE);
        addView(hud, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.CENTER));

        // ---- 上下渐变
        shadeTop = new View(c);
        shadeTop.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{0x99000000, 0x00000000}));
        addView(shadeTop, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Vp.dp(c, 110), Gravity.TOP));
        shadeBottom = new View(c);
        shadeBottom.setBackground(new GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP, new int[]{0xC7000000, 0x00000000}));
        addView(shadeBottom, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, Vp.dp(c, 190), Gravity.BOTTOM));

        // ---- 顶部：状态栏（时间 / 标题 / 电量）+ 工具按钮
        top = new LinearLayout(c);
        top.setOrientation(LinearLayout.VERTICAL);
        top.setClickable(true);
        LinearLayout status = new LinearLayout(c);
        status.setOrientation(LinearLayout.HORIZONTAL);
        status.setGravity(Gravity.CENTER_VERTICAL);
        status.setPadding(Vp.dp(c, 4), Vp.dp(c, 8), Vp.dp(c, 4), Vp.dp(c, 2));
        LinearLayout clockBox = new LinearLayout(c);
        clockBox.setGravity(Gravity.CENTER_VERTICAL);
        clock = Vp.text(c, "", 13, Vp.WHITE);
        clockBox.addView(clock);
        netSpeed = Vp.text(c, "", 13, 0xD9FFFFFF);
        netSpeed.setPadding(Vp.dp(c, 12), 0, 0, 0);
        clockBox.addView(netSpeed);
        status.addView(clockBox, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        statusTitle = Vp.text(c, "", 14, Vp.WHITE);
        statusTitle.setGravity(Gravity.CENTER);
        statusTitle.setPadding(Vp.dp(c, 12), 0, Vp.dp(c, 12), 0);
        statusTitle.setMaxWidth(Math.round(c.getResources().getDisplayMetrics().widthPixels * 0.5f));
        status.addView(statusTitle, new LinearLayout.LayoutParams(ViewGroup.LayoutParams.WRAP_CONTENT, ViewGroup.LayoutParams.WRAP_CONTENT));
        battery = new Battery(c);
        LinearLayout batteryBox = new LinearLayout(c);
        batteryBox.setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
        batteryBox.addView(battery);
        status.addView(batteryBox, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        top.addView(status);

        LinearLayout toolbar = new LinearLayout(c);
        toolbar.setOrientation(LinearLayout.HORIZONTAL);
        toolbar.setGravity(Gravity.CENTER_VERTICAL);
        toolbar.setPadding(0, Vp.dp(c, 4), 0, 0);
        LinearLayout tl = group(c);
        tl.addView(btn(R.drawable.vp_close, v -> leave()));
        tl.addView(btn(R.drawable.vp_aspect, v -> cycleAspect()));
        tl.addView(btn(R.drawable.vp_rotate, v -> rotateScreen()));
        toolbar.addView(tl, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        LinearLayout tr = group(c);
        pipBtn = btn(R.drawable.vp_pip, v -> host.enterPip());
        tr.addView(pipBtn);
        tr.addView(btn(R.drawable.vp_camera, v -> captureFrame()));
        speedBtn = btn(R.drawable.vp_speed, v -> openPanel("speed", false));
        tr.addView(speedBtn);
        toolbar.addView(tr);
        top.addView(toolbar);
        addView(top, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.TOP));

        // ---- 底部控制区
        bottom = new LinearLayout(c);
        bottom.setOrientation(LinearLayout.VERTICAL);
        bottom.setClickable(true);
        bottom.setClipChildren(false);
        bottom.setClipToPadding(false);
        // 缩略图画在控制区外面；默认半透明时会先合成一层再按控制区裁掉，淡入时缩略图就缺一截
        bottom.forceHasOverlappingRendering(false);

        meta = new LinearLayout(c);
        meta.setOrientation(LinearLayout.HORIZONTAL);
        meta.setGravity(Gravity.CENTER_VERTICAL);
        chips = new LinearLayout(c);
        chips.setOrientation(LinearLayout.HORIZONTAL);
        chips.setPadding(Vp.dp(c, 4), 0, 0, 0);
        meta.addView(chips, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        LinearLayout mr = group(c);
        audioBtn = btn(R.drawable.vp_music, v -> openPanel("audio", false));
        subBtn = btn(R.drawable.vp_subtitle, v -> openPanel("subtitle", false));
        modeBtn = btn(R.drawable.vp_order, v -> openPanel("mode", false));
        moreBtn = btn(R.drawable.vp_more, v -> openPanel("more", false));
        mr.addView(audioBtn);
        mr.addView(subBtn);
        mr.addView(modeBtn);
        mr.addView(moreBtn);
        meta.addView(mr);
        bottom.addView(meta);

        LinearLayout progressRow = new LinearLayout(c);
        progressRow.setOrientation(LinearLayout.HORIZONTAL);
        progressRow.setGravity(Gravity.CENTER_VERTICAL);
        progressRow.setPadding(Vp.dp(c, 4), Vp.dp(c, 2), Vp.dp(c, 4), Vp.dp(c, 2));
        progressRow.setClipChildren(false);
        inlinePlay = btn(R.drawable.vp_pause, v -> togglePlay());
        inlinePlay.setVisibility(GONE);
        progressRow.addView(inlinePlay);
        timeView = Vp.text(c, "0:00", 13, Vp.TEXT_92);
        timeView.setMinWidth(Vp.dp(c, 42));
        progressRow.addView(timeView);
        progress = new VpProgress(c, host.pin(), new VpProgress.Listener() {
            @Override
            public void onScrubStart() {
                scrubbing = true;
                wake();
            }

            @Override
            public void onScrub(double time, boolean moved) {
                timeView.setText(Ui.time(time));
                if (moved) follow(time, Math.max(1, progress.fingerTolerance()));
            }

            @Override
            public void onScrubEnd(double time, boolean cancelled) {
                scrubbing = false;
                endFollow(cancelled ? -1 : time);
                wake();
            }
        });
        LinearLayout.LayoutParams pLp = new LinearLayout.LayoutParams(0, Vp.dp(c, 22), 1f);
        pLp.setMargins(Vp.dp(c, 6), 0, Vp.dp(c, 6), 0);
        progressRow.addView(progress, pLp);
        durationView = Vp.text(c, "0:00", 13, Vp.TEXT_92);
        durationView.setMinWidth(Vp.dp(c, 42));
        durationView.setGravity(Gravity.END);
        progressRow.addView(durationView);
        inlineFull = btn(R.drawable.vp_fullscreen, v -> host.playerWindow().setFull(true));
        inlineFull.setVisibility(GONE);
        inlineFull.setContentDescription("全屏");
        progressRow.addView(inlineFull);
        bottom.addView(progressRow);

        main = new LinearLayout(c);
        main.setOrientation(LinearLayout.HORIZONTAL);
        main.setGravity(Gravity.CENTER_VERTICAL);
        main.setMinimumHeight(Vp.dp(c, 52));
        LinearLayout ml = group(c);
        ml.addView(btn(R.drawable.vp_lock, v -> toggleLock()));
        main.addView(ml, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        LinearLayout center = group(c);
        prevBtn = btn(R.drawable.vp_prev, v -> host.emit("player.prev", new JSONObject()));
        backStepBtn = btn(R.drawable.vp_back_10, v -> seekBy(-seekStep));
        playBtn = new Vp.Btn(c, R.drawable.vp_pause, 52, 32, v -> togglePlay());
        fwdStepBtn = btn(R.drawable.vp_fwd_10, v -> seekBy(seekStep));
        nextBtn = btn(R.drawable.vp_next, v -> host.emit("player.next", new JSONObject()));
        View[] transport = {prevBtn, backStepBtn, playBtn, fwdStepBtn, nextBtn};
        for (int i = 0; i < transport.length; i++) {
            LinearLayout.LayoutParams lp = (LinearLayout.LayoutParams) transport[i].getLayoutParams();
            if (i > 0) lp.leftMargin = Vp.dp(c, 14);
            center.addView(transport[i], lp);
        }
        main.addView(center);
        LinearLayout mEnd = group(c);
        mEnd.setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
        // A-B：按一次定 A，再按一次定 B 开始循环，第三次取消；长按打开 A-B 面板
        abBtn = Vp.textBtn(c, "A-B", v -> abQuick());
        abBtn.setOnLongClickListener(v -> {
            openPanel("abloop", false);
            return true;
        });
        mEnd.addView(abBtn);
        qualityBtn = Vp.textBtn(c, "画质", v -> openPanel("quality", false));
        mEnd.addView(qualityBtn);
        playlistBtn = btn(R.drawable.vp_playlist, v -> openPanel("playlist", false));
        mEnd.addView(playlistBtn);
        mEnd.addView(btn(R.drawable.vp_exit_fullscreen, v -> leave()));
        main.addView(mEnd, new LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f));
        bottom.addView(main);
        addView(bottom, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.WRAP_CONTENT, Gravity.BOTTOM));

        // ---- 锁定后只留一个解锁按钮（.vp-lock-float）
        lockFloat = new Vp.Btn(c, R.drawable.vp_unlock, 46, 24, v -> toggleLock());
        lockFloat.setBackground(Vp.rect(0x73000000, Vp.dp(c, 23)));
        lockFloat.setVisibility(GONE);
        addView(lockFloat, new FrameLayout.LayoutParams(Vp.dp(c, 46), Vp.dp(c, 46), Gravity.START | Gravity.CENTER_VERTICAL));

        // ---- 设置面板：右下角浮出，点空白处关闭
        panelWrap = new FrameLayout(c);
        panelWrap.setVisibility(GONE);
        panelWrap.setOnClickListener(v -> closePanel());
        addView(panelWrap, match());
        panel = new PlayerPanel(this);

        setOnApplyWindowInsetsListener((v, insets) -> {
            applyInsets(insets);
            return insets;
        });
        applyLayout();
        refreshChrome();
        setIdle(false);
        ui.post(tick);
    }

    private Vp.Btn btn(int res, View.OnClickListener click) {
        return new Vp.Btn(getContext(), res, 40, 24, click);
    }

    private static LinearLayout group(Context c) {
        LinearLayout g = new LinearLayout(c);
        g.setOrientation(LinearLayout.HORIZONTAL);
        g.setGravity(Gravity.CENTER_VERTICAL);
        return g;
    }

    private static FrameLayout.LayoutParams match() {
        return new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
    }

    // ================================================================ 安全区 / 版式

    @SuppressWarnings("deprecation")
    private void applyInsets(WindowInsets insets) {
        Context c = getContext();
        int left = 0;
        int right = 0;
        int topInset = 0;
        int bottomInset = 0;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            android.graphics.Insets cut = insets.getInsetsIgnoringVisibility(WindowInsets.Type.displayCutout());
            android.graphics.Insets bars = insets.getInsets(WindowInsets.Type.systemBars());
            left = Math.max(cut.left, bars.left);
            right = Math.max(cut.right, bars.right);
            topInset = Math.max(cut.top, bars.top);
            bottomInset = Math.max(cut.bottom, bars.bottom);
        } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P && insets.getDisplayCutout() != null) {
            left = insets.getDisplayCutout().getSafeInsetLeft();
            right = insets.getDisplayCutout().getSafeInsetRight();
            topInset = insets.getDisplayCutout().getSafeInsetTop();
        }
        // --vp-pad: max(22px, 安全区)
        padSide = Math.max(Vp.dp(c, 22), Math.max(left, right));
        padTop = Math.max(Vp.dp(c, 6), topInset);
        padBottom = Math.max(Vp.dp(c, 14), bottomInset);
        applyLayout();
    }

    private void applyLayout() {
        Context c = getContext();
        top.setPadding(padSide, padTop, padSide, 0);
        // 窗口不挨着屏幕边，不用让开系统栏
        if (inline && !pip) bottom.setPadding(Vp.dp(c, 6), 0, Vp.dp(c, 6), Vp.dp(c, 2));
        else bottom.setPadding(padSide, 0, padSide, padBottom);
        FrameLayout.LayoutParams lock = (FrameLayout.LayoutParams) lockFloat.getLayoutParams();
        lock.leftMargin = padSide;
        lockFloat.setLayoutParams(lock);
        FrameLayout.LayoutParams sub = (FrameLayout.LayoutParams) subtitles.getLayoutParams();
        int side = Math.round(getWidth() * 0.06f);
        if (sub.leftMargin != side) {
            sub.leftMargin = side;
            sub.rightMargin = side;
            subtitles.setLayoutParams(sub);
        }
        // 竖屏太窄（< 480）收起快进快退（双击两侧等效）
        boolean narrow = getWidth() > 0 && getWidth() < Vp.dp(c, 480);
        backStepBtn.setVisibility(narrow ? GONE : VISIBLE);
        fwdStepBtn.setVisibility(narrow ? GONE : VISIBLE);
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        post(() -> {
            applyLayout();
            subtitles.onHostSize();
            panel.relayout(panelWrap, padSide);
        });
    }

    // ================================================================ 网页发来的消息

    void handle(String type, JSONObject data) {
        if (closed) return;
        switch (type) {
            case "player.open":
                open(data);
                break;
            case "player.update":
                merge(data);
                syncFromInfo(false);
                syncSessionInfo();
                refreshChrome();
                panel.refresh();
                break;
            case "player.subtitles":
                setSubtitles(data);
                break;
            case "player.ass":
                setAss(data);
                break;
            case "player.seek":
                if (kernel != null) kernel.seek(data.optDouble("time", 0));
                break;
            case "player.play":
                playNow();
                break;
            case "player.pause":
                pauseNow();
                break;
            case "player.flash":
                flash(data.optString("text"));
                break;
            case "player.close":
                close(false);
                break;
            default:
                break;
        }
    }

    /** 刚换了电脑地址：这段时间里网页（新地址）再发来同一个视频的 open，接上正在放的，不从头开 */
    private long reattachUntil;

    /**
     * 同一台电脑换了地址（主地址、备用地址切换）：视频地址换成新地址，从现在的位置接着放，暂停着的还暂停。
     * 返回 true 表示换了。
     */
    boolean retarget(String from, String to) {
        if (closed || kernel == null || from == null || to == null || url == null || !url.startsWith(from)) return false;
        boolean wasPlaying = kernel.isPlaying() || reconnecting;
        double at = settledPosition();
        url = to + url.substring(from.length());
        for (String key : new String[]{"fallback", "artwork"}) {
            String value = info.optString(key);
            if (value.startsWith(from)) {
                try {
                    info.put(key, to + value.substring(from.length()));
                } catch (Exception ignored) {
                }
            }
        }
        endReconnect();
        lostAt = -1;
        reattachUntil = SystemClock.elapsedRealtime() + 60_000;
        setLoading(true);
        kernel.load(url, at);
        if (!wasPlaying) kernel.pause();
        return true;
    }

    /** 换地址后网页还没接上，用户就关掉了：停在几秒，没有这种情况是 -1 */
    double closedEarlyAt = -1;

    /** 正在放第几集：地址里带的（只有一集的没有） */
    String episodeInAddress() {
        if (url == null) return null;
        android.net.Uri uri = android.net.Uri.parse(url);
        return uri.isHierarchical() ? uri.getQueryParameter("episode") : null;
    }

    private void open(JSONObject data) {
        if (kernel != null && SystemClock.elapsedRealtime() < reattachUntil && url != null && url.equals(data.optString("url"))) {
            // 换地址后网页重新打开了同一个视频：接着放，只更新网页给的信息
            reattachUntil = 0;
            merge(data);
            syncFromInfo(false);
            syncSessionInfo();
            refreshChrome();
            panel.refresh();
            return;
        }
        reattachUntil = 0;
        info = new JSONObject();
        liveScrub = false;
        merge(data);
        syncFromInfo(true);
        double start = data.optDouble("start", 0);
        rate = data.optDouble("rate", 1);
        if (!(rate > 0)) rate = 1;
        url = data.optString("url");
        autoSwitched = false;
        triedFallback = false;
        rotation = 0;
        mirror = false;
        abA = -1;
        abB = -1;
        abDone = 0;
        abWaiting = false;
        clearSubtitleState();
        endReconnect();
        lostAt = -1;
        if (session == null) session = new PlaybackSession(host.activity(), host.pin(), sessionControls);
        syncSessionInfo();
        int w = info.optInt("width");
        int h = info.optInt("height");
        if (w > 0 && h > 0) orient(w, h);
        String wanted = "mpv".equals(prefs.getString("kernel", "auto")) ? "mpv" : "media3";
        if (kernel == null || !kernel.name().equals(wanted) || kernelAhead != aheadSeconds(wanted)) {
            useKernel(wanted, start);
        } else {
            setLoading(true);
            kernel.setTransform(0, false);
            kernel.load(url, start);
        }
        refreshChrome();
        wake();
    }

    private void merge(JSONObject data) {
        Iterator<String> keys = data.keys();
        while (keys.hasNext()) {
            String key = keys.next();
            if ("type".equals(key)) continue;
            try {
                info.put(key, data.get(key));
            } catch (Exception ignored) {
            }
        }
    }

    /** 网页给的设置读进来 */
    private void syncFromInfo(boolean all) {
        String accent = info.optString("accent").trim();
        if (!accent.isEmpty()) {
            String[] parts = accent.split("[\\s,]+");
            try {
                if (parts.length >= 3) {
                    Vp.accent = Color.rgb(Integer.parseInt(parts[0]), Integer.parseInt(parts[1]), Integer.parseInt(parts[2]));
                }
            } catch (Exception ignored) {
            }
        }
        if (info.has("playMode")) playMode = info.optString("playMode", "next");
        if (info.optJSONObject("skip") != null) skip = info.optJSONObject("skip");
        if (info.has("seekStep")) seekStep = Math.max(1, info.optInt("seekStep", 10));
        if (info.has("pressRate")) pressRate = info.optDouble("pressRate", 2);
        if (info.has("aspect")) aspect = info.optString("aspect", "fit");
        if (info.has("hoverPreview")) hoverPreview = info.optBoolean("hoverPreview", true);
        if (info.has("showInfo")) showInfo = info.optBoolean("showInfo", true);
        if (info.has("gestures")) gesturesOn = info.optBoolean("gestures", true);
        if (info.optJSONObject("subPrefs") != null && (all || subPrefs.length() == 0)) {
            subPrefs = info.optJSONObject("subPrefs");
            subtitles.setPrefs(subPrefs);
        }
        if (info.has("sleep")) {
            sleepMode = info.opt("sleep");
            if (!(sleepMode instanceof Number)) sleepEndsAt = 0;
            info.remove("sleep");
        }
        if (kernel != null) kernel.setAspect(aspect);
    }

    // ================================================================ 内核

    private int kernelAhead;

    /** 提前下多少秒：设置里选的；自动时局域网带宽够就多缓一些，移动数据只下 30 秒，看一半退出时少浪费 */
    private int aheadSeconds(String name) {
        int chosen = info.optInt("bufferAhead", 0);
        if (chosen > 0) return Math.max(20, chosen);
        if (Net.metered(getContext())) return 30;
        return "mpv".equals(name) ? 60 : 90;
    }

    private void useKernel(String name, double start) {
        // 正拖着时换内核：旧内核的拖动状态作废，松手照常跳过去
        liveScrub = false;
        endReconnect();
        if (kernel != null) {
            videoHost.removeAllViews();
            kernel.release();
        }
        Context c = getContext();
        kernelAhead = aheadSeconds(name);
        kernel = "mpv".equals(name) ? new MpvKernel(c, fontsDir, host.pin(), kernelAhead, this)
                : new Media3Kernel(c, host.pin(), kernelAhead, this);
        videoHost.addView(kernel.view(), match());
        if (hidden) kernel.setBackground(true);
        kernel.setAspect(aspect);
        kernel.setTransform(rotation, mirror);
        applyEnhance();
        setLoading(true);
        kernel.load(url, start);
        refreshChrome();
    }

    void switchKernel(String name, String message) {
        if (kernel == null) return;
        double at = settledPosition();
        useKernel(name, at > 1 ? at : info.optDouble("start", 0));
        if (message != null) flash(message);
    }

    @Override
    public void onReady() {
        if (reconnecting) {
            endReconnect();
            flash("已重新连上");
        }
        setLoading(false);
        if (kernel == null) return;
        kernel.setRate((float) rate);
        kernel.setSubtitleDelay(subOffset);
        applyAss();
        refreshChrome();
        wake();
    }

    @Override
    public void onStateChanged() {
        if (kernel == null) return;
        // 拖动时每跳一下都会缓冲，别一直闪转圈
        setLoading(reconnecting || (!liveScrub && kernel.isBuffering() && kernel.isPlaying()));
        refreshPlayState();
        if (liveScrub) return;
        syncSession();
        if (!kernel.isPlaying()) {
            setIdle(false);
            ui.removeCallbacks(goIdle);
            emitTime(true);
        } else {
            wake();
        }
    }

    @Override
    public void onEnded() {
        // 拖到片尾附近不算播完
        if (liveScrub) return;
        // B 点设在片尾时可能先播完：照样回到 A
        if (abActive() && kernel != null) {
            loopBack();
            if (abActive() || abWaiting) return;
        }
        emitTime(true);
        host.emit("player.ended", new JSONObject());
        setIdle(false);
    }

    // ---- 断网：停在原处重连，不换内核（换了也一样连不上，画质和字幕还会变）

    private static final long RECONNECT_LIMIT_MS = 120_000;
    private boolean reconnecting;
    /** 试了很久没连上，停下来等用户点播放 */
    private boolean offline;
    private long reconnectUntil;
    private int reconnectTries;
    private int reconnectRun;
    private double lostAt = -1;
    /** 电脑明明连得上，这个视频还是断 */
    private boolean serverSeen;
    private String lostMessage = "";
    private ConnectivityManager.NetworkCallback networkWatch;
    private final Runnable reconnectNow = this::reconnectNow;

    @Override
    public void onDisconnected(String message) {
        if (kernel == null || closed) return;
        double at = position();
        if (lostAt < 0 || Math.abs(at - lostAt) > 3) {
            reconnectTries = 0;
            serverSeen = false;
        }
        lostAt = at;
        lostMessage = message;
        if (!reconnecting) startReconnect();
        reconnectRun++;
        setLoading(true);
        onNetworkWait();
        syncSession();
        if (reconnectTries >= 2) probeServer();
        else scheduleReconnect();
    }

    @Override
    public void onNetworkWait() {
        flash("网络断了，正在重连…");
    }

    private void startReconnect() {
        reconnecting = true;
        offline = false;
        reconnectUntil = SystemClock.elapsedRealtime() + RECONNECT_LIMIT_MS;
        if (networkWatch != null) return;
        // Wi-Fi 一回来马上接，不用等下一次重试
        networkWatch = new ConnectivityManager.NetworkCallback() {
            @Override
            public void onAvailable(Network network) {
                ui.post(reconnectNow);
            }
        };
        try {
            ((ConnectivityManager) getContext().getSystemService(Context.CONNECTIVITY_SERVICE)).registerDefaultNetworkCallback(networkWatch);
        } catch (Exception e) {
            networkWatch = null;
        }
    }

    private void endReconnect() {
        reconnecting = false;
        offline = false;
        reconnectRun++;
        ui.removeCallbacks(reconnectNow);
        if (networkWatch == null) return;
        try {
            ((ConnectivityManager) getContext().getSystemService(Context.CONNECTIVITY_SERVICE)).unregisterNetworkCallback(networkWatch);
        } catch (Exception ignored) {
        }
        networkWatch = null;
    }

    private void scheduleReconnect() {
        if (SystemClock.elapsedRealtime() > reconnectUntil) {
            stopReconnect();
            flash("连不上电脑，点播放再试");
            return;
        }
        ui.removeCallbacks(reconnectNow);
        ui.postDelayed(reconnectNow, Math.min(8000, 1000L << Math.min(reconnectTries, 3)));
        reconnectTries++;
    }

    private void reconnectNow() {
        ui.removeCallbacks(reconnectNow);
        if (!reconnecting || kernel == null || closed) return;
        reconnectRun++;
        kernel.reconnect();
    }

    /** 不再自动重试，停在原处 */
    private void stopReconnect() {
        endReconnect();
        offline = true;
        setLoading(false);
        setIdle(false);
        syncSession();
    }

    /** 试了几次都不行：看看是电脑连不上（继续等），还是这个视频本身有问题（走换内核那条路） */
    private void probeServer() {
        int run = reconnectRun;
        String origin = host.origin();
        String pin = host.pin();
        new Thread(() -> {
            boolean alive = false;
            try (Response response = Http.client(pin).newBuilder().callTimeout(5, TimeUnit.SECONDS).build()
                    .newCall(new Request.Builder().url(origin + "/").head().build()).execute()) {
                alive = response.code() < 500;
            } catch (Exception ignored) {
            }
            boolean ok = alive;
            ui.post(() -> {
                if (closed || !reconnecting || run != reconnectRun) return;
                if (!ok) {
                    scheduleReconnect();
                } else if (!serverSeen) {
                    serverSeen = true;
                    reconnectNow();
                } else {
                    endReconnect();
                    onFailed(lostMessage, false);
                }
            });
        }, "ulw-probe").start();
    }

    // ---- 系统媒体控制（耳机按键、锁屏、通知栏）

    private PlaybackSession session;
    /** 应用不在屏幕上 */
    private boolean hidden;

    private final PlaybackSession.Controls sessionControls = new PlaybackSession.Controls() {
        @Override
        public void play() {
            playNow();
        }

        @Override
        public void pause() {
            pauseNow();
        }

        @Override
        public void next() {
            host.emit("player.next", new JSONObject());
        }

        @Override
        public void previous() {
            host.emit("player.prev", new JSONObject());
        }

        @Override
        public void seekTo(double seconds) {
            if (kernel == null) return;
            kernel.seek(seconds);
            wake();
        }

        @Override
        public void seekBy(int direction) {
            PlayerOverlay.this.seekBy(direction * seekStep);
        }
    };

    private void playNow() {
        if (kernel == null || reconnecting) return;
        if (offline) {
            reconnectTries = 0;
            startReconnect();
            setLoading(true);
            reconnectNow();
            syncSession();
        } else {
            kernel.play();
        }
    }

    private void pauseNow() {
        if (kernel == null) return;
        if (reconnecting) stopReconnect();
        kernel.pause();
    }

    private void syncSessionInfo() {
        if (session == null) return;
        session.setInfo(info.optString("title"), info.optString("artist"), info.optString("artwork"),
                info.optBoolean("hasPrev"), info.optBoolean("hasNext"));
    }

    private void syncSession() {
        if (session == null || kernel == null || liveScrub) return;
        // 重连、A-B 循环的停顿都算还在放，别让系统以为停了
        session.setState(reconnecting || abWaiting || kernel.isPlaying(), kernel.position(), duration(), rate,
                "mpv".equals(kernel.name()));
    }

    boolean backgroundEnabled() {
        return prefs.getBoolean("backgroundPlay", false);
    }

    void toggleBackground() {
        prefs.edit().putBoolean("backgroundPlay", !backgroundEnabled()).apply();
        panel.refresh();
    }

    @Override
    public void onFailed(String message, boolean unsupported) {
        if (kernel == null) return;
        String mode = prefs.getString("kernel", "auto");
        if ("media3".equals(kernel.name()) && !"media3".equals(mode) && !autoSwitched) {
            // 自动：系统播放器解不了的换 mpv
            autoSwitched = true;
            switchKernel("mpv", unsupported ? message + "，已换用 mpv 播放" : "播放出错，换用 mpv 再试");
            return;
        }
        String fallback = info.optString("fallback");
        if (!triedFallback && !fallback.isEmpty() && !fallback.equals(url)) {
            // 直放不行：让电脑实时换成 HLS 再用系统播放器放
            triedFallback = true;
            double at = settledPosition();
            url = fallback;
            useKernel("media3", at > 1 ? at : info.optDouble("start", 0));
            flash(message + "，改用电脑转封装播放");
            return;
        }
        setLoading(false);
        // 都放不了：交回网页播放
        JSONObject out = new JSONObject();
        try {
            out.put("message", message);
        } catch (Exception ignored) {
        }
        host.emit("player.error", out);
        host.toast(message + "，改用网页播放");
        close(false);
    }

    @Override
    public void onVideoSize(int width, int height) {
        orient(width, height);
        progress.setThumbs(info, hoverPreview, width / (float) Math.max(1, height));
    }

    @Override
    public void onTracksChanged() {
        panel.refresh();
    }

    /** 进了全屏：横版视频转横屏 */
    void orientForVideo() {
        float ratio = videoRatio();
        orient(Math.round(ratio * 1000), 1000);
    }

    private void orient(int width, int height) {
        if (inline) return;
        host.playerWindow().requestOrientation(width >= height ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                : ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED, false);
    }

    double duration() {
        if (kernel != null && kernel.duration() > 0) return kernel.duration();
        return 0;
    }

    double position() {
        return kernel != null ? kernel.position() : 0;
    }

    // ---- 拖动时主画面跟着走

    /** 主画面正跟着手指走；scrubOrigin 是拖动前的位置 */
    private boolean liveScrub;
    private double scrubOrigin;

    boolean followEnabled() {
        return prefs.getBoolean("liveScrub", true);
    }

    void toggleFollow() {
        boolean next = !followEnabled();
        prefs.edit().putBoolean("liveScrub", next).apply();
        panel.refresh();
    }

    /** 记进度用的位置：拖到一半还没松手，算拖动前的 */
    private double settledPosition() {
        return liveScrub ? scrubOrigin : position();
    }

    private void follow(double time, double tolerance) {
        // HLS 不跟：电脑实时转封装的每跳一下都要重新切一段，在线视频则会一直去请求网站
        // 移动数据默认也不跟（设置里能打开）：每跳一下都要重新下一段，拖几下就是几十 MB，看小预览图就行
        if (kernel == null || closed || !followEnabled() || url.contains(".m3u8")) return;
        if (!liveScrub && !info.optBoolean("meteredFollow") && Net.metered(getContext())) return;
        double dur = duration();
        if (dur <= 0) return;
        if (!liveScrub) {
            scrubOrigin = kernel.position();
            liveScrub = true;
        }
        kernel.scrubTo(Math.max(0, Math.min(time, dur - 0.5)), tolerance);
    }

    /** 松手：跳到 target；target < 0 是被打断，回到拖动前的位置 */
    private void endFollow(double target) {
        boolean live = liveScrub;
        liveScrub = false;
        if (kernel == null) return;
        if (live) kernel.endScrub(target >= 0 ? target : scrubOrigin);
        else if (target >= 0) kernel.seek(target);
    }

    // ================================================================ 操作（和网页的同名函数一样）

    void togglePlay() {
        if (kernel == null) return;
        if (reconnecting) reconnectNow();
        else if (kernel.isPlaying()) kernel.pause();
        else playNow();
        wake();
    }

    void seekBy(double delta) {
        if (kernel == null) return;
        double target = Math.max(0, kernel.position() + delta);
        if (duration() > 0) target = Math.min(target, duration() - 0.5);
        kernel.seek(target);
        flash((delta > 0 ? "快进 " : "快退 ") + Math.round(Math.abs(delta)) + " 秒");
        wake();
    }

    void setRate(double value) {
        rate = value;
        if (kernel != null) kernel.setRate((float) value);
        JSONObject out = new JSONObject();
        try {
            out.put("rate", value);
        } catch (Exception ignored) {
        }
        host.emit("player.rate", out);
        flash(rateLabel(value) + "x 倍速");
        refreshChrome();
        panel.refresh();
    }

    static String rateLabel(double r) {
        String s = String.format(Locale.US, "%.2f", r);
        return s.replaceAll("0+$", "").replaceAll("\\.$", "");
    }

    /** 改了设置：这边生效，再告诉网页记下来 */
    void setPref(String key, Object value) {
        JSONObject out = new JSONObject();
        try {
            out.put("key", key);
            out.put("value", value);
        } catch (Exception ignored) {
        }
        host.emit("player.set", out);
    }

    String aspectLabel() {
        for (String[] a : ASPECTS) if (a[0].equals(aspect)) return a[1];
        return "适应";
    }

    void setAspect(String value) {
        aspect = value;
        if (kernel != null) kernel.setAspect(value);
        setPref("aspect", value);
        flash("画面比例：" + aspectLabel());
        panel.refresh();
    }

    private void cycleAspect() {
        String[] order = {"fit", "fill", "stretch", "16:9", "4:3"};
        int index = -1;
        for (int i = 0; i < order.length; i++) if (order[i].equals(aspect)) index = i;
        setAspect(order[(index + 1) % order.length]);
        wake();
    }

    void rotatePicture(int step) {
        rotation = ((rotation + step) % 360 + 360) % 360;
        if (kernel != null) kernel.setTransform(rotation, mirror);
        flash(rotation != 0 ? "画面旋转 " + rotation + "°" : "画面已复原");
        panel.refresh();
    }

    void toggleMirror() {
        mirror = !mirror;
        if (kernel != null) kernel.setTransform(rotation, mirror);
        flash(mirror ? "左右镜像" : "取消镜像");
        panel.refresh();
    }

    void resetPicture() {
        rotation = 0;
        mirror = false;
        if (kernel != null) kernel.setTransform(0, false);
        flash("画面已复原");
        panel.refresh();
    }

    /** 旋转屏幕：横竖屏切换 */
    private void rotateScreen() {
        boolean landscape = getResources().getConfiguration().orientation == Configuration.ORIENTATION_LANDSCAPE;
        host.playerWindow().requestOrientation(landscape ? ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
                : ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE, true);
        wake();
    }

    // ---- 画质增强（存在平板本地，不同步给网页：电脑上的增强是另一套）

    String enhanceScale() {
        String value = prefs.getString("enhanceScale", "off");
        if ("anime4k".equals(value) && !MpvKernel.hasAnime4k(getContext())) return "off";
        return value;
    }

    boolean enhanceInterp() {
        return prefs.getBoolean("enhanceInterp", false);
    }

    /** 补帧只给 1080p 以内、30 帧以内的片：4K 或本来就 60 帧的，硬解拷贝 + 重采样会掉帧花屏 */
    boolean interpAllowed() {
        int w = info.optInt("width");
        int h = info.optInt("height");
        double fps = info.optDouble("fps", 0);
        return Math.min(w, h) <= 1080 && (fps <= 0 || fps <= 31);
    }

    private void applyEnhance() {
        if (kernel == null || !kernel.supportsEnhance()) return;
        // 小窗里画面很小，超分和补帧白白占 GPU，先关掉，回到全屏再开
        if (pip) kernel.setEnhance("off", false);
        else kernel.setEnhance(enhanceScale(), enhanceInterp() && interpAllowed());
    }

    void setEnhanceScale(String value) {
        prefs.edit().putString("enhanceScale", value).apply();
        applyEnhance();
        flash("off".equals(value) ? "超分：关" : "超分：" + scaleLabel(value));
        panel.refresh();
    }

    void toggleInterp() {
        boolean next = !enhanceInterp();
        prefs.edit().putBoolean("enhanceInterp", next).apply();
        applyEnhance();
        flash(next ? "补帧：开" : "补帧：关");
        panel.refresh();
    }

    static String scaleLabel(String value) {
        switch (value) {
            case "lanczos":
                return "高质量缩放";
            case "anime4k":
                return "动画超分";
            default:
                return "关";
        }
    }

    /** HDR 状态说明 */
    String hdrStatus() {
        boolean video = info.optBoolean("hdr");
        boolean screen = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && getResources().getConfiguration().isScreenHdr();
        if (!video) return "这个视频不是 HDR";
        if (kernel != null && "mpv".equals(kernel.name())) return "mpv 会把 HDR 转成普通画面显示；要 HDR 效果请用系统解码";
        if (rotation != 0 || mirror) return "旋转 / 镜像画面时只能按普通画面显示";
        return screen ? "系统直接按 HDR 输出" : "这块屏幕不支持 HDR，系统已转成普通画面";
    }

    void setPlayMode(String value) {
        playMode = value;
        setPref("playMode", value);
        flash(modeLabel());
        refreshChrome();
        panel.refresh();
    }

    String modeLabel() {
        switch (playMode) {
            case "loop":
                return "单集循环";
            case "pause":
                return "播完暂停";
            default:
                return "顺序播放";
        }
    }

    void setSkip(JSONObject patch) {
        JSONObject next = new JSONObject();
        try {
            next.put("enabled", skip.optBoolean("enabled", false));
            next.put("intro", skip.optDouble("intro", 0));
            next.put("outro", skip.optDouble("outro", 0));
            Iterator<String> keys = patch.keys();
            while (keys.hasNext()) {
                String k = keys.next();
                next.put(k, patch.get(k));
            }
        } catch (Exception ignored) {
        }
        skip = next;
        setPref("skip", next);
        refreshMarks();
        panel.refresh();
    }

    void markSkip(String part) {
        JSONObject patch = new JSONObject();
        try {
            if ("intro".equals(part)) patch.put("intro", Math.floor(position()));
            else patch.put("outro", Math.ceil(Math.max(0, duration() - position())));
        } catch (Exception ignored) {
        }
        setSkip(patch);
        flash("intro".equals(part) ? "片头：" + Ui.time(skip.optDouble("intro")) : "片尾：最后 " + Ui.time(skip.optDouble("outro")));
    }

    private void refreshMarks() {
        boolean on = skip.optBoolean("enabled", false);
        progress.setMarks(on ? skip.optDouble("intro", 0) : 0, on ? skip.optDouble("outro", 0) : 0);
    }

    // ---- A-B 循环

    boolean abActive() {
        return abA >= 0 && abB > abA;
    }

    /** 底部 A-B 按钮：定 A → 定 B（开始循环）→ 取消 */
    void abQuick() {
        if (abA < 0) abMarkA();
        else if (abB < 0) abMarkB();
        else abClear();
    }

    void abMarkA() {
        abA = Math.max(0, position());
        if (abB >= 0 && abB <= abA + 0.3) abB = -1;
        abDone = 0;
        flash(abB < 0 ? "A 点 " + Ui.time(abA) + "，再按一次定 B 点" : "A 点 " + Ui.time(abA));
        refreshAb();
    }

    void abMarkB() {
        double pos = position();
        if (abA < 0) abA = 0;
        if (pos <= abA + 0.3) {
            flash("B 点要在 A 点之后");
            return;
        }
        abB = pos;
        abDone = 0;
        flash("A-B 循环 " + Ui.time(abA) + " - " + Ui.time(abB));
        refreshAb();
        // 刚定完 B 就回到 A 开始第一遍
        loopBack();
    }

    /** 微调 A 或 B 点（秒） */
    void abNudge(boolean a, double delta) {
        double dur = duration();
        if (a) {
            double next = Math.max(0, (abA < 0 ? position() : abA) + delta);
            if (abB >= 0) next = Math.min(next, abB - 0.3);
            abA = next;
            flash("A 点 " + Ui.timePrecise(abA));
        } else {
            double base = abB < 0 ? position() : abB;
            double next = base + delta;
            if (dur > 0) next = Math.min(next, dur);
            if (abA >= 0) next = Math.max(next, abA + 0.3);
            abB = next;
            flash("B 点 " + Ui.timePrecise(abB));
        }
        refreshAb();
    }

    void abClear() {
        abA = -1;
        abB = -1;
        abDone = 0;
        abWaiting = false;
        flash("A-B 循环已取消");
        refreshAb();
    }

    void setAbTimes(int times) {
        abTimes = times;
        abDone = 0;
        refreshAb();
    }

    void setAbPause(int millis) {
        abPauseMs = millis;
        refreshAb();
    }

    void abJumpToA() {
        if (abA < 0 || kernel == null) return;
        kernel.seek(abA);
        kernel.play();
    }

    String abSummary() {
        if (abA < 0) return "";
        if (abB < 0) return "A " + Ui.timePrecise(abA);
        String times = abTimes > 0 ? " · " + Math.min(abDone + 1, abTimes) + "/" + abTimes : "";
        return Ui.timePrecise(abA) + " - " + Ui.timePrecise(abB) + times;
    }

    private void checkAbLoop(double pos) {
        if (!abActive() || abWaiting || scrubbing || liveScrub || kernel == null || !kernel.isPlaying()) return;
        if (pos >= abB - 0.05) loopBack();
    }

    /** 到了 B 点：数一遍，回到 A（按设置先停一下）；遍数够了就结束循环接着往下放 */
    private void loopBack() {
        if (!abActive() || kernel == null) return;
        abDone++;
        if (abTimes > 0 && abDone >= abTimes) {
            abA = -1;
            abB = -1;
            abDone = 0;
            flash("A-B 循环播完 " + abTimes + " 遍");
            refreshAb();
            return;
        }
        if (abPauseMs > 0) {
            abWaiting = true;
            kernel.pause();
            kernel.seek(abA);
            ui.postDelayed(() -> {
                abWaiting = false;
                if (closed || kernel == null || !abActive()) return;
                kernel.play();
            }, abPauseMs);
        } else {
            kernel.seek(abA);
            kernel.play();
        }
        refreshAb();
    }

    private void refreshAb() {
        progress.setLoop(abA, abActive() ? abB : -1);
        if (abBtn != null) {
            abBtn.setText(abActive() ? "A-B ✓" : abA >= 0 ? "A→?" : "A-B");
            abBtn.setTextColor(abA >= 0 ? Vp.accent : Vp.WHITE);
        }
        if ("abloop".equals(panel.page()) || "more".equals(panel.page())) panel.refresh();
    }

    void setSleep(Object value) {
        sleepMode = value;
        sleepEndsAt = value instanceof Number ? System.currentTimeMillis() + ((Number) value).longValue() * 60_000 : 0;
        setPref("sleep", value);
        panel.refresh();
    }

    String sleepRemaining() {
        if (!(sleepMode instanceof Number) || sleepEndsAt <= 0) return "";
        long left = Math.max(0, sleepEndsAt - System.currentTimeMillis());
        return Ui.time(left / 1000.0);
    }

    void toggleSwitch(String key) {
        boolean value;
        switch (key) {
            case "hoverPreview":
                value = hoverPreview = !hoverPreview;
                progress.setThumbs(info, hoverPreview, 0);
                flash(hoverPreview ? "进度条预览图：开" : "进度条预览图：关");
                break;
            case "showInfo":
                value = showInfo = !showInfo;
                refreshChrome();
                break;
            default:
                value = gesturesOn = !gesturesOn;
                break;
        }
        setPref(key, value);
        panel.refresh();
    }

    void setPressRate(double value) {
        pressRate = value;
        setPref("pressRate", value);
        panel.refresh();
    }

    void setSeekStep(int value) {
        seekStep = value;
        setPref("seekStep", value);
        panel.refresh();
    }

    void selectEpisode(int index) {
        JSONObject out = new JSONObject();
        try {
            out.put("index", index);
        } catch (Exception ignored) {
        }
        host.emit("player.episode", out);
        closePanel();
    }

    void selectQuality(Object value) {
        setPref("quality", value);
        closePanel();
    }

    void selectSub(String id) {
        JSONObject out = new JSONObject();
        try {
            out.put("id", id);
        } catch (Exception ignored) {
        }
        host.emit("player.subtitle", out);
    }

    void setSubOffset(double value) {
        subOffset = Math.round(value * 10) / 10.0;
        if (kernel != null) kernel.setSubtitleDelay(subOffset);
        setPref("subOffset", subOffset);
        panel.refresh();
    }

    void setSubPref(String key, Object value) {
        try {
            JSONObject next = new JSONObject(subPrefs.toString());
            next.put(key, value);
            subPrefs = next;
        } catch (Exception ignored) {
        }
        subtitles.setPrefs(subPrefs);
        setPref("subPrefs", subPrefs);
        if ("subEffects".equals(key)) applyAss();
        panel.refresh();
    }

    /** 拖滑块时：只改样式和预览，不重画面板 */
    void setSubPrefQuiet(String key, Object value) {
        try {
            JSONObject next = new JSONObject(subPrefs.toString());
            next.put(key, value);
            subPrefs = next;
        } catch (Exception ignored) {
        }
        subtitles.setPrefs(subPrefs);
        setPref("subPrefs", subPrefs);
    }

    void resetSubPrefs() {
        try {
            subPrefs = new JSONObject("{\"subAuto\":true,\"subLang\":\"zh\",\"subEffects\":true,\"subScale\":100,\"subPos\":7,"
                    + "\"subColor\":\"#ffffff\",\"subEdge\":\"shadow\",\"subBg\":35,\"subFont\":\"default\",\"subBold\":false}");
        } catch (Exception ignored) {
        }
        subtitles.setPrefs(subPrefs);
        setPref("subPrefs", subPrefs);
        panel.refresh();
    }

    /** 打开本地字幕文件：读出来交给网页（网页解析、加进字幕列表） */
    void loadSubFile() {
        host.pickFile(uri -> {
            if (uri == null) return;
            new Thread(() -> {
                try (InputStream in = getContext().getContentResolver().openInputStream(uri)) {
                    if (in == null) throw new IllegalStateException();
                    ByteArrayOutputStream bytes = new ByteArrayOutputStream();
                    byte[] buf = new byte[64 * 1024];
                    int n;
                    while ((n = in.read(buf)) > 0 && bytes.size() < 20 * 1024 * 1024) bytes.write(buf, 0, n);
                    String name = uri.getLastPathSegment() == null ? "subtitle.srt" : uri.getLastPathSegment();
                    try (android.database.Cursor cursor = getContext().getContentResolver().query(uri, null, null, null, null)) {
                        if (cursor != null) {
                            int col = cursor.getColumnIndex(android.provider.OpenableColumns.DISPLAY_NAME);
                            if (col >= 0 && cursor.moveToFirst()) name = cursor.getString(col);
                        }
                    }
                    JSONObject out = new JSONObject();
                    out.put("name", name);
                    out.put("data", Base64.encodeToString(bytes.toByteArray(), Base64.NO_WRAP));
                    host.emit("player.subfile", out);
                } catch (Exception e) {
                    ui.post(() -> flash("字幕文件读取失败"));
                }
            }, "ulw-subfile").start();
        });
    }

    private void toggleLock() {
        locked = !locked;
        flash(locked ? "已锁定，点左侧锁图标解锁" : "已解锁");
        if (locked) closePanel();
        applyVisibility();
        wake();
    }

    /** 截图：存到「图片/Ultimate」 */
    private void captureFrame() {
        if (kernel == null || duration() <= 0) {
            flash("视频尚未加载");
            return;
        }
        File tmp = new File(getContext().getCacheDir(), "shot-" + System.currentTimeMillis() + ("mpv".equals(kernel.name()) ? ".jpg" : ".png"));
        kernel.snapshot(tmp, file -> {
            if (file == null) {
                flash("截图失败");
                return;
            }
            new Thread(() -> {
                boolean ok = saveImage(file);
                //noinspection ResultOfMethodCallIgnored
                file.delete();
                ui.post(() -> flash(ok ? "截图已保存" : "截图失败"));
            }, "ulw-shot-save").start();
        });
        wake();
    }

    private boolean saveImage(File file) {
        String stamp = new SimpleDateFormat("yyyyMMdd-HHmmss", Locale.US).format(new Date());
        String ext = file.getName().endsWith(".png") ? "png" : "jpg";
        String name = "Ultimate-" + stamp + "." + ext;
        String mime = "png".equals(ext) ? "image/png" : "image/jpeg";
        try (InputStream in = new FileInputStream(file)) {
            OutputStream out;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                ContentValues values = new ContentValues();
                values.put(MediaStore.Images.Media.DISPLAY_NAME, name);
                values.put(MediaStore.Images.Media.MIME_TYPE, mime);
                values.put(MediaStore.Images.Media.RELATIVE_PATH, Environment.DIRECTORY_PICTURES + "/Ultimate");
                Uri uri = getContext().getContentResolver().insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values);
                if (uri == null) return false;
                out = getContext().getContentResolver().openOutputStream(uri);
            } else {
                File dir = new File(getContext().getExternalFilesDir(Environment.DIRECTORY_PICTURES), "Ultimate");
                //noinspection ResultOfMethodCallIgnored
                dir.mkdirs();
                out = new FileOutputStream(new File(dir, name));
            }
            if (out == null) return false;
            try (OutputStream o = out) {
                byte[] buf = new byte[64 * 1024];
                int n;
                while ((n = in.read(buf)) > 0) o.write(buf, 0, n);
            }
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    // ================================================================ 进度 / 字幕 / 状态栏刷新

    private final Runnable tick = new Runnable() {
        @Override
        public void run() {
            if (closed) return;
            long now = SystemClock.elapsedRealtime();
            if (kernel != null) {
                if (!liveScrub && kernel.isPlaying() && lastTickAt > 0) watched += (now - lastTickAt) / 1000.0 * rate;
                double pos = kernel.position();
                double dur = duration();
                if (!scrubbing && swipeTarget < 0) timeView.setText(Ui.time(pos));
                durationView.setText(Ui.time(dur));
                progress.setTimes(dur, pos, kernel.bufferedEnd());
                updateCue(pos);
                if (now - lastEmitAt >= 1000) emitTime(false);
                checkAbLoop(pos);
            }
            if (now - clockAt >= 1000) {
                clockAt = now;
                syncSession();
                updateStatus();
                if ("sleep".equals(panel.page()) && sleepMode instanceof Number) panel.refresh();
            }
            lastTickAt = now;
            // A-B 循环时查得勤一点，B 点误差在 0.05 秒内
            ui.postDelayed(this, abActive() ? 50 : 200);
        }
    };

    private void emitTime(boolean force) {
        if (kernel == null || closed || liveScrub) return;
        if (!force && !kernel.isPlaying()) return;
        lastEmitAt = SystemClock.elapsedRealtime();
        JSONObject out = new JSONObject();
        try {
            out.put("time", kernel.position());
            out.put("duration", duration());
            out.put("playing", kernel.isPlaying());
            out.put("watched", Math.round(watched * 10) / 10.0);
        } catch (Exception ignored) {
        }
        watched = 0;
        host.emit("player.time", out);
    }

    /** 状态栏：时间、网速、电量 */
    private void updateStatus() {
        clock.setText(new SimpleDateFormat("HH:mm", Locale.US).format(new Date()));
        long rx = android.net.TrafficStats.getUidRxBytes(android.os.Process.myUid());
        long now = SystemClock.elapsedRealtime();
        if (rx >= 0 && rxLast >= 0 && now > rxAt) {
            double perSec = (rx - rxLast) * 1000.0 / (now - rxAt);
            netSpeed.setText(perSec >= 1024 * 1024 ? String.format(Locale.US, "%.1f MB/s", perSec / 1024 / 1024)
                    : String.format(Locale.US, "%d KB/s", Math.round(perSec / 1024)));
        }
        rxLast = rx;
        rxAt = now;
        Intent status = getContext().registerReceiver(null, new IntentFilter(Intent.ACTION_BATTERY_CHANGED));
        if (status != null) {
            int level = status.getIntExtra(BatteryManager.EXTRA_LEVEL, -1);
            int scale = status.getIntExtra(BatteryManager.EXTRA_SCALE, 100);
            int plugged = status.getIntExtra(BatteryManager.EXTRA_PLUGGED, 0);
            if (level >= 0) battery.set(level / (float) Math.max(1, scale), plugged != 0);
        }
    }

    private void clearSubtitleState() {
        cueStart = new double[0];
        cueEnd = new double[0];
        cueText = new String[0];
        subtitles.setText("");
    }

    private void setSubtitles(JSONObject data) {
        subList = data.optJSONArray("list") != null ? data.optJSONArray("list") : new JSONArray();
        activeSub = data.optString("active", "");
        Object loadingValue = data.opt("loading");
        subLoading = loadingValue instanceof String ? (String) loadingValue : "";
        subOffset = data.optDouble("offset", 0);
        assWanted = data.optInt("ass", 0) > 0;
        JSONArray cues = data.optJSONArray("cues");
        int n = cues == null ? 0 : cues.length();
        double[] s = new double[n];
        double[] e = new double[n];
        String[] t = new String[n];
        for (int i = 0; i < n; i++) {
            JSONObject cue = cues.optJSONObject(i);
            if (cue == null) continue;
            s[i] = cue.optDouble("start");
            e[i] = cue.optDouble("end");
            t[i] = cue.optString("text");
        }
        cueStart = s;
        cueEnd = e;
        cueText = t;
        if (kernel != null) kernel.setSubtitleDelay(subOffset);
        applyAss();
        refreshChrome();
        panel.refresh();
    }

    /** 特效字幕交给 mpv 画；Media3 或没有特效字幕时，这一层自己画文字 */
    boolean assShown() {
        return assWanted && assFile != null && kernel != null && kernel.supportsAss() && subPrefs.optBoolean("subEffects", true);
    }

    private void applyAss() {
        if (kernel == null || !kernel.supportsAss()) return;
        if (assShown()) kernel.loadAss(assFile);
        else kernel.clearAss();
    }

    private void updateCue(double position) {
        boolean tuning = "subtitleStyle".equals(panel.page());
        if (assShown() || cueStart.length == 0) {
            subtitles.setText(tuning ? "字幕预览 Subtitle" : "");
            return;
        }
        double t = position - subOffset;
        StringBuilder text = new StringBuilder();
        int lo = 0;
        int hi = cueStart.length - 1;
        while (lo < hi) {
            int mid = (lo + hi + 1) >>> 1;
            if (cueStart[mid] <= t) lo = mid;
            else hi = mid - 1;
        }
        for (int i = Math.max(0, lo - 8); i <= lo && i < cueStart.length; i++) {
            if (cueStart[i] <= t && t < cueEnd[i] && cueText[i] != null && !cueText[i].isEmpty()) {
                if (text.length() > 0) text.append('\n');
                text.append(cueText[i]);
            }
        }
        // 调样式时没有台词也显示一句，能看到效果
        subtitles.setText(text.length() == 0 && tuning ? "字幕预览 Subtitle" : text.toString());
    }

    /** 特效字幕：写成文件，字体下到 mpv 的字体目录 */
    private void setAss(JSONObject data) {
        int key = data.optInt("key");
        String text = data.optString("text");
        if (key <= 0 || text.isEmpty()) return;
        assKey = key;
        JSONArray fonts = data.optJSONArray("fonts");
        new Thread(() -> {
            try {
                File file = new File(assDir, "sub-" + key + ".ass");
                try (OutputStream out = new FileOutputStream(file)) {
                    out.write(text.getBytes(StandardCharsets.UTF_8));
                }
                if (fonts != null) {
                    for (int i = 0; i < fonts.length(); i++) downloadFont(fonts.optString(i));
                }
                ui.post(() -> {
                    if (closed || key != assKey) return;
                    assFile = file;
                    applyAss();
                });
            } catch (Exception ignored) {
            }
        }, "ulw-ass").start();
    }

    private void downloadFont(String fontUrl) {
        if (fontUrl == null || fontUrl.isEmpty()) return;
        String name = Integer.toHexString(fontUrl.hashCode());
        String path = fontUrl.split("\\?")[0];
        int dot = path.lastIndexOf('.');
        String ext = dot > 0 && path.length() - dot <= 5 ? path.substring(dot) : ".ttf";
        File target = new File(fontsDir, name + ext);
        if (target.length() > 0) return;
        Request request = new Request.Builder().url(fontUrl).build();
        try (Response response = Http.client(host.pin()).newCall(request).execute()) {
            if (!response.isSuccessful() || response.body() == null) return;
            File tmp = new File(fontsDir, name + ".part");
            try (InputStream in = response.body().byteStream(); OutputStream out = new FileOutputStream(tmp)) {
                byte[] buf = new byte[64 * 1024];
                int n;
                while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            }
            //noinspection ResultOfMethodCallIgnored
            tmp.renameTo(target);
        } catch (Exception ignored) {
        }
    }

    // ================================================================ 控制层显示（idle / 锁定）

    private final Runnable goIdle = () -> setIdle(true);

    /** 有操作：显示控制栏，播放中 2.6 秒后自动隐藏 */
    void wake() {
        setIdle(false);
        ui.removeCallbacks(goIdle);
        if (kernel != null && kernel.isPlaying() && !panel.isOpen() && !scrubbing) ui.postDelayed(goIdle, IDLE_MS);
    }

    private void setIdle(boolean value) {
        if (value && (panel.isOpen() || scrubbing)) return;
        idle = value;
        applyVisibility();
    }

    private void applyVisibility() {
        boolean chrome = !idle && !locked && !pip;
        fade(top, chrome && !inline, -1);
        fade(bottom, chrome, 1);
        fade(shadeTop, chrome && !inline, 0);
        fade(shadeBottom, chrome, 0);
        lockFloat.setVisibility(locked && !idle && !pip ? VISIBLE : GONE);
        refreshPlayState();
        subtitles.setMinBottom(chrome && !"subtitleStyle".equals(panel.page()) ? Vp.dp(getContext(), inline ? 52 : 150) : 0);
    }

    /** 渐隐 + 往外移 8dp（网页 260ms） */
    private void fade(View v, boolean show, int dir) {
        // 已经是（或正在变成）这个状态就别重来：横滑拖进度时每动一下都会走到这里，
        // 动画一直从头开始的话，控制栏和缩略图会始终透明
        if (Boolean.valueOf(show).equals(v.getTag())) return;
        v.setTag(show);
        float shift = Vp.dp(getContext(), 8) * dir;
        v.animate().cancel();
        if (show) {
            v.setVisibility(VISIBLE);
            v.animate().alpha(1f).translationY(0).setDuration(260).start();
        } else if (v.getVisibility() == VISIBLE) {
            v.animate().alpha(0f).translationY(shift).setDuration(260).withEndAction(() -> v.setVisibility(INVISIBLE)).start();
        }
    }

    private void setLoading(boolean on) {
        loading = on;
        spinner.setVisibility(on && hud.getVisibility() != VISIBLE ? VISIBLE : GONE);
        if (on) spinner.invalidate();
        refreshPlayState();
    }

    private void refreshPlayState() {
        boolean playing = kernel != null && kernel.isPlaying();
        playBtn.setIcon(playing ? R.drawable.vp_pause : R.drawable.vp_play);
        inlinePlay.setIcon(playing ? R.drawable.vp_pause : R.drawable.vp_play);
        // 窗口里暂停着看下面的内容时，屏幕照常会自动熄灭
        setKeepScreenOn(!inline || playing || loading);
        // 暂停且控制栏收起时，中间出一个大播放键
        boolean big = !playing && !loading && !locked && idle && hud.getVisibility() != VISIBLE && !pip;
        bigPlay.setVisibility(big ? VISIBLE : GONE);
    }

    void refreshChrome() {
        statusTitle.setText(info.optString("title"));
        JSONArray episodes = info.optJSONArray("episodes");
        playlistBtn.setVisibility(episodes != null && episodes.length() > 1 ? VISIBLE : GONE);
        prevBtn.setEnabled(info.optBoolean("hasPrev"));
        nextBtn.setEnabled(info.optBoolean("hasNext"));
        JSONArray qualities = info.optJSONArray("qualities");
        if (qualities != null && qualities.length() > 1) {
            qualityBtn.setVisibility(VISIBLE);
            String name = "画质";
            Object current = info.opt("quality");
            for (int i = 0; i < qualities.length(); i++) {
                JSONObject q = qualities.optJSONObject(i);
                if (q != null && current != null && String.valueOf(q.opt("value")).equals(String.valueOf(current))) name = q.optString("name");
            }
            qualityBtn.setText(name);
        } else {
            qualityBtn.setVisibility(GONE);
        }
        String page = panel == null ? "" : panel.page();
        speedBtn.badge.setText(rateLabel(rate) + "x");
        speedBtn.badge.setTextColor(Vp.accent);
        speedBtn.badge.setVisibility(rate != 1 ? VISIBLE : GONE);
        speedBtn.setOn("speed".equals(page));
        subBtn.setOn(!activeSub.isEmpty() || "subtitle".equals(page) || "subtitleStyle".equals(page));
        audioBtn.setOn("audio".equals(page));
        modeBtn.setIcon("loop".equals(playMode) ? R.drawable.vp_loop_one : "pause".equals(playMode) ? R.drawable.vp_play_once : R.drawable.vp_order);
        modeBtn.setOn("mode".equals(page));
        moreBtn.setOn(panel != null && panel.isOpen() && panel.inMore());
        playlistBtn.setOn("playlist".equals(page));
        pipBtn.setVisibility(host.pipSupported() ? VISIBLE : GONE);
        refreshChips();
        refreshMarks();
        progress.setThumbs(info, hoverPreview, 0);
        refreshPlayState();
    }

    /** 左下角的视频参数（.vp-chips）：编码 · 分辨率 · 帧率 · HDR · 码率 */
    private void refreshChips() {
        chips.removeAllViews();
        if (!showInfo) return;
        for (String chip : infoChips()) {
            TextView t = Vp.text(getContext(), chip, 13, Vp.TEXT_90);
            t.setLetterSpacing(0.02f);
            LinearLayout.LayoutParams lp = Ui.wrap();
            lp.rightMargin = Vp.dp(getContext(), 16);
            chips.addView(t, lp);
        }
    }

    List<String> infoChips() {
        List<String> out = new ArrayList<>();
        String codec = info.optString("codec");
        if (!codec.isEmpty()) out.add(codec.toUpperCase(Locale.US).replace("HEVC", "H265"));
        int w = info.optInt("width");
        int h = info.optInt("height");
        int shortSide = Math.min(w, h);
        if (shortSide > 0) out.add(shortSide >= 2000 ? "4K" : shortSide >= 1400 ? "2K" : shortSide + "P");
        double fps = info.optDouble("fps", 0);
        if (fps > 0) out.add(Math.round(fps) + "FPS");
        if (info.optBoolean("hdr")) out.add("HDR");
        int kbps = info.optInt("kbps");
        if (kbps > 0) out.add(kbps + "kbps");
        return out;
    }

    void flash(String text) {
        if (text == null || text.isEmpty()) return;
        feedback.setText(text);
        feedback.animate().cancel();
        feedback.setAlpha(1f);
        feedback.setVisibility(hud.getVisibility() == VISIBLE ? GONE : VISIBLE);
        ui.removeCallbacks(hideFlash);
        ui.postDelayed(hideFlash, FLASH_MS);
    }

    private final Runnable hideFlash = this::hideFlashNow;

    private void hideFlashNow() {
        feedback.animate().alpha(0f).setDuration(200).withEndAction(() -> feedback.setVisibility(GONE)).start();
    }

    // ================================================================ 面板

    void openPanel(String page, boolean fromMore) {
        if (locked) return;
        if (panel.isOpen() && page.equals(panel.page()) && !fromMore) {
            closePanel();
            return;
        }
        ui.removeCallbacks(goIdle);
        setIdle(false);
        panel.show(panelWrap, page, fromMore, padSide);
        refreshChrome();
        applyVisibility();
    }

    void closePanel() {
        if (!panel.isOpen()) return;
        panel.hide(panelWrap);
        refreshChrome();
        applyVisibility();
        wake();
    }

    // ================================================================ 手势（useTouchGestures.js）

    private float downX;
    private float downY;
    private boolean moved;
    private String mode = "";
    private double startValue;
    private double swipeTarget = -1;
    private int pressBase;
    private int pressIndex;
    private long lastTapAt;
    private float lastTapX;
    private float lastTapY;
    private final Runnable startPress = this::startPress;
    private final Runnable singleTap = this::onTap;

    @Override
    public boolean onTouchEvent(MotionEvent e) {
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                downX = e.getX();
                downY = e.getY();
                moved = false;
                mode = "";
                if (!locked) ui.postDelayed(startPress, PRESS_DELAY);
                return true;
            case MotionEvent.ACTION_MOVE:
                onMove(e);
                return true;
            case MotionEvent.ACTION_UP:
                if ("scroll".equals(mode)) host.playerWindow().scrollPage(e, MotionEvent.ACTION_UP, e.getX(), e.getY());
                finish(e.getX(), e.getY(), false);
                return true;
            case MotionEvent.ACTION_CANCEL:
                if ("scroll".equals(mode)) host.playerWindow().scrollPage(e, MotionEvent.ACTION_CANCEL, e.getX(), e.getY());
                finish(e.getX(), e.getY(), true);
                return true;
            default:
                return true;
        }
    }

    private void startPress() {
        if (moved || locked || kernel == null || !kernel.isPlaying()) return;
        ui.removeCallbacks(singleTap);
        lastTapAt = 0;
        int base = 0;
        for (int i = 0; i < PRESS_RATES.length; i++) if (Math.abs(PRESS_RATES[i] - pressRate) < 0.01) base = i;
        mode = "press";
        pressBase = base;
        pressIndex = base;
        performHapticFeedback(android.view.HapticFeedbackConstants.LONG_PRESS);
        kernel.setRate((float) PRESS_RATES[base]);
        showPressHud(PRESS_RATES[base]);
    }

    private void onMove(MotionEvent e) {
        if (locked) return;
        float dx = e.getX() - downX;
        float dy = e.getY() - downY;
        if ("press".equals(mode)) {
            int index = Math.max(0, Math.min(PRESS_RATES.length - 1, pressBase + Math.round(dx / Vp.dp(getContext(), PRESS_STEP_DP))));
            if (index != pressIndex) {
                pressIndex = index;
                if (kernel != null) kernel.setRate((float) PRESS_RATES[index]);
                performHapticFeedback(android.view.HapticFeedbackConstants.CLOCK_TICK);
                showPressHud(PRESS_RATES[index]);
            }
            return;
        }
        if (!moved) {
            if (Math.hypot(dx, dy) < Vp.dp(getContext(), MOVE_THRESHOLD_DP)) return;
            moved = true;
            ui.removeCallbacks(startPress);
            // 屏幕最上 / 最下一条留给系统手势
            float edge = inline ? 0 : Vp.dp(getContext(), 24);
            if (inline && Math.abs(dy) > Math.abs(dx)) {
                mode = "scroll";
                host.playerWindow().scrollPage(e, MotionEvent.ACTION_DOWN, downX, downY);
            } else if (!gesturesOn || downY < edge || downY > getHeight() - edge) {
                mode = "none";
            } else if (Math.abs(dx) >= Math.abs(dy)) {
                mode = duration() > 0 ? "seek" : "none";
            } else {
                mode = downX < getWidth() / 2f ? "brightness" : "volume";
            }
            if ("seek".equals(mode)) startValue = position();
            if ("brightness".equals(mode)) startValue = brightness();
            if ("volume".equals(mode)) startValue = volume();
        }
        if ("scroll".equals(mode)) {
            host.playerWindow().scrollPage(e, MotionEvent.ACTION_MOVE, e.getX(), e.getY());
        } else if ("seek".equals(mode)) {
            double dur = duration();
            double span = Math.min(dur, SEEK_SPAN_SECONDS);
            double time = Math.max(0, Math.min(Math.max(0, dur - 0.5), startValue + dx / getWidth() * span));
            swipeTarget = time;
            showSeekHud(time, time - startValue, dur);
            follow(time, 1);
        } else if ("brightness".equals(mode) || "volume".equals(mode)) {
            double value = Math.max(0, Math.min(1, startValue - dy / (getHeight() * 0.75)));
            if ("brightness".equals(mode)) setBrightness((float) value);
            else setVolume((float) value);
            showLevelHud(mode, value);
        }
    }

    private void finish(float x, float y, boolean cancelled) {
        ui.removeCallbacks(startPress);
        String m = mode;
        mode = "";
        if ("press".equals(m)) {
            if (kernel != null) kernel.setRate((float) rate);
            hideHud(0);
            return;
        }
        if ("seek".equals(m) && swipeTarget >= 0) {
            endFollow(cancelled ? -1 : swipeTarget);
            if (!cancelled) flash(Ui.time(swipeTarget));
        }
        if (moved) {
            swipeTarget = -1;
            progress.showPreview(-1);
            hideHud("seek".equals(m) ? 0 : 500);
            return;
        }
        if (cancelled) return;
        long now = SystemClock.elapsedRealtime();
        if (!locked && lastTapAt > 0 && now - lastTapAt < DOUBLE_TAP_MS && Math.hypot(x - lastTapX, y - lastTapY) < Vp.dp(getContext(), 60)) {
            ui.removeCallbacks(singleTap);
            lastTapAt = 0;
            float ratio = x / Math.max(1, getWidth());
            if (ratio < 0.35f) seekBy(-seekStep);
            else if (ratio > 0.65f) seekBy(seekStep);
            else togglePlay();
            return;
        }
        lastTapAt = now;
        lastTapX = x;
        lastTapY = y;
        ui.removeCallbacks(singleTap);
        ui.postDelayed(singleTap, locked ? 0 : DOUBLE_TAP_MS);
    }

    /** 单击：显示 / 隐藏控制栏 */
    private void onTap() {
        lastTapAt = 0;
        if (panel.isOpen()) {
            closePanel();
            return;
        }
        if (idle) wake();
        else setIdle(true);
    }

    // ---- 中间的提示（.vp-hud）

    private void prepareHud(boolean pill, boolean atTop) {
        hud.removeAllViews();
        hud.animate().cancel();
        hud.setAlpha(1f);
        Context c = getContext();
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) hud.getLayoutParams();
        lp.gravity = atTop ? Gravity.TOP | Gravity.CENTER_HORIZONTAL : Gravity.CENTER;
        lp.topMargin = atTop ? Vp.dp(c, 46) : 0;
        hud.setLayoutParams(lp);
        if (pill) {
            hud.setOrientation(LinearLayout.HORIZONTAL);
            hud.setGravity(Gravity.CENTER_VERTICAL);
            hud.setPadding(Vp.dp(c, 16), Vp.dp(c, 10), Vp.dp(c, 16), Vp.dp(c, 10));
            hud.setBackground(Vp.rect(0x9E000000, Vp.dp(c, 999)));
        } else {
            hud.setOrientation(LinearLayout.VERTICAL);
            hud.setGravity(Gravity.CENTER_HORIZONTAL);
            hud.setPadding(0, 0, 0, 0);
            hud.setBackground(null);
        }
        hud.setVisibility(VISIBLE);
        feedback.setVisibility(GONE);
        spinner.setVisibility(GONE);
        refreshPlayState();
    }

    private void showSeekHud(double time, double delta, double dur) {
        prepareHud(false, true);
        Context c = getContext();
        hud.addView(Vp.shadowed(Vp.bold(Vp.text(c, Ui.time(time) + " / " + Ui.time(dur), 20, Vp.WHITE))));
        hud.addView(Vp.shadowed(Vp.bold(Vp.text(c, (delta >= 0 ? "+" : "-") + Ui.time(Math.abs(delta)), 20, Vp.WHITE))));
        timeView.setText(Ui.time(time));
        progress.showPreview(time);
        wake();
    }

    private void showPressHud(double value) {
        prepareHud(false, true);
        Context c = getContext();
        LinearLayout row = new LinearLayout(c);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.addView(Vp.icon(c, R.drawable.vp_forward, 20));
        TextView label = Vp.shadowed(Vp.bold(Vp.text(c, rateLabel(value) + "x 倍速播放中", 20, Vp.WHITE)));
        label.setPadding(Vp.dp(c, 6), 0, 0, 0);
        row.addView(label);
        hud.addView(row);
        LinearLayout rates = new LinearLayout(c);
        rates.setPadding(0, Vp.dp(c, 6), 0, 0);
        for (double r : PRESS_RATES) {
            boolean on = Math.abs(r - value) < 0.01;
            TextView t = Vp.text(c, rateLabel(r) + "x", 12, on ? Vp.WHITE : Vp.TEXT_90);
            if (on) {
                Vp.bold(t);
                t.setBackground(Vp.rect(Vp.accent, Vp.dp(c, 999)));
            } else {
                Vp.shadowed(t);
            }
            t.setPadding(Vp.dp(c, 8), Vp.dp(c, 2), Vp.dp(c, 8), Vp.dp(c, 2));
            LinearLayout.LayoutParams lp = Ui.wrap();
            lp.leftMargin = Vp.dp(c, 2);
            lp.rightMargin = Vp.dp(c, 2);
            rates.addView(t, lp);
        }
        hud.addView(rates);
    }

    private void showLevelHud(String type, double value) {
        prepareHud(true, false);
        Context c = getContext();
        int res = "brightness".equals(type) ? R.drawable.vp_brightness
                : value == 0 ? R.drawable.vp_mute : value < 0.5 ? R.drawable.vp_volume_low : R.drawable.vp_volume;
        hud.addView(Vp.icon(c, res, 22));
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(Vp.dp(c, 140), Vp.dp(c, 4));
        lp.setMargins(Vp.dp(c, 10), 0, Vp.dp(c, 10), 0);
        hud.addView(new LevelBar(c, (float) value), lp);
        TextView v = Vp.text(c, String.valueOf(Math.round(value * 100)), 13, Vp.WHITE);
        v.setMinWidth(Vp.dp(c, 26));
        v.setGravity(Gravity.END);
        hud.addView(v);
    }

    private void hideHud(long delay) {
        hud.animate().cancel();
        hud.animate().alpha(0f).setStartDelay(delay).setDuration(150).withEndAction(() -> {
            hud.setVisibility(GONE);
            hud.setAlpha(1f);
            spinner.setVisibility(loading ? VISIBLE : GONE);
            refreshPlayState();
        }).start();
    }

    private static final class LevelBar extends View {
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final float value;

        LevelBar(Context c, float value) {
            super(c);
            this.value = value;
        }

        @Override
        protected void onDraw(Canvas canvas) {
            float r = getHeight() / 2f;
            paint.setColor(0x40FFFFFF);
            canvas.drawRoundRect(new RectF(0, 0, getWidth(), getHeight()), r, r, paint);
            paint.setColor(Color.WHITE);
            canvas.drawRoundRect(new RectF(0, 0, getWidth() * value, getHeight()), r, r, paint);
        }
    }

    /** 状态栏的电池：22×11 外框，里面按电量填绿色（低于 20% 红色） */
    private static final class Battery extends LinearLayout {
        private final TextView percent;
        private final Cell cell;

        Battery(Context c) {
            super(c);
            setGravity(Gravity.CENTER_VERTICAL);
            percent = Vp.text(c, "", 13, Vp.WHITE);
            addView(percent);
            cell = new Cell(c);
            LayoutParams lp = new LayoutParams(Vp.dp(c, 26), Vp.dp(c, 11));
            lp.leftMargin = Vp.dp(c, 6);
            addView(cell, lp);
            setVisibility(GONE);
        }

        void set(float level, boolean charging) {
            setVisibility(VISIBLE);
            percent.setText(Math.round(level * 100) + "%");
            cell.level = level;
            cell.low = level < 0.2f && !charging;
            cell.invalidate();
        }

        private static final class Cell extends View {
            private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
            float level;
            boolean low;

            Cell(Context c) {
                super(c);
            }

            @Override
            protected void onDraw(Canvas canvas) {
                float d = getResources().getDisplayMetrics().density;
                float bodyW = 22 * d;
                float h = getHeight();
                float stroke = 1.5f * d;
                paint.setStyle(Paint.Style.STROKE);
                paint.setStrokeWidth(stroke);
                paint.setColor(0xD9FFFFFF);
                canvas.drawRoundRect(new RectF(stroke / 2, stroke / 2, bodyW - stroke / 2, h - stroke / 2), 3 * d, 3 * d, paint);
                paint.setStyle(Paint.Style.FILL);
                canvas.drawRoundRect(new RectF(bodyW + d, 2.5f * d, bodyW + 3 * d, h - 2.5f * d), d, d, paint);
                paint.setColor(low ? 0xFFF87171 : 0xFF4ADE80);
                float inner = stroke + d;
                float fillW = Math.max(0, (bodyW - inner * 2) * level);
                canvas.drawRoundRect(new RectF(inner, inner, inner + fillW, h - inner), d, d, paint);
            }
        }
    }

    // ---- 亮度（只影响本应用窗口）/ 媒体音量

    private float brightness() {
        float value = host.activity().getWindow().getAttributes().screenBrightness;
        if (value >= 0) return value;
        try {
            return android.provider.Settings.System.getInt(getContext().getContentResolver(),
                    android.provider.Settings.System.SCREEN_BRIGHTNESS) / 255f;
        } catch (Exception e) {
            return 0.5f;
        }
    }

    private void setBrightness(float value) {
        WindowManager.LayoutParams lp = host.activity().getWindow().getAttributes();
        lp.screenBrightness = Math.max(0.01f, value);
        host.activity().getWindow().setAttributes(lp);
    }

    private float volume() {
        AudioManager am = (AudioManager) getContext().getSystemService(Context.AUDIO_SERVICE);
        int max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
        return max <= 0 ? 0 : am.getStreamVolume(AudioManager.STREAM_MUSIC) / (float) max;
    }

    private void setVolume(float value) {
        AudioManager am = (AudioManager) getContext().getSystemService(Context.AUDIO_SERVICE);
        int max = am.getStreamMaxVolume(AudioManager.STREAM_MUSIC);
        try {
            am.setStreamVolume(AudioManager.STREAM_MUSIC, Math.round(value * max), 0);
        } catch (SecurityException ignored) {
        }
    }

    // ================================================================ 关闭 / 外部事件

    /** 返回键：先关面板（子页面先回上一层），再提示解锁，最后关播放器 */
    boolean onBack() {
        if (panel.isOpen()) {
            if (!panel.back()) closePanel();
            return true;
        }
        if (locked) {
            wake();
            flash("已锁定，点左侧锁图标解锁");
            return true;
        }
        leave();
        return true;
    }

    /** 退出全屏：详情页里有窗口就回到窗口接着放，没有就关掉 */
    private void leave() {
        PlayerWindow window = host.playerWindow();
        if (window.isFull() && window.hasSlot()) window.setFull(false);
        else close(true);
    }

    private int corner;

    /** 窗口的圆角，和网页上的封面一样 */
    void setCorner(int radius) {
        if (radius == corner) return;
        corner = radius;
        setOutlineProvider(new android.view.ViewOutlineProvider() {
            @Override
            public void getOutline(View view, android.graphics.Outline outline) {
                outline.setRoundRect(0, 0, view.getWidth(), view.getHeight(), radius);
            }
        });
        setClipToOutline(radius > 0);
    }

    /** 放进窗口 / 铺满全屏：同一个播放器，只是换一套按钮，不重新加载 */
    void setInline(boolean on) {
        inline = on;
        if (on) {
            locked = false;
            closePanel();
        }
        int full = on ? GONE : VISIBLE;
        int small = on ? VISIBLE : GONE;
        meta.setVisibility(full);
        main.setVisibility(full);
        inlinePlay.setVisibility(small);
        inlineFull.setVisibility(small);
        ViewGroup.LayoutParams shade = shadeBottom.getLayoutParams();
        shade.height = Vp.dp(getContext(), on ? 80 : 190);
        shadeBottom.setLayoutParams(shade);
        bigPlay.setScaleX(on ? 0.78f : 1);
        bigPlay.setScaleY(on ? 0.78f : 1);
        applyLayout();
        refreshPlayState();
        wake();
    }

    boolean isPlaying() {
        return kernel != null && kernel.isPlaying();
    }

    float videoRatio() {
        int w = info.optInt("width");
        int h = info.optInt("height");
        return w > 0 && h > 0 ? w / (float) h : 16 / 9f;
    }

    void setPictureInPicture(boolean on) {
        pip = on;
        applyEnhance();
        if (on) closePanel();
        subtitles.setSmall(on);
        applyLayout();
        applyVisibility();
        if (!on) wake();
    }

    /** 应用退到后台（没进小窗）。没开「后台继续播放」，或者小窗是用户关掉的：暂停 */
    void onHostPause(boolean dismissed) {
        hidden = true;
        if (dismissed || !backgroundEnabled()) {
            if (reconnecting || (kernel != null && kernel.isPlaying())) pauseNow();
        }
        if (kernel != null) kernel.setBackground(true);
        if (session != null) session.setBackground(true);
    }

    void onHostResume() {
        hidden = false;
        if (kernel != null) kernel.setBackground(false);
        if (session != null) session.setBackground(false);
    }

    /** byUser：在这边点了返回，要告诉网页；网页自己关的不用回 */
    void close(boolean byUser) {
        if (closed) return;
        closed = true;
        endReconnect();
        ui.removeCallbacksAndMessages(null);
        if (session != null) {
            session.release();
            session = null;
        }
        double at = settledPosition();
        JSONObject out = new JSONObject();
        try {
            out.put("time", at);
            out.put("duration", duration());
            out.put("playing", false);
            out.put("watched", Math.round(watched * 10) / 10.0);
        } catch (Exception ignored) {
        }
        host.emit("player.time", out);
        if (byUser && SystemClock.elapsedRealtime() < reattachUntil) closedEarlyAt = at;
        if (byUser) {
            JSONObject closing = new JSONObject();
            try {
                closing.put("time", at);
            } catch (Exception ignored) {
            }
            host.emit("player.close", closing);
        }
        if (kernel != null) {
            videoHost.removeAllViews();
            kernel.release();
            kernel = null;
        }
        progress.release();
        host.closeOverlay(this);
    }
}
