import Foundation
import ImageIO
import SwiftUI
import UIKit
import WebKit

/// 接口返回的 JSON，取值时类型不对就给空值。
typealias JSON = [String: Any]

extension Dictionary where Key == String, Value == Any {
    func str(_ key: String) -> String {
        if let value = self[key] as? String { return value }
        if let value = self[key] as? NSNumber { return value.stringValue }
        return ""
    }

    func num(_ key: String) -> Double {
        if let value = self[key] as? NSNumber { return value.doubleValue }
        if let value = self[key] as? String { return Double(value) ?? 0 }
        return 0
    }

    func int(_ key: String) -> Int { Int(num(key)) }
    func bool(_ key: String) -> Bool { (self[key] as? NSNumber)?.boolValue ?? false }
    func obj(_ key: String) -> JSON { self[key] as? JSON ?? [:] }
    func list(_ key: String) -> [JSON] { self[key] as? [JSON] ?? [] }
    func strings(_ key: String) -> [String] { (self[key] as? [Any] ?? []).compactMap { $0 as? String } }
}

enum ApiError: LocalizedError {
    case status(Int)
    case message(String)
    case invalid

    var errorDescription: String? {
        switch self {
        case .status(let code): code == 401 ? "需要重新登录" : "电脑返回错误（\(code)）"
        case .message(let text): text
        case .invalid: "地址不对"
        }
    }
}

/// 原生页面直接调电脑上的接口，登录状态用网页的 cookie。
@MainActor
final class Api {
    let server: Server
    private var cookies: [HTTPCookie] = []
    private var cookiesAt = Date.distantPast

    init(server: Server) {
        self.server = server
    }

    /// 接口给的相对地址补成完整地址
    nonisolated func url(_ path: String) -> URL? {
        guard !path.isEmpty else { return nil }
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return URL(string: path) }
        return URL(string: server.origin + (path.hasPrefix("/") ? path : "/" + path))
    }

    private func authorized(_ url: URL) async -> URLRequest {
        // 网页里登录、退出后 cookie 会变
        if Date.now.timeIntervalSince(cookiesAt) > 30 {
            cookies = await WKWebsiteDataStore.default().httpCookieStore.allCookies()
            cookiesAt = .now
        }
        var request = URLRequest(url: url)
        for (name, value) in HTTPCookie.requestHeaderFields(with: cookies.filter { $0.matches(url) }) {
            request.setValue(value, forHTTPHeaderField: name)
        }
        return request
    }

    /// 调接口，返回 data 字段。
    func call(_ path: String, _ query: [(String, String)] = [], method: String = "GET", body: JSON? = nil,
              timeout: TimeInterval = 60) async throws -> Any {
        guard var parts = URLComponents(string: server.origin + "/api" + path) else { throw ApiError.invalid }
        if !query.isEmpty {
            parts.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) }
            // 系统不转义「+」，电脑那边会当成空格：搜「C++」就成了搜「C」
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        guard let url = parts.url else { throw ApiError.invalid }
        var request = await authorized(url)
        request.httpMethod = method
        request.timeoutInterval = timeout
        if let body {
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await Net.session(pin: server.pin).data(for: request)
        } catch {
            Net.reportIfUnreachable(error)
            throw error
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else { throw ApiError.status(status) }
        let payload = try JSONSerialization.jsonObject(with: data)
        guard let wrapper = payload as? JSON, wrapper["code"] != nil else { return payload }
        let code = wrapper.int("code")
        guard code == 200 || code == 0 else {
            throw ApiError.message(wrapper.str("msg").isEmpty ? "请求失败" : wrapper.str("msg"))
        }
        return wrapper["data"] ?? NSNull()
    }

    func object(_ path: String, _ query: [(String, String)] = []) async throws -> JSON {
        try await call(path, query) as? JSON ?? [:]
    }

    /// 发了就不管结果（记录点开次数之类）
    func send(_ path: String, method: String = "POST", body: JSON) {
        Task { _ = try? await call(path, method: method, body: body) }
    }

    /// 写进浏览历史，首页的「继续看」靠它
    func recordVisit(_ id: String, _ content: ContentKind, preview: Bool = false) {
        send("/v1/history/visit", body: ["content_type": content.rawValue, "content_id": id, "source": preview ? "preview" : "local"])
    }

    func data(_ url: URL) async -> Data? {
        let request = await authorized(url)
        guard let (data, response) = try? await Net.session(pin: server.pin).data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return data
    }

    /// 大文件直接下到硬盘，不进内存；任务取消时中断下载
    /// accept：动图原图要 WebP（电脑转好了就给小得多的 WebP）。keep 为 false：电脑说这次的别留（还在转）
    func download(_ url: URL, to target: URL, accept: String? = nil) async -> Bool {
        await downloadKeeping(url, to: target, accept: accept).ok
    }

    func downloadKeeping(_ url: URL, to target: URL, accept: String? = nil) async -> (ok: Bool, keep: Bool) {
        var request = await authorized(url)
        if let accept { request.setValue(accept, forHTTPHeaderField: "Accept") }
        guard let (file, response) = try? await Net.session(pin: server.pin).download(for: request) else { return (false, false) }
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200, !Task.isCancelled else { return (false, false) }
        let keep = !(http.value(forHTTPHeaderField: "Cache-Control") ?? "").contains("no-store")
        let folder = target.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: target)
        return ((try? FileManager.default.moveItem(at: file, to: target)) != nil, keep)
    }
}

