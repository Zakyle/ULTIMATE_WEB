import ImageIO
import SwiftUI
import UIKit

/// 原生漫画阅读器：左右翻页（可从右往左）或上下滚动，双指 / 双击放大，前后几页提前解码好。
/// 打不开的（加密压缩包等）交给网页的阅读器。
struct ReaderSettings: Equatable {
    enum Mode: String, CaseIterable, Identifiable {
        case paged, scroll
        var id: String { rawValue }
        var label: String { self == .paged ? "左右翻页" : "上下滚动" }
    }

    enum Background: String, CaseIterable, Identifiable {
        case black, gray, white, sepia
        var id: String { rawValue }
        var label: String {
            switch self {
            case .black: "黑"
            case .gray: "灰"
            case .white: "白"
            case .sepia: "护眼"
            }
        }
        var color: Color {
            switch self {
            case .black: .black
            case .gray: Color(white: 0.2)
            case .white: .white
            case .sepia: Color(red: 0.96, green: 0.92, blue: 0.82)
            }
        }
    }

    /// 点屏幕哪里翻页，其余地方呼出菜单（规则和网页的 readerPrefs.js 一样）
    enum TapZone: String, CaseIterable, Identifiable {
        case sides, lshape, kindle, edge, off
        var id: String { rawValue }
        var label: String {
            switch self {
            case .sides: "左右两侧"
            case .lshape: "L 形"
            case .kindle: "Kindle"
            case .edge: "窄边"
            case .off: "关闭"
            }
        }
        var hint: String {
            switch self {
            case .sides: "点左右两侧翻页，点中间出菜单。"
            case .lshape: "点上方、左侧回上一页，点下方、右侧到下一页，点中间出菜单。"
            case .kindle: "点顶上出菜单，左边三成回上一页，其余都是下一页。"
            case .edge: "只有左右最边上一条翻页，不容易误触。"
            case .off: "点哪里都只出菜单，靠滑动翻页。"
            }
        }
    }

    var mode = Mode.paged
    var rightToLeft = false
    var tapZone = TapZone.sides
    /// 左右翻页、屏幕横着时一屏放两页；封面（第 1 页）单独一屏
    var doublePage = false
    var doublePageCover = true
    /// 竖着拿也一屏两页（iPad 竖屏看两页）
    var doubleAlways = false
    /// 每本漫画单独记住左右 / 上下，开着时在阅读器里换只影响这一本
    var rememberMode = false
    var background = Background.black
    var keepAwake = true
    var showPageNumber = true
    /// 点屏幕翻页的左右位置互换
    var tapInvert = false
    /// 上下模式：页与页之间的空隙、左右留白（占屏宽的比例）
    var pageGap = 0.0
    var sidePadding = 0.0
    /// 色彩
    var brightness = 1.0
    var contrast = 1.0
    var warm = 0.0
    var grayscale = false
    var invert = false
    /// 自动阅读：左右模式每几秒翻一页，上下模式每秒滚多少点
    var autoInterval = 6.0
    var autoSpeed = 80.0

    var colorChanged: Bool { brightness != 1 || contrast != 1 || warm != 0 || grayscale || invert }

    static func load() -> ReaderSettings {
        let d = UserDefaults.standard
        var value = ReaderSettings()
        value.mode = Mode(rawValue: d.string(forKey: "reader.mode") ?? "") ?? .paged
        value.rightToLeft = d.bool(forKey: "reader.rtl")
        value.background = Background(rawValue: d.string(forKey: "reader.background") ?? "") ?? .black
        value.keepAwake = d.object(forKey: "reader.keepAwake") as? Bool ?? true
        value.showPageNumber = d.object(forKey: "reader.pageNumber") as? Bool ?? true
        value.tapInvert = d.bool(forKey: "reader.tapInvert")
        value.tapZone = TapZone(rawValue: d.string(forKey: "reader.tapZone") ?? "") ?? .sides
        value.doublePage = d.bool(forKey: "reader.doublePage")
        value.doublePageCover = d.object(forKey: "reader.doublePageCover") as? Bool ?? true
        value.doubleAlways = d.bool(forKey: "reader.doubleAlways")
        value.rememberMode = d.bool(forKey: "reader.rememberMode")
        value.pageGap = d.double(forKey: "reader.pageGap")
        value.sidePadding = d.double(forKey: "reader.sidePadding")
        value.brightness = d.object(forKey: "reader.brightness") as? Double ?? 1
        value.contrast = d.object(forKey: "reader.contrast") as? Double ?? 1
        value.warm = d.double(forKey: "reader.warm")
        value.grayscale = d.bool(forKey: "reader.grayscale")
        value.invert = d.bool(forKey: "reader.invert")
        value.autoInterval = d.object(forKey: "reader.autoInterval") as? Double ?? 6
        value.autoSpeed = d.object(forKey: "reader.autoSpeed") as? Double ?? 80
        return value
    }

    /// mode 为假时不动默认的翻页方式（只给这一本换的时候）
    func save(mode saveMode: Bool = true) {
        let d = UserDefaults.standard
        if saveMode { d.set(mode.rawValue, forKey: "reader.mode") }
        d.set(tapZone.rawValue, forKey: "reader.tapZone")
        d.set(doublePage, forKey: "reader.doublePage")
        d.set(doublePageCover, forKey: "reader.doublePageCover")
        d.set(doubleAlways, forKey: "reader.doubleAlways")
        d.set(rememberMode, forKey: "reader.rememberMode")
        d.set(rightToLeft, forKey: "reader.rtl")
        d.set(background.rawValue, forKey: "reader.background")
        d.set(keepAwake, forKey: "reader.keepAwake")
        d.set(showPageNumber, forKey: "reader.pageNumber")
        d.set(tapInvert, forKey: "reader.tapInvert")
        d.set(pageGap, forKey: "reader.pageGap")
        d.set(sidePadding, forKey: "reader.sidePadding")
        d.set(brightness, forKey: "reader.brightness")
        d.set(contrast, forKey: "reader.contrast")
        d.set(warm, forKey: "reader.warm")
        d.set(grayscale, forKey: "reader.grayscale")
        d.set(invert, forKey: "reader.invert")
        d.set(autoInterval, forKey: "reader.autoInterval")
        d.set(autoSpeed, forKey: "reader.autoSpeed")
    }

    // 每本单独记的翻页方式：[漫画 id, 方式]，最近的在后面，只留 500 本

    private static let modesKey = "reader.modes"

    static func savedMode(_ id: String) -> Mode? {
        let list = UserDefaults.standard.array(forKey: modesKey) as? [[String]] ?? []
        return list.last { $0.first == id }.flatMap { Mode(rawValue: $0.last ?? "") }
    }

    static func remember(_ mode: Mode, for id: String) {
        var list = UserDefaults.standard.array(forKey: modesKey) as? [[String]] ?? []
        list.removeAll { $0.first == id }
        list.append([id, mode.rawValue])
        UserDefaults.standard.set(Array(list.suffix(500)), forKey: modesKey)
    }

