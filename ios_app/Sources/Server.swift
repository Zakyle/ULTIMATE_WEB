import CryptoKit
import Foundation
import Network
import Observation
import Security
import WebKit

/// 电脑上的 Ultimate。pin：自签名证书的 SHA-256 指纹，系统本来就信任的证书不记。
/// backup：同一台电脑的另一个地址（组网、外网），主地址连不上时自动换过去。
struct Server: Codable, Hashable, Identifiable {
    var origin: String
    var pin: String?
    var backup: String?
    var backupPin: String?
    var id: String { origin }
    var address: String { Server.address(origin) }
    /// 只有地址和指纹：正在用的那一个
    var endpoint: Server { Server(origin: origin, pin: pin) }
    var backupEndpoint: Server? { backup.map { Server(origin: $0, pin: backupPin) } }

    static func address(_ origin: String) -> String {
        origin.replacingOccurrences(of: "^https?://", with: "", options: .regularExpression)
    }
}

extension Notification.Name {
    /// 接口、网页连不上电脑了：看要不要换到备用地址
    static let serverUnreachable = Notification.Name("ultimate.serverUnreachable")
}

@MainActor
@Observable
final class ServerStore {
    private(set) var servers: [Server] = []
    /// 正在用的地址：主地址或备用地址
    private(set) var current: Server?
    /// current 属于哪台电脑（连过的列表里记的是主地址）
    private(set) var primary: String?
    /// 打开时有备用地址：先看哪个能连
    private(set) var picking = false
    /// 换地址前网页在哪一页，换过去接着开这一页
    @ObservationIgnored private var resumePath: String?
    /// 正在看视频、漫画时不为了换回主地址打断
    @ObservationIgnored var busy: () -> Bool = { false }
    /// 换地址前调：视频直接换到新地址接着放，记下网页设置，返回网页现在的路径（在看视频时带上自动播放）
    @ObservationIgnored var beforeSwitch: (@MainActor (Server) async -> String?)?
    /// 换地址前的界面：播放器、原生页面停在哪一层，新界面接着用
    @ObservationIgnored var previous: WebModel?
    /// 播放器放到一半连不上电脑，正等着看有没有能用的地址；没换地址时告诉它结果（连得上吗、中间断过吗）
    @ObservationIgnored var settled: ((_ found: Bool, _ outage: Bool) -> Void)?
    /// 换地址前正在看的漫画（id、页码、是不是预览库），换过去接着看
    @ObservationIgnored var readerState: () -> (id: String, page: Int, preview: Bool)? = { nil }
    @ObservationIgnored private var resumeReader: (id: String, page: Int, preview: Bool)?
    @ObservationIgnored private var switching = false
    @ObservationIgnored private var searchTask: Task<Void, Never>?
    @ObservationIgnored private var searchRun = 0
    @ObservationIgnored private var networkTask: Task<Void, Never>?
    @ObservationIgnored private var checkedAt = Date.distantPast
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var sawFirstPath = false
    /// 上次用的地址（主或备）：换地址时从它把登录状态带过去
    @ObservationIgnored private var lastActive = UserDefaults.standard.string(forKey: "serverActive")

    var entry: Server? { servers.first { $0.origin == primary } }
    var onBackup: Bool { current != nil && current?.origin != primary }

    init() {
        if let data = UserDefaults.standard.data(forKey: "servers"),
           let list = try? JSONDecoder().decode([Server].self, from: data) { servers = list }
        let last = UserDefaults.standard.string(forKey: "server")
        if let entry = servers.first(where: { $0.origin == last }) {
            primary = entry.origin
            current = entry.endpoint
            if entry.backup != nil {
                picking = true
                Task { await pick() }
            }
        }
        NotificationCenter.default.addObserver(forName: .serverUnreachable, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { _ = self?.recheck(returnToPrimary: false) }
        }
        // 换了网络（出门、回家、Wi-Fi 和蜂窝切换）：看看现在该用哪个地址
        monitor.pathUpdateHandler = { [weak self] _ in
            MainActor.assumeIsolated { self?.networkChanged() }
        }
        monitor.start(queue: .main)
        _ = Net.metered
    }

    func connect(_ server: Server) {
        var server = server.endpoint
        if let old = servers.first(where: { $0.origin == server.origin }) {
            server.backup = old.backup
            server.backupPin = old.backupPin
        }
        servers.removeAll { $0.origin == server.origin }
        servers.insert(server, at: 0)
        primary = server.origin
        current = server.endpoint
        remember(server.origin)
        save()
    }

    func disconnect() {
        current = nil
        primary = nil
        save()
    }

    func remove(_ server: Server) {
        servers.removeAll { $0.origin == server.origin }
        save()
    }

    /// 设置、去掉一台电脑的备用地址。
    func setBackup(_ backup: Server?, for origin: String) {
        guard let index = servers.firstIndex(where: { $0.origin == origin }) else { return }
        servers[index].backup = backup?.origin
        servers[index].backupPin = backup?.pin
        // 正在用的备用地址被去掉或改了：回到主地址
        if primary == origin, onBackup, current?.origin != backup?.origin { switchTo(servers[index].endpoint) }
        save()
    }

