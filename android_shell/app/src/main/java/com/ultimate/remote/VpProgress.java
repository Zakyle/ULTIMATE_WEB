package com.ultimate.remote;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.Rect;
import android.graphics.RectF;
import android.os.Handler;
import android.os.Looper;
import android.util.Base64;
import android.util.LruCache;
import android.view.MotionEvent;
import android.view.View;
import android.view.ViewConfiguration;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import okhttp3.Request;
import okhttp3.Response;

/**
 * 进度条（.vp-progress）：4dp 轨道（拖动时 6dp），已缓冲 / 已播放，片头片尾黄色标记，白色圆点带主题色光圈。
 * 拖动时上方显示缩略图和时间（.vp-preview）：电脑生成过雪碧图的用雪碧图，否则按需取单张截图（顺序见 SeekFrames）。
 */
final class VpProgress extends View {
    interface Listener {
        void onScrubStart();

        /** moved：手指真的拖开了，不只是点了一下 */
        void onScrub(double time, boolean moved);

        /** cancelled：被系统打断，不要跳过去 */
        void onScrubEnd(double time, boolean cancelled);
    }

    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Paint text = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Listener listener;
    private final String pin;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final ExecutorService pool = Executors.newFixedThreadPool(2);
    private final LruCache<String, Bitmap> images = new LruCache<String, Bitmap>(48 * 1024 * 1024) {
        @Override
        protected int sizeOf(String key, Bitmap value) {
            return value.getAllocationByteCount();
        }
    };
    private final Set<String> loading = new HashSet<>();
    // 单张截图，键是毫秒数
    private final SeekFrames seekFrames = new SeekFrames(new SeekFrames.Loader() {
        @Override
        public void load(int generation, long ms, boolean exact) {
            loadFrame(generation, ms, exact);
        }

        @Override
        public void loadBatch(int generation, List<Long> points, boolean exact) {
            loadFrames(generation, points, exact);
        }
    });
    private final LruCache<Long, Bitmap> frames = new LruCache<Long, Bitmap>(48 * 1024 * 1024) {
        @Override
        protected int sizeOf(Long key, Bitmap value) {
            return value.getAllocationByteCount();
        }

        @Override
        protected void entryRemoved(boolean evicted, Long key, Bitmap old, Bitmap fresh) {
            if (evicted) seekFrames.evicted(key);
        }
    };
    private boolean released;
    private String thumbBatch = "";
    private float downX;
    private boolean dragMoved;

    private double duration;
    private double played;
    private double buffered;
    private double introMark;
    private double outroMark;
    private double loopA = -1;
    private double loopB = -1;
    private boolean dragging;
    private double previewTime = -1;
    private boolean previewEnabled = true;
    private float videoRatio = 16 / 9f;

    // 缩略图
    private JSONObject storyboard;
    private String thumbBase = "";
    private String thumbQuery = "";

    VpProgress(Context c, String pin, Listener listener) {
        super(c);
        this.pin = pin;
        this.listener = listener;
        text.setColor(Vp.WHITE);
        text.setTextAlign(Paint.Align.CENTER);
        setClipToOutline(false);
    }

    void setTimes(double duration, double played, double buffered) {
        this.duration = duration;
        this.played = played;
        this.buffered = buffered;
        prepareFrames();
        invalidate();
    }

    void setMarks(double intro, double outro) {
        introMark = intro;
        outroMark = outro;
        invalidate();
    }

    /** A-B 循环区间：a < 0 不画；b < 0 只画 A 点 */
    void setLoop(double a, double b) {
        loopA = a;
        loopB = b;
        invalidate();
    }

    void setThumbs(JSONObject info, boolean enabled, float ratio) {
        storyboard = info.optJSONObject("storyboard");
        String base = info.optString("thumbBase");
        String query = info.optString("thumbQuery");
        if (!base.equals(thumbBase) || !query.equals(thumbQuery)) {
            thumbBase = base;
            thumbQuery = query;
            seekFrames.reset();
            frames.evictAll();
            thumbBatch = info.optString("thumbBatch");
            seekFrames.setBatchSize(thumbBatch.isEmpty() ? 1 : info.optInt("thumbBatchSize", 1));
        }
        previewEnabled = enabled;
        if (ratio > 0) videoRatio = ratio;
        invalidate();
    }

    /** 知道时长后先铺一遍全片的截图 */
    private void prepareFrames() {
        if (!released && previewEnabled && storyboard == null && !thumbBase.isEmpty()) seekFrames.setDuration(duration);
    }

