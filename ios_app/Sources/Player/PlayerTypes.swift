import SwiftUI
import UIKit

struct Episode: Identifiable, Hashable {
    let index: Int
    let label: String
    let name: String
    var id: Int { index }
}

struct Quality: Identifiable, Hashable {
    let value: Int
    let name: String
    var id: Int { value }
}

struct SubtitleOption: Identifiable, Hashable {
    let id: String
    let label: String
    let detail: String
    let disabled: Bool
}

struct Cue {
    let start: Double
    let end: Double
    let text: String
}

enum PlayMode: String, CaseIterable, Identifiable {
    case next, loop, pause
    var id: String { rawValue }
    var label: String {
        switch self {
        case .next: "顺序播放"
        case .loop: "单集循环"
        case .pause: "播完暂停"
        }
    }
    var detail: String {
        switch self {
        case .next: "播完自动播放下一集"
        case .loop: "播完从头重播这一集"
        case .pause: "播完停在最后"
        }
    }
    var symbol: String {
        switch self {
        case .next: "text.line.last.and.arrowtriangle.forward"
        case .loop: "repeat.1"
        case .pause: "arrow.right.to.line"
        }
    }
}

/// 片头片尾，秒
struct SkipRange: Equatable {
    var enabled = true
    var intro = 0.0
    var outro = 0.0

    init() {}

    init(_ data: [String: Any]) {
        enabled = data["enabled"] as? Bool ?? true
        intro = data["intro"] as? Double ?? 0
        outro = data["outro"] as? Double ?? 0
    }

    var data: [String: Any] { ["enabled": enabled, "intro": intro, "outro": outro] }
}

enum SleepMode: Hashable, Identifiable {
    case off, episode, minutes(Int)
    var id: Self { self }
    static let all: [SleepMode] = [.off, .episode] + [15, 30, 45, 60, 90].map { SleepMode.minutes($0) }
    var label: String {
        switch self {
        case .off: "不开启"
        case .episode: "播完当前这集"
        case let .minutes(value): "\(value) 分钟后"
        }
    }
}

/// 字幕样式，和网页播放器用同一份设置（playerPrefs.js）
struct SubtitleStyle: Equatable {
    var effects = true
    var scale = 100.0
    var position = 7.0
    var color = "#ffffff"
    var edge = "shadow"
    var background = 35.0
    var font = "default"
    var bold = false
    var auto = true
    var language = "zh"

    init() {}

    init(_ data: [String: Any]) {
        effects = data["subEffects"] as? Bool ?? effects
        scale = data["subScale"] as? Double ?? scale
        position = data["subPos"] as? Double ?? position
        color = data["subColor"] as? String ?? color
        edge = data["subEdge"] as? String ?? edge
        background = data["subBg"] as? Double ?? background
        font = data["subFont"] as? String ?? font
        bold = data["subBold"] as? Bool ?? bold
        auto = data["subAuto"] as? Bool ?? auto
        language = data["subLang"] as? String ?? language
    }

    var data: [String: Any] {
        ["subEffects": effects, "subScale": scale, "subPos": position, "subColor": color, "subEdge": edge,
         "subBg": background, "subFont": font, "subBold": bold, "subAuto": auto, "subLang": language]
    }

    static let colors = [("#ffffff", "白"), ("#ffe14d", "黄"), ("#5ee6ff", "青"), ("#7dff8a", "绿"), ("#ffa6d5", "粉")]
    static let edges = [("none", "无"), ("shadow", "阴影"), ("thin", "细描边"), ("thick", "粗描边")]
    static let languages = [("zh", "中文"), ("ja", "日语"), ("en", "英语"), ("", "不限")]
}

/// 电脑读出来的视频参数
struct MediaDetails: Equatable {
    var container = ""
    var codec = ""
    var width = 0
    var height = 0
    var fps = 0.0
    var hdr = false
    var kbps = 0
    var fileName = ""
    var fileSize = 0.0
    var audio: [String] = []

    mutating func merge(_ data: [String: Any]) {
        container = data["container"] as? String ?? container
        codec = data["codec"] as? String ?? codec
        width = data["width"] as? Int ?? width
        height = data["height"] as? Int ?? height
        fps = data["fps"] as? Double ?? fps
        hdr = data["hdr"] as? Bool ?? hdr
        kbps = data["kbps"] as? Int ?? kbps
        fileName = data["fileName"] as? String ?? fileName
        fileSize = data["fileSize"] as? Double ?? fileSize
        audio = data["audio"] as? [String] ?? audio
    }
}

/// 以前生成过的整张预览图
struct Storyboard {
    let urls: [URL]
    let columns: Int
    let rows: Int
    let count: Int
    let interval: Double

    init?(_ data: [String: Any]?) {
        guard let data, let list = data["urls"] as? [String], !list.isEmpty,
              let columns = data["columns"] as? Int, let rows = data["rows"] as? Int, let count = data["count"] as? Int,
              let interval = data["interval"] as? Double, columns > 0, rows > 0, count > 0, interval > 0 else { return nil }
        urls = list.compactMap { URL(string: $0) }
        guard urls.count == list.count else { return nil }
        self.columns = columns
        self.rows = rows
        self.count = count
        self.interval = interval
    }
}

struct Toast: Equatable {
    let id = UUID()
    let text: String
}

struct ABLoop: Equatable {
    var a: Double?
    var b: Double?
    /// 放完几遍了
    var done = 0
    var active: Bool { a != nil && b != nil }
}

/// 带十分之一秒：01:23.4
func clockTenths(_ value: Double) -> String {
    let tenths = max(0, Int((value * 10).rounded()))
    return clock(Double(tenths / 10)) + ".\(tenths % 10)"
}

func clock(_ value: Double) -> String {
    let total = max(0, Int(value.isFinite ? value : 0))
    let h = total / 3600, m = total / 60 % 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}

func resolutionLabel(_ width: Int, _ height: Int) -> String {
    let short = min(width, height)
    if short >= 2000 { return "4K" }
    if short >= 1400 { return "2K" }
    return short > 0 ? "\(short)P" : ""
}

func rateLabel(_ value: Float) -> String { value.formatted(.number.precision(.fractionLength(0...2))) + "x" }

extension Color {
    init(hex: String) {
        let value = UInt32(hex.dropFirst(), radix: 16) ?? 0xffffff
        self.init(red: Double(value >> 16 & 0xff) / 255, green: Double(value >> 8 & 0xff) / 255, blue: Double(value & 0xff) / 255)
    }
}

/// 整台手机的下载速度
struct NetworkMeter {
    private var last: (bytes: UInt64, time: Double)?

    mutating func sample() -> String {
        let bytes = Self.received(), now = CACurrentMediaTime()
        defer { last = (bytes, now) }
        guard let last, now > last.time, bytes >= last.bytes else { return "" }
        let speed = Double(bytes - last.bytes) / (now - last.time)
        return speed >= 1_048_576 ? String(format: "%.1f MB/s", speed / 1_048_576) : "\(Int(speed / 1024)) KB/s"
    }

    private static func received() -> UInt64 {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return 0 }
        defer { freeifaddrs(list) }
        var total: UInt64 = 0
        var cursor = list
        while let item = cursor?.pointee {
            cursor = item.ifa_next
            guard let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_LINK), let data = item.ifa_data else { continue }
            let name = String(cString: item.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") else { continue }
            total += UInt64(data.assumingMemoryBound(to: if_data.self).pointee.ifi_ibytes)
        }
        return total
    }
}