    static func forgetModes() { UserDefaults.standard.removeObject(forKey: modesKey) }

    /// 点的位置（0～1）：1 下一页，-1 上一页，0 呼出菜单。从右往左看时左右互换。
    func turn(at point: CGPoint) -> Int {
        let rtl = mode == .paged && rightToLeft
        func sides(_ width: CGFloat) -> Int {
            let left = point.x < width, right = point.x > 1 - width
            guard left || right else { return 0 }
            return left != rtl ? -1 : 1
        }
        let action = switch tapZone {
        case .sides: sides(0.3)
        case .edge: sides(0.15)
        case .lshape: point.y < 0.25 ? -1 : point.y > 0.75 ? 1 : sides(0.3)
        case .kindle: point.y < 0.2 ? 0 : (rtl ? point.x > 0.7 : point.x < 0.3) ? -1 : 1
        case .off: 0
        }
        return tapInvert ? -action : action
    }
}

@MainActor
@Observable
final class ReaderModel {
    struct Chapter: Identifiable, Hashable {
        let title: String
        let start: Int
        var id: Int { start }
    }

    let api: Api
    let id: String
    let startPage: Int
    private(set) var title = ""
    private(set) var pages: [URL] = []
    /// 动图页的原图地址（页码从 1 开始）；pages 里放的是第一帧静态图
    private(set) var animated: [Int: URL] = [:]
    /// 每页的高 / 宽，0 表示不知道
    private(set) var ratios: [CGFloat] = []
    private(set) var chapters: [Chapter] = []
    private(set) var loading = true
    /// 打不开时的原因
    private(set) var failure = ""
    /// 加密压缩包要密码
    var password: PasswordRequest?
    /// 当前页，从 1 开始；双页时是这一屏的后一页
    private(set) var page = 1
    /// 双页时每一屏放哪几页；单页时是空的
    private(set) var spreads: [[Int]] = []
    @ObservationIgnored private var spreadOf: [Int] = []
    /// 阅读区域的大小，横着才排双页
    @ObservationIgnored private var viewport = CGSize.zero
    /// 左右模式的滚动位置，改它就会跳页
    var position: Int?
    /// 上下模式的滚动位置
    var strip = ScrollPosition(idType: Int.self)
    var menu = false {
        didSet { if menu { stopAuto() } }
    }
    var panel: ReaderPanel?
    private(set) var autoReading = false
    var settings: ReaderSettings {
        didSet {
            let switched = settings.mode != oldValue.mode
            settings.save(mode: switched && !settings.rememberMode)
            if switched, settings.rememberMode { ReaderSettings.remember(settings.mode, for: id) }
            UIApplication.shared.isIdleTimerDisabled = settings.keepAwake
            if switched { modeChanged() }
            if switched || settings.doublePage != oldValue.doublePage || settings.doublePageCover != oldValue.doublePageCover
            || settings.doubleAlways != oldValue.doubleAlways { layoutSpreads() }
        }
    }

    private let onClose: (Int) -> Void
    private let openedAt = Date()
    /// 解码到多大：屏幕长边的像素，放大时也够清楚
    let pixels: Int
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var autoTask: Task<Void, Never>?
    @ObservationIgnored private var savedPage = 0
    @ObservationIgnored private var closed = false
    /// 上下模式现在滚到哪、一屏多高
    @ObservationIgnored var stripOffset: CGFloat = 0
    @ObservationIgnored var stripViewport: CGFloat = 800
    @ObservationIgnored var stripContent: CGFloat = 0
    /// 预览库的漫画：页面先下载到电脑上的缓存，边下边看
    let preview: Bool
    /// 预览库还在下载的提示
    private(set) var note = ""
    @ObservationIgnored private var rawDims: [Any] = []
    /// 读完确认：停在最后一会儿就问，翻回去自己收起；答了「还没有」这次不再问
    private(set) var askDone = false
    private(set) var doneBusy = false
    private(set) var doneFailed = false
    /// 电脑上记的阅读状态；空的（没取到）不问
    @ObservationIgnored private var readingStatus = ""
    @ObservationIgnored private var doneDismissed = false
    @ObservationIgnored private var doneTicks = 0
    /// 预览库的漫画一共几页，没下完时最后一页不是真的最后一页
    @ObservationIgnored private var declaredTotal = 0
    /// 有书签的页，存在电脑上，各设备共用
    private(set) var bookmarks: Set<Int> = []
    var bookmarkFailed = false
    @ObservationIgnored private var bookmarkBusy = false
    /// 改之前、改之后各加一：和保存同时进行的查询，结果可能是旧的，不用
    @ObservationIgnored private var bookmarkRound = 0

    init(api: Api, id: String, startPage: Int, preview: Bool = false, onClose: @escaping (Int) -> Void) {
        self.api = api
        self.id = id
        self.startPage = startPage
        self.preview = preview
        self.onClose = onClose
        var loaded = ReaderSettings.load()
        if loaded.rememberMode, let mode = ReaderSettings.savedMode(id) { loaded.mode = mode }
        settings = loaded
        let bounds = UIScreen.main.bounds
        viewport = bounds.size
        pixels = min(3200, Int(max(bounds.width, bounds.height) * UIScreen.main.scale))
    }

    var count: Int { pages.count }

    func load() async {
        loading = true
        failure = ""
        if preview {
            await loadPreview()
            return
        }
        let payload: Any
        do {
            payload = try await api.call("/v1/comic/images", [("comic_id", id)], timeout: 120)
        } catch {
            failure = error.localizedDescription
            loading = false
            return
        }
        var images = payload as? [String] ?? []
        if let object = payload as? JSON {
            images = object.strings("images")
            let challenge = object.obj("password_required")
            if !challenge.isEmpty {
                password = PasswordRequest(label: challenge.str("archive_label"), fingerprint: challenge.str("archive_fingerprint"))
                return
            }
        }
        guard !images.isEmpty else {
            failure = "这本漫画没有可以显示的页面"
            loading = false
            return
        }
        let detail = (try? await api.object("/v1/comic/detail", [("comic_id", id)])) ?? [:]
        api.recordVisit(id, .comic)
        let dims = (try? await api.object("/v1/comic/page_dims", [("comic_id", id)]))?["dims"] as? [Any] ?? []
        title = detail.str("title")
        readingStatus = detail.str("reading_status")
        chapters = detail.list("chapters")
            .map { Chapter(title: $0.str("title"), start: $0.int("start_page")) }
            .filter { $0.start > 0 }
        // 和网页一样按页码拼地址，v（区分图片）和 anim（这页是动图）照抄列表里的
        animated = [:]
        pages = images.indices.compactMap { index in
            let given = URLComponents(string: images[index])?.queryItems ?? []
            var parts = URLComponents(string: api.server.origin + "/api/v1/comic/image")
            var query = [URLQueryItem(name: "comic_id", value: id), URLQueryItem(name: "page_num", value: String(index + 1))]
            if let version = given.first(where: { $0.name == "v" }) { query.append(version) }
            parts?.queryItems = query
            guard let still = parts?.url else { return nil }
            if let anim = given.first(where: { $0.name == "anim" }) {
                parts?.queryItems = query + [anim]
                animated[index + 1] = parts?.url
            }
            return still
        }
        ratios = pages.indices.map { index in
            guard index < dims.count, let pair = dims[index] as? [NSNumber], pair.count == 2, pair[0].doubleValue > 0 else { return 0 }
            return CGFloat(pair[1].doubleValue / pair[0].doubleValue)
        }
        let first = min(max(1, startPage > 0 ? startPage : detail.int("current_page")), max(1, pages.count))
        page = first
        layoutSpreads()
        savedPage = page
        strip.scrollTo(id: first, anchor: .top)
        loading = false
        preload()
    }

