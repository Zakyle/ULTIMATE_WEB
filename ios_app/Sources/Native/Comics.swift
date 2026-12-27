import Observation
import SwiftUI

// ---------- 漫画本地库：数据

/// 漫画的筛选条件，和网页的高级筛选一样
struct ComicFilter: Equatable {
    var includeTags: [String] = []
    var excludeTags: [String] = []
    var authors: [String] = []
    var series: [String] = []
    var lists: [String] = []
    var minScore = 0.0
    var unratedOnly = false
    var reading: [String] = []
    var badges: [String] = []

    var isEmpty: Bool { self == ComicFilter() }

    var count: Int {
        includeTags.count + excludeTags.count + authors.count + series.count + lists.count
            + (minScore > 0 ? 1 : 0) + (unratedOnly ? 1 : 0) + reading.count + badges.count
    }

    var query: [(String, String)] {
        var items: [(String, String)] = []
        items += includeTags.map { ("include_tag_ids", $0) }
        items += excludeTags.map { ("exclude_tag_ids", $0) }
        items += authors.map { ("authors", $0) }
        items += series.map { ("series", $0) }
        items += lists.map { ("list_ids", $0) }
        if minScore > 0 { items.append(("min_score", String(minScore))) }
        if unratedOnly { items.append(("unrated_only", "1")) }
        items += reading.map { ("reading_status", $0) }
        items += badges.map { ("badges", $0) }
        return items
    }

    static let readingOptions = [("unread", "未读"), ("reading", "在读"), ("read", "已读")]
    static let badgeOptions = [("汉化", "汉化"), ("无修正", "无修正"), ("__none__", "无标记")]
}

extension SortOption {
    static let comic: [SortOption] = [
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
        SortOption(field: "custom", order: "asc", label: "自定义顺序")
    ]
}

enum ReadingState: String, CaseIterable {
    case unread, reading, read
    var label: String {
        switch self {
        case .unread: "未读"
        case .reading: "在读"
        case .read: "已读"
        }
    }
    var color: Color {
        switch self {
        case .unread: .gray
        case .reading: .blue
        case .read: .green
        }
    }

    /// 阅读按钮上的字
    func action(_ current: Int, _ total: Int) -> String {
        self == .read ? "重新阅读" : current > 1 ? "继续阅读 \(current)/\(total)" : "开始阅读"
    }

    /// 以电脑算好的为准（确认读完或手动改过的）；旧版电脑端没有这个字段，按页数推算
    init(_ item: JSON) {
        if let stored = ReadingState(rawValue: item.str("reading_status")) {
            self = stored
            return
        }
        let current = max(1, item.int("current_page"))
        let total = max(0, item.int("total_page"))
        if total <= 1 {
            self = total == 1 && item.num("read_seconds") > 0 ? .read : .unread
        } else if current >= total || (total > 10 && Double(current) >= Double(total) * 0.95) {
            self = .read
        } else {
            self = current > 1 ? .reading : .unread
        }
    }
}

struct ComicCard: Identifiable, Equatable {
    let id: String
    let title: String
    let cover: URL?
    let aspect: CGFloat
    let author: String
    let alias: String
    let score: Double
    let composite: CompositeScore?
    let total: Int
    let current: Int
    let reading: ReadingState
    let badges: [String]
    let platform: String
    let listIds: [String]
    let added: String
    let source: URL?
    /// 预览库的漫画：来源网站上的语言、上传日期，本地库里的同一部
    let language: String
    let uploaded: String
    let localId: String