    /// 换地址后网页接着开的那一页（只取一次）
    func takeResumePath() -> String? {
        defer { resumePath = nil }
        return resumePath
    }

    /// 换地址后接着看的漫画（只取一次）
    func takeResumeReader() -> (id: String, page: Int, preview: Bool)? {
        defer { resumeReader = nil }
        return resumeReader
    }

    /// 看正在用的地址还通不通，不通就换另一个能连的。
    /// returnToPrimary：在用备用地址时，主地址又能连了就换回去（不在看视频、漫画时）。
    /// 返回 true 表示正在找能连的地址。
    @discardableResult
    func recheck(returnToPrimary: Bool) -> Bool {
        guard entry?.backup != nil, current != nil, !picking else { return false }
        if searchTask != nil || switching { return true }
        guard Date.now.timeIntervalSince(checkedAt) > 5 else { return false }
        startSearch(returnToPrimary: returnToPrimary)
        return true
    }

    private func startSearch(returnToPrimary: Bool) {
        guard let entry, let backup = entry.backupEndpoint, let active = current else { return }
        let main = entry.endpoint
        let onMain = active.origin == main.origin
        let back = !onMain && returnToPrimary && !busy()
        // 前一个优先：要换回主地址时多等它一会儿
        let first = back ? main : active
        let second = back ? active : (onMain ? backup : main)
        searchTask?.cancel()
        searchRun += 1
        let run = searchRun
        let began = Date.now
        searchTask = Task {
            let found = await Self.firstReachable(first, second, grace: back ? 4 : 0.8)
            guard run == searchRun else { return }
            searchTask = nil
            checkedAt = .now
            // 等的时候点开了视频、漫画：不为了换回主地址打断
            if let found, found.origin != active.origin, current?.origin == active.origin, !(back && busy()) {
                switchTo(found)
            } else {
                settled?(found != nil, Date.now.timeIntervalSince(began) > 2)
            }
        }
    }

    /// 两个地址一起试，哪个先通用哪个；都通时用 preferred（other 先通的话再等它 grace 秒）。都连不上返回 nil。
    nonisolated private static func firstReachable(_ preferred: Server, _ other: Server, grace: Double,
                                                   delays: [Double] = [0, 1, 2, 3, 4, 5, 6, 8, 10, 13, 16, 20, 25]) async -> Server? {
        enum Answer { case preferred, other, graceOver, failed }
        return await withTaskGroup(of: Answer.self) { group in
            defer { group.cancelAll() }
            group.addTask { await keepTrying(preferred, delays: delays) ? .preferred : .failed }
            group.addTask { await keepTrying(other, delays: delays) ? .other : .failed }
            for await answer in group {
                switch answer {
                case .preferred: return preferred
                case .graceOver: return other
                case .other:
                    group.addTask {
                        try? await Task.sleep(for: .seconds(grace))
                        return .graceOver
                    }
                case .failed: break
                }
            }
            return nil
        }
    }

    /// 刚换网络时组网、路由往往还没接通，发出去的连接会石沉大海：每隔一会儿重新试一次，不等前一次超时。
    nonisolated private static func keepTrying(_ server: Server, delays: [Double]) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            defer { group.cancelAll() }
            for delay in delays {
                group.addTask {
                    if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
                    guard !Task.isCancelled else { return false }
                    return await reachable(server, timeout: 4)
                }
            }
            for await ok in group where ok { return true }
            return false
        }
    }

    /// 打开时：主地址能连就用主地址，不然用备用地址；都连不上还是主地址（显示连不上）。
    private func pick() async {
        defer { picking = false }
        guard let entry, let backup = entry.backupEndpoint else { return }
        let chosen = await Self.firstReachable(entry.endpoint, backup, grace: 1.2, delays: [0, 1, 2]) ?? entry.endpoint
        // 上次在另一个地址上登录的：把登录状态带过来
        if let last = lastActive, last != chosen.origin, [entry.origin, backup.origin].contains(last) {
            await CookieCarry.carry(from: last, to: chosen.origin)
        }
        current = chosen
        remember(chosen.origin)
    }

    private func networkChanged() {
        // 开始监听时会先报一次现在的网络，不算换了网络
        guard sawFirstPath else {
            sawFirstPath = true
            return
        }
        networkTask?.cancel()
        networkTask = Task {
            // 换网络时会连着报好几次，合成一次；正在试的作废，按新网络重新试
            repeat { try? await Task.sleep(for: .milliseconds(300)) } while !Task.isCancelled && (picking || switching)
            if !Task.isCancelled { startSearch(returnToPrimary: true) }
        }
    }

    private func switchTo(_ server: Server) {
        guard let from = current?.origin, from != server.origin, !switching else { return }
        switching = true
        resumeReader = readerState()
        Task {
            defer { switching = false }
            // 同一台电脑：登录状态带过去，不用再登录一次
            await CookieCarry.carry(from: from, to: server.origin)
            resumePath = await beforeSwitch?(server)
            // 等的时候断开、换了别的电脑
            guard current?.origin == from else {
                previous = nil
                return
            }
            current = server
            // 换的时候播放器正好又报错、在等结果的话，告诉它
            settled?(true, true)
            remember(server.origin)
        }
    }

    private func remember(_ origin: String) {
        lastActive = origin
        UserDefaults.standard.set(origin, forKey: "serverActive")
    }

    /// 是那台电脑上的 Ultimate，而且证书和记下的一样。
    nonisolated static func reachable(_ server: Server, timeout: Double) async -> Bool {
        guard let found = await Net.probe(server.origin, timeout: timeout) else { return false }
        return found.pin == server.pin
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(servers), forKey: "servers")
        UserDefaults.standard.set(primary, forKey: "server")
    }
}

