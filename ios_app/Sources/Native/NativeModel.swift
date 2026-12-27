import Observation
import SwiftUI

/// 原生页面里能去的地方
enum NativeRoute: Hashable {
    case folder(String)
    case video(String)
    case comic(String)
    case page(MinePage)
    case list(String, ContentKind)
    /// 预览库里的漫画 / 视频
    case preview(String, ContentKind)
    /// 作者 / 演员的作品
    case creator(String, ContentKind)
    /// 从首页进的预览库
    case previewLibrary
    /// 全网搜索
    case search
}

/// 「我的」里的页面
enum MinePage: Hashable {
    case history(ContentKind)
    case lists(ContentKind)
    case tags(ContentKind)
    case trash(ContentKind)
    case tasks
    case settings
    case organize(ContentKind)
    case storage
    case backup
    case imports(ContentKind)
}

/// 现在盖在网页上的是哪个原生首页
enum NativePage: Hashable {
    case home, video, comic, mine, preview, random, subscribe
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
    let comicCatalog: Catalog
    let comics: ComicLibraryState
    var comicPath: [NativeRoute] = []
    var minePath: [NativeRoute] = []
    var homePath: [NativeRoute] = []
    var previewPath: [NativeRoute] = []
    var randomPath: [NativeRoute] = []
    var subscribePath: [NativeRoute] = []
    /// 网页现在是漫画还是视频
    var mode = ""
    /// 网页当前在「我的」
    private(set) var onMinePage = false
    /// 网页当前在预览库、随机流、订阅
    private(set) var onTab: NativePage?
    /// 第一次显示过的原生首页
    private(set) var created: Set<NativePage> = []
    var comicsCreated: Bool { created.contains(.comic) }
    var mineCreated: Bool { created.contains(.mine) }
    let preview: PreviewLibraryState
    let home: HomeState
    let search: SearchState
    /// 要移入回收站的是视频还是漫画
    var trashContent = ContentKind.video
    let toast = NativeToast()
    /// 弹出的面板（筛选、清单、标签、预览图）
    var sheet: NativeSheet?
    @ObservationIgnored let missingWatch = MissingWatch()
    /// 等确认移入回收站的视频
    var pendingTrash: [String] = []
    /// 全屏看的预览图
    var gallery: Gallery?
    /// 标签、清单改过了，打开着的详情页要重新取
    var revision = 0
    /// 刚改过的收藏状态（列表里的数据还是旧的）
    private(set) var favorites: [String: Bool] = [:]

    @ObservationIgnored var emit: ((String, [String: Any]) -> Void)?
    /// 播放器偏好（存在网页的本地存储里），系统设置页打开时向网页要一次
    var playerPrefs: [String: Any]?
    /// 换连别的电脑
    @ObservationIgnored var switchServer: (() -> Void)?
    /// 连过的电脑（设置备用地址用）
    @ObservationIgnored var servers: ServerStore?
    @ObservationIgnored let player: PlayerModel
    func playerOpen() -> Bool { player.isOpen }
    @ObservationIgnored private var releaseWanted = false

    init(server: Server, player: PlayerModel) {
        self.player = player
        api = Api(server: server)
        catalog = Catalog(api: api)
        comicCatalog = Catalog(api: api, content: .comic)
        library = LibraryState(api: api, catalog: catalog)
        comics = ComicLibraryState(api: api, catalog: comicCatalog)
        preview = PreviewLibraryState(api: api)
        home = HomeState(api: api)
        search = SearchState(api: api)
        ImageStore.shared.api = api
        home.askPositions = { [weak self] keys in self?.emit?("native.progress", ["keys": keys]) }
    }

    /// 换到同一台电脑的另一个地址：还停在原来那一层（在放视频时网页是藏在底下的，不能露出来）
    func restore(_ old: NativeModel) {
        onLibraryPage = old.onLibraryPage
        onMinePage = old.onMinePage
        onTab = old.onTab
        hosting = old.hosting
        mode = old.mode
        libraryCreated = old.libraryCreated
        created = old.created
        prefs = old.prefs
        favorites = old.favorites
        overlayRoot = old.overlayRoot
        overlayPath = old.overlayPath
        libraryPath = old.libraryPath
        comicPath = old.comicPath
        minePath = old.minePath
        homePath = old.homePath
        previewPath = old.previewPath
        randomPath = old.randomPath
        subscribePath = old.subscribePath
        releaseWanted = old.releaseWanted
    }

