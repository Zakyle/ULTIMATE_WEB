import SwiftUI

/// 视频本地库：首页 → 文件夹 → 视频详情，系统的导航和侧滑返回。
struct VideoLibraryView: View {
    @Bindable var model: NativeModel
    @Namespace private var zoom

    var body: some View {
        NavigationStack(path: $model.libraryPath) {
            LibraryHome(model: model, zoom: zoom)
                .navigationDestination(for: NativeRoute.self) { RouteView(model: model, route: $0, zoom: zoom) }
        }
        // 详情盖在网页上时由它弹面板，这里不弹，免得弹两次
        .nativeSheets(model, active: model.overlayRoot == nil && model.shownPage == .video)
        .onChange(of: model.libraryPath.isEmpty) { _, empty in
            if empty { model.release() }
        }
    }
}

/// 网页里点开的视频详情，盖在网页上
struct NativeOverlay: View {
    @Bindable var model: NativeModel
    let root: NativeRoute
    @Namespace private var zoom

    var body: some View {
        NavigationStack(path: $model.overlayPath) {
            RouteView(model: model, route: root, zoom: zoom)
                .navigationBarBackButtonHidden()
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button { close() } label: { Image(systemName: "chevron.left") }
                            .accessibilityLabel("返回")
                    }
                }
                .navigationDestination(for: NativeRoute.self) { RouteView(model: model, route: $0, zoom: zoom) }
        }
        .nativeSheets(model, active: true)
        // 第一页没有系统的侧滑返回，自己补一个
        .simultaneousGesture(
            DragGesture(minimumDistance: 20).onEnded { value in
                if model.overlayPath.isEmpty, value.startLocation.x < 36, value.translation.width > 90 { close() }
            }
        )
    }

    private func close() {
        withAnimation(.smooth(duration: 0.3)) { model.closeOverlay() }
    }
}

struct RouteView: View {
    let model: NativeModel
    let route: NativeRoute
    let zoom: Namespace.ID

    var body: some View {
        switch route {
        case .folder(let path):
            FolderPage(model: model, path: path, zoom: zoom)
        case .video(let id):
            VideoDetailPage(model: model, id: id)
                .navigationTransition(.zoom(sourceID: id, in: zoom))
        case .comic(let id):
            ComicDetailPage(model: model, id: id)
                .navigationTransition(.zoom(sourceID: id, in: zoom))
        case .page(let page):
            MinePageView(model: model, page: page, zoom: zoom)
        case .list(let id, let content):
            ListDetailPage(model: model, id: id, content: content, zoom: zoom)
        case .preview(let id, let content):
            PreviewDetailPage(model: model, id: id, content: content)
                .navigationTransition(.zoom(sourceID: id, in: zoom))
        case .creator(let name, let content):
            CreatorPage(model: model, name: name, content: content)
        case .previewLibrary:
            PreviewHome(model: model, zoom: zoom)
        case .search:
            SearchPage(model: model)
        }
    }
}

// ---------- 首页

private struct LibraryHome: View {
    let model: NativeModel
    let zoom: Namespace.ID

    @State private var position = ScrollPosition(edge: .top)

