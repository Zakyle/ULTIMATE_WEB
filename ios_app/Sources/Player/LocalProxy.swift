import Foundation
import Network

/// 电脑用自签名证书时，系统播放器会拒绝连接。这里在手机本机开一个只给自己用的转发：
/// 播放器访问 http://127.0.0.1，再由我们按证书指纹验证后去电脑上取。
final class LocalProxy: @unchecked Sendable {
    private let origin: String
    private let headers: [String: String]
    private let session: URLSession
    private let listener: NWListener
    private let queue = DispatchQueue(label: "local-proxy")
    /// 网址里带一段随机字符，本机上别的 App 猜不到
    private let token = UUID().uuidString
    private static let chunk: Int64 = 2 * 1024 * 1024

    init?(server: Server, headers: [String: String]) {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        guard let listener = try? NWListener(using: parameters, on: .any) else { return nil }
        self.listener = listener
        self.headers = headers
        origin = server.origin
        session = Net.session(pin: server.pin)
    }

    deinit { listener.cancel() }

    /// 准备好之后返回端口。
    func start() async -> UInt16? {
        listener.newConnectionHandler = { [weak self] connection in
            guard let self else { return connection.cancel() }
            connection.start(queue: self.queue)
            Task { [weak self] in
                await self?.serve(connection)
                connection.cancel()
            }
        }
        let once = Once()
        return await withCheckedContinuation { done in
            listener.stateUpdateHandler = { [weak listener] state in
                switch state {
                case .ready: once.run { done.resume(returning: listener?.port?.rawValue) }
                case .failed, .cancelled: once.run { done.resume(returning: nil) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func url(for url: URL, port: UInt16) -> URL? {
        URL(string: "http://127.0.0.1:\(port)/\(token)" + url.absoluteString.dropFirst(origin.count))
    }

    private func serve(_ connection: NWConnection) async {
        var head = Data()
        let end = Data("\r\n\r\n".utf8)
        while head.range(of: end) == nil {
            guard head.count < 65536, let data = await receive(connection) else { return }
            head.append(data)
        }
        let lines = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2, first[0] == "GET" || first[0] == "HEAD", first[1].hasPrefix("/\(token)/"),
              let url = URL(string: origin + first[1].dropFirst(token.count + 1))
        else {
            _ = await send(connection, Data("HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
            return
        }
        let range = lines.first { $0.lowercased().hasPrefix("range:") }?.split(separator: "=").last.map(String.init)
        do {
            try await forward(url, range: range, headOnly: first[0] == "HEAD", connection)
        } catch {
            // 还没开始回应的话，告诉播放器失败；已经传了一半就直接断开
            _ = await send(connection, Data("HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n".utf8))
        }
    }

    /// 播放器可能一次要整个文件：拆成小块取，播放器收走一块再取下一块。
    private func forward(_ url: URL, range: String?, headOnly: Bool, _ connection: NWConnection) async throws {
        let bounds = range?.split(separator: "-", omittingEmptySubsequences: false)
        let start = bounds?.first.flatMap { Int64($0) }
        let wanted = bounds.flatMap { $0.count > 1 ? Int64($0[1].trimmingCharacters(in: .whitespaces)) : nil }

        func fetch(_ from: Int64?) async throws -> (Data, HTTPURLResponse) {
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
            if let from {
                request.setValue("bytes=\(from)-\(min(from + Self.chunk - 1, wanted ?? .max))", forHTTPHeaderField: "Range")
            }
            let (body, response): (Data, URLResponse)
            do {
                (body, response) = try await session.data(for: request)
            } catch {
                // 视频取不到：看看是不是电脑连不上、要不要换地址
                Net.reportIfUnreachable(error)
                throw error
            }
            guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
            return (body, http)
        }

        var (body, http) = try await fetch(start)
        let type = http.value(forHTTPHeaderField: "Content-Type") ?? "application/octet-stream"
        var head = "HTTP/1.1 \(http.statusCode) \(http.statusCode < 400 ? "OK" : "Error")\r\nContent-Type: \(type)\r\nConnection: close\r\n"
        let total = http.value(forHTTPHeaderField: "Content-Range")?.split(separator: "/").last.flatMap { Int64($0) }
        guard http.statusCode == 206, let start, let total else {
            head += "Content-Length: \(body.count)\r\n\r\n"
            guard await send(connection, Data(head.utf8)), !headOnly else { return }
            _ = await send(connection, body)
            return
        }
        let last = min(wanted ?? total - 1, total - 1)
        head += "Accept-Ranges: bytes\r\nContent-Range: bytes \(start)-\(last)/\(total)\r\nContent-Length: \(last - start + 1)\r\n\r\n"
        guard await send(connection, Data(head.utf8)), !headOnly else { return }
        var offset = start
        while true {
            guard await send(connection, body) else { return }
            offset += Int64(body.count)
            guard offset <= last else { return }
            guard let next = try? await fetch(offset), next.1.statusCode == 206, !next.0.isEmpty else {
                return connection.cancel()
            }
            (body, http) = next
        }
    }

    private func receive(_ connection: NWConnection) async -> Data? {
        await withCheckedContinuation { done in
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, _, _ in
                done.resume(returning: data?.isEmpty == false ? data : nil)
            }
        }
    }

    private func send(_ connection: NWConnection, _ data: Data) async -> Bool {
        await withCheckedContinuation { done in
            connection.send(content: data, completion: .contentProcessed { done.resume(returning: $0 == nil) })
        }
    }
}

private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var used = false
    func run(_ body: () -> Void) {
        let first = lock.withLock {
            defer { used = true }
            return !used
        }
        if first { body() }
    }
}