    func libraryVisible(mode: String) -> Bool { onLibraryPage && mode == "video" }

    /// 盖在网页上的原生首页
    var shownPage: NativePage? {
        if onMinePage { return .mine }
        if let onTab { return onTab }
        guard onLibraryPage else { return nil }
        switch mode {
        case "video": return .video
        case "comic": return .comic
        default: return nil
        }
    }

    /// 这个原生首页现在停在第一层（底部导航要显示）
    var atRoot: Bool {
        switch shownPage {
        // 首页里的预览库和以前一样留着底部导航
        case .home: homePath.isEmpty || (homePath == [.previewLibrary] && !preview.selecting)
        case .video: libraryPath.isEmpty && !library.selecting
        case .comic: comicPath.isEmpty && !comics.selecting
        case .mine: minePath.isEmpty
        case .preview: previewPath.isEmpty && !preview.selecting
        case .random: randomPath.isEmpty
        case .subscribe: subscribePath.isEmpty
        case nil: false
        }
    }

    /// 某个原生首页的路径
    func path(_ page: NativePage) -> [NativeRoute] {
        switch page {
        case .home: homePath
        case .video: libraryPath
        case .comic: comicPath
        case .mine: minePath
        case .preview: previewPath
        case .random: randomPath
        case .subscribe: subscribePath
        }
    }

    func resetPath(_ page: NativePage) {
        switch page {
        case .home: homePath = []
        case .video: libraryPath = []
        case .comic: comicPath = []
        case .mine: minePath = []
        case .preview: previewPath = []
        case .random: randomPath = []
        case .subscribe: subscribePath = []
        }
    }

    private static let tabPaths: [String: NativePage] = ["/home": .home, "/preview": .preview, "/random-feed": .random, "/subscribe": .subscribe]

    /// 这个网页路径由原生页面接管
    static func handles(_ path: String) -> Bool { path == "/library" || path == "/mine" || tabPaths[path] != nil }

    /// 网页换了页面
    func routeChanged(path: String, native: Bool, web: Bool) {
        hosting = native
        if !native {
            onLibraryPage = path == "/library" && !web
            onMinePage = path == "/mine" && !web
            onTab = web ? nil : Self.tabPaths[path]
        }
        if onLibraryPage, !libraryCreated, mode == "video" { libraryCreated = true }
        if onLibraryPage, mode == "comic" { created.insert(.comic) }
        if onMinePage { created.insert(.mine) }
        if let onTab { created.insert(onTab) }
        if !native { releaseWanted = false }
    }

    func modeChanged(_ value: String) {
        guard value != mode, !value.isEmpty else { return }
        mode = value
        if onLibraryPage, value == "video" { libraryCreated = true }
        if onLibraryPage, value == "comic" { created.insert(.comic) }
    }

    /// 网页那边保存的本机设置（主题、悬浮按钮）
    private(set) var prefs = (theme: "system", floating: true)

    func prefsChanged(theme: String, floating: Bool) {
        if prefs.theme != theme || prefs.floating != floating { prefs = (theme, floating) }
    }

    func setPref(theme: String? = nil, floating: Bool? = nil) {
        var data: [String: Any] = [:]
        if let theme { data["appTheme"] = theme; prefs.theme = theme }
        if let floating { data["floatingSwitch"] = floating; prefs.floating = floating }
        emit?("prefs.set", data)
    }

    /// 还没做成原生的页面，交给网页
    func openWeb(_ path: String) {
        releaseWanted = false
        emit?("native.open", ["path": path])
    }

    func catalogFor(_ content: ContentKind) -> Catalog { content == .video ? catalog : comicCatalog }

    func endSelecting(_ content: ContentKind) {
        if content == .video { library.selecting = false } else { comics.selecting = false }
    }

    func confirmTrash(_ ids: [String], content: ContentKind) {
        trashContent = content
        pendingTrash = ids
    }

    func openComic(_ id: String) {
        overlayPath = []
        overlayRoot = .comic(id)
    }

