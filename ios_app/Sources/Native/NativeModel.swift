import Observation
import SwiftUI

/// 原生页面里能去的地方
enum NativeRoute: Hashable {
    case folder(String)
    case video(String)
}

/// 原生界面（视频本地库、视频详情、漫画阅读器）的状态。网页在它们下面，播放、管理功能还是交给网页。
@MainActor
@Observable
final class NativeModel {
    let api: Api
    /// 本地库里一层层点进去的页面
    var libraryPath: [NativeRoute] = []
    /// 从网页里点开的视频详情（搜索结果、清单等），盖在网页上
    var overlayRoot: NativeRoute?
    var overlayPath: [NativeRoute] = []
    var reader: ReaderModel?
    /// 网页当前在本地库
    private(set) var onLibraryPage = false
    /// 网页正在给原生页面放视频（?native=1）
    private(set) var hosting = false
    /// 本地库第一次显示时才建
    private(set) var libraryCreated = false
    let library: LibraryState

    @ObservationIgnored var emit: ((String, [String: Any]) -> Void)?
    @ObservationIgnored var playerOpen: () -> Bool = { false }
    @ObservationIgnored private var releaseWanted = false

    init(server: Server) {
        api = Api(server: server)
        library = LibraryState(api: api)
        ImageStore.shared.api = api
    }

    func libraryVisible(mode: String) -> Bool { onLibraryPage && mode == "video" }

    /// 网页换了页面
    func routeChanged(path: String, native: Bool, web: Bool) {
        hosting = native
        if !native { onLibraryPage = path == "/library" && !web }
        if onLibraryPage, !libraryCreated { libraryCreated = true }
        if !native { releaseWanted = false }
    }

    func openVideo(_ id: String) {
        overlayPath = []
        overlayRoot = .video(id)
    }

    func closeOverlay() {
        overlayRoot = nil
        overlayPath = []
        release()
    }

    /// 在网页里打开（编辑、管理等原生还没有的功能）
    func openWeb(_ path: String) {
        releaseWanted = false
        emit?("native.open", ["path": path])
    }

    func play(_ id: String, episode: Int = 0) {
        releaseWanted = false
        emit?("native.play", ["id": id, "episode": episode])
    }

    func openReader(_ id: String, page: Int) {
        let reader = ReaderModel(api: api, id: id, startPage: page) { [weak self] last in
            withAnimation(.easeOut(duration: 0.22)) { self?.reader = nil }
            self?.emit?("native.readerClosed", ["id": id, "page": last])
        } fallback: { [weak self] in
            self?.webReader(id, page: page)
        }
        reader.onWebOpen = { [weak self] last in self?.webReader(id, page: last) }
        self.reader = reader
    }

    /// 网页的阅读器：原生打不开的，或者要用更多设置
    private func webReader(_ id: String, page: Int) {
        reader = nil
        emit?("native.open", ["path": "/reader/\(id)?web=1" + (page > 0 ? "&page=\(page)" : "")])
    }

    /// 回到本地库首页或关掉详情：网页也退出放视频的那页。小窗还在放就等它关了再退。
    func release() {
        guard hosting, overlayRoot == nil, libraryPath.isEmpty || !onLibraryPage else { return }
        if playerOpen() {
            releaseWanted = true
        } else {
            emit?("native.release", [:])
        }
    }

    func playerClosed() {
        guard releaseWanted else { return }
        releaseWanted = false
        release()
    }
}

// ---------- 列表

enum VideoKind: String, CaseIterable, Identifiable {
    case all = ""
    case movie
    case general
    var id: String { rawValue }
    var label: String {
        switch self {
        case .all: "全部"
        case .movie: "影片"
        case .general: "普通视频"
        }
    }
}

struct SortOption: Hashable, Identifiable {
    let field: String
    let order: String
    let label: String
    var id: String { field + ":" + order }

    static func options(for kind: VideoKind) -> [SortOption] {
        var list = [
            SortOption(field: "", order: "desc", label: "默认顺序"),
            SortOption(field: "create_time", order: "desc", label: "最近导入"),
            SortOption(field: "create_time", order: "asc", label: "最早导入"),
            SortOption(field: "name", order: "asc", label: "名称 A-Z"),
            SortOption(field: "name", order: "desc", label: "名称 Z-A"),
            SortOption(field: "score", order: "desc", label: "评分最高"),
            SortOption(field: "score", order: "asc", label: "评分最低"),
            SortOption(field: "random", order: "desc", label: "随机排序"),
            SortOption(field: "date", order: "desc", label: kind == .general ? "文件日期最新" : "最新发布"),
            SortOption(field: "date", order: "asc", label: kind == .general ? "文件日期最早" : "最早发布")
        ]
        if kind == .general {
            list += [
                SortOption(field: "duration", order: "desc", label: "时长最长"),
                SortOption(field: "duration", order: "asc", label: "时长最短"),
                SortOption(field: "resolution", order: "desc", label: "清晰度最高"),
                SortOption(field: "resolution", order: "asc", label: "清晰度最低")
            ]
        }
        return list
    }
}

struct VideoCard: Identifiable, Hashable {
    let id: String
    let title: String
    let cover: URL?
    let general: Bool
    let duration: Double
    let size: Double
    let subtitle: String
    let score: Double
    let aspect: CGFloat

