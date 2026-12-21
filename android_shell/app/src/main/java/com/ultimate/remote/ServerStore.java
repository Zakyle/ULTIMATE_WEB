package com.ultimate.remote;

import android.content.Context;
import android.content.SharedPreferences;
import android.net.Uri;

import org.json.JSONArray;
import org.json.JSONObject;

/** 记住连过的电脑：当前地址、最近列表、各地址首次连接时的证书指纹、上次扫描用的端口。 */
final class ServerStore {
    static final int DEFAULT_PORT = 5173;
    private static final int MAX_RECENT = 8;

    private final SharedPreferences prefs;

    ServerStore(Context context) {
        prefs = context.getSharedPreferences("servers", Context.MODE_PRIVATE);
    }

    /** 只保留 scheme://host:port，去掉路径。 */
    static String origin(String url) {
        if (url == null) return null;
        Uri uri = Uri.parse(url.trim());
        String scheme = uri.getScheme();
        String host = uri.getHost();
        if (scheme == null || host == null) return null;
        scheme = scheme.toLowerCase();
        if (!scheme.equals("http") && !scheme.equals("https")) return null;
        int port = uri.getPort();
        if (host.contains(":") && !host.startsWith("[")) host = "[" + host + "]";
        return scheme + "://" + host + (port > 0 ? ":" + port : "");
    }

    /** host:port，端口缺省时按 scheme 补上，用来比较两个地址是不是同一台机器同一个服务。 */
    static String hostKey(String url) {
        if (url == null) return "";
        Uri uri = Uri.parse(url);
        if (uri.getHost() == null) return "";
        int port = uri.getPort();
        if (port <= 0) port = "https".equalsIgnoreCase(uri.getScheme()) ? 443 : 80;
        return uri.getHost().toLowerCase() + ":" + port;
    }

    static boolean sameOrigin(String a, String b) {
        String oa = origin(a);
        String ob = origin(b);
        if (oa == null || ob == null) return false;
        return Uri.parse(oa).getScheme().equals(Uri.parse(ob).getScheme()) && hostKey(oa).equals(hostKey(ob));
    }

    String current() {
        return prefs.getString("current", null);
    }

    /** 上次用的地址（主地址或备用地址）：换地址时从它把登录状态带过去。 */
    String active() {
        return prefs.getString("active", null);
    }

    void setActive(String url) {
        String origin = origin(url);
        if (origin != null) prefs.edit().putString("active", origin).apply();
    }

    int lastPort() {
        return prefs.getInt("port", DEFAULT_PORT);
    }

    void setLastPort(int port) {
        if (port > 0 && port < 65536) prefs.edit().putInt("port", port).apply();
    }

    String pin(String url) {
        return prefs.getString("pin:" + hostKey(url), null);
    }

    /** 同一台电脑的备用地址（组网、外网），主地址连不上时用；按主地址记。 */
    String backup(String primary) {
        return primary == null ? null : prefs.getString("backup:" + hostKey(primary), null);
    }

    /** backup 为 null 时去掉备用地址。fingerprint：备用地址的证书指纹，http 没有。 */
    void setBackup(String primary, String backup, String fingerprint) {
        SharedPreferences.Editor edit = prefs.edit();
        String key = "backup:" + hostKey(primary);
        String origin = origin(backup);
        if (origin == null) {
            edit.remove(key);
        } else {
            edit.putString(key, origin);
            if (fingerprint != null) edit.putString("pin:" + hostKey(origin), fingerprint);
        }
        edit.apply();
    }

    /** 记下一次成功连接：设为当前、放到最近列表最前面、更新证书指纹（http 没有指纹）。 */
    void remember(String url, String fingerprint) {
        String origin = origin(url);
        if (origin == null) return;
        SharedPreferences.Editor edit = prefs.edit().putString("current", origin);
        if (fingerprint != null) edit.putString("pin:" + hostKey(origin), fingerprint);
        int port = Uri.parse(origin).getPort();
        if (port > 0) edit.putInt("port", port);
        JSONArray next = new JSONArray();
        try {
            JSONObject entry = new JSONObject();
            entry.put("url", origin);
            entry.put("time", System.currentTimeMillis());
            next.put(entry);
            JSONArray old = recent();
            for (int i = 0; i < old.length() && next.length() < MAX_RECENT; i++) {
                JSONObject item = old.getJSONObject(i);
                if (!sameOrigin(item.optString("url"), origin)) next.put(item);
            }
        } catch (Exception ignored) {
        }
        edit.putString("recent", next.toString()).apply();
    }

    void forget(String url) {
        JSONArray next = new JSONArray();
        JSONArray old = recent();
        for (int i = 0; i < old.length(); i++) {
            JSONObject item = old.optJSONObject(i);
            if (item != null && !sameOrigin(item.optString("url"), url)) next.put(item);
        }
        SharedPreferences.Editor edit = prefs.edit().putString("recent", next.toString());
        if (sameOrigin(current(), url)) edit.remove("current");
        edit.remove("backup:" + hostKey(url));
        edit.remove("pin:" + hostKey(url)).apply();
    }

    JSONArray recent() {
        try {
            return new JSONArray(prefs.getString("recent", "[]"));
        } catch (Exception e) {
            return new JSONArray();
        }
    }
}
