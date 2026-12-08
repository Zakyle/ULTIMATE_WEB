import CryptoKit
import Foundation
import Observation
import Security

/// 电脑上的 Ultimate。pin：自签名证书的 SHA-256 指纹，系统本来就信任的证书不记。
struct Server: Codable, Hashable, Identifiable {
    var origin: String
    var pin: String?
    var id: String { origin }
    var address: String { origin.replacingOccurrences(of: "^https?://", with: "", options: .regularExpression) }
}

@MainActor
@Observable
final class ServerStore {
    private(set) var servers: [Server] = []
    private(set) var current: Server?

    init() {
        if let data = UserDefaults.standard.data(forKey: "servers"),
           let list = try? JSONDecoder().decode([Server].self, from: data) { servers = list }
        let last = UserDefaults.standard.string(forKey: "server")
        current = servers.first { $0.origin == last }
    }

    func connect(_ server: Server) {
        servers.removeAll { $0.origin == server.origin }
        servers.insert(server, at: 0)
        current = server
        save()
    }

    func disconnect() {
        current = nil
        save()
    }

    func remove(_ server: Server) {
        servers.removeAll { $0.origin == server.origin }
        save()
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(servers), forKey: "servers")
        UserDefaults.standard.set(current?.origin, forKey: "server")
    }
}

enum Net {
    static let defaultPort = 5173

    static func fingerprint(_ trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else { return nil }
        return SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
    }

    private static var sessions: [String: URLSession] = [:]
    private static let lock = NSLock()

    /// 只认这个指纹的证书；系统信任的证书照常放行。
    static func session(pin: String?) -> URLSession {
        lock.withLock {
            if let existing = sessions[pin ?? ""] { return existing }
            let config = URLSessionConfiguration.default
            config.httpShouldSetCookies = false
            config.timeoutIntervalForRequest = 20
            let session = URLSession(configuration: config, delegate: TrustDelegate(pin: pin, learn: false), delegateQueue: nil)
            sessions[pin ?? ""] = session
            return session
        }
    }

    /// 访问 /health，确认是 Ultimate，并记下证书指纹。
    static func probe(_ origin: String, timeout: Double) async -> Server? {
        guard let url = URL(string: origin + "/health") else { return nil }
        let delegate = TrustDelegate(pin: nil, learn: true)
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        guard let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8), text.contains("\"status\""), text.contains("\"ok\"")
        else { return nil }
        return Server(origin: origin, pin: delegate.learned)
    }

    /// 用户输入或二维码里的地址：没写协议先试 https 再试 http，没写端口用默认端口。
    static func resolve(_ text: String) async -> Server? {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var schemes = ["https", "http"]
        if let range = raw.range(of: "://") {
            schemes = [String(raw[..<range.lowerBound]).lowercased()]
            raw = String(raw[range.upperBound...])
        }
        raw = raw.split(separator: "/").first.map(String.init) ?? ""
        guard !raw.isEmpty else { return nil }
        if schemes.count == 2, !raw.contains(":") { raw += ":\(defaultPort)" }
        for scheme in schemes {
            // 默认端口去掉，和浏览器里的网址写法一致
            let suffix = scheme == "https" ? ":443" : ":80"
            let host = raw.hasSuffix(suffix) ? String(raw.dropLast(suffix.count)) : raw
            if let server = await probe("\(scheme)://\(host.lowercased())", timeout: 5) { return server }
        }
        return nil
    }

    /// 在同一个 Wi-Fi 网段里找。
    static func scan(found: @escaping @MainActor (Server) -> Void) async {
        guard let ip = wifiAddress() else { return }
        let parts = ip.split(separator: ".")
        guard parts.count == 4 else { return }
        let prefix = parts[0...2].joined(separator: ".")
        var hosts = (1...254).map { "\(prefix).\($0)" }.filter { $0 != ip }.makeIterator()
        await withTaskGroup(of: Server?.self) { group in
            for _ in 0..<40 {
                if let host = hosts.next() { group.addTask { await probeHost(host) } }
            }
            for await server in group {
                if Task.isCancelled { group.cancelAll(); break }
                if let server { await found(server) }
                if let host = hosts.next() { group.addTask { await probeHost(host) } }
            }
        }
    }

    private static func probeHost(_ host: String) async -> Server? {
        if let https = await probe("https://\(host):\(defaultPort)", timeout: 2) { return https }
        return await probe("http://\(host):\(defaultPort)", timeout: 1)
    }

    private static func wifiAddress() -> String? {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return nil }
        defer { freeifaddrs(list) }
        var cursor = list
        while let item = cursor?.pointee {
            cursor = item.ifa_next
            guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
                  String(cString: item.ifa_name) == "en0" else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            return String(cString: host)
        }
        return nil
    }
}

final class TrustDelegate: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let pin: String?
    private let learn: Bool
    private(set) var learned: String?

    init(pin: String?, learn: Bool) {
        self.pin = pin
        self.learn = learn
    }

    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust, !SecTrustEvaluateWithError(trust, nil)
        else { return (.performDefaultHandling, nil) }
        let print = Net.fingerprint(trust)
        if learn { learned = print }
        if learn || (pin != nil && pin == print) {
            return (.useCredential, URLCredential(trust: trust))
        }
        return (.cancelAuthenticationChallenge, nil)
    }
}
