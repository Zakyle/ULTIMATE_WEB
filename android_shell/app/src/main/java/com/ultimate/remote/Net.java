package com.ultimate.remote;

import android.content.Context;
import android.net.ConnectivityManager;
import android.net.LinkAddress;
import android.net.LinkProperties;
import android.net.Network;
import android.net.NetworkCapabilities;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.Inet4Address;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.net.URL;
import java.security.MessageDigest;
import java.security.cert.Certificate;
import java.security.cert.CertificateException;
import java.security.cert.X509Certificate;
import java.net.NetworkInterface;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.Set;
import java.util.List;

import javax.net.ssl.HttpsURLConnection;
import javax.net.ssl.SSLContext;
import javax.net.ssl.SSLSocketFactory;
import javax.net.ssl.TrustManager;
import javax.net.ssl.X509TrustManager;

/** 局域网里找电脑上的 Ultimate、探测地址、按指纹信任自签名证书。都是阻塞调用，放在后台线程里用。 */
final class Net {
    private Net() {
    }

    /** 现在用的是按流量计费的网络（移动数据、别人开的热点）：少提前下，省流量 */
    static boolean metered(Context context) {
        try {
            return ((ConnectivityManager) context.getSystemService(Context.CONNECTIVITY_SERVICE)).isActiveNetworkMetered();
        } catch (Exception e) {
            return false;
        }
    }

    static final class Probe {
        boolean ok;
        String url;          // 实际连通的 scheme://host:port
        String fingerprint;  // https 时服务器证书的 SHA-256
        String error;
    }

