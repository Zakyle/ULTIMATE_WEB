import SwiftUI

// ---------- 首页：大图 + 预览库和订阅入口 + 继续看 + 最近添加 + 评分最高 + 预览库 + 随便看看 + 清单 + 标签

/// 首页上的一部漫画 / 视频（本地库或预览库）
struct HomeItem: Identifiable {
    let id: String
    let title: String
    let cover: URL?
    /// 竖版视频放在横框里：完整显示，不裁
    let fit: Bool
    let content: ContentKind
    let preview: Bool
    let creator: String
    let code: String
    let total: Int
    let current: Int
    let finished: Bool
    let duration: Double
    let unit: Int
    let parts: Int
    let visited: String
    let created: String
    let composite: Double
    let language: String
    let listIds: [String]

    init(_ item: JSON, content: ContentKind, preview: Bool = false, api: Api) {
        self.content = content
        self.preview = preview
        id = item.str("id")
        total = item.int("total_page")
        current = item.int("current_page")
        duration = item.num("media_duration")
        unit = max(1, item.int("current_unit"))
        parts = max(item.int("media_parts"), item.int("total_units"))
        visited = item.str("visited_at")
        created = item.str("create_time")
        composite = CompositeScore(item)?.score ?? 0
        code = item.str("code")
        if content == .video {
            let card = VideoCard(item, api: api)
            title = card.title
            cover = card.cover
            fit = card.fit
            creator = card.actors.isEmpty ? card.maker : card.actors.prefix(2).joined(separator: "、")
            listIds = card.listIds
            finished = false
            language = ""
        } else {
            let card = ComicCard(item, api: api, preview: preview)
            title = card.title
            cover = card.cover
            fit = false
            creator = card.author
            listIds = card.listIds
            finished = card.reading == .read
            language = card.language
        }
    }

    var route: NativeRoute {
        if preview { return .preview(id, content) }
        return content == .video ? .video(id) : .comic(id)
    }

    /// 看到哪里在网页那边按这个名字存
    var progressKey: String { "\(id):\(unit)" }

    func progress(_ position: Double) -> Double {
        if content == .video { return duration > 0 && position > 0 ? min(1, max(0.02, position / duration)) : 0 }
        return current > 1 && total > 0 ? min(1, Double(current) / Double(total)) : 0
    }

    func continueText(_ position: Double) -> String {
        let seen = Format.ago(visited)
        if content == .video {
            let prefix = parts > 1 ? "第 \(unit) 集 · " : ""
            if position > 0, duration > position {
                return prefix + "剩 \(max(1, Int(((duration - position) / 60).rounded()))) 分钟"
            }
            return prefix + (seen.isEmpty ? "看过" : seen + "看过")
        }
        if finished { return "已读完" }
        if current > 1, total > 0 { return "读到 \(current) / \(total) 页" }
        return seen.isEmpty ? "看过" : seen + "看过"
    }

    /// 标题下面的小字：番号或演员、作者
    var subline: String {
        if content == .video {
            return [code, creator].first { !$0.isEmpty } ?? Format.clock(duration)
        }
        return creator.isEmpty ? (total > 0 ? "\(total) 页" : "未知作者") : creator
    }

