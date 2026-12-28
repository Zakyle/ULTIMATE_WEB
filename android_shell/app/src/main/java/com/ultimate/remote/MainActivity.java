package com.ultimate.remote;

import android.Manifest;
import android.annotation.SuppressLint;
import android.app.Activity;
import android.content.ActivityNotFoundException;
import android.content.ClipData;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.res.Configuration;
import android.graphics.Bitmap;
import android.graphics.Color;
import android.net.ConnectivityManager;
import android.net.Uri;
import android.net.http.SslError;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowInsets;
import android.view.WindowInsetsController;
import android.view.WindowManager;
import android.webkit.CookieManager;
import android.webkit.JavascriptInterface;
import android.webkit.PermissionRequest;
import android.webkit.SslErrorHandler;
import android.webkit.URLUtil;
import android.webkit.ValueCallback;
import android.webkit.WebChromeClient;
import android.webkit.WebResourceError;
import android.webkit.WebResourceRequest;
import android.webkit.WebSettings;
import android.webkit.WebView;
import android.webkit.WebViewClient;
import android.widget.FrameLayout;
import android.widget.Toast;
import android.window.OnBackInvokedDispatcher;

import com.google.zxing.client.android.Intents;
import com.google.zxing.integration.android.IntentIntegrator;
import com.google.zxing.integration.android.IntentResult;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayInputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.security.cert.X509Certificate;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * 连接电脑上 Ultimate 的外壳：一个 WebView 打开电脑的网页，另一个（本地页面）负责找电脑、扫码、出错提示。
 * 系统栏颜色跟随网页主题；网页全屏（视频 / 阅读器）时隐藏系统栏，手机上横版视频自动转横屏。
 */
public class MainActivity extends Activity implements NativeHost {
    private static final int REQ_FILE = 11;
    private static final int REQ_NATIVE_FILE = 12;
    private NativeHost.FileCallback nativeFileCallback;
    private static final int REQ_CAMERA = 12;
    private static final String CONNECT_PAGE = "file:///android_asset/connect.html";

    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService io = Executors.newCachedThreadPool();
    private final AtomicInteger discoverRun = new AtomicInteger();

    private ServerStore store;
    private FrameLayout root;            // 按系统栏 / 刘海 / 键盘留出内边距
    private FrameLayout fullscreenHost;  // 网页全屏时铺满整个屏幕
    private FrameLayout nativeLayer;     // 原生播放器 / 漫画查看器
    private PlayerOverlay player;
    private final PlayerWindow playerWindow = new PlayerWindow(this, new PlayerWindow.Page() {
        @Override
        public View web() {
            return web;
        }

        @Override
        public boolean covered() {
            return connectView != null && connectView.getVisibility() == View.VISIBLE;
        }

        @Override
        public boolean tablet() {
            return isTablet();
        }

        @Override
        public void setImmersive(boolean on) {
            MainActivity.this.setImmersive(on);
        }

        @Override
        public boolean inPip() {
            return isInPictureInPictureMode() || android.os.SystemClock.elapsedRealtime() - pipLeftAt < 800;
        }
    });
    private ReaderOverlay reader;
    private WebView web;
    private WebView connectView;

    private String server;               // 正在用的地址 scheme://host:port（主地址或备用地址）
    private String primary;              // 这台电脑的主地址（连过的列表里记的是它）
    private boolean checking;            // 正在试哪个地址能连
    private boolean starting;            // 刚打开这台电脑，还没决定用哪个地址
    private volatile int searchRun;
    private double closedEarlyAt = -1;   // 换地址后网页还没接上就关掉的视频，见 PlayerOverlay.closedEarlyAt
    private long closedEarlyUntil;
    private String wantedPath = "/";     // 正在打开的那一页，没打开成功时重试还开它
    private long reopenedAt;
    private long checkedAt;
    private ConnectivityManager.NetworkCallback netCallback;
    private String connectMode = "pick"; // pick / offline / cert
    private String connectMessage = "";

    private View customView;
    private WebChromeClient.CustomViewCallback customCallback;
    private ValueCallback<Uri[]> fileCallback;
    private PermissionRequest pendingPermission;

    private AppLock lock;
    private LockView lockView;           // 锁屏，或者正在设置锁屏码
    private FrameLayout content;
    private long leftAt;                 // 离开 App 的时间，0 = 没离开过
    private long pickingAt;              // 刚打开了选文件、扫码，回来时不锁
    private boolean resumed;
    private boolean started;
    private boolean biometricAsked;      // 这次锁上后已经自动弹过指纹
    private android.os.CancellationSignal biometricPrompt;

    private int barColor;
    private boolean darkBars;
    private long lastBackAt;

