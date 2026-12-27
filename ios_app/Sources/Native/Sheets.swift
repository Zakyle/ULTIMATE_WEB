import SwiftUI

extension View {
    /// 筛选、清单、标签面板，全屏预览图，移入回收站的确认
    func nativeSheets(_ model: NativeModel, active: Bool) -> some View {
        modifier(NativeSheets(model: model, active: active))
    }
}

private struct NativeSheets: ViewModifier {
    @Bindable var model: NativeModel
    let active: Bool

    func body(content: Content) -> some View {
        content
            .sheet(item: active ? $model.sheet : .constant(nil)) { sheet in
                switch sheet {
                case .filter: FilterSheet(model: model)
                case .lists(let ids, let content): ListPickerSheet(model: model, videos: ids, content: content)
                case .tags(let target, let content): TagPickerSheet(model: model, target: target, content: content)
                case .comicFilter: ComicFilterSheet(model: model)
                case .comicEdit(let id): ComicEditSheet(model: model, id: id)
                case .edit(let id): EditInfoSheet(model: model, id: id)
                case .cover(let id): CoverPickerSheet(model: model, id: id)
                case .crop(let id): CoverCropSheet(model: model, id: id)
                case .parts(let id): PartsSheet(model: model, id: id)
                case .merge(let ids): MergeSheet(model: model, ids: ids)
                case .replace(let id, let content): ReplaceSheet(model: model, id: id, content: content)
                case .importVideos: ImportSheet(model: model)
                case .missing(let content, let auto): MissingSheet(model: model, content: content, auto: auto)
                }
            }
            .fullScreenCover(item: active ? $model.gallery : .constant(nil)) { GalleryView(gallery: $0) }
            .confirmationDialog(
                model.pendingTrash.count > 1 ? "把 \(model.pendingTrash.count) 个\(model.trashContent.noun)移入回收站？" : "移入回收站？",
                isPresented: Binding(get: { active && !model.pendingTrash.isEmpty }, set: { if !$0 { model.pendingTrash = [] } }),
                titleVisibility: .visible
            ) {
                Button("移入回收站", role: .destructive) {
                    let ids = model.pendingTrash
                    let content = model.trashContent
                    Task { await model.trash(ids, content: content) }
                }
            } message: {
                Text("文件不会删除，可以在「我的 → 回收站」里恢复。")
            }
    }
}

// ---------- 筛选

struct PickOption: Identifiable, Hashable {
    let id: String
    let label: String
    var detail = ""
}

private struct FilterSheet: View {
    let model: NativeModel
    @State private var draft: VideoFilter
    @Environment(\.dismiss) private var dismiss

    init(model: NativeModel) {
        self.model = model
        _draft = State(initialValue: model.library.filter)
    }

    var body: some View {
        let catalog = model.catalog
        let kind = model.library.kind
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        TagFilterList(tags: catalog.tags, include: $draft.includeTags, exclude: $draft.excludeTags)
                    } label: {
                        LabeledContent("标签", value: summary(draft.includeTags.count + draft.excludeTags.count))
                    }
                    if kind != .general {
                        NavigationLink {
                            MultiPick(title: "演员", options: catalog.actors.map { PickOption(id: $0, label: $0) }, selection: $draft.actors)
                        } label: {
                            LabeledContent("演员", value: summary(draft.actors.count))
                        }
                        NavigationLink {
                            MultiPick(title: "片商", options: catalog.makers.map { PickOption(id: $0, label: $0) }, selection: $draft.makers)
                        } label: {
                            LabeledContent("片商", value: summary(draft.makers.count))
                        }
                    }
                    NavigationLink {
                        MultiPick(title: "清单", options: catalog.lists.map { PickOption(id: $0.id, label: $0.name, detail: "\($0.count)") },
                                  selection: $draft.lists)
                    } label: {
                        LabeledContent("清单", value: summary(draft.lists.count))
                    }
                }
                Section("评分") {
                    Picker("最低评分", selection: $draft.minScore) {
                        Text("不限").tag(0.0)
                        ForEach(1...5, id: \.self) { Text("\($0) 星以上").tag(Double($0)) }
                    }
                    Toggle("只看没评分的", isOn: $draft.unratedOnly)
                }
                if kind != .movie {
                    Section {
                        ChoiceRow(title: "时长", options: VideoFilter.durationOptions, selection: $draft.durations)
                        ChoiceRow(title: "清晰度", options: VideoFilter.resolutionOptions, selection: $draft.resolutions)
                        ChoiceRow(title: "方向", options: VideoFilter.orientationOptions, selection: $draft.orientations)
                    } header: {
                        Text("普通视频")
                    }
                }
            }
            .navigationTitle("筛选")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("重置") { draft = VideoFilter() }.disabled(draft.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if draft != model.library.filter { model.library.apply(filter: draft) }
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
}

