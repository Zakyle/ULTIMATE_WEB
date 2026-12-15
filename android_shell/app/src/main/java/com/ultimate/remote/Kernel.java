package com.ultimate.remote;

import android.view.View;

import java.io.File;
import java.util.List;

/**
 * 播放内核：Media3（安卓系统播放器，硬解省电）或 mpv（自带 FFmpeg，什么格式都能放）。
 * 所有方法都在主线程调用；Listener 也在主线程回调。
 */
interface Kernel {
    interface Listener {
        /** 打开了，时长已知 */
        void onReady();

        /** 播放 / 暂停 / 缓冲变了 */
        void onStateChanged();

        void onEnded();

        /** unsupported：这个内核解不了（换另一个内核可能行）；否则是别的问题 */
        void onFailed(String message, boolean unsupported);

        /** 网络断了，已经停下来；位置还在，调 reconnect() 接着放，接上以后会再报一次 onReady */
        void onDisconnected(String message);

        /** 网络断了，内核自己在重试，还没停下来 */
        void onNetworkWait();

        void onVideoSize(int width, int height);

        void onTracksChanged();
    }

    final class Track {
        final String id;
        final String label;
        final boolean selected;

        Track(String id, String label, boolean selected) {
            this.id = id;
            this.label = label;
            this.selected = selected;
        }
    }

    /** media3 / mpv */
    String name();

    View view();

    void load(String url, double startSeconds);

    /** 断网之后从原来的位置接着放 */
    void reconnect();

    /** 应用在后台：没有画面，也要能换下一集接着出声 */
    void setBackground(boolean on);

    void play();

    void pause();

    boolean isPlaying();

    boolean isBuffering();

    void seek(double seconds);

    /**
     * 拖动进度时反复调：主画面跟着显示那一处，不出声；来不及显示的中间位置自动跳过。
     * tolerance：允许差几秒，好直接用附近的关键帧。拖完一定要调 endScrub。
     */
    void scrubTo(double seconds, double tolerance);

    /** 拖完了：准确跳到这里，恢复拖动前的播放 / 暂停 */
    void endScrub(double seconds);

    double position();

    double duration();

    double bufferedEnd();

    void setRate(float rate);

    List<Track> audioTracks();

    void selectAudio(String id);

    /** 视频文件里自带的字幕 */
    List<Track> subtitleTracks();

    /** id 为 null 表示关掉 */
    void selectSubtitle(String id);

    /** 能画 ASS 特效字幕（只有 mpv 能） */
    boolean supportsAss();

    void loadAss(File file);

    void clearAss();

    void setSubtitleDelay(double seconds);

    /** fit / fill / stretch / 16:9 / 4:3 / 21:9 / 1:1 */
    void setAspect(String mode);

    /** 画质增强（只有 mpv 能做）：超分 off / lanczos / anime4k，补帧（帧混合到屏幕刷新率） */
    boolean supportsEnhance();

    void setEnhance(String scale, boolean interpolate);

    /** 画面旋转（0 / 90 / 180 / 270）和左右镜像 */
    void setTransform(int rotation, boolean mirror);

    interface SnapshotCallback {
        /** 失败时 file 为 null */
        void done(File file);
    }

    /** 截一帧原画面存到 file（主线程回调） */
    void snapshot(File file, SnapshotCallback callback);

    void release();
}
