import SwiftUI

// ---------- 「我的」里的工具页：数据库整理、存储管理、导入

// ---------- 数据库整理

struct OrganizePage: View {
    let model: NativeModel
    let content: ContentKind
    @State private var actions: [JSON] = []
    @State private var loading = false
    @State private var running = ""
    @State private var asking: JSON?
    @State private var result: (title: String, text: String)?

    var body: some View {
        List {
            if actions.isEmpty, !loading {
                ContentUnavailableView("暂无可用的整理功能", systemImage: "wand.and.stars")
            }
            Section {
                ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                    let implemented = action["implemented"] == nil || action.bool("implemented")
                    Button { asking = action } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(action.str("name").isEmpty ? action.str("action") : action.str("name")).foregroundStyle(.primary)
                                if !action.str("description").isEmpty {
                                    Text(action.str("description")).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 8)
                            if running == action.str("action") { ProgressView() }
                        }
                    }
                    .disabled(!implemented || !running.isEmpty)
                }
            } footer: {
                Text(content == .video ? "整理的是视频库，切到漫画看漫画的整理功能。" : "整理的是漫画库，切到视频看视频的整理功能。")
            }
        }
        .overlay { if loading, actions.isEmpty { ProgressView() } }
        .navigationTitle("数据库整理")
        .refreshable { await load() }
        .task { await load() }
        .alert(asking?.str("name") ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            Button("执行") { if let action = asking { Task { await run(action) } } }
            Button("取消", role: .cancel) {}
        } message: {
            Text(asking?.str("confirm_message").isEmpty == false ? asking!.str("confirm_message") : "确定执行吗？")
        }
        .alert(result?.title ?? "", isPresented: Binding(get: { result != nil }, set: { if !$0 { result = nil } })) {
            Button("知道了") {}
        } message: {
            Text(result?.text ?? "")
        }
    }

    private func load() async {
        loading = true
        let data = try? await model.api.object("/v1/organize/options", [("mode", content.rawValue)])
        actions = data?.list("options") ?? []
        loading = false
    }

    private func run(_ action: JSON) async {
        let key = action.str("action")
        running = key
        do {
            let data = try await model.api.call("/v1/organize/run", method: "POST", body: ["mode": content.rawValue, "action": key], timeout: 3600) as? JSON ?? [:]
            result = ("执行完成", Self.describe(key, data))
            model.revision += 1
            if content == .video { model.library.refresh() } else { model.comics.refresh() }
        } catch {
            model.toast.show(error.localizedDescription)
        }
        running = ""
    }

    /// 和网页一样把结果写成几行字
    static func describe(_ action: String, _ p: JSON) -> String {
        var summary = p.str("summary")
        if summary.isEmpty {
            switch action {
            case "repair_cover":
                summary = "修复封面完成：修复封面 \(p.obj("home").int("updated_cover_paths") + p.obj("recommendation").int("updated_cover_paths"))，回写页数 \(p.obj("home").int("rewritten_total_pages"))"
            case "deduplicate_by_title", "deduplicate_by_code":
                summary = "查重完成：本地库 \(p.obj("home").int("moved_to_trash")) 条，预览库 \(p.obj("recommendation").int("moved_to_trash")) 条"
            case "enrich_local_metadata":
                summary = "LOCAL 补全完成：成功 \(p.int("updated_records"))，无匹配 \(p.int("skipped_no_match"))"
            default:
                summary = "数据库整理已完成"
            }
        }
        var lines = [summary]
        if action == "enrich_local_metadata" || action == "refetch_local_metadata" {
            lines.append("处理候选：\(p.int("processed_candidates"))")
            lines.append("无匹配：\(p.int("skipped_no_match"))")
            if action == "enrich_local_metadata" { lines.append("已补全跳过：\(p.int("skipped_already_enriched"))") }
            let codes = p.strings("no_match_codes")
            if !codes.isEmpty {
                lines.append("没获取到的番号：" + codes.prefix(20).joined(separator: "、") + (codes.count > 20 ? " 等 \(codes.count) 个" : ""))
            }
            let titles = p.strings("no_match_titles")
            if !titles.isEmpty {
                lines.append("没匹配到的漫画（\(titles.count) 本）：")
                lines += titles.prefix(10).map { "· " + ($0.count > 40 ? String($0.prefix(40)) + "…" : $0) }
                if titles.count > 10 { lines.append("…… 等 \(titles.count) 本") }
            }
            if p.int("updated_ratings") > 0 { lines.append("更新评分：\(p.int("updated_ratings"))") }
            for (platform, count) in p.obj("matched_by_platform") {
                lines.append("\(platform.uppercased()) 命中：\((count as? NSNumber)?.intValue ?? 0)")
            }
        } else if action == "deduplicate_by_title" || action == "deduplicate_by_code" {
            lines.append("本地库移入回收站：\(p.obj("home").int("moved_to_trash"))")
            lines.append("预览库移入回收站：\(p.obj("recommendation").int("moved_to_trash"))")
        }
        return lines.joined(separator: "\n")
    }
}

// ---------- 存储管理

struct StoragePage: View {
    let model: NativeModel
    @State private var overview: JSON = [:]
    @State private var loading = false
    @State private var ranking = "local_comics"
    @State private var rankings: [String: [JSON]] = [:]
    @State private var rankingTotals: [String: Int] = [:]
    @State private var rankingLoading = false
    @State private var clearing: JSON?
    @State private var busy = ""

    private let tabs = [("local_comics", "本地漫画"), ("local_videos", "本地视频"), ("preview_comics", "预览漫画"),
                        ("preview_videos", "预览视频"), ("other", "其他文件")]

