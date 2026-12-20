import Observation
import SwiftUI

// ---------- 漫画文件夹的层级：哪一层是作者、作品、标签。一次性导入和同步文件夹的「调整分组」共用

struct ImportNode {
    let id: String
    let name: String
    let total: Int
    let direct: Int
    let parent: String?
    let children: [String]
}

enum MarkMode: String, CaseIterable, Identifiable {
    case author, work, tag, clear
    var id: String { rawValue }
    var label: String {
        switch self {
        case .author: "作者层"
        case .work: "作品层"
        case .tag: "标签层"
        case .clear: "清除"
        }
    }
}

/// 目录树和上面的标记。标记记在父目录上：「这个目录下面一层都是作品」。规则和网页一样。
@MainActor
@Observable
final class LayerTree {
    static let hint = "点一个目录，会把它和同一层的目录一起标成上面选的层。作者层在上、作品层在下；作品层下面的子目录当章节。标签层可以叠加，目录名会变成标签。"

    struct Row {
        let id: String
        let depth: Int
        let node: ImportNode
    }

    private(set) var nodes: [String: ImportNode] = [:]
    private(set) var assignments: [String: String] = [:]
    private(set) var tags: [String: Bool] = [:]
    private(set) var selected = ""
    private(set) var rows: [Row] = []
    var mark = MarkMode.work
    @ObservationIgnored private var collapsed: Set<String> = []

    /// 没有一张图
    var isEmpty: Bool { (nodes["."]?.total ?? 0) == 0 }

    /// foldAfter：目录多的时候先只展开到第几层
    func load(_ payload: JSON, foldAfter: Int? = nil) {
        var map: [String: ImportNode] = [:]
        var folded: Set<String> = []
        func walk(_ node: JSON, _ parent: String?, _ depth: Int) {
            let id = node.str("id")
            let children = node.list("children")
            map[id] = ImportNode(id: id, name: node.str("real_name"), total: node.int("total_images"), direct: node.int("direct_images"),
                                 parent: parent, children: children.map { $0.str("id") })
            if let foldAfter, depth >= foldAfter, !children.isEmpty { folded.insert(id) }
            for child in children { walk(child, id, depth + 1) }
        }
        let tree = payload.obj("tree")
        if !tree.isEmpty { walk(tree, nil, 0) }
        nodes = map
        collapsed = folded
        let saved = payload.obj("saved_assignments").compactMapValues { $0 as? String }
        assignments = saved.isEmpty ? defaults() : saved
        tags = payload.obj("saved_tag_assignments").compactMapValues { ($0 as? NSNumber)?.boolValue }
        selected = nodes["."]?.children.first ?? "."
        layout()
    }

    func restoreDefaults() {
        assignments = defaults()
        tags = [:]
    }

    func clear() {
        assignments = [:]
        tags = [:]
    }

    func isCollapsed(_ id: String) -> Bool { collapsed.contains(id) }

    func fold(_ id: String) {
        if collapsed.contains(id) { collapsed.remove(id) } else { collapsed.insert(id) }
        layout()
    }

    /// 按展开的情况排出一行行
    private func layout() {
        var result: [Row] = []
        func walk(_ id: String, _ depth: Int) {
            guard let node = nodes[id] else { return }
            result.append(Row(id: id, depth: depth, node: node))
            guard !collapsed.contains(id) else { return }
            for child in node.children { walk(child, depth + 1) }
        }
        walk(".", 0)
        rows = result
    }

    func role(_ node: ImportNode) -> String { node.parent.flatMap { assignments[$0] } ?? "" }
    func isTag(_ node: ImportNode) -> Bool { node.parent.map { tags[$0] == true } ?? false }

    /// 点了一个目录：它所在的那一层标成现在选的
    func apply(_ id: String) {
        guard let node = nodes[id] else { return }
        selected = id
        let parent = node.parent ?? node.id
        switch mark {
        case .tag: tags[parent] = true
        case .clear:
            assignments[parent] = nil
            tags[parent] = nil
        default: assignments = marked(parent, mark.rawValue, assignments)
        }
    }