    var body: some View {
        @Bindable var state = model.library
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Picker("类型", selection: $state.kind) {
                    ForEach(VideoKind.allCases) { kind in
                        Text(label(kind, state.list.kindCounts)).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                if state.missingCount > 0, !state.missingDismissed, !state.selecting {
                    MissingBanner(model: model)
                }
                if !state.filter.isEmpty {
                    FilterChips(model: model)
                }
                ListContent(model: model, list: state.list, zoom: zoom)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, state.selecting ? 24 : 96)
        }
        .scrollPosition($position)
        .onChange(of: state.list.page) { old, _ in
            // 分页模式换页后回到顶部
            if ListPaging.paged, old > 0 { withAnimation { position.scrollTo(edge: .top) } }
        }
        .pageBackground()
        .navigationTitle(state.selecting ? "已选 \(state.selection.count) 个" : "本地库")
        .navigationBarTitleDisplayMode(state.selecting ? .inline : .automatic)
        // 搜索框放在标题下面，不和底部导航栏挤在一起
        .searchable(text: $state.keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索标题、番号、演员")
        .task(id: state.keyword) {
            // 停下来再搜，不用每打一个字就请求
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            if state.keyword.trimmingCharacters(in: .whitespaces) != state.list.keyword { state.refresh() }
        }
        .refreshable {
            await state.list.reload()
            await model.catalog.loadLists(force: true)
        }
        .task {
            if !state.list.loaded, !state.list.loading { await state.list.reload() }
            await model.catalog.loadLists()
            if let data = try? await model.catalog.missing(refresh: false) { state.missingCount = data.int("count") }
        }
        .toolbar { toolbar }
        .safeAreaInset(edge: .bottom) {
            if state.selecting { SelectionBar(model: model) }
        }
        .animation(.snappy(duration: 0.25), value: state.selecting)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        let state = model.library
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
                Button { model.sheet = .filter } label: {
                    Image(systemName: state.filter.isEmpty ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityLabel(state.filter.isEmpty ? "筛选" : "筛选，已选 \(state.filter.count) 项")
            }
            ToolbarItem(placement: .topBarTrailing) {
                LibraryMenu(model: model)
            }
        }
    }

    private func label(_ kind: VideoKind, _ counts: [String: Int]) -> String {
        let count = kind == .all ? counts.values.reduce(0, +) : counts[kind.rawValue] ?? 0
        return count > 0 ? "\(kind.label) \(count)" : kind.label
    }
}

private struct LibraryMenu: View {
    let model: NativeModel

    var body: some View {
        @Bindable var state = model.library
        Menu {
            Picker("显示", selection: $state.layout) {
                ForEach(CardLayout.allCases) { Label($0.label, systemImage: $0.icon).tag($0) }
            }
            .pickerStyle(.palette)
            Menu("排序：" + state.sort.label, systemImage: "arrow.up.arrow.down") {
                Picker("排序", selection: $state.sort) {
                    ForEach(SortOption.options(for: state.kind)) { Text($0.label).tag($0) }
                }
            }
            if state.kind == .general {
                Toggle("按文件夹看", systemImage: "folder", isOn: $state.byFolder)
            }
            Button("多选管理", systemImage: "checkmark.circle") { state.selecting = true }
            Divider()
            Button("导入视频", systemImage: "square.and.arrow.down") { model.sheet = .importVideos }
            Button(state.missingCount > 0 ? "失效的视频（\(state.missingCount)）" : "检查失效的视频", systemImage: "exclamationmark.triangle") {
                model.sheet = .missing()
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("排序、显示和更多")
    }
}

/// 有视频的本地文件被移动或删除了
private struct MissingBanner: View {
    let model: NativeModel

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text("有 \(model.library.missingCount) 个视频的本地文件已被移动或删除").font(.footnote)
            Spacer(minLength: 4)
            Button("查看") { model.sheet = .missing() }.font(.footnote.weight(.semibold))
            Button { model.library.missingDismissed = true } label: {
                Image(systemName: "xmark").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            .accessibilityLabel("暂时忽略")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 12, style: .continuous))
    }
}

/// 当前的筛选条件，点一下去掉
private struct FilterChips: View {
    let model: NativeModel

    private struct Chip: Identifiable {
        let id: String
        let text: String
        let remove: (inout VideoFilter) -> Void
    }