    // ------------------------------------------------------------------ 生命周期

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);
        recordCrashes();
        store = new ServerStore(this);
        lock = new AppLock(this);
        if (BuildConfig.DEBUG) WebView.setWebContentsDebuggingEnabled(true);

        Window window = getWindow();
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false);
        } else {
            window.getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                    | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION);
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.setNavigationBarContrastEnforced(false);
            window.setStatusBarContrastEnforced(false);
        }

        content = new FrameLayout(this);
        root = new FrameLayout(this);
        content.addView(root, match());
        fullscreenHost = new FrameLayout(this);
        fullscreenHost.setBackgroundColor(Color.BLACK);
        fullscreenHost.setVisibility(View.GONE);
        content.addView(fullscreenHost, match());
        nativeLayer = new FrameLayout(this);
        content.addView(nativeLayer, match());
        setContentView(content);

        content.setOnApplyWindowInsetsListener((v, insets) -> {
            applyInsets(insets);
            return withoutKeyboard(insets);
        });

        boolean night = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        applyTheme(night ? Color.rgb(0x11, 0x11, 0x14) : Color.rgb(0xF5, 0xF5, 0xF7), night);

        createWebView();
        createConnectView();
        setupBack();
        if (lock.enabled()) showLock(LockView.UNLOCK);
        hideFromRecents();

        watchNetwork();
        String saved = store.current();
        if (saved != null) {
            start(saved);
        } else {
            showConnect("pick", "");
        }
    }

    @Override
    protected void onResume() {
        super.onResume();
        resumed = true;
        if (Build.VERSION.SDK_INT < 33) getWindow().clearFlags(WindowManager.LayoutParams.FLAG_SECURE);
        checkLock();
    }

    @Override
    protected void onPause() {
        super.onPause();
        resumed = false;
        // 旧系统没有单独的开关：离开时临时禁止截屏，最近任务里就看不到画面
        if (Build.VERSION.SDK_INT < 33 && lock.enabled() && lock.hideRecents() && !isInPictureInPictureMode()) {
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        }
        CookieManager.getInstance().flush();
        snapshotStorage();
    }

    @Override
    protected void onStart() {
        super.onStart();
        started = true;
        if (player != null) player.onHostResume();
        playerWindow.setActive(true);
        if (reader != null) reader.onHostResume();
        // 回到 App：主地址、备用地址哪个该用
        recheck(true);
    }

    @Override
    protected void onStop() {
        super.onStop();
        started = false;
        if (player != null) player.onHostPause(pipDismissed());
        playerWindow.setActive(false);
        leaveForLock();
    }

    private long pipLeftAt;

    /** 是用户把小窗关掉了，不是锁屏。各版本系统「退出小窗」和 onStop 的先后不一样，两种都认 */
    private boolean pipDismissed() {
        if (!((android.os.PowerManager) getSystemService(POWER_SERVICE)).isInteractive()) return false;
        return isInPictureInPictureMode() || android.os.SystemClock.elapsedRealtime() - pipLeftAt < 800;
    }

    @Override
    protected void onDestroy() {
        if (player != null) player.close(false);
        if (reader != null) reader.close();
        discoverRun.incrementAndGet();
        ui.removeCallbacks(networkRecheck);
        if (netCallback != null) {
            try {
                getSystemService(ConnectivityManager.class).unregisterNetworkCallback(netCallback);
            } catch (Exception ignored) {
            }
        }
        io.shutdownNow();
        if (web != null) web.destroy();
        if (connectView != null) connectView.destroy();
        super.onDestroy();
    }

    private static FrameLayout.LayoutParams match() {
        return new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
    }

    private boolean isTablet() {
        return getResources().getConfiguration().smallestScreenWidthDp >= 600;
    }

    /** 闪退时记下原因，下次打开在连接页显示，方便排查（只存在本机）。 */
    private void recordCrashes() {
        final Thread.UncaughtExceptionHandler previous = Thread.getDefaultUncaughtExceptionHandler();
        if (previous instanceof CrashRecorder) return;
        Thread.setDefaultUncaughtExceptionHandler(new CrashRecorder(getApplicationContext(), previous));
    }

    private static final class CrashRecorder implements Thread.UncaughtExceptionHandler {
        private final android.content.Context context;
        private final Thread.UncaughtExceptionHandler next;

        CrashRecorder(android.content.Context context, Thread.UncaughtExceptionHandler next) {
            this.context = context;
            this.next = next;
        }

        @Override
        public void uncaughtException(Thread thread, Throwable error) {
            try {
                java.io.StringWriter text = new java.io.StringWriter();
                error.printStackTrace(new java.io.PrintWriter(text));
                String trace = text.toString();
                context.getSharedPreferences("crash", MODE_PRIVATE).edit()
                        .putString("trace", trace.substring(0, Math.min(trace.length(), 3000)))
                        .putLong("time", System.currentTimeMillis()).commit();
            } catch (Throwable ignored) {
            }
            if (next != null) next.uncaughtException(thread, error);
        }
    }

    /** 一天内的闪退原因，没有返回空串。 */
    private String lastCrash() {
        long dayAgo = System.currentTimeMillis() - 24L * 3600 * 1000;
        android.content.SharedPreferences crash = getSharedPreferences("crash", MODE_PRIVATE);
        if (crash.getLong("time", 0) > dayAgo) return crash.getString("trace", "");
        // 系统相机等原生代码崩溃不会走上面的记录，问系统要
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                android.app.ActivityManager am = (android.app.ActivityManager) getSystemService(ACTIVITY_SERVICE);
                for (android.app.ApplicationExitInfo info : am.getHistoricalProcessExitReasons(getPackageName(), 0, 3)) {
                    int reason = info.getReason();
                    if (info.getTimestamp() > dayAgo && (reason == android.app.ApplicationExitInfo.REASON_CRASH
                            || reason == android.app.ApplicationExitInfo.REASON_CRASH_NATIVE
                            || reason == android.app.ApplicationExitInfo.REASON_ANR)) {
                        return new java.text.SimpleDateFormat("HH:mm", java.util.Locale.US).format(info.getTimestamp())
                                + " reason=" + reason + " " + info.getDescription();
                    }
                }
            } catch (Exception ignored) {
            }
        }
        return "";
    }

    private String appVersion() {
        try {
            PackageInfo info = getPackageManager().getPackageInfo(getPackageName(), 0);
            return info.versionName;
        } catch (Exception e) {
            return "1.0";
        }
    }

    // ------------------------------------------------------------------ 系统栏

    /** 网页自己让开键盘（不压缩网页，壁纸和侧边栏不跟着抬）。网页打开后告诉这边；旧版网页不支持，照旧压缩。 */
    private boolean keyboardOverlay;
    private int keyboardSent;

    private boolean overlaysKeyboard() {
        return keyboardOverlay && connectView != null && connectView.getVisibility() != View.VISIBLE;
    }

    /** 自己处理键盘时，不让网页再收到一遍（新版 WebView 收到会自己缩） */
    private WindowInsets withoutKeyboard(WindowInsets insets) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R || !overlaysKeyboard()) return insets;
        return new WindowInsets.Builder(insets).setInsets(WindowInsets.Type.ime(), android.graphics.Insets.NONE).build();
    }

    private void sendKeyboard(int px) {
        if (px == keyboardSent || web == null) return;
        keyboardSent = px;
        float css = px / getResources().getDisplayMetrics().density;
        web.evaluateJavascript("window.__ulwKeyboard&&__ulwKeyboard(" + css + ")", null);
    }

    @SuppressWarnings("deprecation")
    private void applyInsets(WindowInsets insets) {
        int keyboard;
        int left;
        int top;
        int right;
        int bottom;
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            android.graphics.Insets bars = insets.getInsets(WindowInsets.Type.systemBars() | WindowInsets.Type.displayCutout());
            android.graphics.Insets ime = insets.getInsets(WindowInsets.Type.ime());
            left = bars.left;
            top = bars.top;
            right = bars.right;
            bottom = bars.bottom;
            keyboard = Math.max(0, ime.bottom - bars.bottom);
        } else {
            left = insets.getSystemWindowInsetLeft();
            top = insets.getSystemWindowInsetTop();
            right = insets.getSystemWindowInsetRight();
            bottom = Math.min(insets.getSystemWindowInsetBottom(), insets.getStableInsetBottom());
            keyboard = insets.getSystemWindowInsetBottom() - bottom;
        }
        boolean overlay = overlaysKeyboard();
        root.setPadding(left, top, right, overlay ? bottom : bottom + keyboard);
        sendKeyboard(overlay ? keyboard : 0);
    }

    /** 状态栏 / 导航栏区域用网页背景色，图标深浅跟着主题。 */
    @SuppressWarnings("deprecation")
    private void applyTheme(int color, boolean dark) {
        barColor = color;
        darkBars = dark;
        if (lockView != null) lockView.setDark(dark);
        root.setBackgroundColor(color);
        getWindow().getDecorView().setBackgroundColor(color);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            WindowInsetsController controller = getWindow().getInsetsController();
            if (controller != null) {
                int mask = WindowInsetsController.APPEARANCE_LIGHT_STATUS_BARS
                        | WindowInsetsController.APPEARANCE_LIGHT_NAVIGATION_BARS;
                controller.setSystemBarsAppearance(dark ? 0 : mask, mask);
            }
        } else {
            View decor = getWindow().getDecorView();
            int flags = decor.getSystemUiVisibility();
            int light = View.SYSTEM_UI_FLAG_LIGHT_STATUS_BAR | View.SYSTEM_UI_FLAG_LIGHT_NAVIGATION_BAR;
            decor.setSystemUiVisibility(dark ? flags & ~light : flags | light);
        }
    }

    @SuppressWarnings("deprecation")
    private void setSystemBarsHidden(boolean on) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            WindowInsetsController controller = getWindow().getInsetsController();
            if (controller == null) return;
            if (on) {
                controller.setSystemBarsBehavior(WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE);
                controller.hide(WindowInsets.Type.systemBars());
            } else {
                controller.show(WindowInsets.Type.systemBars());
            }
        } else {
            int base = View.SYSTEM_UI_FLAG_LAYOUT_STABLE | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN
                    | View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION;
            int flags = on ? base | View.SYSTEM_UI_FLAG_FULLSCREEN | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION
                    | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY : base;
            getWindow().getDecorView().setSystemUiVisibility(flags);
            if (!on) applyTheme(barColor, darkBars);
        }
    }

    private static int parseColor(String value, int fallback) {
        if (value == null) return fallback;
        String v = value.trim();
        try {
            if (v.startsWith("#")) return Color.parseColor(v);
            if (v.startsWith("rgb")) {
                String[] parts = v.substring(v.indexOf('(') + 1, v.indexOf(')')).split("[,\\s/]+");
                return Color.rgb(Math.round(Float.parseFloat(parts[0])), Math.round(Float.parseFloat(parts[1])),
                        Math.round(Float.parseFloat(parts[2])));
            }
        } catch (Exception ignored) {
        }
        return fallback;
    }

    // ------------------------------------------------------------------ 电脑网页

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    private void createWebView() {
        if (web != null) {
            root.removeView(web);
            web.destroy();
        }
        web = new WebView(this);
        web.setBackgroundColor(Color.TRANSPARENT);
        web.setOverScrollMode(View.OVER_SCROLL_NEVER);
        WebSettings s = web.getSettings();
        s.setJavaScriptEnabled(true);
        s.setDomStorageEnabled(true);
        s.setDatabaseEnabled(true);
        s.setMediaPlaybackRequiresUserGesture(false);
        s.setMixedContentMode(WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE);
        s.setTextZoom(100);
        s.setSupportZoom(false);
        s.setBuiltInZoomControls(false);
        s.setDisplayZoomControls(false);
        s.setUseWideViewPort(true);
        s.setLoadWithOverviewMode(false);
        s.setAllowFileAccess(false);
        s.setAllowContentAccess(false);
        s.setUserAgentString(s.getUserAgentString() + " UltimateAndroid/" + appVersion()
                + (isTablet() ? " UltimateTablet" : ""));
        CookieManager cookies = CookieManager.getInstance();
        cookies.setAcceptCookie(true);
        cookies.setAcceptThirdPartyCookies(web, true);

        web.addJavascriptInterface(new PageBridge(), "UltimateAndroid");
        web.setWebViewClient(new PageClient());
        web.setWebChromeClient(new PageChrome());
        web.setDownloadListener((url, userAgent, disposition, mime, length) -> {
            // blob: 下载由网页端脚本读出内容后交给 UltimateAndroid.saveFile
            if (url != null && (url.startsWith("http://") || url.startsWith("https://"))) {
                download(url, userAgent, disposition, mime);
            }
        });
        root.addView(web, 0, match());
        // 网页滚动时窗口里的播放器跟着缩小、停住；系统栏出现 / 收起、转屏后网页的位置会变，也要重摆
        web.setOnScrollChangeListener((v, x, y, ox, oy) -> playerWindow.follow());
        web.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
            if (l != ol || t != ot || r != or || b != ob) ui.post(playerWindow::place);
        });
    }

    private void loadServer(String origin) {
        loadServer(origin, "/");
    }

    private void loadServer(String origin, String path) {
        server = ServerStore.origin(origin);
        store.setActive(server);
        hideConnect();
        wantedPath = path == null ? "/" : path;
        keyboardOverlay = false;
        web.loadUrl(server + wantedPath);
    }

    // ------------------------------------------------------------------ 主地址、备用地址

    /** 打开一台电脑：有备用地址时两个一起试，主地址能连就用主地址，不然用备用地址。 */
    private void start(String origin) {
        start(origin, "/");
    }

    private void start(String origin, String path) {
        primary = ServerStore.origin(origin);
        final String main = primary;
        final String backup = store.backup(main);
        if (backup == null) {
            loadServer(main, path);
            return;
        }
        server = main;
        starting = true;
        io.execute(() -> {
            String chosen = firstReachable(main, backup, 1200, 6000, () -> false);
            final String target = chosen == null ? main : chosen;
            ui.post(() -> {
                starting = false;
                checkedAt = android.os.SystemClock.elapsedRealtime();
                if (!ServerStore.sameOrigin(main, primary)) return;
                // 上次在另一个地址上登录的：把登录状态带过来
                String last = store.active();
                if (ServerStore.sameOrigin(last, main) || ServerStore.sameOrigin(last, backup)) {
                    carryCookies(last, target);
                    // 网页设置也带过来（上次离开时记下的）
                    if (!ServerStore.sameOrigin(last, target)) pendingStorage = getPreferences(MODE_PRIVATE).getString("webStorage", null);
                }
                loadServer(target, path);
            });
        });
    }

    /** 是那台电脑上的 Ultimate，而且证书和记下的一样。 */
    private boolean reachable(String origin, int timeoutMs) {
        Net.Probe probe = Net.probe(origin, timeoutMs);
        return probe.ok && java.util.Objects.equals(probe.fingerprint, store.pin(origin));
    }

    /**
     * 两个地址一起试，哪个先通用哪个；都通时用 preferred（other 先通的话再等它 graceMs）。
     * 刚换网络时组网、路由往往还没接通，发出去的连接会石沉大海：每隔一两秒重新试一次，不等前一次超时。
     * patienceMs 内都连不上返回 null。
     */
    private String firstReachable(String preferred, String other, long graceMs, long patienceMs, java.util.function.BooleanSupplier stale) {
        java.util.concurrent.LinkedBlockingQueue<String> answers = new java.util.concurrent.LinkedBlockingQueue<>();
        long began = android.os.SystemClock.elapsedRealtime();
        long next = began;
        long useOther = Long.MAX_VALUE;
        int tries = 0;
        while (!stale.getAsBoolean()) {
            long now = android.os.SystemClock.elapsedRealtime();
            if (now >= useOther) return other;
            if (now - began >= patienceMs) return null;
            if (now >= next) {
                for (String origin : new String[]{preferred, other}) {
                    io.execute(() -> {
                        if (reachable(origin, 4000)) answers.offer(origin);
                    });
                }
                next = now + (++tries < 6 ? 1000 : 3000);
            }
            String answer;
            try {
                // 最多等半秒就看一眼有没有作废
                long wait = Math.min(Math.min(next, useOther) - now, 500);
                answer = answers.poll(Math.max(wait, 1), java.util.concurrent.TimeUnit.MILLISECONDS);
            } catch (InterruptedException e) {
                return null;
            }
            if (preferred.equals(answer)) return preferred;
            if (answer != null && useOther == Long.MAX_VALUE) useOther = android.os.SystemClock.elapsedRealtime() + graceMs;
        }
        return null;
    }

    private void recheck(boolean returnToPrimary) {
        recheck(returnToPrimary, false);
    }

    /**
     * 看正在用的地址还通不通，不通就换另一个能连的。
     * returnToPrimary：在用备用地址时，主地址又能连了就换回去（不在看视频、漫画时）。
     * restart：刚换了网络，正在试的作废，马上重新试。
     */
    private void recheck(boolean returnToPrimary, boolean restart) {
        final String main = primary;
        final String backup = store.backup(main);
        final String active = server;
        if (main == null || backup == null || active == null || isDestroyed()) return;
        // 用户在连接页自己选电脑时不插手
        if (connectView.getVisibility() == View.VISIBLE && !"offline".equals(connectMode)) return;
        if (starting || (!restart && (checking || android.os.SystemClock.elapsedRealtime() - checkedAt < 5000))) return;
        checking = true;
        final int run = ++searchRun;
        final boolean onMain = ServerStore.sameOrigin(active, main);
        final boolean back = returnToPrimary && player == null && reader == null && !onMain;
        final String other = onMain ? backup : main;
        io.execute(() -> {
            final String chosen = back
                    ? firstReachable(main, active, 4000, 30_000, () -> run != searchRun)
                    : firstReachable(active, other, 800, 30_000, () -> run != searchRun);
            ui.post(() -> {
                if (run != searchRun) return;
                checking = false;
                checkedAt = android.os.SystemClock.elapsedRealtime();
                if (chosen == null) return;
                if (ServerStore.sameOrigin(chosen, active)) {
                    // 网页没打开、地址其实连得上（网络刚接通时常见）：再开一次
                    long now = android.os.SystemClock.elapsedRealtime();
                    if (connectView.getVisibility() == View.VISIBLE && "offline".equals(connectMode)
                            && ServerStore.sameOrigin(active, server) && now - reopenedAt > 10_000) {
                        reopenedAt = now;
                        loadServer(server, wantedPath);
                    }
                    return;
                }
                // 等的时候点开了视频、漫画：不为了换回主地址打断
                if (back && (player != null || reader != null)) return;
                if (ServerStore.sameOrigin(active, server) && ServerStore.sameOrigin(main, primary)) switchTo(chosen);
            });
        });
    }

    /** 网页设置，再加上现在这页的上一页（换地址后网页没有历史，返回时用） */
    private static final String STORAGE_DUMP = "JSON.stringify(Object.assign({}, localStorage, {'ulw.switch.back':String((history.state||{}).back||'')}))";
    /** 换了地址：旧地址的网页历史已经打不开，新页面开好后清掉 */
    private boolean dropHistory;
    /** 换了地址后要写进新地址网页的设置（localStorage 按地址分开存） */
    private String pendingStorage;
    private int switchRun;

    /**
     * 换到同一台电脑的另一个地址：网页接着开原来那一页，网页设置、登录状态带过去；
     * 在放的视频换成新地址接着放，在看的漫画在新地址接着看。
     */
    private void switchTo(String origin) {
        final String from = server;
        final String to = ServerStore.origin(origin);
        final String path = currentPath();
        final int run = ++switchRun;
        final boolean[] done = {false};
        android.webkit.ValueCallback<String> go = value -> {
            if (done[0] || run != switchRun || isDestroyed()) return;
            done[0] = true;
            finishSwitch(from, to, path, value);
        };
        if (web == null) {
            go.onReceiveValue(null);
            return;
        }
        // 网页已经打开着，断网也取得到它的设置
        web.evaluateJavascript(STORAGE_DUMP, go);
        ui.postDelayed(() -> go.onReceiveValue(null), 1500);
    }

    private void finishSwitch(String from, String to, String path, String dump) {
        String json = jsString(dump);
        if (json != null) {
            pendingStorage = json;
            getPreferences(MODE_PRIVATE).edit().putString("webStorage", json).apply();
        } else {
            pendingStorage = getPreferences(MODE_PRIVATE).getString("webStorage", null);
        }
        String resume = path;
        if (player != null) {
            if (player.retarget(from, to)) {
                resume = withAutoplay(withEpisode(path, player.episodeInAddress()));
                playerWindow.forgetSlot();
            }
            else player.close(false);
        }
        String readerId = null;
        int readerPage = 0;
        boolean readerPreview = false;
        if (reader != null) {
            readerId = reader.comicId();
            readerPage = reader.currentPage();
            readerPreview = reader.isPreview();
            reader.close();
        }
        carryCookies(from, to);
        dropHistory = true;
        loadServer(to, resume);
        if (readerId != null && player == null) {
            reader = new ReaderOverlay(this, readerId, readerPage, readerPreview);
            showOverlay(reader);
            if (keepAwake) getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        }
    }

    /** evaluateJavascript 给的是 JSON 字符串字面量；取出里面的对象文本，不是对象返回 null */
    private static String jsString(String value) {
        if (value == null || !value.startsWith("\"")) return null;
        try {
            String text = new JSONArray("[" + value + "]").getString(0);
            return text.startsWith("{") && text.length() > 2 ? text : null;
        } catch (Exception e) {
            return null;
        }
    }

    /** 看的时候换过集：网址里还是一开始那一集，换成正在放的 */
    private static String withEpisode(String path, String episode) {
        if (path == null || episode == null || !episode.matches("\\d+")) return path;
        Uri uri = Uri.parse(path);
        Uri.Builder next = uri.buildUpon().clearQuery();
        for (String key : uri.getQueryParameterNames()) {
            if ("ep".equals(key)) continue;
            for (String value : uri.getQueryParameters(key)) next.appendQueryParameter(key, value);
        }
        return next.appendQueryParameter("ep", episode).build().toString();
    }

    /** 在放视频时换地址：新地址的网页打开后接着放 */
    private static String withAutoplay(String path) {
        if (path == null || path.contains("autoplay=1")) return path;
        int hash = path.indexOf('#');
        String head = hash < 0 ? path : path.substring(0, hash);
        String tail = hash < 0 ? "" : path.substring(hash);
        return head + (head.contains("?") ? "&" : "?") + "autoplay=1" + tail;
    }

    /** 记下网页现在的设置：下次换地址时网页已经打不开也有得用 */
    private void snapshotStorage() {
        if (web == null || server == null || !ServerStore.sameOrigin(web.getUrl(), server)) return;
        web.evaluateJavascript(STORAGE_DUMP, value -> {
            String json = jsString(value);
            if (json != null) getPreferences(MODE_PRIVATE).edit().putString("webStorage", json).apply();
        });
    }

    /** 同一台电脑的另一个地址：把网页的登录状态（cookie）复制过去，不用再登录一次。 */
    private void carryCookies(String from, String to) {
        if (from == null || to == null || ServerStore.sameOrigin(from, to)) return;
        String fromHost = Uri.parse(from).getHost();
        String toHost = Uri.parse(to).getHost();
        if (fromHost == null || toHost == null || fromHost.equalsIgnoreCase(toHost)) return;
        CookieManager cookies = CookieManager.getInstance();
        String all = cookies.getCookie(from);
        if (all == null || all.isEmpty()) return;
        String secure = to.startsWith("https:") ? "; Secure" : "";
        for (String part : all.split(";")) {
            String pair = part.trim();
            if (pair.indexOf('=') <= 0) continue;
            cookies.setCookie(to, pair + "; Path=/" + secure);
        }
        cookies.flush();
    }

    private String currentPath() {
        String url = web == null ? null : web.getUrl();
        if (url == null || server == null || !ServerStore.sameOrigin(url, server)) return "/";
        Uri uri = Uri.parse(url);
        String path = uri.getEncodedPath();
        if (path == null || path.isEmpty()) path = "/";
        if (uri.getEncodedQuery() != null) path += "?" + uri.getEncodedQuery();
        if (uri.getEncodedFragment() != null) path += "#" + uri.getEncodedFragment();
        return path;
    }

    private final Runnable networkRecheck = () -> {
        checkedAt = 0;
        recheck(true, true);
    };

    /** 换了网络（出门、回家、Wi-Fi 和移动数据切换）：看看现在该用哪个地址。 */
    private void watchNetwork() {
        ConnectivityManager cm = getSystemService(ConnectivityManager.class);
        if (cm == null) return;
        netCallback = new ConnectivityManager.NetworkCallback() {
            // 注册时会先报一次现在的网络，不算换了网络
            private volatile boolean first = true;

            @Override
            public void onAvailable(android.net.Network network) {
                if (first) {
                    first = false;
                    return;
                }
                changed();
            }

            @Override
            public void onLost(android.net.Network network) {
                changed();
            }

            private void changed() {
                // 换网络时会连着报好几次，合成一次
                ui.removeCallbacks(networkRecheck);
                ui.postDelayed(networkRecheck, 300);
            }
        };
        try {
            cm.registerDefaultNetworkCallback(netCallback);
        } catch (Exception e) {
            netCallback = null;
        }
    }

    /** 备用地址变了：正在用的备用地址被去掉或改掉了就回到主地址。 */
    private void afterBackupChanged(String main) {
        if (!ServerStore.sameOrigin(main, primary) || server == null || ServerStore.sameOrigin(server, primary)) return;
        String backup = store.backup(primary);
        if (backup != null && ServerStore.sameOrigin(backup, server)) return;
        String path = currentPath();
        server = primary;
        web.loadUrl(server + path);
    }

    /** 电脑二维码里 #also= 后面的第一个地址（组网、外网）。 */
    private static String alsoAddress(String input) {
        if (input == null) return null;
        int at = input.indexOf("#also=");
        if (at < 0) return null;
        for (String part : input.substring(at + 6).split(",")) {
            if (!part.trim().isEmpty()) return part.trim();
        }
        return null;
    }

    /** 备用地址的候选：没写协议先用主地址的协议，没写端口用主地址的端口。 */
    private List<String> backupCandidates(String main, String input) {
        List<String> out = new ArrayList<>();
        if (input.matches("(?i)^https?://.*")) {
            String origin = ServerStore.origin(input);
            if (origin != null) out.add(origin);
            return out;
        }
        Uri mainUri = Uri.parse(main);
        String hostPort = input.split("[/?#]")[0];
        boolean hasPort = hostPort.startsWith("[") ? hostPort.contains("]:") : hostPort.contains(":");
        if (!hasPort && mainUri.getPort() > 0) hostPort = hostPort + ":" + mainUri.getPort();
        String first = mainUri.getScheme();
        String second = "https".equals(first) ? "http" : "https";
        for (String scheme : new String[]{first, second}) {
            String origin = ServerStore.origin(scheme + "://" + hostPort);
            if (origin != null) out.add(origin);
        }
        return out;
    }

    /** 给一台电脑设置备用地址：能连上就记下证书；现在连不上也先存着，证书按主地址的认（同一台电脑同一张证书）。 */
    private void saveBackup(String primaryUrl, String input) {
        final String main = ServerStore.origin(primaryUrl);
        if (main == null) return;
        final String text = input == null ? "" : input.trim();
        if (text.isEmpty()) {
            store.setBackup(main, null, null);
            afterBackupChanged(main);
            connectJs("onBackupDone", "");
            return;
        }
        final List<String> list = backupCandidates(main, text);
        if (list.isEmpty()) {
            connectJs("onBackupFail", "地址不对");
            return;
        }
        io.execute(() -> {
            for (String url : list) {
                Net.Probe probe = Net.probe(url, 4000);
                if (!probe.ok) continue;
                if (ServerStore.sameOrigin(probe.url, main)) {
                    connectJs("onBackupFail", "这就是主地址");
                    return;
                }
                store.setBackup(main, probe.url, probe.fingerprint);
                ui.post(() -> afterBackupChanged(main));
                connectJs("onBackupDone", "");
                return;
            }
            String guess = list.get(0);
            if (ServerStore.sameOrigin(guess, main)) {
                connectJs("onBackupFail", "这就是主地址");
                return;
            }
            store.setBackup(main, guess, guess.startsWith("https:") ? store.pin(main) : null);
            ui.post(() -> afterBackupChanged(main));
            connectJs("onBackupDone", "现在连不上 " + text + "，先存着了：到时按主地址的证书来认。");
        });
    }

    private final class PageClient extends WebViewClient {
        @Override
        public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
            if (!request.isForMainFrame()) return false;
            String url = request.getUrl().toString();
            if (server != null && ServerStore.sameOrigin(url, server)) return false;
            openExternal(url);
            return true;
        }

        @Override
        public void onReceivedSslError(WebView view, SslErrorHandler handler, SslError error) {
            if (server != null && ServerStore.sameOrigin(error.getUrl(), server)) {
                String pin = store.pin(server);
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    String fingerprint = null;
                    try {
                        X509Certificate cert = error.getCertificate().getX509Certificate();
                        if (cert != null) fingerprint = Net.sha256(cert.getEncoded());
                    } catch (Exception ignored) {
                    }
                    if (pin != null && pin.equals(fingerprint)) {
                        handler.proceed();
                        return;
                    }
                    handler.cancel();
                    if (ServerStore.sameOrigin(error.getUrl(), server)) {
                        showConnect("cert", "电脑的证书和第一次连接时不一样。如果是你在电脑上重新生成了证书，点「重新信任」；否则可能有人冒充你的电脑。");
                    }
                    return;
                }
                // Android 9 及以下拿不到证书内容，只能按「连过的地址」放行
                if (pin != null) {
                    handler.proceed();
                    return;
                }
            }
            handler.cancel();
        }

        @Override
        public void onPageFinished(WebView view, String url) {
            if (server == null || !ServerStore.sameOrigin(url, server)) return;
            if (dropHistory) {
                dropHistory = false;
                view.clearHistory();
            }
            if (pendingStorage == null) return;
            String json = pendingStorage;
            pendingStorage = null;
            // 刚换了地址：把原来地址上的网页设置写进来，有变化就重开一次让网页用上
            view.evaluateJavascript("(function(d){var c=0;try{for(var k in d){if(k==='ulw.switch.back'){sessionStorage.setItem(k,d[k]);continue}if(typeof d[k]==='string'&&localStorage.getItem(k)!==d[k]){"
                    + "localStorage.setItem(k,d[k]);c++}}}catch(e){}return c})(" + json + ")", changed -> {
                if (changed != null && !"0".equals(changed) && !"null".equals(changed)) view.reload();
            });
        }

        @Override
        public void onReceivedError(WebView view, WebResourceRequest request, WebResourceError error) {
            if (!request.isForMainFrame()) return;
            if (!"cert".equals(connectMode) || connectView.getVisibility() != View.VISIBLE) {
                showConnect("offline", String.valueOf(error.getDescription()));
                // 有备用地址：试试另一个，能连就换过去
                checkedAt = 0;
                recheck(false);
            }
        }

        @Override
        public boolean onRenderProcessGone(WebView view, android.webkit.RenderProcessGoneDetail detail) {
            // 网页进程被系统回收（内存紧张时常见）：重建 WebView 再打开
            if (view == web) {
                exitFullscreen();
                // 窗口所在的那一页没了
                if (player != null && !playerWindow.isFull()) player.close(false);
                else playerWindow.forgetSlot();
                createWebView();
                if (server != null) web.loadUrl(server + "/");
            } else {
                createConnectView();
            }
            return true;
        }
    }

    private final class PageChrome extends WebChromeClient {
        @Override
        public void onShowCustomView(View view, CustomViewCallback callback) {
            if (customView != null) {
                callback.onCustomViewHidden();
                return;
            }
            customView = view;
            customCallback = callback;
            fullscreenHost.addView(view, match());
            fullscreenHost.setVisibility(View.VISIBLE);
            setSystemBarsHidden(true);
            getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            if (!isTablet() && !orientationByPage) {
                // 手机上全屏的是横版视频就转横屏；阅读器全屏保持当前方向
                web.evaluateJavascript("(function(){var e=document.fullscreenElement;"
                        + "var v=e&&(e.tagName==='VIDEO'?e:e.querySelector('video'));"
                        + "return v&&v.videoWidth>v.videoHeight*1.1?'landscape':'';})()", value -> {
                    if (customView != null && value != null && value.contains("landscape")) {
                        setRequestedOrientation(android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE);
                    }
                });
            }
        }

        @Override
        public void onHideCustomView() {
            exitFullscreenViews();
        }

        @Override
        public Bitmap getDefaultVideoPoster() {
            // 默认是一个灰底播放图标，换成透明
            return Bitmap.createBitmap(1, 1, Bitmap.Config.ARGB_8888);
        }

        @Override
        public boolean onShowFileChooser(WebView view, ValueCallback<Uri[]> callback, FileChooserParams params) {
            if (fileCallback != null) fileCallback.onReceiveValue(null);
            fileCallback = callback;
            Intent intent = params.createIntent();
            if (params.getMode() == FileChooserParams.MODE_OPEN_MULTIPLE) {
                intent.putExtra(Intent.EXTRA_ALLOW_MULTIPLE, true);
            }
            try {
                startActivityForResult(Intent.createChooser(intent, null), REQ_FILE);
                return true;
            } catch (ActivityNotFoundException e) {
                fileCallback = null;
                toast("没有可以选择文件的应用");
                return false;
            }
        }

        @Override
        public void onPermissionRequest(PermissionRequest request) {
            boolean ours = server != null && ServerStore.sameOrigin(request.getOrigin().toString(), server);
            boolean wantsCamera = false;
            for (String resource : request.getResources()) {
                if (PermissionRequest.RESOURCE_VIDEO_CAPTURE.equals(resource)) wantsCamera = true;
            }
            if (!ours || !wantsCamera) {
                request.deny();
                return;
            }
            if (checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED) {
                request.grant(new String[]{PermissionRequest.RESOURCE_VIDEO_CAPTURE});
            } else {
                pendingPermission = request;
                requestPermissions(new String[]{Manifest.permission.CAMERA}, REQ_CAMERA);
            }
        }
    }

    private void exitFullscreen() {
        if (customCallback != null) {
            customCallback.onCustomViewHidden();
        }
        exitFullscreenViews();
    }

    private void exitFullscreenViews() {
        if (customView == null) return;
        fullscreenHost.removeView(customView);
        fullscreenHost.setVisibility(View.GONE);
        customView = null;
        customCallback = null;
        setSystemBarsHidden(false);
        getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        orientationByPage = false;
        setRequestedOrientation(android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED);
        if (keepAwake) getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    }

    private boolean keepAwake;
    private volatile boolean volumeKeys;

    /** 电脑网页里能调用的接口（window.UltimateAndroid）。 */
    private final class PageBridge {
        @JavascriptInterface
        public void setTheme(String mode, String color) {
            boolean dark = "dark".equals(mode);
            int parsed = parseColor(color, dark ? Color.rgb(0x11, 0x11, 0x14) : Color.rgb(0xF5, 0xF5, 0xF7));
            ui.post(() -> applyTheme(parsed, dark));
        }

        /** 网页会自己让开键盘 */
        @JavascriptInterface
        public void keyboardOverlay(boolean on) {
            ui.post(() -> {
                keyboardOverlay = on;
                keyboardSent = 0;
                root.requestApplyInsets();
            });
        }

        @JavascriptInterface
        public void keepScreenOn(boolean on) {
            ui.post(() -> {
                keepAwake = on;
                if (on) getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
                else if (customView == null) getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            });
        }

        /** 漫画阅读器打开且用户开启了「音量键翻页」时为 true。 */
        @JavascriptInterface
        public void setVolumeKeys(boolean on) {
            volumeKeys = on;
        }

        /** 网页的接口连不上电脑：看要不要换到另一个地址。 */
        @JavascriptInterface
        public void netDown() {
            ui.post(() -> recheck(false));
        }

        @JavascriptInterface
        public void openConnect() {
            ui.post(() -> showConnect("pick", ""));
        }

        @JavascriptInterface
        public String info() {
            try {
                JSONObject out = new JSONObject();
                out.put("version", appVersion());
                out.put("server", server);
                out.put("tablet", isTablet());
                return out.toString();
            } catch (Exception e) {
                return "{}";
            }
        }

        @JavascriptInterface
        public void saveFile(String name, String mime, String base64) {
            io.execute(() -> {
                try {
                    byte[] data = Base64.decode(base64, Base64.DEFAULT);
                    String where = FileSaver.save(MainActivity.this, name, mime,
                            new ByteArrayInputStream(data), data.length, null);
                    toast("已保存到 " + where);
                } catch (Exception e) {
                    toast("保存失败：" + e.getMessage());
                }
            });
        }

        @JavascriptInterface
        public void openExternal(String url) {
            ui.post(() -> MainActivity.this.openExternal(url));
        }

        // ---- 播放器手势：亮度（只影响本应用窗口）、系统媒体音量、屏幕方向、画中画

        @JavascriptInterface
        public float getBrightness() {
            float value = getWindow().getAttributes().screenBrightness;
            if (value >= 0) return value;
            try {
                int system = android.provider.Settings.System.getInt(getContentResolver(),
                        android.provider.Settings.System.SCREEN_BRIGHTNESS);
                return Math.max(0f, Math.min(1f, system / 255f));
            } catch (Exception e) {
                return 0.5f;
            }
        }

        @JavascriptInterface
        public void setBrightness(float value) {
            ui.post(() -> {
                WindowManager.LayoutParams lp = getWindow().getAttributes();
                // 负数 = 交回系统自动亮度
                lp.screenBrightness = value < 0 ? WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
                        : Math.max(0.01f, Math.min(1f, value));
                getWindow().setAttributes(lp);
            });
        }

        /** 本应用累计下载字节数（播放器据此算网速）；系统不支持时返回 -1。 */
        @JavascriptInterface
        public double getRxBytes() {
            return android.net.TrafficStats.getUidRxBytes(android.os.Process.myUid());
        }

        @JavascriptInterface
        public float getVolume() {
            android.media.AudioManager am = (android.media.AudioManager) getSystemService(AUDIO_SERVICE);
            int max = am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC);
            return max <= 0 ? 0f : am.getStreamVolume(android.media.AudioManager.STREAM_MUSIC) / (float) max;
        }

        @JavascriptInterface
        public void setVolume(float value) {
            android.media.AudioManager am = (android.media.AudioManager) getSystemService(AUDIO_SERVICE);
            int max = am.getStreamMaxVolume(android.media.AudioManager.STREAM_MUSIC);
            int target = Math.round(Math.max(0f, Math.min(1f, value)) * max);
            try {
                am.setStreamVolume(android.media.AudioManager.STREAM_MUSIC, target, 0);
            } catch (SecurityException ignored) {
                // 勿扰模式下可能不允许改
            }
        }

        /** landscape / portrait / auto */
        @JavascriptInterface
        public void setOrientation(String mode) {
            ui.post(() -> {
                int value = "landscape".equals(mode) ? android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                        : "portrait".equals(mode) ? android.content.pm.ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT
                        : android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED;
                orientationByPage = !"auto".equals(mode);
                setRequestedOrientation(value);
            });
        }

        @JavascriptInterface
        public String getOrientation() {
            return getResources().getConfiguration().orientation == Configuration.ORIENTATION_LANDSCAPE
                    ? "landscape" : "portrait";
        }

        @JavascriptInterface
        public void setVideoSize(int width, int height) {
            if (width > 0 && height > 0) {
                videoWidth = width;
                videoHeight = height;
            }
        }

        @JavascriptInterface
        public boolean pipSupported() {
            return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                    && getPackageManager().hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE);
        }

        @JavascriptInterface
        public void enterPip() {
            ui.post(MainActivity.this::enterPip);
        }

        /** 从当前连接的电脑下载新版安装包并调起系统安装；只接受本机接口路径，进度用 app.update 通知网页 */
        @JavascriptInterface
        public void installUpdate(String path) {
            String origin = server;
            if (origin == null || path == null || !path.startsWith("/api/")) return;
            io.execute(() -> AppUpdater.run(MainActivity.this, origin + path, store.pin(origin)));
        }

        /** 锁屏码的设置项：state 只查，其他的改；返回最新状态，之后有变化用 ulw-lock-state 通知网页 */
        @JavascriptInterface
        public String lock(String json) {
            try {
                JSONObject data = new JSONObject(json);
                String type = data.optString("type");
                if ("timeout".equals(type)) lock.setTimeout(data.optInt("value"));
                else if ("biometric".equals(type)) lock.setBiometric(data.optBoolean("value"));
                else if ("hideRecents".equals(type)) {
                    lock.setHideRecents(data.optBoolean("value"));
                    ui.post(MainActivity.this::hideFromRecents);
                } else if ("hideMedia".equals(type)) {
                    lock.setHideMedia(data.optBoolean("value"));
                    ui.post(PlaybackSession::refresh);
                } else if (!"state".equals(type)) ui.post(() -> onLockAction(type));
            } catch (Exception ignored) {
            }
            return lock.state();
        }

        /** 外壳带的原生能力：player = 原生播放器，window = 它能放在详情页的窗口里、往下滚时缩小（0.99.12 的 inline 不会缩小，不再用），reader = 原生漫画查看器 */
        @JavascriptInterface
        public String features() {
            return "player,window,reader";
        }

        /** 网页发给原生播放器 / 查看器的消息 {type, ...} */
        @JavascriptInterface
        public void post(String json) {
            final JSONObject data;
            try {
                data = new JSONObject(json);
            } catch (Exception e) {
                return;
            }
            ui.post(() -> handleNative(data));
        }
    }

    // ------------------------------------------------------------------ 原生播放器 / 查看器

    private void handleNative(JSONObject data) {
        String type = data.optString("type");
        if (type.startsWith("player.")) {
            if (player == null) {
                if (!"player.open".equals(type)) return;
                if (closedEarlyAt >= 0) {
                    // 换地址后网页刚打开、自动接着放，但用户已经关掉了：不再打开
                    boolean fresh = android.os.SystemClock.elapsedRealtime() < closedEarlyUntil;
                    JSONObject closing = new JSONObject();
                    try {
                        closing.put("time", closedEarlyAt);
                    } catch (Exception ignored) {
                    }
                    closedEarlyAt = -1;
                    if (fresh) {
                        emit("player.close", closing);
                        return;
                    }
                }
                if (reader != null) reader.close();
                playerWindow.setSlot(data.optJSONObject("inline"));
                player = new PlayerOverlay(this);
                playerWindow.attach(player);
                exitFullscreen();
                nativeLayer.addView(player, match());
                playerWindow.place();
                if (playerWindow.isFull()) {
                    player.requestFocus();
                    setImmersive(true);
                }
            } else if ("player.open".equals(type)) {
                playerWindow.setSlot(data.optJSONObject("inline"));
            }
            if ("player.layout".equals(type)) {
                playerWindow.setSlot(data);
                return;
            }
            player.handle(type, data);
        } else if ("native.reader".equals(type)) {
            String id = data.optString("id");
            if (id.isEmpty() || reader != null || player != null) return;
            reader = new ReaderOverlay(this, id, data.optInt("page", 0), data.optBoolean("preview"));
            showOverlay(reader);
            if (keepAwake) getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
        }
    }

    private void showOverlay(View overlay) {
        exitFullscreen();
        nativeLayer.addView(overlay, match());
        overlay.requestFocus();
        setImmersive(true);
    }

    @Override
    public Activity activity() {
        return this;
    }

    @Override
    public String origin() {
        return server;
    }

    @Override
    public String pin() {
        return server == null ? null : store.pin(server);
    }

    @Override
    public void emit(String type, JSONObject data) {
        String js = "window.__ulwApp&&window.__ulwApp.emit(" + JSONObject.quote(type) + ","
                + (data == null ? "{}" : data.toString()) + ")";
        ui.post(() -> {
            if (web != null) web.evaluateJavascript(js, null);
        });
    }

    @Override
    public void closeOverlay(Object overlay) {
        if (overlay instanceof View) nativeLayer.removeView((View) overlay);
        if (overlay == player) {
            closedEarlyAt = player.closedEarlyAt;
            closedEarlyUntil = android.os.SystemClock.elapsedRealtime() + 60_000;
            player = null;
            playerWindow.detach();
            // 播放器里调过的亮度交回系统
            WindowManager.LayoutParams lp = getWindow().getAttributes();
            lp.screenBrightness = WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE;
            getWindow().setAttributes(lp);
        }
        if (overlay == reader) reader = null;
        if (player == null && reader == null) {
            setImmersive(false);
            setRequestedOrientation(android.content.pm.ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED);
            if (!keepAwake) getWindow().clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
            if (web != null) web.requestFocus();
        }
    }

    @Override
    public void setImmersive(boolean on) {
        setSystemBarsHidden(on);
    }

    @Override
    public void requestOrientation(int orientation) {
        setRequestedOrientation(orientation);
    }

    @Override
    public PlayerWindow playerWindow() {
        return playerWindow;
    }

    @Override
    public void onConfigurationChanged(Configuration config) {
        super.onConfigurationChanged(config);
        playerWindow.onRotated();
    }

    private boolean orientationByPage;
    private int videoWidth = 16;
    private int videoHeight = 9;

    @Override
    public boolean pipSupported() {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.O
                && getPackageManager().hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE);
    }

    @Override
    public void pickFile(NativeHost.FileCallback callback) {
        nativeFileCallback = callback;
        Intent intent = new Intent(Intent.ACTION_OPEN_DOCUMENT);
        intent.addCategory(Intent.CATEGORY_OPENABLE);
        intent.setType("*/*");
        try {
            startActivityForResult(intent, REQ_NATIVE_FILE);
        } catch (Exception e) {
            nativeFileCallback = null;
            callback.done(null);
        }
    }

    @Override
    public void enterPip() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return;
        if (!getPackageManager().hasSystemFeature(PackageManager.FEATURE_PICTURE_IN_PICTURE)) return;
        // 系统要求宽高比在 1:2.39 ~ 2.39:1 之间
        float source = player != null ? player.videoRatio() : videoWidth / (float) videoHeight;
        float ratio = Math.max(1 / 2.39f, Math.min(2.39f, source));
        android.util.Rational rational = new android.util.Rational(Math.round(ratio * 1000), 1000);
        try {
            enterPictureInPictureMode(new android.app.PictureInPictureParams.Builder().setAspectRatio(rational).build());
        } catch (Exception e) {
            toast("当前系统不支持小窗播放");
        }
    }

    @Override
    protected void onUserLeaveHint() {
        super.onUserLeaveHint();
        // 锁着时小窗里只会是锁屏
        if (lockView != null) return;
        // 全屏播放中按 Home：自动转小窗接着放
        if ((customView != null && keepAwake) || (player != null && player.isPlaying())) enterPip();
    }

    @Override
    public void onPictureInPictureModeChanged(boolean inPip, Configuration newConfig) {
        super.onPictureInPictureModeChanged(inPip, newConfig);
        if (!inPip) pipLeftAt = android.os.SystemClock.elapsedRealtime();
        else if (leftAt == 0) leftAt = android.os.SystemClock.elapsedRealtime();
        if (player != null) player.setPictureInPicture(inPip);
        playerWindow.place();
        // 刚出小窗的那一下横竖屏变化不算数，过后再按真正的位置摆一次
        if (!inPip) ui.postDelayed(playerWindow::place, 850);
        if (web != null) {
            web.evaluateJavascript("window.dispatchEvent(new CustomEvent('ulw-pip',{detail:" + inPip + "}))", null);
        }
        if (!inPip) checkLock();
    }

    // ------------------------------------------------------------------ 锁屏码

    /** 盖住整个 App。UNLOCK 是锁上，其他的是在设置里改 */
    private void showLock(int mode) {
        if (lockView != null) {
            if (lockView.mode() == LockView.UNLOCK) return;
            removeLock();
        }
        if (reader != null) reader.dismissDialog();
        android.view.inputmethod.InputMethodManager keyboard =
                (android.view.inputmethod.InputMethodManager) getSystemService(INPUT_METHOD_SERVICE);
        if (keyboard != null) keyboard.hideSoftInputFromWindow(content.getWindowToken(), 0);
        biometricAsked = false;
        lockView = new LockView(this, mode, mode == LockView.SET ? 4 : lock.length(), darkBars, lock.biometric(), new LockView.Host() {
            @Override
            public void check(String pin, java.util.function.Consumer<Boolean> result) {
                io.execute(() -> {
                    boolean ok = lock.check(pin);
                    ui.post(() -> result.accept(ok));
                });
            }

            @Override
            public int waitSeconds() {
                return lock.waitSeconds();
            }

            @Override
            public void done(String pin) {
                if (pin == null) {
                    if (mode == LockView.DISABLE) lock.clear();
                    removeLock();
                    lockChanged();
                    return;
                }
                io.execute(() -> {
                    boolean ok = lock.save(pin);
                    ui.post(() -> {
                        removeLock();
                        lockChanged();
                        toast(ok ? "锁屏码已设好" : "没保存成功，再试一次");
                    });
                });
            }

            @Override
            public void cancel() {
                removeLock();
                lockChanged();
            }

            @Override
            public void biometric() {
                askBiometric();
            }
        });
        // 后面的页面读屏读不到，外接键盘也选不到
        blockBehind(true);
        content.addView(lockView, match());
        lockView.requestFocus();
        if (mode == LockView.UNLOCK && resumed) askBiometric();
    }

    private void removeLock() {
        if (lockView == null) return;
        dropBiometric();
        content.removeView(lockView);
        lockView = null;
        blockBehind(false);
        if (player != null && playerWindow.isFull()) player.requestFocus();
        else if (reader != null) reader.requestFocus();
        else if (web != null) web.requestFocus();
    }

    private void blockBehind(boolean on) {
        for (ViewGroup layer : new ViewGroup[]{root, fullscreenHost, nativeLayer}) {
            layer.setImportantForAccessibility(on ? View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
                    : View.IMPORTANT_FOR_ACCESSIBILITY_AUTO);
            layer.setDescendantFocusability(on ? ViewGroup.FOCUS_BLOCK_DESCENDANTS : ViewGroup.FOCUS_BEFORE_DESCENDANTS);
        }
    }

    private void askBiometric() {
        if (biometricPrompt != null || lockView == null || lockView.mode() != LockView.UNLOCK) return;
        biometricAsked = true;
        final LockView asking = lockView;
        biometricPrompt = lock.ask(this, (ok, message) -> {
            biometricPrompt = null;
            if (lockView != asking) return;
            if (ok) {
                lock.passed();
                removeLock();
            } else if (!message.isEmpty()) {
                lockView.say(message, true);
            }
        });
    }

    private void dropBiometric() {
        android.os.CancellationSignal prompt = biometricPrompt;
        biometricPrompt = null;
        if (prompt != null) prompt.cancel();
    }

    /** 离开 App（onStop）。小窗还在放时先不锁，不然小窗里会变成锁屏 */
    private void leaveForLock() {
        dropBiometric();
        biometricAsked = false;
        if (lockView != null && lockView.mode() != LockView.UNLOCK) removeLock();
        if (!lock.enabled() || isChangingConfigurations()) return;
        long now = android.os.SystemClock.elapsedRealtime();
        if (leftAt == 0) leftAt = now;
        // 现在就盖上，回来时不会闪一下里面的内容
        if (lock.timeout() == 0 && !isInPictureInPictureMode() && (pickingAt == 0 || now - pickingAt > 60_000)) showLock(LockView.UNLOCK);
    }

    /** 回到 App：离开得够久就锁上 */
    private void checkLock() {
        // 小窗被划掉时 App 其实在后台：离开的时间留着，真的回来时再算
        if (isInPictureInPictureMode() || !started) return;
        long now = android.os.SystemClock.elapsedRealtime();
        long left = leftAt;
        boolean picking = pickingAt > 0 && now - pickingAt < 60_000;
        leftAt = 0;
        pickingAt = 0;
        if (lockView == null && lock.enabled() && left > 0 && !picking && now - left >= lock.timeout() * 60_000L) {
            showLock(LockView.UNLOCK);
        } else if (lockView != null && resumed && !biometricAsked) {
            askBiometric();
        }
    }

    @Override
    public void startActivityForResult(Intent intent, int requestCode, Bundle options) {
        super.startActivityForResult(intent, requestCode, options);
        // 自己打开的选文件、扫码：一分钟内回来不用再解锁
        pickingAt = android.os.SystemClock.elapsedRealtime();
    }

    private void onLockAction(String type) {
        if (lockView != null) return;
        if ("set".equals(type) && !lock.enabled()) showLock(LockView.SET);
        else if (!lock.enabled()) return;
        else if ("change".equals(type)) showLock(LockView.CHANGE);
        else if ("disable".equals(type)) showLock(LockView.DISABLE);
        else if ("now".equals(type)) showLock(LockView.UNLOCK);
    }

    private void lockChanged() {
        hideFromRecents();
        if (web != null) {
            web.evaluateJavascript("window.dispatchEvent(new CustomEvent('ulw-lock-state',{detail:" + lock.state() + "}))", null);
        }
    }

    /** 设了锁屏码，而且设置里开着：最近任务里不显示画面 */
    private void hideFromRecents() {
        if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(!lock.enabled() || !lock.hideRecents());
    }

    private void openExternal(String url) {
        try {
            Intent intent = url.startsWith("intent:")
                    ? Intent.parseUri(url, Intent.URI_INTENT_SCHEME)
                    : new Intent(Intent.ACTION_VIEW, Uri.parse(url));
            intent.addCategory(Intent.CATEGORY_BROWSABLE);
            intent.setComponent(null);
            intent.setSelector(null);
            startActivity(intent);
        } catch (Exception e) {
            toast(url.startsWith("magnet:") ? "没有可以打开磁力链接的应用" : "没有可以打开这个链接的应用");
        }
    }

    // ------------------------------------------------------------------ 下载

    private void download(String url, String userAgent, String disposition, String mime) {
        toast("开始下载…");
        io.execute(() -> {
            HttpURLConnection conn = null;
            try {
                boolean ours = server != null && ServerStore.sameOrigin(url, server);
                conn = Net.open(url, ours ? store.pin(server) : null, 30000);
                if (!ours && conn instanceof javax.net.ssl.HttpsURLConnection) {
                    // 外部网站走系统默认的证书校验
                    ((javax.net.ssl.HttpsURLConnection) conn).setSSLSocketFactory(
                            javax.net.ssl.HttpsURLConnection.getDefaultSSLSocketFactory());
                    ((javax.net.ssl.HttpsURLConnection) conn).setHostnameVerifier(
                            javax.net.ssl.HttpsURLConnection.getDefaultHostnameVerifier());
                }
                conn.setInstanceFollowRedirects(true);
                String cookie = CookieManager.getInstance().getCookie(url);
                if (cookie != null) conn.setRequestProperty("Cookie", cookie);
                if (userAgent != null) conn.setRequestProperty("User-Agent", userAgent);
                int code = conn.getResponseCode();
                if (code >= 400) throw new IllegalStateException("HTTP " + code);
                String cd = conn.getHeaderField("Content-Disposition");
                String type = conn.getContentType() != null ? conn.getContentType() : mime;
                String name = URLUtil.guessFileName(url, cd != null ? cd : disposition, type);
                if (type != null && type.contains(";")) type = type.substring(0, type.indexOf(';')).trim();
                long total = conn.getContentLengthLong();
                toast("正在下载 " + name);
                InputStream in = conn.getInputStream();
                String where = FileSaver.save(this, name, type, in, total, null);
                toast("已保存到 " + where);
            } catch (Exception e) {
                toast("下载失败：" + e.getMessage());
            } finally {
                if (conn != null) conn.disconnect();
            }
        });
    }

    // ------------------------------------------------------------------ 连接页

    @SuppressLint({"SetJavaScriptEnabled", "AddJavascriptInterface"})
    private void createConnectView() {
        if (connectView != null) {
            root.removeView(connectView);
            connectView.destroy();
        }
        connectView = new WebView(this);
        connectView.setBackgroundColor(Color.TRANSPARENT);
        connectView.setOverScrollMode(View.OVER_SCROLL_NEVER);
        WebSettings s = connectView.getSettings();
        s.setJavaScriptEnabled(true);
        s.setTextZoom(100);
        s.setAllowFileAccess(false); // file:///android_asset 不受这个开关影响
        connectView.addJavascriptInterface(new ConnectBridge(), "UltimateConnect");
        connectView.setWebViewClient(new WebViewClient() {
            @Override
            public boolean shouldOverrideUrlLoading(WebView view, WebResourceRequest request) {
                return !request.getUrl().toString().startsWith(CONNECT_PAGE);
            }
        });
        connectView.setVisibility(View.GONE);
        root.addView(connectView, match());
    }

    private void showConnect(String mode, String message) {
        exitFullscreen();
        connectMode = mode;
        connectMessage = message == null ? "" : message;
        if (connectView.getVisibility() != View.VISIBLE || connectView.getUrl() == null) {
            connectView.loadUrl(CONNECT_PAGE);
        } else {
            connectView.evaluateJavascript("window.ulwRefresh && ulwRefresh()", null);
        }
        connectView.setVisibility(View.VISIBLE);
        web.setVisibility(View.INVISIBLE);
        playerWindow.place();
        root.requestApplyInsets();
        boolean night = (getResources().getConfiguration().uiMode & Configuration.UI_MODE_NIGHT_MASK)
                == Configuration.UI_MODE_NIGHT_YES;
        applyTheme(night ? Color.rgb(0x11, 0x11, 0x14) : Color.rgb(0xF5, 0xF5, 0xF7), night);
    }

    private void hideConnect() {
        discoverRun.incrementAndGet();
        connectView.setVisibility(View.GONE);
        web.setVisibility(View.VISIBLE);
        playerWindow.place();
        root.requestApplyInsets();
        web.evaluateJavascript("window.__ulwSyncTheme && __ulwSyncTheme()", null);
    }

    private void connectJs(String fn, Object arg) {
        String payload = arg == null ? "" : (arg instanceof String ? JSONObject.quote((String) arg) : String.valueOf(arg));
        String js = "window.ulw && ulw." + fn + " && ulw." + fn + "(" + payload + ")";
        ui.post(() -> {
            if (connectView != null) connectView.evaluateJavascript(js, null);
        });
    }

    /** 把用户输入 / 扫到的内容变成候选地址：带协议的就用它，否则先 https 后 http，没写端口补上次的端口。 */
    private List<String> candidates(String input) {
        List<String> out = new ArrayList<>();
        String s = input == null ? "" : input.trim();
        if (s.isEmpty()) return out;
        if (s.matches("(?i)^https?://.*")) {
            String origin = ServerStore.origin(s);
            if (origin != null) out.add(origin);
            return out;
        }
        String hostPort = s.split("[/?#]")[0];
        boolean hasPort = hostPort.startsWith("[") ? hostPort.contains("]:") : hostPort.contains(":");
        if (!hasPort) hostPort = hostPort + ":" + store.lastPort();
        out.add("https://" + hostPort);
        out.add("http://" + hostPort);
        return out;
    }

    private void connectTo(String input) {
        List<String> list = candidates(input);
        if (list.isEmpty()) {
            connectJs("onConnectFail", "请输入电脑的地址");
            return;
        }
        io.execute(() -> {
            Net.Probe last = null;
            for (String url : list) {
                Net.Probe probe = Net.probe(url, 4000);
                if (probe.ok) {
                    store.remember(probe.url, probe.fingerprint);
                    ui.post(() -> {
                        primary = ServerStore.origin(probe.url);
                        loadServer(probe.url);
                        // 扫的是电脑上的二维码：带着别的地址的话，第一个设成备用地址
                        String also = alsoAddress(input);
                        if (also != null) saveBackup(probe.url, also);
                    });
                    return;
                }
                if (last == null || !"SSL".equals(probe.error)) last = probe;
            }
            String reason = last == null || last.error == null ? "连接失败" : last.error;
            if (reason.startsWith("SocketTimeoutException") || reason.startsWith("ConnectException")
                    || reason.startsWith("NoRouteToHostException") || "SSL".equals(reason)) {
                reason = "连不上这个地址。确认电脑上的 Ultimate 正在运行，并在「服务设置」里打开了局域网访问";
            }
            connectJs("onConnectFail", reason);
        });
    }

    private void discover(int port) {
        final int run = discoverRun.incrementAndGet();
        store.setLastPort(port);
        final android.net.Network lan = Net.lanNetwork(this);
        List<String> known = new ArrayList<>();
        org.json.JSONArray recent = store.recent();
        for (int i = 0; i < recent.length(); i++) {
            org.json.JSONObject item = recent.optJSONObject(i);
            String host = item == null ? null : Uri.parse(item.optString("url")).getHost();
            if (host != null && !known.contains(host)) known.add(host);
        }
        List<String> hosts = Net.searchHosts(this, known);
        if (hosts.isEmpty()) {
            connectJs("onDiscoverDone", "没有连接 Wi-Fi，无法搜索");
            return;
        }
        final ExecutorService pool = Executors.newFixedThreadPool(48);
        final AtomicInteger done = new AtomicInteger();
        final AtomicInteger found = new AtomicInteger();
        final int total = hosts.size();
        for (String host : hosts) {
            pool.execute(() -> {
                if (discoverRun.get() != run) return;
                // 先绕开代理直连，不通再按普通方式连（和手动输入走的是同一条路）
                if (Net.portOpen(host, port, 1000, lan) || (lan != null && Net.portOpen(host, port, 1000, null))) {
                    Net.Probe probe = Net.probeBoth(host + ":" + port, 2500);
                    if (probe.ok && discoverRun.get() == run) {
                        found.incrementAndGet();
                        connectJs("onFound", probe.url);
                    }
                }
                int n = done.incrementAndGet();
                if (discoverRun.get() != run) return;
                if (n % 6 == 0 || n == total) connectJs("onProgress", Math.round(n * 100f / total));
                if (n == total) {
                    connectJs("onDiscoverDone", found.get() == 0 ? "没有找到，确认电脑和手机在同一个 Wi-Fi，或者扫码 / 手动输入。\n[诊断] 试了 " + total + " 个地址；" + Net.describe(this) : "");
                }
            });
        }
        pool.shutdown();
    }

    /** 本地连接页能调用的接口（window.UltimateConnect），只注入到连接页那个 WebView。 */
    private final class ConnectBridge {
        @JavascriptInterface
        public String state() {
            try {
                JSONObject out = new JSONObject();
                out.put("mode", connectMode);
                out.put("message", connectMessage);
                out.put("current", server == null ? JSONObject.NULL : server);
                out.put("primary", primary == null ? JSONObject.NULL : primary);
                org.json.JSONArray recent = store.recent();
                for (int i = 0; i < recent.length(); i++) {
                    JSONObject item = recent.optJSONObject(i);
                    String backup = item == null ? null : store.backup(item.optString("url"));
                    if (backup != null) item.put("backup", backup);
                }
                out.put("recent", recent);
                out.put("port", store.lastPort());
                String ip = Net.localIpv4(MainActivity.this);
                out.put("ip", ip == null ? JSONObject.NULL : ip);
                out.put("crash", lastCrash());
                out.put("canBack", server != null && "pick".equals(connectMode));
                out.put("version", appVersion() + " (" + BuildConfig.BUILD_STAMP + ")");
                return out.toString();
            } catch (Exception e) {
                return "{}";
            }
        }

        @JavascriptInterface
        public void connect(String input) {
            ui.post(() -> connectTo(input));
        }

        @JavascriptInterface
        public void discover(int port) {
            ui.post(() -> MainActivity.this.discover(port));
        }

        @JavascriptInterface
        public void stopDiscover() {
            discoverRun.incrementAndGet();
        }

        @JavascriptInterface
        public void scan() {
            ui.post(MainActivity.this::startScan);
        }

        @JavascriptInterface
        public void forget(String url) {
            ui.post(() -> {
                store.forget(url);
                if (ServerStore.sameOrigin(url, primary)) {
                    primary = null;
                    server = null;
                }
                if (ServerStore.sameOrigin(url, server)) server = null;
            });
        }

        /** input 为空时去掉备用地址。 */
        @JavascriptInterface
        public void setBackup(String primaryUrl, String input) {
            ui.post(() -> saveBackup(primaryUrl, input));
        }

        @JavascriptInterface
        public void back() {
            ui.post(() -> {
                if (server != null) hideConnect();
            });
        }

        @JavascriptInterface
        public void retry() {
            ui.post(() -> {
                if (server == null) return;
                if ("cert".equals(connectMode) && primary != null && !ServerStore.sameOrigin(server, primary)) {
                    // 备用地址换了证书：重新探测并记下新指纹
                    final String main = primary;
                    final String backup = server;
                    io.execute(() -> {
                        Net.Probe probe = Net.probe(backup, 4000);
                        if (!probe.ok) {
                            connectJs("onConnectFail", "连不上 " + backup);
                            return;
                        }
                        store.setBackup(main, probe.url, probe.fingerprint);
                        ui.post(() -> loadServer(probe.url));
                    });
                } else if ("cert".equals(connectMode)) {
                    connectTo(server); // 重新信任：重新探测并记下新指纹
                } else if (primary != null) {
                    start(primary, wantedPath);
                } else {
                    loadServer(server, wantedPath);
                }
            });
        }
    }

    private void startScan() {
        IntentIntegrator integrator = new IntentIntegrator(this);
        integrator.setDesiredBarcodeFormats(IntentIntegrator.QR_CODE);
        integrator.setPrompt("扫描电脑上「手机 / 平板访问」里的二维码");
        integrator.setBeepEnabled(false);
        integrator.setOrientationLocked(false);
        integrator.addExtra(Intents.Scan.SCAN_TYPE, Intents.Scan.MIXED_SCAN);
        try {
            integrator.initiateScan();
        } catch (Exception e) {
            connectJs("onConnectFail", "打不开扫码：" + e);
        }
    }

    // ------------------------------------------------------------------ 返回键

    private void setupBack() {
        if (Build.VERSION.SDK_INT >= 33) {
            getOnBackInvokedDispatcher().registerOnBackInvokedCallback(
                    OnBackInvokedDispatcher.PRIORITY_DEFAULT, this::handleBack);
        }
    }

    @Override
    @SuppressWarnings("deprecation")
    public void onBackPressed() {
        handleBack();
    }

    private void handleBack() {
        if (lockView != null) {
            if (lockView.mode() == LockView.UNLOCK) moveTaskToBack(true);
            else {
                removeLock();
                lockChanged();
            }
            return;
        }
        // 播放器在窗口里：返回键归网页（先关弹层，再离开这一页）
        if (player != null && (playerWindow.isFull() || !playerWindow.hasSlot())) {
            player.onBack();
            return;
        }
        if (reader != null) {
            reader.onBack();
            return;
        }
        if (customView != null) {
            exitFullscreen();
            return;
        }
        if (connectView.getVisibility() == View.VISIBLE) {
            if (server != null && "pick".equals(connectMode)) {
                hideConnect();
            } else {
                exitOnDoubleBack();
            }
            return;
        }
        // 先让网页关掉弹层；没有弹层再按网页历史后退
        web.evaluateJavascript("window.__ulwBack ? window.__ulwBack() : false", value -> {
            if ("true".equals(value)) return;
            if (web.canGoBack()) {
                web.goBack();
                return;
            }
            // 刚换过地址，网页没有历史：回到原来的上一页
            web.evaluateJavascript("window.__ulwGoUp ? window.__ulwGoUp() : false", up -> {
                if (!"true".equals(up)) exitOnDoubleBack();
            });
        });
    }

    @Override
    public boolean dispatchKeyEvent(KeyEvent event) {
        int key = event.getKeyCode();
        if (lockView != null) return lockView.onKey(event) || super.dispatchKeyEvent(event);
        if (reader != null && reader.onKey(event)) return true;
        if (player == null && reader == null && volumeKeys && connectView.getVisibility() != View.VISIBLE
                && (key == KeyEvent.KEYCODE_VOLUME_DOWN || key == KeyEvent.KEYCODE_VOLUME_UP)) {
            // 按住不放只翻一页；抬起事件也要吃掉，否则会弹出系统音量条
            if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0) {
                String dir = key == KeyEvent.KEYCODE_VOLUME_DOWN ? "down" : "up";
                web.evaluateJavascript("window.dispatchEvent(new CustomEvent('ulw-volume-key',{detail:'" + dir + "'}))", null);
            }
            return true;
        }
        return super.dispatchKeyEvent(event);
    }

    private void exitOnDoubleBack() {
        long now = System.currentTimeMillis();
        if (now - lastBackAt < 2000) {
            finish();
        } else {
            lastBackAt = now;
            toast("再按一次退出");
        }
    }

    // ------------------------------------------------------------------ 回调

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        if (requestCode == REQ_NATIVE_FILE) {
            NativeHost.FileCallback callback = nativeFileCallback;
            nativeFileCallback = null;
            if (callback != null) callback.done(resultCode == RESULT_OK && data != null ? data.getData() : null);
            return;
        }
        if (requestCode == REQ_FILE) {
            if (fileCallback != null) {
                Uri[] result = null;
                if (resultCode == RESULT_OK && data != null) {
                    ClipData clip = data.getClipData();
                    if (clip != null && clip.getItemCount() > 0) {
                        result = new Uri[clip.getItemCount()];
                        for (int i = 0; i < clip.getItemCount(); i++) result[i] = clip.getItemAt(i).getUri();
                    } else if (data.getData() != null) {
                        result = new Uri[]{data.getData()};
                    }
                }
                fileCallback.onReceiveValue(result);
                fileCallback = null;
            }
            return;
        }
        IntentResult scan = IntentIntegrator.parseActivityResult(requestCode, resultCode, data);
        if (scan != null) {
            String text = scan.getContents();
            if (text != null) {
                connectJs("onScanned", text);
                connectTo(text);
            }
            return;
        }
        super.onActivityResult(requestCode, resultCode, data);
    }

    @Override
    public void onRequestPermissionsResult(int requestCode, String[] permissions, int[] grantResults) {
        if (requestCode == REQ_CAMERA && pendingPermission != null) {
            if (grantResults.length > 0 && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
                pendingPermission.grant(new String[]{PermissionRequest.RESOURCE_VIDEO_CAPTURE});
            } else {
                pendingPermission.deny();
            }
            pendingPermission = null;
        }
    }

    @Override
    public void toast(String text) {
        ui.post(() -> Toast.makeText(this, text, Toast.LENGTH_SHORT).show());
    }
}