    init(_ item: JSON, api: Api) {
        id = item.str("id")
        title = item.str("title").isEmpty ? item.str("code") : item.str("title")
        let thumb = item.str("cover_thumbnail_url")
        cover = api.url(thumb.isEmpty ? item.str("cover_url") : thumb)
        general = item.str("video_kind") == "general"
        duration = item.num("media_duration")
        size = item.num("media_size")
        score = item.num("score")
        let folder = item.str("library_folder").split(separator: "/").last.map(String.init) ?? ""
        if general {
            subtitle = [folder, Format.resolution(item.int("media_width"), item.int("media_height"))]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        } else {
            subtitle = [item.strings("actors").prefix(2).joined(separator: "、"), item.str("code")]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        }
        // "16 / 9"
        let ratio = item.obj("display").obj("cover").str("mobile_aspect_ratio")
        let parts = ratio.split(separator: "/").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        aspect = parts.count == 2 && parts[1] > 0 ? CGFloat(parts[0] / parts[1]) : 16 / 9
    }
}

struct FolderItem: Identifiable, Hashable {
    let name: String
    let path: String
    let count: Int
    let size: Double
    let covers: [URL]
    var id: String { path }

    init(_ item: JSON, api: Api) {
        name = item.str("name")
        path = item.str("path")
        count = item.int("count")
        size = item.num("size")
        covers = item.strings("covers").compactMap { api.url($0) }
    }
}

/// 一页列表：本地库首页、某个文件夹。
@MainActor
@Observable
final class VideoList {
    let api: Api
    let kind: VideoKind
    /// nil：不分文件夹全部列出；""：文件夹的最上层
    let folder: String?
    let keyword: String
    let sort: SortOption
    private(set) var items: [VideoCard] = []
    private(set) var folders: [FolderItem] = []
    private(set) var total = 0
    private(set) var kindCounts: [String: Int] = [:]
    private(set) var loading = false
    private(set) var loaded = false
    private(set) var error = ""
    @ObservationIgnored private var page = 0
    @ObservationIgnored private var pages = 1
    @ObservationIgnored private var generation = 0

    init(api: Api, kind: VideoKind, folder: String?, keyword: String = "", sort: SortOption) {
        self.api = api
        self.kind = kind
        self.folder = folder
        self.keyword = keyword
        self.sort = sort
    }

    var hasMore: Bool { page < pages }

    func reload() async {
        generation += 1
        let mine = generation
        loading = true
        error = ""
        do {
            var found: [FolderItem] = []
            if let folder, keyword.isEmpty {
                let list = try await api.call("/v1/video/folders", [("parent", folder)]) as? [JSON] ?? []
                found = list.map { FolderItem($0, api: api) }
            }
            let data = try await fetch(1)
            guard mine == generation else { return }
            folders = found
            apply(data, append: false)
            loaded = true
        } catch {
            guard mine == generation else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }

    func loadMore() async {
        guard !loading, hasMore else { return }
        let mine = generation
        loading = true
        do {
            let data = try await fetch(page + 1)
            guard mine == generation else { return }
            apply(data, append: true)
        } catch {
            guard mine == generation else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func fetch(_ number: Int) async throws -> JSON {
        var query: [(String, String)] = [
            ("paginate", "1"), ("summary", "1"), ("page", "\(number)"), ("page_size", "30"), ("include_available_authors", "1")
        ]
        if !sort.field.isEmpty {
            query += [("sort_type", sort.field), ("sort_order", sort.order)]
        }
        if !keyword.isEmpty { query.append(("keyword", keyword)) }
        if kind != .all { query.append(("video_kind", kind.rawValue)) }
        if let folder, keyword.isEmpty {
            if !folder.isEmpty { query.append(("folder", folder)) }
            query.append(("folder_direct", "1"))
        }
        let data = try await api.object("/v1/video/list", query)
        page = number
        return data
    }

    private func apply(_ data: JSON, append: Bool) {
        let cards = data.list("items").map { VideoCard($0, api: api) }
        if append {
            let known = Set(items.map(\.id))
            items += cards.filter { !known.contains($0.id) }
        } else {
            items = cards
        }
        total = data.int("total")
        pages = max(1, data.int("total_pages"))
        let counts = data.obj("filter_facets").obj("video_kinds")
        if !counts.isEmpty { kindCounts = counts.mapValues { ($0 as? NSNumber)?.intValue ?? 0 } }
    }
}

/// 本地库首页的筛选条件，换了就重新取。
@MainActor
@Observable
final class LibraryState {
    let api: Api
    var kind: VideoKind {
        didSet { UserDefaults.standard.set(kind.rawValue, forKey: "native.kind"); refresh() }
    }
    var sort: SortOption {
        didSet { UserDefaults.standard.set(sort.id, forKey: "native.sort"); refresh() }
    }
    /// 普通视频按文件夹看
    var byFolder: Bool {
        didSet { UserDefaults.standard.set(byFolder, forKey: "native.byFolder"); refresh() }
    }
    var keyword = ""
    private(set) var list: VideoList

    init(api: Api) {
        self.api = api
        let defaults = UserDefaults.standard
        let kind = VideoKind(rawValue: defaults.string(forKey: "native.kind") ?? "") ?? .all
        let sortId = defaults.string(forKey: "native.sort") ?? ""
        let sort = SortOption.options(for: kind).first { $0.id == sortId } ?? SortOption.options(for: kind)[0]
        let byFolder = defaults.object(forKey: "native.byFolder") as? Bool ?? true
        self.kind = kind
        self.sort = sort
        self.byFolder = byFolder
        list = VideoList(api: api, kind: kind, folder: kind == .general && byFolder ? "" : nil, sort: sort)
    }

    var showsFolders: Bool { kind == .general && byFolder }

    func refresh() {
        if !SortOption.options(for: kind).contains(sort) {
            sort = SortOption.options(for: kind)[0]
            return
        }
        let text = keyword.trimmingCharacters(in: .whitespaces)
        list = VideoList(api: api, kind: kind, folder: showsFolders ? "" : nil, keyword: text, sort: sort)
        Task { await list.reload() }
    }
}