    private var chips: [Chip] {
        let filter = model.library.filter
        let catalog = model.catalog
        var chips: [Chip] = []
        for tag in filter.includeTags {
            chips.append(Chip(id: "i" + tag, text: "#" + catalog.tagName(tag)) { $0.includeTags.removeAll { $0 == tag } })
        }
        for tag in filter.excludeTags {
            chips.append(Chip(id: "e" + tag, text: "不含 " + catalog.tagName(tag)) { $0.excludeTags.removeAll { $0 == tag } })
        }
        for name in filter.actors {
            chips.append(Chip(id: "a" + name, text: name) { $0.actors.removeAll { $0 == name } })
        }
        for name in filter.makers {
            chips.append(Chip(id: "m" + name, text: name) { $0.makers.removeAll { $0 == name } })
        }
        for name in filter.series {
            chips.append(Chip(id: "r" + name, text: "系列 " + name) { $0.series.removeAll { $0 == name } })
        }
        for list in filter.lists {
            chips.append(Chip(id: "l" + list, text: catalog.listName(list)) { $0.lists.removeAll { $0 == list } })
        }
        if filter.minScore > 0 {
            chips.append(Chip(id: "s", text: "\(Int(filter.minScore)) 星以上") { $0.minScore = 0 })
        }
        if filter.unratedOnly {
            chips.append(Chip(id: "u", text: "未评分") { $0.unratedOnly = false })
        }
        let media = VideoFilter.durationOptions + VideoFilter.resolutionOptions + VideoFilter.orientationOptions
        for value in filter.durations + filter.resolutions + filter.orientations {
            let text = media.first { $0.0 == value }?.1 ?? value
            chips.append(Chip(id: "d" + value, text: text) {
                $0.durations.removeAll { $0 == value }
                $0.resolutions.removeAll { $0 == value }
                $0.orientations.removeAll { $0 == value }
            })
        }
        return chips
    }

    var body: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(chips) { chip in
                    Button {
                        var next = model.library.filter
                        chip.remove(&next)
                        model.library.apply(filter: next)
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
                Button("清空") { model.library.apply(filter: VideoFilter()) }
                    .font(.footnote)
            }
        }
        .scrollIndicators(.hidden)
    }
}

/// 多选时底部的操作
private struct SelectionBar: View {
    let model: NativeModel

