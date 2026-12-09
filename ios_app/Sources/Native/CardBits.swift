import SwiftUI

// 视频、漫画卡片和详情页共用的小部件，和网页的样式一一对应

extension Format {
    /// 入库多久了：刚刚、5分钟、3小时、2天，再早写日期
    static func added(_ text: String) -> String {
        guard let date = parseDate(text) else { return "" }
        let diff = Date.now.timeIntervalSince(date)
        if diff < 60 { return "刚刚" }
        if diff < 3600 { return "\(Int(diff / 60))分钟" }
        if diff < 86400 { return "\(Int(diff / 3600))小时" }
        if diff < 7 * 86400 { return "\(Int(diff / 86400))天" }
        let calendar = Calendar.current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let month = String(format: "%02d-%02d", parts.month ?? 0, parts.day ?? 0)
        return calendar.isDate(date, equalTo: .now, toGranularity: .year) ? month : "\(parts.year ?? 0)-\(month)"
    }

    /// 看了 / 读了多久：秒、分钟、小时
    static func watch(_ seconds: Double) -> String {
        let total = max(0, Int(seconds))
        if total < 60 { return "\(total) 秒" }
        let minutes = total / 60
        if minutes < 60 { return "\(minutes) 分钟" }
        let hours = Double(minutes) / 60
        let text = minutes < 600 ? String(format: "%.1f", hours) : String(format: "%.0f", hours)
        return (text.hasSuffix(".0") ? String(text.dropLast(2)) : text) + " 小时"
    }

    static func parseDate(_ text: String) -> Date? {
        // 去掉小数秒，T 换成空格
        let raw = String(text.trimmingCharacters(in: .whitespaces).split(separator: ".").first ?? "")
            .replacingOccurrences(of: "T", with: " ")
        guard !raw.isEmpty else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        for format in ["yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm", "yyyy-MM-dd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) { return date }
        }
        return nil
    }
}

/// 综合评分：来源评分 + 点开次数 + 观看 / 阅读时长，后端算好
struct CompositeScore: Equatable {
    let score: Double
    let sourceRating: Double
    let sourcePeople: Int
    let views: Int
    let seconds: Double

    init?(_ item: JSON) {
        let data = item.obj("composite_score")
        guard data["score"] is NSNumber else { return nil }
        score = data.num("score")
        sourceRating = data.num("source_rating")
        sourcePeople = data.int("source_rating_count")
        views = data.int("view_count")
        seconds = data.num("watch_seconds")
    }

    /// 「综合」一行后面的说明
    func hint(site: String) -> String {
        [
            sourceRating > 0 ? "\(site) \(String(format: "%.2f", sourceRating))" + (sourcePeople > 0 ? "（\(sourcePeople) 人）" : "") : "暂无 \(site) 评分",
            "点开 \(views) 次",
            "观看 \(Format.watch(seconds))"
        ].joined(separator: " · ")
    }
}

/// 版本标签（无码、汉化……），颜色和桌面端一样：
/// 无码 / 无修正 红，汉化 蓝，DL版 青，全彩 琥珀，其他（LTX去码、普通去码）紫
struct NameBadge: View {
    let text: String
    var small = false

    var body: some View {
        Text(text)
            .font(.system(size: small ? 9 : 11, weight: .bold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, small ? 4 : 6)
            .padding(.vertical, small ? 1 : 2)
            .background(Self.color(text).opacity(0.92), in: .rect(cornerRadius: 4))
            .shadow(color: .black.opacity(0.25), radius: 2, y: 1)
    }

    static func color(_ text: String) -> Color {
        switch text {
        case "无码", "无修正": Color(red: 220 / 255, green: 38 / 255, blue: 38 / 255)
        case "汉化": Color(red: 37 / 255, green: 99 / 255, blue: 235 / 255)
        case "DL版": Color(red: 13 / 255, green: 148 / 255, blue: 136 / 255)
        case "全彩": Color(red: 217 / 255, green: 119 / 255, blue: 6 / 255)
        default: Color(red: 124 / 255, green: 58 / 255, blue: 237 / 255)
        }
    }
}

/// 封面左下角的一排版本标签
struct CoverBadges: View {
    let badges: [String]
    var small = false