    init(_ item: JSON, api: Api, preview: Bool = false) {
        id = item.str("id")
        title = item.str("title")
        language = preview ? item.str("language").trimmingCharacters(in: .whitespaces) : ""
        uploaded = preview ? Format.day(item.str("date")) : ""
        localId = preview ? item.obj("library_presence").str("id") : ""
        let thumb = item.str("cover_thumbnail_url")
        let full = item.str("cover_url").isEmpty ? item.str("cover_path") : item.str("cover_url")
        cover = api.url(thumb.isEmpty ? full : thumb)
        let ratio = item.obj("display").obj("cover").str("aspect_ratio")
        let parts = ratio.split(separator: "/").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        aspect = parts.count == 2 && parts[1] > 0 ? parts[0] / parts[1] : 2.0 / 3
        author = item.str("author")
        alias = item.str("author_alias")
        score = item.num("score")
        composite = CompositeScore(item)
        total = item.int("total_page")
        current = item.int("current_page")
        reading = ReadingState(item)
        badges = item.strings("name_badges")
        platform = platformBadge(item)
        listIds = item.strings("list_ids")
        added = Format.added(item.str("create_time"))
        source = sourcePage(item, video: false)
    }

    /// 能接着读；已读的重新从头看
    var hasProgress: Bool { current > 1 && reading != .read }
    var readLabel: String { reading.action(current, total) }
    var progress: Double { current <= 1 || total <= 0 ? 0 : min(1, Double(current) / Double(total)) }
    var pagesText: String { total > 0 ? "\(total) 页" : "页数未知" }
    var progressText: String {
        switch reading {
        case .read: total > 1 ? "已读完" : ""
        case .reading: total > 0 ? "读到 \(current)" : ""
        case .unread: ""
        }
    }
}

@MainActor
@Observable
final class ComicList {
    let api: Api
    let keyword: String
    let sort: SortOption
    let filter: ComicFilter
    @ObservationIgnored weak var state: ComicLibraryState?
    private(set) var items: [ComicCard] = []
    private(set) var total = 0
    private(set) var loading = false
    private(set) var loaded = false
    private(set) var error = ""
    private(set) var page = 0
    private(set) var pages = 1
    @ObservationIgnored private var generation = 0

    init(api: Api, keyword: String = "", sort: SortOption, filter: ComicFilter = ComicFilter(), state: ComicLibraryState? = nil) {
        self.api = api
        self.keyword = keyword
        self.sort = sort
        self.filter = filter
        self.state = state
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
        var query: [(String, String)] = [
            ("paginate", "1"), ("summary", "1"), ("page", "\(number)"), ("page_size", "\(ListPaging.querySize)"), ("include_available_authors", "1")
        ]
        if !sort.field.isEmpty { query += [("sort_type", sort.field), ("sort_order", sort.order)] }
        if !keyword.isEmpty { query.append(("keyword", keyword)) }
        query += filter.query
        let data = try await api.object("/v1/comic/list", query)
        page = number
        return data
    }

    private func apply(_ data: JSON, append: Bool) {
        let cards = data.list("items").map { ComicCard($0, api: api) }
        if append {
            let known = Set(items.map(\.id))
            items += cards.filter { !known.contains($0.id) }
        } else {
            items = cards
        }
        total = data.int("total")
        pages = max(1, data.int("total_pages"))
        state?.facets(data)
    }
}

/// 漫画本地库首页的状态
@MainActor
@Observable
final class ComicLibraryState {
    let api: Api
    let catalog: Catalog
    var sort: SortOption {
        didSet { if remember { UserDefaults.standard.set(sort.id, forKey: "native.comicSort") }; refresh() }
    }
    var layout: CardLayout {
        didSet { UserDefaults.standard.set(layout.rawValue, forKey: "native.comicLayout") }
    }
    var keyword = ""
    private(set) var filter = ComicFilter()
    var selecting = false {
        didSet { if !selecting { selection = [] } }
    }
    var selection: Set<String> = []
    private(set) var list: ComicList
    /// 筛选面板里的可选项和个数
    private(set) var series: [(String, Int)] = []
    private(set) var readingCounts: [String: Int] = [:]
    private(set) var badgeCounts: [String: Int] = [:]

    init(api: Api, catalog: Catalog) {
        self.api = api
        self.catalog = catalog
        let defaults = UserDefaults.standard
        layout = CardLayout(rawValue: defaults.string(forKey: "native.comicLayout") ?? "") ?? .medium
        let sortId = defaults.string(forKey: "native.comicSort") ?? ""
        let sort = SortOption.comic.first { $0.id == sortId } ?? SortOption.comic[0]
        self.sort = sort
        list = ComicList(api: api, sort: sort)
        list.state = self
    }