// ---------- 图片：解码时直接缩到要显示的大小，内存里留最近用过的，硬盘缓存交给 URLCache

@MainActor
final class ImageStore {
    static let shared = ImageStore()
    var api: Api?
    private let memory = NSCache<NSString, UIImage>()
    private var running: [String: Task<UIImage?, Never>] = [:]

    private init() {
        memory.totalCostLimit = 200 * 1024 * 1024
    }

    private static func key(_ url: URL, _ size: Int) -> String { "\(size)|\(url.absoluteString)" }

    func cached(_ url: URL?, size: Int) -> UIImage? {
        guard let url else { return nil }
        return memory.object(forKey: Self.key(url, size) as NSString)
    }

    /// size：长边最多多少像素，0 表示原图
    func image(_ url: URL, size: Int) async -> UIImage? {
        let key = Self.key(url, size)
        if let hit = memory.object(forKey: key as NSString) { return hit }
        if let task = running[key] { return await task.value }
        let task = Task<UIImage?, Never> { [weak self] in
            guard let data = await self?.api?.data(url) else { return nil }
            return await Task.detached(priority: .userInitiated) { ImageStore.decode(data, size) }.value
        }
        running[key] = task
        let image = await task.value
        running[key] = nil
        if let image, let cg = image.cgImage {
            memory.setObject(image, forKey: key as NSString, cost: cg.bytesPerRow * cg.height)
        }
        return image
    }

    func prefetch(_ url: URL?, size: Int) {
        guard let url, cached(url, size: size) == nil, running[Self.key(url, size)] == nil else { return }
        Task { _ = await image(url, size: size) }
    }

    nonisolated static func decode(_ data: Data, _ size: Int) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary)
        else { return nil }
        var options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true
        ]
        if size > 0 { options[kCGImageSourceThumbnailMaxPixelSize] = size }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: image)
    }
}

/// 封面铺满框时显示原图的哪一块
enum CoverFocus: Equatable {
    case center
    /// 横版的影片封面：正面在右半边
    case trailing
    /// 用户框选的区域，原图上的比例（0～1）
    case crop(CGRect)
}

/// 一张图按 focus 铺满给定的框
struct CoverImage: View {
    let image: UIImage
    let mode: ContentMode
    let focus: CoverFocus

    var body: some View {
        if mode == .fit {
            Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
        } else if focus == .center {
            Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
        } else {
            GeometryReader { geo in
                let natural = image.size
                let region = Self.region(focus, box: geo.size, natural: natural)
                let scale = geo.size.width / max(1, region.width)
                Image(uiImage: image)
                    .resizable()
                    .frame(width: natural.width * scale, height: natural.height * scale)
                    .offset(x: -region.minX * scale, y: -region.minY * scale)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            }
        }
    }

