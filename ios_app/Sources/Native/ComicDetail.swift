import SwiftUI

struct ChapterItem: Identifiable, Hashable {
    let key: String
    let title: String
    let start: Int
    let end: Int
    let count: Int
    var id: String { key + "-\(start)" }
}

@MainActor
@Observable
final class ComicDetailModel {
    let api: Api
    let id: String
    private(set) var detail: JSON = [:]
    private(set) var loaded = false
    private(set) var error = ""
    var score = 0.0
    @ObservationIgnored private var recorded = false

    init(api: Api, id: String) {
        self.api = api
        self.id = id
    }

    var title: String { detail.str("title") }
    var subtitle: String {
        let jp = detail.str("title_jp")
        return jp == title ? "" : jp
    }
    var cover: URL? { api.url(detail.str("cover_url").isEmpty ? detail.str("cover_path") : detail.str("cover_url")) }
    /// 页面上那张小封面：用电脑缩好的，原图可能有十几 MB
    var smallCover: URL? { coverThumbnail(detail, api: api) ?? cover }
    var scale: Double { detail.num("score_scale") > 0 ? detail.num("score_scale") : 5 }
    var listIds: [String] { detail.strings("list_ids") }
    var tags: [TagItem] { detail.list("tags").map { TagItem(id: $0.str("id"), name: $0.str("name"), count: 0) }.filter { !$0.name.isEmpty } }
    var total: Int { detail.int("total_page") }
    var current: Int { detail.int("current_page") }
    var reading: ReadingState { ReadingState(detail) }
    var hasProgress: Bool { current > 1 && reading != .read }
    var progress: Double { total > 0 ? min(1, Double(max(current, 0)) / Double(total)) : 0 }
    var composite: CompositeScore? { CompositeScore(detail) }
    var badges: [String] { detail.strings("name_badges") }
    var platform: String { platformBadge(detail) }
    var source: URL? { sourcePage(detail, video: false) }
    var softRef: Bool {
        detail.bool("storage_is_soft_ref") || detail.str("storage_mode") == "soft_ref" || detail.str("storage_size_scope") == "external"
    }
    var chapters: [ChapterItem] {
        detail.list("chapters").map {
            ChapterItem(key: $0.str("key"), title: $0.str("title"), start: $0.int("start_page"), end: $0.int("end_page"), count: $0.int("page_count"))
        }
    }
    /// 内容预览：页码和缩略图
    var previews: [(page: Int, url: URL)] {
        let pages = detail["preview_pages"] as? [Any] ?? []
        return detail.strings("preview_images").enumerated().compactMap { index, path in
            let page = (index < pages.count ? (pages[index] as? NSNumber)?.intValue : nil) ?? index + 1
            guard let url = api.url(path) else { return nil }
            return (page, url)
        }
    }

    func load() async {
        do {
            detail = try await api.object("/v1/comic/detail", [("comic_id", id)])
            score = detail.num("score")
            loaded = true
            error = ""
            if !recorded {
                recorded = true
                api.send("/v1/comic/activity", body: ["comic_id": id, "opened": true, "read_seconds": 0])
                api.recordVisit(id, .comic)
            }
        } catch {
            if !loaded { self.error = error.localizedDescription }
        }
    }

    func rate(_ stars: Int) {
        let value = Double(stars) * scale / 5
        score = score == value ? 0 : value
        api.send("/v1/comic/score", method: "PUT", body: ["comic_id": id, "score": score])
    }
}

struct ComicDetailPage: View {
    let model: NativeModel
    let id: String
    @State private var detail: ComicDetailModel
    @State private var previewLimit = 12
    /// 章节分页：nil 表示停在正在读的那一段
    @State private var chapterSegment: Int?
    @Environment(\.scenePhase) private var phase

    init(model: NativeModel, id: String) {
        self.model = model
        self.id = id
        _detail = State(initialValue: ComicDetailModel(api: model.api, id: id))
    }

