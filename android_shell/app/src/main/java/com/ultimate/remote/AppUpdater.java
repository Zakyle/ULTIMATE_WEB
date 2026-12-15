package com.ultimate.remote;

import android.app.Activity;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Build;
import android.webkit.CookieManager;

import androidx.core.content.FileProvider;

import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;

/** 从电脑下载新的安装包，核对是本应用的更新版本后交给系统安装界面（装不装由用户在那里点）。 */
final class AppUpdater {
    private static boolean running;

    private AppUpdater() {
    }

    /** 在后台线程调用；url 由外壳用当前连接的电脑地址拼出来 */
    static void run(NativeHost host, String url, String pin) {
        synchronized (AppUpdater.class) {
            if (running) return;
            running = true;
        }
        Activity activity = host.activity();
        HttpURLConnection conn = null;
        try {
            File dir = new File(activity.getCacheDir(), "updates");
            File[] old = dir.listFiles();
            //noinspection ResultOfMethodCallIgnored
            if (old != null) for (File f : old) f.delete();
            if (!dir.isDirectory() && !dir.mkdirs()) throw new IllegalStateException("没有存储空间");
            File apk = new File(dir, "Ultimate.apk");

            conn = Net.open(url, pin, 30000);
            String cookie = CookieManager.getInstance().getCookie(url);
            if (cookie != null) conn.setRequestProperty("Cookie", cookie);
            int code = conn.getResponseCode();
            if (code != 200) throw new IllegalStateException("电脑返回 " + code);
            long total = conn.getContentLengthLong();
            long done = 0;
            int shown = -1;
            try (InputStream in = conn.getInputStream(); OutputStream out = new FileOutputStream(apk)) {
                byte[] buf = new byte[128 * 1024];
                int n;
                while ((n = in.read(buf)) > 0) {
                    out.write(buf, 0, n);
                    done += n;
                    int percent = total > 0 ? (int) (done * 100 / total) : 0;
                    if (percent / 5 != shown) {
                        shown = percent / 5;
                        emit(host, new JSONObject().put("state", "progress").put("percent", percent));
                    }
                }
            }
            if (total > 0 && done != total) throw new IllegalStateException("没下载完整，请再试一次");

            PackageManager pm = activity.getPackageManager();
            PackageInfo info = pm.getPackageArchiveInfo(apk.getAbsolutePath(), 0);
            if (info == null) throw new IllegalStateException("安装包损坏");
            if (!activity.getPackageName().equals(info.packageName)) throw new IllegalStateException("不是本应用的安装包");
            PackageInfo mine = pm.getPackageInfo(activity.getPackageName(), 0);
            // 编号按小时生成，同一小时打的两版会相同，系统允许覆盖安装
            if (code(info) < code(mine)) throw new IllegalStateException("这个安装包比现在的旧");

            Uri uri = FileProvider.getUriForFile(activity, activity.getPackageName() + ".files", apk);
            Intent intent = new Intent(Intent.ACTION_VIEW)
                    .setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION | Intent.FLAG_ACTIVITY_NEW_TASK);
            activity.runOnUiThread(() -> {
                try {
                    activity.startActivity(intent);
                    emit(host, new JSONObject().put("state", "done"));
                } catch (Exception e) {
                    fail(host, "打不开系统安装界面");
                }
            });
        } catch (Exception e) {
            String message = e instanceof IllegalStateException ? e.getMessage() : "下载中断，请检查网络";
            fail(host, "更新失败：" + message);
        } finally {
            if (conn != null) conn.disconnect();
            synchronized (AppUpdater.class) {
                running = false;
            }
        }
    }

    @SuppressWarnings("deprecation")
    private static long code(PackageInfo info) {
        return Build.VERSION.SDK_INT >= Build.VERSION_CODES.P ? info.getLongVersionCode() : info.versionCode;
    }

    private static void fail(NativeHost host, String message) {
        try {
            emit(host, new JSONObject().put("state", "error").put("message", message));
        } catch (Exception ignored) {
        }
    }

    private static void emit(NativeHost host, JSONObject data) {
        host.emit("app.update", data);
    }
}
