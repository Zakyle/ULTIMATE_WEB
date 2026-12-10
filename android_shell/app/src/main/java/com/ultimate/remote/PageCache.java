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

    private final File dir;
    private final String pin;
    private final ExecutorService pool = Executors.newFixedThreadPool(4);
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final Map<String, List<Callback>> pending = new HashMap<>();
    private int sinceTrim;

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
        List<Callback> waiting = pending.get(url);
        if (waiting != null) {
            if (callback != null) waiting.add(callback);
            return;
        }
        waiting = new ArrayList<>();
        if (callback != null) waiting.add(callback);
        pending.put(url, waiting);
        pool.execute(() -> {
            File result = download(url, file) ? file : null;
            ui.post(() -> {
                List<Callback> list = pending.remove(url);
                if (list != null) for (Callback cb : list) cb.done(result);
            });
        });
    }

    private boolean download(String url, File target) {
        Request request = new Request.Builder().url(url).build();
        File tmp = new File(dir, target.getName() + ".part");
        try (Response response = Http.client(pin).newCall(request).execute()) {
            if (!response.isSuccessful() || response.body() == null) return false;
            try (InputStream in = response.body().byteStream(); OutputStream out = new FileOutputStream(tmp)) {
                byte[] buf = new byte[64 * 1024];
                int n;
                while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            }
            if (!tmp.renameTo(target)) return false;
            //noinspection ResultOfMethodCallIgnored
            target.setLastModified(System.currentTimeMillis());
            if (++sinceTrim >= 40) {
                sinceTrim = 0;
                trim();
            }
            return true;
        } catch (Exception e) {
            //noinspection ResultOfMethodCallIgnored
            tmp.delete();
            return false;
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