    static String sha256(byte[] data) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256").digest(data);
            StringBuilder out = new StringBuilder();
            for (byte b : digest) out.append(String.format("%02x", b));
            return out.toString();
        } catch (Exception e) {
            return null;
        }
    }

    /**
     * 只认指定指纹的证书；pin 为空时什么证书都接受（仅用于第一次探测，探测完就记下指纹）。
     * 主机名不校验：电脑的自签名证书一般不含局域网 IP。
     */
    static SSLSocketFactory pinnedFactory(final String pin) {
        try {
            SSLContext context = SSLContext.getInstance("TLS");
            context.init(null, new TrustManager[]{pinnedTrust(pin)}, null);
            return context.getSocketFactory();
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    /** 和 pinnedFactory 同样的校验规则（原生播放器 / 查看器的 OkHttp 要单独拿到它）。 */
    static X509TrustManager pinnedTrust(final String pin) {
        {
            return new X509TrustManager() {
                @Override
                public void checkClientTrusted(X509Certificate[] chain, String authType) {
                }

                @Override
                public void checkServerTrusted(X509Certificate[] chain, String authType) throws CertificateException {
                    if (pin == null) return;
                    if (chain == null || chain.length == 0 || !pin.equals(sha256(chain[0].getEncoded()))) {
                        throw new CertificateException("电脑的证书和第一次连接时不一样");
                    }
                }

                @Override
                public X509Certificate[] getAcceptedIssuers() {
                    return new X509Certificate[0];
                }
            };
        }
    }

    static HttpURLConnection open(String url, String pin, int timeoutMs) throws Exception {
        HttpURLConnection conn = (HttpURLConnection) new URL(url).openConnection();
        if (conn instanceof HttpsURLConnection) {
            HttpsURLConnection https = (HttpsURLConnection) conn;
            https.setSSLSocketFactory(pinnedFactory(pin));
            https.setHostnameVerifier((hostname, session) -> true);
        }
        conn.setConnectTimeout(timeoutMs);
        conn.setReadTimeout(timeoutMs);
        conn.setInstanceFollowRedirects(false);
        return conn;
    }

    /** GET {origin}/health，返回的是 Ultimate 的健康检查才算连通。 */
    static Probe probe(String origin, int timeoutMs) {
        Probe result = new Probe();
        result.url = origin;
        HttpURLConnection conn = null;
        try {
            conn = open(origin + "/health", null, timeoutMs);
            conn.setRequestProperty("Accept", "application/json");
            int code = conn.getResponseCode();
            if (conn instanceof HttpsURLConnection) {
                Certificate[] certs = ((HttpsURLConnection) conn).getServerCertificates();
                if (certs.length > 0) result.fingerprint = sha256(certs[0].getEncoded());
            }
            String body = read(conn.getInputStream(), 4096);
            if (code == 200 && body.contains("\"status\"") && body.contains("\"ok\"")) {
                result.ok = true;
            } else {
                result.error = "这个地址不是 Ultimate（HTTP " + code + "）";
            }
        } catch (javax.net.ssl.SSLException e) {
            result.error = "SSL";
        } catch (Exception e) {
            result.error = e.getClass().getSimpleName() + ": " + e.getMessage();
        } finally {
            if (conn != null) conn.disconnect();
        }
        return result;
    }

    /** 先试 https（电脑端默认开 HTTPS），握手失败再试 http。 */
    static Probe probeBoth(String hostPort, int timeoutMs) {
        Probe https = probe("https://" + hostPort, timeoutMs);
        if (https.ok) return https;
        Probe http = probe("http://" + hostPort, timeoutMs);
        if (http.ok) return http;
        return https.error != null && !"SSL".equals(https.error) ? https : http;
    }

    /**
     * lan 不为空时直接走这个网络，绕开代理：有的代理会先假装任何地址都连得上。
     * 系统不允许绕开（锁定 VPN）时按普通方式连。
     */
    static boolean portOpen(String host, int port, int timeoutMs, Network lan) {
        try (Socket socket = new Socket()) {
            if (lan != null) {
                try {
                    lan.bindSocket(socket);
                } catch (Exception ignored) {
                }
            }
            socket.connect(new InetSocketAddress(host, port), timeoutMs);
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    static String read(InputStream in, int limit) throws Exception {
        try (InputStream input = in) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[1024];
            int n;
            while ((n = input.read(buf)) > 0 && out.size() < limit) out.write(buf, 0, n);
            return out.toString("UTF-8");
        }
    }

    /**
     * 局域网所在的网络：优先 Wi-Fi / 有线。开着代理（VPN）时系统的「当前网络」是代理的虚拟网卡，
     * 拿它的地址去搜会搜错网段，所以要跳过。
     */
    @SuppressWarnings("deprecation")
    static Network lanNetwork(Context context) {
        try {
            ConnectivityManager cm = (ConnectivityManager) context.getSystemService(Context.CONNECTIVITY_SERVICE);
            Network ethernet = null;
            for (Network network : cm.getAllNetworks()) {
                NetworkCapabilities caps = cm.getNetworkCapabilities(network);
                if (caps == null || caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) || ipv4(cm, network) == null) continue;
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) return network;
                if (caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)) ethernet = network;
            }
            return ethernet;
        } catch (Exception e) {
            return null;
        }
    }

    private static String ipv4(ConnectivityManager cm, Network network) {
        LinkProperties props = network == null ? null : cm.getLinkProperties(network);
        if (props == null) return null;
        for (LinkAddress address : props.getLinkAddresses()) {
            InetAddress inet = address.getAddress();
            if (inet instanceof Inet4Address && !inet.isLoopbackAddress()) return inet.getHostAddress();
        }
        return null;
    }

    /** 本机在局域网里的 IPv4 地址；没有 Wi-Fi / 有线时退回系统当前网络，都没有返回 null。 */
    static String localIpv4(Context context) {
        try {
            ConnectivityManager cm = (ConnectivityManager) context.getSystemService(Context.CONNECTIVITY_SERVICE);
            Network lan = lanNetwork(context);
            return ipv4(cm, lan != null ? lan : cm.getActiveNetwork());
        } catch (Exception e) {
            return null;
        }
    }

    /**
     * 要搜索的地址：先是连过的电脑，再是它们所在的网段和本机各网卡的网段。
     * 开着代理时系统给的「本机地址」不一定可靠，所以几处来源合在一起用。
     */
    static List<String> searchHosts(Context context, List<String> knownHosts) {
        Set<String> hosts = new LinkedHashSet<>(knownHosts);
        hosts.addAll(subnetHosts(localIpv4(context)));
        for (String ip : interfaceIps()) hosts.addAll(subnetHosts(ip));
        for (String known : knownHosts) hosts.addAll(subnetHosts(known));
        return new ArrayList<>(hosts);
    }

    /** 各网卡的局域网地址，跳过代理 / VPN 和移动数据的网卡。 */
    private static List<String> interfaceIps() {
        List<String> out = new ArrayList<>();
        try {
            for (NetworkInterface nic : Collections.list(NetworkInterface.getNetworkInterfaces())) {
                if (!nic.isUp() || nic.isLoopback() || nic.getName().matches("(tun|ppp|rmnet|ccmni|v4-|dummy|p2p).*")) continue;
                for (InetAddress address : Collections.list(nic.getInetAddresses())) {
                    if (address instanceof Inet4Address && address.isSiteLocalAddress()) out.add(address.getHostAddress());
                }
            }
        } catch (Exception ignored) {
        }
        return out;
    }

    /** 查找失败时显示给用户看的网络情况。 */
    @SuppressWarnings("deprecation")
    static String describe(Context context) {
        StringBuilder out = new StringBuilder();
        try {
            ConnectivityManager cm = (ConnectivityManager) context.getSystemService(Context.CONNECTIVITY_SERVICE);
            for (Network network : cm.getAllNetworks()) {
                NetworkCapabilities caps = cm.getNetworkCapabilities(network);
                LinkProperties props = cm.getLinkProperties(network);
                if (caps == null) continue;
                out.append(props == null ? "?" : props.getInterfaceName()).append(' ')
                        .append(caps.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ? "代理" : "")
                        .append(caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ? "WiFi" : "")
                        .append(' ').append(ipv4(cm, network)).append("；");
            }
            Network lan = lanNetwork(context);
            if (lan != null) {
                try (Socket socket = new Socket()) {
                    lan.bindSocket(socket);
                    out.append("可绕开代理");
                } catch (Exception e) {
                    out.append("不能绕开代理");
                }
            }
        } catch (Exception e) {
            out.append(e);
        }
        return out.toString();
    }

    /** 同一个 /24 网段里除自己以外的地址，离自己近的排前面（家用路由器一般按顺序分配）。 */
    static List<String> subnetHosts(String ip) {
        List<String> hosts = new ArrayList<>();
        if (ip == null) return hosts;
        if (!ip.matches("\\d{1,3}(\\.\\d{1,3}){3}")) return hosts;
        String[] parts = ip.split("\\.");
        String prefix = parts[0] + "." + parts[1] + "." + parts[2] + ".";
        int self = Integer.parseInt(parts[3]);
        for (int d = 1; d < 255; d++) {
            if (self - d >= 1) hosts.add(prefix + (self - d));
            if (self + d <= 254) hosts.add(prefix + (self + d));
        }
        return hosts;
    }
}
