package com.ultimate.remote;

import android.content.Context;
import android.graphics.Color;
import android.view.Gravity;
import android.view.SurfaceView;
import android.view.TextureView;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;

import androidx.annotation.NonNull;
import androidx.annotation.OptIn;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.Format;
import androidx.media3.common.MediaItem;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.PlaybackParameters;
import androidx.media3.common.Player;
import androidx.media3.common.TrackSelectionOverride;
import androidx.media3.common.Tracks;
import androidx.media3.common.VideoSize;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.DefaultDataSource;
import androidx.media3.datasource.HttpDataSource;
import androidx.media3.datasource.okhttp.OkHttpDataSource;
import androidx.media3.exoplayer.DefaultLoadControl;
import androidx.media3.exoplayer.DefaultRenderersFactory;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.media3.ui.AspectRatioFrameLayout;

import java.io.File;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;

/** 安卓系统播放器（Media3 ExoPlayer）：硬解、省电；系统解不了的音轨 / 画面会报 unsupported，由外面换 mpv。 */
@OptIn(markerClass = UnstableApi.class)
final class Media3Kernel implements Kernel, Player.Listener {
    private final ExoPlayer player;
    private final FrameLayout root;
    private final AspectRatioFrameLayout frame;
    // 平时用 SurfaceView：系统直接合成，HDR 视频能按 HDR 输出；
    // 只有旋转 / 镜像画面时换成 TextureView（它能变换，但只能输出普通画面）
    private final SurfaceView surface;
    private TextureView texture;
    private int rotation;
    private boolean mirror;
    private final Listener listener;
    private boolean ready;
    private boolean reportedUnsupported;
    private float videoRatio = 16 / 9f;
    private String aspect = "fit";