    var details: String {
        if content == .video {
            return [code, creator, Format.clock(duration)].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        return [creator, total > 0 ? "\(total) 页" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// 三天内导入的
    var fresh: Bool {
        guard let date = Format.parseDate(created) else { return false }
        return Date.now.timeIntervalSince(date) < 3 * 86400
    }
}

@MainActor
@Observable
final class HomeState {
    let api: Api
    private(set) var content = ContentKind.comic
    private(set) var history: [HomeItem] = []
    private(set) var recent: [HomeItem] = []
    private(set) var top: [HomeItem] = []
    private(set) var random: [HomeItem] = []
    private(set) var preview: [HomeItem] = []
    private(set) var previewTotal = 0
    /// 订阅里还没看的新作品
    private(set) var newWorks = 0
    private(set) var loaded = false
    private(set) var error = ""
    private(set) var shuffling = false
    /// 每个视频看到第几秒，网页那边给
    var positions: [String: Double] = [:]
    @ObservationIgnored var askPositions: (([String]) -> Void)?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var loading = false
    @ObservationIgnored private(set) var loadedAt = Date.distantPast

    private static let rowLimit = 16

    init(api: Api) {
        self.api = api
    }

    func position(_ item: HomeItem) -> Double { positions[item.progressKey] ?? 0 }

    var hero: [HomeItem] {
        Array((history.isEmpty ? recent : history).filter { $0.cover != nil }.prefix(6))
    }

    /// 换了漫画 / 视频时整页重取；回到首页时悄悄更新，「随便看看」不变
    func load(_ value: ContentKind, shuffle: Bool) async {
        if value == content, loaded, loading, !shuffle { return }
        generation += 1
        let mine = generation
        if value != content {
            content = value
            loaded = false
            history = []
            recent = []
            top = []
            random = []
            preview = []
            previewTotal = 0
            newWorks = 0
        }
        loading = true
        let raw = value.rawValue
        var jobs: [Task<Bool, Never>] = [
            part(mine, "/v1/history/list", [("content_type", raw)]) { state, rows, _ in
                state.history = Array(rows.filter { $0.str("source") != "preview" && !$0.bool("is_deleted") }
                    .map { HomeItem($0, content: value, api: state.api) }.prefix(Self.rowLimit))
                if value == .video, !state.history.isEmpty { state.askPositions?(state.history.map(\.progressKey)) }
            },
            part(mine, "/v1/\(raw)/list", Self.query("create_time")) { state, rows, _ in
                state.recent = rows.map { HomeItem($0, content: value, api: state.api) }
            },
            part(mine, "/v1/\(raw)/list", Self.query("composite")) { state, rows, _ in
                state.top = rows.map { HomeItem($0, content: value, api: state.api) }.filter { $0.composite > 0 }
            },
            part(mine, value == .video ? "/v1/video/recommendation/list" : "/v1/recommendation/list", Self.query("create_time")) { state, rows, data in
                state.preview = rows.map { HomeItem($0, content: value, preview: true, api: state.api) }
                state.previewTotal = data.int("total")
            },
            part(mine, value == .video ? "/v1/actor/list" : "/v1/author/list", []) { state, rows, _ in
                state.newWorks = rows.reduce(0) { $0 + $1.int("new_work_count") }
            }
        ]
        if shuffle || random.isEmpty { jobs.append(randomPart(mine)) }
        var done = 0
        for job in jobs {
            if await job.value { done += 1 }
        }
        guard mine == generation else { return }
        loading = false
        if done > 0 {
            loaded = true
            loadedAt = .now
            error = ""
        } else {
            error = "电脑没有响应"
        }
    }

    func shuffle() async {
        shuffling = true
        _ = await randomPart(generation).value
        shuffling = false
    }

    func remove(_ ids: [String], content value: ContentKind) {
        guard value == content else { return }
        let gone = Set(ids)
        history.removeAll { gone.contains($0.id) }
        recent.removeAll { gone.contains($0.id) }
        top.removeAll { gone.contains($0.id) }
        random.removeAll { gone.contains($0.id) }
    }

    private static func query(_ sort: String) -> [(String, String)] {
        [("paginate", "1"), ("summary", "1"), ("page", "1"), ("page_size", "\(rowLimit)"), ("sort_type", sort), ("sort_order", "desc")]
    }

    private func randomPart(_ mine: Int) -> Task<Bool, Never> {
        let value = content
        return part(mine, "/v1/\(value.rawValue)/list", Self.query("random")) { state, rows, _ in
            state.random = rows.map { HomeItem($0, content: value, api: state.api) }
        }
    }

    /// 每一排单独取，哪一排失败都不影响别的
    private func part(_ mine: Int, _ path: String, _ query: [(String, String)],
                      _ apply: @escaping @MainActor (HomeState, [JSON], JSON) -> Void) -> Task<Bool, Never> {
        Task { @MainActor in
            guard let data = try? await self.api.call(path, query) else { return false }
            if mine == self.generation {
                let object = data as? JSON ?? [:]
                apply(self, data as? [JSON] ?? object.list("items"), object)
            }
            return true
        }
    }
}

// ---------- 界面

struct HomeView: View {
    @Bindable var model: NativeModel
    @Namespace private var zoom

    var body: some View {
        NavigationStack(path: $model.homePath) {
            HomeRoot(model: model, zoom: zoom)
                .navigationDestination(for: NativeRoute.self) { RouteView(model: model, route: $0, zoom: zoom) }
        }
        .nativeSheets(model, active: model.overlayRoot == nil && model.shownPage == .home)
        .onChange(of: model.homePath.isEmpty) { _, empty in
            if empty { model.release() }
        }
    }
}

private struct HomeRoot: View {
    let model: NativeModel
    let zoom: Namespace.ID
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// 刚点的是哪一排的哪一张：同一部作品可能出现在好几排，从点的那张放大
    @State private var tapped = ""
    @State private var heroId: String?
    @Environment(\.scenePhase) private var phase

    private var content: ContentKind { model.mode == "video" ? .video : .comic }
    private var state: HomeState { model.home }
    private var wide: Bool { sizeClass == .regular }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                if !model.prefs.floating { modePicker }
                if !state.loaded {
                    if state.error.isEmpty {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 120)
                    } else {
                        ContentUnavailableView {
                            Label("没有取到内容", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(state.error)
                        } actions: {
                            Button("重试") { Task { await state.load(content, shuffle: true) } }.buttonStyle(.glass)
                        }
                        .padding(.top, 60)
                    }
                } else {
                    page
                }
            }
            .padding(.top, 4)
            .padding(.bottom, 100)
        }
        .pageBackground()
        .navigationTitle("首页")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("全网搜索", systemImage: "magnifyingglass") { model.homePath.append(.search) }
            }
        }
        .refreshable {
            await state.load(content, shuffle: true)
            await loadCatalog(force: true)
        }
        .task(id: content) {
            await state.load(content, shuffle: state.content != content || !state.loaded)
            await loadCatalog(force: false)
        }
        .onChange(of: model.revision) { refresh() }
        .onChange(of: phase) { _, phase in
            // 回到 App：别的设备可能看过了
            if phase == .active, model.shownPage == .home { refresh() }
        }
        .onChange(of: model.homePath.isEmpty) { _, empty in
            if empty { refresh() }
        }
        .onChange(of: model.reader == nil) { _, closed in
            if closed, model.shownPage == .home { refresh(after: 0.5) }
        }
        .onChange(of: model.playerCloses) {
            if model.shownPage == .home { refresh(after: 0.5) }
        }
        .onChange(of: model.shownPage) { _, shown in
            if shown == .home, Date.now.timeIntervalSince(state.loadedAt) > 20 { refresh() }
        }
    }

    /// 悄悄更新；after：等刚存的进度写进去
    private func refresh(after seconds: Double = 0) {
        Task {
            if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
            await state.load(content, shuffle: false)
            await loadCatalog(force: false)
        }
    }

    private func loadCatalog(force: Bool) async {
        let catalog = model.catalogFor(content)
        await catalog.loadLists(force: force)
        await catalog.loadTags(force: force)
    }

    /// 关了悬浮按钮时在这里切换
    private var modePicker: some View {
        Picker("内容", selection: Binding(get: { content }, set: { model.emit?("mode.set", ["mode": $0.rawValue]) })) {
            Text("漫画").tag(ContentKind.comic)
            Text("视频").tag(ContentKind.video)
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 16)
    }

    @ViewBuilder private var page: some View {
        let video = content == .video
        let hero = state.hero
        if hero.isEmpty {
            ContentUnavailableView {
                Label("本地库还没有\(content.noun)", systemImage: video ? "film" : "books.vertical")
            } description: {
                Text("导入以后，这里会出现最近添加、继续\(video ? "看" : "读")等内容")
            } actions: {
                Button("导入\(content.noun)") { model.homePath.append(.page(.imports(content))) }.buttonStyle(.glassProminent)
            }
        } else {
            heroRow(hero)
        }
        entries
        row(video ? "继续看" : "继续读", "history", state.history, more: "浏览历史", open: { model.homePath.append(.page(.history(content))) },
            tap: { resume($0) }, sub: { $0.continueText(state.position($0)) })
        row("最近添加", "recent", state.recent, more: "本地库", open: { model.showLibraryRoot(content) },
            sub: { $0.created.isEmpty ? $0.subline : Format.ago($0.created) + "添加" })
        row("评分最高", "top", state.top, more: "全部", open: { model.showTopRated(content) }, sub: { $0.subline })
        row("预览库", "preview", state.preview, more: "全部", open: { model.homePath.append(.previewLibrary) }, sub: { $0.subline })
        row("随便看看", "random", state.random, more: "换一批", icon: "arrow.clockwise", busy: state.shuffling,
            open: { Task { await state.shuffle() } }, sub: { $0.subline })
        lists
        tags
    }

    // ---------- 大图

    private func heroRow(_ items: [HomeItem]) -> some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(items) { item in
                        heroCard(item)
                            .containerRelativeFrame(.horizontal, count: wide && items.count > 1 ? 2 : 1, spacing: 12)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $heroId)
            .contentMargins(.horizontal, 16, for: .scrollContent)
            .scrollIndicators(.hidden)
            .frame(height: wide ? 250 : 208)
            if items.count > 1, !wide {
                let current = items.firstIndex { $0.id == heroId } ?? 0
                HStack(spacing: 6) {
                    ForEach(items.indices, id: \.self) { index in
                        Capsule()
                            .fill(index == current ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: index == current ? 16 : 6, height: 6)
                    }
                }
                .animation(.snappy(duration: 0.25), value: current)
                .accessibilityHidden(true)
            }
        }
    }

    private func heroCard(_ item: HomeItem) -> some View {
        let position = state.position(item)
        let reading = !state.history.isEmpty
        let video = item.content == .video
        return ZStack(alignment: .bottomLeading) {
            RemoteImage(item.cover, size: video ? 900 : 360, mode: item.fit ? .fit : .fill)
                .blur(radius: video ? 0 : 28, opaque: true)
            LinearGradient(colors: [.black.opacity(video ? 0.05 : 0.45), .black.opacity(video ? 0.85 : 0.6)], startPoint: .top, endPoint: .bottom)
            HStack(alignment: .bottom, spacing: 14) {
                if !video {
                    RemoteImage(item.cover, size: 480)
                        .frame(width: wide ? 148 : 118, height: wide ? 210 : 168)
                        .clipShape(.rect(cornerRadius: 10, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 8, y: 4)
                }
                VStack(alignment: .leading, spacing: 5) {
                    Text(reading ? "继续\(video ? "看" : "读") · " + item.continueText(position) : "最近添加")
                        .font(.caption.weight(.medium)).opacity(0.85).lineLimit(1)
                    Text(item.title).font(.headline).lineLimit(video ? 2 : 3).multilineTextAlignment(.leading)
                    if !item.details.isEmpty { Text(item.details).font(.caption).opacity(0.8).lineLimit(1) }
                    Button { resume(item) } label: {
                        Label(resumeLabel(item), systemImage: video ? "play.fill" : "book.fill")
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 4)
                    }
                    .buttonStyle(.glassProminent)
                    .padding(.top, 3)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(16)
        }
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .contentShape(.rect(cornerRadius: 20, style: .continuous))
        .onTapGesture { open(item, row: "hero") }
        .matchedTransitionSource(id: source(item, row: "hero"), in: zoom)
        .contextMenu { menu(item, row: "hero") }
    }

    // ---------- 预览库、订阅的入口

    private var entries: some View {
        HStack(spacing: 12) {
            entry("预览库", state.previewTotal > 0 ? "\(state.previewTotal) 项" : "还没有\(content.noun)", "eye") {
                model.homePath.append(.previewLibrary)
            }
            if state.newWorks > 0 {
                entry("订阅", "\(state.newWorks) 部新作品", "bell.badge") { model.emit?("navigate", ["path": "/subscribe"]) }
            }
        }
        .padding(.horizontal, 16)
    }

    private func entry(_ title: String, _ detail: String, _ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium)).foregroundStyle(Color.accentColor).frame(width: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color.secondary.opacity(0.1), in: .rect(cornerRadius: 16, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    // ---------- 一排

    private func head(_ title: String, more: String, icon: String = "chevron.right", busy: Bool = false, open: @escaping () -> Void) -> some View {
        HStack {
            Text(title).font(.title3.weight(.bold))
            Spacer()
            Button(action: open) {
                HStack(spacing: 3) {
                    Text(more)
                    Image(systemName: icon).font(.caption2.weight(.semibold))
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(busy)
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder private func row(_ title: String, _ key: String, _ items: [HomeItem], more: String, icon: String = "chevron.right",
                                  busy: Bool = false, open: @escaping () -> Void, tap: ((HomeItem) -> Void)? = nil,
                                  sub: @escaping (HomeItem) -> String) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                head(title, more: more, icon: icon, busy: busy, open: open)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            Button {
                                if let tap { tap(item) } else { self.open(item, row: key) }
                            } label: {
                                card(item, row: key, rank: index + 1, sub: sub(item))
                            }
                            .buttonStyle(.plain)
                            .matchedTransitionSource(id: source(item, row: key), in: zoom)
                            .contextMenu { menu(item, row: key) }
                        }
                    }
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .scrollIndicators(.hidden)
            }
        }
    }

    private func card(_ item: HomeItem, row: String, rank: Int, sub: String) -> some View {
        let video = item.content == .video
        let width: CGFloat = video ? (wide ? 250 : 196) : (wide ? 144 : 112)
        let progress = row == "history" ? item.progress(state.position(item)) : 0
        return VStack(alignment: .leading, spacing: 5) {
            RemoteImage(item.cover, size: video ? 640 : 480, mode: item.fit ? .fit : .fill)
                .frame(width: width, height: video ? width * 0.62 : width * 1.42)
                .overlay(alignment: .topLeading) {
                    if row == "top" {
                        CoverTag(text: "\(rank)").padding(5)
                    } else if row == "recent", item.fresh {
                        CoverTag(text: "新", tint: .accentColor).padding(5)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if row == "preview", !item.language.isEmpty { LanguageTag(text: item.language).padding(5) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if row == "top" { CoverTag(text: String(format: "%.2f", item.composite), icon: "star.fill").padding(5) }
                }
                .overlay(alignment: .bottomLeading) {
                    if progress > 0 { Rectangle().fill(Color.accentColor).frame(width: width * progress, height: 3) }
                }
                .clipShape(.rect(cornerRadius: 10, style: .continuous))
            Text(item.title).font(.caption.weight(.semibold)).lineLimit(2).multilineTextAlignment(.leading)
            Text(sub).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1)
        }
        .frame(width: width, alignment: .topLeading)
        .contentShape(.rect)
    }

    // ---------- 清单、标签

    @ViewBuilder private var lists: some View {
        let shown = model.catalogFor(content).lists.filter { $0.isDefault || $0.count > 0 }
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                head("我的清单", more: "全部清单") { model.homePath.append(.page(.lists(content))) }
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(shown) { list in
                            Button { model.homePath.append(.list(list.id, content)) } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: list.isDefault ? "star.fill" : "list.bullet.rectangle")
                                        .foregroundStyle(list.isDefault ? Color.yellow : Color.accentColor)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(list.isDefault ? "收藏" : list.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text("\(list.count) \(content == .video ? "部" : "本")").font(.caption).foregroundStyle(.secondary).monospacedDigit()
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .frame(minWidth: 124, maxWidth: 220, alignment: .leading)
                                .background(Color.secondary.opacity(0.1), in: .rect(cornerRadius: 14, style: .continuous))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .contentMargins(.horizontal, 16, for: .scrollContent)
                .scrollIndicators(.hidden)
            }
        }
    }

    @ViewBuilder private var tags: some View {
        // Catalog 里已经按数量从多到少排好
        let shown = Array(model.catalogFor(content).tags.filter { $0.count > 0 }.prefix(24))
        if !shown.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                head("常用标签", more: "管理标签") { model.homePath.append(.page(.tags(content))) }
                FlowLayout(spacing: 8) {
                    ForEach(shown) { tag in
                        Button {
                            if content == .video {
                                model.showLibrary(VideoFilter(includeTags: [tag.id]))
                            } else {
                                model.showComics(ComicFilter(includeTags: [tag.id]))
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(tag.name).lineLimit(1)
                                Text("\(tag.count)").foregroundStyle(.secondary).monospacedDigit()
                            }
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(Color.secondary.opacity(0.12), in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    // ---------- 打开

    private func source(_ item: HomeItem, row: String) -> String {
        let key = row + "/" + item.id
        return tapped == key ? item.id : key
    }

    private func open(_ item: HomeItem, row: String) {
        tapped = row + "/" + item.id
        model.homePath.append(item.route)
    }

    private func resumeLabel(_ item: HomeItem) -> String {
        if item.content == .video { return state.position(item) > 0 ? "继续看" : "播放" }
        return item.current > 1 && !item.finished ? "继续读" : "开始读"
    }

    /// 漫画直接翻到上次那页；视频打开详情并接着放
    private func resume(_ item: HomeItem) {
        if item.content == .video {
            open(item, row: "history")
            model.play(item.id)
        } else {
            withAnimation(.easeOut(duration: 0.22)) {
                model.openReader(item.id, page: item.finished ? 1 : 0)
            }
        }
    }

    @ViewBuilder private func menu(_ item: HomeItem, row: String) -> some View {
        if !item.preview {
            Button(resumeLabel(item), systemImage: item.content == .video ? "play" : "book") { resume(item) }
        }
        Button("查看详情", systemImage: "info.circle") { open(item, row: row) }
        if !item.preview {
            let favorite = model.isFavorite(item.id, listIds: item.listIds, content: item.content)
            Button(favorite ? "取消收藏" : "收藏", systemImage: favorite ? "star.slash" : "star") {
                Task { await model.toggleFavorite(item.id, listIds: item.listIds, content: item.content) }
            }
            Button("加入清单", systemImage: "text.badge.plus") { model.sheet = .lists([item.id], item.content) }
            Divider()
            Button("移入回收站", systemImage: "trash", role: .destructive) { model.confirmTrash([item.id], content: item.content) }
        }
    }
}
