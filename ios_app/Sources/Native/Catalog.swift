import Observation
import SwiftUI

struct TagItem: Identifiable, Hashable {
    let id: String
    let name: String
    let count: Int
}

struct ListItem: Identifiable, Hashable {
    let id: String
    let name: String
    let count: Int
    let isDefault: Bool
}

/// 本地库的筛选条件，和网页的高级筛选一样
struct VideoFilter: Equatable {
    var includeTags: [String] = []
    var excludeTags: [String] = []
    var actors: [String] = []
    var makers: [String] = []
    var series: [String] = []
    var lists: [String] = []
    var minScore = 0.0
    var unratedOnly = false
    var durations: [String] = []
    var resolutions: [String] = []
    var orientations: [String] = []

    var isEmpty: Bool { self == VideoFilter() }

    var count: Int {
        includeTags.count + excludeTags.count + actors.count + makers.count + series.count + lists.count
            + (minScore > 0 ? 1 : 0) + (unratedOnly ? 1 : 0) + durations.count + resolutions.count + orientations.count
    }

    var query: [(String, String)] {
        var items: [(String, String)] = []
        items += includeTags.map { ("include_tag_ids", $0) }
        items += excludeTags.map { ("exclude_tag_ids", $0) }
        items += actors.map { ("authors", $0) }
        items += makers.map { ("makers", $0) }
        items += series.map { ("series", $0) }
        items += lists.map { ("list_ids", $0) }
        if minScore > 0 { items.append(("min_score", String(minScore))) }
        if unratedOnly { items.append(("unrated_only", "1")) }
        items += durations.map { ("durations", $0) }
        items += resolutions.map { ("resolutions", $0) }
        items += orientations.map { ("orientations", $0) }
        return items
    }

    static let durationOptions = [("short", "5 分钟内"), ("medium", "5–30 分钟"), ("long", "30 分钟以上")]
    static let resolutionOptions = [("sd", "标清"), ("720p", "720p"), ("1080p", "1080p"), ("2k", "2K"), ("4k", "4K")]
    static let orientationOptions = [("landscape", "横屏"), ("portrait", "竖屏")]
}

/// 卡片大小
enum CardLayout: String, CaseIterable, Identifiable {
    case large, medium, small, list
    var id: String { rawValue }
    var label: String {
        switch self {
        case .large: "大图"
        case .medium: "中图"
        case .small: "小图"
        case .list: "列表"
        }
    }
    var icon: String {
        switch self {
        case .large: "rectangle.grid.1x2"
        case .medium: "square.grid.2x2"
        case .small: "square.grid.3x3"
        case .list: "list.bullet"
        }
    }
    var minimum: CGFloat {
        switch self {
        case .large: 300
        case .medium: 158
        case .small: 104
        case .list: 600
        }
    }
}

/// 视频还是漫画：接口路径、字段名跟着变
enum ContentKind: String, Hashable {
    case video, comic
    var noun: String { self == .video ? "视频" : "漫画" }
    var idKey: String { rawValue + "_id" }
    var idsKey: String { rawValue + "_ids" }
}

/// 标签、清单，以及改动视频 / 漫画的操作（收藏、加清单、打标签、回收站、改类型）
@MainActor
@Observable
final class Catalog {
    let api: Api
    let content: ContentKind
    private(set) var tags: [TagItem] = []
    private(set) var lists: [ListItem] = []
    private(set) var actors: [String] = []
    private(set) var makers: [String] = []
    @ObservationIgnored private var tagsAt = Date.distantPast
    @ObservationIgnored private var listsAt = Date.distantPast

    init(api: Api, content: ContentKind = .video) {
        self.api = api
        self.content = content
    }

    private var raw: String { content.rawValue }

    var favoriteList: ListItem? { lists.first { $0.isDefault } }

    func tagName(_ id: String) -> String { tags.first { $0.id == id }?.name ?? id }
    func listName(_ id: String) -> String { lists.first { $0.id == id }?.name ?? id }

    /// 列表接口顺带给的演员、片商
    func facets(actors: [String], makers: [String]) {
        if !actors.isEmpty { self.actors = actors }
        if !makers.isEmpty { self.makers = makers }
    }

