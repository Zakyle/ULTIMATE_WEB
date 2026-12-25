package com.ultimate.remote;

import android.app.Activity;
import android.content.pm.ActivityInfo;
import android.content.res.Configuration;
import android.graphics.Rect;
import android.provider.Settings;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.OrientationEventListener;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;

import org.json.JSONObject;

/**
 * 原生播放器放在详情页的窗口里，还是铺满全屏。
 * - 窗口的位置由网页给（player.open 的 inline、player.layout），是在整个页面里的位置。
 *   往下滚时上沿停在顶栏下面，下沿继续跟着页面走，画面随之缩小，缩到最小就固定住。
 *   只改缩放不改尺寸：改尺寸每一帧都要重新分配画面，会卡、会闪黑
 * - 手机横过来进全屏、转回来退出；平板常横着用，只听按钮的
 * - 用按钮进全屏时先锁成横屏，等手机真的横过来再放开，之后转回竖屏就能退出；退出时反过来
 */
final class PlayerWindow {
    interface Page {
        /** 网页，窗口位置是相对它左上角的 */
        View web();

        /** 网页被连接页等盖住了，窗口也不能露出来 */
        boolean covered();

        boolean tablet();

        void setImmersive(boolean on);

        /** 小窗里，或者刚从小窗出来，这时的横竖屏变化不算转屏 */
        boolean inPip();
    }

    private static final int HOLD_NONE = 0;
    private static final int HOLD_LANDSCAPE = 1;
    private static final int HOLD_PORTRAIT = 2;

    private final Activity activity;
    private final Page page;
    private PlayerOverlay player;
    /** 横屏、竖屏时网页给的位置（设备像素，从页面最上面算起） */
    private Rect landscapeSlot;
    private Rect portraitSlot;
    private boolean slotHidden;
    /** 往下滚时上沿停在哪里（相对网页左上角）、最小缩到多高 */
    private int pinTop;
    private int minHeight;
    private int radius;
    private boolean full = true;
    /** 这次全屏是转屏进来的 */
    private boolean byRotation;
    /** 用户在播放器里按了「旋转屏幕」：横竖由他定，不跟着退出 */
    private boolean byHand;
    private int hold = HOLD_NONE;
    private OrientationEventListener tilt;

    PlayerWindow(Activity activity, Page page) {
        this.activity = activity;
        this.page = page;
    }

    // ---------------------------------------------------------------- 播放器打开 / 关闭

    /** 播放器刚建好、还没加到界面上 */
    void attach(PlayerOverlay overlay) {
        player = overlay;
        byRotation = false;
        byHand = false;
        // 横着拿手机点播放：窗口在横屏里太小，直接全屏
        full = !hasSlot() || (!page.tablet() && landscape());
        byRotation = full && hasSlot();
        overlay.setInline(!full);
    }

    void detach() {
        player = null;
        landscapeSlot = null;
        portraitSlot = null;
        slotHidden = false;
        full = true;
        setHold(HOLD_NONE);
    }

    boolean isFull() {
        return full;
    }

    /** 详情页里留着窗口位置：退出全屏是回到窗口，不是关掉 */
    boolean hasSlot() {
        return landscapeSlot != null || portraitSlot != null;
    }

    /** 网页重新打开了（换了地址）：旧位置不算数，等它重新给 */
    void forgetSlot() {
        landscapeSlot = null;
        portraitSlot = null;
    }

    // ---------------------------------------------------------------- 位置

    void setSlot(JSONObject data) {
        if (data == null || activity.isInPictureInPictureMode()) return;
        int x = data.optInt("x");
        int y = data.optInt("y");
        int w = data.optInt("w");
        int h = data.optInt("h");
        if (w <= 0 || h <= 0) return;
        Rect rect = new Rect(x, y, x + w, y + h);
        if (landscape()) landscapeSlot = rect;
        else portraitSlot = rect;
        slotHidden = data.optBoolean("hidden");
        pinTop = data.optInt("pin");
        minHeight = data.optInt("min");
        radius = data.optInt("radius");
        place();
    }

    private Rect slot() {
        Rect exact = landscape() ? landscapeSlot : portraitSlot;
        return exact != null ? exact : landscapeSlot != null ? landscapeSlot : portraitSlot;
    }

