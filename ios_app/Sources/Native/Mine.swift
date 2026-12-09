import SwiftUI

// ---------- 「我的」：统计、历史、清单、标签、回收站、任务、设置

struct MineView: View {
    @Bindable var model: NativeModel
    @Namespace private var zoom

    var body: some View {
        NavigationStack(path: $model.minePath) {
            MineHome(model: model)
                .navigationDestination(for: NativeRoute.self) { RouteView(model: model, route: $0, zoom: zoom) }
        }
        .nativeSheets(model, active: model.overlayRoot == nil && model.shownPage == .mine)
        .onChange(of: model.minePath.isEmpty) { _, empty in
            if empty { model.release() }
        }
    }
}

private struct StatTile: Identifiable {
    let id: String
    let icon: String
    let label: String
    let value: String
    let route: NativeRoute?
}

private struct MineHome: View {
    let model: NativeModel
    @State private var total: Int?
    @State private var history: Int?
    @State private var trash: Int?
    @State private var tasks = 0

    private var content: ContentKind { model.mode == "video" ? .video : .comic }

    var body: some View {
        let catalog = model.catalogFor(content)
        List {
            Section {
                Picker("内容", selection: Binding(get: { content }, set: { model.emit?("mode.set", ["mode": $0.rawValue]) })) {
                    Text("漫画").tag(ContentKind.comic)
                    Text("视频").tag(ContentKind.video)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            Section {
                // 一个列表行里放多个按钮时，点哪都会触发全部按钮，所以每个卡片用 borderless 按钮自己跳
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(tiles(catalog)) { tile in
                        Button { open(tile) } label: { tileView(tile) }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("\(tile.label) \(tile.value)")
                    }
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }
            Section {
                NavigationLink(value: NativeRoute.page(.imports(content))) {
                    row("导入\(content.noun)", "square.and.arrow.down", detail: "本地导入 · 文件夹同步 · ID 导入", chevron: false)
                }
                NavigationLink(value: NativeRoute.page(.tasks)) {
                    LabeledContent {
                        if tasks > 0 { Text("\(tasks)").monospacedDigit() }
                    } label: {
                        Label("任务中心", systemImage: "clock")
                    }
                }
            }
            Section {
                NavigationLink(value: NativeRoute.page(.organize(content))) {
                    row("数据库整理", "wand.and.stars", detail: "修复封面、查重、补全信息", chevron: false)
                }
                NavigationLink(value: NativeRoute.page(.storage)) {
                    row("存储管理", "internaldrive", detail: "占用空间、清理缓存、大文件排行", chevron: false)
                }
            }
            Section {
                NavigationLink(value: NativeRoute.page(.settings)) { Label("系统设置", systemImage: "gearshape") }
                Button { model.switchServer?() } label: {
                    row("切换电脑", "arrow.left.arrow.right", detail: model.api.server.address)
                }
            }
            Section {
                VStack(spacing: 4) {
                    Text("版本 \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                    Text("© 2026 Ultimate")
                    Text("个人漫画电影内容管理小工具，为避免隐私泄露，禁止部署在公网")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
        }
        .contentMargins(.bottom, 90, for: .scrollContent)
        .navigationTitle("我的")
        .refreshable { await load() }
        .task(id: content) { await load() }
        .onChange(of: model.revision) { Task { await load() } }
    }

    private func tiles(_ catalog: Catalog) -> [StatTile] {
        let favorite = catalog.favoriteList
        func text(_ value: Int?) -> String { value.map(String.init) ?? "—" }
        return [
            StatTile(id: "count", icon: content == .video ? "film" : "books.vertical", label: "内容", value: text(total), route: nil),
            StatTile(id: "history", icon: "clock.arrow.circlepath", label: "历史", value: text(history), route: .page(.history(content))),
            StatTile(id: "tags", icon: "tag", label: "标签", value: "\(catalog.tags.count)", route: .page(.tags(content))),
            StatTile(id: "lists", icon: "list.bullet.rectangle", label: "清单", value: "\(catalog.lists.count)", route: .page(.lists(content))),
            StatTile(id: "favorites", icon: "star", label: "收藏", value: favorite.map { "\($0.count)" } ?? "—",
                     route: favorite.map { NativeRoute.list($0.id, content) } ?? .page(.lists(content))),
            StatTile(id: "trash", icon: "trash", label: "回收站", value: text(trash), route: .page(.trash(content)))
        ]
    }

    private func open(_ tile: StatTile) {
        if let route = tile.route {
            model.minePath.append(route)
        } else {
            model.emit?("navigate", ["path": "/library"])
        }
    }

    /// 六个卡片一样大：图标、数字、名称各占固定高度
    private func tileView(_ tile: StatTile) -> some View {
        VStack(spacing: 4) {
            Image(systemName: tile.icon)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .frame(height: 22)
            Text(tile.value)
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .frame(height: 26)
            Text(tile.label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .frame(height: 16)
        }
        .frame(maxWidth: .infinity, minHeight: 92)
        .background(Color(.secondarySystemGroupedBackground), in: .rect(cornerRadius: 16, style: .continuous))
        .contentShape(.rect(cornerRadius: 16, style: .continuous))
    }

    private func row(_ title: String, _ icon: String, detail: String, chevron: Bool = true) -> some View {
        HStack {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).foregroundStyle(.primary)
                    if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
            } icon: {
                Image(systemName: icon)
            }
            Spacer()
            if chevron {
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .contentShape(.rect)
    }

    private func load() async {
        let api = model.api
        let raw = content.rawValue
        let catalog = model.catalogFor(content)
        let list = try? await api.object("/v1/\(raw)/list", [("paginate", "1"), ("page", "1"), ("page_size", "1"), ("summary", "1")])
        total = list?.int("total")
        let visited = try? await api.object("/v1/history/list", [("content_type", raw)])
        history = visited?.int("total")
        let trashed = try? await api.call("/v1/\(raw)/trash/list")
        trash = (trashed as? [Any])?.count
        let running = try? await api.object("/v1/comic/import/tasks")
        tasks = running?.list("tasks").filter { ["pending", "processing"].contains($0.str("status")) }.count ?? 0
        await catalog.loadTags(force: true)
        await catalog.loadLists(force: true)
    }
}

/// 「我的」里点进去的页面
struct MinePageView: View {
    let model: NativeModel
    let page: MinePage
    let zoom: Namespace.ID

    var body: some View {
        switch page {
        case .history(let content): HistoryPage(model: model, content: content, zoom: zoom)
        case .lists(let content): ListsPage(model: model, content: content)
        case .tags(let content): TagsPage(model: model, content: content)
        case .trash(let content): TrashPage(model: model, content: content)
        case .tasks: TasksPage(model: model)
        case .settings: SettingsPage(model: model)
        case .organize(let content): OrganizePage(model: model, content: content)
        case .storage: StoragePage(model: model)
        case .imports(let content): ImportCenterPage(model: model, content: content)
        }
    }
}

/// 视频或漫画的一行（历史、回收站）
private struct ItemRow: View {
    let model: NativeModel
    let item: JSON
    let content: ContentKind

    var body: some View {
        if content == .video {
            let card = VideoCard(item, api: model.api)
            VideoRowView(card: card, favorite: model.isFavorite(card.id, listIds: card.listIds))
        } else {
            let card = ComicCard(item, api: model.api)
            ComicRowView(card: card, favorite: model.isFavorite(card.id, listIds: card.listIds, content: .comic))
        }
    }
}

// ---------- 历史

private struct HistoryPage: View {
    let model: NativeModel
    let content: ContentKind
    let zoom: Namespace.ID
    @State private var items: [JSON] = []
    @State private var loaded = false
    @State private var error = ""

    var body: some View {
        let groups = Dictionary(grouping: items) { Format.day($0.str("visited_at")) }
        let days = groups.keys.sorted(by: >)
        List {
            ForEach(days, id: \.self) { day in
                Section(day.isEmpty ? "更早" : label(day)) {
                    ForEach(groups[day] ?? [], id: \.id) { item in
                        NavigationLink(value: content == .video ? NativeRoute.video(item.str("id")) : NativeRoute.comic(item.str("id"))) {
                            ItemRow(model: model, item: item, content: content)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if !loaded {
                ProgressView()
            } else if !error.isEmpty {
                ContentUnavailableView("没有取到历史", systemImage: "wifi.exclamationmark", description: Text(error))
            } else if items.isEmpty {
                ContentUnavailableView("还没有浏览记录", systemImage: "clock")
            }
        }
        .navigationTitle(content == .video ? "看过的视频" : "读过的漫画")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await load() }
        .task { await load() }
    }

    private func label(_ day: String) -> String {
        let today = Format.day(ISO8601DateFormatter.string(from: .now, timeZone: .current, formatOptions: [.withFullDate]))
        if day == today { return "今天" }
        return day
    }

    private func load() async {
        do {
            let data = try await model.api.object("/v1/history/list", [("content_type", content.rawValue)])
            items = data.list("items")
            error = ""
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }
}

private extension Dictionary where Key == String, Value == Any {
    var id: String { str("id") }
}

// ---------- 清单

private struct ListsPage: View {
    let model: NativeModel
    let content: ContentKind
    @State private var naming = false
    @State private var editing: ListItem?
    @State private var name = ""
    @State private var deleting: ListItem?

    var body: some View {
        let catalog = model.catalogFor(content)
        List {
            ForEach(catalog.lists) { list in
                NavigationLink(value: NativeRoute.list(list.id, content)) {
                    HStack {
                        Image(systemName: list.isDefault ? "star.fill" : "list.bullet.rectangle")
                            .foregroundStyle(list.isDefault ? Color.yellow : Color.accentColor)
                            .frame(width: 26)
                        Text(list.isDefault ? "收藏" : list.name)
                        Spacer()
                        Text("\(list.count)").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .swipeActions {
                    if !list.isDefault {
                        Button("删除", role: .destructive) { deleting = list }
                        Button("改名") {
                            name = list.name
                            editing = list
                        }
                        .tint(.orange)
                    }
                }
            }
        }
        .navigationTitle(content == .video ? "视频清单" : "漫画清单")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button("新建", systemImage: "plus") {
                name = ""
                naming = true
            }
        }
        .alert("新建清单", isPresented: $naming) {
            TextField("名字", text: $name)
            Button("取消", role: .cancel) {}
            Button("新建") {
                let text = name.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { return }
                Task { await act { try await catalog.createList(text) } }
            }
        }
        .alert("改名", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { list in
            TextField("名字", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let text = name.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { return }
                Task {
                    await act {
                        _ = try await model.api.call("/v1/list/edit", method: "PUT", body: ["list_id": list.id, "list_name": text, "desc": ""])
                    }
                }
            }
        }
        .confirmationDialog("删除清单「\(deleting?.name ?? "")」？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { list in
            Button("删除清单", role: .destructive) {
                Task { await act { _ = try await model.api.call("/v1/list/delete", [("list_id", list.id)], method: "DELETE") } }
            }
        } message: { _ in
            Text("只删除清单，里面的\(content.noun)不会删除。")
        }
        .refreshable { await catalog.loadLists(force: true) }
        .task { await catalog.loadLists(force: true) }
    }

    private func act(_ work: () async throws -> Void) async {
        do {
            try await work()
            await model.catalogFor(content).loadLists(force: true)
            model.revision += 1
        } catch {
            model.toast.show(error.localizedDescription)
        }
    }
}

/// 一个清单里的视频 / 漫画
struct ListDetailPage: View {
    let model: NativeModel
    let id: String
    let content: ContentKind
    let zoom: Namespace.ID
    @State private var items: [JSON] = []
    @State private var name = ""
    @State private var loaded = false
    @State private var error = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if loaded, !items.isEmpty {
                    Text("共 \(items.count) 个").font(.footnote).foregroundStyle(.secondary)
                }
                if content == .comic {
                    let cards = items.map { ComicCard($0, api: model.api) }
                    ComicGrid(model: model, items: cards, layout: .medium, zoom: zoom)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 12, alignment: .top)], spacing: 18) {
                        ForEach(items.map { VideoCard($0, api: model.api) }) { card in
                            NavigationLink(value: NativeRoute.video(card.id)) {
                                VideoCardView(card: card, favorite: model.isFavorite(card.id, listIds: card.listIds), toast: model.toast)
                            }
                            .buttonStyle(.plain)
                            .matchedTransitionSource(id: card.id, in: zoom)
                            .contextMenu { remove(card.id) }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 32)
        }
        .overlay {
            if !loaded {
                ProgressView()
            } else if !error.isEmpty {
                ContentUnavailableView("没有取到清单", systemImage: "wifi.exclamationmark", description: Text(error))
            } else if items.isEmpty {
                ContentUnavailableView("清单是空的", systemImage: "tray")
            }
        }
        .background(Color(.systemBackground))
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !items.isEmpty {
                Button("在本地库里看", systemImage: "line.3.horizontal.decrease.circle") {
                    if content == .video {
                        model.showLibrary(VideoFilter(lists: [id]))
                    } else {
                        model.showComics(ComicFilter(lists: [id]))
                    }
                }
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .onChange(of: model.revision) { Task { await load() } }
    }

    private var title: String {
        let list = model.catalogFor(content).lists.first { $0.id == id }
        if list?.isDefault == true { return "收藏" }
        return name.isEmpty ? (list?.name ?? "清单") : name
    }

    @ViewBuilder private func remove(_ item: String) -> some View {
        Button("移出清单", systemImage: "minus.circle", role: .destructive) {
            Task {
                do {
                    try await model.catalogFor(content).removeFromList(id, videos: [item])
                    items.removeAll { $0.str("id") == item }
                    model.revision += 1
                } catch {
                    model.toast.show(error.localizedDescription)
                }
            }
        }
    }

    private func load() async {
        do {
            let data = try await model.api.object("/v1/list/detail", [("list_id", id)])
            items = data.list(content == .video ? "videos" : "comics")
            name = data.str("name")
            error = ""
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }
}

// ---------- 标签

private struct TagsPage: View {
    let model: NativeModel
    let content: ContentKind
    @State private var search = ""
    @State private var editing: TagItem?
    @State private var name = ""
    @State private var deleting: TagItem?

    var body: some View {
        let catalog = model.catalogFor(content)
        let text = search.trimmingCharacters(in: .whitespaces)
        let shown = text.isEmpty ? catalog.tags : catalog.tags.filter { $0.name.localizedCaseInsensitiveContains(text) }
        List {
            if !text.isEmpty, !catalog.tags.contains(where: { $0.name == text }) {
                Button("新建标签「\(text)」", systemImage: "plus") {
                    Task {
                        do {
                            _ = try await catalog.createTag(text)
                            search = ""
                            await catalog.loadTags(force: true)
                        } catch {
                            model.toast.show(error.localizedDescription)
                        }
                    }
                }
            }
            ForEach(shown) { tag in
                Button { open(tag) } label: {
                    HStack {
                        Text("#" + tag.name).foregroundStyle(.primary)
                        Spacer()
                        Text("\(tag.count)").foregroundStyle(.secondary).monospacedDigit()
                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                }
                .swipeActions {
                    Button("删除", role: .destructive) { deleting = tag }
                    Button("改名") {
                        name = tag.name
                        editing = tag
                    }
                    .tint(.orange)
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索或新建标签")
        .navigationTitle(content == .video ? "视频标签" : "漫画标签")
        .navigationBarTitleDisplayMode(.inline)
        .alert("改名", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { tag in
            TextField("名字", text: $name)
            Button("取消", role: .cancel) {}
            Button("保存") {
                let text = name.trimmingCharacters(in: .whitespaces)
                guard !text.isEmpty else { return }
                Task { await act { _ = try await model.api.call("/v1/tag/edit", method: "PUT", body: ["tag_id": tag.id, "tag_name": text]) } }
            }
        }
        .confirmationDialog("删除标签「\(deleting?.name ?? "")」？", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { tag in
            Button("删除标签", role: .destructive) {
                Task { await act { _ = try await model.api.call("/v1/tag/delete", method: "DELETE", body: ["tag_id": tag.id]) } }
            }
        } message: { tag in
            Text("\(tag.count) 个\(content.noun)会去掉这个标签，\(content.noun)本身不会删除。")
        }
        .refreshable { await catalog.loadTags(force: true) }
        .task { await catalog.loadTags(force: true) }
    }

    private func open(_ tag: TagItem) {
        if content == .video {
            model.showLibrary(VideoFilter(includeTags: [tag.id]))
        } else {
            model.showComics(ComicFilter(includeTags: [tag.id]))
        }
    }

    private func act(_ work: () async throws -> Void) async {
        do {
            try await work()
            await model.catalogFor(content).loadTags(force: true)
            model.revision += 1
        } catch {
            model.toast.show(error.localizedDescription)
        }
    }
}

// ---------- 回收站

private struct TrashPage: View {
    let model: NativeModel
    let content: ContentKind
    @State private var items: [JSON] = []
    @State private var loaded = false
    @State private var purging: [String] = []

    var body: some View {
        List {
            if !items.isEmpty {
                Section {
                    ForEach(items, id: \.id) { item in
                        ItemRow(model: model, item: item, content: content)
                            .swipeActions(edge: .leading) {
                                Button("恢复") { Task { await restore([item.str("id")]) } }.tint(.green)
                            }
                            .swipeActions {
                                Button("彻底删除", role: .destructive) { purging = [item.str("id")] }
                            }
                            .contextMenu {
                                Button("恢复", systemImage: "arrow.uturn.backward") { Task { await restore([item.str("id")]) } }
                                Button("彻底删除", systemImage: "trash", role: .destructive) { purging = [item.str("id")] }
                            }
                    }
                } footer: {
                    Text("左滑恢复，右滑彻底删除。")
                }
            }
        }
        .listStyle(.plain)
        .overlay {
            if !loaded {
                ProgressView()
            } else if items.isEmpty {
                ContentUnavailableView("回收站是空的", systemImage: "trash")
            }
        }
        .navigationTitle(content == .video ? "视频回收站" : "漫画回收站")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !items.isEmpty {
                Menu {
                    Button("全部恢复", systemImage: "arrow.uturn.backward") { Task { await restore(items.map { $0.str("id") }) } }
                    Button("清空回收站", systemImage: "trash", role: .destructive) { purging = items.map { $0.str("id") } }
                } label: {
                    Image(systemName: "ellipsis")
                }
            }
        }
        .confirmationDialog(purging.count > 1 ? "彻底删除这 \(purging.count) 个\(content.noun)？" : "彻底删除？",
                            isPresented: Binding(get: { !purging.isEmpty }, set: { if !$0 { purging = [] } }), titleVisibility: .visible) {
            Button("彻底删除", role: .destructive) {
                let ids = purging
                Task { await purge(ids) }
            }
        } message: {
            Text("会从库里删掉，库内存储的文件也会删除，不能恢复。")
        }
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        items = (try? await model.api.call("/v1/\(content.rawValue)/trash/list")) as? [JSON] ?? []
        loaded = true
    }

    private func restore(_ ids: [String]) async {
        do {
            if ids.count == 1 {
                _ = try await model.api.call("/v1/\(content.rawValue)/trash/restore", method: "PUT", body: [content.idKey: ids[0]])
            } else {
                _ = try await model.api.call("/v1/\(content.rawValue)/trash/batch-restore", method: "PUT", body: [content.idsKey: ids])
            }
            model.toast.show("已恢复")
            model.revision += 1
            if content == .video { model.library.refresh() } else { model.comics.refresh() }
        } catch {
            model.toast.show(error.localizedDescription)
        }
        await load()
    }

    private func purge(_ ids: [String]) async {
        do {
            if ids.count == 1 {
                _ = try await model.api.call("/v1/\(content.rawValue)/trash/delete", method: "DELETE", body: [content.idKey: ids[0]])
            } else {
                _ = try await model.api.call("/v1/\(content.rawValue)/trash/batch-delete", method: "DELETE", body: [content.idsKey: ids])
            }
            model.toast.show("已彻底删除")
        } catch {
            model.toast.show(error.localizedDescription)
        }
        await load()
    }
}

// ---------- 任务中心

private struct TasksPage: View {
    let model: NativeModel
    @State private var tasks: [JSON] = []
    @State private var loaded = false
    @State private var clearing = false

    private static let labels = ["pending": "排队中", "processing": "进行中", "completed": "已完成", "failed": "失败", "cancelled": "已取消"]

    var body: some View {
        List {
            ForEach(tasks, id: \.taskId) { task in
                let status = task.str("status")
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(task.str("title").isEmpty ? "导入任务" : task.str("title")).font(.subheadline.weight(.semibold)).lineLimit(2)
                        Spacer()
                        Text(Self.labels[status] ?? status).font(.caption.weight(.semibold)).foregroundStyle(color(status))
                    }
                    if status == "processing" || status == "pending" {
                        ProgressView(value: min(1, max(0, task.num("progress") / 100)))
                    }
                    let message = status == "failed" ? task.str("error_msg") : task.str("message")
                    if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                    Text(Format.day(task.str(task.str("complete_time").isEmpty ? "create_time" : "complete_time")))
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                .padding(.vertical, 4)
                .swipeActions {
                    if status == "processing" || status == "pending" {
                        Button("取消", role: .destructive) { Task { await cancel(task.taskId) } }
                    }
                }
            }
        }
        .overlay {
            if !loaded {
                ProgressView()
            } else if tasks.isEmpty {
                ContentUnavailableView("没有任务", systemImage: "checklist", description: Text("导入、下载等在电脑后台做的事会显示在这里。"))
            }
        }
        .navigationTitle("任务中心")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if tasks.contains(where: { !["pending", "processing"].contains($0.str("status")) }) {
                Button("清除已结束") { clearing = true }
            }
        }
        .confirmationDialog("清除已结束的任务记录？", isPresented: $clearing, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                Task {
                    _ = try? await model.api.call("/v1/comic/import/tasks/clear", method: "POST", body: ["keep_count": 0])
                    await load()
                }
            }
        }
        .refreshable { await load() }
        .task {
            // 有进行中的任务就每两秒刷新一次
            while !Task.isCancelled {
                await load()
                let active = tasks.contains { ["pending", "processing"].contains($0.str("status")) }
                try? await Task.sleep(for: .seconds(active ? 2 : 10))
            }
        }
    }

    private func color(_ status: String) -> Color {
        switch status {
        case "completed": .green
        case "failed": .red
        case "processing": .blue
        default: .secondary
        }
    }

    private func load() async {
        if let data = try? await model.api.object("/v1/comic/import/tasks") { tasks = data.list("tasks") }
        loaded = true
    }

    private func cancel(_ id: String) async {
        do {
            _ = try await model.api.call("/v1/comic/import/task/\(id)/cancel", method: "POST", body: [:])
            model.toast.show("已取消")
        } catch {
            model.toast.show(error.localizedDescription)
        }
        await load()
    }
}

private extension Dictionary where Key == String, Value == Any {
    var taskId: String { str("task_id") }
}

// ---------- 设置

private struct SettingsPage: View {
    let model: NativeModel
    @State private var config: JSON = [:]
    @State private var loaded = false
    @State private var previewCount = 10
    @State private var debug = false
    @State private var semantic = false
    @State private var system: JSON = [:]

    var body: some View {
        Form {
            Section {
                Picker("界面主题", selection: Binding(get: { model.prefs.theme }, set: { model.setPref(theme: $0) })) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                    Text("护眼").tag("sepia")
                }
                Toggle("悬浮切换按钮", isOn: Binding(get: { model.prefs.floating }, set: { model.setPref(floating: $0) }))
            } header: {
                Text("显示")
            } footer: {
                Text("悬浮按钮点一下切换漫画 / 视频，可以拖着贴边放。这两项只保存在这台手机上。")
            }
            Section {
                Stepper("视频预览图 \(previewCount) 张", value: $previewCount, in: 1...60)
                    .onChange(of: previewCount) { _, value in
                        guard loaded else { return }
                        save(["video_preview_count": value])
                    }
            } header: {
                Text("列表与内容")
            } footer: {
                Text("打开视频详情页时截几张，已经截好的不变。")
            }
            Section {
                Toggle("语义检索", isOn: $semantic)
                    .onChange(of: semantic) { _, value in
                        guard loaded else { return }
                        save(["search_engine": value ? "semantic" : "catalog"])
                    }
            } header: {
                Text("检索方式")
            } footer: {
                Text("开启后本地库搜关键词改用语义索引排序；关闭时用默认的索引查询。")
            }
            Section {
                Toggle("详细日志", isOn: $debug)
                    .onChange(of: debug) { _, value in
                        guard loaded else { return }
                        save(["debug_mode": value])
                    }
            } header: {
                Text("诊断")
            } footer: {
                Text("开启后记录更完整的诊断日志；关闭时保留错误和重要操作日志。")
            }
            Section("电脑") {
                LabeledContent("地址", value: model.api.server.address)
                let runtime = system.obj("runtime")
                if !runtime.isEmpty {
                    LabeledContent("运行模式", value: runtime.str("runtime_profile"))
                    LabeledContent("第三方平台", value: runtime.bool("third_party_enabled") ? "已启用" : "未启用")
                }
                if !system.str("current_runtime_data_dir").isEmpty {
                    LabeledContent("数据目录") {
                        Text(system.str("current_runtime_data_dir")).font(.footnote).textSelection(.enabled)
                    }
                }
            }
        }
        .navigationTitle("系统设置")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if let data = try? await model.api.object("/v1/config") {
                config = data
                previewCount = max(1, data.int("video_preview_count"))
                debug = data.bool("debug_mode")
                semantic = data.str("search_engine").lowercased() == "semantic"
            }
            system = (try? await model.api.object("/v1/config/system")) ?? [:]
            // 等上面的赋值触发完 onChange 再开始保存
            try? await Task.sleep(for: .milliseconds(100))
            loaded = true
        }
    }

    private func save(_ body: JSON) {
        Task {
            do {
                _ = try await model.api.call("/v1/config", method: "PUT", body: body)
            } catch {
                model.toast.show(error.localizedDescription)
            }
        }
    }
}