    // ---------- 预览库

    private func cachedPages() async -> [Int] {
        let status = try? await api.object("/v1/recommendation/cache/status", [("recommendation_id", id)])
        let pages = (status?["cached_pages"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }.filter { $0 > 0 }
        return Array(Set(pages)).sorted()
    }

    private func applyPreview(_ numbers: [Int]) {
        guard numbers.count != pages.count || pages.isEmpty else { return }
        pages = numbers.compactMap { number in
            var parts = URLComponents(string: api.server.origin + "/api/v1/recommendation/cache/image")
            parts?.queryItems = [URLQueryItem(name: "recommendation_id", value: id), URLQueryItem(name: "page_num", value: String(number))]
            return parts?.url
        }
        ratios = numbers.map { number in
            guard number - 1 < rawDims.count, let pair = rawDims[number - 1] as? [NSNumber], pair.count == 2, pair[0].doubleValue > 0 else { return 0 }
            return CGFloat(pair[1].doubleValue / pair[0].doubleValue)
        }
        if !loading { layoutSpreads() }
    }

    private func loadPreview() async {
        let detail = (try? await api.object("/v1/recommendation/detail", [("recommendation_id", id)])) ?? [:]
        title = detail.str("title")
        let declared = detail.int("total_page")
        declaredTotal = declared
        readingStatus = detail.str("reading_status")
        var cached = await cachedPages()
        if cached.isEmpty || cached.count < declared {
            // 没缓存完：让电脑接着下，这边每隔一会儿看看又下好了几页
            note = "正在下载到电脑缓存…"
            Task { [weak self] in
                guard let self else { return }
                var failed = false
                do {
                    _ = try await self.api.call("/v1/recommendation/cache/download", method: "POST", body: ["recommendation_id": self.id], timeout: 1800)
                } catch {
                    failed = true
                }
                let done = await self.cachedPages()
                if !self.loading { self.applyPreview(done) }
                self.note = failed && !done.isEmpty ? "下载失败，只显示已缓存的页面" : ""
                if failed, done.isEmpty, self.loading {
                    self.failure = "下载失败，稍后再试"
                    self.loading = false
                }
            }
            let started = Date.now
            while cached.isEmpty, !note.isEmpty, failure.isEmpty, !closed, Date.now.timeIntervalSince(started) < 60 {
                try? await Task.sleep(for: .milliseconds(400))
                cached = await cachedPages()
            }
            Task { [weak self] in
                while true {
                    guard let self, !self.note.isEmpty, !self.closed else { return }
                    try? await Task.sleep(for: .milliseconds(900))
                    let latest = await self.cachedPages()
                    self.note = declared > 0 ? "正在下载到电脑缓存… \(latest.count)/\(declared)" : "正在下载到电脑缓存… \(latest.count) 页"
                    self.applyPreview(latest)
                }
            }
        }
        guard failure.isEmpty else { return }
        guard !cached.isEmpty else {
            failure = "还没有缓存好的页面，稍后再试"
            loading = false
            return
        }
        rawDims = (try? await api.object("/v1/recommendation/cache/page_dims", [("recommendation_id", id)]))?["dims"] as? [Any] ?? []
        applyPreview(cached)
        let first = min(max(1, startPage > 0 ? startPage : detail.int("current_page")), max(1, pages.count))
        page = first
        layoutSpreads()
        savedPage = page
        strip.scrollTo(id: first, anchor: .top)
        loading = false
        preload()
    }

    // ---------- 书签

    /// 能显示的书签，按页码排；换过文件、页数变少时，超出的不显示
    var shownBookmarks: [Int] { bookmarks.filter { $0 <= count }.sorted() }

    /// 现在这一屏有书签的几页（双页时可能两页都有）
    var markedHere: [Int] { (spreads.isEmpty ? [page] : spread(page)).filter { bookmarks.contains($0) } }

    func loadBookmarks() async {
        let round = bookmarkRound
        // 旧版电脑端没有这个接口
        guard let data = try? await api.object("/v1/comic/bookmarks", [("comic_id", id)]), round == bookmarkRound else { return }
        bookmarks = Set(data.list("items").map { $0.int("page") }.filter { $0 > 0 })
    }

    /// 不给页码：这一屏有书签就去掉，没有就给当前页加上
    func toggleBookmark(_ number: Int? = nil) async {
        guard !bookmarkBusy, count > 0 else { return }
        bookmarkBusy = true
        bookmarkRound += 1
        bookmarkFailed = false
        defer {
            bookmarkBusy = false
            bookmarkRound += 1
        }
        let marked = number.map { [$0] } ?? markedHere
        let on = marked.isEmpty || !bookmarks.contains(marked[0])
        for target in marked.isEmpty ? [page] : marked {
            do {
                let data = try await api.call("/v1/comic/bookmarks", method: "PUT", body: ["comic_id": id, "page": target, "on": on])
                bookmarks = Set((data as? JSON ?? [:]).list("items").map { $0.int("page") }.filter { $0 > 0 })
            } catch {
                bookmarkFailed = true
                return
            }
        }
    }

    // ---------- 双页

    func resized(_ size: CGSize) {
        guard size.width > 0, size.height > 0, size != viewport else { return }
        viewport = size
        layoutSpreads()
    }

    /// 横向的跨页图单独一屏
    private func wide(_ number: Int) -> Bool {
        let value = number - 1 < ratios.count ? ratios[number - 1] : 0
        return value > 0 && value < 1 / 1.1
    }

    /// 现在是不是一屏两页（横屏，或者设了竖屏也双页）
    var twoPages: Bool {
        settings.doublePage && settings.mode == .paged && (settings.doubleAlways || viewport.width > viewport.height * 1.1)
    }

    /// 阅读器上的单页 / 双页按钮：竖着拿时打开双页，竖屏也并排，不然看不出变化
    func toggleTwoPages() {
        if twoPages {
            settings.doublePage = false
        } else {
            if viewport.width <= viewport.height * 1.1 { settings.doubleAlways = true }
            settings.doublePage = true
        }
    }

    /// 重新排每一屏放哪几页，停在原来那一页
    private func layoutSpreads() {
        var list: [[Int]] = []
        if twoPages, count > 1 {
            var number = 1
            if settings.doublePageCover {
                list.append([1])
                number = 2
            }
            while number <= count {
                if number == count || wide(number) || wide(number + 1) {
                    list.append([number])
                    number += 1
                } else {
                    list.append([number, number + 1])
                    number += 2
                }
            }
        }
        spreadOf = list.indices.flatMap { index in list[index].map { _ in index } }
        if spreads != list { spreads = list }
        if settings.mode == .paged { page = last(page) }
        position = first(page)
    }

    /// 这一页所在的那一屏
    func spread(_ number: Int) -> [Int] {
        guard number >= 1, number <= spreadOf.count else { return [number] }
        return spreads[spreadOf[number - 1]]
    }

    private func first(_ number: Int) -> Int { spread(number).first ?? number }
    private func last(_ number: Int) -> Int { spread(number).last ?? number }

    /// 页码文字：双页时是「4-5」
    var pageLabel: String { spread(page).map(String.init).joined(separator: "-") }

    func ratio(_ number: Int) -> CGFloat {
        let value = number - 1 < ratios.count && number >= 1 ? ratios[number - 1] : 0
        return value > 0 ? value : 1.42
    }

    func image(_ number: Int) async -> UIImage? {
        guard number >= 1, number <= pages.count else { return nil }
        return await ImageStore.shared.image(pages[number - 1], size: pixels)
    }

    /// 页面缩略图：电脑上的页面图要小图
    func thumbnail(_ number: Int) -> URL? {
        guard number >= 1, number <= pages.count else { return nil }
        return pageThumbnail(pages[number - 1])
    }

    /// 滚动停在了哪一页
    func scrolled(to number: Int?) {
        guard let number, number >= 1, number <= count, last(number) != page else { return }
        page = last(number)
        preload()
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// 开着没关，期间在别的设备上读到了后面：回来时跟过去。只往后跟，免得刚才没存上时又退回去
    func followOthers() async {
        guard !loading, count > 0, !closed, page == savedPage else { return }
        let from = page
        let detail = try? await (preview ? api.object("/v1/recommendation/detail", [("recommendation_id", id)])
                                         : api.object("/v1/comic/detail", [("comic_id", id)]))
        guard let detail, detail.str("reading_status") != ReadingState.read.rawValue else { return }
        let target = min(detail.int("current_page"), count)
        guard !closed, page == from, page == savedPage, target > page else { return }
        jump(target)
        // 本来就是电脑上存的，不用再存一遍
        saveTask?.cancel()
        savedPage = page
    }

    func jump(_ number: Int, animated: Bool = false) {
        let target = min(max(1, number), count)
        if settings.mode == .paged {
            if animated {
                withAnimation(.snappy(duration: 0.28)) { position = first(target) }
            } else {
                position = first(target)
            }
        } else if animated {
            withAnimation(.snappy(duration: 0.3)) { strip.scrollTo(id: target, anchor: .top) }
        } else {
            strip.scrollTo(id: target, anchor: .top)
        }
        scrolled(to: target)
    }

    /// 上下模式往下 / 往上翻一屏
    private func scrollScreen(_ direction: CGFloat) {
        let limit = max(0, stripContent - stripViewport)
        if direction > 0, stripOffset >= limit - 4 { showDone() }
        let target = min(max(0, stripOffset + direction * stripViewport * 0.85), limit)
        withAnimation(.snappy(duration: 0.3)) { strip.scrollTo(y: target) }
    }

    /// 点了屏幕：位置是 0～1 的比例。翻页区域里翻页，其余地方呼出菜单。
    func tap(_ point: CGPoint) {
        if menu {
            menu = false
            return
        }
        if autoReading {
            stopAuto()
            return
        }
        let turn = settings.turn(at: point)
        if turn == 0 {
            menu = true
        } else if settings.mode == .scroll {
            scrollScreen(CGFloat(turn))
        } else {
            let target = turn > 0 ? page + 1 : first(page) - 1
            if target >= 1, target <= count { jump(target, animated: true) } else if turn > 0 { showDone() }
        }
    }

    // 读完确认

    private var canAskDone: Bool {
        guard !loading, count > 0, !readingStatus.isEmpty, readingStatus != ReadingState.read.rawValue, !doneDismissed, !closed else { return false }
        if preview, !note.isEmpty || count < declaredTotal { return false }
        if settings.mode == .paged { return page >= count }
        return stripContent > 0 && stripOffset >= stripContent - stripViewport - 4
    }

    private func showDone() {
        if canAskDone { askDone = true }
    }

    /// 每半秒看一次：在最后停够 1.5 秒才问
    func watchDone() async {
        while !Task.isCancelled, !closed {
            try? await Task.sleep(for: .milliseconds(500))
            if doneBusy { continue }
            if canAskDone {
                doneTicks += 1
                if doneTicks >= 3, !askDone { askDone = true }
            } else {
                doneTicks = 0
                if askDone { askDone = false }
            }
        }
    }

    func dismissDone() {
        doneDismissed = true
        askDone = false
    }

    func confirmDone() async {
        guard !doneBusy else { return }
        doneBusy = true
        doneFailed = false
        do {
            _ = try await api.call(preview ? "/v1/recommendation/reading-status" : "/v1/comic/reading-status", method: "PUT",
                                   body: [(preview ? "recommendation_id" : "comic_id"): id, "status": ReadingState.read.rawValue])
            readingStatus = ReadingState.read.rawValue
            askDone = false
        } catch {
            doneFailed = true
        }
        doneBusy = false
    }

    private func modeChanged() {
        let current = page
        position = current
        strip.scrollTo(id: current, anchor: .top)
        stopAuto()
    }

    // 自动阅读

    func startAuto() {
        stopAuto()
        menu = false
        autoReading = true
        autoTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                if settings.mode == .paged {
                    try? await Task.sleep(for: .seconds(settings.autoInterval))
                    guard !Task.isCancelled else { return }
                    if page >= count { break }
                    jump(page + 1, animated: true)
                } else {
                    // 每秒一段匀速动画，接起来就是一直往下滚
                    let limit = max(0, stripContent - stripViewport)
                    if stripOffset >= limit - 1 { break }
                    let target = min(stripOffset + settings.autoSpeed, limit)
                    withAnimation(.linear(duration: 1)) { strip.scrollTo(y: target) }
                    try? await Task.sleep(for: .seconds(1))
                    stripOffset = target
                }
            }
            self?.autoReading = false
        }
    }