    /** 手势横滑拖进度时，在进度条上显示目标位置的缩略图；-1 关掉 */
    void showPreview(double time) {
        previewTime = time;
        invalidate();
    }

    boolean dragging() {
        return dragging;
    }

    /** 进度条上 2dp 对应多少秒：手指分不出更细的差别，拖动时画面差这么多看不出来 */
    double fingerTolerance() {
        return duration * Vp.dp(getContext(), 2) / Math.max(1, right() - left());
    }

    private float left() {
        return Vp.dp(getContext(), 8);
    }

    private float right() {
        return getWidth() - Vp.dp(getContext(), 8);
    }

    private float xAt(double time) {
        double ratio = duration > 0 ? Math.max(0, Math.min(1, time / duration)) : 0;
        return (float) (left() + (right() - left()) * ratio);
    }

    @Override
    protected void onDraw(Canvas canvas) {
        Context c = getContext();
        // 进度条本身画在最下面 22dp 里，上面留给缩略图
        float cy = getHeight() - Vp.dp(c, 11);
        float half = Vp.dp(c, dragging ? 3 : 2);
        RectF rail = new RectF(left(), cy - half, right(), cy + half);
        paint.setColor(0x40FFFFFF);
        canvas.drawRoundRect(rail, half, half, paint);
        paint.setColor(0x61FFFFFF);
        canvas.drawRoundRect(new RectF(left(), rail.top, xAt(buffered), rail.bottom), half, half, paint);
        paint.setColor(Vp.accent);
        double shown = dragging && previewTime >= 0 ? previewTime : played;
        canvas.drawRoundRect(new RectF(left(), rail.top, xAt(shown), rail.bottom), half, half, paint);
        paint.setColor(0xFFFBBF24);
        float markW = Vp.dp(c, 1.5f);
        if (introMark > 0 && duration > 0) {
            float x = xAt(introMark);
            canvas.drawRoundRect(new RectF(x - markW, rail.top - Vp.dp(c, 1), x + markW, rail.bottom + Vp.dp(c, 1)), markW, markW, paint);
        }
        if (outroMark > 0 && duration > 0) {
            float x = xAt(duration - outroMark);
            canvas.drawRoundRect(new RectF(x - markW, rail.top - Vp.dp(c, 1), x + markW, rail.bottom + Vp.dp(c, 1)), markW, markW, paint);
        }
        // A-B 循环：区间画成绿色粗条，两端竖线
        if (loopA >= 0 && duration > 0) {
            paint.setColor(0xFF4ADE80);
            float ax = xAt(loopA);
            float tick = Vp.dp(c, 2);
            float extra = Vp.dp(c, 4);
            if (loopB > loopA) {
                float bx = xAt(loopB);
                paint.setAlpha(150);
                canvas.drawRoundRect(new RectF(ax, rail.top - Vp.dp(c, 1), bx, rail.bottom + Vp.dp(c, 1)), half, half, paint);
                paint.setAlpha(255);
                canvas.drawRoundRect(new RectF(bx - tick / 2, rail.top - extra, bx + tick / 2, rail.bottom + extra), tick, tick, paint);
            }
            canvas.drawRoundRect(new RectF(ax - tick / 2, rail.top - extra, ax + tick / 2, rail.bottom + extra), tick, tick, paint);
        }
        // 圆点：触屏平时 0.8 倍，拖动时 1 倍
        float scale = dragging ? 1f : 0.8f;
        float x = xAt(shown);
        paint.setColor(Vp.alpha(Vp.accent, 0.35f));
        canvas.drawCircle(x, cy, Vp.dp(c, 11) * scale, paint);
        paint.setColor(Vp.WHITE);
        canvas.drawCircle(x, cy, Vp.dp(c, 7) * scale, paint);

        if (previewTime >= 0 && duration > 0) drawPreview(canvas, previewTime, cy);
    }