    // ---------- 标记规则

    private func isAbove(_ ancestor: String, _ node: String) -> Bool {
        var current = nodes[node]?.parent
        while let id = current {
            if id == ancestor { return true }
            current = nodes[id]?.parent
        }
        return false
    }

    /// 两层上下相连（existing 的子目录里有 target 那一层，或者反过来）时，原来的标记留不留
    private func shouldRemove(_ existingRole: String, _ role: String, _ existing: String, _ target: String) -> Bool {
        let existingAbove = !(nodes[target]?.children.isEmpty ?? true) && isAbove(existing, target)
        let targetAbove = !(nodes[existing]?.children.isEmpty ?? true) && isAbove(target, existing)
        guard existingAbove || targetAbove else { return false }
        if existingRole == role { return true }
        if existingRole == "author", role == "work" { return !existingAbove }
        if existingRole == "work", role == "author" { return !targetAbove }
        return true
    }

    private func marked(_ target: String, _ role: String, _ base: [String: String]) -> [String: String] {
        var next = base
        for (existing, existingRole) in base where existing != target {
            if shouldRemove(existingRole, role, existing, target) { next[existing] = nil }
        }
        next[target] = role
        return next
    }

    private func depth(_ id: String) -> Int {
        var count = 0
        var current = nodes[id]?.parent
        while let value = current {
            count += 1
            current = nodes[value]?.parent
        }
        return count
    }

    /// 「第1话」「Ch.2」「上」这种目录名当章节
    private func chapterLike(_ name: String) -> Bool {
        let compact = name.lowercased().filter { !"【】[]（）() _-".contains($0) }
        guard !compact.isEmpty else { return false }
        let patterns = [
            "^(?:第)?(?:\\d{1,4}|[a-z]{1,2}|[ivxlcdm]{1,6}|[一二三四五六七八九十百千零〇两]{1,6})(?:话|章|回|节|卷|集|部)?$",
            "^(?:ch|chap|chapter|ep|episode|vol|volume)[\\divxlcdm.]{1,8}$"
        ]
        return patterns.contains { compact.range(of: $0, options: .regularExpression) != nil }
    }

    private func defaults() -> [String: String] {
        guard let root = nodes["."] else { return [:] }
        if root.direct > 0, root.children.isEmpty { return [".": "work"] }
        var result = [".": "author"]
        let withImages = nodes.values.filter { $0.id != "." && $0.direct > 0 }.sorted { depth($0.id) > depth($1.id) }
        var done: Set<String> = []
        for node in withImages {
            var work = node
            if chapterLike(node.name), let parent = node.parent, let up = nodes[parent] { work = up }
            let layer = work.parent ?? work.id
            // 同一层标一次就够
            if done.insert(layer).inserted || result[layer] != "work" { result = marked(layer, "work", result) }
        }
        if root.direct > 0 { result = marked(".", "work", result) }
        return result
    }
}

/// 目录树：点目录标记，点箭头收起
struct LayerRows: View {
    @Bindable var tree: LayerTree
    /// 标记改了
    let changed: () -> Void

