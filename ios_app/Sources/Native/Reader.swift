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

    var mode = Mode.paged
    var rightToLeft = false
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

    func save() {
        let d = UserDefaults.standard
        d.set(mode.rawValue, forKey: "reader.mode")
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
    /// 当前页，从 1 开始
    private(set) var page = 1
    /// 左右模式的滚动位置，改它就会跳页
    var position: Int?
    /// 上下模式的滚动位置
    var strip = ScrollPosition(idType: Int.self)
    var menu = false {
        didSet { if menu { stopAuto() } }
    }
    var panel: ReaderPanel?
    private(set) var autoReading = false
    var settings = ReaderSettings.load() {
        didSet {
            settings.save()
            UIApplication.shared.isIdleTimerDisabled = settings.keepAwake
            if settings.mode != oldValue.mode { modeChanged() }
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

    init(api: Api, id: String, startPage: Int, preview: Bool = false, onClose: @escaping (Int) -> Void) {
        self.api = api
        self.id = id
        self.startPage = startPage
        self.preview = preview
        self.onClose = onClose
        let bounds = UIScreen.main.bounds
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
        savedPage = first
        page = first
        position = first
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
    }

    private func loadPreview() async {
        let detail = (try? await api.object("/v1/recommendation/detail", [("recommendation_id", id)])) ?? [:]
        title = detail.str("title")
        let declared = detail.int("total_page")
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
        savedPage = first
        page = first
        position = first
        strip.scrollTo(id: first, anchor: .top)
        loading = false
        preload()
    }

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
        let url = pages[number - 1]
        guard url.absoluteString.contains("/v1/comic/image?") else { return url }
        return URL(string: url.absoluteString + "&thumb=1")
    }

    /// 滚动停在了哪一页
    func scrolled(to number: Int?) {
        guard let number, number != page, number >= 1, number <= count else { return }
        page = number
        preload()
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    func jump(_ number: Int, animated: Bool = false) {
        let target = min(max(1, number), count)
        if settings.mode == .paged {
            if animated {
                withAnimation(.snappy(duration: 0.28)) { position = target }
            } else {
                position = target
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
        let target = min(max(0, stripOffset + direction * stripViewport * 0.85), limit)
        withAnimation(.snappy(duration: 0.3)) { strip.scrollTo(y: target) }
    }

    /// 点了屏幕：x 是左右位置（0～1）。两边翻页，中间呼出菜单。
    func tap(_ x: CGFloat) {
        if menu {
            menu = false
            return
        }
        if autoReading {
            stopAuto()
            return
        }
        let flipped = settings.tapInvert != (settings.mode == .paged && settings.rightToLeft)
        let right = x > 0.7, left = x < 0.3
        let forward = flipped ? left : right
        let backward = flipped ? right : left
        if !forward, !backward {
            menu = true
        } else if settings.mode == .scroll {
            scrollScreen(forward ? 1 : -1)
        } else if forward, page < count {
            jump(page + 1, animated: true)
        } else if backward, page > 1 {
            jump(page - 1, animated: true)
        }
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
                        Text("\(model.page) / \(model.count)" + (model.autoReading ? " · 自动" : ""))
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
        }
        .animation(.easeOut(duration: 0.2), value: model.menu)
        .statusBarHidden(!model.menu)
        .persistentSystemOverlays(model.menu ? .automatic : .hidden)
        .task { await model.load() }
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
                    Text("\(sliding ? Int(sliderValue) : model.page) / \(model.count)")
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
                Section("翻页") {
                    Picker("方式", selection: $model.settings.mode) {
                        ForEach(ReaderSettings.Mode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if model.settings.mode == .paged {
                        Toggle("从右往左翻（日漫）", isOn: $model.settings.rightToLeft)
                    }
                    Toggle("点击翻页区域左右互换", isOn: $model.settings.tapInvert)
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

/// 所有页面的缩略图，点了跳过去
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

private struct PageGridSheet: View {
    let model: ReaderModel

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 14) {
                        ForEach(1...max(1, model.count), id: \.self) { number in
                            Button {
                                model.panel = nil
                                model.jump(number)
                            } label: {
                                VStack(spacing: 4) {
                                    RemoteImage(model.thumbnail(number), size: 300)
                                        .aspectRatio(1 / model.ratio(number), contentMode: .fit)
                                        .clipShape(.rect(cornerRadius: 6))
                                        .overlay {
                                            if number == model.page {
                                                RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 3)
                                            }
                                        }
                                    Text("\(number)")
                                        .font(.caption.weight(number == model.page ? .bold : .regular))
                                        .monospacedDigit()
                                        .foregroundStyle(number == model.page ? Color.accentColor : Color.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .id(number)
                        }
                    }
                    .padding(16)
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
                ForEach(1...max(1, model.count), id: \.self) { number in
                    ZoomPage(model: model, number: number)
                        .environment(\.layoutDirection, .leftToRight)
                        .containerRelativeFrame([.horizontal, .vertical])
                        .id(number)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $model.position)
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
        .environment(\.layoutDirection, model.settings.rightToLeft ? .rightToLeft : .leftToRight)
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

    /// 一直播到任务被取消
    func play(_ url: URL, api: Api) async {
        // 快速翻过去的不下载
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let file = Self.folder.appending(path: String(url.absoluteString.hashValue, radix: 16) + ".gif")
        if !FileManager.default.fileExists(atPath: file.path) {
            Self.trimFiles()
            loading = true
            let done = await api.download(url, to: file)
            loading = false
            guard done, !Task.isCancelled else { return }
        }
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

private struct ZoomPage: View {
    let model: ReaderModel
    let number: Int
    @State private var image: UIImage?
    @State private var player = AnimatedPlayer()

    var body: some View {
        let playing = model.page == number ? model.animated[number] : nil
        ZStack {
            if let image {
                ZoomView(image: image, frame: player.frame) { x in model.tap(x) }
                    .modifier(PageLook(settings: model.settings))
            } else {
                ProgressView()
                    .tint(.gray)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                    .onTapGesture { model.menu.toggle() }
            }
        }
        .overlay(alignment: .topTrailing) { AnimatedLoading(player: player) }
        .task(id: number) { image = await model.image(number) }
        .task(id: playing) { if let playing { await player.play(playing, api: model.api) } }
    }
}

/// 一页图：双指放大、双击放大 / 还原，单击告诉外面点在哪
struct ZoomView: UIViewRepresentable {
    let image: UIImage
    /// 动图现在播到的那一帧，没在播就是 nil
    var frame: UIImage? = nil
    let onTap: (CGFloat) -> Void

    func makeUIView(context: Context) -> ZoomScrollView {
        let view = ZoomScrollView()
        view.onTap = onTap
        view.show(image)
        return view
    }

    func updateUIView(_ view: ZoomScrollView, context: Context) {
        view.onTap = onTap
        if view.image !== image { view.show(image) }
        view.showFrame(frame)
    }
}

final class ZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    var onTap: ((CGFloat) -> Void)?
    private(set) var image: UIImage?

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
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
        let double = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        single.require(toFail: double)
        addGestureRecognizer(double)
        addGestureRecognizer(single)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ image: UIImage) {
        self.image = image
        imageView.image = image
        zoomScale = 1
        setNeedsLayout()
    }

    /// 换成动图的一帧（nil 回到静态图），放大到哪、看到哪都不变
    func showFrame(_ frame: UIImage?) {
        let next = frame ?? image
        if imageView.image !== next { imageView.image = next }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale <= minimumZoomScale, imageView.frame.size != bounds.size {
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    @objc private func tapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: self)
        onTap?((point.x - bounds.minX) / max(1, bounds.width))
    }

    @objc private func doubleTapped(_ gesture: UITapGestureRecognizer) {
        if zoomScale > minimumZoomScale {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let point = gesture.location(in: imageView)
        let scale: CGFloat = 2.5
        let size = CGSize(width: bounds.width / scale, height: bounds.height / scale)
        zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }
}

// ---------- 上下滚动

private struct ScrollReader: View {
    @Bindable var model: ReaderModel
    @State private var width: CGFloat = 400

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
            if width != geometry.containerSize.width { width = geometry.containerSize.width }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea()
        .onTapGesture { location in model.tap(location.x / max(1, width)) }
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