    var body: some View {
        HStack(spacing: 3) {
            ForEach(badges, id: \.self) { NameBadge(text: $0, small: small) }
        }
    }
}

/// 封面右下角的评分：综合评分优先，没有就用自评
struct CoverScore: View {
    var composite: CompositeScore?
    var score: Double = 0
    var compact = false

    var body: some View {
        if let composite {
            CoverTag(text: (compact ? "" : "综合 ") + String(format: "%.2f", composite.score), icon: "star.fill")
        } else if score > 0 {
            CoverTag(text: Format.score(score), icon: "star.fill")
        }
    }
}

/// 封面角上的小黑底标签
struct CoverTag: View {
    let text: String
    var tint: Color = .black.opacity(0.62)
    var icon: String?

    var body: some View {
        HStack(spacing: 2) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(icon == "star.fill" ? Color(red: 1, green: 197 / 255, blue: 61 / 255) : .white)
            }
            Text(text)
        }
        .font(.system(size: 10, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(.white)
        .lineLimit(1)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(tint, in: .rect(cornerRadius: 5))
    }
}

/// 详情页顶上的一排数字（页数、综合、评分、大小……）
struct StatItem: Identifiable {
    let label: String
    let value: String
    var id: String { label }
}

struct StatRow: View {
    let items: [StatItem]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items) { item in
                VStack(spacing: 2) {
                    Text(item.value).font(.subheadline.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                    Text(item.label).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(Color.secondary.opacity(0.1), in: .rect(cornerRadius: 12, style: .continuous))
            }
        }
    }
}

/// 一行「名称 · 内容」
struct InfoLine: Identifiable {
    let label: String
    let value: String
    var copy = false
    var id: String { label }
}

struct InfoGrid: View {
    let rows: [InfoLine]
    var toast: NativeToast?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ForEach(rows) { row in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(row.label).font(.subheadline).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
                    Text(row.value).font(.subheadline).textSelection(.enabled)
                    Spacer(minLength: 0)
                    if row.copy {
                        Button {
                            UIPasteboard.general.string = row.value
                            toast?.show("已复制\(row.label)")
                        } label: {
                            Image(systemName: "doc.on.doc").font(.footnote)
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel("复制\(row.label)")
                    }
                }
            }
        }
    }
}

/// 打开来源网站（JavDB、E-Hentai）
func sourcePage(_ item: JSON, video: Bool) -> URL? {
    let stored = item.str("source_page_url")
    if stored.hasPrefix("http") { return URL(string: stored) }
    guard video else { return nil }
    let id = item.str("id")
    if id.uppercased().hasPrefix("JAVDB") {
        return URL(string: "https://javdb.com/v/" + (String(id.dropFirst(5)).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""))
    }
    let code = item.str("code")
    guard !code.isEmpty else { return nil }
    var parts = URLComponents(string: "https://javdb.com/search")
    parts?.queryItems = [URLQueryItem(name: "q", value: code), URLQueryItem(name: "f", value: "all")]
    return parts?.url
}

func sourceSite(_ url: URL?, video: Bool) -> String {
    if video { return "JavDB" }
    return url?.host?.contains("exhentai") == true ? "ExHentai" : "E-Hentai"
}

/// 平台标签（FapTap、JAVDB……），后端说不显示的就不显示
func platformBadge(_ item: JSON) -> String {
    let badge = item.obj("display").obj("badge")
    let label = badge.str("label").isEmpty ? (item.str("platform").isEmpty ? item.str("plugin_name") : item.str("platform")) : badge.str("label")
    if badge["show_platform_label"] is NSNumber, !badge.bool("show_platform_label") { return "" }
    return label
}
