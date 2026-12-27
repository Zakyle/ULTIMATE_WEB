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
    /// 上次看到第几集（各设备共用）；只有分集的才有意义
    var lastEpisode: Int { max(1, detail.int("current_unit")) }
    var playLabel: String { episodes.count > 1 && lastEpisode > 1 ? "继续播放 第 \(lastEpisode) 集" : "播放" }
    /// 上次看到的那一集在哪一段
    var lastSegment: Int { (episodes.firstIndex { $0.index == lastEpisode } ?? 0) / max(1, EpisodePaging.size) }

    var general: Bool { detail.str("video_kind") == "general" }
    var kind: VideoKind { general ? .general : .movie }
    /// 和网页一样：有带版本号的地址用它，不然本地封面（带版本号），再不然网上的封面
    var cover: URL? {
        let local = detail.str("cover_path_local")
        if !detail.str("cover_url").isEmpty { return api.url(detail.str("cover_url")) }
        if !local.isEmpty {
            let version = detail.str("local_cover_asset_version")
            guard !version.isEmpty, let url = api.url(local) else { return api.url(local) }
            return URL(string: url.absoluteString + (url.query == nil ? "?" : "&") + "v=" + version) ?? url
        }
        return api.url(detail.str("cover_path"))
    }
    /// 已经订阅了的演员
    private(set) var subscribed: Set<String> = []
    var composite: CompositeScore? { CompositeScore(detail) }
    var badges: [String] { detail.strings("name_badges") }
    var source: URL? { sourcePage(detail, video: true) }

    func loadSubscriptions() async {
        let list = (try? await api.call("/v1/actor/list")) as? [JSON] ?? []
        subscribed = Set(list.map { $0.str("name") })
    }

    func subscribe(_ name: String) async throws {
        _ = try await api.call("/v1/actor/subscribe", method: "POST", body: ["name": name])
        subscribed.insert(name)
    }
    var scale: Double { detail.num("score_scale") > 0 ? detail.num("score_scale") : 5 }
    var playable: Bool { detail.obj("playback").obj("primary").bool("available") }
    var listIds: [String] { detail.strings("list_ids") }
    var tags: [TagItem] { detail.list("tags").map { TagItem(id: $0.str("id"), name: $0.str("name"), count: 0) }.filter { !$0.name.isEmpty } }
    var actors: [String] { detail.strings("actors") }
    private var capability: JSON { detail.obj("local_thumbnail_capability") }
    var canGenerate: Bool { capability.bool("can_generate") }
    var canSelectCover: Bool { capability.bool("can_select_cover") || !detail.strings("thumbnail_images_local").isEmpty }
    var generateHint: String { capability.str("reason") }
    var hasCover: Bool { cover != nil }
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
                api.recordVisit(id, .video)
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
    /// 这一页的名字：窗口播放认它
    private let key: String
    @State private var detail: VideoDetailModel
    @State private var episodeSegment = 0
    @Environment(\.scenePhase) private var phase
    /// 文件夹播放列表分页：nil 表示停在当前视频那一段
    @State private var playlistSegment: Int?

    init(model: NativeModel, id: String) {
        self.model = model
        key = "video:" + id
        _detail = State(initialValue: VideoDetailModel(api: model.api, id: id))
    }

    /// 在播放列表里换了视频时，这一页跟着换
    private var id: String { detail.id }

    private func play(_ id: String, episode: Int = 0) { model.play(id, episode: episode, slot: key) }

    /// 播放器自动放下一个、或点了列表里的另一个视频
    private func follow(_ video: String) async {
        guard !video.isEmpty, video != id, model.player.inSlot(key) else { return }
        let next = VideoDetailModel(api: model.api, id: video)
        await next.load()
        guard next.loaded, model.player.videoId == video else { return }
        detail = next
        playlistSegment = nil
        await next.loadSubscriptions()
    }

    var body: some View {
        PlayerSlot(model: model, key: key) {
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
        .pageBackground()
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
        .task {
            if !detail.loaded { await detail.load() }
            await detail.loadSubscriptions()
        }
        .onChange(of: model.revision) { Task { await detail.load() } }
        // 看完回来，或回到 App（别的设备可能看过了）：看到第几集变了
        .onChange(of: model.playerCloses) {
            Task {
                try? await Task.sleep(for: .seconds(0.5))
                await detail.load()
            }
        }
        .task(id: model.player.videoId) { await follow(model.player.videoId) }
        .onChange(of: phase) { _, phase in
            if phase == .active, detail.loaded, !model.playerOpen() { Task { await detail.load() } }
        }
        .onChange(of: detail.lastSegment, initial: true) { _, segment in episodeSegment = segment }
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
                Button("替换文件", systemImage: "arrow.left.arrow.right") { model.sheet = .replace(id) }
                Button(detail.general ? "改为影片" : "改为普通视频", systemImage: "film") {
                    Task {
                        await model.setKind([id], kind: detail.general ? .movie : .general)
                        await detail.load()
                    }
                }
                Button("移入回收站", systemImage: "trash", role: .destructive) { model.confirmTrash([id], content: .video) }
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("更多")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 20) {
            // 和封面一样大，点了播放页面不会动
            if model.player.inSlot(key) { PlayerWindow(player: model.player, radius: 18).zIndex(1) } else { hero }
            head
            StatRow(items: stats)
            if !otherFacts.isEmpty { facts }
            PlayButton(player: model.player, key: key, label: detail.playLabel) { play(id) }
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

    /// 封面：后面铺一层模糊的封面当底，竖版、横版封面都整张显示
    private var hero: some View {
        Color.black
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                RemoteImage(detail.cover, size: 600)
                    .blur(radius: 28)
                    .opacity(0.55)
            }
            .overlay {
                RemoteImage(detail.cover, size: 1400, mode: .fit)
            }
            .overlay {
                if detail.cover == nil {
                    VStack(spacing: 6) {
                        Image(systemName: "film").font(.largeTitle)
                        Text(detail.detail.str("code").isEmpty ? "暂无封面" : detail.detail.str("code")).font(.headline)
                    }
                    .foregroundStyle(.white.opacity(0.7))
                }
            }
            .overlay {
                if detail.playable {
                    Image(systemName: "play.fill")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                        .offset(x: 2)
                        .frame(width: 62, height: 62)
                        .background(.black.opacity(0.45), in: .circle)
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                        .shadow(color: .black.opacity(0.3), radius: 8)
                }
            }
            .clipShape(.rect(cornerRadius: 18, style: .continuous))
            .contentShape(.rect)
            .onTapGesture { if detail.playable { play(id) } }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("播放")
    }

    /// 标题上面一行：本地库 / 预览库、平台、日期；下面：番号或时长清晰度、版本标签、来源网站
    private var head: some View {
        let d = detail.detail
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(d.str("source") == "preview" ? "预览库" : "本地库")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.14), in: .capsule)
                if !d.str("platform").isEmpty { Text(d.str("platform")).font(.caption).foregroundStyle(.secondary) }
                if !d.str("date").isEmpty { Text(d.str("date")).font(.caption).foregroundStyle(.secondary) }
            }
            Text(detail.title).font(.title3.weight(.bold)).textSelection(.enabled)
            if !d.str("title_jp").isEmpty, d.str("title_jp") != detail.title {
                Text(d.str("title_jp")).font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
            }
            FlowLayout(spacing: 6) {
                if detail.general {
                    ForEach([Format.clock(d.num("media_duration")), d.int("media_width") > 0 ? "\(d.int("media_width"))×\(d.int("media_height"))" : ""]
                        .filter { !$0.isEmpty }, id: \.self) { mono($0) }
                } else {
                    Button {
                        UIPasteboard.general.string = d.str("code")
                        model.toast.show("已复制番号")
                    } label: { mono(d.str("code").isEmpty ? "-" : d.str("code")) }
                    .buttonStyle(.plain)
                    .disabled(d.str("code").isEmpty)
                }
                ForEach(detail.badges, id: \.self) { NameBadge(text: $0) }
                if let source = detail.source {
                    Link(destination: source) {
                        Label("在 \(sourceSite(source, video: true)) 打开", systemImage: "arrow.up.right.square")
                            .font(.footnote.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.12), in: .capsule)
                    }
                }
            }
        }
    }

    private func mono(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold).monospaced())
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(Color.secondary.opacity(0.12), in: .capsule)
    }

    /// 和网页一样：综合、评分、大小、点开、观看
    private var stats: [StatItem] {
        let d = detail.detail
        var items: [StatItem] = []
        if let composite = detail.composite { items.append(StatItem(label: "综合", value: String(format: "%.2f", composite.score))) }
        items.append(StatItem(label: "评分", value: detail.score > 0 ? Format.score(detail.score) : "—"))
        if !d.str("video_file_size_label").isEmpty {
            items.append(StatItem(label: d.int("video_file_count") > 1 ? "\(d.int("video_file_count")) 个文件" : "大小", value: d.str("video_file_size_label")))
        }
        if let composite = detail.composite {
            items.append(StatItem(label: "点开", value: "\(composite.views) 次"))
            items.append(StatItem(label: "观看", value: Format.watch(composite.seconds)))
        }
        return items
    }

    /// 统计里没有的其他事实
    private var otherFacts: [String] {
        let d = detail.detail
        return [
            !detail.general && d.num("media_duration") > 0 ? Format.clock(d.num("media_duration")) : "",
            !detail.general && d.int("media_width") > 0 ? "\(d.int("media_width"))×\(d.int("media_height"))" : "",
            d.int("media_parts") > 1 ? "\(d.int("media_parts")) 个分P" : ""
        ].filter { !$0.isEmpty }
    }

    private var facts: some View {
        let items = otherFacts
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
        // 正在这一页放：标出正在放的那一集
        let playing = model.player.inSlot(key) && model.player.videoId == id
        let current = playing ? model.player.currentEpisode : detail.lastEpisode > 1 ? detail.lastEpisode : 0
        return VStack(alignment: .leading, spacing: 10) {
            Text("分集 · \(detail.episodes.count)").font(.headline)
            SegmentBar(count: detail.episodes.count, size: EpisodePaging.size, segment: $episodeSegment)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 8)], spacing: 8) {
                ForEach(SegmentBar.slice(detail.episodes, segment: episodeSegment, size: EpisodePaging.size)) { episode in
                    let last = episode.index == current
                    Button { play(id, episode: episode.index) } label: {
                        HStack(spacing: 8) {
                            Text("\(episode.index)").font(.subheadline.weight(.semibold)).monospacedDigit()
                            Text(episode.name).font(.subheadline).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 42)
                        .background(last ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.12),
                                    in: .rect(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(last ? .isSelected : [])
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
            let size = EpisodePaging.size
            let all = Array(detail.playlist.enumerated())
            let here = detail.playlist.firstIndex(where: { $0.id == id }) ?? 0
            let segment = playlistSegment ?? here / size
            let shown = SegmentBar.slice(all, segment: segment, size: size)
            SegmentBar(count: all.count, size: size, segment: Binding(get: { segment }, set: { playlistSegment = $0 }))
            LazyVStack(spacing: 0) {
                ForEach(shown, id: \.element.id) { index, item in
                    Button { play(item.id) } label: {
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
                    if index < (shown.last?.offset ?? 0) { Divider().padding(.leading, 48) }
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
                            HStack(spacing: 4) {
                                chip(name, icon: "person.fill") { model.showLibrary(VideoFilter(actors: [name]), kind: detail.kind) }
                                if detail.subscribed.contains(name) {
                                    Text("已订阅").font(.caption2).foregroundStyle(.secondary)
                                } else if !detail.general {
                                    Button("订阅") {
                                        Task {
                                            do {
                                                try await detail.subscribe(name)
                                                model.toast.show("已订阅 \(name)")
                                            } catch {
                                                model.toast.show(error.localizedDescription)
                                            }
                                        }
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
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
                        chip(series, icon: "square.stack") { model.showLibrary(VideoFilter(series: [series]), kind: detail.kind) }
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
        var rows: [InfoLine] = []
        func push(_ label: String, _ value: String, copy: Bool = false) {
            if !value.isEmpty { rows.append(InfoLine(label: label, value: value, copy: copy)) }
        }
        if detail.general { push("文件夹", d.str("library_folder").split(separator: "/").joined(separator: " / ")) }
        if let composite = detail.composite {
            push("综合", String(format: "%.2f / 5", composite.score) + "\n" + composite.hint(site: "JavDB", general: detail.general))
        }
        push("清单", detail.listIds.map { model.catalog.listName($0) }.joined(separator: "、"))
        push("路径", d.str("storage_path").isEmpty ? d.str("local_source_path") : d.str("storage_path"), copy: true)
        push("入库", Format.day(d.str("create_time")))
        push("上次看", Format.day(d.str("last_view_time")))
        push("简介", d.str("desc"))
        return InfoGrid(rows: rows, toast: model.toast)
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