    func stopAuto() {
        autoTask?.cancel()
        autoTask = nil
        if autoReading { autoReading = false }
    }

    private func preload() {
        for number in (page - 2)...(page + 4) where number >= 1 && number <= count && number != page {
            ImageStore.shared.prefetch(pages[number - 1], size: pixels)
        }
        // 后面一两页是动图：提前下电脑已经转好的 WebP
        for number in (page + 1)...(page + 2) where number <= count {
            if let url = animated[number] { AnimatedPlayer.prefetch(url, api: api) }
        }
    }

    private func save() {
        guard page != savedPage, count > 0 else { return }
        savedPage = page
        if preview {
            api.send("/v1/recommendation/progress", method: "PUT", body: ["recommendation_id": id, "current_page": page])
        } else {
            api.send("/v1/comic/progress", method: "PUT", body: ["comic_id": id, "current_page": page])
        }
    }

    func close() {
        guard !closed else { return }
        closed = true
        stopAuto()
        saveTask?.cancel()
        save()
        let seconds = Int(Date.now.timeIntervalSince(openedAt))
        if seconds >= 3, !preview { api.send("/v1/comic/activity", body: ["comic_id": id, "read_seconds": seconds]) }
        UIApplication.shared.isIdleTimerDisabled = false
        AnimatedPlayer.clearFiles()
        onClose(page)
    }