    var body: some View {
        let ids = Array(model.library.selection)
        HStack(spacing: 0) {
            Button { model.sheet = .lists(ids) } label: { item("加入清单", "text.badge.plus") }
            Button { model.sheet = .tags(.batch(ids)) } label: { item("打标签", "tag") }
            Menu {
                Button("改为影片", systemImage: "film") { Task { await model.setKind(ids, kind: .movie) } }
                Button("改为普通视频", systemImage: "video") { Task { await model.setKind(ids, kind: .general) } }
                Button("合并为分P", systemImage: "rectangle.stack") { model.sheet = .merge(ids) }
                    .disabled(ids.count < 2)
                Divider()
                Button("批量补全信息", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await model.batchTask("/v1/video/local-metadata/refresh/batch", ids, name: "补全信息") }
                }
                Button("批量更新预览图", systemImage: "photo.stack") {
                    Task { await model.batchTask("/v1/video/local-thumbnails/generate/batch", ids, name: "更新预览图") }
                }
            } label: {
                item("更多", "ellipsis.circle")
            }
            Button(role: .destructive) { model.confirmTrash(ids, content: .video) } label: { item("回收站", "trash") }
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

/// 一个文件夹里：子文件夹 + 视频
private struct FolderPage: View {
    let model: NativeModel
    let path: String
    let zoom: Namespace.ID
    @State private var list: VideoList
    @State private var position = ScrollPosition(edge: .top)

    init(model: NativeModel, path: String, zoom: Namespace.ID) {
        self.model = model
        self.path = path
        self.zoom = zoom
        _list = State(initialValue: VideoList(api: model.api, kind: .general, folder: path, sort: model.library.sort))
    }

    var body: some View {
        ScrollView {
            ListContent(model: model, list: list, zoom: zoom)
                .padding(.horizontal, 16)
                .padding(.bottom, 32)
        }
        .scrollPosition($position)
        .onChange(of: list.page) { old, _ in
            if ListPaging.paged, old > 0 { withAnimation { position.scrollTo(edge: .top) } }
        }
        .pageBackground()
        .navigationTitle(path.split(separator: "/").last.map(String.init) ?? "文件夹")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await list.reload() }
        .task { if !list.loaded, !list.loading { await list.reload() } }
    }
}

private struct ListContent: View {
    let model: NativeModel
    let list: VideoList
    let zoom: Namespace.ID
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let layout = model.library.layout
        VStack(alignment: .leading, spacing: 18) {
            if let last = list.lastWatched, !model.library.selecting {
                LastWatchedButton(model: model, last: last)
            }
            if !list.folders.isEmpty, !model.library.selecting {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 12, alignment: .top)], spacing: 16) {
                    ForEach(list.folders) { folder in
                        VStack(alignment: .leading, spacing: 6) {
                            NavigationLink(value: NativeRoute.folder(folder.path)) { FolderTile(folder: folder) }
                                .buttonStyle(.plain)
                            if let last = folder.lastWatched { LastWatchedButton(model: model, last: last) }
                        }
                    }
                }
            }
            if list.items.isEmpty {
                placeholder
            } else if list.loaded, !list.filter.isEmpty || !list.keyword.isEmpty {
                Text("找到 \(list.total) 个").font(.footnote).foregroundStyle(.secondary)
            }
            if layout == .list {
                LazyVStack(spacing: 0) {
                    ForEach(list.items) { card in
                        VideoCell(model: model, list: list, card: card, zoom: zoom)
                        Divider().padding(.leading, 132)
                    }
                }
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: layout.minimum), spacing: 12, alignment: .top)],
                          spacing: layout == .small ? 12 : 18) {
                    ForEach(list.items) { card in
                        VideoCell(model: model, list: list, card: card, zoom: zoom)
                    }
                }
            }
            if list.loaded, list.loading, list.hasMore, !ListPaging.paged {
                ProgressView().frame(maxWidth: .infinity)
            }
            if !list.items.isEmpty { PageBar(list: list) }
        }
        .onChange(of: model.playerCloses) { Task { await refreshLastWatched(after: 0.5) } }
        // 回到 App：别的设备可能看过了
        .onChange(of: phase) { _, phase in
            if phase == .active { Task { await refreshLastWatched(after: 0) } }
        }
    }

    /// 等刚存的进度写进去再取
    private func refreshLastWatched(after seconds: Double) async {
        guard list.lastWatched != nil || !list.folders.isEmpty || list.folder?.isEmpty == false else { return }
        if seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
        await list.refreshLastWatched()
    }

    @ViewBuilder private var placeholder: some View {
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
        } else if list.folders.isEmpty {
            ContentUnavailableView(
                list.keyword.isEmpty ? (list.filter.isEmpty ? "没有视频" : "没有符合筛选的视频") : "没有找到「\(list.keyword)」",
                systemImage: "film.stack"
            )
            .padding(.top, 40)
        }
    }
}

/// 一个视频：平时点开详情、长按出菜单，多选时点了选中
private struct VideoCell: View {
    let model: NativeModel
    let list: VideoList
    let card: VideoCard
    let zoom: Namespace.ID

