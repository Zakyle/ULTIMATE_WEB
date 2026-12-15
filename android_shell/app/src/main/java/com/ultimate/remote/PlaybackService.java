package com.ultimate.remote;

import android.annotation.SuppressLint;
import android.app.Notification;
import android.app.Service;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.IBinder;

/** 播放时挂着的前台服务：有它，锁屏和切到后台时系统才不会掐掉播放。真正的播放在 PlayerOverlay 里。 */
public class PlaybackService extends Service {
    static final int ID = 41;
    @SuppressLint("StaticFieldLeak") // onDestroy 会清掉
    private static PlaybackService running;

    /**
     * 停掉。刚要求启动、还没真正起来时不能直接停（系统会当成违规让应用崩溃），
     * 那种情况等它起来后看到没有要放的，自己退。
     */
    static void finish() {
        PlaybackService service = running;
        if (service == null) return;
        running = null;
        service.stopForeground(STOP_FOREGROUND_REMOVE);
        service.stopSelf();
    }

    @Override
    public void onDestroy() {
        if (running == this) running = null;
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        Notification notification = PlaybackSession.notification();
        boolean alive = notification != null;
        if (!alive) notification = PlaybackSession.placeholder(this);
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK);
            } else {
                startForeground(ID, notification);
            }
        } catch (Exception ignored) {
        }
        if (!alive) {
            stopForeground(STOP_FOREGROUND_REMOVE);
            stopSelf(startId); // 后面又来了新的启动请求就不停
            return START_NOT_STICKY;
        }
        running = this;
        if (intent != null) PlaybackSession.perform(intent.getAction());
        return START_NOT_STICKY;
    }

    /** 从最近任务里划掉：一起停 */
    @Override
    public void onTaskRemoved(Intent rootIntent) {
        PlaybackSession.perform(PlaybackSession.ACTION_STOP);
        finish();
        super.onTaskRemoved(rootIntent);
    }
}