    @ObservationIgnored private var remember = true

    /// 首页「评分最高 › 全部」：临时按综合评分看全部漫画
    func showTopRated() {
        keyword = ""
        filter = ComicFilter()
        remember = false
        sort = .topRated
        remember = true
    }

    func apply(filter: ComicFilter) {
        self.filter = filter
        refresh()
    }

    func refresh() {
        let text = keyword.trimmingCharacters(in: .whitespaces)
        list = ComicList(api: api, keyword: text, sort: sort, filter: filter, state: self)
        Task { await list.reload() }
    }

    fileprivate func facets(_ data: JSON) {
        catalog.facets(actors: data.strings("available_authors"), makers: [])
        let facets = data.obj("filter_facets")
        guard !facets.isEmpty else { return }
        series = facets.list("series").map { ($0.str("name"), $0.int("count")) }.filter { !$0.0.isEmpty }
        readingCounts = facets.obj("reading_status").mapValues { ($0 as? NSNumber)?.intValue ?? 0 }
        badgeCounts = Dictionary(facets.list("badges").map { ($0.str("name"), $0.int("count")) }, uniquingKeysWith: { a, _ in a })
    }
}

// ---------- 漫画本地库：界面

struct ComicLibraryView: View {
    @Bindable var model: NativeModel
    @Namespace private var zoom

    var body: some View {
        NavigationStack(path: $model.comicPath) {
            ComicHome(model: model, zoom: zoom)
                .navigationDestination(for: NativeRoute.self) { RouteView(model: model, route: $0, zoom: zoom) }
        }
        .nativeSheets(model, active: model.overlayRoot == nil && model.shownPage == .comic)
        .onChange(of: model.comicPath.isEmpty) { _, empty in
            if empty { model.release() }
        }
    }
}

private struct ComicHome: View {
    let model: NativeModel
    let zoom: Namespace.ID

    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        @Bindable var state = model.comics
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !state.filter.isEmpty { ComicFilterChips(model: model) }
                ComicListContent(model: model, list: state.list, zoom: zoom)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, state.selecting ? 24 : 96)
        }
        .scrollPosition($position)
        .onChange(of: state.list.page) { old, _ in
            if ListPaging.paged, old > 0 { withAnimation { position.scrollTo(edge: .top) } }
        }
        .pageBackground()
        .navigationTitle(state.selecting ? "已选 \(state.selection.count) 本" : "漫画")
        .navigationBarTitleDisplayMode(state.selecting ? .inline : .automatic)
        .searchable(text: $state.keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索标题、作者")
        .task(id: state.keyword) {
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            if state.keyword.trimmingCharacters(in: .whitespaces) != state.list.keyword { state.refresh() }
        }
        .refreshable {
            await state.list.reload()
            await model.comicCatalog.loadLists(force: true)
        }
        .task {
            if !state.list.loaded, !state.list.loading { await state.list.reload() }
            await model.comicCatalog.loadLists()
        }
        .onChange(of: model.revision) { Task { await state.list.reload() } }
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if state.selecting { ComicSelectionBar(model: model) }
        }
        .animation(.snappy(duration: 0.25), value: state.selecting)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        @Bindable var state = model.comics
        if state.selecting {
            ToolbarItem(placement: .topBarLeading) {
                Button("取消") { state.selecting = false }
            }
            ToolbarItem(placement: .topBarTrailing) {
                let all = Set(state.list.items.map(\.id))
                Button(state.selection == all && !all.isEmpty ? "全不选" : "全选") {
                    state.selection = state.selection == all ? [] : all
                }
            }
        } else {
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.sheet = .comicFilter } label: {
                    Image(systemName: state.filter.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityLabel(state.filter.isEmpty ? "筛选" : "筛选，已选 \(state.filter.count) 项")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("显示", selection: $state.layout) {
                        ForEach(CardLayout.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
                    }
                    .pickerStyle(.palette)
                    Menu("排序：" + state.sort.label, systemImage: "arrow.up.arrow.down") {
                        Picker("排序", selection: $state.sort) {
                            ForEach(SortOption.comic) { Text($0.label).tag($0) }
                        }
                    }
                    Button("多选管理", systemImage: "checkmark.circle") { state.selecting = true }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("排序、显示和更多")
            }
        }
    }
}