    private void drawPreview(Canvas canvas, double time, float railY) {
        Context c = getContext();
        View root = getRootView();
        int rootW = root.getWidth() > 0 ? root.getWidth() : getWidth();
        int rootH = root.getHeight() > 0 ? root.getHeight() : getHeight();
        float density = c.getResources().getDisplayMetrics().density;
        float rootWdp = rootW / density;
        float rootHdp = rootH / density;
        float ratio = storyboard != null && storyboard.optDouble("tile_height") > 0
                ? (float) (storyboard.optDouble("tile_width") / storyboard.optDouble("tile_height")) : videoRatio;
        float maxW = Math.max(84, Math.min(300, rootWdp * 0.14f + 46));
        float wDp = Math.min(maxW, rootHdp * 0.3f * ratio);
        float w = wDp * density;
        float h = w / ratio;
        float cx = Math.max(left() + w / 2, Math.min(right() - w / 2, xAt(time)));
        float bottom = railY - Vp.dp(c, 17);
        RectF box = new RectF(cx - w / 2, bottom - h, cx + w / 2, bottom);
        float radius = Vp.dp(c, Vp.RADIUS_SM);
        Bitmap bitmap = null;
        Rect src = null;
        if (previewEnabled) {
            if (storyboard != null) {
                Object[] tile = storyboardTile(time);
                if (tile != null) {
                    bitmap = (Bitmap) tile[0];
                    src = (Rect) tile[1];
                }
            } else if (!released && !thumbBase.isEmpty()) {
                bitmap = frame(time);
            }
        }
        boolean hasImage = bitmap != null;
        if (hasImage) {
            paint.setColor(0x73000000);
            canvas.drawRoundRect(new RectF(box.left, box.top + Vp.dp(c, 4), box.right, box.bottom + Vp.dp(c, 6)), radius, radius, paint);
            canvas.save();
            android.graphics.Path clip = new android.graphics.Path();
            clip.addRoundRect(box, radius, radius, android.graphics.Path.Direction.CW);
            canvas.clipPath(clip);
            canvas.drawBitmap(bitmap, src, box, null);
            canvas.restore();
        }
        // 时间（.vp-preview-time，没有图时就是 .vp-progress-tip）
        float font = Vp.dp(c, Math.max(11, Math.min(16, Math.round(wDp / 20f))));
        text.setTextSize(font);
        String label = Ui.time(time);
        float tw = text.measureText(label) + Vp.dp(c, 14);
        float th = font * 1.3f + Vp.dp(c, 2);
        float ty = hasImage ? box.bottom - Vp.dp(c, 5) - th : railY - Vp.dp(c, 24) - th;
        RectF pill = new RectF(cx - tw / 2, ty, cx + tw / 2, ty + th);
        paint.setColor(hasImage ? 0x8C000000 : 0xC7000000);
        canvas.drawRoundRect(pill, hasImage ? th / 2 : Vp.dp(c, Vp.RADIUS_XS), hasImage ? th / 2 : Vp.dp(c, Vp.RADIUS_XS), paint);
        canvas.drawText(label, cx, pill.centerY() - (text.descent() + text.ascent()) / 2, text);
    }

    private Object[] storyboardTile(double time) {
        JSONArray urls = storyboard.optJSONArray("urls");
        int columns = storyboard.optInt("columns");
        int rows = storyboard.optInt("rows");
        double interval = storyboard.optDouble("interval", 0);
        int count = storyboard.optInt("count");
        if (urls == null || urls.length() == 0 || columns <= 0 || rows <= 0 || interval <= 0 || count <= 0) return null;
        int per = columns * rows;
        int index = (int) Math.min(count - 1, Math.floor(Math.max(0, time) / interval));
        int sheet = Math.min(urls.length() - 1, index / per);
        Bitmap bitmap = image(urls.optString(sheet));
        if (bitmap == null) return null;
        int cell = index - sheet * per;
        int tw = bitmap.getWidth() / columns;
        int th = bitmap.getHeight() / rows;
        int col = cell % columns;
        int row = cell / columns;
        return new Object[]{bitmap, new Rect(col * tw, row * th, col * tw + tw, row * th + th)};
    }

    /** 当前位置的截图；还没取到就先用最接近的一张 */
    private Bitmap frame(double time) {
        long ms = seekFrames.want(time);
        return ms < 0 ? null : frames.get(ms);
    }

    private void loadFrame(int generation, long ms, boolean exact) {
        String url = thumbBase + "/" + ms + ".jpg?exact=" + (exact ? 1 : 0) + thumbQuery;
        pool.execute(() -> {
            Bitmap result = null;
            boolean gone = false;
            try (Response response = Http.client(pin).newCall(new Request.Builder().url(url).build()).execute()) {
                if (response.isSuccessful() && response.body() != null) {
                    result = BitmapFactory.decodeStream(response.body().byteStream());
                }
                gone = result == null;
            } catch (Exception ignored) {
            }
            Bitmap done = result;
            boolean none = gone;
            ui.post(() -> {
                if (released || !seekFrames.current(generation)) return;
                if (done != null) frames.put(ms, done);
                seekFrames.done(generation, ms, done != null, none);
                if (done != null && previewTime >= 0) invalidate();
            });
        });
    }