    /** 按现在的状态摆好播放器 */
    void place() {
        if (player == null || player.getParent() == null) return;
        View web = page.web();
        Rect slot = slot();
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) player.getLayoutParams();
        boolean window = !full && !page.inPip();
        // 网页还没重新给位置时留在原处
        if (window && (slot == null || web == null)) return;
        int width = window ? slot.width() : ViewGroup.LayoutParams.MATCH_PARENT;
        int height = window ? slot.height() : ViewGroup.LayoutParams.MATCH_PARENT;
        int left = window ? web.getLeft() + slot.left : 0;
        int top = window ? web.getTop() : 0;
        if (lp.width != width || lp.height != height || lp.leftMargin != left || lp.topMargin != top
                || lp.gravity != (Gravity.TOP | Gravity.LEFT)) {
            lp.width = width;
            lp.height = height;
            lp.leftMargin = left;
            lp.topMargin = top;
            lp.gravity = Gravity.TOP | Gravity.LEFT;
            player.setLayoutParams(lp);
        }
        player.setCorner(window ? radius : 0);
        if (window) {
            follow();
        } else {
            player.setTranslationY(0);
            player.setScaleX(1);
            player.setScaleY(1);
        }
    }

    /** 网页滚动了：窗口跟着缩小、停住，和网页在同一帧里动 */
    void follow() {
        if (player == null || full || page.inPip()) return;
        View web = page.web();
        Rect slot = slot();
        if (slot == null || web == null) return;
        // 网页弹出菜单、对话框：整个挪出屏幕让开。不用隐藏，隐藏会拆掉画面，回来要黑一下
        if (slotHidden || page.covered()) {
            player.setTranslationY(-100_000f);
            return;
        }
        int top = slot.top - web.getScrollY();
        float scale = 1;
        if (top < pinTop) {
            int height = Math.max(Math.max(1, Math.min(minHeight, slot.height())), slot.height() - (pinTop - top));
            scale = height / (float) slot.height();
            top = pinTop;
        }
        player.setPivotX(slot.width() / 2f);
        player.setPivotY(0);
        player.setScaleX(scale);
        player.setScaleY(scale);
        player.setTranslationY(top);
    }

    // ---------------------------------------------------------------- 进出全屏

    /** 播放器上的按钮、返回键 */
    void setFull(boolean on) {
        if (player == null || on == full || (!on && !hasSlot())) return;
        byRotation = false;
        change(on);
        if (on) {
            player.orientForVideo();
        } else if (!page.tablet() && landscape()) {
            // 手机还横着拿：先转回竖屏，等手机竖过来再放开
            activity.setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_SENSOR_PORTRAIT);
            setHold(HOLD_PORTRAIT);
        } else {
            activity.setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED);
            setHold(HOLD_NONE);
        }
    }

    private void change(boolean on) {
        full = on;
        byHand = false;
        page.setImmersive(on);
        player.setInline(!on);
        place();
    }

    /** 播放器要求的方向。没有窗口位置时照旧锁着，直到关掉 */
    void requestOrientation(int orientation, boolean hand) {
        activity.setRequestedOrientation(orientation);
        if (hand) byHand = true;
        boolean follow = !hand && hasSlot() && !page.tablet()
                && orientation == ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE;
        setHold(follow ? HOLD_LANDSCAPE : HOLD_NONE);
    }

    /** 屏幕转了（onConfigurationChanged） */
    void onRotated() {
        if (player == null) return;
        if (hasSlot() && !page.tablet() && !page.inPip() && !activity.isInMultiWindowMode()) {
            if (landscape()) {
                if (!full) {
                    byRotation = true;
                    change(true);
                }
            } else if (full && !byHand && (byRotation || player.videoRatio() >= 1)) {
                byRotation = false;
                change(false);
                activity.setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED);
                setHold(HOLD_NONE);
            }
        }
        place();
    }

    private boolean landscape() {
        return activity.getResources().getConfiguration().orientation == Configuration.ORIENTATION_LANDSCAPE;
    }

    // ---------------------------------------------------------------- 等手机真的转到那个方向

    private void setHold(int value) {
        hold = value;
        watchTilt(value != HOLD_NONE);
    }

    /** 应用不在屏幕上时不用听传感器 */
    void setActive(boolean on) {
        watchTilt(on && hold != HOLD_NONE);
    }

    private void watchTilt(boolean on) {
        if (!on) {
            if (tilt != null) tilt.disable();
            return;
        }
        if (tilt == null) {
            tilt = new OrientationEventListener(activity) {
                @Override
                public void onOrientationChanged(int degrees) {
                    if (degrees != ORIENTATION_UNKNOWN) onTilt(degrees);
                }
            };
        }
        if (tilt.canDetectOrientation()) tilt.enable();
    }

    private void onTilt(int degrees) {
        int off = degrees % 180;
        boolean sideways = off > 60 && off < 120;
        boolean upright = off < 30 || off > 150;
        if (hold == HOLD_LANDSCAPE && sideways) {
            // 系统关了自动旋转时放开会立刻弹回竖屏，就一直锁着，用按钮退出
            if (!autoRotate()) return;
        } else if (hold != HOLD_PORTRAIT || !upright) {
            return;
        }
        setHold(HOLD_NONE);
        activity.setRequestedOrientation(ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED);
    }

    private boolean autoRotate() {
        return Settings.System.getInt(activity.getContentResolver(), Settings.System.ACCELEROMETER_ROTATION, 0) == 1;
    }

    // ---------------------------------------------------------------- 窗口上竖着滑：滚网页

    /** 把落在窗口上的手指动作转给网页；e 的坐标是播放器里的 */
    void scrollPage(MotionEvent e, int action, float x, float y) {
        View web = page.web();
        if (web == null || player == null) return;
        float px = player.getPivotX() + (x - player.getPivotX()) * player.getScaleX();
        float py = player.getTranslationY() + y * player.getScaleY();
        MotionEvent copy = MotionEvent.obtain(e.getDownTime(), e.getEventTime(), action,
                player.getLeft() + px - web.getLeft(), player.getTop() + py - web.getTop(), 0);
        web.dispatchTouchEvent(copy);
        copy.recycle();
    }
}
