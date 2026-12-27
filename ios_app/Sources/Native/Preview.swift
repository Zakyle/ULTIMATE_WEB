import SwiftUI

// ---------- 预览库：从网站导入、还没进本地库的漫画和视频

/// 预览库里的一项（漫画或视频）
struct PreviewItem: Identifiable {
    let id: String
    let raw: JSON
    let comic: ComicCard?
    let video: VideoCard?

    init(_ item: JSON, content: ContentKind, api: Api) {
        id = item.str("id")
        raw = item
        comic = content == .comic ? ComicCard(item, api: api, preview: true) : nil
        video = content == .video ? VideoCard(item, api: api) : nil
    }
}

@MainActor
@Observable
final class PreviewList {
    let api: Api
    let content: ContentKind
    let keyword: String
    let sort: SortOption
    private(set) var items: [PreviewItem] = []
    private(set) var total = 0
    private(set) var loading = false
    private(set) var loaded = false
    private(set) var error = ""
    private(set) var page = 0
    private(set) var pages = 1
    @ObservationIgnored private var generation = 0

    init(api: Api, content: ContentKind, keyword: String, sort: SortOption) {
        self.api = api
        self.content = content
        self.keyword = keyword
        self.sort = sort
    }

    var hasMore: Bool { page < pages }
    private var path: String { content == .video ? "/v1/video/recommendation/list" : "/v1/recommendation/list" }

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
            let data = try await fetch(1)
            guard mine == generation else { return }
            apply(data, append: false)
            loaded = true
        } catch {
            guard mine == generation else { return }
            self.error = error.localizedDescription
        }
        loading = false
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
        var query: [(String, String)] = [("paginate", "1"), ("summary", "1"), ("page", "\(number)"), ("page_size", "\(ListPaging.querySize)")]
        if !sort.field.isEmpty { query += [("sort_type", sort.field), ("sort_order", sort.order)] }
        if !keyword.isEmpty { query.append(("keyword", keyword)) }
        let data = try await api.object(path, query)
        page = number
        return data
    }

    private func apply(_ data: JSON, append: Bool) {
        let rows = data.list("items").map { PreviewItem($0, content: content, api: api) }
        if append {
            let known = Set(items.map(\.id))
            items += rows.filter { !known.contains($0.id) }
        } else {
            items = rows
        }
        total = data.int("total")
        pages = max(1, data.int("total_pages"))
    }
}

@MainActor
@Observable
final class PreviewLibraryState {
    let api: Api
    var content = ContentKind.comic
    var keyword = ""
    var sort: SortOption {
        didSet { UserDefaults.standard.set(sort.id, forKey: "native.previewSort"); refresh() }
    }
    var layout: CardLayout {
        didSet { UserDefaults.standard.set(layout.rawValue, forKey: "native.previewLayout") }
    }
    var selecting = false {
        didSet { if !selecting { selection = [] } }
    }
    var selection: Set<String> = []
    private(set) var list: PreviewList
    /// 下拉刷新时同步网盘里的「引用入库」
    private(set) var syncText = ""

    static let sorts = [
        SortOption(field: "create_time", order: "desc", label: "最近导入"),
        SortOption(field: "create_time", order: "asc", label: "最早导入"),
        .topRated,
        SortOption(field: "composite", order: "asc", label: "综合评分最低"),
        SortOption(field: "score", order: "desc", label: "我的评分最高"),
        SortOption(field: "score", order: "asc", label: "我的评分最低"),
        SortOption(field: "read_time", order: "desc", label: "最近查看"),
        SortOption(field: "custom", order: "asc", label: "自定义顺序")
    ]

    init(api: Api) {
        self.api = api
        let defaults = UserDefaults.standard
        layout = CardLayout(rawValue: defaults.string(forKey: "native.previewLayout") ?? "") ?? .medium
        let sortId = defaults.string(forKey: "native.previewSort") ?? ""
        let sort = Self.sorts.first { $0.id == sortId } ?? Self.sorts[0]
        self.sort = sort
        list = PreviewList(api: api, content: .comic, keyword: "", sort: sort)
    }