private struct ComicFilterChips: View {
    let model: NativeModel

    private struct Chip: Identifiable {
        let id: String
        let text: String
        let remove: (inout ComicFilter) -> Void
    }

    private var chips: [Chip] {
        let filter = model.comics.filter
        let catalog = model.comicCatalog
        var chips: [Chip] = []
        for tag in filter.includeTags {
            chips.append(Chip(id: "i" + tag, text: "#" + catalog.tagName(tag)) { $0.includeTags.removeAll { $0 == tag } })
        }
        for tag in filter.excludeTags {
            chips.append(Chip(id: "e" + tag, text: "不含 " + catalog.tagName(tag)) { $0.excludeTags.removeAll { $0 == tag } })
        }
        for name in filter.authors {
            chips.append(Chip(id: "a" + name, text: name) { $0.authors.removeAll { $0 == name } })
        }
        for name in filter.series {
            chips.append(Chip(id: "s" + name, text: "系列 " + name) { $0.series.removeAll { $0 == name } })
        }
        for list in filter.lists {
            chips.append(Chip(id: "l" + list, text: catalog.listName(list)) { $0.lists.removeAll { $0 == list } })
        }
        if filter.minScore > 0 {
            chips.append(Chip(id: "m", text: "\(Int(filter.minScore)) 星以上") { $0.minScore = 0 })
        }
        if filter.unratedOnly {
            chips.append(Chip(id: "u", text: "未评分") { $0.unratedOnly = false })
        }
        for value in filter.reading {
            let text = ComicFilter.readingOptions.first { $0.0 == value }?.1 ?? value
            chips.append(Chip(id: "r" + value, text: text) { $0.reading.removeAll { $0 == value } })
        }
        for value in filter.badges {
            let text = ComicFilter.badgeOptions.first { $0.0 == value }?.1 ?? value
            chips.append(Chip(id: "b" + value, text: text) { $0.badges.removeAll { $0 == value } })
        }
        return chips
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(chips) { chip in
                    Button {
                        var next = model.comics.filter
                        chip.remove(&next)
                        model.comics.apply(filter: next)
                    } label: {
                        HStack(spacing: 4) {
                            Text(chip.text).lineLimit(1)
                            Image(systemName: "xmark").font(.caption2.weight(.bold))
                        }
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.15), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
                Button("清空") { model.comics.apply(filter: ComicFilter()) }.font(.footnote)
            }
        }
        .scrollIndicators(.hidden)
    }
}

private struct ComicSelectionBar: View {
    let model: NativeModel

    var body: some View {
        let ids = Array(model.comics.selection)
        HStack(spacing: 0) {
            Button { model.sheet = .lists(ids, .comic) } label: { item("加入清单", "text.badge.plus") }
            Button { model.sheet = .tags(.batch(ids), .comic) } label: { item("打标签", "tag") }
            Button(role: .destructive) { model.confirmTrash(ids, content: .comic) } label: { item("回收站", "trash") }
                .foregroundStyle(.red)
        }
        .foregroundStyle(.primary)
        .disabled(ids.isEmpty)
        .padding(.vertical, 6)
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }

    private func item(_ title: String, _ icon: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon).font(.system(size: 18))
            Text(title).font(.caption2)
        }
        .frame(maxWidth: .infinity, minHeight: 48)
        .contentShape(.rect)
    }
}

/// 一组漫画卡片（本地库、清单、历史都用）
struct ComicGrid: View {
    let model: NativeModel
    let items: [ComicCard]
    let layout: CardLayout
    let zoom: Namespace.ID
    var selecting = false
    var onLast: (() -> Void)?