/// 网页的设置（主题、阅读器设置等）存在 localStorage 里，是按地址分开的：换地址时记下来，新地址的网页一开始就写进去。
enum WebStorageCarry {
    private static let key = "webStorageCarry"

    static func save(_ json: String) {
        UserDefaults.standard.set(json, forKey: key)
    }

    /// 只取一次；返回在网页最开始执行的脚本（同一个窗口里只写一次，之后网页自己改的不会被盖掉）
    static func takeScript() -> String? {
        guard let json = UserDefaults.standard.string(forKey: key) else { return nil }
        UserDefaults.standard.removeObject(forKey: key)
        guard json.hasPrefix("{"), json.count > 2 else { return nil }
        return "(function(d){try{if(sessionStorage.getItem('__ulwCarried'))return;sessionStorage.setItem('__ulwCarried','1');"
            + "for(var k in d){if(k==='ulw.switch.back'){sessionStorage.setItem(k,d[k]);continue}if(typeof d[k]==='string')localStorage.setItem(k,d[k])}}catch(e){}})(\(json))"
    }
}

/// 网页的登录状态是按地址存的 cookie：换到同一台电脑的另一个地址时复制过去。
enum CookieCarry {
    @MainActor static func carry(from source: String, to target: String) async {
        guard let from = URL(string: source), let to = URL(string: target),
              let fromHost = from.host()?.lowercased(), let toHost = to.host()?.lowercased(),
              fromHost != toHost else { return }
        let store = WKWebsiteDataStore.default().httpCookieStore
        for cookie in await store.allCookies() {
            let domain = cookie.domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard domain == fromHost || fromHost.hasSuffix("." + domain) else { continue }
            var properties = cookie.properties ?? [:]
            properties[.domain] = toHost
            properties.removeValue(forKey: .originURL)
            properties.removeValue(forKey: .secure)
            if cookie.isSecure, to.scheme == "https" { properties[.secure] = "TRUE" }
            if let copy = HTTPCookie(properties: properties) { await store.setCookie(copy) }
        }
    }
}

enum Net {
    static let defaultPort = 5173

    static func fingerprint(_ trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else { return nil }
        return SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
    }

    private static let path: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.start(queue: .global(qos: .utility))
        return monitor
    }()

    /// 现在用的是移动数据或别人开的热点。第一次问时系统还没给结果，ServerStore 启动时先问一次
    static var metered: Bool { path.currentPath.isExpensive }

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

    /// 连不上电脑的错误（不是电脑返回的错误）：告诉 ServerStore 看看要不要换地址。
    static func reportIfUnreachable(_ error: Error) {
        let codes: [URLError.Code] = [.timedOut, .cannotConnectToHost, .cannotFindHost, .networkConnectionLost,
                                      .notConnectedToInternet, .dnsLookupFailed]
        guard let error = error as? URLError, codes.contains(error.code) else { return }
        reportUnreachable()
    }

    static func reportUnreachable() {
        Task { @MainActor in NotificationCenter.default.post(name: .serverUnreachable, object: nil) }
    }

    /// 电脑二维码里 #also= 后面的其他地址（组网、外网），第一个当备用地址。
    static func alsoAddresses(_ text: String) -> [String] {
        guard let range = text.range(of: "#also=") else { return [] }
        return text[range.upperBound...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// 现在连不上的备用地址：照主地址的写法补全（协议、端口），证书按主地址的认（同一台电脑同一张证书）。
    static func guess(_ text: String, like primary: Server) -> Server? {
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let main = URLComponents(string: primary.origin), let mainScheme = main.scheme else { return nil }
        var scheme = mainScheme
        if let range = raw.range(of: "://") {
            scheme = String(raw[..<range.lowerBound]).lowercased()
            raw = String(raw[range.upperBound...])
        }
        raw = raw.split(separator: "/").first.map(String.init)?.lowercased() ?? ""
        guard !raw.isEmpty, ["http", "https"].contains(scheme) else { return nil }
        let hasPort = raw.hasPrefix("[") ? raw.contains("]:") : raw.contains(":")
        if !hasPort, !text.contains("://"), let port = main.port { raw += ":\(port)" }
        guard URL(string: "\(scheme)://\(raw)")?.host() != nil else { return nil }
        return Server(origin: "\(scheme)://\(raw)", pin: scheme == "https" ? primary.pin : nil)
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