    func show(_ value: ContentKind) {
        guard value != content || !list.loaded else { return }
        if value != content { selecting = false }
        content = value
        refresh()
    }

    func refresh() {
        list = PreviewList(api: api, content: content, keyword: keyword.trimmingCharacters(in: .whitespaces), sort: sort)
        Task { await list.reload() }
    }

    /// 和网页一样：进页面时最多每 6 小时自动同步一次，下拉刷新时强制同步
    func librarySync(force: Bool) async -> String {
        let key = "native.preview.librarySyncAt"
        let last = UserDefaults.standard.double(forKey: key)
        if !force, last > 0, Date.now.timeIntervalSince1970 - last < 6 * 3600 { return "" }
        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: key)
        guard let plugins = try? await api.object("/v1/library-sync/plugins") else { return force ? "同步失败" : "" }
        var applied = 0
        var changed = 0
        for plugin in plugins.list("plugins") {
            let id = plugin.str("plugin_id")
            guard !id.isEmpty else { continue }
            if let result = try? await api.call("/v1/library-sync/apply", method: "POST", body: ["plugin_id": id], timeout: 600) as? JSON {
                let stats = result.obj("stats")
                changed += stats.int("added") + stats.int("updated")
                applied += 1
            }
        }
        if changed > 0 || force { refresh() }
        if !force { return "" }
        if changed > 0 { return "已同步 \(changed) 条更新" }
        return applied > 0 ? "已同步，没有变化" : "没有可同步的插件"
    }

    /// 导入本地库：电脑后台建任务
    func migrate(_ ids: [String], content: ContentKind) async throws {
        let path = content == .video ? "/v1/video/recommendation/migrate-to-local" : "/v1/recommendation/migrate-to-local"
        let body: JSON = content == .video ? ["video_ids": ids] : ["recommendation_ids": ids]
        let data = try await api.call(path, method: "POST", body: body, timeout: 120) as? JSON ?? [:]
        guard !data.str("task_id").isEmpty else { throw ApiError.message("导入任务创建失败") }
    }

    func trash(_ ids: [String], content: ContentKind) async throws {
        if content == .video {
            _ = try await api.call("/v1/video/recommendation/trash/batch-move", method: "PUT", body: ["video_ids": ids])
        } else {
            _ = try await api.call("/v1/recommendation/trash/batch-move", method: "PUT", body: ["recommendation_ids": ids])
        }
        list.remove(ids)
    }
}

// ---------- 界面

struct PreviewLibraryView: View {
    @Bindable var model: NativeModel
    @Namespace private var zoom

    var body: some View {
        NavigationStack(path: $model.previewPath) {
            PreviewHome(model: model, zoom: zoom)
                .navigationDestination(for: NativeRoute.self) { RouteView(model: model, route: $0, zoom: zoom) }
        }
        .nativeSheets(model, active: model.overlayRoot == nil && model.shownPage == .preview)
        .onChange(of: model.previewPath.isEmpty) { _, empty in
            if empty { model.release() }
        }
    }
}

struct PreviewHome: View {
    let model: NativeModel
    let zoom: Namespace.ID
    @State private var confirmTrash = false
    @State private var position = ScrollPosition(edge: .top)

    private var content: ContentKind { model.mode == "video" ? .video : .comic }

