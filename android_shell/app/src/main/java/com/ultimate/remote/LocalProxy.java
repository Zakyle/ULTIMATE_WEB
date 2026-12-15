package com.ultimate.remote;

import android.util.Base64;
import android.webkit.CookieManager;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.InetAddress;
import java.net.ServerSocket;
import java.net.Socket;
import java.net.SocketTimeoutException;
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
    /** 断网后最多重试这么久 */
    static long retryMs = 40_000;

    private final String pin;
    private final Runnable onWaiting;
    private volatile boolean failed;
    private ServerSocket server;
    private volatile boolean closed;

    /** onWaiting：第一次重试没成功，还在继续试（在转发线程里调） */
    LocalProxy(String pin, Runnable onWaiting) {
        this.pin = pin;
        this.onWaiting = onWaiting;
    }

    /** 最近一次是因为网络断了、重试也没连上而中断的 */
    boolean failed() {
        return failed;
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

            OutputStream os = s.getOutputStream();
            boolean answered = false; // 响应头已经发给 mpv 了，之后断网只能悄悄续上
            long first = 0;           // 这段内容在文件里从哪开始
            long length = -1;         // 这段一共多长，-1 不知道
            long sent = 0;
            long giveUpAt = 0;
            int tries = 0;
            byte[] buf = new byte[BUFFER];
            while (!closed) {
                Request.Builder rb = new Request.Builder().url(url).header("X-Ultimate-Native", "1")
                        .header("User-Agent", "UltimateAndroid mpv");
                if (head) rb.head();
                if (answered) rb.header("Range", "bytes=" + (first + sent) + "-" + (first + length - 1));
                else if (range != null) rb.header("Range", range);
                String cookie = CookieManager.getInstance().getCookie(url);
                if (cookie != null && !cookie.isEmpty()) rb.header("Cookie", cookie);
                call = Http.client(pin).newCall(rb.build());
                try (Response response = call.execute()) {
                    int code = response.code();
                    // 电脑那边正在重启：和断网一样等它回来
                    if (code >= 502 && code <= 504) throw new IOException("HTTP " + code);
                    if (!answered) {
                        StringBuilder out = new StringBuilder();
                        out.append("HTTP/1.1 ").append(code).append(' ').append(reason(code)).append("\r\n");
                        for (String name : new String[]{"Content-Type", "Content-Length", "Content-Range", "Accept-Ranges", "Last-Modified", "ETag"}) {
                            String value = response.header(name);
                            if (value != null) out.append(name).append(": ").append(value).append("\r\n");
                        }
                        if (response.header("Accept-Ranges") == null) out.append("Accept-Ranges: bytes\r\n");
                        out.append("Connection: close\r\n\r\n");
                        if (!send(os, out.toString().getBytes(StandardCharsets.ISO_8859_1), -1)) return;
                        answered = true;
                        first = Math.max(0, rangeStart(response));
                        length = number(response.header("Content-Length"));
                    } else if (code != 206 || rangeStart(response) != first + sent) {
                        // 续不上（文件换了、或者不支持从中间取）：不能把错的内容接上去
                        failed = true;
                        return;
                    }
                    failed = false;
                    ResponseBody body = response.body();
                    if (head || body == null) return;
                    InputStream in = body.byteStream();
                    int n;
                    while (!closed && (n = in.read(buf)) > 0) {
                        // mpv 跳转时会直接断开这条连接，写失败就结束
                        if (!send(os, buf, n)) return;
                        sent += n;
                        giveUpAt = 0;
                        tries = 0;
                    }
                    if (closed || length < 0 || sent >= length) {
                        os.flush();
                        return;
                    }
                    throw new IOException("提前断开");
                } catch (IOException e) {
                    if (closed) return;
                    long now = System.nanoTime() / 1_000_000;
                    if (giveUpAt == 0) giveUpAt = now + retryMs;
                    if (now >= giveUpAt || (answered && length < 0)) {
                        failed = true;
                        if (!answered) send(os, "HTTP/1.1 504 Gateway Timeout\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".getBytes(StandardCharsets.ISO_8859_1), -1);
                        return;
                    }
                    if (tries > 0) onWaiting.run();
                    if (!waitWhileOpen(s, (int) Math.min(4000, 500L << Math.min(tries, 3)))) return;
                    tries++;
                }
            }
        } catch (Exception ignored) {
        } finally {
            if (call != null) call.cancel();
        }
    }

    /** 发给 mpv；mpv 已经断开返回 false。和「从电脑读失败」分开，那个要重试，这个不用 */
    private static boolean send(OutputStream os, byte[] data, int count) {
        try {
            os.write(data, 0, count < 0 ? data.length : count);
            return true;
        } catch (IOException e) {
            return false;
        }
    }

    /** 等一会儿再试；期间 mpv 把连接断开了（比如用户跳到了别处）返回 false */
    private static boolean waitWhileOpen(Socket s, int ms) {
        try {
            s.setSoTimeout(ms);
            return s.getInputStream().read() >= 0;
        } catch (SocketTimeoutException e) {
            return true;
        } catch (IOException e) {
            return false;
        }
    }

    private static long number(String value) {
        try {
            return value == null ? -1 : Long.parseLong(value.trim());
        } catch (NumberFormatException e) {
            return -1;
        }
    }

    /** Content-Range: bytes 100-199/1000 里的 100；没有返回 -1 */
    private static long rangeStart(Response response) {
        String value = response.header("Content-Range");
        if (value == null) return -1;
        int dash = value.indexOf('-');
        int space = value.indexOf(' ');
        return space >= 0 && dash > space ? number(value.substring(space + 1, dash)) : -1;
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