    var body: some View {
        ScrollView {
            if detail.loaded {
                content
            } else if !detail.error.isEmpty {
                ContentUnavailableView {
                    Label("打不开这本漫画", systemImage: "exclamationmark.triangle")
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
                    let favorite = model.isFavorite(id, listIds: detail.listIds, content: .comic)
                    Button {
                        Task { await model.toggleFavorite(id, listIds: detail.listIds, content: .comic) }
                    } label: {
                        Image(systemName: favorite ? "star.fill" : "star").foregroundStyle(favorite ? Color.yellow : Color.primary)
                    }
                    .accessibilityLabel(favorite ? "取消收藏" : "收藏")
                    .sensoryFeedback(.success, trigger: favorite)
                }
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
        }
        .task { if !detail.loaded { await detail.load() } }
        .onChange(of: model.revision) { Task { await detail.load() } }
        .onChange(of: phase) { _, phase in
            // 回到 App：别的设备可能读过了
            if phase == .active, detail.loaded { Task { await detail.load() } }
        }
        // 从阅读器回来，进度变了
        .onChange(of: model.reader == nil) { _, closed in
            if closed { Task { await detail.load() } }
        }
    }

    private var menu: some View {
        Menu {
            Section {
                Button("编辑信息", systemImage: "pencil") { model.sheet = .comicEdit(id) }
                Button("编辑标签", systemImage: "tag") { model.sheet = .tags(.video(id), .comic) }
                Button("加入清单", systemImage: "text.badge.plus") { model.sheet = .lists([id], .comic) }
            }
            Section {
                Button("按标题更新信息", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await run("信息已更新") { _ = try await model.api.call("/v1/comic/local-metadata/refresh", method: "POST", body: ["comic_id": id], timeout: 300) } }
                }
                Button("修复封面", systemImage: "photo.badge.checkmark") {
                    Task { await run("封面已修复") { _ = try await model.api.call("/v1/comic/cover/repair", method: "POST", body: ["comic_id": id, "source": "local"], timeout: 300) } }
                }
                if let source = detail.source {
                    Link(destination: source) { Label("在 \(sourceSite(source, video: false)) 打开", systemImage: "safari") }
                }
            }
            Section {
                if detail.softRef {
                    Button("替换文件", systemImage: "arrow.left.arrow.right") { model.sheet = .replace(id, .comic) }
                }
                Button("移入回收站", systemImage: "trash", role: .destructive) { model.confirmTrash([id], content: .comic) }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("更多")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 22) {
            hero
            StatRow(items: stats)
            if detail.total > 0 { progressBar }
            Button { read(detail.reading == .read ? 1 : 0) } label: {
                Label(detail.reading.action(detail.current, detail.total), systemImage: "book.fill")
                    .font(.headline).frame(maxWidth: .infinity).frame(height: 30)
            }
            .buttonStyle(.glassProminent)
            if detail.hasProgress {
                Button("从头开始读") { read(1) }.font(.subheadline).frame(maxWidth: .infinity)
            }
            rating
            let desc = detail.detail.str("desc")
            if !desc.isEmpty {
                section("简介") { Text(desc).font(.subheadline).textSelection(.enabled) }
            }
            tagSection
            if detail.chapters.count > 1 { chapters }
            if !detail.previews.isEmpty { previews }
            section("详细信息") { InfoGrid(rows: info, toast: model.toast) }
        }
        .padding(16)
        .padding(.bottom, 24)
    }

    private var hero: some View {
        HStack(alignment: .top, spacing: 16) {
            Button { read(detail.reading == .read ? 1 : 0) } label: {
                RemoteImage(detail.smallCover, size: 600)
                    .frame(width: 128, height: 182)
                    .overlay(alignment: .bottom) {
                        if detail.progress > 0 {
                            GeometryReader { geo in
                                VStack {
                                    Spacer()
                                    Rectangle().fill(Color.accentColor).frame(width: geo.size.width * detail.progress, height: 3)
                                }
                            }
                        }
                    }
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    .shadow(color: .black.opacity(0.18), radius: 8, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("阅读")
            VStack(alignment: .leading, spacing: 8) {
                FlowLayout(spacing: 6) {
                    chipText(detail.detail.str("source") == "preview" ? "预览库" : "本地库", tint: .accentColor)
                    if !detail.platform.isEmpty { chipText(detail.platform, tint: .secondary) }
                    ReadingStateChip(current: detail.reading) { state in Task { await model.setReading(id, state) } }
                    ForEach(detail.badges, id: \.self) { NameBadge(text: $0) }
                }
                Text(detail.title).font(.title3.weight(.bold)).textSelection(.enabled)
                if !detail.subtitle.isEmpty {
                    Text(detail.subtitle).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
                }
                let author = detail.detail.str("author")
                if author.isEmpty {
                    Text("未知作者").font(.subheadline).foregroundStyle(.tertiary)
                } else {
                    Button { model.showComics(ComicFilter(authors: [author])) } label: {
                        HStack(spacing: 6) {
                            Text(String(author.prefix(1)))
                                .font(.caption.weight(.bold))
                                .frame(width: 22, height: 22)
                                .background(Color.accentColor.opacity(0.18), in: .circle)
                            Text(author).font(.subheadline.weight(.medium)).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                    let alias = detail.detail.str("author_alias")
                    if !alias.isEmpty { Text("别名 " + alias).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
    }

    private var stats: [StatItem] {
        var items = [StatItem(label: "页数", value: "\(detail.total)")]
        if detail.chapters.count > 1 { items.append(StatItem(label: "章节", value: "\(detail.chapters.count)")) }
        if let composite = detail.composite { items.append(StatItem(label: "综合", value: String(format: "%.2f", composite.score))) }
        items.append(StatItem(label: "评分", value: detail.score > 0 ? Format.score(detail.score) : "—"))
        if let size = sizeLabel { items.append(StatItem(label: "大小", value: size)) }
        let last = detail.detail.str("last_read_time")
        items.append(StatItem(label: "最近阅读", value: last.isEmpty ? "从未" : Format.added(last)))
        return items
    }

    private var sizeLabel: String? {
        let d = detail.detail
        if detail.softRef { return d.str("storage_source_size_label").isEmpty ? nil : d.str("storage_source_size_label") }
        return d.num("storage_size_bytes") > 0 && !d.str("storage_size_label").isEmpty ? d.str("storage_size_label") : nil
    }

    private var progressBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: detail.progress)
            Text(detail.reading == .read ? "已读完" : detail.hasProgress ? "读到第 \(detail.current) / \(detail.total) 页" : "还没开始读")
                .font(.caption).foregroundStyle(.secondary)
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

    private var tagSection: some View {
        section(detail.tags.isEmpty ? "标签" : "标签 · \(detail.tags.count)") {
            FlowLayout(spacing: 8) {
                ForEach(detail.tags) { tag in
                    Button { model.showComics(ComicFilter(includeTags: [tag.id])) } label: {
                        Text("#" + tag.name)
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Color.secondary.opacity(0.12), in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
                Button { model.sheet = .tags(.video(id), .comic) } label: {
                    Label(detail.tags.isEmpty ? "添加标签" : "编辑", systemImage: detail.tags.isEmpty ? "plus" : "pencil")
                        .font(.footnote.weight(.medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3])))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var chapters: some View {
        let size = EpisodePaging.size
        let reading: Int? = detail.hasProgress ? detail.chapters.firstIndex(where: { detail.current >= $0.start && detail.current <= $0.end }) : nil
        let segment = chapterSegment ?? (reading ?? 0) / size
        let all = Array(detail.chapters.enumerated())
        let shown = SegmentBar.slice(all, segment: segment, size: size)
        return section("章节 · \(detail.chapters.count)") {
            SegmentBar(count: all.count, size: size, segment: Binding(get: { segment }, set: { chapterSegment = $0 }))
            VStack(spacing: 0) {
                ForEach(shown, id: \.element.id) { index, chapter in
                    let here = detail.current >= chapter.start && detail.current <= chapter.end && detail.hasProgress
                    let done = detail.reading == .read || detail.current > chapter.end
                    Button { read(chapter.start) } label: {
                        HStack(spacing: 12) {
                            Text("\(index + 1)").font(.footnote).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 22)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(chapter.title).font(.subheadline.weight(here ? .semibold : .regular)).lineLimit(1)
                                    if here { Text("读到这").font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor) }
                                }
                                Text("第 \(chapter.start)–\(chapter.end) 页 · 共 \(chapter.count) 页").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 8)
                            Text(done ? "已读" : here ? "在读" : "未读").font(.caption).foregroundStyle(.secondary)
                            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: 52)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if index < (shown.last?.offset ?? 0) { Divider().padding(.leading, 46) }
                }
            }
            .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
        }
    }

    private var previews: some View {
        let all = detail.previews
        let shown = Array(all.prefix(previewLimit))
        return section("内容预览 · \(all.count) 张") {
            VStack(spacing: 10) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 8)], spacing: 8) {
                    ForEach(Array(shown.enumerated()), id: \.offset) { index, item in
                        Button {
                            model.gallery = Gallery(urls: all.map { $0.url }, start: index)
                        } label: {
                            RemoteImage(pageThumbnail(item.url), size: 360)
                                .aspectRatio(0.7, contentMode: .fit)
                                .overlay(alignment: .bottomTrailing) { CoverTag(text: "P\(item.page)").padding(4) }
                                .clipShape(.rect(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            Button("从这页开始读", systemImage: "book") { read(item.page) }
                        }
                    }
                }
                if all.count > shown.count {
                    Button("再显示 \(min(24, all.count - shown.count)) 张") { previewLimit += 24 }.font(.subheadline)
                }
            }
        }
    }

    private var info: [InfoLine] {
        let d = detail.detail
        var rows: [InfoLine] = []
        func push(_ label: String, _ value: String, copy: Bool = false) {
            if !value.trimmingCharacters(in: .whitespaces).isEmpty { rows.append(InfoLine(label: label, value: value, copy: copy)) }
        }
        push("原标题", detail.subtitle)
        push("作者", d.str("author"))
        push("来源", detail.platform.isEmpty ? (d.str("source") == "preview" ? "预览库" : "本地库") : detail.platform)
        let series = d.str("series")
        push("系列", series.isEmpty ? "" : series + (d.str("series_stored").isEmpty ? "（按标题识别）" : ""))
        if let composite = detail.composite {
            push("综合评分", String(format: "%.2f / 5", composite.score) + "\n" + composite.hint(site: sourceSite(detail.source, video: false), verb: "阅读"))
        }
        push("页数", detail.total > 0 ? "\(detail.total) 页" + (detail.chapters.count > 1 ? " · \(detail.chapters.count) 个章节" : "") : "")
        let files = d.int("storage_file_count")
        push("文件", [files > 0 ? "\(files) 个文件" : "", sizeLabel ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
        push("存储", detail.softRef ? "引用（文件保留在原位置）" : d.str("source") == "preview" ? "预览缓存" : "库内存储")
        push("收录于", Format.day(d.str("create_time")))
        let last = d.str("last_read_time")
        push("最近阅读", last.isEmpty ? "从未阅读" : Format.day(last))
        push("清单", detail.listIds.map { model.comicCatalog.listName($0) }.joined(separator: "、"))
        push("路径", d.str("storage_path"), copy: true)
        let imported = d.str("import_source")
        if imported != d.str("storage_path") { push("导入自", imported, copy: true) }
        return rows
    }

    private func read(_ page: Int) {
        withAnimation(.easeOut(duration: 0.22)) { model.openReader(id, page: page) }
    }

    private func run(_ done: String, _ work: @escaping () async throws -> Void) async {
        model.toast.show("正在处理…")
        var failure = ""
        do { try await work() } catch { failure = error.localizedDescription }
        await detail.load()
        model.revision += 1
        model.toast.show(failure.isEmpty ? done : failure)
    }

    private func chipText(_ text: String, tint: Color) -> some View {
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

// ---------- 编辑漫画信息

struct ComicEditSheet: View {
    let model: NativeModel
    let id: String
    @State private var title = ""
    @State private var author = ""
    @State private var alias = ""
    @State private var series = ""
    @State private var desc = ""
    @State private var autoBadges = true
    @State private var badges: [String] = []
    @State private var loaded = false
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    private static let badgeChoices = [("汉化", "汉化"), ("无修正", "无修正"), ("DL版", "DL版"), ("全彩", "全彩")]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("标题", text: $title, axis: .vertical)
                    TextField("作者", text: $author)
                    TextField("作者别名（没有可留空）", text: $alias)
                    TextField("系列（留空按标题自动识别）", text: $series)
                }
                Section("版本标签") {
                    Toggle("按标题自动识别", isOn: $autoBadges)
                    if !autoBadges {
                        ChoiceRow(title: "手动选择", options: Self.badgeChoices, selection: $badges)
                    }
                }
                Section("简介") {
                    TextField("简介", text: $desc, axis: .vertical).lineLimit(3...10)
                }
            }
            .disabled(!loaded)
            .overlay { if !loaded { ProgressView() } }
            .navigationTitle("编辑信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }.disabled(busy || !loaded || title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .task {
            guard let d = try? await model.api.object("/v1/comic/detail", [("comic_id", id)]) else { return }
            title = d.str("title")
            author = d.str("author")
            alias = d.str("author_alias")
            series = d.str("series_stored")
            desc = d.str("desc")
            let manual = d["version_badges"] as? [Any]
            autoBadges = manual == nil
            badges = manual?.compactMap { $0 as? String } ?? d.strings("name_badges")
            loaded = true
        }
    }

    private func save() async {
        busy = true
        do {
            let body: JSON = [
                "comic_id": id, "title": title, "author": author, "author_alias": alias,
                "series": series.trimmingCharacters(in: .whitespaces), "desc": desc,
                "version_badges": autoBadges ? "auto" as Any : badges as Any
            ]
            _ = try await model.api.call("/v1/comic/edit", method: "PUT", body: body)
            model.revision += 1
            model.toast.show("已保存")
            dismiss()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}