    var body: some View {
        Picker("点目录时标记为", selection: $tree.mark) {
            ForEach(MarkMode.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        ForEach(tree.rows, id: \.id) { row in line(row) }
        HStack {
            Button("恢复默认标记") { tree.restoreDefaults(); changed() }
            Spacer()
            Button("清空全部标记", role: .destructive) { tree.clear(); changed() }
        }
        .buttonStyle(.borderless)
        .font(.footnote)
    }

    private func line(_ row: LayerTree.Row) -> some View {
        let role = tree.role(row.node)
        let folded = tree.isCollapsed(row.id)
        return HStack(spacing: 6) {
            if !row.node.children.isEmpty {
                Button { tree.fold(row.id) } label: {
                    Image(systemName: folded ? "chevron.right" : "chevron.down").font(.caption2.weight(.bold)).frame(width: 24, height: 28)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(folded ? "展开" : "收起")
            } else {
                Color.clear.frame(width: 24, height: 28)
            }
            Button {
                tree.apply(row.id)
                changed()
            } label: {
                HStack(spacing: 6) {
                    Text(row.id == "." ? "根目录" : row.node.name).lineLimit(1).foregroundStyle(Color.primary)
                    Text("\(row.node.total) 图").font(.caption2).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if role == "author" { roleTag("作者", .green) }
                    if role == "work" { roleTag("作品", .blue) }
                    if tree.isTag(row.node) { roleTag("标签", .orange) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.borderless)
        }
        .padding(.leading, CGFloat(min(row.depth, 8)) * 14)
        .listRowBackground(tree.selected == row.id ? Color.accentColor.opacity(0.12) : nil)
    }

    private func roleTag(_ text: String, _ tint: Color) -> some View {
        Text(text).font(.caption2.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(tint, in: .rect(cornerRadius: 4))
    }
}

// ---------- 同步文件夹的「调整分组」：认错的作者、作品、标签在这里改，改完按新的同步一遍

struct LayoutTarget: Identifiable {
    let id: String
    let path: String
    let custom: Bool
}

struct ComicLayoutSheet: View {
    let model: NativeModel
    let target: LayoutTarget
    @Environment(\.dismiss) private var dismiss
    @State private var tree = LayerTree()
    @State private var session = ""
    @State private var custom = false
    @State private var warnings: [String] = []
    @State private var loading = true
    @State private var failure = ""
    @State private var busy = ""
    @State private var works: [JSON]?
    @State private var message = ""
    @State private var stale: [JSON] = []
    @State private var picked: Set<String> = []
    @State private var resetting = false
    @State private var trashing = false

    private var base: String { "/v1/local-library/watch/folders/\(target.id)/comic-layout" }
    private var payload: JSON { ["session_id": session, "assignments": tree.assignments, "tag_assignments": tree.tags] }

    var body: some View {
        NavigationStack {
            Group {
                if loading {
                    VStack(spacing: 12) {
                        ProgressView()
                        Text("正在读取文件夹，图多的要等一会儿").font(.footnote).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !failure.isEmpty {
                    ContentUnavailableView {
                        Label("读取文件夹失败", systemImage: "folder.badge.questionmark")
                    } description: {
                        Text(failure)
                    } actions: {
                        Button("重试") { Task { await load() } }.buttonStyle(.glass)
                    }
                } else {
                    form
                }
            }
            .navigationTitle("调整分组")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }.disabled(!busy.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    if busy == "save" { ProgressView() } else {
                        Button("保存并同步") { Task { await save() } }.disabled(loading || session.isEmpty || !busy.isEmpty)
                    }
                }
            }
        }
        .interactiveDismissDisabled(!busy.isEmpty)
        .task {
            custom = target.custom
            await load()
        }
        .onDisappear { drop() }
        .alert("恢复自动判断？", isPresented: $resetting) {
            Button("恢复", role: .destructive) { Task { await reset() } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("丢掉这个文件夹手动调整过的标记，之后同步重新按默认规则判断。已导入的作品不受影响。")
        }
    }

    private var form: some View {
        List {
            if !message.isEmpty { result }
            Section {
                LayerRows(tree: tree) { works = nil }
            } header: {
                Text(target.path).textCase(nil)
            } footer: {
                Text(LayerTree.hint + "保存后以后的同步也按这个来；新加的目录仍然自动判断。")
            }
            if !warnings.isEmpty {
                Section("警告") {
                    ForEach(warnings, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
                }
            }
            Section {
                Button { Task { await preview() } } label: {
                    HStack {
                        Text("看看会得到哪些作品")
                        if busy == "preview" { Spacer(); ProgressView() }
                    }
                }
                if let works {
                    Text("按现在的标记共 \(works.count) 部").font(.footnote).foregroundStyle(.secondary)
                    ForEach(Array(works.prefix(200).enumerated()), id: \.offset) { _, work in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(work.str("source")).font(.subheadline)
                            Text((["作者 " + (work.str("author").isEmpty ? "未知" : work.str("author")), "\(work.int("images")) 图"] + work.strings("tags").map { "#" + $0 })
                                .joined(separator: " · "))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if works.count > 200 { Text("只列出前 200 部").font(.caption).foregroundStyle(.secondary) }
                }
                if custom { Button("恢复自动判断", role: .destructive) { resetting = true } }
            }
            .disabled(!busy.isEmpty)
        }
        .disabled(busy == "save")
    }

    @ViewBuilder private var result: some View {
        Section("结果") {
            Label(message, systemImage: "checkmark.circle").font(.subheadline)
        }
        if !stale.isEmpty {
            Section {
                ForEach(Array(stale.enumerated()), id: \.offset) { _, item in
                    let id = item.str("id")
                    Button {
                        if picked.contains(id) { picked.remove(id) } else { picked.insert(id) }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: picked.contains(id) ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(picked.contains(id) ? Color.accentColor : Color.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.str("title")).font(.subheadline).foregroundStyle(Color.primary).lineLimit(2)
                                Text(item.str("source") + (item.int("current_page") > 1 ? " · 读到 \(item.int("current_page"))/\(item.int("total_page"))" : ""))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                Button("移到回收站（\(picked.count)）", role: .destructive) { trashing = true }
                    .disabled(picked.isEmpty || !busy.isEmpty)
                    .confirmationDialog("把选中的 \(picked.count) 部移到回收站？文件不会动，能在回收站里恢复。", isPresented: $trashing, titleVisibility: .visible) {
                        Button("移到回收站", role: .destructive) { Task { await removeStale() } }
                    }
            } header: {
                Text("以前认错的 \(stale.count) 部")
            } footer: {
                Text("这些是以前导入的，按新的分组已经不算作品了（比如把分类文件夹当成了一部漫画）。")
            }
        }
    }

    private func load() async {
        loading = true
        failure = ""
        works = nil
        drop()
        do {
            let data = try await model.api.call(base, timeout: 600) as? JSON ?? [:]
            let id = data.str("session_id")
            // 等的时候已经关掉了
            guard !Task.isCancelled else {
                clear(id)
                return
            }
            session = id
            warnings = data.strings("warnings")
            custom = data.obj("watch_folder").bool("custom_layout")
            tree.load(data, foldAfter: 2)
        } catch {
            failure = error.localizedDescription
        }
        loading = false
    }

    private func preview() async {
        busy = "preview"
        do {
            let data = try await model.api.call(base + "/preview", method: "POST", body: payload, timeout: 300) as? JSON ?? [:]
            works = data.list("items")
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = ""
    }

    private func save() async {
        busy = "save"
        do {
            let data = try await model.api.call(base, method: "POST", body: payload, timeout: 3600) as? JSON ?? [:]
            // 电脑上已经清掉了这次的会话
            session = ""
            message = data.str("message").isEmpty ? "已保存" : data.str("message")
            stale = data.list("stale")
            picked = Set(stale.map { $0.str("id") })
            model.comics.refresh()
            model.revision += 1
            await model.comicCatalog.loadTags(force: true)
            await load()
        } catch {
            message = ""
            model.toast.show(error.localizedDescription)
        }
        busy = ""
    }

    private func removeStale() async {
        busy = "trash"
        let ids = Array(picked)
        do {
            try await model.comicCatalog.trash(ids)
            stale.removeAll { picked.contains($0.str("id")) }
            picked = []
            model.comics.refresh()
            model.revision += 1
            model.toast.show("已移到回收站：\(ids.count) 部")
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = ""
    }

    private func reset() async {
        busy = "reset"
        do {
            _ = try await model.api.call(base, method: "DELETE")
            message = ""
            stale = []
            model.toast.show("已恢复自动判断")
            await load()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = ""
    }

    /// 不要了的会话让电脑清掉
    private func drop() {
        guard !session.isEmpty else { return }
        clear(session)
        session = ""
    }

    private func clear(_ id: String) {
        guard !id.isEmpty else { return }
        let api = model.api
        Task { _ = try? await api.call("/v1/comic/batch-upload/session/" + (id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? id), method: "DELETE") }
    }
}