    var body: some View {
        if layout == .list {
            LazyVStack(spacing: 0) {
                ForEach(items) { card in
                    ComicCell(model: model, card: card, layout: layout, zoom: zoom, selecting: selecting)
                        .onAppear { if card.id == items.last?.id { onLast?() } }
                    Divider().padding(.leading, 92)
                }
            }
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: layout == .large ? 220 : layout.minimum - 20), spacing: 12, alignment: .top)],
                      spacing: layout == .small ? 12 : 18) {
                ForEach(items) { card in
                    ComicCell(model: model, card: card, layout: layout, zoom: zoom, selecting: selecting)
                        .onAppear { if card.id == items.last?.id { onLast?() } }
                }
            }
        }
    }
}

/// 菜单里改阅读状态：未读 / 在读 / 已读，现在的打勾
struct ReadingStatePicker: View {
    let current: ReadingState
    let change: (ReadingState) -> Void

    var body: some View {
        Picker("阅读状态", selection: Binding(get: { current }, set: { if $0 != current { change($0) } })) {
            ForEach(ReadingState.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        .pickerStyle(.inline)
    }
}

/// 详情页上的阅读状态标签，点开可以改
struct ReadingStateChip: View {
    let current: ReadingState
    let change: (ReadingState) -> Void

    var body: some View {
        Menu {
            ReadingStatePicker(current: current, change: change)
        } label: {
            HStack(spacing: 3) {
                Text(current.label)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(current.color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(current.color.opacity(0.14), in: .capsule)
        }
        .accessibilityLabel("阅读状态：\(current.label)")
    }
}

private struct ComicListContent: View {
    let model: NativeModel
    let list: ComicList
    let zoom: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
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
                    ContentUnavailableView(
                        list.keyword.isEmpty ? (list.filter.isEmpty ? "没有漫画" : "没有符合筛选的漫画") : "没有找到「\(list.keyword)」",
                        systemImage: "books.vertical"
                    )
                    .padding(.top, 40)
                }
            } else if list.loaded {
                Text(!list.filter.isEmpty || !list.keyword.isEmpty ? "找到 \(list.total) 本" : "共 \(list.total) 本")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            ComicGrid(model: model, items: list.items, layout: model.comics.layout, zoom: zoom, selecting: model.comics.selecting) {
                Task { await list.loadMore() }
            }
            if list.loaded, list.loading, list.hasMore, !ListPaging.paged {
                ProgressView().frame(maxWidth: .infinity)
            }
            if !list.items.isEmpty { PageBar(list: list) }
        }
    }
}

/// 一本漫画：点开详情，长按出菜单，多选时点了选中
struct ComicCell: View {
    let model: NativeModel
    let card: ComicCard
    let layout: CardLayout
    let zoom: Namespace.ID
    var selecting = false

    var body: some View {
        let state = model.comics
        let selected = state.selection.contains(card.id)
        let favorite = model.isFavorite(card.id, listIds: card.listIds, content: .comic)
        if selecting {
            Button {
                if selected { state.selection.remove(card.id) } else { state.selection.insert(card.id) }
            } label: {
                content(favorite)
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
            NavigationLink(value: NativeRoute.comic(card.id)) { content(favorite) }
                .buttonStyle(.plain)
                .matchedTransitionSource(id: card.id, in: zoom)
                .contextMenu { menu(favorite) }
        }
    }

    @ViewBuilder private func content(_ favorite: Bool) -> some View {
        switch layout {
        case .list: ComicRowView(card: card, favorite: favorite)
        default: ComicCardView(model: model, card: card, layout: layout, favorite: favorite)
        }
    }

    @ViewBuilder private func menu(_ favorite: Bool) -> some View {
        Button(card.readLabel, systemImage: "book") {
            model.openReader(card.id, page: card.hasProgress ? card.current : 1)
        }
        Button(favorite ? "取消收藏" : "收藏", systemImage: favorite ? "star.slash" : "star") {
            Task { await model.toggleFavorite(card.id, listIds: card.listIds, content: .comic) }
        }
        Button("加入清单", systemImage: "text.badge.plus") { model.sheet = .lists([card.id], .comic) }
        Button("编辑标签", systemImage: "tag") { model.sheet = .tags(.video(card.id), .comic) }
        Menu("阅读状态", systemImage: "book.closed") {
            ReadingStatePicker(current: card.reading) { state in Task { await model.setReading(card.id, state) } }
        }
        Button("多选", systemImage: "checkmark.circle") {
            model.comics.selecting = true
            model.comics.selection = [card.id]
        }
        Divider()
        Button("移入回收站", systemImage: "trash", role: .destructive) { model.confirmTrash([card.id], content: .comic) }
    }
}

struct ComicCardView: View {
    let model: NativeModel
    let card: ComicCard
    let layout: CardLayout
    let favorite: Bool