    var body: some View {
        @Bindable var state = model.preview
        let list = state.list
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if list.items.isEmpty {
                    if !list.error.isEmpty {
                        ContentUnavailableView {
                            Label("没有取到列表", systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(list.error)
                        } actions: {
                            Button("重试") { Task { await list.reload() } }.buttonStyle(.glass)
                        }
                    } else if !list.loaded {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                    } else {
                        ContentUnavailableView {
                            Label(list.keyword.isEmpty ? "预览库还没有\(content.noun)" : "没有找到「\(list.keyword)」", systemImage: "sparkles.rectangle.stack")
                        } description: {
                            Text("从订阅、搜索或 ID 导入到预览库的内容会出现在这里")
                        }
                        .padding(.top, 40)
                    }
                } else {
                    Text(list.keyword.isEmpty ? "共 \(list.total) 项" : "找到 \(list.total) 项")
                        .font(.footnote).foregroundStyle(.secondary)
                    grid(list)
                    if list.loading, list.hasMore, !ListPaging.paged { ProgressView().frame(maxWidth: .infinity) }
                    PageBar(list: list)
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, state.selecting ? 24 : 96)
        }
        .scrollPosition($position)
        .onChange(of: list.page) { old, _ in
            if ListPaging.paged, old > 0 { withAnimation { position.scrollTo(edge: .top) } }
        }
        .pageBackground()
        .navigationTitle(state.selecting ? "已选 \(state.selection.count) 项" : "预览库")
        .navigationBarTitleDisplayMode(state.selecting ? .inline : .automatic)
        .searchable(text: $state.keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索预览库\(content.noun)")
        .task(id: state.keyword) {
            guard state.list.loaded || !state.keyword.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, state.keyword.trimmingCharacters(in: .whitespaces) != state.list.keyword else { return }
            state.refresh()
        }
        .task(id: content) {
            state.show(content)
            let text = await state.librarySync(force: false)
            if !text.isEmpty { model.toast.show(text) }
        }
        .refreshable {
            let text = await state.librarySync(force: true)
            model.toast.show(text)
        }
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if state.selecting { selectionBar }
        }
        .confirmationDialog("把选中的 \(state.selection.count) 项移入回收站？", isPresented: $confirmTrash, titleVisibility: .visible) {
            Button("移入回收站", role: .destructive) {
                let ids = Array(state.selection)
                Task {
                    do {
                        try await state.trash(ids, content: content)
                        state.selecting = false
                        model.toast.show("已移入回收站")
                    } catch {
                        model.toast.show(error.localizedDescription)
                    }
                }
            }
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        let state = model.preview
        if state.selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button(state.selection.count == state.list.items.count ? "全不选" : "全选") {
                    if state.selection.count == state.list.items.count {
                        state.selection = []
                    } else {
                        state.selection = Set(state.list.items.map(\.id))
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("完成") { state.selecting = false }.fontWeight(.semibold)
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("排序", selection: Binding(get: { state.sort }, set: { state.sort = $0 })) {
                        ForEach(PreviewLibraryState.sorts) { Text($0.label).tag($0) }
                    }
                    Picker("显示", selection: Binding(get: { state.layout }, set: { state.layout = $0 })) {
                        ForEach(CardLayout.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("排序和显示")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { state.selecting = true } label: { Image(systemName: "checkmark.circle") }
                    .accessibilityLabel("多选")
            }
        }
    }

    private var selectionBar: some View {
        let state = model.preview
        let ids = Array(state.selection)
        return HStack(spacing: 0) {
            Button {
                Task {
                    do {
                        try await state.migrate(ids, content: content)
                        state.selecting = false
                        model.toast.show("已开始导入，到「我的 › 任务中心」看进度")
                    } catch {
                        model.toast.show(error.localizedDescription)
                    }
                }
            } label: { barItem("导入本地库", "square.and.arrow.down") }
            Button(role: .destructive) { confirmTrash = true } label: { barItem("回收站", "trash") }
                .foregroundStyle(.red)
        }
        .foregroundStyle(.primary)
        .disabled(ids.isEmpty)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private func barItem(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 18))
            Text(title).font(.caption2)
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(.rect)
    }

    @ViewBuilder private func grid(_ list: PreviewList) -> some View {
        let layout = model.preview.layout
        if layout == .list {
            LazyVStack(spacing: 0) {
                ForEach(list.items) { item in
                    cell(item, layout: layout)
                        .onAppear { if item.id == list.items.last?.id { Task { await list.loadMore() } } }
                    Divider().padding(.leading, 92)
                }
            }
        } else {
            // 和本地库一样：大图一列、中图两列、小图三列
            let minimum: CGFloat = list.content == .video ? layout.minimum : (layout == .large ? 220 : layout.minimum - 20)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: minimum), spacing: 12, alignment: .top)], spacing: layout == .small ? 12 : 18) {
                ForEach(list.items) { item in
                    cell(item, layout: layout)
                        .onAppear { if item.id == list.items.last?.id { Task { await list.loadMore() } } }
                }
            }
        }
    }

    @ViewBuilder private func cell(_ item: PreviewItem, layout: CardLayout) -> some View {
        let state = model.preview
        let selected = state.selection.contains(item.id)
        if state.selecting {
            Button {
                if selected { state.selection.remove(item.id) } else { state.selection.insert(item.id) }
            } label: {
                card(item, layout: layout)
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, selected ? Color.accentColor : Color.black.opacity(0.35))
                            .padding(6)
                    }
            }
            .buttonStyle(.plain)
            .sensoryFeedback(.selection, trigger: selected)
        } else {
            NavigationLink(value: NativeRoute.preview(item.id, state.list.content)) { card(item, layout: layout) }
                .buttonStyle(.plain)
                .matchedTransitionSource(id: item.id, in: zoom)
                .contextMenu {
                    if let local = item.comic?.localId, !local.isEmpty {
                        Button("打开本地库里的这本", systemImage: "arrow.up.forward.app") { model.push(.comic(local)) }
                    }
                    Button("导入本地库", systemImage: "square.and.arrow.down") {
                        Task {
                            do {
                                try await state.migrate([item.id], content: state.list.content)
                                model.toast.show("已开始导入，到「我的 › 任务中心」看进度")
                            } catch {
                                model.toast.show(error.localizedDescription)
                            }
                        }
                    }
                    if let comic = item.comic {
                        Menu("阅读状态", systemImage: "book.closed") {
                            ReadingStatePicker(current: comic.reading) { value in
                                Task {
                                    await model.setReading(item.id, value, preview: true)
                                    await state.list.reload()
                                }
                            }
                        }
                    }
                    Button("多选", systemImage: "checkmark.circle") {
                        state.selecting = true
                        state.selection = [item.id]
                    }
                }
        }
    }

    @ViewBuilder private func card(_ item: PreviewItem, layout: CardLayout) -> some View {
        if let comic = item.comic {
            if layout == .list {
                ComicRowView(card: comic, favorite: false)
            } else {
                ComicCardView(model: model, card: comic, layout: layout, favorite: false)
            }
        } else if let video = item.video {
            if layout == .list {
                VideoRowView(card: video, favorite: false)
            } else {
                VideoCardView(card: video, compact: layout == .small, large: layout == .large, toast: model.toast)
            }
        }
    }
}