    /// 原图上要显示的区域（像素），和框同样的宽高比
    static func region(_ focus: CoverFocus, box: CGSize, natural: CGSize) -> CGRect {
        let nw = natural.width, nh = natural.height
        guard box.width > 0, box.height > 0, nw > 0, nh > 0 else { return CGRect(origin: .zero, size: natural) }
        let ratio = box.width / box.height
        if case .crop(let crop) = focus {
            let cx = crop.midX * nw, cy = crop.midY * nh
            var rw = crop.width * nw, rh = crop.height * nh
            if rw / rh < ratio { rw = rh * ratio } else { rh = rw / ratio }
            if rw > nw { rw = nw; rh = rw / ratio }
            if rh > nh { rh = nh; rw = rh * ratio }
            let x = min(max(cx - rw / 2, 0), max(0, nw - rw))
            let y = min(max(cy - rh / 2, 0), max(0, nh - rh))
            return CGRect(x: x, y: y, width: rw, height: rh)
        }
        if nw / nh > ratio {
            let rw = nh * ratio
            return CGRect(x: focus == .trailing ? nw - rw : (nw - rw) / 2, y: 0, width: rw, height: nh)
        }
        let rh = nw / ratio
        return CGRect(x: 0, y: (nh - rh) / 2, width: nw, height: rh)
    }
}

/// 电脑上的图片。铺满给定的框，多出来的裁掉。
struct RemoteImage: View {
    let url: URL?
    let size: Int
    let mode: ContentMode
    let focus: CoverFocus
    @State private var image: UIImage?
    @State private var failed = false

    init(_ url: URL?, size: Int = 600, mode: ContentMode = .fill, focus: CoverFocus = .center) {
        self.url = url
        self.size = size
        self.mode = mode
        self.focus = focus
        _image = State(initialValue: ImageStore.shared.cached(url, size: size))
    }

    var body: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.12))
            .overlay {
                if let image {
                    CoverImage(image: image, mode: mode, focus: focus)
                } else if failed {
                    Image(systemName: "photo").font(.title3).foregroundStyle(.tertiary)
                }
            }
            .clipped()
            .task(id: url) {
                guard let url else { return }
                if let hit = ImageStore.shared.cached(url, size: size) {
                    image = hit
                    return
                }
                let loaded = await ImageStore.shared.image(url, size: size)
                guard !Task.isCancelled else { return }
                failed = loaded == nil
                withAnimation(.easeOut(duration: 0.18)) { image = loaded }
            }
    }
}

enum Format {
    static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "" }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = total / 60 % 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func size(_ bytes: Double) -> String {
        guard bytes > 0 else { return "" }
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = bytes
        var unit = 0
        while value >= 1000, unit < units.count - 1 {
            value /= 1024
            unit += 1
        }
        return value >= 100 || unit < 2 ? "\(Int(value.rounded())) \(units[unit])" : String(format: "%.1f %@", value, units[unit])
    }

    /// 评分：整数不带小数点
    static func score(_ value: Double) -> String {
        value.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(value)) : String(format: "%.1f", value)
    }

    /// 一段时长，说成「2 小时 5 分」
    static func span(_ seconds: Double) -> String {
        let minutes = Int(seconds / 60)
        return minutes >= 60 ? "\(minutes / 60) 小时 \(minutes % 60) 分" : "\(minutes) 分钟"
    }

    /// "2026-12-04T14:22:18" → "2026-12-04"
    static func day(_ text: String) -> String {
        String(text.prefix(10))
    }

    static func resolution(_ width: Int, _ height: Int) -> String {
        let short = min(width, height)
        guard short > 0 else { return "" }
        switch short {
        case 2000...: return "4K"
        case 1400...: return "2K"
        case 1000...: return "1080p"
        case 700...: return "720p"
        default: return "标清"
        }
    }
}