    private var compact: Bool { layout == .small }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            RemoteImage(card.cover, size: compact ? 360 : 640)
                .aspectRatio(card.aspect, contentMode: .fit)
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        CoverTag(text: card.reading.label, tint: card.reading.color.opacity(0.85))
                        if !card.platform.isEmpty, !compact { CoverTag(text: card.platform) }
                        if !card.localId.isEmpty { LocalTag() }
                    }
                    .padding(5)
                }
                .overlay(alignment: .topTrailing) {
                    if favorite {
                        Image(systemName: "star.fill").font(.caption).foregroundStyle(.yellow).shadow(radius: 2).padding(6)
                    }
                }
                .overlay(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 0) {
                        // 左下角版本标签，右下角评分
                        HStack(alignment: .bottom, spacing: 4) {
                            if !card.badges.isEmpty { CoverBadges(badges: card.badges, small: compact) }
                            if !card.language.isEmpty { LanguageTag(text: card.language) }
                            Spacer(minLength: 0)
                            CoverScore(composite: card.composite, score: card.score, compact: compact)
                        }
                        .padding(5)
                        if card.progress > 0 {
                            GeometryReader { geo in
                                Rectangle().fill(Color.accentColor).frame(width: geo.size.width * card.progress)
                            }
                            .frame(height: 3)
                        }
                    }
                }
                .clipShape(.rect(cornerRadius: compact ? 8 : 12, style: .continuous))
            Text(card.title)
                .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !compact {
                HStack(spacing: 6) {
                    Text(card.author.isEmpty ? "未知作者" : card.author)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if !card.added.isEmpty {
                        Label(card.added, systemImage: "clock").labelStyle(TightLabel()).foregroundStyle(.tertiary)
                    }
                }
                .font(.caption)
                HStack(spacing: 4) {
                    Text(card.pagesText)
                    if !card.progressText.isEmpty {
                        Text("·")
                        Text(card.progressText).foregroundStyle(card.reading == .read ? Color.green : Color.accentColor)
                    }
                    Spacer(minLength: 0)
                    if let source = card.source {
                        Link(destination: source) { Image(systemName: "arrow.up.right.square") }
                            .accessibilityLabel("在 \(sourceSite(source, video: false)) 打开")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                if !card.uploaded.isEmpty {
                    Text("上传 " + card.uploaded).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if layout == .large {
                Button {
                    model.openReader(card.id, page: card.hasProgress ? card.current : 1)
                } label: {
                    Label(card.readLabel, systemImage: "play.fill")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
            }
        }
        .contentShape(.rect)
    }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 2) {
            configuration.icon.font(.system(size: 9))
            configuration.title
        }
    }
}

