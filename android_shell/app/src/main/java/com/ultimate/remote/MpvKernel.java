package com.ultimate.remote;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;
import android.view.SurfaceHolder;
import android.view.SurfaceView;
import android.view.View;

import androidx.annotation.NonNull;

import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

import dev.jdtech.mpv.MPVLib;

/**
 * mpv（libmpv，自带 FFmpeg）：mkv / avi / AC3 / DTS 都能放，ASS 特效字幕画得最准。
 * mpv 的回调在它自己的线程，这里转回主线程。
 */
final class MpvKernel implements Kernel, MPVLib.EventObserver, SurfaceHolder.Callback {
    private final MPVLib mpv;
    /** gpu-next（新渲染器，默认）或 gpu（旧渲染器，排查问题用）；列表写法：新的起不来 mpv 自己退到旧的 */
    private final String vo;
    private volatile boolean softwareDecode;
    private final SurfaceView surface;
    private final Listener listener;
    private final Handler ui = new Handler(Looper.getMainLooper());

    private volatile double position;
    private volatile double duration;
    private volatile double cacheEnd;
    private volatile boolean paused = true;
    private volatile boolean buffering;
    private volatile boolean loaded;
    /** 换片时 mpv 先报旧文件结束、再开始新文件：开始了新文件之后的「结束」才算打不开 */
    private volatile boolean started;
    private volatile boolean ended;
    private boolean surfaceReady;
    private boolean released;
    private String pendingUrl;
    private double pendingStart;

    /** Anime4K 着色器（放在 assets/shaders/ 里，按这个顺序串起来；手机平板用轻量的 S 档） */
    static final String[] ANIME4K = {
            "Anime4K_Clamp_Highlights.glsl",
            "Anime4K_Restore_CNN_S.glsl",
            "Anime4K_Upscale_CNN_x2_S.glsl"};

    private final Context context;
    private String defaultScale;