    /// 输了压缩包密码，再取一次
    func unlock(_ text: String, _ request: PasswordRequest) async {
        do {
            _ = try await api.call("/v1/comic/softref/password", method: "POST",
                                   body: ["comic_id": id, "archive_fingerprint": request.fingerprint, "password": text])
            await load()
        } catch {
            failure = error.localizedDescription
            loading = false
        }
    }
}

struct PasswordRequest: Equatable {
    let label: String
    let fingerprint: String
}

enum ReaderPanel: String, Identifiable {
    case settings, pages, chapters
    var id: String { rawValue }
}

struct ReaderScreen: View {
    @Bindable var model: ReaderModel
    @State private var sliderValue = 1.0
    @State private var sliding = false
    @State private var passwordText = ""
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ZStack {
            model.settings.background.color.ignoresSafeArea()
            if !model.failure.isEmpty {
                ContentUnavailableView {
                    Label("打不开这本漫画", systemImage: "book.closed")
                } description: {
                    Text(model.failure)
                } actions: {
                    Button("重试") { Task { await model.load() } }.buttonStyle(.glass)
                    Button("返回") { model.close() }
                }
                .environment(\.colorScheme, .dark)
            } else if model.loading {
                ProgressView().tint(.gray)
            } else if model.settings.mode == .paged {
                PagedReader(model: model)
            } else {
                ScrollReader(model: model)
            }
            if model.settings.warm > 0 {
                // 暖色：盖一层橙色，用相乘混合，暗处不发灰
                Color(red: 1, green: 0.6, blue: 0.2)
                    .opacity(model.settings.warm * 0.35)
                    .blendMode(.multiply)
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
            }
            if model.menu, !model.loading {
                chrome.transition(.opacity)
            } else if !model.loading, model.count > 0 {
                VStack {
                    Spacer()
                    if model.settings.showPageNumber || model.autoReading {
                        Text("\(model.pageLabel) / \(model.count)" + (model.autoReading ? " · 自动" : ""))
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(.black.opacity(0.45), in: .capsule)
                            .padding(.bottom, 6)
                    }
                }
                .allowsHitTesting(false)
            }
            if model.askDone {
                VStack {
                    Spacer()
                    doneCard.padding(.bottom, model.menu ? 150 : 36)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: model.menu)
        .animation(.snappy(duration: 0.25), value: model.askDone)
        .statusBarHidden(!model.menu)
        .persistentSystemOverlays(model.menu ? .automatic : .hidden)
        .task { await model.load() }
        .task { await model.watchDone() }
        .task { await model.loadBookmarks() }
        .alert("书签没有保存成功", isPresented: $model.bookmarkFailed) {} message: { Text("请再试一次") }
        .onChange(of: phase) { _, phase in
            if phase == .active {
                Task { await model.followOthers() }
                Task { await model.loadBookmarks() }
            }
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = model.settings.keepAwake }
        .onDisappear { model.stopAuto() }
        .onChange(of: model.position) { _, value in
            if model.settings.mode == .paged { model.scrolled(to: value) }
        }
        .alert("压缩包有密码", isPresented: Binding(get: { model.password != nil }, set: { if !$0, model.password != nil { model.close() } }),
               presenting: model.password) { request in
            SecureField("密码", text: $passwordText)
            Button("取消", role: .cancel) {
                passwordText = ""
                model.password = nil
                model.close()
            }
            Button("打开") {
                let text = passwordText
                passwordText = ""
                model.password = nil
                Task { await model.unlock(text, request) }
            }
        } message: { request in
            Text(request.label.isEmpty ? "这本漫画的压缩包加密了，请输入密码。" : "请输入压缩包「\(request.label)」的密码。")
        }
        .sheet(item: $model.panel) { panel in
            switch panel {
            case .settings: ReaderSettingsSheet(model: model)
            case .pages: PageGridSheet(model: model)
            case .chapters: ChapterListSheet(model: model)
            }
        }
    }

    /// 读完确认，不挡翻页
    private var doneCard: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("这本读完了吗？").font(.subheadline.weight(.semibold))
                Text(model.doneFailed ? "没有保存成功，请再试一次" : "标为已读后，进度不再变化")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
            }
            Spacer(minLength: 4)
            Button("还没有") { model.dismissDone() }
                .buttonStyle(.glass)
            Button("读完了") { Task { await model.confirmDone() } }
                .buttonStyle(.glassProminent)
        }
        .font(.subheadline.weight(.medium))
        .disabled(model.doneBusy)
        .padding(.leading, 18)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: 440)
        .glassEffect(.regular, in: .rect(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 12)
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
    }

    private var chrome: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Button { model.close() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44)
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("返回")
                Text(model.title)
                    .font(.headline)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .shadow(color: .black.opacity(0.5), radius: 4)
                if model.settings.mode == .paged {
                    Button { withAnimation(.snappy) { model.toggleTwoPages() } } label: {
                        Image(systemName: model.twoPages ? "book.pages" : "rectangle.portrait")
                            .font(.system(size: 17, weight: .medium))
                            .frame(width: 44, height: 44)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel(model.twoPages ? "现在双页，换成单页" : "现在单页，换成双页")
                }
                if model.count > 0 {
                    let marked = !model.markedHere.isEmpty
                    Button { Task { await model.toggleBookmark() } } label: {
                        Image(systemName: marked ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 17, weight: .medium))
                            .foregroundStyle(marked ? Color.yellow : Color.white)
                            .frame(width: 44, height: 44)
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .sensoryFeedback(.selection, trigger: model.bookmarks)
                    .accessibilityLabel(marked ? "去掉这一页的书签" : "给这一页加书签")
                }
                Button { model.panel = .settings } label: {
                    Image(systemName: "textformat.size").font(.system(size: 17, weight: .medium)).frame(width: 44, height: 44)
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("阅读设置")
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            if !model.note.isEmpty {
                Text(model.note)
                    .font(.caption)
                    .monospacedDigit()
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.top, 8)
            }
            Spacer()
            VStack(spacing: 12) {
                HStack(spacing: 18) {
                    Text("\(sliding ? String(Int(sliderValue)) : model.pageLabel) / \(model.count)")
                        .font(.subheadline.weight(.semibold))
                        .monospacedDigit()
                    Spacer()
                    if model.chapters.count > 1 {
                        Button { model.panel = .chapters } label: {
                            Image(systemName: "list.bullet").font(.system(size: 17))
                        }
                        .accessibilityLabel("目录")
                    }
                    Button { model.panel = .pages } label: {
                        Image(systemName: "square.grid.3x3").font(.system(size: 17))
                    }
                    .accessibilityLabel("全部页面")
                    Button { model.startAuto() } label: {
                        Image(systemName: "play.circle").font(.system(size: 19))
                    }
                    .accessibilityLabel(model.settings.mode == .paged ? "自动翻页" : "自动滚动")
                }
                if model.count > 1 {
                    Slider(value: $sliderValue, in: 1...Double(model.count), step: 1, onEditingChanged: { editing in
                        sliding = editing
                        if !editing { model.jump(Int(sliderValue)) }
                    })
                    .environment(\.layoutDirection, model.settings.mode == .paged && model.settings.rightToLeft ? .rightToLeft : .leftToRight)
                }
            }
            .padding(16)
            .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .onAppear { sliderValue = Double(model.page) }
        .onChange(of: model.page) { _, value in if !sliding { sliderValue = Double(value) } }
    }
}