    /** ahead：提前下多少秒 */
    Media3Kernel(Context context, String pin, int ahead, Listener listener) {
        this.listener = listener;
        DefaultRenderersFactory renderers = new DefaultRenderersFactory(context).setEnableDecoderFallback(true);
        // 带上标记：电脑对浏览器的开放 Range 只给 8MB，系统播放器会当成文件被截断
        OkHttpDataSource.Factory http = new OkHttpDataSource.Factory(Http.client(pin))
                .setUserAgent("UltimateAndroid Media3")
                .setDefaultRequestProperties(java.util.Collections.singletonMap("X-Ultimate-Native", "1"));
        DefaultMediaSourceFactory sources = new DefaultMediaSourceFactory(new DefaultDataSource.Factory(context, http));
        DefaultLoadControl load = new DefaultLoadControl.Builder()
                .setBufferDurationsMs(20_000, ahead * 1000, 1_000, 2_000)
                .build();
        player = new ExoPlayer.Builder(context)
                .setRenderersFactory(renderers)
                .setMediaSourceFactory(sources)
                .setLoadControl(load)
                .build();
        player.setAudioAttributes(new AudioAttributes.Builder()
                .setUsage(C.USAGE_MEDIA)
                .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                .build(), true);
        player.setHandleAudioBecomingNoisy(true);
        player.addListener(this);

        root = new FrameLayout(context);
        root.setBackgroundColor(Color.BLACK);
        frame = new AspectRatioFrameLayout(context);
        surface = new SurfaceView(context);
        frame.addView(surface, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        root.addView(frame, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT, Gravity.CENTER));
        root.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
            if (r - l != or - ol || b - t != ob - ot) v.post(this::applyTransform);
        });
        player.setVideoSurfaceView(surface);
        // 字幕列表由网页给（外挂 + 内嵌都在里面），文件自带的不要自己再显示一份
        player.setTrackSelectionParameters(player.getTrackSelectionParameters().buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build());
        applyAspect();
    }

    @Override
    public String name() {
        return "media3";
    }

    @Override
    public View view() {
        return root;
    }

    @Override
    public void load(String url, double startSeconds) {
        ready = false;
        reportedUnsupported = false;
        stopScrub();
        player.setMediaItem(MediaItem.fromUri(url), Math.max(0, Math.round(startSeconds * 1000)));
        player.prepare();
        player.setPlayWhenReady(true);
    }

    @Override
    public void reconnect() {
        player.prepare();
        player.setPlayWhenReady(true);
    }

    @Override
    public void setBackground(boolean on) {
        // 画面没了 ExoPlayer 自己会停掉视频解码，只放声音
    }

    @Override
    public void play() {
        if (player.getPlaybackState() == Player.STATE_ENDED) player.seekTo(0);
        player.play();
    }

    @Override
    public void pause() {
        player.pause();
    }

    @Override
    public boolean isPlaying() {
        return player.getPlayWhenReady() && player.getPlaybackState() != Player.STATE_ENDED
                && player.getPlaybackState() != Player.STATE_IDLE;
    }

    @Override
    public boolean isBuffering() {
        return player.getPlaybackState() == Player.STATE_BUFFERING;
    }

    @Override
    public void seek(double seconds) {
        player.seekTo(Math.max(0, Math.round(seconds * 1000)));
    }

    private boolean scrubbing;

    @Override
    public void scrubTo(double seconds, double tolerance) {
        if (!scrubbing) {
            scrubbing = true;
            double total = duration();
            Double part = total > 0 ? Math.max(0, Math.min(1, tolerance / total)) : null;
            player.setScrubbingModeParameters(player.getScrubbingModeParameters().buildUpon()
                    .setFractionalSeekTolerance(part, part).build());
            player.setScrubbingModeEnabled(true);
        }
        seek(seconds);
    }

    @Override
    public void endScrub(double seconds) {
        // 先退出拖动模式再跳：最后这一下要准确，不用附近的关键帧凑合
        stopScrub();
        seek(seconds);
    }

    private void stopScrub() {
        if (!scrubbing) return;
        scrubbing = false;
        player.setScrubbingModeEnabled(false);
    }

    @Override
    public double position() {
        return player.getCurrentPosition() / 1000.0;
    }

    @Override
    public double duration() {
        long d = player.getDuration();
        return d == C.TIME_UNSET ? 0 : d / 1000.0;
    }

    @Override
    public double bufferedEnd() {
        return player.getBufferedPosition() / 1000.0;
    }

    @Override
    public void setRate(float rate) {
        player.setPlaybackParameters(new PlaybackParameters(rate));
    }

    private List<Track> tracks(int type) {
        List<Track> out = new ArrayList<>();
        List<Tracks.Group> groups = player.getCurrentTracks().getGroups();
        for (int g = 0; g < groups.size(); g++) {
            Tracks.Group group = groups.get(g);
            if (group.getType() != type) continue;
            for (int i = 0; i < group.length; i++) {
                if (!group.isTrackSupported(i)) continue;
                out.add(new Track(g + ":" + i, describe(group.getTrackFormat(i), out.size() + 1), group.isTrackSelected(i)));
            }
        }
        return out;
    }

    private static String describe(Format f, int number) {
        List<String> parts = new ArrayList<>();
        if (f.label != null && !f.label.isEmpty()) parts.add(f.label);
        if (f.language != null && !f.language.isEmpty() && !"und".equals(f.language)) {
            parts.add(new Locale(f.language).getDisplayLanguage(Locale.CHINESE));
        }
        if (f.sampleMimeType != null) parts.add(f.sampleMimeType.replaceFirst("^[a-z]+/", "").toUpperCase(Locale.US));
        if (f.channelCount > 0) parts.add(f.channelCount + " 声道");
        return parts.isEmpty() ? "轨道 " + number : String.join(" · ", parts);
    }

    private void select(int type, String id) {
        if (id == null) {
            player.setTrackSelectionParameters(player.getTrackSelectionParameters().buildUpon()
                    .setTrackTypeDisabled(type, true).build());
            return;
        }
        String[] parts = id.split(":");
        List<Tracks.Group> groups = player.getCurrentTracks().getGroups();
        int g = Integer.parseInt(parts[0]);
        if (g >= groups.size()) return;
        player.setTrackSelectionParameters(player.getTrackSelectionParameters().buildUpon()
                .setTrackTypeDisabled(type, false)
                .setOverrideForType(new TrackSelectionOverride(groups.get(g).getMediaTrackGroup(), Integer.parseInt(parts[1])))
                .build());
    }

    @Override
    public List<Track> audioTracks() {
        return tracks(C.TRACK_TYPE_AUDIO);
    }

    @Override
    public void selectAudio(String id) {
        select(C.TRACK_TYPE_AUDIO, id);
    }

    @Override
    public List<Track> subtitleTracks() {
        return tracks(C.TRACK_TYPE_TEXT);
    }

    @Override
    public void selectSubtitle(String id) {
        select(C.TRACK_TYPE_TEXT, id);
    }

    @Override
    public boolean supportsAss() {
        return false;
    }

    @Override
    public void loadAss(File file) {
    }

    @Override
    public void clearAss() {
    }

    @Override
    public void setSubtitleDelay(double seconds) {
    }

    @Override
    public void setAspect(String mode) {
        aspect = mode == null ? "fit" : mode;
        applyAspect();
    }

    private void applyAspect() {
        switch (aspect) {
            case "fill":
                frame.setResizeMode(AspectRatioFrameLayout.RESIZE_MODE_ZOOM);
                frame.setAspectRatio(videoRatio);
                break;
            case "stretch":
                frame.setResizeMode(AspectRatioFrameLayout.RESIZE_MODE_FILL);
                frame.setAspectRatio(videoRatio);
                break;
            case "16:9":
                frame.setResizeMode(AspectRatioFrameLayout.RESIZE_MODE_FIT);
                frame.setAspectRatio(16 / 9f);
                break;
            case "4:3":
                frame.setResizeMode(AspectRatioFrameLayout.RESIZE_MODE_FIT);
                frame.setAspectRatio(4 / 3f);
                break;
            case "21:9":
                frame.setResizeMode(AspectRatioFrameLayout.RESIZE_MODE_FIT);
                frame.setAspectRatio(21 / 9f);
                break;
            case "1:1":
                frame.setResizeMode(AspectRatioFrameLayout.RESIZE_MODE_FIT);
                frame.setAspectRatio(1f);
                break;
            default:
                frame.setResizeMode(AspectRatioFrameLayout.RESIZE_MODE_FIT);
                frame.setAspectRatio(videoRatio);
        }
    }

    @Override
    public boolean supportsEnhance() {
        return false;
    }

    @Override
    public void setEnhance(String scale, boolean interpolate) {
    }

    @Override
    public void setTransform(int rotation, boolean mirror) {
        this.rotation = ((rotation % 360) + 360) % 360;
        this.mirror = mirror;
        applyTransform();
    }

    /** 转 90° / 270° 时画面框的宽高对调，转回来正好铺在屏幕里 */
    private void applyTransform() {
        useTexture(rotation != 0 || mirror);
        boolean side = rotation == 90 || rotation == 270;
        int w = root.getWidth();
        int h = root.getHeight();
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) frame.getLayoutParams();
        int lw = side && h > 0 ? h : ViewGroup.LayoutParams.MATCH_PARENT;
        int lh = side && w > 0 ? w : ViewGroup.LayoutParams.MATCH_PARENT;
        if (lp.width != lw || lp.height != lh) {
            lp.width = lw;
            lp.height = lh;
            frame.setLayoutParams(lp);
        }
        frame.setRotation(rotation);
        frame.setScaleX(mirror ? -1f : 1f);
    }

    private void useTexture(boolean on) {
        boolean using = texture != null && texture.getParent() != null;
        if (on == using) return;
        FrameLayout.LayoutParams lp = new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT);
        if (on) {
            if (texture == null) texture = new TextureView(root.getContext());
            player.clearVideoSurfaceView(surface);
            frame.removeView(surface);
            frame.addView(texture, lp);
            player.setVideoTextureView(texture);
        } else {
            player.clearVideoTextureView(texture);
            frame.removeView(texture);
            frame.addView(surface, lp);
            player.setVideoSurfaceView(surface);
        }
    }

    @Override
    public void snapshot(File file, SnapshotCallback callback) {
        if (texture != null && texture.getParent() != null) {
            save(texture.getBitmap(), file, callback);
            return;
        }
        int w = surface.getWidth();
        int h = surface.getHeight();
        if (w <= 0 || h <= 0 || android.os.Build.VERSION.SDK_INT < android.os.Build.VERSION_CODES.N) {
            callback.done(null);
            return;
        }
        // SurfaceView 的画面用 PixelCopy 取
        android.graphics.Bitmap bitmap = android.graphics.Bitmap.createBitmap(w, h, android.graphics.Bitmap.Config.ARGB_8888);
        try {
            android.view.PixelCopy.request(surface, bitmap, result -> {
                if (result == android.view.PixelCopy.SUCCESS) {
                    save(bitmap, file, callback);
                } else {
                    bitmap.recycle();
                    callback.done(null);
                }
            }, new android.os.Handler(android.os.Looper.getMainLooper()));
        } catch (Exception e) {
            bitmap.recycle();
            callback.done(null);
        }
    }

    private void save(android.graphics.Bitmap bitmap, File file, SnapshotCallback callback) {
        if (bitmap == null) {
            callback.done(null);
            return;
        }
        new Thread(() -> {
            boolean ok;
            try (java.io.FileOutputStream out = new java.io.FileOutputStream(file)) {
                ok = bitmap.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, out);
            } catch (Exception e) {
                ok = false;
            }
            bitmap.recycle();
            boolean result = ok;
            root.post(() -> callback.done(result ? file : null));
        }, "ulw-media3-shot").start();
    }

    @Override
    public void release() {
        player.removeListener(this);
        player.release();
    }

    // ---------------------------------------------------------------- Player.Listener

    @Override
    public void onPlaybackStateChanged(int state) {
        if (state == Player.STATE_READY && !ready) {
            ready = true;
            listener.onReady();
        }
        if (state == Player.STATE_ENDED) listener.onEnded();
        listener.onStateChanged();
    }

    @Override
    public void onIsPlayingChanged(boolean isPlaying) {
        listener.onStateChanged();
    }

    @Override
    public void onPlayWhenReadyChanged(boolean playWhenReady, int reason) {
        listener.onStateChanged();
    }

    @Override
    public void onPlayerError(@NonNull PlaybackException error) {
        int code = error.errorCode;
        if (isNetwork(error)) {
            ready = false; // 接上以后再报一次 onReady
            listener.onDisconnected("网络出错：" + error.getErrorCodeName());
            return;
        }
        boolean unsupported = code == PlaybackException.ERROR_CODE_DECODER_INIT_FAILED
                || code == PlaybackException.ERROR_CODE_DECODER_QUERY_FAILED
                || code == PlaybackException.ERROR_CODE_DECODING_FAILED
                || code == PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES
                || code == PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED
                || code == PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED
                || code == PlaybackException.ERROR_CODE_PARSING_CONTAINER_MALFORMED
                || code == PlaybackException.ERROR_CODE_PARSING_MANIFEST_UNSUPPORTED
                || code == PlaybackException.ERROR_CODE_AUDIO_TRACK_INIT_FAILED;
        listener.onFailed("系统播放器出错：" + error.getErrorCodeName(), unsupported);
    }

    /** 连不上、断开、超时，或者电脑那边正在重启（5xx）；404 这类再试也没用的不算 */
    private static boolean isNetwork(PlaybackException error) {
        switch (error.errorCode) {
            case PlaybackException.ERROR_CODE_IO_UNSPECIFIED:
            case PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED:
            case PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT:
                return true;
            case PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS:
                for (Throwable t = error; t != null; t = t.getCause()) {
                    if (t instanceof HttpDataSource.InvalidResponseCodeException) {
                        return ((HttpDataSource.InvalidResponseCodeException) t).responseCode >= 500;
                    }
                }
                return false;
            default:
                return false;
        }
    }

    @Override
    public void onTracksChanged(@NonNull Tracks tracks) {
        // 有音轨 / 画面但系统一个都解不了（常见：AC3、DTS 音轨）：画面能出来但没声音，要换 mpv
        if (!reportedUnsupported) {
            String missing = null;
            if (hasOnlyUnsupported(tracks, C.TRACK_TYPE_VIDEO)) missing = "画面";
            else if (hasOnlyUnsupported(tracks, C.TRACK_TYPE_AUDIO)) missing = "音轨";
            if (missing != null) {
                reportedUnsupported = true;
                listener.onFailed("系统解不了这个视频的" + missing, true);
                return;
            }
        }
        listener.onTracksChanged();
    }

    private static boolean hasOnlyUnsupported(Tracks tracks, int type) {
        boolean any = false;
        for (Tracks.Group group : tracks.getGroups()) {
            if (group.getType() != type) continue;
            any = true;
            if (group.isSupported()) return false;
        }
        return any;
    }

    @Override
    public void onVideoSizeChanged(@NonNull VideoSize size) {
        if (size.width <= 0 || size.height <= 0) return;
        videoRatio = size.width * size.pixelWidthHeightRatio / size.height;
        applyAspect();
        listener.onVideoSize(size.width, size.height);
    }

}