    /// 漫画库按这个条件筛（详情页点作者、标签）
    func showComics(_ filter: ComicFilter) {
        comics.apply(filter: filter)
        comicPath = []
        if overlayRoot != nil || !onLibraryPage || mode != "comic" {
            overlayRoot = nil
            overlayPath = []
            minePath = []
            homePath = []
            if mode != "comic" { emit?("mode.set", ["mode": "comic"]) }
            emit?("native.open", ["path": "/library"])
        }
    }

    /// 去本地库第一层
    func showLibraryRoot(_ content: ContentKind) {
        resetPath(content == .video ? .video : .comic)
        emit?("navigate", ["path": "/library"])
    }

    /// 去本地库，按综合评分排（只这一次，不改记住的排序）
    func showTopRated(_ content: ContentKind) {
        if content == .video { library.showTopRated() } else { comics.showTopRated() }
        showLibraryRoot(content)
    }

    /// 去本地库搜这个词
    func searchLibrary(_ text: String, _ content: ContentKind) {
        if content == .video { library.keyword = text } else { comics.keyword = text }
        showLibraryRoot(content)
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
        if overlayRoot != nil || !onLibraryPage || mode != "video" {
            overlayRoot = nil
            overlayPath = []
            minePath = []
            homePath = []
            if mode != "video" { emit?("mode.set", ["mode": "video"]) }
            emit?("native.open", ["path": "/library"])
        }
    }

    func isFavorite(_ id: String, listIds: [String], content: ContentKind = .video) -> Bool {
        if let value = favorites[id] { return value }
        return listIds.contains(catalogFor(content).favoriteList?.id ?? "list_favorites_" + content.rawValue)
    }

    func toggleFavorite(_ id: String, listIds: [String], content: ContentKind = .video) async {
        do {
            let now = try await catalogFor(content).toggleFavorite(id)
            favorites[id] = now
            toast.show(now ? "已收藏" : "已取消收藏")
        } catch {
            toast.show(error.localizedDescription)
        }
    }

    /// 改漫画的阅读状态：已读后进度不再变，改回未读 / 在读才接着记
    func setReading(_ id: String, _ state: ReadingState, preview: Bool = false) async {
        do {
            _ = try await api.call(preview ? "/v1/recommendation/reading-status" : "/v1/comic/reading-status", method: "PUT",
                                   body: [(preview ? "recommendation_id" : "comic_id"): id, "status": state.rawValue])
            revision += 1
            toast.show("已改为\(state.label)")
        } catch {
            toast.show(error.localizedDescription)
        }
    }