/// 一组可多选的小按钮
struct ChoiceRow: View {
    let title: String
    let options: [(String, String)]
    @Binding var selection: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline)
            FlowLayout(spacing: 8) {
                ForEach(options.indices, id: \.self) { index in
                    let option = options[index]
                    let on = selection.contains(option.0)
                    Button {
                        if on { selection.removeAll { $0 == option.0 } } else { selection.append(option.0) }
                    } label: {
                        Text(option.1)
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .foregroundStyle(on ? Color.white : Color.primary)
                            .background(on ? Color.accentColor : Color.secondary.opacity(0.12), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

/// 有搜索的多选列表
struct MultiPick: View {
    let title: String
    let options: [PickOption]
    @Binding var selection: [String]
    @State private var search = ""

    var body: some View {
        let shown = search.isEmpty ? options : options.filter { $0.label.localizedCaseInsensitiveContains(search) }
        List {
            if options.isEmpty {
                Text("没有可选的").foregroundStyle(.secondary)
            }
            ForEach(shown) { option in
                Button {
                    if selection.contains(option.id) {
                        selection.removeAll { $0 == option.id }
                    } else {
                        selection.append(option.id)
                    }
                } label: {
                    HStack {
                        Text(option.label).foregroundStyle(Color.primary)
                        Spacer()
                        if !option.detail.isEmpty { Text(option.detail).foregroundStyle(.secondary).monospacedDigit() }
                        Image(systemName: "checkmark")
                            .fontWeight(.semibold)
                            .foregroundStyle(Color.accentColor)
                            .opacity(selection.contains(option.id) ? 1 : 0)
                    }
                }
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle(title)
        .toolbar {
            if !selection.isEmpty {
                Button("清除") { selection = [] }
            }
        }
    }
}

/// 标签：点一下「包含」，再点「不包含」，再点取消
struct TagFilterList: View {
    let tags: [TagItem]
    @Binding var include: [String]
    @Binding var exclude: [String]
    @State private var search = ""

    var body: some View {
        let shown = search.isEmpty ? tags : tags.filter { $0.name.localizedCaseInsensitiveContains(search) }
        List {
            Section {
                ForEach(shown) { tag in
                    Button { cycle(tag.id) } label: {
                        HStack {
                            Text(tag.name).foregroundStyle(Color.primary)
                            Spacer()
                            Text("\(tag.count)").foregroundStyle(.secondary).monospacedDigit()
                            state(tag.id).frame(width: 26)
                        }
                    }
                }
            } footer: {
                Text("点一次：必须有这个标签；点两次：排除这个标签；再点取消。")
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always))
        .navigationTitle("标签")
        .toolbar {
            if !include.isEmpty || !exclude.isEmpty {
                Button("清除") {
                    include = []
                    exclude = []
                }
            }
        }
    }

    @ViewBuilder private func state(_ id: String) -> some View {
        if include.contains(id) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        } else if exclude.contains(id) {
            Image(systemName: "minus.circle.fill").foregroundStyle(.red)
        } else {
            Image(systemName: "circle").foregroundStyle(.tertiary)
        }
    }

    private func cycle(_ id: String) {
        if include.contains(id) {
            include.removeAll { $0 == id }
            exclude.append(id)
        } else if exclude.contains(id) {
            exclude.removeAll { $0 == id }
        } else {
            include.append(id)
        }
    }
}

// ---------- 清单

private struct ListPickerSheet: View {
    let model: NativeModel
    let videos: [String]
    let content: ContentKind
    /// 一个视频：已经在哪些清单里（点了马上加 / 移出）
    @State private var current: Set<String> = []
    /// 多个视频：要加进哪些清单（点完成才加）
    @State private var chosen: Set<String> = []
    @State private var loaded = false
    @State private var busy = false
    @State private var naming = false
    @State private var newName = ""
    @Environment(\.dismiss) private var dismiss

    private var single: Bool { videos.count == 1 }

    var body: some View {
        let catalog = model.catalogFor(content)
        NavigationStack {
            List {
                Section {
                    ForEach(catalog.lists) { list in
                        let on = single ? current.contains(list.id) : chosen.contains(list.id)
                        Button { toggle(list) } label: {
                            HStack {
                                Image(systemName: list.isDefault ? "heart.fill" : "music.note.list")
                                    .foregroundStyle(list.isDefault ? Color.pink : Color.secondary)
                                    .frame(width: 24)
                                Text(list.isDefault ? "收藏" : list.name).foregroundStyle(Color.primary)
                                Spacer()
                                Text("\(list.count)").foregroundStyle(.secondary).monospacedDigit()
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(on ? Color.accentColor : Color.secondary)
                            }
                        }
                        .disabled(busy || (single && !loaded))
                    }
                } footer: {
                    if !single { Text("选好后点「完成」，\(videos.count) 个\(content.noun)都会加进去。") }
                }
                Section {
                    Button("新建清单", systemImage: "plus") { naming = true }
                }
            }
            .navigationTitle(single ? "加入清单" : "\(videos.count) 个\(content.noun)加入清单")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if single {
                            dismiss()
                        } else {
                            Task { await addAll() }
                        }
                    }
                    .disabled(busy)
                }
            }
            .alert("新建清单", isPresented: $naming) {
                TextField("名字", text: $newName)
                Button("取消", role: .cancel) { newName = "" }
                Button("新建") {
                    let name = newName.trimmingCharacters(in: .whitespaces)
                    newName = ""
                    guard !name.isEmpty else { return }
                    Task {
                        do { try await catalog.createList(name) } catch { model.toast.show(error.localizedDescription) }
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task {
            await catalog.loadLists(force: true)
            if single, let detail = try? await model.api.object("/v1/\(content.rawValue)/detail", [(content.idKey, videos[0])]) {
                current = Set(detail.strings("list_ids"))
            }
            loaded = true
        }
    }

    private func toggle(_ list: ListItem) {
        guard single else {
            if chosen.contains(list.id) { chosen.remove(list.id) } else { chosen.insert(list.id) }
            return
        }
        let adding = !current.contains(list.id)
        busy = true
        Task {
            do {
                if adding {
                    try await model.catalogFor(content).addToList(list.id, videos: videos)
                    current.insert(list.id)
                } else {
                    try await model.catalogFor(content).removeFromList(list.id, videos: videos)
                    current.remove(list.id)
                }
                model.revision += 1
                await model.catalogFor(content).loadLists(force: true)
            } catch {
                model.toast.show(error.localizedDescription)
            }
            busy = false
        }
    }

    private func addAll() async {
        busy = true
        do {
            for id in chosen { try await model.catalogFor(content).addToList(id, videos: videos) }
            model.endSelecting(content)
            model.revision += 1
            model.toast.show(chosen.isEmpty ? "没有选清单" : "已加入 \(chosen.count) 个清单")
            dismiss()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

// ---------- 标签

private struct TagPickerSheet: View {
    let model: NativeModel
    let target: TagTarget
    let content: ContentKind
    @State private var selected: Set<String> = []
    @State private var search = ""
    @State private var loaded = false
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let catalog = model.catalogFor(content)
        let text = search.trimmingCharacters(in: .whitespaces)
        let shown = text.isEmpty ? catalog.tags : catalog.tags.filter { $0.name.localizedCaseInsensitiveContains(text) }
        NavigationStack {
            List {
                if !text.isEmpty, !catalog.tags.contains(where: { $0.name == text }) {
                    Button("新建标签「\(text)」", systemImage: "plus") {
                        Task {
                            do {
                                let tag = try await catalog.createTag(text)
                                selected.insert(tag.id)
                                search = ""
                            } catch {
                                model.toast.show(error.localizedDescription)
                            }
                        }
                    }
                }
                ForEach(shown) { tag in
                    Button {
                        if selected.contains(tag.id) { selected.remove(tag.id) } else { selected.insert(tag.id) }
                    } label: {
                        HStack {
                            Text(tag.name).foregroundStyle(Color.primary)
                            Spacer()
                            Text("\(tag.count)").foregroundStyle(.secondary).monospacedDigit()
                            Image(systemName: selected.contains(tag.id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selected.contains(tag.id) ? Color.accentColor : Color.secondary)
                        }
                    }
                }
            }
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索或新建标签")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }.disabled(busy || !loaded)
                }
            }
            .overlay { if !loaded { ProgressView() } }
        }
        .task {
            await catalog.loadTags(force: true)
            if case .video(let id) = target,
               let detail = try? await model.api.object("/v1/\(content.rawValue)/detail", [(content.idKey, id)]) {
                selected = Set(detail.strings("tag_ids"))
            }
            loaded = true
        }
    }

    private var title: String {
        switch target {
        case .video: "编辑标签"
        case .batch(let ids): "给 \(ids.count) 个\(content.noun)加标签"
        }
    }

    private func save() async {
        busy = true
        do {
            switch target {
            case .video(let id):
                try await model.catalogFor(content).setTags(id, tags: Array(selected))
                model.toast.show("标签已保存")
            case .batch(let ids):
                if !selected.isEmpty { try await model.catalogFor(content).addTags(Array(selected), videos: ids) }
                model.endSelecting(content)
                model.toast.show("已加标签")
            }
            model.revision += 1
            dismiss()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

// ---------- 预览图

private struct GalleryView: View {
    let gallery: Gallery
    @State private var index: Int
    @Environment(\.dismiss) private var dismiss

    init(gallery: Gallery) {
        self.gallery = gallery
        _index = State(initialValue: gallery.start)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(gallery.urls.indices, id: \.self) { number in
                    GalleryPage(url: gallery.urls[number]).tag(number)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            HStack {
                Text("\(index + 1) / \(gallery.urls.count)").font(.subheadline.weight(.semibold)).monospacedDigit()
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44)
                }
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("关闭")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
        }
        .statusBarHidden()
    }
}

private struct GalleryPage: View {
    let url: URL
    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                ZoomView(images: [image]) { _ in }
            } else {
                ProgressView().tint(.white)
            }
        }
        .task(id: url) { image = await ImageStore.shared.image(url, size: 2400) }
    }
}
