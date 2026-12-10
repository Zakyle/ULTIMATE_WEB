package com.ultimate.remote;

import android.util.Base64;
import android.webkit.CookieManager;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.nio.charset.StandardCharsets;
import java.util.Locale;

import okhttp3.Call;
import okhttp3.Request;
import okhttp3.Response;
import okhttp3.ResponseBody;

/**
 * 给 mpv 用的本机转发：mpv 读 http://127.0.0.1:端口/v/<编码后的地址>，这里用和 Media3 一样的 OkHttp
 * （系统的 TLS、证书固定、Cookie）去电脑上取，原样转回去。
 * mpv 自带的 FFmpeg HTTPS 每次只读一小块，又是软件加密，局域网大码率视频会经常卡着等数据。
 */
final class LocalProxy {
    private static final int BUFFER = 256 * 1024;

    private final String pin;
    private ServerSocket server;
    private volatile boolean closed;

    LocalProxy(String pin) {
        this.pin = pin;
    }

    /** 启动并返回本机地址；失败返回原地址 */
    synchronized String wrap(String url) {
        try {
            if (server == null) {
                server = new ServerSocket(0, 8, InetAddress.getByName("127.0.0.1"));
                Thread accept = new Thread(this::acceptLoop, "ulw-proxy");
                accept.setDaemon(true);
                accept.start();
            }
            String token = Base64.encodeToString(url.getBytes(StandardCharsets.UTF_8), Base64.URL_SAFE | Base64.NO_WRAP | Base64.NO_PADDING);
            String name = url.split("\\?")[0];
            int slash = name.lastIndexOf('/');
            // 末尾带上原文件名：mpv 靠扩展名猜格式
            String tail = slash >= 0 && slash < name.length() - 1 ? name.substring(slash + 1) : "video";
            return "http://127.0.0.1:" + server.getLocalPort() + "/v/" + token + "/" + tail;
        } catch (Exception e) {
            return url;
        }
    }

    void close() {
        closed = true;
        try {
            if (server != null) server.close();
        } catch (Exception ignored) {
        }
    }

    private void acceptLoop() {
        while (!closed) {
            try {
                Socket socket = server.accept();
                Thread t = new Thread(() -> serve(socket), "ulw-proxy-conn");
                t.setDaemon(true);
                t.start();
            } catch (Exception e) {
                if (closed) return;
            }
        }
    }

    private void serve(Socket socket) {
        Call call = null;
        try (Socket s = socket) {
            s.setTcpNoDelay(true);
            s.setSendBufferSize(BUFFER);
            BufferedReader reader = new BufferedReader(new InputStreamReader(s.getInputStream(), StandardCharsets.ISO_8859_1));
            String line = reader.readLine();
            if (line == null) return;
            String[] parts = line.split(" ");
            if (parts.length < 2) return;
            boolean head = "HEAD".equals(parts[0]);
            String range = null;
            String header;
            while ((header = reader.readLine()) != null && !header.isEmpty()) {
                int colon = header.indexOf(':');
                if (colon > 0 && header.substring(0, colon).trim().equalsIgnoreCase("range")) range = header.substring(colon + 1).trim();
            }
            String path = parts[1];
            if (!path.startsWith("/v/")) {
                write(s.getOutputStream(), "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n");
                return;
            }
            String token = path.substring(3);
            int cut = token.indexOf('/');
            if (cut > 0) token = token.substring(0, cut);
            String url = new String(Base64.decode(token, Base64.URL_SAFE | Base64.NO_WRAP | Base64.NO_PADDING), StandardCharsets.UTF_8);

            Request.Builder rb = new Request.Builder().url(url).header("X-Ultimate-Native", "1")
                    .header("User-Agent", "UltimateAndroid mpv");
            if (head) rb.head();
            if (range != null) rb.header("Range", range);
            String cookie = CookieManager.getInstance().getCookie(url);
            if (cookie != null && !cookie.isEmpty()) rb.header("Cookie", cookie);
            call = Http.client(pin).newCall(rb.build());
            try (Response response = call.execute()) {
                StringBuilder out = new StringBuilder();
                out.append("HTTP/1.1 ").append(response.code()).append(' ').append(reason(response.code())).append("\r\n");
                for (String name : new String[]{"Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Last-Modified", "ETag"}) {
                    String value = response.header(name);
                    if (value != null) out.append(name).append(": ").append(value).append("\r\n");
                }
                if (response.header("Accept-Ranges") == null) out.append("Accept-Ranges: bytes\r\n");
                out.append("Connection: close\r\n\r\n");
                OutputStream os = s.getOutputStream();
                write(os, out.toString());
                ResponseBody body = response.body();
                if (head || body == null) return;
                // mpv 跳转时会直接断开这条连接，写失败就结束
                try (InputStream in = body.byteStream()) {
                    byte[] buf = new byte[BUFFER];
                    int n;
                    while (!closed && (n = in.read(buf)) > 0) os.write(buf, 0, n);
                    os.flush();
                }
            }
        } catch (Exception ignored) {
        } finally {
            if (call != null) call.cancel();
        }
    }

    private static void write(OutputStream os, String text) throws Exception {
        os.write(text.getBytes(StandardCharsets.ISO_8859_1));
        os.flush();
    }

    private static String reason(int code) {
        switch (code) {
            case 200:
                return "OK";
            case 206:
                return "Partial Content";
            case 404:
                return "Not Found";
            case 416:
                return "Range Not Satisfiable";
            default:
                return String.format(Locale.US, "Status%d", code);
        }
    }
}
