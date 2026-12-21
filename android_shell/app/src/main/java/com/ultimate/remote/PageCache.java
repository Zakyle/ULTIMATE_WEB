package com.ultimate.remote;

import android.content.Context;
import android.os.Handler;
import android.os.Looper;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicLong;

import okhttp3.Call;
import okhttp3.Request;
import okhttp3.Response;

/**
 * 漫画页下载到本机缓存目录（大图分块解码要从文件读）。同一页只下一次，超过上限删最旧的。
 * 回调在主线程。
 */
final class PageCache {
    interface Callback {
        /** 失败时 file 为 null */
        void done(File file);
    }

    private static final long LIMIT_BYTES = 600L * 1024 * 1024;
    private static final long TRIM_EVERY_BYTES = 80L * 1024 * 1024;

    private final File dir;
    private final String pin;
    private final ExecutorService pool = Executors.newFixedThreadPool(4);
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final Map<String, Job> pending = new HashMap<>();
    private final java.util.Set<String> prefetching = new java.util.HashSet<>();
    private final AtomicLong bytesSinceTrim = new AtomicLong();

    private static final class Job {
        final List<Callback> callbacks = new ArrayList<>();
        volatile boolean cancelled;
        volatile Call call;
    }

    PageCache(Context context, String pin) {
        this.dir = new File(context.getCacheDir(), "reader_pages");
        //noinspection ResultOfMethodCallIgnored
        dir.mkdirs();
        this.pin = pin;
    }

    static String hash(String value) {
        try {
            byte[] d = MessageDigest.getInstance("SHA-1").digest(value.getBytes(java.nio.charset.StandardCharsets.UTF_8));
            StringBuilder s = new StringBuilder();
            for (byte b : d) s.append(String.format("%02x", b));
            return s.toString();
        } catch (Exception e) {
            return Integer.toHexString(value.hashCode());
        }
    }

    File fileFor(String url) {
        return new File(dir, hash(url));
    }

    /** 主线程调用 */
    void fetch(String url, Callback callback) {
        File file = fileFor(url);
        if (file.length() > 0) {
            if (callback != null) callback.done(file);
            return;
        }
        Job running = pending.get(url);
        if (running != null) {
            if (callback != null) running.callbacks.add(callback);
            return;
        }
        Job job = new Job();
        if (callback != null) job.callbacks.add(callback);
        pending.put(url, job);
        pool.execute(() -> {
            File result = job.cancelled ? null : download(url, file, job);
            ui.post(() -> {
                if (pending.get(url) == job) pending.remove(url);
                for (Callback cb : job.callbacks) cb.done(result);
            });
        });
    }

    /**
     * 提前下后面的动图：只要电脑已经转好的 WebP（地址加 prefetch=1，没转好电脑回 204，不白下几十 MB 的 GIF）。
     * 下好的按原地址存，翻到时 fetch 直接用。主线程调用。
     */
    void prefetch(String url) {
        if (fileFor(url).length() > 0 || pending.containsKey(url) || !prefetching.add(url)) return;
        Job job = new Job();
        String asked = url + (url.contains("?") ? "&" : "?") + "prefetch=1";
        pool.execute(() -> {
            download(asked, fileFor(url), job);
            ui.post(() -> prefetching.remove(url));
        });
    }

    /** 不要了就中断下载（动图一张能有上百 MB）；已经下完的留着。主线程调用 */
    void cancel(String url) {
        Job job = pending.remove(url);
        if (job == null) return;
        job.cancelled = true;
        Call call = job.call;
        if (call != null) call.cancel();
    }

    /** 返回下好的文件；电脑说别缓存（动图还在转 WebP）的另存一份，下次还来取。 */
    private File download(String url, File target, Job job) {
        // 能显示 WebP：动图电脑转好后给小得多的 WebP
        Request request = new Request.Builder().url(url).header("Accept", "image/webp,image/*;q=0.9,*/*;q=0.5").build();
        // 中断后马上又要同一页时两次下载会同时在，临时文件不能重名
        File tmp = new File(dir, target.getName() + "." + System.nanoTime() + ".part");
        Call call = Http.client(pin).newCall(request);
        job.call = call;
        if (job.cancelled) return null;
        try (Response response = call.execute()) {
            if (!response.isSuccessful() || response.code() == 204 || response.body() == null) return null;
            String cacheControl = response.header("Cache-Control");
            if (cacheControl != null && cacheControl.contains("no-store")) target = new File(dir, target.getName() + ".once");
            try (InputStream in = response.body().byteStream(); OutputStream out = new FileOutputStream(tmp)) {
                byte[] buf = new byte[64 * 1024];
                int n;
                while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            }
            //noinspection ResultOfMethodCallIgnored
            target.delete();
            if (!tmp.renameTo(target)) return null;
            //noinspection ResultOfMethodCallIgnored
            target.setLastModified(System.currentTimeMillis());
            if (bytesSinceTrim.addAndGet(target.length()) >= TRIM_EVERY_BYTES) {
                bytesSinceTrim.set(0);
                trim();
            }
            return target;
        } catch (Exception e) {
            //noinspection ResultOfMethodCallIgnored
            tmp.delete();
            return null;
        }
    }

    private void trim() {
        File[] files = dir.listFiles();
        if (files == null) return;
        long total = 0;
        for (File f : files) total += f.length();
        if (total <= LIMIT_BYTES) return;
        Arrays.sort(files, (a, b) -> Long.compare(a.lastModified(), b.lastModified()));
        for (File f : files) {
            if (total <= LIMIT_BYTES * 0.8) break;
            total -= f.length();
            //noinspection ResultOfMethodCallIgnored
            f.delete();
        }
    }

    void shutdown() {
        pool.shutdownNow();
        pending.clear();
    }
}
