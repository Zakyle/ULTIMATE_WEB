package com.ultimate.remote;

import android.annotation.SuppressLint;
import android.app.Activity;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.IntentFilter;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.media.AudioAttributes;
import android.media.AudioFocusRequest;
import android.media.AudioManager;
import android.media.MediaMetadata;
import android.media.session.MediaSession;
import android.media.session.PlaybackState;
import android.net.wifi.WifiManager;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.os.SystemClock;

import androidx.annotation.NonNull;

import okhttp3.Request;
import okhttp3.Response;

/**
 * 把原生播放器接到系统的媒体控制：耳机 / 蓝牙按键、锁屏和通知栏的播放卡片、拔耳机自动暂停。
 * 通知由 PlaybackService 挂着（安卓要求后台出声必须有前台服务）。都在主线程调用。
 */
final class PlaybackSession {
    interface Controls {
        void play();

        void pause();

        void next();

        void previous();

        void seekTo(double seconds);

        void seekBy(int direction);
    }

    static final String ACTION_TOGGLE = "ulw.toggle";
    static final String ACTION_NEXT = "ulw.next";
    static final String ACTION_PREV = "ulw.prev";
    static final String ACTION_STOP = "ulw.stop";
    private static final String CHANNEL = "playback";
    /** 后台暂停这么久还没继续，就把通知收掉 */
    private static final long IDLE_STOP_MS = 10 * 60_000;
    /** 后台放完一集到下一集开始之间，别马上让 CPU 睡 */
    private static final long LOCK_GRACE_MS = 30_000;

    @SuppressLint("StaticFieldLeak") // 播放器关掉时 release 会清掉
    private static PlaybackSession current;

    private final Context context;
    private final String pin;
    private final Controls controls;
    private final AppLock lock;
    private final MediaSession session;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final PowerManager.WakeLock wakeLock;
    private final WifiManager.WifiLock wifiLock;
    private final Runnable idleStop = this::stopService;
    private final Runnable updateLocks = this::updateLocks;

    // ---- 音频焦点：Media3 自己会管，mpv 不会，来电话、别的应用出声时要替它暂停
    private final AudioManager audio;
    private final AudioFocusRequest focus;
    private boolean focused;
    private boolean pausedByFocus;

    private String title = "";
    private String artist = "";
    private String artUrl = "";
    private Bitmap art;
    private boolean playing;
    private boolean hasPrev;
    private boolean hasNext;
    private double duration;
    private float rate = 1;
    private double lastPosition = -1;
    private long lastAt;
    private boolean background;
    private boolean serviceOn;
    private boolean released;

    /** 拔掉耳机、蓝牙断开：暂停，别突然外放 */
    private final BroadcastReceiver noisy = new BroadcastReceiver() {
        @Override
        public void onReceive(Context c, Intent intent) {
            if (playing) controls.pause();
        }
    };