/// 页面的色彩调整：亮度、对比度、黑白、反色
private struct PageLook: ViewModifier {
    let settings: ReaderSettings

    func body(content: Content) -> some View {
        if settings.colorChanged {
            let adjusted = content
                .brightness(settings.brightness - 1)
                .contrast(settings.contrast)
                .grayscale(settings.grayscale ? 1 : 0)
            if settings.invert {
                adjusted.colorInvert()
            } else {
                adjusted
            }
        } else {
            content
        }
    }
}

// ---------- 设置、全部页面

private struct ReaderSettingsSheet: View {
    @Bindable var model: ReaderModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("方式", selection: $model.settings.mode) {
                        ForEach(ReaderSettings.Mode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if model.settings.mode == .paged {
                        Toggle("从右往左翻（日漫）", isOn: $model.settings.rightToLeft)
                    }
                    ReaderTurnOptions(settings: $model.settings)
                } header: {
                    Text("翻页")
                } footer: {
                    Text(model.settings.tapZone.hint)
                }
                Section("画面") {
                    Picker("背景", selection: $model.settings.background) {
                        ForEach(ReaderSettings.Background.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if model.settings.mode == .scroll {
                        Picker("页间距", selection: $model.settings.pageGap) {
                            Text("无").tag(0.0)
                            Text("小").tag(8.0)
                            Text("中").tag(16.0)
                            Text("大").tag(32.0)
                        }
                        slider("左右留白", value: $model.settings.sidePadding, in: 0...0.35, step: 0.05, percent: true)
                    }
                    Toggle("显示页码", isOn: $model.settings.showPageNumber)
                    Toggle("保持屏幕常亮", isOn: $model.settings.keepAwake)
                }
                Section {
                    slider("亮度", value: $model.settings.brightness, in: 0.3...1.3, step: 0.05, percent: true)
                    slider("对比度", value: $model.settings.contrast, in: 0.6...1.6, step: 0.05, percent: true)
                    slider("暖色", value: $model.settings.warm, in: 0...1, step: 0.1, percent: true)
                    Toggle("黑白显示", isOn: $model.settings.grayscale)
                    Toggle("反色", isOn: $model.settings.invert)
                } header: {
                    HStack {
                        Text("色彩")
                        Spacer()
                        if model.settings.colorChanged || model.settings.warm > 0 {
                            Button("恢复") {
                                model.settings.brightness = 1
                                model.settings.contrast = 1
                                model.settings.warm = 0
                                model.settings.grayscale = false
                                model.settings.invert = false
                            }
                            .font(.footnote)
                            .textCase(nil)
                        }
                    }
                }
                Section("自动阅读") {
                    if model.settings.mode == .paged {
                        Stepper("每 \(Int(model.settings.autoInterval)) 秒翻一页", value: $model.settings.autoInterval, in: 2...30)
                    } else {
                        Stepper("每秒滚动 \(Int(model.settings.autoSpeed)) 点", value: $model.settings.autoSpeed, in: 20...400, step: 20)
                    }
                    Button("开始", systemImage: "play.fill") {
                        model.panel = nil
                        model.startAuto()
                    }
                }
            }
            .navigationTitle("阅读设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { model.panel = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }

    private func slider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double, percent: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(percent ? "\(Int((value.wrappedValue * 100).rounded()))%" : "\(value.wrappedValue)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
        }
    }
}

/// 翻页区域、双页、记住翻页方式：阅读器里和系统设置里是同一组
struct ReaderTurnOptions: View {
    @Binding var settings: ReaderSettings

    var body: some View {
        Picker("点击翻页区域", selection: $settings.tapZone) {
            ForEach(ReaderSettings.TapZone.allCases) { Text($0.label).tag($0) }
        }
        if settings.tapZone != .off { Toggle("上一页和下一页的位置互换", isOn: $settings.tapInvert) }
        if settings.mode == .paged {
            Toggle(isOn: $settings.doublePage) {
                Text("双页并排")
                Text("屏幕横着时一屏两页，横向的跨页图单独一屏；阅读时右上角的按钮也能切换")
            }
            if settings.doublePage {
                Toggle("竖屏也双页", isOn: $settings.doubleAlways)
                Toggle("封面单独一屏", isOn: $settings.doublePageCover)
            }
        }
        Toggle(isOn: $settings.rememberMode) {
            Text("每本单独记住翻页方式")
            Text("阅读时换左右 / 上下只影响这一本")
        }
    }
}

/// 目录：打开时滚到正在看的那一章
private struct ChapterListSheet: View {
    let model: ReaderModel

    private var current: Int? {
        model.chapters.last { $0.start <= model.page }?.start ?? model.chapters.first?.start
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List {
                    ForEach(Array(model.chapters.enumerated()), id: \.element.id) { index, chapter in
                        let next = index + 1 < model.chapters.count ? model.chapters[index + 1].start - 1 : model.count
                        Button {
                            model.panel = nil
                            model.jump(chapter.start)
                        } label: {
                            HStack(spacing: 10) {
                                Text(chapter.title.isEmpty ? "第 \(index + 1) 章" : chapter.title)
                                    .fontWeight(chapter.start == current ? .semibold : .regular)
                                    .foregroundStyle(chapter.start == current ? Color.accentColor : Color.primary)
                                    .lineLimit(2)
                                Spacer(minLength: 8)
                                Text(next > chapter.start ? "\(chapter.start)–\(next)" : "\(chapter.start)")
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                if chapter.start == current {
                                    Image(systemName: "book.fill").font(.caption).foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(.rect)
                        }
                        .listRowBackground(chapter.start == current ? Color.accentColor.opacity(0.12) : nil)
                        .id(chapter.start)
                    }
                }
                .listStyle(.plain)
                .onAppear {
                    if let current { proxy.scrollTo(current, anchor: .center) }
                }
            }
            .navigationTitle("目录 · \(model.chapters.count) 章")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { model.panel = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

/// 所有页面的缩略图，点了跳过去；可以只看有书签的
private struct PageGridSheet: View {
    let model: ReaderModel
    @State private var onlyMarked = false

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    Picker("显示", selection: $onlyMarked) {
                        Text("全部页面").tag(false)
                        Text("书签 \(model.shownBookmarks.count)").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 14) {
                        let shown = model.spread(model.page)
                        ForEach(onlyMarked ? model.shownBookmarks : Array(1...max(1, model.count)), id: \.self) { number in
                            let current = shown.contains(number)
                            Button {
                                model.panel = nil
                                model.jump(number)
                            } label: {
                                VStack(spacing: 4) {
                                    RemoteImage(model.thumbnail(number), size: 300)
                                        .aspectRatio(1 / model.ratio(number), contentMode: .fit)
                                        .clipShape(.rect(cornerRadius: 6))
                                        .overlay {
                                            if current {
                                                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 3)
                                            }
                                        }
                                        .overlay(alignment: .topTrailing) {
                                            if model.bookmarks.contains(number) {
                                                Image(systemName: "bookmark.fill")
                                                    .font(.system(size: 17))
                                                    .foregroundStyle(.yellow)
                                                    .shadow(color: .black.opacity(0.6), radius: 2)
                                                    .padding(6)
                                            }
                                        }
                                    Text("\(number)")
                                        .font(.caption.weight(current ? .bold : .regular))
                                        .monospacedDigit()
                                        .foregroundStyle(current ? Color.accentColor : Color.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                let marked = model.bookmarks.contains(number)
                                Button(marked ? "去掉书签" : "加书签", systemImage: marked ? "bookmark.slash" : "bookmark") {
                                    Task { await model.toggleBookmark(number) }
                                }
                            }
                            .id(number)
                        }
                    }
                    .padding(16)
                    if onlyMarked, model.shownBookmarks.isEmpty {
                        ContentUnavailableView("还没有书签", systemImage: "bookmark", description: Text("翻到想记住的那一页，点菜单上的书签按钮"))
                    }
                }
                .onAppear { proxy.scrollTo(model.page, anchor: .center) }
            }
            .navigationTitle("全部页面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { model.panel = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

// ---------- 左右翻页

private struct PagedReader: View {
    @Bindable var model: ReaderModel

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                if model.spreads.isEmpty {
                    ForEach(1...max(1, model.count), id: \.self) { number in screen([number]) }
                } else {
                    ForEach(model.spreads, id: \.first) { screen($0) }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $model.position)
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
        .environment(\.layoutDirection, model.settings.rightToLeft ? .rightToLeft : .leftToRight)
        // 单页、双页换着来时整个重建，从 position 那一屏开始，不然会停在别的页
        .id(model.spreads.isEmpty ? 0 : model.settings.doublePageCover ? 1 : 2)
        .onGeometryChange(for: CGSize.self, of: { $0.size }) { model.resized($0) }
    }

    private func screen(_ numbers: [Int]) -> some View {
        ZoomPage(model: model, numbers: numbers)
            .environment(\.layoutDirection, .leftToRight)
            .containerRelativeFrame([.horizontal, .vertical])
            .id(numbers[0])
    }
}

// ---------- 动图

/// 平时显示第一帧静态图，只给当前页下载原动图来播：一张常有几十上百 MB，
/// 所以下到硬盘、从文件里一帧一帧解，翻走就停
@MainActor
@Observable
final class AnimatedPlayer {
    private final class Token {
        var stopped = false
    }

    private(set) var frame: UIImage?
    private(set) var loading = false

    nonisolated private static var folder: URL {
        FileManager.default.temporaryDirectory.appending(path: "reader_anim", directoryHint: .isDirectory)
    }

    nonisolated static func clearFiles() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// 只留最近下的 4 张，免得一本全是动图时占掉几个 GB
    nonisolated private static func trimFiles() {
        let keys: Set<URLResourceKey> = [.creationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: keys))?.creationDate ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(4) { try? FileManager.default.removeItem(at: file) }
    }

    nonisolated private static func file(for url: URL) -> URL {
        folder.appending(path: String(url.absoluteString.hashValue, radix: 16) + ".anim")
    }

    private static var prefetching: Set<URL> = []

    /// 提前下后面的动图：只要电脑已经转好的 WebP（地址加 prefetch=1，没转好电脑回 204，不白下几十 MB 的 GIF）
    static func prefetch(_ url: URL, api: Api) {
        let target = Self.file(for: url)
        guard !FileManager.default.fileExists(atPath: target.path), !prefetching.contains(url),
              let asked = URL(string: url.absoluteString + (url.query == nil ? "?" : "&") + "prefetch=1") else { return }
        prefetching.insert(url)
        Task {
            trimFiles()
            let part = target.appendingPathExtension("part")
            let result = await api.downloadKeeping(asked, to: part, accept: "image/webp,image/*;q=0.9,*/*;q=0.5")
            if result.ok, result.keep, !FileManager.default.fileExists(atPath: target.path) {
                try? FileManager.default.moveItem(at: part, to: target)
            } else {
                try? FileManager.default.removeItem(at: part)
            }
            prefetching.remove(url)
        }
    }

    /// 一直播到任务被取消
    func play(_ url: URL, api: Api) async {
        // 快速翻过去的不下载
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let file = Self.file(for: url)
        var keep = true
        if !FileManager.default.fileExists(atPath: file.path) {
            Self.trimFiles()
            loading = true
            // 能显示 WebP：电脑把动图转好后给小得多的 WebP
            let result = await api.downloadKeeping(url, to: file, accept: "image/webp,image/*;q=0.9,*/*;q=0.5")
            loading = false
            keep = result.keep
            guard result.ok, !Task.isCancelled else { return }
        }
        // 电脑还在转 WebP 时给的原图不留，下次来拿转好的
        defer { if !keep { try? FileManager.default.removeItem(at: file) } }
        let token = Token()
        let options = [kCGImageAnimationLoopCount: kCFNumberPositiveInfinity as Any] as CFDictionary
        // 回调在主线程
        let status = CGAnimateImageAtURLWithBlock(file as CFURL, options) { [weak self] _, image, stop in
            guard let self, !token.stopped else {
                stop.pointee = true
                return
            }
            let next = UIImage(cgImage: image)
            MainActor.assumeIsolated { self.frame = next }
        }
        guard status == noErr else { return }
        while !Task.isCancelled { try? await Task.sleep(for: .seconds(3600)) }
        token.stopped = true
        frame = nil
    }
}

/// 动图还在下载时右上角的小圈
private struct AnimatedLoading: View {
    let player: AnimatedPlayer

    var body: some View {
        if player.loading {
            ProgressView()
                .tint(.white)
                .padding(8)
                .background(.black.opacity(0.45), in: .circle)
                .padding(12)
                .allowsHitTesting(false)
        }
    }
}

/// 左右翻页的一屏：一页，或者并排的两页
private struct ZoomPage: View {
    let model: ReaderModel
    let numbers: [Int]
    @State private var images: [UIImage] = []
    @State private var player = AnimatedPlayer()
    @State private var second = AnimatedPlayer()

    var body: some View {
        let current = numbers.contains(model.page)
        let playing = current ? model.animated[numbers[0]] : nil
        let playingSecond = current && numbers.count > 1 ? model.animated[numbers[1]] : nil
        ZStack {
            if !images.isEmpty {
                // 从右往左看时第一页在右边
                let flipped = model.settings.rightToLeft
                let frames = images.count > 1 ? [player.frame, second.frame] : [player.frame]
                ZoomView(images: flipped ? images.reversed() : images, frames: flipped ? frames.reversed() : frames) { model.tap($0) }
                    .modifier(PageLook(settings: model.settings))
            } else {
                ProgressView()
                    .tint(.gray)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                    .onTapGesture { model.menu.toggle() }
            }
        }
        .overlay(alignment: .topTrailing) { AnimatedLoading(player: player.loading ? player : second) }
        .task(id: numbers) {
            var loaded: [UIImage] = []
            for number in numbers {
                if let image = await model.image(number) { loaded.append(image) }
            }
            if !Task.isCancelled { images = loaded }
        }
        .task(id: playing) { if let playing { await player.play(playing, api: model.api) } }
        .task(id: playingSecond) { if let playingSecond { await second.play(playingSecond, api: model.api) } }
    }
}

/// 一页图（或从左到右并排的两页）：双指放大、双击放大 / 还原，单击告诉外面点在哪（0～1 的比例）
struct ZoomView: UIViewRepresentable {
    let images: [UIImage]
    /// 动图现在播到的那一帧，没在播就是 nil
    var frames: [UIImage?] = []
    let onTap: (CGPoint) -> Void

    func makeUIView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView()
        view.onTap = onTap
        view.show(images)
        return view
    }

    func updateUIView(_ view: ZoomScrollView, context: Context) {
        view.onTap = onTap
        if !view.showing(images) { view.show(images) }
        view.showFrames(frames)
    }
}

final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
    /// 放大的是这一层，里面是一张或并排的两张图
    private let content = UIView()
    private var views: [UIImageView] = []
    private var images: [UIImage] = []
    var onTap: ((CGPoint) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1
        maximumZoomScale = 4
        bouncesZoom = true
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        decelerationRate = .fast
        backgroundColor = .clear
        addSubview(content)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        single.require(toFail: double)
        addGestureRecognizer(double)
        addGestureRecognizer(single)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func showing(_ list: [UIImage]) -> Bool { images.elementsEqual(list) { $0 === $1 } }

    func show(_ list: [UIImage]) {
        images = list
        views.forEach { $0.removeFromSuperview() }
        views = list.map { image in
            let view = UIImageView(image: image)
            view.contentMode = .scaleAspectFit
            content.addSubview(view)
            return view
        }
        zoomScale = 1
        content.frame = .zero
        setNeedsLayout()
    }

    /// 换成动图的一帧（nil 回到静态图），放大到哪、看到哪都不变
    func showFrames(_ frames: [UIImage?]) {
        for (index, view) in views.enumerated() {
            let next = (index < frames.count ? frames[index] : nil) ?? images[index]
            if view.image !== next { view.image = next }
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale <= minimumZoomScale, content.frame.size != bounds.size {
            content.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
            arrange()
        }
    }

    /// 两页一样高，中间不留缝，整体居中
    private func arrange() {
        guard views.count > 1 else {
            views.first?.frame = content.bounds
            return
        }
        let shapes = images.map { $0.size.width / max(1, $0.size.height) }
        let total = max(0.01, shapes.reduce(0, +))
        let height = min(bounds.height, bounds.width / total)
        var x = (bounds.width - height * total) / 2
        for (view, shape) in zip(views, shapes) {
            view.frame = CGRect(x: x, y: (bounds.height - height) / 2, width: height * shape, height: height)
            x += height * shape
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        onTap?(CGPoint(x: (point.x - bounds.minX) / max(1, bounds.width), y: (point.y - bounds.minY) / max(1, bounds.height)))
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let point = gesture.location(in: content)
        let scale: CGFloat = 2.5
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

// ---------- 上下滚动

private struct ScrollReader: View {
    @Bindable var model: ReaderModel
    @State private var size = CGSize(width: 400, height: 800)

    var body: some View {
        let settings = model.settings
        ScrollView(.vertical) {
            LazyVStack(spacing: settings.pageGap) {
                ForEach(1...max(1, model.count), id: \.self) { number in
                    StripPage(model: model, number: number)
                        .containerRelativeFrame(.horizontal) { length, _ in length * (1 - settings.sidePadding) }
                        .id(number)
                }
            }
            .frame(maxWidth: .infinity)
            .scrollTargetLayout()
        }
        .scrollPosition($model.strip, anchor: .top)
        .onScrollTargetVisibilityChange(idType: Int.self, threshold: 0.01) { ids in
            // 屏幕上能看到的最上面一页
            if let top = ids.min() { model.scrolled(to: top) }
        }
        .onScrollGeometryChange(for: ScrollGeometry.self, of: { $0 }) { _, geometry in
            model.stripOffset = geometry.contentOffset.y
            model.stripViewport = geometry.containerSize.height
            model.stripContent = geometry.contentSize.height
            if size != geometry.containerSize { size = geometry.containerSize }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
        .onTapGesture { location in model.tap(CGPoint(x: location.x / max(1, size.width), y: location.y / max(1, size.height))) }
    }
}

private struct StripPage: View {
    let model: ReaderModel
    let number: Int
    @State private var image: UIImage?
    @State private var player = AnimatedPlayer()

    var body: some View {
        let playing = model.page == number ? model.animated[number] : nil
        let ratio = image.map { $0.size.height / max(1, $0.size.width) } ?? model.ratio(number)
        Group {
            if let image {
                Image(uiImage: player.frame ?? image).resizable().modifier(PageLook(settings: model.settings))
            } else {
                Color.gray.opacity(0.08).overlay {
                    Text("\(number)").font(.title3.monospacedDigit()).foregroundStyle(.gray)
                }
            }
        }
        .aspectRatio(1 / ratio, contentMode: .fit)
        .overlay(alignment: .topTrailing) { AnimatedLoading(player: player) }
        .task(id: number) { image = await model.image(number) }
        .task(id: playing) { if let playing { await player.play(playing, api: model.api) } }
    }
}