struct ComicRowView: View {
    let card: ComicCard
    let favorite: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RemoteImage(card.cover, size: 360)
                .frame(width: 72, height: 72 / max(0.4, card.aspect))
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if favorite { Image(systemName: "star.fill").font(.caption2).foregroundStyle(.yellow) }
                    Text(card.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                }
                Text(card.author.isEmpty ? "未知作者" : card.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                HStack(spacing: 6) {
                    Text(card.reading.label).foregroundStyle(card.reading.color)
                    Text(card.pagesText)
                    if !card.progressText.isEmpty { Text(card.progressText) }
                    if let composite = card.composite { Text("综合 " + String(format: "%.2f", composite.score)) }
                    if card.score > 0 { Text("★ " + Format.score(card.score)) }
                }
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .lineLimit(1)
                if !card.badges.isEmpty || !card.language.isEmpty || !card.localId.isEmpty {
                    HStack(spacing: 4) {
                        if !card.localId.isEmpty { LocalTag() }
                        if !card.language.isEmpty { LanguageTag(text: card.language) }
                        ForEach(card.badges, id: \.self) { NameBadge(text: $0, small: true) }
                    }
                }
                if !card.uploaded.isEmpty {
                    Text("上传 " + card.uploaded).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
    }
}

// ---------- 筛选

struct ComicFilterSheet: View {
    let model: NativeModel
    @State private var draft: ComicFilter
    @Environment(\.dismiss) private var dismiss

    init(model: NativeModel) {
        self.model = model
        _draft = State(initialValue: model.comics.filter)
    }

    var body: some View {
        let catalog = model.comicCatalog
        let state = model.comics
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        TagFilterList(tags: catalog.tags, include: $draft.includeTags, exclude: $draft.excludeTags)
                    } label: {
                        LabeledContent("标签", value: summary(draft.includeTags.count + draft.excludeTags.count))
                    }
                    NavigationLink {
                        MultiPick(title: "作者", options: catalog.actors.map { PickOption(id: $0, label: $0) }, selection: $draft.authors)
                    } label: {
                        LabeledContent("作者", value: summary(draft.authors.count))
                    }
                    NavigationLink {
                        MultiPick(title: "系列", options: state.series.map { PickOption(id: $0.0, label: $0.0, detail: "\($0.1)") },
                                  selection: $draft.series)
                    } label: {
                        LabeledContent("系列", value: summary(draft.series.count))
                    }
                    NavigationLink {
                        MultiPick(title: "清单", options: catalog.lists.map { PickOption(id: $0.id, label: $0.name, detail: "\($0.count)") },
                                  selection: $draft.lists)
                    } label: {
                        LabeledContent("清单", value: summary(draft.lists.count))
                    }
                }
                Section {
                    ChoiceRow(title: "阅读状态", options: ComicFilter.readingOptions.map { ($0.0, label($0.1, state.readingCounts[$0.0])) },
                              selection: $draft.reading)
                    ChoiceRow(title: "版本标记", options: ComicFilter.badgeOptions.map { ($0.0, label($0.1, state.badgeCounts[$0.0])) },
                              selection: $draft.badges)
                }
                Section("评分") {
                    Picker("最低评分", selection: $draft.minScore) {
                        Text("不限").tag(0.0)
                        ForEach(1...5, id: \.self) { Text("\($0) 星以上").tag(Double($0)) }
                    }
                    Toggle("只看没评分的", isOn: $draft.unratedOnly)
                }
            }
            .navigationTitle("筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("重置") { draft = ComicFilter() }.disabled(draft.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if draft != model.comics.filter { model.comics.apply(filter: draft) }
                        dismiss()
                    }
                }
            }
        }
        .task {
            await catalog.loadTags()
            await catalog.loadLists()
        }
    }

    private func summary(_ count: Int) -> String { count > 0 ? "已选 \(count)" : "不限" }
    private func label(_ text: String, _ count: Int?) -> String { count.map { "\(text) \($0)" } ?? text }
}

// ---------- 小图：省流量

/// 详情页那张封面：电脑缩好的（640 宽）。没有缩略图（网上的封面）是 nil
func coverThumbnail(_ item: JSON, api: Api) -> URL? {
    let thumb = item.str("cover_thumbnail_url")
    return thumb.isEmpty ? nil : api.url(thumb.replacingOccurrences(of: "w=360", with: "w=640"))
}

/// 漫画某一页的小图：电脑上的页面图要小图，别的网站的没有小图，用原地址
func pageThumbnail(_ url: URL) -> URL {
    let text = url.absoluteString
    guard text.contains("/v1/comic/image?") || text.contains("/v1/recommendation/cache/image?"), !text.contains("thumb=") else { return url }
    return URL(string: text + "&thumb=1") ?? url
}