    /** APK 里带没带 Anime4K */
    static boolean hasAnime4k(Context c) {
        try {
            String[] files = c.getAssets().list("shaders");
            if (files == null) return false;
            java.util.List<String> list = java.util.Arrays.asList(files);
            for (String name : ANIME4K) if (!list.contains(name)) return false;
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private final LocalProxy proxy;

    /** ahead：提前下多少秒 */
    MpvKernel(Context context, File fontsDir, String pin, int ahead, Listener listener) {
        this.listener = listener;
        mpv = MPVLib.create(context.getApplicationContext());
        mpv.setOptionString("config", "no");
        boolean legacy = "gpu".equals(context.getSharedPreferences("native_player", Context.MODE_PRIVATE)
                .getString("mpvRenderer", "next"));
        vo = legacy ? "gpu" : "gpu-next,gpu";
        mpv.setOptionString("vo", vo);
        mpv.setOptionString("gpu-api", "opengl");
        mpv.setOptionString("gpu-context", "android");
        mpv.setOptionString("opengl-es", "yes");
        // 硬解后拷回内存：字幕、缩放都走 mpv 自己的渲染
        mpv.setOptionString("hwdec", "mediacodec-copy");
        mpv.setOptionString("hwdec-codecs", "h264,hevc,mpeg4,mpeg2video,vp8,vp9,av1");
        mpv.setOptionString("ao", "audiotrack,opensles");
        mpv.setOptionString("tls-verify", "no");
        // 断网时 LocalProxy 会重试一阵子，mpv 要比它更有耐心
        mpv.setOptionString("network-timeout", "90");
        mpv.setOptionString("cache", "yes");
        mpv.setOptionString("demuxer-max-bytes", "150MiB");
        mpv.setOptionString("demuxer-max-back-bytes", "50MiB");
        // 开着 cache 时提前下多少秒看的是 cache-secs，默认等于不限：不设的话每次打开、每次跳转都会下满 150MB
        mpv.setOptionString("cache-secs", String.valueOf(ahead));
        mpv.setOptionString("demuxer-readahead-secs", String.valueOf(ahead));
        mpv.setOptionString("stream-buffer-size", "1MiB");
        // 等够 3 秒数据再继续播，不要攒一点播一点反复转圈
        mpv.setOptionString("cache-pause-wait", "3");
        // 解码和输出之间多排几帧：补帧（display-resample）配硬解时不容易掉帧、错帧
        mpv.setOptionString("vd-queue-enable", "yes");
        mpv.setOptionString("vd-queue-max-bytes", "128MiB");
        mpv.setOptionString("ad-queue-enable", "yes");
        mpv.setOptionString("keep-open", "yes");
        mpv.setOptionString("idle", "yes");
        mpv.setOptionString("force-window", "no");
        mpv.setOptionString("input-default-bindings", "no");
        mpv.setOptionString("save-position-on-quit", "no");
        mpv.setOptionString("ytdl", "no");
        mpv.setOptionString("user-agent", "UltimateAndroid mpv");
        mpv.setOptionString("sub-fonts-dir", fontsDir.getAbsolutePath());
        mpv.setOptionString("embeddedfonts", "yes");
        mpv.setOptionString("sub-scale-with-window", "yes");
        // 字幕列表由网页给（外挂 + 内嵌都在里面），文件自带的不要自己再显示一份
        mpv.setOptionString("sid", "no");
        mpv.setOptionString("sub-auto", "no");
        mpv.init();
        proxy = new LocalProxy(pin, () -> ui.post(() -> {
            if (!released) listener.onNetworkWait();
        }));
        this.context = context.getApplicationContext();
        try {
            defaultScale = mpv.getPropertyString("scale");
        } catch (Exception ignored) {
        }
        mpv.addObserver(this);
        mpv.observeProperty("time-pos", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE);
        mpv.observeProperty("duration", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE);
        mpv.observeProperty("demuxer-cache-time", MPVLib.MpvFormat.MPV_FORMAT_DOUBLE);
        mpv.observeProperty("pause", MPVLib.MpvFormat.MPV_FORMAT_FLAG);
        mpv.observeProperty("paused-for-cache", MPVLib.MpvFormat.MPV_FORMAT_FLAG);
        mpv.observeProperty("eof-reached", MPVLib.MpvFormat.MPV_FORMAT_FLAG);
        mpv.observeProperty("seeking", MPVLib.MpvFormat.MPV_FORMAT_FLAG);
        mpv.observeProperty("video-params/w", MPVLib.MpvFormat.MPV_FORMAT_INT64);
        mpv.observeProperty("video-params/h", MPVLib.MpvFormat.MPV_FORMAT_INT64);
        mpv.observeProperty("track-list/count", MPVLib.MpvFormat.MPV_FORMAT_INT64);

        surface = new SurfaceView(context);
        surface.getHolder().addCallback(this);
    }

    @Override
    public String name() {
        return "mpv";
    }

    @Override
    public View view() {
        return surface;
    }

    private String currentUrl;
    private boolean background;

    @Override
    public void load(String url, double startSeconds) {
        currentUrl = url;
        pendingUrl = url;
        pendingStart = startSeconds;
        position = Math.max(0, startSeconds);
        if (surfaceReady || background) startPending();
    }

    @Override
    public void reconnect() {
        if (currentUrl != null) load(currentUrl, position);
    }

    @Override
    public void setBackground(boolean on) {
        background = on;
        if (on) startPending();
    }

    private void startPending() {
        if (pendingUrl == null || released) return;
        String url = pendingUrl;
        pendingUrl = null;
        // 在后台换集：没有画面可画，先只放声音，回到前台 surfaceCreated 会接上
        if (!surfaceReady) mpv.setPropertyString("vo", "null");
        scrubbing = false;
        scrubTarget = -1;
        ui.removeCallbacks(scrubNext);
        loaded = false;
        started = false;
        ended = false;
        // 网络视频走本机转发（OkHttp 取数据，带原生标记和 Cookie），比 mpv 自己的 HTTPS 快得多
        if (url.startsWith("http://") || url.startsWith("https://")) url = proxy.wrap(url);
        mpv.setPropertyString("start", pendingStart > 0 ? String.format(Locale.US, "%.3f", pendingStart) : "none");
        mpv.command(new String[]{"loadfile", url, "replace"});
        mpv.setPropertyBoolean("pause", false);
    }

    @Override
    public void play() {
        if (scrubbing) {
            scrubResume = true;
            return;
        }
        if (ended) seek(0);
        mpv.setPropertyBoolean("pause", false);
    }

    @Override
    public void pause() {
        scrubResume = false;
        paused = true; // 马上算暂停，不等 mpv 回报
        mpv.setPropertyBoolean("pause", true);
    }

    @Override
    public boolean isPlaying() {
        return scrubbing ? scrubResume : loaded && !paused && !ended;
    }

    @Override
    public boolean isBuffering() {
        return !loaded || buffering;
    }

    @Override
    public void seek(double seconds) {
        ended = false;
        position = Math.max(0, seconds);
        mpv.command(new String[]{"seek", String.format(Locale.US, "%.3f", Math.max(0, seconds)), "absolute"});
    }

    // ---- 拖动时画面跟着走：mpv 没有专门的模式，自己来：暂停着只跳关键帧，
    // 上一下的画面出来了再跳下一下，中间经过的直接丢掉
    private static final long SCRUB_WAIT_MS = 400;
    private boolean scrubbing;
    private boolean scrubResume;
    private double scrubTarget = -1;
    private long scrubBusyUntil;
    private final Runnable scrubNext = this::scrubNext;

    @Override
    public void scrubTo(double seconds, double tolerance) {
        if (released || !loaded) return;
        if (!scrubbing) {
            scrubResume = isPlaying();
            scrubbing = true;
            scrubBusyUntil = 0;
            mpv.setPropertyBoolean("pause", true);
        }
        scrubTarget = Math.max(0, seconds);
        scrubNext();
    }

    private void scrubNext() {
        ui.removeCallbacks(scrubNext);
        if (released || !scrubbing || scrubTarget < 0) return;
        long left = scrubBusyUntil - android.os.SystemClock.elapsedRealtime();
        if (left > 0) {
            // 万一没等到「跳完了」的通知，也别一直卡着
            ui.postDelayed(scrubNext, left);
            return;
        }
        double target = scrubTarget;
        scrubTarget = -1;
        scrubBusyUntil = android.os.SystemClock.elapsedRealtime() + SCRUB_WAIT_MS;
        ended = false;
        mpv.command(new String[]{"seek", String.format(Locale.US, "%.3f", target), "absolute+keyframes"});
    }

    @Override
    public void endScrub(double seconds) {
        boolean resume = scrubResume;
        boolean was = scrubbing;
        scrubbing = false;
        scrubTarget = -1;
        ui.removeCallbacks(scrubNext);
        seek(seconds);
        if (was && resume) mpv.setPropertyBoolean("pause", false);
    }

    @Override
    public double position() {
        return position;
    }

    @Override
    public double duration() {
        return duration;
    }

    @Override
    public double bufferedEnd() {
        return Math.max(position, cacheEnd);
    }

    @Override
    public void setRate(float rate) {
        mpv.setPropertyDouble("speed", (double) rate);
    }

    private List<Track> tracks(String type) {
        List<Track> out = new ArrayList<>();
        Integer count = mpv.getPropertyInt("track-list/count");
        if (count == null) return out;
        for (int i = 0; i < count; i++) {
            String base = "track-list/" + i + "/";
            if (!type.equals(mpv.getPropertyString(base + "type"))) continue;
            Integer id = mpv.getPropertyInt(base + "id");
            if (id == null) continue;
            List<String> parts = new ArrayList<>();
            String title = mpv.getPropertyString(base + "title");
            String lang = mpv.getPropertyString(base + "lang");
            String codec = mpv.getPropertyString(base + "codec");
            Integer channels = mpv.getPropertyInt(base + "demux-channel-count");
            if (title != null && !title.isEmpty()) parts.add(title);
            if (lang != null && !lang.isEmpty() && !"und".equals(lang)) parts.add(new Locale(lang).getDisplayLanguage(Locale.CHINESE));
            if (codec != null && !codec.isEmpty()) parts.add(codec.toUpperCase(Locale.US));
            if (channels != null && channels > 0) parts.add(channels + " 声道");
            Boolean external = mpv.getPropertyBoolean(base + "external");
            if (Boolean.TRUE.equals(external) && "sub".equals(type)) continue;
            Boolean selected = mpv.getPropertyBoolean(base + "selected");
            out.add(new Track(String.valueOf(id), parts.isEmpty() ? "轨道 " + id : String.join(" · ", parts),
                    Boolean.TRUE.equals(selected)));
        }
        return out;
    }

    @Override
    public List<Track> audioTracks() {
        return tracks("audio");
    }

    @Override
    public void selectAudio(String id) {
        mpv.setPropertyString("aid", id == null ? "no" : id);
    }

    @Override
    public List<Track> subtitleTracks() {
        return tracks("sub");
    }

    @Override
    public void selectSubtitle(String id) {
        mpv.setPropertyString("sid", id == null ? "no" : id);
    }

    @Override
    public boolean supportsAss() {
        return true;
    }

    @Override
    public void loadAss(File file) {
        clearAss();
        mpv.command(new String[]{"sub-add", file.getAbsolutePath(), "select", "ulw-ass"});
    }

    @Override
    public void clearAss() {
        // 只移走自己加的那条，文件里自带的字幕不动
        Integer count = mpv.getPropertyInt("track-list/count");
        if (count == null) return;
        for (int i = count - 1; i >= 0; i--) {
            String base = "track-list/" + i + "/";
            if ("sub".equals(mpv.getPropertyString(base + "type"))
                    && Boolean.TRUE.equals(mpv.getPropertyBoolean(base + "external"))) {
                Integer id = mpv.getPropertyInt(base + "id");
                if (id != null) mpv.command(new String[]{"sub-remove", String.valueOf(id)});
            }
        }
    }

    @Override
    public void setSubtitleDelay(double seconds) {
        mpv.setPropertyDouble("sub-delay", seconds);
    }

    @Override
    public void setAspect(String mode) {
        String m = mode == null ? "fit" : mode;
        mpv.setPropertyString("keepaspect", "stretch".equals(m) ? "no" : "yes");
        mpv.setPropertyDouble("panscan", "fill".equals(m) ? 1.0 : 0.0);
        boolean fixed = "16:9".equals(m) || "4:3".equals(m) || "21:9".equals(m) || "1:1".equals(m);
        mpv.setPropertyString("video-aspect-override", fixed ? m : "no");
    }

    /** 当前实际用的渲染器 */
    String renderer() {
        try {
            String current = mpv.getPropertyString("current-vo");
            return current == null || current.isEmpty() ? vo : current;
        } catch (Exception e) {
            return vo;
        }
    }

    boolean softwareDecode() {
        return softwareDecode;
    }

    /**
     * 杜比视界 Profile 5 没有 HDR10 底子，颜色要 gpu-next 按 RPU 重新算；
     * 但安卓硬解不把 RPU 交出来，只能软解。平板软解 4K HEVC 跑不动，所以只对 1080p 以内的这么做。
     */
    private void checkDolbyVision() {
        if (released || vo.startsWith("gpu,") || "gpu".equals(vo)) return;
        try {
            Integer count = mpv.getPropertyInt("track-list/count");
            for (int i = 0; count != null && i < count; i++) {
                String base = "track-list/" + i + "/";
                if (!"video".equals(mpv.getPropertyString(base + "type"))) continue;
                if (!Boolean.TRUE.equals(mpv.getPropertyBoolean(base + "selected"))) continue;
                Integer profile = mpv.getPropertyInt(base + "dolby-vision-profile");
                Integer h = mpv.getPropertyInt(base + "demux-h");
                if (profile != null && profile == 5 && h != null && h > 0 && h <= 1088 && !released) {
                    mpv.setPropertyString("hwdec", "no");
                    softwareDecode = true;
                }
                return;
            }
        } catch (Exception ignored) {
        }
    }

    @Override
    public boolean supportsEnhance() {
        return true;
    }

    @Override
    public void setEnhance(String scale, boolean interpolate) {
        String shaders = "";
        String scaler = defaultScale != null && !defaultScale.isEmpty() ? defaultScale : "bilinear";
        if ("lanczos".equals(scale)) {
            // 内置的高质量缩放：放大时更锐利、边缘少锯齿，GPU 负担中等
            scaler = "ewa_lanczossharp";
        } else if ("anime4k".equals(scale)) {
            shaders = anime4kPaths();
        }
        set("scale", scaler);
        set("glsl-shaders", shaders);
        if (interpolate) {
            // 帧混合：按屏幕刷新率重采样，24 帧的片在高刷屏上更顺，不是运动补偿插帧
            float hz = displayHz();
            if (hz > 0) set("display-fps-override", String.valueOf(hz));
            set("video-sync", "display-resample");
            set("interpolation", "yes");
            set("tscale", "oversample");
        } else {
            set("interpolation", "no");
            set("video-sync", "audio");
        }
    }

    private void set(String name, String value) {
        try {
            mpv.setPropertyString(name, value);
        } catch (Exception ignored) {
        }
    }

    private float displayHz() {
        try {
            android.view.Display d = surface.getDisplay();
            return d != null ? d.getRefreshRate() : 60f;
        } catch (Exception e) {
            return 60f;
        }
    }

    /** 着色器从 APK 复制到应用目录（mpv 要文件路径），用 ':' 串起来（安卓上的列表分隔符） */
    private String anime4kPaths() {
        File dir = new File(context.getFilesDir(), "shaders");
        //noinspection ResultOfMethodCallIgnored
        dir.mkdirs();
        StringBuilder out = new StringBuilder();
        for (String name : ANIME4K) {
            File target = new File(dir, name);
            if (target.length() == 0) {
                try (java.io.InputStream in = context.getAssets().open("shaders/" + name);
                     java.io.OutputStream o = new java.io.FileOutputStream(target)) {
                    byte[] buf = new byte[32 * 1024];
                    int n;
                    while ((n = in.read(buf)) > 0) o.write(buf, 0, n);
                } catch (Exception e) {
                    return "";
                }
            }
            if (out.length() > 0) out.append(':');
            out.append(target.getAbsolutePath());
        }
        return out.toString();
    }

    @Override
    public void setTransform(int rotation, boolean mirror) {
        mpv.setPropertyString("video-rotate", String.valueOf(((rotation % 360) + 360) % 360));
        mpv.setPropertyString("vf", mirror ? "hflip" : "");
    }

    @Override
    public void snapshot(File file, SnapshotCallback callback) {
        new Thread(() -> {
            boolean ok;
            try {
                mpv.command(new String[]{"screenshot-to-file", file.getAbsolutePath(), "video"});
                ok = file.length() > 0;
            } catch (Exception e) {
                ok = false;
            }
            boolean result = ok;
            ui.post(() -> callback.done(result ? file : null));
        }, "ulw-mpv-shot").start();
    }

    @Override
    public void release() {
        if (released) return;
        released = true;
        mpv.removeObserver(this);
        if (surfaceReady) detach();
        mpv.destroy();
        proxy.close();
    }

    // ---------------------------------------------------------------- 画面

    @Override
    public void surfaceCreated(@NonNull SurfaceHolder holder) {
        if (released) return;
        mpv.attachSurface(holder.getSurface());
        mpv.setOptionString("force-window", "yes");
        mpv.setPropertyString("vo", vo);
        surfaceReady = true;
        startPending();
    }

    @Override
    public void surfaceChanged(@NonNull SurfaceHolder holder, int format, int width, int height) {
        if (released) return;
        mpv.setPropertyString("android-surface-size", width + "x" + height);
    }

    @Override
    public void surfaceDestroyed(@NonNull SurfaceHolder holder) {
        if (released || !surfaceReady) return;
        detach();
    }

    private void detach() {
        surfaceReady = false;
        mpv.setPropertyString("vo", "null");
        mpv.setOptionString("force-window", "no");
        mpv.detachSurface();
    }

    // ---------------------------------------------------------------- mpv 回调（mpv 的线程）

    private long videoW;
    private long videoH;

    @Override
    public void eventProperty(@NonNull String name) {
    }

    @Override
    public void eventProperty(@NonNull String name, long value) {
        switch (name) {
            case "video-params/w":
                videoW = value;
                break;
            case "video-params/h":
                videoH = value;
                break;
            case "track-list/count":
                ui.post(() -> {
                    if (!released) listener.onTracksChanged();
                });
                return;
            default:
                return;
        }
        if (videoW > 0 && videoH > 0) {
            final int w = (int) videoW;
            final int h = (int) videoH;
            ui.post(() -> {
                if (!released) listener.onVideoSize(w, h);
            });
        }
    }

    @Override
    public void eventProperty(@NonNull String name, double value) {
        switch (name) {
            case "time-pos":
                position = value;
                break;
            case "duration":
                duration = value;
                break;
            case "demuxer-cache-time":
                cacheEnd = value;
                break;
            default:
                break;
        }
    }

    @Override
    public void eventProperty(@NonNull String name, boolean value) {
        switch (name) {
            case "pause":
                paused = value;
                break;
            case "paused-for-cache":
                buffering = value;
                break;
            case "seeking":
                if (!value) {
                    ui.post(() -> {
                        if (!scrubbing) return;
                        scrubBusyUntil = 0;
                        scrubNext();
                    });
                }
                return;
            case "eof-reached":
                if (value && loaded && !ended) {
                    ended = true;
                    // 断网时数据突然没了，mpv 也当成放完；离片尾还远就不是真的播完
                    boolean lost = proxy.failed() && (duration <= 0 || position < duration - 3);
                    ui.post(() -> {
                        if (released) return;
                        if (lost) listener.onDisconnected("网络断了");
                        else listener.onEnded();
                    });
                } else if (!value) {
                    ended = false;
                }
                break;
            default:
                return;
        }
        ui.post(() -> {
            if (!released) listener.onStateChanged();
        });
    }

    @Override
    public void eventProperty(@NonNull String name, @NonNull String value) {
    }

    @Override
    public void event(int eventId) {
        if (eventId == MPVLib.MpvEvent.MPV_EVENT_START_FILE) {
            started = true;
        } else if (eventId == MPVLib.MpvEvent.MPV_EVENT_FILE_LOADED) {
            loaded = true;
            new Thread(this::checkDolbyVision, "ulw-mpv-dovi").start();
            ui.post(() -> {
                if (!released) listener.onReady();
            });
        } else if (eventId == MPVLib.MpvEvent.MPV_EVENT_END_FILE && started && !loaded) {
            boolean lost = proxy.failed();
            ui.post(() -> {
                if (released) return;
                if (lost) listener.onDisconnected("网络断了");
                else listener.onFailed("mpv 也打不开这个视频", false);
            });
        }
    }
}