    /** 一次取几张：电脑一起截，图用 base64 放在一个回答里 */
    private void loadFrames(int generation, List<Long> points, boolean exact) {
        StringBuilder at = new StringBuilder();
        for (long ms : points) at.append(at.length() > 0 ? "," : "").append(ms);
        String url = thumbBatch + "?at=" + at + "&exact=" + (exact ? 1 : 0) + thumbQuery;
        pool.execute(() -> {
            Map<Long, Bitmap> result = new HashMap<>();
            try (Response response = Http.client(pin).newCall(new Request.Builder().url(url).build()).execute()) {
                if (response.isSuccessful() && response.body() != null) {
                    JSONObject data = new JSONObject(response.body().string()).optJSONObject("data");
                    JSONArray list = data == null ? null : data.optJSONArray("frames");
                    for (int i = 0; list != null && i < list.length(); i++) {
                        JSONObject item = list.getJSONObject(i);
                        byte[] bytes = Base64.decode(item.getString("data"), Base64.DEFAULT);
                        Bitmap bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.length);
                        if (bitmap != null) result.put(item.getLong("ms"), bitmap);
                    }
                }
            } catch (Exception ignored) {
            }
            ui.post(() -> {
                if (released || !seekFrames.current(generation)) return;
                for (long ms : points) {
                    Bitmap bitmap = result.get(ms);
                    if (bitmap != null) frames.put(ms, bitmap);
                    // 没拿到的不记成「截不出来」：真拖到那里时还能单独要
                    seekFrames.done(generation, ms, bitmap != null, false);
                }
                if (!result.isEmpty() && previewTime >= 0) invalidate();
            });
        });
    }

    private Bitmap image(String url) {
        if (url == null || url.isEmpty()) return null;
        Bitmap hit = images.get(url);
        if (hit != null || loading.contains(url)) return hit;
        loading.add(url);
        pool.execute(() -> {
            Bitmap result = null;
            try (Response response = Http.client(pin).newCall(new Request.Builder().url(url).build()).execute()) {
                if (response.isSuccessful() && response.body() != null) {
                    result = BitmapFactory.decodeStream(response.body().byteStream());
                }
            } catch (Exception ignored) {
            }
            Bitmap done = result;
            ui.post(() -> {
                loading.remove(url);
                if (done != null) {
                    images.put(url, done);
                    invalidate();
                }
            });
        });
        return null;
    }

    @Override
    public boolean onTouchEvent(MotionEvent e) {
        if (duration <= 0) return true;
        float ratio = (e.getX() - left()) / Math.max(1, right() - left());
        double time = Math.max(0, Math.min(1, ratio)) * duration;
        switch (e.getActionMasked()) {
            case MotionEvent.ACTION_DOWN:
                // 只有贴着进度条（最下面 22dp）按下才算拖动
                if (e.getY() < getHeight() - Vp.dp(getContext(), 34)) return false;
                getParent().requestDisallowInterceptTouchEvent(true);
                dragging = true;
                dragMoved = false;
                downX = e.getX();
                previewTime = time;
                listener.onScrubStart();
                listener.onScrub(time, false);
                invalidate();
                return true;
            case MotionEvent.ACTION_MOVE:
                previewTime = time;
                if (Math.abs(e.getX() - downX) > ViewConfiguration.get(getContext()).getScaledTouchSlop()) dragMoved = true;
                listener.onScrub(time, dragMoved);
                invalidate();
                return true;
            case MotionEvent.ACTION_UP:
            case MotionEvent.ACTION_CANCEL:
                boolean cancelled = e.getActionMasked() == MotionEvent.ACTION_CANCEL;
                if (!dragging) return true;
                dragging = false;
                previewTime = -1;
                if (!cancelled) played = time;
                listener.onScrubEnd(time, cancelled);
                invalidate();
                return true;
            default:
                return true;
        }
    }

    void release() {
        released = true;
        seekFrames.reset();
        pool.shutdownNow();
        images.evictAll();
        frames.evictAll();
    }
}
