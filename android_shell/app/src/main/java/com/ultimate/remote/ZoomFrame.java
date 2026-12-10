package com.ultimate.remote;

import android.annotation.SuppressLint;
import android.content.Context;
import android.view.GestureDetector;
import android.view.MotionEvent;
import android.view.ScaleGestureDetector;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;

import androidx.recyclerview.widget.RecyclerView;

/**
 * 条漫模式的缩放：把里面的列表整体放大。
 * 放大 s 倍时列表的高度改成 屏幕高 / s，再按 s 倍画，正好铺满屏幕；
 * 上下滚动仍是列表自己滚（手指移多少内容就跟多少），左右由这里平移。
 */
@SuppressLint("ViewConstructor")
final class ZoomFrame extends FrameLayout {
    interface TapListener {
        void onTap(float x, float y);
    }

    private static final float MAX = 3f;

    private final RecyclerView list;
    private final ScaleGestureDetector scaleDetector;
    private final GestureDetector tapDetector;
    private final TapListener tapListener;
    private float scale = 1f;
    private float tx;
    private boolean scaling;
    private float lastX;
    private int activePointer = -1;

    ZoomFrame(Context context, RecyclerView list, TapListener tapListener) {
        super(context);
        this.list = list;
        this.tapListener = tapListener;
        addView(list, new FrameLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT));
        list.setPivotX(0);
        list.setPivotY(0);
        scaleDetector = new ScaleGestureDetector(context, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
            @Override
            public boolean onScaleBegin(ScaleGestureDetector d) {
                scaling = true;
                return true;
            }

            @Override
            public boolean onScale(ScaleGestureDetector d) {
                zoomTo(scale * d.getScaleFactor(), d.getFocusX(), d.getFocusY());
                return true;
            }
        });
        tapDetector = new GestureDetector(context, new GestureDetector.SimpleOnGestureListener() {
            @Override
            public boolean onSingleTapConfirmed(MotionEvent e) {
                tapListener.onTap(e.getX(), e.getY());
                return true;
            }

            @Override
            public boolean onDoubleTap(MotionEvent e) {
                zoomTo(scale > 1.05f ? 1f : 2f, e.getX(), e.getY());
                return true;
            }
        });
    }

    float scale() {
        return scale;
    }

    void reset() {
        zoomTo(1f, 0, 0);
    }

    private void zoomTo(float next, float fx, float fy) {
        next = Math.max(1f, Math.min(MAX, next));
        float old = scale;
        if (Math.abs(next - old) < 0.001f && next != 1f) return;
        // 横向：焦点下的内容不动
        float contentX = (fx - tx) / old;
        scale = next;
        tx = fx - contentX * next;
        clampX();
        // 纵向：列表视口变成 高/scale，滚一下让焦点下的内容不动
        int dy = Math.round(fy / old - fy / next);
        ViewGroup.LayoutParams lp = list.getLayoutParams();
        int height = getHeight() > 0 ? Math.round(getHeight() / next) : ViewGroup.LayoutParams.MATCH_PARENT;
        if (next == 1f) height = ViewGroup.LayoutParams.MATCH_PARENT;
        if (lp.height != height) {
            lp.height = height;
            list.setLayoutParams(lp);
        }
        list.setScaleX(next);
        list.setScaleY(next);
        list.setTranslationX(tx);
        if (dy != 0) list.scrollBy(0, dy);
    }

    private void clampX() {
        float min = getWidth() - getWidth() * scale;
        tx = Math.max(min, Math.min(0, tx));
        if (scale == 1f) tx = 0;
    }

    @Override
    public boolean dispatchTouchEvent(MotionEvent e) {
        scaleDetector.onTouchEvent(e);
        tapDetector.onTouchEvent(e);
        int action = e.getActionMasked();
        if (action == MotionEvent.ACTION_DOWN) {
            scaling = false;
            activePointer = e.getPointerId(0);
            lastX = e.getX();
        }
        // 放大时单指左右拖：平移
        if (scale > 1f && e.getPointerCount() == 1 && action == MotionEvent.ACTION_MOVE) {
            int index = e.findPointerIndex(activePointer);
            if (index >= 0) {
                float x = e.getX(index);
                tx += x - lastX;
                lastX = x;
                clampX();
                list.setTranslationX(tx);
            }
        }
        if (action == MotionEvent.ACTION_POINTER_UP || action == MotionEvent.ACTION_UP) {
            activePointer = e.getPointerId(e.getActionIndex() == 0 && e.getPointerCount() > 1 ? 1 : 0);
            int index = e.findPointerIndex(activePointer);
            if (index >= 0) lastX = e.getX(index);
        }
        if (scaling || e.getPointerCount() > 1) {
            // 双指时列表不要跟着滚
            if (action == MotionEvent.ACTION_POINTER_DOWN) {
                MotionEvent cancel = MotionEvent.obtain(e);
                cancel.setAction(MotionEvent.ACTION_CANCEL);
                super.dispatchTouchEvent(cancel);
                cancel.recycle();
            }
            if (action == MotionEvent.ACTION_UP || action == MotionEvent.ACTION_CANCEL) scaling = false;
            return true;
        }
        return super.dispatchTouchEvent(e);
    }

    @Override
    protected void onSizeChanged(int w, int h, int oldw, int oldh) {
        super.onSizeChanged(w, h, oldw, oldh);
        if (scale != 1f) post(this::reset);
    }

    View list() {
        return list;
    }
}
