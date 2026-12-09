import SwiftUI
import UIKit

struct PlaylistItem: Identifiable, Hashable {
    let id: String
    let title: String
    let duration: Double
}

struct EpisodeItem: Identifiable, Hashable {
    let index: Int
    let name: String
    var id: Int { index }
}

struct MagnetItem: Identifiable, Hashable {
    let link: String
    let name: String
    let size: String
    let hd: Bool
    let subtitle: Bool
    var id: String { link }
}

@MainActor
@Observable
final class VideoDetailModel {
    let api: Api
    let id: String
    private(set) var detail: JSON = [:]
    private(set) var playlist: [PlaylistItem] = []
    private(set) var episodes: [EpisodeItem] = []
    private(set) var loaded = false
    private(set) var error = ""
    /// 正在获取预览图
    private(set) var generating = false
    var score = 0.0
    @ObservationIgnored private var recorded = false
    @ObservationIgnored private var autoTried = false

    init(api: Api, id: String) {
        self.api = api
        self.id = id
    }

    var title: String { detail.str("title").isEmpty ? detail.str("code") : detail.str("title") }
    var general: Bool { detail.str("video_kind") == "general" }
    var kind: VideoKind { general ? .general : .movie }
    var cover: URL? { api.url(detail.str("cover_url")) }
    var scale: Double { detail.num("score_scale") > 0 ? detail.num("score_scale") : 5 }
    var playable: Bool { detail.obj("playback").obj("primary").bool("available") }
    var listIds: [String] { detail.strings("list_ids") }
    var tags: [TagItem] { detail.list("tags").map { TagItem(id: $0.str("id"), name: $0.str("name"), count: 0) }.filter { !$0.name.isEmpty } }
    var actors: [String] { detail.strings("actors") }
    private var capability: JSON { detail.obj("local_thumbnail_capability") }
    var canGenerate: Bool { capability.bool("can_generate") }
    var canSelectCover: Bool { capability.bool("can_select_cover") || !detail.strings("thumbnail_images_local").isEmpty }
    var generateHint: String { capability.str("reason") }
    var hasCover: Bool { !detail.str("cover_url").isEmpty }
    var previewVideo: URL? {
        let local = detail.str("preview_video_local")
        return api.url(local.isEmpty ? detail.str("preview_video") : local)
    }
    var magnets: [MagnetItem] {
        detail.list("magnets").map {
            MagnetItem(link: $0.str("magnet"), name: $0.str("name"), size: $0.str("size_text"),
                       hd: $0.bool("is_hd"), subtitle: $0.bool("has_subtitle"))
        }
        .filter { !$0.link.isEmpty }
    }

    /// 预览图：本机生成的优先，没有的用网上的
    var thumbnails: [URL] {
        let local = detail.strings("thumbnail_images_local")
        let remote = detail.strings("thumbnail_images")
        let count = max(local.count, remote.count)
        return (0..<count).compactMap { index in
            let value = index < local.count && !local[index].isEmpty ? local[index] : (index < remote.count ? remote[index] : "")
            return api.url(value)
        }
    }

    func load() async {
        do {
            detail = try await api.object("/v1/video/detail", [("video_id", id)])
            score = detail.num("score")
            episodes = detail.obj("playback").obj("primary").list("episodes").map {
                EpisodeItem(index: $0.int("index"), name: $0.str("name"))
            }
            loaded = true
            error = ""
            if !recorded {
                recorded = true
                api.send("/v1/video/activity", body: ["video_id": id, "source": "local", "opened": true])
            }
            if general {
                let list = (try? await api.call("/v1/video/folder-playlist", [("video_id", id)])) as? [JSON] ?? []
                playlist = list.map { PlaylistItem(id: $0.str("id"), title: $0.str("title"), duration: $0.num("duration")) }
            }
            // 和网页一样：打开时还没有预览图就自动截（只补缺的、不联网）
            if thumbnails.isEmpty, canGenerate, !autoTried {
                autoTried = true
                Task { await generate(catalog: nil, auto: true) }
            }
        } catch {
            if !loaded { self.error = error.localizedDescription }
        }
    }

    /// 获取预览图：auto 时只在电脑上截图
    func generate(catalog: Catalog?, auto: Bool) async {
        guard !generating else { return }
        generating = true
        defer { generating = false }
        do {
            _ = try await api.call("/v1/video/local-thumbnails/generate", method: "POST", body: ["video_id": id, "auto": auto], timeout: 600)
            if let fresh = try? await api.object("/v1/video/detail", [("video_id", id)]) { detail = fresh }
        } catch {
            if !auto { lastError = error.localizedDescription }
        }
    }

