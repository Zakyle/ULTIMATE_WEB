package com.ultimate.remote;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.TreeSet;

/**
 * 进度条单张截图该取哪些、先取哪张（只管顺序，不碰网络和图片，都在主线程调用）。
 * - 先均匀取几十张铺满全片，拖到哪里都有相近的图可以先显示
 * - 拖动时只取最后停的那个位置：电脑一秒只截得了几张，途中经过的全排队的话，
 *   要等它们都截完才轮到当前位置，看起来就是没有缩略图
 */
final class SeekFrames {
    interface Loader {
        /** 取完（不管成败）要调 done，把 generation 原样带回来 */
        void load(int generation, long ms, boolean exact);

        /** 一次取几张铺底的；每一张都要调 done */
        void loadBatch(int generation, List<Long> points, boolean exact);
    }

    /** 铺底的张数：至少 30 张；能一批一批取时，长片按 30 秒一张加密，最多 120 张 */
    private static final int SPREAD_MIN = 30;
    private static final int SPREAD_MAX = 120;
    private static final double SPREAD_INTERVAL = 30;
    private static final long STEP_MS = 2000;
    /** 短视频可能整段只有一两个关键帧，要精确到帧 */
    private static final double EXACT_MAX_DURATION = 120;

    private final Loader loader;
    private final TreeSet<Long> loaded = new TreeSet<>();
    private final Set<Long> missing = new HashSet<>();
    private final List<Long> spread = new ArrayList<>();
    private double duration;
    private int generation;
    private long wanted = -1;
    private long wantedBusy = -1;
    private final Set<Long> spreadBusy = new HashSet<>();
    private int batchSize = 1;

    SeekFrames(Loader loader) {
        this.loader = loader;
    }

    /** 换了视频：以前的都作废，还在路上的回来也不认 */
    void reset() {
        generation++;
        loaded.clear();
        missing.clear();
        spread.clear();
        duration = 0;
        wanted = -1;
        wantedBusy = -1;
        spreadBusy.clear();
        batchSize = 1;
    }

    /** 电脑一次肯给几张（老版本只能一张张要，就是 1）；在 setDuration 之前调 */
    void setBatchSize(int size) {
        batchSize = Math.max(1, size);
    }

    boolean current(int gen) {
        return gen == generation;
    }

    void setDuration(double seconds) {
        if (!(seconds > 0) || Double.isInfinite(seconds)) return;
        // 刚换集时可能还是上一集的时长，变了就重新铺
        if (Math.abs(seconds - duration) > Math.max(1, duration * 0.01)) {
            duration = seconds;
            spread.clear();
            int dense = batchSize > 1 ? (int) Math.min(SPREAD_MAX, seconds / SPREAD_INTERVAL) : 0;
            int count = (int) Math.max(1, Math.min(Math.max(SPREAD_MIN, dense), Math.floor(seconds)));
            for (int index : spreadOrder(count)) spread.add(Math.round((index + 0.5) * seconds / count * 1000));
        }
        pump();
    }

    /** 要看这个位置：返回现在最接近的一张的毫秒数，一张都没有返回 -1 */
    long want(double seconds) {
        long ms = (long) Math.floor(Math.max(0, seconds) * 1000 / STEP_MS) * STEP_MS;
        wanted = loaded.contains(ms) || missing.contains(ms) ? -1 : ms;
        pump();
        return nearest(Math.round(seconds * 1000));
    }

    /** found：取到了；gone：电脑明确说这张截不出来，不再要 */
    void done(int gen, long ms, boolean found, boolean gone) {
        if (gen != generation) return;
        if (wantedBusy == ms) wantedBusy = -1;
        spreadBusy.remove(ms);
        if (found) loaded.add(ms);
        else if (gone) missing.add(ms);
        // 断网之类的失败：拖动时下一次重画会再要
        if (wanted == ms) wanted = -1;
        pump();
    }

    /** 图片缓存满了，这张被清掉 */
    void evicted(long ms) {
        loaded.remove(ms);
    }

    private void pump() {
        if (duration <= 0) return;
        boolean exact = duration <= EXACT_MAX_DURATION;
        if (wantedBusy < 0 && wanted >= 0 && !spreadBusy.contains(wanted)) {
            wantedBusy = wanted;
            loader.load(generation, wantedBusy, exact);
        }
        // 视频多半在机械硬盘上：铺底的一批取完再取下一批，正在取要看的那张时先让开
        if (wantedBusy >= 0 || !spreadBusy.isEmpty()) return;
        List<Long> points = new ArrayList<>();
        while (points.size() < batchSize && !spread.isEmpty()) {
            long next = spread.remove(0);
            if (!loaded.contains(next) && !missing.contains(next)) points.add(next);
        }
        if (points.isEmpty()) return;
        spreadBusy.addAll(points);
        if (points.size() == 1) loader.load(generation, points.get(0), exact);
        else loader.loadBatch(generation, points, exact);
    }

    private long nearest(long ms) {
        Long before = loaded.floor(ms);
        Long after = loaded.ceiling(ms);
        if (before == null) return after == null ? -1 : after;
        if (after == null) return before;
        return ms - before <= after - ms ? before : after;
    }

    /** 0..count-1 先隔得远、再逐步加密：刚开始取就能覆盖全片 */
    static List<Integer> spreadOrder(int count) {
        List<Integer> order = new ArrayList<>();
        int step = 1;
        while (step < count) step *= 2;
        for (; step >= 1; step /= 2) {
            for (int index = 0; index < count; index += step) {
                if (!order.contains(index)) order.add(index);
            }
        }
        return order;
    }
}