    func trash(_ ids: [String], content: ContentKind = .video) async {
        do {
            try await catalogFor(content).trash(ids)
            let gone = Set(ids)
            if content == .video {
                library.list.remove(ids)
            } else {
                comics.list.remove(ids)
            }
            endSelecting(content)
            func shown(_ route: NativeRoute) -> Bool {
                switch route {
                case .video(let id), .comic(let id): return gone.contains(id)
                default: return false
                }
            }
            home.remove(ids, content: content)
            homePath.removeAll(where: shown)
            libraryPath.removeAll(where: shown)
            comicPath.removeAll(where: shown)
            minePath.removeAll(where: shown)
            randomPath.removeAll(where: shown)
            subscribePath.removeAll(where: shown)
            overlayPath.removeAll(where: shown)
            if let root = overlayRoot, shown(root) { closeOverlay() }
            revision += 1
            toast.show(ids.count > 1 ? "\(ids.count) 个\(content.noun)已移入回收站" : "已移入回收站")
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

    /// slot：从哪个详情页点的，先在那一页的窗口里放；不从详情页来的直接全屏
    func play(_ id: String, episode: Int = 0, preview: Bool = false, slot: String = "") {
        releaseWanted = false
        player.reserve(slot)
        emit?("native.play", ["id": id, "episode": episode, "preview": preview])
    }

    /// 打开预览库里的东西：在哪个原生首页就推到哪个页面里，不在原生首页就盖一层
    func openPreview(_ id: String, content: ContentKind) {
        push(.preview(id, content))
    }

    func openCreator(_ name: String, content: ContentKind) {
        push(.creator(name, content))
    }

    /// 删掉了的页面从各处退出来
    func pop(_ route: NativeRoute) {
        homePath.removeAll { $0 == route }
        libraryPath.removeAll { $0 == route }
        comicPath.removeAll { $0 == route }
        minePath.removeAll { $0 == route }
        previewPath.removeAll { $0 == route }
        randomPath.removeAll { $0 == route }
        subscribePath.removeAll { $0 == route }
        overlayPath.removeAll { $0 == route }
        if overlayRoot == route { closeOverlay() }
    }

    /// 随机流、订阅等页面点开的本地库内容
    func push(_ route: NativeRoute) {
        if overlayRoot != nil {
            overlayPath.append(route)
            return
        }
        switch shownPage {
        case .home: homePath.append(route)
        case .video: libraryPath.append(route)
        case .comic: comicPath.append(route)
        case .mine: minePath.append(route)
        case .preview: previewPath.append(route)
        case .random: randomPath.append(route)
        case .subscribe: subscribePath.append(route)
        case nil:
            overlayPath = []
            overlayRoot = route
        }
    }

    func openReader(_ id: String, page: Int, preview: Bool = false) {
        reader = ReaderModel(api: api, id: id, startPage: page, preview: preview) { [weak self] last in
            withAnimation(.easeOut(duration: 0.22)) { self?.reader = nil }
            self?.emit?("native.readerClosed", ["id": id, "page": last])
        }
    }

    /// 回到本地库首页或关掉详情：网页也退出放视频的那页。小窗还在放就等它关了再退。
    func release() {
        guard hosting, overlayRoot == nil, stackEmpty else { return }
        if playerOpen() {
            releaseWanted = true
        } else {
            emit?("native.release", [:])
        }
    }

    /// 放视频时停着的那个原生页面已经退回首页
    private var stackEmpty: Bool {
        guard let shownPage else { return true }
        return path(shownPage).isEmpty
    }

    /// 播放器关了几次：详情页、首页据此更新看到哪里
    private(set) var playerCloses = 0

    func playerClosed() {
        playerCloses += 1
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
    case lists([String], ContentKind = .video)
    case tags(TagTarget, ContentKind = .video)
    case comicFilter
    case comicEdit(String)
    case edit(String)
    case cover(String)
    case crop(String)
    case parts(String)
    case merge([String])
    case replace(String, ContentKind = .video)
    case importVideos
    /// auto：自动弹出来的
    case missing(ContentKind = .video, auto: Bool = false)

    var id: String {
        switch self {
        case .filter: "filter"
        case .edit(let id): "edit" + id
        case .cover(let id): "cover" + id
        case .crop(let id): "crop" + id
        case .parts(let id): "parts" + id
        case .merge(let ids): "merge" + ids.joined(separator: ",")
        case .replace(let id, let content): "replace" + content.rawValue + id
        case .importVideos: "import"
        case .missing(let content, _): "missing" + content.rawValue
        case .lists(let ids, let content): "lists" + content.rawValue + ids.joined(separator: ",")
        case .tags(.video(let id), let content): "tags" + content.rawValue + id
        case .tags(.batch(let ids), let content): "tags" + content.rawValue + ids.joined(separator: ",")
        case .comicFilter: "comicFilter"
        case .comicEdit(let id): "comicEdit" + id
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

    static let topRated = SortOption(field: "composite", order: "desc", label: "综合评分最高")

    static func options(for kind: VideoKind) -> [SortOption] {
        var list = [
            SortOption(field: "", order: "desc", label: "默认顺序"),
            SortOption(field: "create_time", order: "desc", label: "最近导入"),
            SortOption(field: "create_time", order: "asc", label: "最早导入"),
            SortOption(field: "name", order: "asc", label: "名称 A-Z"),
            SortOption(field: "name", order: "desc", label: "名称 Z-A"),
            .topRated,
            SortOption(field: "composite", order: "asc", label: "综合评分最低"),
            SortOption(field: "score", order: "desc", label: "我的评分最高"),
            SortOption(field: "score", order: "asc", label: "我的评分最低"),
            SortOption(field: "random", order: "desc", label: "随机排序"),
            SortOption(field: "custom", order: "asc", label: "自定义顺序"),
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
    let platform: String
    let badges: [String]
    let composite: CompositeScore?
    let maker: String
    let folder: String
    let added: String
    let source: URL?
    /// 列表接口挑好的磁力（LTX、高清、体积大的优先）
    let magnet: String
    let magnetSize: String

    init(_ item: JSON, api: Api) {
        id = item.str("id")
        platform = platformBadge(item)
        badges = item.strings("name_badges")
        composite = CompositeScore(item)
        maker = item.str("creator")
        added = Format.added(item.str("create_time"))
        source = sourcePage(item, video: true)
        magnet = item.obj("card_magnet").str("magnet")
        magnetSize = item.obj("card_magnet").str("size_text")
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
        self.folder = folder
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
        // 历史、清单接口没有 cover_url，用本地封面或网上的封面
        let full = [item.str("cover_url"), item.str("cover_path_local"), item.str("cover_path")].first { !$0.isEmpty } ?? ""
        cover = api.url(thumb.isEmpty ? full : thumb)
    }
}

/// 文件夹上次看到第几集（各设备共用），videoId 是接着放哪个；都看完了为空
struct LastWatched: Hashable {
    let text: String
    let title: String
    let videoId: String

    init?(_ item: JSON) {
        guard !item.str("text").isEmpty else { return nil }
        text = item.str("text")
        title = item.str("title")
        videoId = item.str("video_id")
    }
}

struct FolderItem: Identifiable, Hashable {
    let name: String
    let path: String
    let count: Int
    let size: Double
    let covers: [URL]
    var lastWatched: LastWatched?
    var id: String { path }

    init(_ item: JSON, api: Api) {
        name = item.str("name")
        path = item.str("path")
        count = item.int("count")
        size = item.num("size")
        covers = item.strings("covers").compactMap { api.url($0) }
        lastWatched = LastWatched(item.obj("last_watched"))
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
    /// 直接放在这个文件夹里的视频上次看到第几集
    private(set) var lastWatched: LastWatched?
    private(set) var total = 0
    private(set) var kindCounts: [String: Int] = [:]
    private(set) var loading = false
    private(set) var loaded = false
    private(set) var error = ""
    private(set) var page = 0
    private(set) var pages = 1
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
            let last = await fetchLastWatched()
            let data = try await fetch(1)
            guard mine == generation else { return }
            folders = found
            lastWatched = last
            apply(data, append: false)
            loaded = true
        } catch {
            guard mine == generation else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func fetchLastWatched() async -> LastWatched? {
        guard let folder, !folder.isEmpty, keyword.isEmpty else { return nil }
        return LastWatched((try? await api.object("/v1/video/folder-last-watched", [("folder", folder)])) ?? [:])
    }

    /// 放完回来：只更新「上次看到第几集」，列表不动
    func refreshLastWatched() async {
        guard loaded, !loading, let folder, keyword.isEmpty else { return }
        let mine = generation
        guard let list = try? await api.call("/v1/video/folders", [("parent", folder)]) as? [JSON] else { return }
        let last = await fetchLastWatched()
        guard mine == generation else { return }
        let fresh = Dictionary(list.map { ($0.str("path"), LastWatched($0.obj("last_watched"))) }, uniquingKeysWith: { $1 })
        for index in folders.indices { folders[index].lastWatched = fresh[folders[index].path] ?? nil }
        lastWatched = last
    }

    /// 分页模式：直接换到第几页
    func go(_ number: Int) async {
        guard !loading, number >= 1, number <= pages, number != page else { return }
        let mine = generation
        loading = true
        do {
            let data = try await fetch(number)
            guard mine == generation else { return }
            apply(data, append: false)
        } catch {
            guard mine == generation else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }

    func loadMore() async {
        guard !ListPaging.paged, !loading, hasMore else { return }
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
            ("paginate", "1"), ("summary", "1"), ("page", "\(number)"), ("page_size", "\(ListPaging.querySize)"), ("include_available_authors", "1")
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
        didSet { if remember { UserDefaults.standard.set(kind.rawValue, forKey: "native.kind") }; refresh() }
    }
    var sort: SortOption {
        didSet { if remember { UserDefaults.standard.set(sort.id, forKey: "native.sort") }; refresh() }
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

    /// 首页「评分最高 › 全部」：临时按综合评分看全部视频
    func showTopRated() {
        keyword = ""
        filter = VideoFilter()
        remember = false
        if kind != .all { kind = .all }
        sort = .topRated
        remember = true
    }

    @ObservationIgnored private var remember = true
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