    func loadTags(force: Bool = false) async {
        guard force || Date.now.timeIntervalSince(tagsAt) > 60 else { return }
        guard let data = try? await api.call("/v1/\(raw)/tags") as? [JSON] else { return }
        tags = data.map { TagItem(id: $0.str("id"), name: $0.str("name"), count: $0.int(raw + "_count")) }
            .sorted { $0.count > $1.count }
        tagsAt = .now
    }

    func loadLists(force: Bool = false) async {
        guard force || Date.now.timeIntervalSince(listsAt) > 60 else { return }
        guard let data = try? await api.call("/v1/list/list", [("content_type", raw)]) as? [JSON] else { return }
        lists = data.map {
            ListItem(id: $0.str("id"), name: $0.str("name"), count: $0.int(raw + "_count"), isDefault: $0.bool("is_default"))
        }
        listsAt = .now
    }

    /// 收藏 / 取消收藏，返回现在是不是收藏了
    func toggleFavorite(_ id: String) async throws -> Bool {
        let path = content == .video ? "/v1/list/video/favorite/toggle" : "/v1/list/favorite/toggle"
        let data = try await api.call(path, method: "PUT", body: [content.idKey: id, "source": "local"]) as? JSON
        listsAt = .distantPast
        return data?.bool("is_favorited") ?? false
    }

    func addToList(_ listId: String, videos: [String]) async throws {
        _ = try await api.call("/v1/list/\(raw)/bind", method: "PUT", body: ["list_id": listId, raw + "_id_list": videos, "source": "local"])
        listsAt = .distantPast
    }

    func removeFromList(_ listId: String, videos: [String]) async throws {
        let query = [("list_id", listId), ("source", "local")] + videos.map { (raw + "_id_list", $0) }
        _ = try await api.call("/v1/list/\(raw)/remove", query, method: "DELETE")
        listsAt = .distantPast
    }

    func createList(_ name: String) async throws {
        _ = try await api.call("/v1/list/add", method: "POST", body: ["list_name": name, "desc": "", "content_type": raw])
        await loadLists(force: true)
    }

    /// 视频的标签整个换成这些
    func setTags(_ id: String, tags: [String]) async throws {
        _ = try await api.call("/v1/\(raw)/tag/bind", method: "PUT", body: [content.idKey: id, "tag_id_list": tags])
        tagsAt = .distantPast
    }

    func addTags(_ tags: [String], videos: [String]) async throws {
        _ = try await api.call("/v1/\(raw)/tag/batch-add", method: "PUT", body: [content.idsKey: videos, "tag_ids": tags])
        tagsAt = .distantPast
    }

    func createTag(_ name: String) async throws -> TagItem {
        let data = try await api.call("/v1/tag/add", method: "POST", body: ["tag_name": name, "content_type": raw]) as? JSON ?? [:]
        let tag = TagItem(id: data.str("id"), name: data.str("name").isEmpty ? name : data.str("name"), count: 0)
        tags.append(tag)
        return tag
    }

    func trash(_ ids: [String]) async throws {
        if ids.count == 1 {
            _ = try await api.call("/v1/\(raw)/trash/move", method: "PUT", body: [content.idKey: ids[0]])
        } else {
            _ = try await api.call("/v1/\(raw)/trash/batch-move", method: "PUT", body: [content.idsKey: ids])
        }
    }

    func setKind(_ ids: [String], kind: VideoKind) async throws {
        _ = try await api.call("/v1/video/kind", method: "PUT", body: ["video_ids": ids, "kind": kind.rawValue])
    }
}

/// 页面底部弹出来一会儿就消失的提示
@MainActor
@Observable
final class NativeToast {
    private(set) var text = ""
    @ObservationIgnored private var hideTask: Task<Void, Never>?

    func show(_ text: String) {
        withAnimation(.snappy) { self.text = text }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut) { self?.text = "" }
        }
    }
}

struct NativeToastView: View {
    let toast: NativeToast

    var body: some View {
        VStack {
            Spacer()
            if !toast.text.isEmpty {
                Text(toast.text)
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.bottom, 110)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
    }
}
