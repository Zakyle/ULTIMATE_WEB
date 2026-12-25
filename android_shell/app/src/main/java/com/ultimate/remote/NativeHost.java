package com.ultimate.remote;

import android.app.Activity;

import org.json.JSONObject;

/**
 * 原生播放器 / 漫画查看器和外壳之间的接口（MainActivity 实现）。
 * 原生页面是盖在网页上面的一层，网页一直活着：进度、字幕、选集这些仍由网页处理。
 */
interface NativeHost {
    Activity activity();

    /** 当前连接的电脑 scheme://host:port */
    String origin();

    /** 电脑证书指纹，http 时为 null */
    String pin();

    /** 通知网页：window.__ulwApp.emit(type, data) */
    void emit(String type, JSONObject data);

    /** 原生页面关掉了：移走这一层，恢复系统栏和屏幕方向 */
    void closeOverlay(Object overlay);

    /** 进入沉浸式（隐藏状态栏和导航栏） */
    void setImmersive(boolean on);

    /** 请求屏幕方向（ActivityInfo.SCREEN_ORIENTATION_*），关掉原生页面时恢复 */
    void requestOrientation(int orientation);

    /** 播放器在窗口和全屏之间怎么切 */
    PlayerWindow playerWindow();

    void toast(String text);

    /** 能不能开小窗 */
    boolean pipSupported();

    void enterPip();

    interface FileCallback {
        /** 取消时为 null */
        void done(android.net.Uri uri);
    }

    /** 让用户挑一个文件 */
    void pickFile(FileCallback callback);
}