    PlaybackSession(Activity activity, String pin, Controls controls) {
        this.context = activity.getApplicationContext();
        this.pin = pin;
        this.controls = controls;
        lock = new AppLock(context);
        session = new MediaSession(context, "Ultimate");
        session.setCallback(new MediaSession.Callback() {
            @Override
            public void onPlay() {
                controls.play();
            }

            @Override
            public void onPause() {
                controls.pause();
            }

            @Override
            public void onStop() {
                controls.pause();
            }

            @Override
            public void onSkipToNext() {
                if (hasNext) controls.next();
            }

            @Override
            public void onSkipToPrevious() {
                if (hasPrev) controls.previous();
            }

            @Override
            public void onSeekTo(long pos) {
                controls.seekTo(pos / 1000.0);
            }

            @Override
            public void onFastForward() {
                controls.seekBy(1);
            }

            @Override
            public void onRewind() {
                controls.seekBy(-1);
            }
        }, ui);
        session.setSessionActivity(openApp());
        session.setActive(true);
        context.registerReceiver(noisy, new IntentFilter(AudioManager.ACTION_AUDIO_BECOMING_NOISY));
        wakeLock = ((PowerManager) context.getSystemService(Context.POWER_SERVICE))
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "ultimate:playback");
        wakeLock.setReferenceCounted(false);
        wifiLock = wifiLock();
        NotificationChannel channel = new NotificationChannel(CHANNEL, "正在播放", NotificationManager.IMPORTANCE_LOW);
        channel.setShowBadge(false);
        notifications().createNotificationChannel(channel);
        audio = (AudioManager) context.getSystemService(Context.AUDIO_SERVICE);
        focus = new AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
                .setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
                .setOnAudioFocusChangeListener(this::onFocusChange, ui)
                .build();
        current = this;
    }

    private void onFocusChange(int change) {
        if (released) return;
        if (change == AudioManager.AUDIOFOCUS_GAIN) {
            boolean resume = pausedByFocus;
            pausedByFocus = false;
            if (resume) controls.play();
        } else if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) {
            boolean was = playing;
            if (change == AudioManager.AUDIOFOCUS_LOSS) focused = false;
            if (was) controls.pause();
            // 短暂的（电话、语音提示）结束后接着放；被别的播放器抢走就不再自己响起来
            pausedByFocus = was && change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT;
        }
    }

    private void updateFocus(boolean wanted) {
        if (wanted) {
            pausedByFocus = false;
            if (!focused) focused = audio.requestAudioFocus(focus) == AudioManager.AUDIOFOCUS_REQUEST_GRANTED;
        } else if (focused && !pausedByFocus) {
            focused = false;
            audio.abandonAudioFocusRequest(focus);
        }
    }

    @SuppressWarnings("deprecation") // 新的低延迟模式只在亮屏时有效，这里正是要熄屏时别断
    private WifiManager.WifiLock wifiLock() {
        WifiManager.WifiLock lock = ((WifiManager) context.getSystemService(Context.WIFI_SERVICE))
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "ultimate:playback");
        lock.setReferenceCounted(false);
        return lock;
    }

    /** 标题、封面、有没有上一个 / 下一个 */
    void setInfo(String newTitle, String newArtist, String newArtUrl, boolean prev, boolean next) {
        if (released) return;
        boolean artChanged = !newArtUrl.equals(artUrl);
        if (!artChanged && newTitle.equals(title) && newArtist.equals(artist) && prev == hasPrev && next == hasNext) return;
        title = newTitle;
        artist = newArtist;
        hasPrev = prev;
        hasNext = next;
        if (artChanged) {
            artUrl = newArtUrl;
            art = null;
            loadArt(newArtUrl);
        }
        pushMetadata();
        pushState(lastPosition);
        refreshNotification();
    }

    /** 播放状态；每秒都可以调，没变化就什么都不做 */
    void setState(boolean nowPlaying, double position, double total, double speed, boolean manageFocus) {
        if (released) return;
        if (nowPlaying && manageFocus) updateFocus(true);
        else if (nowPlaying) updateFocus(false);
        long now = SystemClock.elapsedRealtime();
        double expected = lastPosition + (playing ? (now - lastAt) / 1000.0 * rate : 0);
        boolean lengthChanged = Math.abs(total - duration) > 0.5;
        boolean playChanged = nowPlaying != playing;
        // 系统按速度自己推算进度，只有跳转、变速、暂停时才要告诉它
        if (!playChanged && !lengthChanged && Math.abs(speed - rate) < 0.001 && lastPosition >= 0
                && Math.abs(position - expected) < 1.5) return;
        playing = nowPlaying;
        duration = total;
        rate = (float) speed;
        if (lengthChanged) pushMetadata();
        pushState(position);
        if (playChanged) {
            ui.removeCallbacks(idleStop);
            if (playing) startService();
            else if (background) ui.postDelayed(idleStop, IDLE_STOP_MS);
            refreshNotification();
            ui.removeCallbacks(updateLocks);
            if (playing) updateLocks();
            else ui.postDelayed(updateLocks, LOCK_GRACE_MS);
        }
    }

    void setBackground(boolean on) {
        if (released || background == on) return;
        background = on;
        // 放着的时候可能刚设了锁屏码
        if (on) republish();
        ui.removeCallbacks(idleStop);
        if (on && !playing) ui.postDelayed(idleStop, IDLE_STOP_MS);
        updateLocks();
    }

    /** 熄屏后还在放：别让 CPU 和 Wi-Fi 睡过去 */
    private void updateLocks() {
        boolean hold = playing && background && !released;
        try {
            if (hold && !wakeLock.isHeld()) wakeLock.acquire(6 * 3600_000L);
            if (!hold && wakeLock.isHeld()) wakeLock.release();
            if (hold && !wifiLock.isHeld()) wifiLock.acquire();
            if (!hold && wifiLock.isHeld()) wifiLock.release();
        } catch (Exception ignored) {
        }
    }

    /** 设了锁屏码、又没关掉「隐藏正在播放的片名」：对系统只说是 Ultimate */
    private boolean secret() {
        return lock.enabled() && lock.hideMedia();
    }

    private void republish() {
        pushMetadata();
        refreshNotification();
    }

    /** 设置改了 */
    static void refresh() {
        if (current != null && !current.released) current.republish();
    }

    private void pushMetadata() {
        boolean secret = secret();
        MediaMetadata.Builder b = new MediaMetadata.Builder()
                .putString(MediaMetadata.METADATA_KEY_TITLE, secret ? "Ultimate" : title)
                .putString(MediaMetadata.METADATA_KEY_ARTIST, secret ? "" : artist)
                .putLong(MediaMetadata.METADATA_KEY_DURATION, Math.round(duration * 1000));
        if (art != null && !secret) b.putBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART, art);
        session.setMetadata(b.build());
    }

    private void pushState(double position) {
        lastPosition = Math.max(0, position);
        lastAt = SystemClock.elapsedRealtime();
        long actions = PlaybackState.ACTION_PLAY | PlaybackState.ACTION_PAUSE | PlaybackState.ACTION_PLAY_PAUSE
                | PlaybackState.ACTION_SEEK_TO | PlaybackState.ACTION_FAST_FORWARD | PlaybackState.ACTION_REWIND;
        if (hasNext) actions |= PlaybackState.ACTION_SKIP_TO_NEXT;
        if (hasPrev) actions |= PlaybackState.ACTION_SKIP_TO_PREVIOUS;
        session.setPlaybackState(new PlaybackState.Builder().setActions(actions)
                .setState(playing ? PlaybackState.STATE_PLAYING : PlaybackState.STATE_PAUSED,
                        Math.round(lastPosition * 1000), playing ? rate : 0)
                .build());
    }

    private void loadArt(String url) {
        if (!url.startsWith("http")) return;
        new Thread(() -> {
            Bitmap result = null;
            try (Response response = Http.client(pin).newCall(new Request.Builder().url(url).build()).execute()) {
                if (response.isSuccessful() && response.body() != null) {
                    byte[] bytes = response.body().bytes();
                    BitmapFactory.Options o = new BitmapFactory.Options();
                    o.inJustDecodeBounds = true;
                    BitmapFactory.decodeByteArray(bytes, 0, bytes.length, o);
                    o.inSampleSize = Math.max(1, Integer.highestOneBit(Math.max(1, Math.max(o.outWidth, o.outHeight) / 512)));
                    o.inJustDecodeBounds = false;
                    result = BitmapFactory.decodeByteArray(bytes, 0, bytes.length, o);
                }
            } catch (Exception ignored) {
            }
            Bitmap done = result;
            ui.post(() -> {
                if (released || done == null || !url.equals(artUrl)) return;
                art = done;
                pushMetadata();
                refreshNotification();
            });
        }, "ulw-art").start();
    }

    // ---------------------------------------------------------------- 通知

    private NotificationManager notifications() {
        return (NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE);
    }

    private PendingIntent openApp() {
        Intent intent = new Intent(context, MainActivity.class).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP);
        return PendingIntent.getActivity(context, 0, intent, PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
    }

    private Notification.Action action(int icon, String label, String name) {
        Intent intent = new Intent(context, PlaybackService.class).setAction(name);
        PendingIntent pending = PendingIntent.getService(context, name.hashCode(), intent,
                PendingIntent.FLAG_UPDATE_CURRENT | PendingIntent.FLAG_IMMUTABLE);
        return new Notification.Action.Builder(android.graphics.drawable.Icon.createWithResource(context, icon), label, pending).build();
    }

    private Notification build() {
        boolean secret = secret();
        Notification.MediaStyle style = new Notification.MediaStyle().setMediaSession(session.getSessionToken());
        Notification.Builder b = new Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.vp_play)
                .setContentTitle(secret || title.isEmpty() ? "Ultimate" : title)
                .setContentText(secret ? "" : artist)
                .setContentIntent(openApp())
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setShowWhen(false)
                .setOngoing(playing);
        if (art != null && !secret) b.setLargeIcon(art);
        int count = 0;
        if (hasPrev) {
            b.addAction(action(R.drawable.vp_prev, "上一个", ACTION_PREV));
            count++;
        }
        b.addAction(playing ? action(R.drawable.vp_pause, "暂停", ACTION_TOGGLE) : action(R.drawable.vp_play, "播放", ACTION_TOGGLE));
        count++;
        if (hasNext) {
            b.addAction(action(R.drawable.vp_next, "下一个", ACTION_NEXT));
            count++;
        }
        int[] compact = new int[count];
        for (int i = 0; i < count; i++) compact[i] = i;
        return b.setStyle(style.setShowActionsInCompactView(compact)).build();
    }

    private void refreshNotification() {
        if (!serviceOn) return;
        try {
            notifications().notify(PlaybackService.ID, build());
        } catch (Exception ignored) {
        }
    }

    private void startService() {
        if (serviceOn) return;
        try {
            context.startForegroundService(new Intent(context, PlaybackService.class));
            serviceOn = true;
        } catch (Exception ignored) {
            // 系统不让在后台起前台服务：照样能放，只是没有通知
        }
    }

    private void stopService() {
        if (!serviceOn) return;
        serviceOn = false;
        PlaybackService.finish();
    }

    void release() {
        if (released) return;
        released = true;
        playing = false;
        ui.removeCallbacksAndMessages(null);
        updateLocks();
        pausedByFocus = false;
        updateFocus(false);
        stopService();
        try {
            context.unregisterReceiver(noisy);
        } catch (Exception ignored) {
        }
        session.setActive(false);
        session.release();
        if (current == this) current = null;
    }

    // ---------------------------------------------------------------- 给 PlaybackService 用

    /** 没有在放的东西时返回 null */
    static Notification notification() {
        return current == null || !current.serviceOn ? null : current.build();
    }

    /** 系统要求起了前台服务就必须挂一个通知；刚起来播放器就关了时用这个顶一下 */
    static Notification placeholder(@NonNull Context context) {
        ((NotificationManager) context.getSystemService(Context.NOTIFICATION_SERVICE)).createNotificationChannel(
                new NotificationChannel(CHANNEL, "正在播放", NotificationManager.IMPORTANCE_LOW));
        return new Notification.Builder(context, CHANNEL).setSmallIcon(R.drawable.vp_play).setContentTitle("Ultimate").build();
    }

    static void perform(String action) {
        if (current == null || action == null) return;
        Controls c = current.controls;
        switch (action) {
            case ACTION_TOGGLE:
                if (current.playing) c.pause();
                else c.play();
                break;
            case ACTION_NEXT:
                c.next();
                break;
            case ACTION_PREV:
                c.previous();
                break;
            case ACTION_STOP:
                c.pause();
                break;
            default:
                break;
        }
    }
}