    private static let clearMessages = [
        "local_video_preview": "将删除本地库视频已下载的预览片段（只删 hls 目录和 preview.* 文件，不动视频源文件、封面和截图），之后可在视频详情页重新下载。",
        "video_preview_page_cache": "将清理预览库视频的本地封面、截图和预览视频缓存，并重置对应本地缓存字段。",
        "comic_preview_cache": "将清理预览库已缓存的漫画页面，下次打开时会重新缓存。",
        "video_cache": "将删除进度条截图和提取的内嵌字幕，之后播放时会重新生成，不动视频文件和封面。",
        "cache": "将清理订阅封面、缩略图等临时缓存；进行中的本地导入会话会保留。"
    ]

    private var modules: [JSON] { overview.list("modules") }

    var body: some View {
        List {
            Section { summary }
            let notes = overview.strings("notes")
            if !notes.isEmpty {
                Section {
                    ForEach(notes, id: \.self) { Label($0, systemImage: "info.circle").font(.footnote) }
                }
            }
            Section("分模块") {
                ForEach(Array(modules.enumerated()), id: \.offset) { _, module in moduleRow(module) }
            }
            Section {
                Picker("分类", selection: $ranking) {
                    ForEach(tabs.indices, id: \.self) { index in
                        let tab = tabs[index]
                        Text(rankingTotals[tab.0].map { "\(tab.1) \($0)" } ?? tab.1).tag(tab.0)
                    }
                }
                if rankingLoading {
                    HStack { ProgressView(); Text("正在扫描，请稍候…").foregroundStyle(.secondary) }
                } else if let items = rankings[ranking] {
                    if items.isEmpty {
                        Text("暂无可统计的本地文件").foregroundStyle(.secondary)
                    }
                    ForEach(Array(items.enumerated()), id: \.offset) { index, item in rankRow(index, item) }
                } else {
                    Button("查询排行") { Task { await loadRanking() } }
                }
            } header: {
                Text("大文件排行")
            } footer: {
                Text("排行要扫描文件，点了才查，避免一进页面就卡。")
            }
        }
        .overlay { if loading, overview.isEmpty { ProgressView() } }
        .navigationTitle("存储管理")
        .refreshable { await load() }
        .task { await load() }
        .onChange(of: ranking) { if rankings[ranking] == nil { Task { await loadRanking() } } }
        .alert("清理\(clearing?.str("label") ?? "")", isPresented: Binding(get: { clearing != nil }, set: { if !$0 { clearing = nil } })) {
            Button("清理", role: .destructive) { if let module = clearing { Task { await clear(module) } } }
            Button("取消", role: .cancel) {}
        } message: {
            Text((Self.clearMessages[clearing?.str("cache_type") ?? ""] ?? "只会清理缓存目录，不会删除本地库真实内容。") + "确定继续吗？")
        }
    }

