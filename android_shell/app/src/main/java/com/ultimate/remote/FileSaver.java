package com.ultimate.remote;

import android.content.ContentResolver;
import android.content.ContentValues;
import android.content.Context;
import android.net.Uri;
import android.os.Build;
import android.os.Environment;
import android.provider.MediaStore;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;

/** 存到「下载/Ultimate」。Android 10+ 走 MediaStore 不用存储权限；更老的系统存到应用自己的下载目录。 */
final class FileSaver {
    private FileSaver() {
    }

    interface Progress {
        void onProgress(long done, long total);
    }

    /** 返回给用户看的保存位置。 */
    static String save(Context context, String name, String mime, InputStream in, long total, Progress progress)
            throws Exception {
        String safeName = sanitize(name);
        if (mime == null || mime.isEmpty()) mime = "application/octet-stream";
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ContentResolver resolver = context.getContentResolver();
            ContentValues values = new ContentValues();
            values.put(MediaStore.Downloads.DISPLAY_NAME, safeName);
            values.put(MediaStore.Downloads.MIME_TYPE, mime);
            values.put(MediaStore.Downloads.RELATIVE_PATH, Environment.DIRECTORY_DOWNLOADS + "/Ultimate");
            values.put(MediaStore.Downloads.IS_PENDING, 1);
            Uri uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values);
            if (uri == null) throw new IllegalStateException("无法创建文件");
            try (OutputStream out = resolver.openOutputStream(uri)) {
                copy(in, out, total, progress);
            } catch (Exception e) {
                resolver.delete(uri, null, null);
                throw e;
            }
            values.clear();
            values.put(MediaStore.Downloads.IS_PENDING, 0);
            resolver.update(uri, values, null, null);
            return "下载/Ultimate/" + safeName;
        }
        File dir = new File(context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "Ultimate");
        if (!dir.exists() && !dir.mkdirs()) throw new IllegalStateException("无法创建下载目录");
        File file = new File(dir, safeName);
        try (OutputStream out = new FileOutputStream(file)) {
            copy(in, out, total, progress);
        }
        return file.getAbsolutePath();
    }

    private static void copy(InputStream in, OutputStream out, long total, Progress progress) throws Exception {
        byte[] buf = new byte[64 * 1024];
        long done = 0;
        long lastReport = 0;
        int n;
        try (InputStream input = in) {
            while ((n = input.read(buf)) > 0) {
                out.write(buf, 0, n);
                done += n;
                if (progress != null && done - lastReport > 1024 * 1024) {
                    lastReport = done;
                    progress.onProgress(done, total);
                }
            }
        }
    }

    static String sanitize(String name) {
        String cleaned = name == null ? "" : name.replaceAll("[\\\\/:*?\"<>|\\p{Cntrl}]", "_").trim();
        if (cleaned.isEmpty()) cleaned = "download";
        return cleaned.length() > 120 ? cleaned.substring(cleaned.length() - 120) : cleaned;
    }
}
