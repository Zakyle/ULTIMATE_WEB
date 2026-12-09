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
    let catalog: Catalog
    let toast = NativeToast()
    /// 弹出的面板（筛选、清单、标签、预览图）
    var sheet: NativeSheet?
    /// 等确认移入回收站的视频
    var pendingTrash: [String] = []
    /// 全屏看的预览图
    var gallery: Gallery?
    /// 标签、清单改过了，打开着的详情页要重新取
    var revision = 0
    /// 刚改过的收藏状态（列表里的数据还是旧的）
    private(set) var favorites: [String: Bool] = [:]

    @ObservationIgnored var emit: ((String, [String: Any]) -> Void)?
    @ObservationIgnored var playerOpen: () -> Bool = { false }
    @ObservationIgnored private var releaseWanted = false

    init(server: Server) {
        api = Api(server: server)
        catalog = Catalog(api: api)
        library = LibraryState(api: api, catalog: catalog)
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

    /// 本地库按这个条件筛（详情页点演员、标签）
    func showLibrary(_ filter: VideoFilter, kind: VideoKind? = nil) {
        library.apply(filter: filter, kind: kind)
        libraryPath = []
        if overlayRoot != nil || !onLibraryPage {
            overlayRoot = nil
            overlayPath = []
            emit?("native.open", ["path": "/library"])
        }
    }

    func isFavorite(_ id: String, listIds: [String]) -> Bool {
        if let value = favorites[id] { return value }
        return listIds.contains(catalog.favoriteList?.id ?? "list_favorites_video")
    }

    func toggleFavorite(_ id: String, listIds: [String]) async {
        do {
            let now = try await catalog.toggleFavorite(id)
            favorites[id] = now
            toast.show(now ? "已收藏" : "已取消收藏")
        } catch {
            toast.show(error.localizedDescription)
        }
    }

    func trash(_ ids: [String]) async {
        do {
            try await catalog.trash(ids)
            let gone = Set(ids)
            library.list.remove(ids)
            library.selecting = false
            func shown(_ route: NativeRoute) -> Bool {
                if case .video(let id) = route { return gone.contains(id) }
                return false
            }
            libraryPath.removeAll(where: shown)
            overlayPath.removeAll(where: shown)
            if let root = overlayRoot, shown(root) { closeOverlay() }
            toast.show(ids.count > 1 ? "\(ids.count) 个视频已移入回收站" : "已移入回收站")
        } catch {
            toast.show(error.localizedDescription)
        }
    }

    /// 交给电脑后台做的批量任务
    func batchTask(_ path: String, _ ids: [String], name: String) async {
        do {
            try await catalog.batchTask(path, videos: ids)
            library.selecting = false
            toast.show("已开始\(name)，电脑在后台处理")
        } catch {
            toast.show(error.localizedDescription)
        }
    }

    func setKind(_ ids: [String], kind: VideoKind) async {
        do {
            try await catalog.setKind(ids, kind: kind)
            library.selecting = false
            library.refresh()
            toast.show("已改为\(kind.label)")
        } catch {
            toast.show(error.localizedDescription)
        }
    }

    func play(_ id: String, episode: Int = 0) {
        releaseWanted = false
        emit?("native.play", ["id": id, "episode": episode])
    }

    func openReader(_ id: String, page: Int) {
        reader = ReaderModel(api: api, id: id, startPage: page) { [weak self] last in
            withAnimation(.easeOut(duration: 0.22)) { self?.reader = nil }
            self?.emit?("native.readerClosed", ["id": id, "page": last])
        }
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

enum TagTarget: Hashable {
    case video(String)
    case batch([String])
}

enum NativeSheet: Identifiable {
    case filter
    case lists([String])
    case tags(TagTarget)
    case edit(String)
    case cover(String)
    case crop(String)
    case parts(String)
    case merge([String])
    case importVideos
    case missing

    var id: String {
        switch self {
        case .filter: "filter"
        case .edit(let id): "edit" + id
        case .cover(let id): "cover" + id
        case .crop(let id): "crop" + id
        case .parts(let id): "parts" + id
        case .merge(let ids): "merge" + ids.joined(separator: ",")
        case .importVideos: "import"
        case .missing: "missing"
        case .lists(let ids): "lists" + ids.joined(separator: ",")
        case .tags(.video(let id)): "tags" + id
        case .tags(.batch(let ids)): "tags" + ids.joined(separator: ",")
        }
    }
}

struct Gallery: Identifiable {
    let id = UUID()
    let urls: [URL]
    let start: Int
}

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

struct VideoCard: Identifiable, Equatable {
    let id: String
    let title: String
    let cover: URL?
    let general: Bool
    let duration: Double
    let size: Double
    let subtitle: String
    let score: Double
    let aspect: CGFloat
    /// 封面怎么放：竖版海报卡片上显示原图的哪一块，竖屏的普通视频整张显示
    let focus: CoverFocus
    let fit: Bool
    let listIds: [String]
    let code: String
    let actors: [String]
    let resolution: String
    let views: Int
    let date: String

    init(_ item: JSON, api: Api) {
        id = item.str("id")
        listIds = item.strings("list_ids")
        code = item.str("code")
        actors = item.strings("actors")
        resolution = Format.resolution(item.int("media_width"), item.int("media_height"))
        views = item.int("view_count")
        date = item.str("date")
        title = item.str("title").isEmpty ? item.str("code") : item.str("title")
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
        // 和网页一样：普通视频 16:9 横版，影片 7:10 竖版海报
        let ratio = item.obj("display").obj("cover").str("aspect_ratio")
        let parts = ratio.split(separator: "/").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        let source = parts.count == 2 && parts[1] > 0 ? parts[0] / parts[1] : 16.0 / 9
        let crop = item.obj("display").obj("cover_crop")
        let hasCrop = crop.num("w") > 0 && crop.num("h") > 0 && (crop.num("w") < 0.999 || crop.num("h") < 0.999)
        let jacket = !item.str("code").isEmpty && source > 1.2
        var thumb = item.str("cover_thumbnail_url")
        if general {
            aspect = 16 / 9
            focus = .center
            fit = item.int("media_height") > item.int("media_width")
        } else {
            aspect = 7 / 10
            fit = false
            if hasCrop {
                focus = .crop(CGRect(x: crop.num("x"), y: crop.num("y"), width: crop.num("w"), height: crop.num("h")))
                // 只显示一小块时用原图，不然放大了糊
                if crop.num("w") < 0.5 { thumb = "" }
            } else {
                focus = jacket ? .trailing : .center
            }
            // 横版封面只显示一半，换宽一点的缩略图
            if jacket || hasCrop { thumb = thumb.replacingOccurrences(of: "w=360", with: "w=640") }
        }
        cover = api.url(thumb.isEmpty ? item.str("cover_url") : thumb)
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
    let filter: VideoFilter
    @ObservationIgnored weak var catalog: Catalog?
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

    init(api: Api, kind: VideoKind, folder: String?, keyword: String = "", sort: SortOption, filter: VideoFilter = VideoFilter(),
         catalog: Catalog? = nil) {
        self.api = api
        self.kind = kind
        // 有筛选条件时不分文件夹，直接列出符合的
        self.folder = filter.isEmpty ? folder : nil
        self.keyword = keyword
        self.sort = sort
        self.filter = filter
        self.catalog = catalog
    }

    var hasMore: Bool { page < pages }

    func remove(_ ids: [String]) {
        let gone = Set(ids)
        let before = items.count
        items.removeAll { gone.contains($0.id) }
        total = max(0, total - (before - items.count))
    }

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
        query += filter.query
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
        catalog?.facets(actors: data.strings("available_authors"), makers: data.strings("available_makers"))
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
    private(set) var filter = VideoFilter()
    var layout: CardLayout {
        didSet { UserDefaults.standard.set(layout.rawValue, forKey: "native.layout") }
    }
    /// 多选管理
    var selecting = false {
        didSet { if !selecting { selection = [] } }
    }
    var selection: Set<String> = []
    private(set) var list: VideoList
    let catalog: Catalog

    init(api: Api, catalog: Catalog) {
        self.api = api
        self.catalog = catalog
        layout = CardLayout(rawValue: UserDefaults.standard.string(forKey: "native.layout") ?? "") ?? .medium
        let defaults = UserDefaults.standard
        let kind = VideoKind(rawValue: defaults.string(forKey: "native.kind") ?? "") ?? .all
        let sortId = defaults.string(forKey: "native.sort") ?? ""
        let sort = SortOption.options(for: kind).first { $0.id == sortId } ?? SortOption.options(for: kind)[0]
        let byFolder = defaults.object(forKey: "native.byFolder") as? Bool ?? true
        self.kind = kind
        self.sort = sort
        self.byFolder = byFolder
        list = VideoList(api: api, kind: kind, folder: kind == .general && byFolder ? "" : nil, sort: sort, catalog: catalog)
    }

    func apply(filter: VideoFilter, kind: VideoKind? = nil) {
        self.filter = filter
        if let kind, kind != self.kind {
            self.kind = kind
        } else {
            refresh()
        }
    }

    var showsFolders: Bool { kind == .general && byFolder }
    /// 本地文件已经没了的视频个数
    var missingCount = 0
    var missingDismissed = false

    func refresh() {
        if !SortOption.options(for: kind).contains(sort) {
            sort = SortOption.options(for: kind)[0]
            return
        }
        let text = keyword.trimmingCharacters(in: .whitespaces)
        list = VideoList(api: api, kind: kind, folder: showsFolders ? "" : nil, keyword: text, sort: sort, filter: filter, catalog: catalog)
        Task { await list.reload() }
    }
}