    private var summary: some View {
        let total = overview.obj("total")
        let disk = overview.obj("disk")
        let size = modules.reduce(0.0) { $0 + $1.num("size_bytes") }
        let local = modules.filter { ["local_comics", "local_videos"].contains($0.str("key")) }.reduce(0.0) { $0 + $1.num("size_bytes") }
        let clearable = modules.filter { $0.bool("clearable") }.reduce(0.0) { $0 + $1.num("size_bytes") }
        return VStack(alignment: .leading, spacing: 12) {
            Text("占用空间").font(.caption).foregroundStyle(.secondary)
            Text(total.str("size_label").isEmpty ? "—" : total.str("size_label")).font(.largeTitle.weight(.bold)).monospacedDigit()
            // 各模块占比
            GeometryReader { geo in
                HStack(spacing: 1) {
                    ForEach(Array(modules.filter { $0.num("size_bytes") > 0 }.enumerated()), id: \.offset) { _, module in
                        Rectangle()
                            .fill(moduleColor(module.str("color")))
                            .frame(width: size > 0 ? max(2, geo.size.width * module.num("size_bytes") / size) : 0)
                    }
                }
            }
            .frame(height: 10)
            .clipShape(.capsule)
            Text("共 \(total.int("file_count")) 个文件：data 目录 \(total.str("data_size_label").isEmpty ? total.str("size_label") : total.str("data_size_label"))，引用的原文件 \(total.str("soft_ref_size_label").isEmpty ? "0 B" : total.str("soft_ref_size_label"))" + (total.num("program_size_bytes") > 0 ? "，程序与桌面端 \(total.str("program_size_label"))" : "") + "。引用的原文件只统计，不会被删除。")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                fact("本地内容", Format.size(local))
                fact("可清理缓存", Format.size(clearable))
                if disk.num("total_bytes") > 0 { fact("磁盘剩余", disk.str("free_label")) }
            }
        }
        .padding(.vertical, 6)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        VStack(spacing: 2) {
            Text(value.isEmpty ? "0 B" : value).font(.subheadline.weight(.semibold)).monospacedDigit()
            Text(label).font(.caption2).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private func moduleRow(_ module: JSON) -> some View {
        let total = overview.obj("total").num("size_bytes")
        let percent = total > 0 && module.num("size_bytes") > 0 ? max(1, Int((module.num("size_bytes") / total * 100).rounded())) : 0
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(moduleColor(module.str("color"))).frame(width: 10, height: 10)
                Text(module.str("label")).font(.subheadline.weight(.semibold))
                Spacer()
                Text(module.str("size_label")).font(.subheadline.weight(.semibold)).monospacedDigit()
                Text("\(percent)%").font(.caption).foregroundStyle(.secondary).monospacedDigit().frame(minWidth: 34, alignment: .trailing)
            }
            if !module.str("description").isEmpty {
                Text(module.str("description")).font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(module.list("breakdown").enumerated()), id: \.offset) { _, part in
                HStack {
                    Text(part.str("label")).font(.caption)
                    Text("\(part.int("file_count")) 文件").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Text(part.str("size_label")).font(.caption).monospacedDigit()
                }
            }
            HStack {
                Text("\(module.int("file_count")) 文件").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                if module.bool("clearable") {
                    if busy == module.str("cache_type") {
                        ProgressView()
                    } else {
                        Button("清理", role: .destructive) { clearing = module }.buttonStyle(.borderless).font(.footnote)
                    }
                } else if let target = moduleTarget(module.str("key")) {
                    Button("查看") { open(target) }.buttonStyle(.borderless).font(.footnote)
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func rankRow(_ index: Int, _ item: JSON) -> some View {
        let kind = item.str("content_type")
        let openable = kind == "comic" || kind == "video"
        return Button {
            guard openable else { return }
            let content: ContentKind = kind == "video" ? .video : .comic
            let id = item.str("id")
            if item.str("source") == "preview" {
                model.minePath.append(.preview(id, content))
            } else {
                model.minePath.append(content == .video ? .video(id) : .comic(id))
            }
        } label: {
            HStack(spacing: 10) {
                Text(String(format: "%02d", index + 1)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.str("title").isEmpty ? item.str("id") : item.str("title")).font(.subheadline).foregroundStyle(.primary).lineLimit(1)
                    let detail = [kind == "file" ? (item.str("relative_path").isEmpty ? item.str("id") : item.str("relative_path")) : "\(item.int("file_count")) 文件",
                                  item.str("path_kind"), item.bool("is_soft_ref") ? "含引用的原文件" : ""].filter { !$0.isEmpty }.joined(separator: " · ")
                    Text(detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Text(item.str("size_label")).font(.subheadline.monospacedDigit())
                if openable { Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary) }
            }
        }
        .disabled(!openable)
    }

    private func moduleTarget(_ key: String) -> (ContentKind, Bool)? {
        switch key {
        case "local_comics": (.comic, false)
        case "local_videos", "video_images", "local_video_previews": (.video, false)
        case "comic_preview_cache": (.comic, true)
        case "video_preview_page_cache": (.video, true)
        default: nil
        }
    }

    private func open(_ target: (ContentKind, Bool)) {
        model.emit?("mode.set", ["mode": target.0.rawValue])
        model.minePath = []
        model.emit?("navigate", ["path": target.1 ? "/preview" : "/library"])
    }

    private func load() async {
        loading = true
        if let data = try? await model.api.object("/v1/config/storage/overview") { overview = data }
        loading = false
    }

    private func loadRanking() async {
        let key = ranking
        rankingLoading = true
        if let data = try? await model.api.object("/v1/config/storage/ranking", [("category", key), ("limit", "12")]) {
            let items = data.list("items")
            rankings[key] = items
            rankingTotals[key] = data["total"] is NSNumber ? data.int("total") : items.count
        } else {
            model.toast.show("查询排行失败")
        }
        rankingLoading = false
    }

    private func clear(_ module: JSON) async {
        let type = module.str("cache_type")
        busy = type
        do {
            let data = try await model.api.call("/v1/config/cache/clear-specific", method: "DELETE", body: ["cache_type": type], timeout: 600) as? JSON ?? [:]
            model.toast.show("已释放 \(data.str("freed_size_mb").isEmpty ? "0" : data.str("freed_size_mb")) MB")
            rankings = [:]
            rankingTotals = [:]
            await load()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = ""
    }
}

/// 模块颜色（"#59a0ff"），没有就灰色
private func moduleColor(_ text: String) -> Color {
    text.hasPrefix("#") && text.count == 7 ? Color(hex: text) : .gray
}

// ---------- 导入：文件夹同步、ID 导入、一次性导入

struct ImportCenterPage: View {
    let model: NativeModel
    let content: ContentKind
    @State private var tab = 1

    var body: some View {
        VStack(spacing: 0) {
            Picker("导入方式", selection: $tab) {
                Text("文件夹同步").tag(1)
                Text("ID 导入").tag(2)
                Text("一次性导入").tag(0)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            switch tab {
            case 0:
                if content == .video { VideoImportEntry(model: model) } else { ComicImportPanel(model: model) { tab = 1 } }
            case 1: FolderSyncPanel(model: model, content: content)
            default: IdImportPanel(model: model, content: content)
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle(content == .video ? "导入视频" : "导入漫画")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// 视频的本地导入已经有原生面板了
private struct VideoImportEntry: View {
    let model: NativeModel

    var body: some View {
        List {
            Section {
                Button { model.sheet = .importVideos } label: {
                    Label("从电脑上的文件夹导入视频", systemImage: "folder.badge.plus")
                }
            } footer: {
                Text("选电脑上的文件夹，按番号联网补全（影片），或按文件名导入（普通视频）。可以引用原位置，也可以移进库目录。")
            }
        }
    }
}

// ---------- 漫画本地导入：解析目录 → 标记作者层 / 作品层 / 标签层 → 提交

private struct ImportNode {
    let id: String
    let name: String
    let relPath: String
    let total: Int
    let direct: Int
    let parent: String?
    let children: [String]
}

private enum MarkMode: String, CaseIterable, Identifiable {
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

private struct ComicImportPanel: View {
    let model: NativeModel
    let onWatch: () -> Void
    @State private var path = ""
    @State private var reference = true
    @State private var password = ""
    @State private var parsing = false
    @State private var committing = false
    @State private var confirmMove = false
    @State private var session = ""
    @State private var cleanRoot = ""
    @State private var warnings: [String] = []
    @State private var nodes: [String: ImportNode] = [:]
    @State private var assignments: [String: String] = [:]
    @State private var tagAssignments: [String: Bool] = [:]
    @State private var collapsed: Set<String> = []
    @State private var mark = MarkMode.work
    @State private var selected = ""
    @State private var recoverable: [JSON] = []
    @State private var summary: JSON?
    @State private var parsedPath = ""
    @State private var offerWatch = false

    var body: some View {
        List {
            Section {
                NavigationLink {
                    DirectoryBrowser(model: model, path: $path)
                } label: {
                    LabeledContent("文件夹", value: path.isEmpty ? "选择电脑上的文件夹" : path)
                }
                TextField("或输入路径（文件夹或压缩包），例如 D:\\漫画", text: $path)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                Toggle("引用导入（不动原文件）", isOn: $reference)
                if reference {
                    SecureField("压缩包密码（可选）", text: $password)
                }
                Button {
                    if reference { Task { await parse() } } else { confirmMove = true }
                } label: {
                    HStack {
                        Text("解析目录")
                        if parsing { Spacer(); ProgressView() }
                    }
                }
                .disabled(path.trimmingCharacters(in: .whitespaces).isEmpty || parsing)
                if let last = recoverable.first, session.isEmpty {
                    Button("继续上次没完成的导入") { Task { await resume(last.str("session_id")) } }
                }
            } header: {
                Text("1. 导入源")
            } footer: {
                Text(reference ? "引用：文件留在原位置，库里只记录路径。支持文件夹和单层 zip / rar / 7z / cbz / cbr。"
                     : "托管：把文件移进库目录。中断或断电可能损坏数据，请先备份。")
            }

            if !session.isEmpty {
                Section {
                    Picker("点目录时标记为", selection: $mark) {
                        ForEach(MarkMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    ForEach(rows, id: \.id) { row in treeRow(row) }
                    HStack {
                        Button("恢复默认标记") { assignments = defaults(); tagAssignments = [:]; summary = nil }
                        Spacer()
                        Button("清空全部标记", role: .destructive) { assignments = [:]; tagAssignments = [:]; summary = nil }
                    }
                    .buttonStyle(.borderless)
                    .font(.footnote)
                } header: {
                    Text("2. 标记层级")
                } footer: {
                    Text("点一个目录，会把它和同一层的目录一起标成上面选的层。作者层在上、作品层在下；作品层下面的子目录当章节。标签层可以叠加，目录名会变成标签。")
                }
                if !warnings.isEmpty {
                    Section("导入警告") {
                        ForEach(warnings, id: \.self) { Text($0).font(.caption).foregroundStyle(.orange) }
                    }
                }
                Section {
                    Button {
                        Task { await commit() }
                    } label: {
                        HStack {
                            Text("提交导入").fontWeight(.semibold)
                            if committing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(committing)
                    Button("放弃这次导入", role: .destructive) { Task { await clearSession() } }
                } header: {
                    Text("3. 提交")
                } footer: {
                    Text("会话：\(session)" + (cleanRoot.isEmpty ? "" : "\n缓冲目录：\(cleanRoot)"))
                }
            }
            if let summary {
                Section("结果") {
                    LabeledContent("状态", value: summary.str("status"))
                    LabeledContent("导入", value: "\(summary.int("imported_count"))")
                    LabeledContent("失败", value: "\(summary.int("failed_count"))")
                    ForEach(Array(summary.list("failed_items").prefix(10).enumerated()), id: \.offset) { _, item in
                        Text([item.str("rel_path"), item.str("reason"), item.str("error")].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.red)
                    }
                }
            }
        }
        .disabled(committing)
        .task { await loadRecoverable() }
        .confirmationDialog("托管导入会把源文件移进库目录，中断可能损坏数据。确定吗？", isPresented: $confirmMove, titleVisibility: .visible) {
            Button("继续解析") { Task { await parse() } }
        }
        .alert("设为同步文件夹？", isPresented: $offerWatch) {
            Button("设为同步") { Task { await addWatch() } }
            Button("不用了", role: .cancel) {}
        } message: {
            Text("以后放进「\(parsedPath)」的新漫画会自动以引用方式导入本地库，文件被删除时也会提醒你清理。")
        }
    }

    // ---------- 目录树

    private struct Row {
        let id: String
        let depth: Int
        let node: ImportNode
    }

    private var rows: [Row] {
        var result: [Row] = []
        func walk(_ id: String, _ depth: Int) {
            guard let node = nodes[id] else { return }
            result.append(Row(id: id, depth: depth, node: node))
            guard !collapsed.contains(id) else { return }
            for child in node.children { walk(child, depth + 1) }
        }
        walk(".", 0)
        return result
    }

    private func treeRow(_ row: Row) -> some View {
        let parent = row.node.parent
        let role = parent.flatMap { assignments[$0] } ?? ""
        let isTag = parent.map { tagAssignments[$0] == true } ?? false
        return HStack(spacing: 6) {
            if !row.node.children.isEmpty {
                Button {
                    if collapsed.contains(row.id) { collapsed.remove(row.id) } else { collapsed.insert(row.id) }
                } label: {
                    Image(systemName: collapsed.contains(row.id) ? "chevron.right" : "chevron.down").font(.caption2.weight(.bold)).frame(width: 16)
                }
                .buttonStyle(.borderless)
            } else {
                Color.clear.frame(width: 16)
            }
            Button {
                selected = row.id
                apply(row.id)
            } label: {
                HStack(spacing: 6) {
                    Text(row.id == "." ? "根目录" : row.node.name).lineLimit(1).foregroundStyle(.primary)
                    Text("\(row.node.total) 图").font(.caption2).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if role == "author" { roleTag("作者", .green) }
                    if role == "work" { roleTag("作品", .blue) }
                    if isTag { roleTag("标签", .orange) }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.borderless)
        }
        .padding(.leading, CGFloat(min(row.depth, 8)) * 14)
        .listRowBackground(selected == row.id ? Color.accentColor.opacity(0.12) : nil)
    }

    private func roleTag(_ text: String, _ tint: Color) -> some View {
        Text(text).font(.caption2.weight(.semibold)).foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(tint, in: .rect(cornerRadius: 4))
    }

    // ---------- 标记规则（和网页一样）

    private func isAncestorOrSame(_ ancestor: String, _ node: String) -> Bool {
        var current: String? = node
        while let id = current {
            if id == ancestor { return true }
            current = nodes[id]?.parent
        }
        return false
    }

    private func layerOrder(_ existing: String, _ target: String) -> (Bool, Bool) {
        var existingAbove = false
        var targetAbove = false
        for a in nodes[existing]?.children ?? [] {
            for b in nodes[target]?.children ?? [] {
                if isAncestorOrSame(a, b) { existingAbove = true }
                if isAncestorOrSame(b, a) { targetAbove = true }
            }
        }
        return (existingAbove, targetAbove)
    }

    private func conflict(_ existing: String, _ target: String) -> Bool {
        let order = layerOrder(existing, target)
        return order.0 || order.1
    }

    private func shouldRemove(_ existingRole: String, _ role: String, _ existing: String, _ target: String) -> Bool {
        guard conflict(existing, target) else { return false }
        if existingRole == role { return true }
        let order = layerOrder(existing, target)
        if existingRole == "author", role == "work" { return !order.0 }
        if existingRole == "work", role == "author" { return !order.1 }
        return true
    }

    private func marked(_ target: String, _ role: String, _ base: [String: String]) -> [String: String] {
        var next = base
        if role == "clear" {
            next[target] = nil
            return next
        }
        for (existing, existingRole) in base where existing != target {
            if shouldRemove(existingRole, role, existing, target) { next[existing] = nil }
        }
        next[target] = role
        return next
    }

    private func apply(_ id: String) {
        guard let node = nodes[id] else { return }
        let parent = node.parent ?? node.id
        switch mark {
        case .tag: tagAssignments[parent] = true
        case .clear:
            assignments = marked(parent, "clear", assignments)
            tagAssignments[parent] = nil
        default: assignments = marked(parent, mark.rawValue, assignments)
        }
        summary = nil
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
        for node in withImages {
            var work = node
            if chapterLike(node.name), let parent = node.parent, let up = nodes[parent] { work = up }
            result = marked(work.parent ?? work.id, "work", result)
        }
        if root.direct > 0 { result = marked(".", "work", result) }
        return result
    }

    // ---------- 接口

    private func setPayload(_ payload: JSON) {
        session = payload.str("session_id")
        cleanRoot = payload.str("clean_root")
        warnings = payload.strings("warnings")
        summary = nil
        collapsed = []
        var map: [String: ImportNode] = [:]
        func walk(_ node: JSON, _ parent: String?) {
            let id = node.str("id")
            let children = node.list("children")
            map[id] = ImportNode(id: id, name: node.str("real_name"), relPath: node.str("rel_path"), total: node.int("total_images"),
                                 direct: node.int("direct_images"), parent: parent, children: children.map { $0.str("id") })
            for child in children { walk(child, id) }
        }
        let tree = payload.obj("tree")
        if !tree.isEmpty { walk(tree, nil) }
        nodes = map
        let saved = payload.obj("saved_assignments").compactMapValues { $0 as? String }
        assignments = saved.isEmpty ? defaults() : saved
        tagAssignments = payload.obj("saved_tag_assignments").compactMapValues { ($0 as? NSNumber)?.boolValue }
        selected = nodes["."]?.children.first ?? "."
        if (nodes["."]?.total ?? 0) == 0 { warnings.insert("没有识别到可以导入的图片，看看下面的警告和压缩包格式。", at: 0) }
    }

    private func loadRecoverable() async {
        let data = try? await model.api.object("/v1/comic/batch-upload/session/recoverable", [("limit", "10")])
        recoverable = data?.list("sessions") ?? []
    }

    private func parse() async {
        let source = path.trimmingCharacters(in: .whitespaces)
        parsing = true
        var body: JSON = ["source_path": source, "import_mode": reference ? "softlink_ref" : "hardlink_move"]
        if reference, !password.trimmingCharacters(in: .whitespaces).isEmpty { body["archive_password"] = password.trimmingCharacters(in: .whitespaces) }
        do {
            let data = try await model.api.call("/v1/comic/batch-upload/session/from-path", method: "POST", body: body, timeout: 3600) as? JSON ?? [:]
            setPayload(data)
            parsedPath = reference ? source : ""
            model.toast.show("解析完成")
            await loadRecoverable()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        parsing = false
    }

    private func resume(_ id: String) async {
        parsing = true
        do {
            let data = try await model.api.call("/v1/comic/batch-upload/session/resume", method: "POST", body: ["session_id": id], timeout: 3600) as? JSON ?? [:]
            setPayload(data)
            model.toast.show("已恢复上次会话")
            await loadRecoverable()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        parsing = false
    }

    private func commit() async {
        committing = true
        do {
            let result = try await model.api.call("/v1/comic/batch-upload/session/commit", method: "POST",
                                                  body: ["session_id": session, "assignments": assignments, "tag_assignments": tagAssignments],
                                                  timeout: 3600) as? JSON ?? [:]
            summary = result
            if result.int("imported_count") > 0 {
                model.comics.refresh()
                await model.comicCatalog.loadTags(force: true)
            }
            let failed = result.int("failed_count")
            model.toast.show(failed > 0 ? "部分失败：成功 \(result.int("imported_count"))，失败 \(failed)" : "导入完成：\(result.int("imported_count")) 部")
            if result.bool("session_removed") {
                session = ""
                nodes = [:]
                assignments = [:]
                tagAssignments = [:]
                warnings = []
            }
            if failed == 0, !parsedPath.isEmpty {
                let known = await watched(parsedPath)
                if !known { offerWatch = true }
            }
        } catch {
            model.toast.show(error.localizedDescription)
        }
        committing = false
    }

    private func clearSession() async {
        if !session.isEmpty { _ = try? await model.api.call("/v1/comic/batch-upload/session/" + (session.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? session), method: "DELETE") }
        session = ""
        nodes = [:]
        assignments = [:]
        tagAssignments = [:]
        warnings = []
        summary = nil
        await loadRecoverable()
        model.toast.show("会话已清理")
    }

    private func normalized(_ text: String) -> String {
        var value = text.replacingOccurrences(of: "/", with: "\\").lowercased()
        while value.hasSuffix("\\") { value.removeLast() }
        return value
    }

    private func watched(_ folder: String) async -> Bool {
        guard let data = try? await model.api.object("/v1/local-library/watch") else { return true }
        return data.list("folders").contains { $0.str("content_type") == "comic" && normalized($0.str("path")) == normalized(folder) }
    }

    private func addWatch() async {
        do {
            _ = try await model.api.call("/v1/local-library/watch/folders", method: "POST",
                                         body: ["content_type": "comic", "path": parsedPath, "grouping_mode": "smart", "video_kind": ""])
            model.toast.show("已设为同步文件夹")
            onWatch()
        } catch {
            model.toast.show(error.localizedDescription)
        }
    }
}

// ---------- 文件夹同步

private struct FolderSyncPanel: View {
    let model: NativeModel
    let content: ContentKind
    @State private var overview: JSON = [:]
    @State private var draft = ""
    @State private var draftKind = ""
    @State private var adding = false
    @State private var syncing = ""
    @State private var syncingAll = false
    @State private var queueing = false
    @State private var missingCount = 0
    @State private var removing: JSON?
    @State private var showMissing = false
    @State private var kindChange: (JSON, String)?

    private let intervals = [(10, "每 10 分钟"), (30, "每 30 分钟"), (60, "每小时"), (180, "每 3 小时"), (720, "每 12 小时"), (1440, "每天")]
    private var folders: [JSON] { overview.list("folders").filter { $0.str("content_type") == content.rawValue } }
    private var processing: JSON { overview.obj("processing") }

    var body: some View {
        List {
            Section {
                Toggle("定时自动同步", isOn: Binding(get: { overview.bool("auto_sync") }, set: { value in Task { await settings(["auto_sync": value]) } }))
                Picker("同步间隔", selection: Binding(get: { overview.int("interval_minutes") }, set: { value in Task { await settings(["interval_minutes": value]) } })) {
                    ForEach(intervals.indices, id: \.self) { Text(intervals[$0].1).tag(intervals[$0].0) }
                }
                .disabled(!overview.bool("auto_sync"))
                Button {
                    Task { await syncAll() }
                } label: {
                    HStack {
                        Text("立即全部同步")
                        if syncingAll { Spacer(); ProgressView() }
                    }
                }
                .disabled(syncingAll || !syncing.isEmpty || overview.list("folders").allSatisfy { !$0.bool("enabled") })
            } header: {
                Text("自动导入")
            } footer: {
                let last = overview.str("last_auto_sync_at")
                Text("新放进这些文件夹的内容会按间隔以引用方式自动导入，已导入过的自动跳过。" + (last.isEmpty ? "还没有执行过全部同步。" : "上次全部同步：\(Format.added(last))。"))
            }

            if content == .video {
                Section {
                    Toggle("导入后自动补全视频", isOn: Binding(get: { overview["auto_process_videos"] == nil || overview.bool("auto_process_videos") },
                                                         set: { value in Task { await settings(["auto_process_videos": value]) } }))
                    HStack {
                        Text(processingText).font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button("处理现有视频") { Task { await processExisting() } }.buttonStyle(.borderless).disabled(queueing)
                    }
                } footer: {
                    Text("能识别番号的先按番号补全标题、封面、演员；仍然没有封面的再截图生成封面。")
                }
            }

            Section {
                NavigationLink {
                    DirectoryBrowser(model: model, path: $draft)
                } label: {
                    LabeledContent("文件夹", value: draft.isEmpty ? "选择电脑上的文件夹" : draft)
                }
                TextField(content == .video ? "或输入路径，例如 D:\\Videos" : "或输入路径，例如 D:\\Comics", text: $draft)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                if content == .video {
                    Picker("类型", selection: $draftKind) {
                        Text("影片").tag("")
                        Text("普通视频").tag("general")
                    }
                }
                Button {
                    Task { await add() }
                } label: {
                    HStack {
                        Text("添加文件夹")
                        if adding { Spacer(); ProgressView() }
                    }
                }
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || adding)
            } header: {
                Text(content == .video ? "视频文件夹" : "漫画文件夹")
            } footer: {
                Text(content == .video ? "影片按番号联网补全，「P1 / P2」「上 / 下」合并为分P；普通视频不联网，按文件夹浏览。" : "自动识别作者 / 作品 / 章节层级，子文件夹（如「第1话」）作为章节。")
            }

            Section {
                if folders.isEmpty {
                    Text("还没有监视的\(content.noun)文件夹").foregroundStyle(.secondary)
                }
                ForEach(Array(folders.enumerated()), id: \.offset) { _, folder in folderRow(folder) }
                Button {
                    showMissing = true
                } label: {
                    LabeledContent("检查失效文件") {
                        if missingCount > 0 { Text("\(missingCount)").foregroundStyle(.red) }
                    }
                }
            } header: {
                Text("已监视")
            }
        }
        .refreshable { await load() }
        .task { await load() }
        .sheet(isPresented: $showMissing, onDismiss: { Task { await loadMissing() } }) {
            MissingSheet(model: model, content: content)
        }
        .confirmationDialog("不再自动同步「\(removing?.str("path") ?? "")」？已经导入的内容会保留。",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("移除监视", role: .destructive) { if let folder = removing { Task { await remove(folder) } } }
        }
        .alert(kindChange?.1 == "general" ? "改为普通视频" : "改为影片", isPresented: Binding(get: { kindChange != nil }, set: { if !$0 { kindChange = nil } })) {
            Button("修改") {
                if let change = kindChange {
                    Task { await update(change.0, ["video_kind": change.1.isEmpty ? "movie" : change.1]) }
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(kindChange?.1 == "general" ? "这个文件夹里已经导入的视频也会改成普通视频：不再按番号联网，按文件夹浏览。" : "这个文件夹里已经导入的视频也会改成影片，能识别出番号的会按番号联网补全。")
        }
    }

    private var processingText: String {
        let queued = processing.int("queued")
        let running = !processing.str("running_id").isEmpty
        if running || queued > 0 { return "正在处理，剩余 \(queued + (running ? 1 : 0)) 个" }
        if processing.int("done") > 0 {
            return "本次已处理 \(processing.int("done")) 个：补全 \(processing.int("enriched"))，生成封面 \(processing.int("thumbnails"))"
        }
        return "队列空闲"
    }

    private func folderRow(_ folder: JSON) -> some View {
        let id = folder.str("id")
        let running = syncing == id || overview.str("running_folder_id") == id
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "folder").foregroundStyle(folder.bool("enabled") ? Color.accentColor : .secondary)
                Text(folder.str("path")).font(.subheadline).lineLimit(2).textSelection(.enabled)
                if !folder.bool("exists") { Text("不可访问").font(.caption2).foregroundStyle(.red) }
            }
            Group {
                if running {
                    Text("正在同步…")
                } else if !folder.str("last_sync_at").isEmpty {
                    Text((folder.str("last_status") == "error" ? "同步失败" : "已同步") + " · " + Format.added(folder.str("last_sync_at")) + " · " + folder.str("last_message"))
                        .foregroundStyle(folder.str("last_status") == "error" ? Color.red : Color.secondary)
                } else {
                    Text("尚未同步")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            HStack(spacing: 12) {
                Toggle("自动", isOn: Binding(get: { folder.bool("enabled") }, set: { value in Task { await update(folder, ["enabled": value]) } }))
                    .labelsHidden()
                if content == .video {
                    Menu {
                        Picker("类型", selection: Binding(get: { folder.str("video_kind") }, set: { kindChange = (folder, $0) })) {
                            Text("影片").tag("")
                            Text("普通视频").tag("general")
                        }
                        if folder.str("video_kind") != "general" {
                            Picker("导入粒度", selection: Binding(get: { folder.str("grouping_mode").isEmpty ? "smart" : folder.str("grouping_mode") },
                                                              set: { value in Task { await update(folder, ["grouping_mode": value]) } })) {
                                Text("智能识别分P").tag("smart")
                                Text("每个视频单独").tag("per_file")
                                Text("按目录合并").tag("leaf_dir")
                            }
                        }
                    } label: {
                        Text(folder.str("video_kind") == "general" ? "普通视频" : "影片").font(.footnote)
                    }
                }
                Spacer()
                Button("立即同步") { Task { await sync(folder) } }
                    .buttonStyle(.borderless)
                    .font(.footnote)
                    .disabled(!syncing.isEmpty || syncingAll)
                Button { removing = folder } label: { Image(systemName: "trash") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.red)
                    .accessibilityLabel("移除监视")
            }
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        if let data = try? await model.api.object("/v1/local-library/watch") { overview = data }
        await loadMissing()
    }

    private func loadMissing() async {
        let data = try? await model.api.object("/v1/local-library/missing", [("content_type", content.rawValue)])
        missingCount = data?.int("count") ?? 0
    }

    private func settings(_ body: JSON) async {
        do {
            overview = try await model.api.call("/v1/local-library/watch/settings", method: "PUT", body: body) as? JSON ?? overview
        } catch {
            model.toast.show(error.localizedDescription)
        }
    }

    private func afterImport() {
        if content == .video { model.library.refresh() } else { model.comics.refresh() }
    }

    private func add() async {
        adding = true
        do {
            let folder = try await model.api.call("/v1/local-library/watch/folders", method: "POST",
                                                  body: ["content_type": content.rawValue, "path": draft.trimmingCharacters(in: .whitespaces),
                                                         "grouping_mode": "smart", "video_kind": content == .video ? draftKind : ""]) as? JSON ?? [:]
            draft = ""
            await load()
            model.toast.show("已添加，开始首次同步")
            adding = false
            if !folder.str("id").isEmpty { await sync(folder) }
        } catch {
            model.toast.show(error.localizedDescription)
        }
        adding = false
    }

    private func update(_ folder: JSON, _ body: JSON) async {
        do {
            _ = try await model.api.call("/v1/local-library/watch/folders/" + folder.str("id"), method: "PUT", body: body)
            await load()
            if body["video_kind"] != nil { afterImport() }
        } catch {
            model.toast.show(error.localizedDescription)
        }
    }

    private func remove(_ folder: JSON) async {
        do {
            _ = try await model.api.call("/v1/local-library/watch/folders/" + folder.str("id"), method: "DELETE")
            await load()
        } catch {
            model.toast.show(error.localizedDescription)
        }
    }

    private func sync(_ folder: JSON) async {
        syncing = folder.str("id")
        do {
            let result = try await model.api.call("/v1/local-library/watch/folders/\(folder.str("id"))/sync", method: "POST", timeout: 1800) as? JSON ?? [:]
            model.toast.show(result.str("message").isEmpty ? (result.str("status") == "error" ? "同步失败" : "同步完成") : result.str("message"))
            await load()
            afterImport()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        syncing = ""
    }

    private func syncAll() async {
        syncingAll = true
        do {
            let result = try await model.api.call("/v1/local-library/watch/sync", method: "POST", timeout: 3600) as? JSON ?? [:]
            let message = result.int("imported") > 0 ? "新增 \(result.int("imported")) 项" : "没有新内容"
            model.toast.show(result.int("failed") > 0 ? "\(message)，\(result.int("failed")) 个文件夹同步失败" : message)
            await load()
            model.library.refresh()
            model.comics.refresh()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        syncingAll = false
    }

    private func processExisting() async {
        queueing = true
        do {
            let result = try await model.api.call("/v1/local-library/videos/process-existing", method: "POST") as? JSON ?? [:]
            model.toast.show(result.int("queued") > 0 ? "已加入队列：\(result.int("queued")) 个视频" : "没有需要处理的视频")
            await load()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        queueing = false
    }
}

// ---------- ID 导入：按平台的 ID / 番号建在线导入任务

private struct IdImportPanel: View {
    let model: NativeModel
    let content: ContentKind
    @State private var batch = false
    @State private var target = "home"
    @State private var platforms: [(String, String)] = []
    @State private var platform = ""
    @State private var text = ""
    @State private var busy = false
    @State private var autoDownload = true

    var body: some View {
        Form {
            Section {
                Picker("方式", selection: $batch) {
                    Text(content == .video ? "单个番号" : "单个 ID").tag(false)
                    Text("批量").tag(true)
                }
                .pickerStyle(.segmented)
                Picker("导入到", selection: $target) {
                    Text("本地库").tag("home")
                    Text("预览库").tag("recommendation")
                }
                .pickerStyle(.segmented)
                if target == "recommendation" {
                    Toggle("自动下载封面和预览", isOn: Binding(get: { autoDownload }, set: { value in
                        autoDownload = value
                        Task { _ = try? await model.api.call("/v1/config", method: "PUT", body: ["auto_download_preview_assets_for_preview_import": value]) }
                    }))
                }
            } footer: {
                Text(target == "home" ? "直接加入本地库。" : "先进预览库，再决定要不要留下。搜索、订阅等其他入口的导入也按这个下载设置。")
            }
            Section("来源平台") {
                if platforms.isEmpty {
                    Text("当前模式暂无可用平台，到电脑上的第三方配置里启用").foregroundStyle(.secondary)
                } else {
                    Picker("平台", selection: $platform) {
                        ForEach(platforms.indices, id: \.self) { Text(platforms[$0].1).tag(platforms[$0].0) }
                    }
                }
            }
            Section {
                if batch {
                    TextEditor(text: $text)
                        .frame(minHeight: 140)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } else {
                    TextField(content == .video ? "番号，例如 ARBB-048" : "内容 ID", text: $text)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                }
            } footer: {
                Text(batch ? "每行一个，也可以用空格或逗号隔开。" : "建好任务后到「我的 › 任务中心」看进度。")
            }
            Section {
                Button {
                    Task { await submit() }
                } label: {
                    HStack {
                        Text("创建导入任务").fontWeight(.semibold)
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(busy || platform.isEmpty || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .task(id: content) { await load() }
    }

    private func load() async {
        let data = (try? await model.api.object("/v1/comic/third-party/config")) ?? [:]
        let adapters = data.obj("adapters")
        var rows: [(Int, String, String)] = []
        for plugin in data.list("plugins") {
            let media = (plugin["media_types"] as? [Any] ?? []).compactMap { ($0 as? String)?.lowercased() }
            let capabilities = (plugin["capabilities"] as? [Any] ?? []).compactMap { $0 as? String }
            guard media.contains(content.rawValue), capabilities.contains("catalog.search") else { continue }
            let key = plugin.str("effective_config_key").isEmpty ? plugin.str("config_key") : plugin.str("effective_config_key")
            guard adapters.obj(key).bool("enabled") else { continue }
            let identity = plugin.obj("identity")
            let lookup = plugin.strings("lookup_names")
            let name = [identity.str("platform_label"), lookup.first ?? "", identity.str("host_id_prefix"), plugin.str("config_key"), plugin.str("name"), plugin.str("plugin_id")]
                .map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.first { !$0.isEmpty } ?? ""
            guard !name.isEmpty else { continue }
            let label = [plugin.obj("configuration").str("label"), identity.str("platform_label"), plugin.str("name")].first { !$0.isEmpty } ?? name.uppercased()
            rows.append((plugin["order"] is NSNumber ? plugin.int("order") : 100, name.uppercased(), label))
        }
        platforms = rows.sorted { $0.0 < $1.0 }.map { ($0.1, $0.2) }
        if !platforms.contains(where: { $0.0 == platform }) { platform = platforms.first?.0 ?? "" }
        let config = (try? await model.api.object("/v1/config")) ?? [:]
        if config["auto_download_preview_assets_for_preview_import"] != nil { autoDownload = config.bool("auto_download_preview_assets_for_preview_import") }
    }

    /// 去掉开头重复写的平台前缀
    private func clean(_ raw: String) -> String {
        var id = raw.trimmingCharacters(in: .whitespaces)
        guard content == .comic, !platform.isEmpty else { return id }
        if id.uppercased().hasPrefix(platform) {
            id = String(id.dropFirst(platform.count))
            if id.hasPrefix("_") { id.removeFirst() }
        }
        return id.trimmingCharacters(in: .whitespaces)
    }

    private func submit() async {
        var body: JSON = ["target": target, "platform": platform, "content_type": content.rawValue]
        if batch {
            var seen = Set<String>()
            var ids: [String] = []
            for part in text.components(separatedBy: CharacterSet(charactersIn: " ,，\n\r\t")) {
                let id = clean(part)
                let key = content == .video ? id.replacingOccurrences(of: "-", with: "").uppercased() : id
                if !id.isEmpty, seen.insert(key).inserted { ids.append(id) }
            }
            guard !ids.isEmpty else {
                model.toast.show("没有可导入的 ID")
                return
            }
            body["import_type"] = "by_list"
            body["item_ids"] = ids
        } else {
            body["import_type"] = "by_id"
            body["item_id"] = clean(text)
        }
        busy = true
        do {
            _ = try await model.api.call("/v1/comic/import/online", method: "POST", body: body, timeout: 120)
            text = ""
            model.toast.show("任务已创建，到「我的 › 任务中心」看进度")
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}
