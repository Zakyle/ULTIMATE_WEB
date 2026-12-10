package com.ultimate.remote;

import android.webkit.CookieManager;

import org.json.JSONArray;
import org.json.JSONObject;
import org.json.JSONTokener;

import java.io.IOException;
import java.util.concurrent.TimeUnit;

import okhttp3.Interceptor;
import okhttp3.MediaType;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.RequestBody;
import okhttp3.Response;

/**
 * 原生页面访问电脑：登录状态用网页的 cookie，https 按第一次连接时记下的证书指纹校验。
 */
final class Http {
    private static OkHttpClient client;
    private static String clientPin = "";

    private Http() {
    }

    /** 带 cookie、按指纹校验证书的 OkHttp（视频和漫画页共用连接池） */
    static synchronized OkHttpClient client(String pin) {
        String key = pin == null ? "" : pin;
        if (client != null && key.equals(clientPin)) return client;
        Interceptor cookies = chain -> {
            Request request = chain.request();
            String cookie = CookieManager.getInstance().getCookie(request.url().toString());
            if (cookie != null && request.header("Cookie") == null) {
                request = request.newBuilder().header("Cookie", cookie).build();
            }
            return chain.proceed(request);
        };
        client = new OkHttpClient.Builder()
                .sslSocketFactory(Net.pinnedFactory(pin), Net.pinnedTrust(pin))
                .hostnameVerifier((hostname, session) -> true)
                .connectTimeout(15, TimeUnit.SECONDS)
                .readTimeout(60, TimeUnit.SECONDS)
                .addInterceptor(cookies)
                .build();
        clientPin = key;
        return client;
    }

    /** 调接口，返回 data 字段（JSONObject / JSONArray / 其他）。 */
    static Object api(NativeHost host, String method, String path, JSONObject body, int timeoutSeconds) throws IOException {
        String url = host.origin() + "/api" + path;
        Request.Builder builder = new Request.Builder().url(url);
        if (body != null) {
            builder.method(method, RequestBody.create(body.toString(), MediaType.get("application/json; charset=utf-8")));
        } else if (!"GET".equals(method)) {
            builder.method(method, RequestBody.create(new byte[0]));
        }
        OkHttpClient c = client(host.pin());
        if (timeoutSeconds > 60) c = c.newBuilder().readTimeout(timeoutSeconds, TimeUnit.SECONDS).build();
        try (Response response = c.newCall(builder.build()).execute()) {
            if (response.code() == 401) throw new IOException("需要重新登录");
            if (!response.isSuccessful()) throw new IOException("电脑返回错误（" + response.code() + "）");
            String text = response.body() == null ? "" : response.body().string();
            Object parsed;
            try {
                parsed = new JSONTokener(text).nextValue();
            } catch (Exception e) {
                throw new IOException("电脑返回的内容看不懂");
            }
            if (parsed instanceof JSONObject && ((JSONObject) parsed).has("code")) {
                JSONObject wrapper = (JSONObject) parsed;
                int code = wrapper.optInt("code");
                if (code != 200 && code != 0) {
                    String msg = wrapper.optString("msg");
                    throw new IOException(msg.isEmpty() ? "请求失败" : msg);
                }
                return wrapper.opt("data");
            }
            return parsed;
        }
    }

    static JSONObject object(NativeHost host, String path) {
        try {
            Object data = api(host, "GET", path, null, 60);
            return data instanceof JSONObject ? (JSONObject) data : new JSONObject();
        } catch (Exception e) {
            return new JSONObject();
        }
    }

    /** 发了就不管结果（存进度之类） */
    static void send(NativeHost host, String method, String path, JSONObject body) {
        new Thread(() -> {
            try {
                api(host, method, path, body, 30);
            } catch (Exception ignored) {
            }
        }, "ulw-send").start();
    }

    static JSONArray array(Object value) {
        return value instanceof JSONArray ? (JSONArray) value : new JSONArray();
    }

    static String encode(String value) {
        try {
            return java.net.URLEncoder.encode(value, "UTF-8");
        } catch (Exception e) {
            return value;
        }
    }
}