    /// 最近一次手动操作的错误，页面拿去提示
    var lastError = ""

    func rate(_ stars: Int) {
        let value = Double(stars) * scale / 5
        score = score == value ? 0 : value
        api.send("/v1/video/score", method: "PUT", body: ["video_id": id, "score": score])
    }
}

struct VideoDetailPage: View {
    let model: NativeModel
    let id: String
    @State private var detail: VideoDetailModel

    init(model: NativeModel, id: String) {
        self.model = model
        self.id = id
        _detail = State(initialValue: VideoDetailModel(api: model.api, id: id))
    }

    var body: some View {
        ScrollView {
            if detail.loaded {
                content
            } else if !detail.error.isEmpty {
                ContentUnavailableView {
                    Label("打不开这个视频", systemImage: "exclamationmark.triangle")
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
        .background(Color(.systemBackground))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if detail.loaded {
                ToolbarItem(placement: .topBarTrailing) {
                    let favorite = model.isFavorite(id, listIds: detail.listIds)
                    Button {
                        Task { await model.toggleFavorite(id, listIds: detail.listIds) }
                    } label: {
                        Image(systemName: favorite ? "heart.fill" : "heart").foregroundStyle(favorite ? Color.pink : Color.primary)
                    }
                    .accessibilityLabel(favorite ? "取消收藏" : "收藏")
                    .sensoryFeedback(.success, trigger: favorite)
                }
                ToolbarItem(placement: .topBarTrailing) { menu }
            }
        }
        .task { if !detail.loaded { await detail.load() } }
        .onChange(of: model.revision) { Task { await detail.load() } }
    }

    private var menu: some View {
        Menu {
            Section {
                Button("编辑信息", systemImage: "pencil") { model.sheet = .edit(id) }
                Button("编辑标签", systemImage: "tag") { model.sheet = .tags(.video(id)) }
                Button("加入清单", systemImage: "text.badge.plus") { model.sheet = .lists([id]) }
            }
            Section {
                if detail.canSelectCover {
                    Button("选择封面", systemImage: "photo") { model.sheet = .cover(id) }
                }
                if !detail.general, detail.hasCover {
                    Button("调整封面显示区域", systemImage: "crop") { model.sheet = .crop(id) }
                }
                if detail.canGenerate {
                    Button(detail.thumbnails.isEmpty ? "获取预览图" : "更新预览图", systemImage: "photo.stack") {
                        Task { await run("预览图已更新") { await detail.generate(catalog: model.catalog, auto: false) } }
                    }
                }
                if !detail.general {
                    Button("联网补全信息", systemImage: "arrow.triangle.2.circlepath") {
                        Task { await run("详情信息已更新") { try await model.catalog.refreshMetadata(id) } }
                    }
                    Button("刷新预览视频", systemImage: "play.rectangle") {
                        Task { await run("预览视频已刷新，电脑在后台重新下载") { try await model.catalog.refreshPreviewVideo(id) } }
                    }
                }
                if detail.episodes.count > 1 {
                    Button("整理分P", systemImage: "rectangle.stack") { model.sheet = .parts(id) }
                }
            }
            Section {
                Button(detail.general ? "改为影片" : "改为普通视频", systemImage: "film") {
                    Task {
                        await model.setKind([id], kind: detail.general ? .movie : .general)
                        await detail.load()
                    }
                }
                Button("移入回收站", systemImage: "trash", role: .destructive) { model.pendingTrash = [id] }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("更多")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 20) {
            hero
            VStack(alignment: .leading, spacing: 6) {
                Text(detail.title).font(.title3.weight(.bold)).textSelection(.enabled)
                let meta = [detail.detail.str("code"), detail.detail.str("date")].filter { !$0.isEmpty }.joined(separator: " · ")
                if !meta.isEmpty { Text(meta).font(.subheadline).foregroundStyle(.secondary).textSelection(.enabled) }
            }
            facts
            Button { model.play(id) } label: {
                Label("播放", systemImage: "play.fill").font(.headline).frame(maxWidth: .infinity).frame(height: 30)
            }
            .buttonStyle(.glassProminent)
            .disabled(!detail.playable)
            rating
            if detail.episodes.count > 1 { episodes }
            if detail.playlist.count > 1 { playlist }
            people
            tagSection
            if let url = detail.previewVideo {
                VStack(alignment: .leading, spacing: 10) {
                    Text("预览视频").font(.headline)
                    PreviewVideoView(api: model.api, url: url).id(url)
                }
            }
            if !detail.thumbnails.isEmpty || detail.canGenerate || detail.generating { thumbnails }
            if !detail.magnets.isEmpty { magnets }
            info
        }
        .padding(16)
        .padding(.bottom, 24)
    }

    private var hero: some View {
        RemoteImage(detail.cover, size: 1400)
            .aspectRatio(16 / 9, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 18, style: .continuous))
            .overlay {
                if detail.playable {
                    Image(systemName: "play.fill")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 64, height: 64)
                        .glassEffect(.regular.interactive(), in: .circle)
                }
            }
            .contentShape(.rect)
            .onTapGesture { if detail.playable { model.play(id) } }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("播放")
    }

    private var facts: some View {
        let d = detail.detail
        let size = d.num("video_file_size_bytes") > 0 ? d.num("video_file_size_bytes") : d.num("media_size")
        let views = max(d.int("view_count"), d.obj("composite_score").int("view_count"))
        let items = [
            Format.clock(d.num("media_duration")),
            d.int("media_width") > 0 ? "\(d.int("media_width"))×\(d.int("media_height"))" : "",
            Format.size(size),
            views > 0 ? "看过 \(views) 次" : "",
            d.num("watch_seconds") >= 60 ? "共看了 " + Format.span(d.num("watch_seconds")) : ""
        ].filter { !$0.isEmpty }
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(items, id: \.self) { text in
                    Text(text)
                        .font(.footnote.weight(.medium))
                        .monospacedDigit()
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.12), in: .capsule)
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var rating: some View {
        let stars = Int((detail.score / detail.scale * 5).rounded())
        return HStack(spacing: 6) {
            Text("评分").font(.subheadline).foregroundStyle(.secondary)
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

    private var episodes: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("分集 · \(detail.episodes.count)").font(.headline)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                ForEach(detail.episodes) { episode in
                    Button { model.play(id, episode: episode.index) } label: {
                        HStack(spacing: 8) {
                            Text("\(episode.index)").font(.subheadline.weight(.semibold)).monospacedDigit()
                            Text(episode.name).font(.subheadline).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(Color.secondary.opacity(0.12), in: .rect(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var playlist: some View {
        VStack(alignment: .leading, spacing: 10) {
            let folder = detail.detail.str("library_folder")
            HStack {
                Text((folder.split(separator: "/").last.map(String.init) ?? "同一文件夹") + " · \(detail.playlist.count)").font(.headline)
                Spacer()
                if !folder.isEmpty {
                    NavigationLink(value: NativeRoute.folder(folder)) { Text("打开文件夹").font(.subheadline) }
                }
            }
            LazyVStack(spacing: 0) {
                ForEach(Array(detail.playlist.enumerated()), id: \.element.id) { index, item in
                    Button { model.play(item.id) } label: {
                        HStack(spacing: 12) {
                            Text("\(index + 1)").font(.footnote).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 24)
                            Text(item.title)
                                .font(.subheadline.weight(item.id == id ? .semibold : .regular))
                                .foregroundStyle(item.id == id ? Color.accentColor : Color.primary)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(Format.clock(item.duration)).font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 44)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    if index < detail.playlist.count - 1 { Divider().padding(.leading, 48) }
                }
            }
            .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
        }
    }

    /// 演员、片商、系列：点了在本地库里筛出来
    @ViewBuilder private var people: some View {
        let d = detail.detail
        let actors = detail.actors
        let maker = d.str("creator")
        let series = d.str("series")
        if !actors.isEmpty || !maker.isEmpty || !series.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if !actors.isEmpty {
                    section("演员") {
                        ForEach(actors, id: \.self) { name in
                            chip(name, icon: "person.fill") { model.showLibrary(VideoFilter(actors: [name]), kind: detail.kind) }
                        }
                    }
                }
                if !maker.isEmpty {
                    section("片商") {
                        chip(maker, icon: "building.2") { model.showLibrary(VideoFilter(makers: [maker]), kind: detail.kind) }
                    }
                }
                if !series.isEmpty {
                    section("系列") {
                        Text(series).font(.subheadline).textSelection(.enabled)
                    }
                }
            }
        }
    }

    private var tagSection: some View {
        section("标签") {
            ForEach(detail.tags) { tag in
                chip(tag.name, icon: "number") { model.showLibrary(VideoFilter(includeTags: [tag.id]), kind: detail.kind) }
            }
            Button { model.sheet = .tags(.video(id)) } label: {
                Label(detail.tags.isEmpty ? "添加标签" : "编辑", systemImage: detail.tags.isEmpty ? "plus" : "pencil")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [3])))
            }
            .buttonStyle(.plain)
        }
    }

    private var thumbnails: some View {
        let urls = detail.thumbnails
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(urls.isEmpty ? "预览图" : "预览图 · \(urls.count)").font(.headline)
                Spacer()
                if detail.generating {
                    ProgressView().controlSize(.small)
                    Text("正在获取…").font(.footnote).foregroundStyle(.secondary)
                } else if detail.canGenerate {
                    Button(urls.isEmpty ? "获取预览图" : "更新") {
                        Task { await run("预览图已更新") { await detail.generate(catalog: model.catalog, auto: false) } }
                    }
                    .font(.subheadline)
                }
            }
            if urls.isEmpty, !detail.generating {
                Text(detail.generateHint.isEmpty ? "还没有预览图。" : detail.generateHint)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 8) {
                    ForEach(Array(urls.enumerated()), id: \.offset) { index, url in
                        Button { model.gallery = Gallery(urls: urls, start: index) } label: {
                            RemoteImage(url, size: 480)
                                .frame(width: 170, height: 96)
                                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("预览图 \(index + 1)")
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private var magnets: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("磁力链接 · \(detail.magnets.count)").font(.headline)
            VStack(spacing: 0) {
                ForEach(detail.magnets) { item in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.name.isEmpty ? item.link : item.name).font(.subheadline).lineLimit(1)
                            HStack(spacing: 6) {
                                if !item.size.isEmpty { Text(item.size) }
                                if item.hd { Text("高清").foregroundStyle(.blue) }
                                if item.subtitle { Text("字幕").foregroundStyle(.green) }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 8)
                        Button {
                            UIPasteboard.general.string = item.link
                            model.toast.show("已复制磁力链接")
                        } label: {
                            Image(systemName: "doc.on.doc").frame(width: 36, height: 36)
                        }
                        .accessibilityLabel("复制")
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    if item != detail.magnets.last { Divider().padding(.leading, 12) }
                }
            }
            .background(Color.secondary.opacity(0.08), in: .rect(cornerRadius: 14, style: .continuous))
        }
    }

    private var info: some View {
        let d = detail.detail
        let rows: [(String, String)] = [
            ("文件夹", d.str("library_folder")),
            ("位置", d.str("storage_path").isEmpty ? d.str("local_source_path") : d.str("storage_path")),
            ("导入", Format.day(d.str("create_time"))),
            ("上次看", Format.day(d.str("last_view_time"))),
            ("简介", d.str("desc"))
        ].filter { !$0.1.isEmpty }
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(rows.indices, id: \.self) { index in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(rows[index].0).font(.subheadline).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                    Text(rows[index].1).font(.subheadline).textSelection(.enabled)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    /// 跑一个耗时操作，前后提示，完了重新取详情
    private func run(_ done: String, _ work: @escaping () async throws -> Void) async {
        model.toast.show("正在处理…")
        detail.lastError = ""
        do {
            try await work()
        } catch {
            detail.lastError = error.localizedDescription
        }
        await detail.load()
        model.revision += 1
        model.toast.show(detail.lastError.isEmpty ? done : detail.lastError)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline).foregroundStyle(.secondary)
            FlowLayout(spacing: 8) { content() }
        }
    }

    private func chip(_ text: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: icon)
                .labelStyle(ChipLabelStyle())
                .font(.footnote.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.secondary.opacity(0.12), in: .capsule)
        }
        .buttonStyle(.plain)
    }
}

private struct ChipLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.caption2).foregroundStyle(.secondary)
            configuration.title.lineLimit(1)
        }
    }
}

/// 一行放不下就换行
struct FlowLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map(\.width).max() ?? 0
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            var size = subviews[index].sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if !row.items.isEmpty, row.width + spacing + size.width > width {
                rows.append(row)
                row = Row()
            }
            row.width += (row.items.isEmpty ? 0 : spacing) + size.width
            row.height = max(row.height, size.height)
            row.items.append(index)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}