// ---------- 预览库详情

@MainActor
@Observable
final class PreviewDetailModel {
    let api: Api
    let id: String
    let content: ContentKind
    private(set) var detail: JSON = [:]
    private(set) var loaded = false
    private(set) var error = ""
    @ObservationIgnored private var recorded = false

    init(api: Api, id: String, content: ContentKind) {
        self.api = api
        self.id = id
        self.content = content
    }

    private var base: String { content == .video ? "/v1/video/recommendation" : "/v1/recommendation" }
    private var idKey: String { content == .video ? "video_id" : "recommendation_id" }

    func load() async {
        do {
            detail = try await api.object(base + "/detail", [(idKey, id)])
            loaded = true
            error = ""
            if !recorded {
                recorded = true
                api.recordVisit(id, content, preview: true)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    var localId: String { detail.obj("library_presence").str("id") }
    var title: String { detail.str("title") }
    var cover: URL? {
        let local = detail.str("cover_path_local")
        let raw = detail.str("cover_url").isEmpty ? (local.isEmpty ? detail.str("cover_path") : local) : detail.str("cover_url")
        return api.url(raw)
    }
    /// 页面上那张小封面：用电脑缩好的，原图可能有十几 MB
    var smallCover: URL? { coverThumbnail(detail, api: api) ?? cover }
    var score: Double { detail.num("score") }
    var scale: Double { max(1, detail.num("score_scale") > 0 ? detail.num("score_scale") : 5) }
    var tags: [TagItem] { detail.list("tags").map { TagItem(id: $0.str("id"), name: $0.str("name"), count: 0) } }
    var badges: [String] { detail.strings("name_badges") }
    var deleted: Bool { detail.bool("is_deleted") }
    var total: Int { detail.int("total_page") }
    var current: Int { detail.int("current_page") }
    var reading: ReadingState { ReadingState(detail) }
    /// 来源只能查资料的（如 E-Hentai）取不到正文，不能看也不能导入
    var readable: Bool { detail["can_read_online"] == nil || detail.bool("can_read_online") }

    /// 能不能直接播放：有在线播放源或者网盘里的剧集
    var playable: Bool {
        let display = detail.obj("display")
        let remote = display.obj("remote").isEmpty ? display.obj("teledrive") : display.obj("remote")
        let primary = detail.obj("playback").obj("primary")
        let groups = primary.list("source_groups").filter { $0["available"] == nil || $0.bool("available") }
        return !groups.isEmpty || !remote.list("episodes").isEmpty
    }

    var previews: [URL] {
        if content == .comic {
            return detail.strings("preview_image_urls").compactMap { api.url($0) }
        }
        let shots = detail.strings("thumbnail_images") + detail.strings("preview_images")
        return shots.compactMap { api.url($0) }
    }

    func rate(_ stars: Int) {
        let value = Double(stars) / 5 * scale
        detail["score"] = value
        api.send(base + "/score", method: "PUT", body: [idKey: id, "score": value])
    }
}

struct PreviewDetailPage: View {
    let model: NativeModel
    let id: String
    let content: ContentKind
    @State private var detail: PreviewDetailModel
    @State private var confirmTrash = false

    init(model: NativeModel, id: String, content: ContentKind) {
        self.model = model
        self.id = id
        self.content = content
        _detail = State(initialValue: PreviewDetailModel(api: model.api, id: id, content: content))
    }

    /// 这一页的名字：窗口播放认它
    private var key: String { "preview:" + id }

    var body: some View {
        PlayerSlot(model: model, key: key) {
            if detail.loaded {
                page
            } else if !detail.error.isEmpty {
                ContentUnavailableView {
                    Label("打不开这一项", systemImage: "exclamationmark.triangle")
                } description: {
                    Text(detail.error)
                } actions: {
                    Button("重试") { Task { await detail.load() } }.buttonStyle(.glass)
                }
                .padding(.top, 80)
            } else {
                ProgressView().padding(.top, 120)
            }
        }
        .pageBackground()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail.loaded {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        if detail.readable {
                            Button("导入本地库", systemImage: "square.and.arrow.down") { Task { await migrate() } }
                        }
                        if let source = sourcePage(detail.detail, video: content == .video) {
                            Link(destination: source) { Label("在 \(sourceSite(source, video: content == .video)) 打开", systemImage: "safari") }
                        }
                        Divider()
                        Button("移入回收站", systemImage: "trash", role: .destructive) { confirmTrash = true }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("更多")
                }
            }
        }
        .task { if !detail.loaded { await detail.load() } }
        .onChange(of: model.revision) { Task { await detail.load() } }
        .onChange(of: model.reader == nil) { _, closed in
            if closed { Task { await detail.load() } }
        }
        .confirmationDialog("把这一项移入回收站？", isPresented: $confirmTrash, titleVisibility: .visible) {
            Button("移入回收站", role: .destructive) {
                Task {
                    do {
                        try await model.preview.trash([id], content: content)
                        model.toast.show("已移入回收站")
                        model.pop(.preview(id, content))
                    } catch {
                        model.toast.show(error.localizedDescription)
                    }
                }
            }
        }
    }

    private var page: some View {
        let d = detail.detail
        return VStack(alignment: .leading, spacing: 22) {
            if content == .video { videoHero.zIndex(1) } else { comicHero }
            StatRow(items: stats)
            actions
            rating
            let desc = d.str("desc")
            if !desc.isEmpty { section("简介") { Text(desc).font(.subheadline).textSelection(.enabled) } }
            if !detail.tags.isEmpty {
                section("标签 · \(detail.tags.count)") {
                    FlowLayout(spacing: 8) {
                        ForEach(detail.tags) { tag in
                            Text("#" + tag.name)
                                .font(.footnote.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.secondary.opacity(0.12), in: .capsule)
                        }
                    }
                }
            }
            let shots = detail.previews
            if !shots.isEmpty {
                section("内容预览 · \(shots.count) 张") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: content == .video ? 150 : 96), spacing: 8)], spacing: 8) {
                        ForEach(Array(shots.prefix(30).enumerated()), id: \.offset) { index, url in
                            Button { model.gallery = Gallery(urls: shots, start: index) } label: {
                                RemoteImage(pageThumbnail(url), size: 360)
                                    .aspectRatio(content == .video ? 16 / 9 : 0.7, contentMode: .fit)
                                    .clipShape(.rect(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            section("详细信息") { InfoGrid(rows: info, toast: model.toast) }
        }
        .padding(16)
        .padding(.bottom, 24)
    }

    private var comicHero: some View {
        HStack(alignment: .top, spacing: 16) {
            RemoteImage(detail.smallCover, size: 600)
                .frame(width: 128, height: 182)
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            VStack(alignment: .leading, spacing: 8) {
                chips
                Text(detail.title).font(.title3.weight(.bold)).textSelection(.enabled)
                let jp = detail.detail.str("title_jp")
                if !jp.isEmpty, jp != detail.title { Text(jp).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled) }
                let author = detail.detail.str("author")
                if author.isEmpty {
                    Text("未知作者").font(.subheadline).foregroundStyle(.tertiary)
                } else {
                    Button { model.openCreator(author, content: .comic) } label: {
                        Label(author, systemImage: "person.crop.circle").font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var videoHero: some View {
        VStack(alignment: .leading, spacing: 12) {
            if model.player.inSlot(key) {
                PlayerWindow(player: model.player, ratio: 16 / 10, radius: 14).zIndex(1)
            } else {
                ZStack {
                    Color.black
                    RemoteImage(detail.cover, size: 900, mode: .fit)
                }
                .aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(.rect(cornerRadius: 14, style: .continuous))
            }
            chips
            Text(detail.title).font(.title3.weight(.bold)).textSelection(.enabled)
            let actors = detail.detail.strings("actors")
            if !actors.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(actors, id: \.self) { name in
                        Button { model.openCreator(name, content: .video) } label: {
                            Label(name, systemImage: "person.crop.circle")
                                .font(.footnote.weight(.medium))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(Color.secondary.opacity(0.12), in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var chips: some View {
        FlowLayout(spacing: 6) {
            chip("预览库", tint: .accentColor)
            if content == .comic {
                ReadingStateChip(current: detail.reading) { state in
                    Task {
                        await model.setReading(id, state, preview: true)
                        await model.preview.list.reload()
                    }
                }
            }
            if content == .comic, !detail.localId.isEmpty {
                Button { model.push(.comic(detail.localId)) } label: { chip("本地库 ›", tint: .green) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开本地库里的这本")
            }
            let platform = platformBadge(detail.detail)
            if !platform.isEmpty { chip(platform, tint: .secondary) }
            let code = detail.detail.str("code")
            if !code.isEmpty { chip(code, tint: .secondary) }
            if detail.deleted { chip("在回收站", tint: .red) }
            ForEach(detail.badges, id: \.self) { NameBadge(text: $0) }
        }
    }

    @ViewBuilder private var actions: some View {
        if content == .comic, !detail.readable {
            let site = detail.detail.str("source_page_label")
            if let source = sourcePage(detail.detail, video: false) {
                Link(destination: source) {
                    Label("去 \(site.isEmpty ? sourceSite(source, video: false) : site) 看", systemImage: "safari")
                        .font(.headline).frame(maxWidth: .infinity).frame(height: 30)
                }
                .buttonStyle(.glassProminent)
            }
            Text("\(site.isEmpty ? "这个来源" : site) 只提供资料和封面，不能在这里看，也不能导入本地库")
                .font(.footnote).foregroundStyle(.secondary)
        } else if content == .comic {
            Button { read(detail.reading == .read ? 1 : 0) } label: {
                Label(detail.reading.action(detail.current, detail.total), systemImage: "book.fill")
                    .font(.headline).frame(maxWidth: .infinity).frame(height: 30)
            }
            .buttonStyle(.glassProminent)
        } else if detail.playable {
            PlayButton(player: model.player, key: key, label: "播放") { model.play(id, preview: true, slot: key) }
        } else {
            Text("这里只有信息和预览，导入本地库并挂上视频文件后才能播放正片")
                .font(.footnote).foregroundStyle(.secondary)
        }
        if detail.readable {
            Button { Task { await migrate() } } label: {
                Label("导入本地库", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity).frame(height: 26)
            }
            .buttonStyle(.glass)
        }
    }

    private var rating: some View {
        let stars = Int((detail.score / detail.scale * 5).rounded())
        return HStack(spacing: 6) {
            Text("我的评分").font(.subheadline).foregroundStyle(.secondary)
            ForEach(1...5, id: \.self) { n in
                Button { detail.rate(n) } label: {
                    Image(systemName: n <= stars ? "star.fill" : "star")
                        .font(.system(size: 20))
                        .foregroundStyle(n <= stars ? Color.orange : Color.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(n) 星")
            }
        }
        .sensoryFeedback(.selection, trigger: detail.score)
    }

    private var stats: [StatItem] {
        let d = detail.detail
        var items: [StatItem] = []
        if content == .comic {
            items.append(StatItem(label: "页数", value: detail.total > 0 ? "\(detail.total)" : "—"))
        } else {
            let date = d.str("date")
            if !date.isEmpty { items.append(StatItem(label: "发布", value: Format.day(date))) }
            let duration = d.num("duration")
            if duration > 0 { items.append(StatItem(label: "时长", value: Format.clock(duration * (duration < 1000 ? 60 : 1)))) }
        }
        if let composite = CompositeScore(d) { items.append(StatItem(label: "综合", value: String(format: "%.2f", composite.score))) }
        items.append(StatItem(label: "评分", value: detail.score > 0 ? Format.score(detail.score) : "—"))
        if !d.str("storage_size_label").isEmpty, d.num("storage_size_bytes") > 0 { items.append(StatItem(label: "缓存", value: d.str("storage_size_label"))) }
        items.append(StatItem(label: "导入", value: Format.added(d.str("create_time"))))
        return items
    }

    private var info: [InfoLine] {
        let d = detail.detail
        var rows: [InfoLine] = []
        func push(_ label: String, _ value: String, copy: Bool = false) {
            if !value.trimmingCharacters(in: .whitespaces).isEmpty { rows.append(InfoLine(label: label, value: value, copy: copy)) }
        }
        if content == .video {
            push("番号", d.str("code"), copy: true)
            push("发布", d.str("date"))
            push("系列", d.str("series"))
            push("片商", d.str("maker"))
            push("演员", d.strings("actors").joined(separator: "、"))
        } else {
            push("作者", d.str("author"))
            push("原标题", d.str("title_jp"))
            push("语言", d.str("language"))
            push("上传时间", Format.day(d.str("date")))
        }
        push("来源", platformBadge(d))
        push("导入于", Format.day(d.str("create_time")))
        let last = d.str("last_read_time")
        if content == .comic { push("最近查看", last.isEmpty ? "" : Format.day(last)) }
        push("缓存", d.str("storage_size_label").isEmpty ? "" : d.str("storage_size_label") + (d.int("storage_file_count") > 0 ? " · \(d.int("storage_file_count")) 个文件" : ""))
        let magnets = d.list("magnets")
        if let magnet = magnets.first, !magnet.str("link").isEmpty {
            push("磁力", magnet.str("link"), copy: true)
        }
        return rows
    }

    private func read(_ page: Int) {
        withAnimation(.easeOut(duration: 0.22)) { model.openReader(id, page: page, preview: true) }
    }

    private func migrate() async {
        do {
            try await model.preview.migrate([id], content: content)
            model.toast.show("已开始导入，到「我的 › 任务中心」看进度")
        } catch {
            model.toast.show(error.localizedDescription)
        }
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.14), in: .capsule)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            content()
        }
    }
}