    var body: some View {
        let state = model.library
        let selected = state.selection.contains(card.id)
        Group {
            if state.selecting {
                Button {
                    if selected { state.selection.remove(card.id) } else { state.selection.insert(card.id) }
                } label: {
                    content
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
                NavigationLink(value: NativeRoute.video(card.id)) { content }
                    .buttonStyle(.plain)
                    .matchedTransitionSource(id: card.id, in: zoom)
                    .contextMenu { menu }
            }
        }
        .onAppear {
            if card.id == list.items.last?.id { Task { await list.loadMore() } }
        }
    }

    private var favorite: Bool { model.isFavorite(card.id, listIds: card.listIds) }

    @ViewBuilder private var content: some View {
        switch model.library.layout {
        case .list: VideoRowView(card: card, favorite: favorite)
        case .small: VideoCardView(card: card, compact: true, favorite: favorite)
        default:
            VideoCardView(card: card, large: model.library.layout == .large, favorite: favorite, toast: model.toast) { filter in
                model.showLibrary(filter, kind: card.general ? .general : .movie)
            }
        }
    }

    @ViewBuilder private var menu: some View {
        let favorite = model.isFavorite(card.id, listIds: card.listIds)
        Button(favorite ? "取消收藏" : "收藏", systemImage: favorite ? "heart.slash" : "heart") {
            Task { await model.toggleFavorite(card.id, listIds: card.listIds) }
        }
        Button("加入清单", systemImage: "text.badge.plus") { model.sheet = .lists([card.id]) }
        Button("编辑标签", systemImage: "tag") { model.sheet = .tags(.video(card.id)) }
        Button("多选", systemImage: "checkmark.circle") {
            model.library.selecting = true
            model.library.selection = [card.id]
        }
        Divider()
        Button("移入回收站", systemImage: "trash", role: .destructive) { model.confirmTrash([card.id], content: .video) }
    }
}

struct VideoCardView: View {
    let card: VideoCard
    var compact = false
    var large = false
    var favorite = false
    var toast: NativeToast?
    var onFilter: ((VideoFilter) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            RemoteImage(card.cover, size: compact ? 360 : 640, mode: card.fit ? .fit : .fill, focus: card.focus)
                .aspectRatio(card.aspect, contentMode: .fit)
                .background(Color.secondary.opacity(0.12))
                .overlay {
                    if card.cover == nil {
                        Text(card.code.isEmpty ? "暂无封面" : card.code)
                            .font(.caption.weight(.bold).monospaced())
                            .foregroundStyle(.secondary)
                    }
                }
                .overlay(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 3) {
                        if !card.code.isEmpty {
                            CoverTag(text: card.code)
                        } else if !card.platform.isEmpty, !compact {
                            CoverTag(text: card.platform)
                        }
                    }
                    .padding(5)
                }
                .overlay(alignment: .topTrailing) {
                    if favorite {
                        Image(systemName: "heart.fill").font(.caption).foregroundStyle(.pink).shadow(radius: 2).padding(6)
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    // 左下角：版本标签；普通视频下面再垫一行时长
                    VStack(alignment: .leading, spacing: 3) {
                        if !card.badges.isEmpty { CoverBadges(badges: card.badges, small: compact) }
                        if card.general, card.duration > 0 { CoverTag(text: Format.clock(card.duration)) }
                    }
                    .padding(5)
                }
                .overlay(alignment: .bottomTrailing) {
                    // 右下角：评分；普通视频还没有评分时放文件大小
                    Group {
                        if card.general, card.composite == nil {
                            if card.size > 0, !compact { CoverTag(text: Format.size(card.size)) }
                        } else {
                            CoverScore(composite: card.composite, compact: compact)
                        }
                    }
                    .padding(5)
                }
                .clipShape(.rect(cornerRadius: compact ? 8 : 12, style: .continuous))
            Text(card.title)
                .font(compact ? .caption.weight(.semibold) : .subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !compact {
                who
                subline
            }
            if large, !card.general {
                Button {
                    UIPasteboard.general.string = card.magnet
                    toast?.show("已复制磁力链接")
                } label: {
                    Label(card.magnet.isEmpty ? "暂无磁力" : (card.magnetSize.isEmpty ? "复制磁力" : "磁力 · " + card.magnetSize),
                          systemImage: "doc.on.doc")
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(card.magnet.isEmpty)
            }
        }
        .contentShape(.rect)
    }

    /// 演员（最多两个，多的显示 +N）和入库时间；普通视频显示文件夹
    private var who: some View {
        HStack(spacing: 4) {
            if card.general {
                Text(card.folder.isEmpty ? " " : card.folder).foregroundStyle(.secondary).lineLimit(1)
            } else if card.actors.isEmpty {
                Text("未知演员").foregroundStyle(.tertiary)
            } else {
                ForEach(card.actors.prefix(2), id: \.self) { name in
                    Text(name)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.12), in: .capsule)
                        .onTapGesture { onFilter?(VideoFilter(actors: [name])) }
                }
                if card.actors.count > 2 { Text("+\(card.actors.count - 2)").foregroundStyle(.secondary) }
            }
            Spacer(minLength: 2)
            if !card.added.isEmpty {
                Label(card.added, systemImage: "clock").labelStyle(TightLabel()).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .font(.caption)
    }

    /// 发行日期 · 片商；普通视频是日期 · 清晰度
    private var subline: some View {
        HStack(spacing: 4) {
            if card.general {
                Text([card.date, card.resolution].filter { !$0.isEmpty }.joined(separator: " · "))
            } else if card.date.isEmpty, card.maker.isEmpty {
                Text("暂无发行信息").foregroundStyle(.tertiary)
            } else {
                if !card.date.isEmpty { Text(card.date) }
                if !card.date.isEmpty, !card.maker.isEmpty { Text("·") }
                if !card.maker.isEmpty {
                    Text(card.maker).lineLimit(1).onTapGesture { onFilter?(VideoFilter(makers: [card.maker])) }
                }
            }
            Spacer(minLength: 0)
            if let source = card.source, !card.general {
                Link(destination: source) { Image(systemName: "arrow.up.right.square") }
                    .accessibilityLabel("在 JavDB 打开")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .padding(.vertical, 1.5)
            .background(.black.opacity(0.6), in: .rect(cornerRadius: 4))
            .padding(4)
    }
}

/// 列表模式的一行：小封面 + 完整信息
struct VideoRowView: View {
    let card: VideoCard
    let favorite: Bool

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RemoteImage(card.cover, size: 360, mode: card.fit ? .fit : .fill, focus: card.focus)
                .frame(width: card.general ? 120 : 80, height: (card.general ? 120 : 80) / max(0.5, card.aspect))
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    if favorite { Image(systemName: "heart.fill").font(.caption2).foregroundStyle(.pink) }
                    Text(card.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                }
                if !card.subtitle.isEmpty {
                    Text(card.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if !card.general, !card.date.isEmpty || !card.maker.isEmpty {
                    Text([card.date, card.maker].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                if !card.badges.isEmpty {
                    HStack(spacing: 4) { ForEach(card.badges, id: \.self) { NameBadge(text: $0, small: true) } }
                }
                if !meta.isEmpty {
                    Text(meta).font(.caption).monospacedDigit().foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
    }

    private var meta: String {
        [
            Format.clock(card.duration), card.resolution, Format.size(card.size),
            card.composite.map { "综合 " + String(format: "%.2f", $0.score) } ?? "",
            card.score > 0 ? "★ " + Format.score(card.score) : "",
            card.views > 0 ? "看过 \(card.views) 次" : "",
            card.added.isEmpty ? "" : card.added + (card.added.contains("-") || card.added == "刚刚" ? "入库" : "前入库")
        ].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

/// 「上次看到第 7 集」，点了接着放
private struct LastWatchedButton: View {
    let model: NativeModel
    let last: LastWatched

    var body: some View {
        if last.videoId.isEmpty {
            Text(last.text).font(.caption).foregroundStyle(.secondary)
        } else {
            // 先进这一集的详情再放：关掉播放器后停在详情，退回来网页才会一起退出
            Button {
                model.push(.video(last.videoId))
                model.play(last.videoId)
            } label: {
                Label(last.text, systemImage: "play.fill")
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 32)
                    .background(Color.accentColor.opacity(0.14), in: .capsule)
                    .contentShape(.capsule)
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("\(last.text)，\(last.title)")
        }
    }
}

private struct FolderTile: View {
    let folder: FolderItem

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Grid(horizontalSpacing: 2, verticalSpacing: 2) {
                GridRow { cell(0); cell(1) }
                GridRow { cell(2); cell(3) }
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 12, style: .continuous))
            Label(folder.name, systemImage: "folder")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Text("\(folder.count) 个视频" + (folder.size > 0 ? " · " + Format.size(folder.size) : ""))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .contentShape(.rect)
    }

    @ViewBuilder private func cell(_ index: Int) -> some View {
        if index < folder.covers.count {
            RemoteImage(folder.covers[index], size: 280)
        } else {
            Rectangle().fill(Color.secondary.opacity(0.12))
        }
    }
}
