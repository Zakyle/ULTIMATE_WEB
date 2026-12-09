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
        }
    }
}

// ---------- 首页

private struct LibraryHome: View {
    let model: NativeModel
    let zoom: Namespace.ID

    var body: some View {
        @Bindable var state = model.library
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker("类型", selection: $state.kind) {
                    ForEach(VideoKind.allCases) { kind in
                        Text(label(kind, state.list.kindCounts)).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                ListContent(model: model, list: state.list, zoom: zoom)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 96)
        }
        .background(Color(.systemBackground))
        .navigationTitle("本地库")
        .searchable(text: $state.keyword, prompt: "搜索视频")
        .task(id: state.keyword) {
            // 停下来再搜，不用每打一个字就请求
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            if state.keyword.trimmingCharacters(in: .whitespaces) != state.list.keyword { state.refresh() }
        }
        .refreshable { await state.list.reload() }
        .task { if !state.list.loaded, !state.list.loading { await state.list.reload() } }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("排序", selection: $state.sort) {
                        ForEach(SortOption.options(for: state.kind)) { Text($0.label).tag($0) }
                    }
                    if state.kind == .general {
                        Toggle("按文件夹看", isOn: $state.byFolder)
                    }
                    Divider()
                    Button("筛选、批量管理（网页版）", systemImage: "safari") { model.openWeb("/library?web=1") }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .accessibilityLabel("排序和更多")
            }
        }
    }

    private func label(_ kind: VideoKind, _ counts: [String: Int]) -> String {
        let count = kind == .all ? counts.values.reduce(0, +) : counts[kind.rawValue] ?? 0
        return count > 0 ? "\(kind.label) \(count)" : kind.label
    }
}

/// 一个文件夹里：子文件夹 + 视频
private struct FolderPage: View {
    let model: NativeModel
    let path: String
    let zoom: Namespace.ID
    @State private var list: VideoList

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
        .background(Color(.systemBackground))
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
    private let columns = [GridItem(.adaptive(minimum: 158), spacing: 12, alignment: .top)]

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !list.folders.isEmpty {
                LazyVGrid(columns: columns, spacing: 16) {
                    ForEach(list.folders) { folder in
                        NavigationLink(value: NativeRoute.folder(folder.path)) { FolderTile(folder: folder) }
                            .buttonStyle(.plain)
                    }
                }
            }
            if list.items.isEmpty {
                placeholder
            }
            LazyVGrid(columns: columns, spacing: 18) {
                ForEach(list.items) { card in
                    NavigationLink(value: NativeRoute.video(card.id)) { VideoCardView(card: card) }
                        .buttonStyle(.plain)
                        .matchedTransitionSource(id: card.id, in: zoom)
                        .onAppear {
                            if card.id == list.items.last?.id { Task { await list.loadMore() } }
                        }
                }
            }
            if list.loaded, list.loading, list.hasMore {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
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
            ContentUnavailableView(list.keyword.isEmpty ? "没有视频" : "没有找到「\(list.keyword)」", systemImage: "film.stack")
                .padding(.top, 40)
        }
    }
}

struct VideoCardView: View {
    let card: VideoCard

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteImage(card.cover, size: 520)
                .aspectRatio(card.aspect, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    if card.general, card.duration > 0 { tag(Format.clock(card.duration)) }
                }
                .overlay(alignment: .bottomTrailing) {
                    if card.general, card.size > 0 {
                        tag(Format.size(card.size))
                    } else if !card.general, card.score > 0 {
                        tag("★ " + String(format: card.score.truncatingRemainder(dividingBy: 1) == 0 ? "%.0f" : "%.1f", card.score))
                    }
                }
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
            Text(card.title)
                .font(.subheadline.weight(.semibold))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            if !card.subtitle.isEmpty {
                Text(card.subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .contentShape(.rect)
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

// ---------- 视频详情

private struct InfoRow: Hashable {
    let label: String
    let value: String
}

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
    var score = 0.0
    @ObservationIgnored private var recorded = false

    init(api: Api, id: String) {
        self.api = api
        self.id = id
    }

    var title: String { detail.str("title").isEmpty ? detail.str("code") : detail.str("title") }
    var general: Bool { detail.str("video_kind") == "general" }
    var cover: URL? { api.url(detail.str("cover_url")) }
    var scale: Double { detail.num("score_scale") > 0 ? detail.num("score_scale") : 5 }
    var playable: Bool { detail.obj("playback").obj("primary").bool("available") }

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
        } catch {
            if !loaded { self.error = error.localizedDescription }
        }
    }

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
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("在网页中打开（编辑、标签、清单、删除）", systemImage: "safari") { model.openWeb("/video/\(id)?web=1") }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("更多")
            }
        }
        .task { if !detail.loaded { await detail.load() } }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            hero
            VStack(alignment: .leading, spacing: 6) {
                Text(detail.title).font(.title3.weight(.bold)).textSelection(.enabled)
                let meta = [detail.detail.str("code"), detail.detail.str("date")].filter { !$0.isEmpty }.joined(separator: " · ")
                if !meta.isEmpty { Text(meta).font(.subheadline).foregroundStyle(.secondary) }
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
        let items = [
            Format.clock(d.num("media_duration")),
            d.int("media_width") > 0 ? "\(d.int("media_width"))×\(d.int("media_height"))" : "",
            Format.size(size),
            d.obj("composite_score").int("view_count") > 0 ? "点开 \(d.obj("composite_score").int("view_count")) 次" : ""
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
            let folder = detail.detail.str("library_folder").split(separator: "/").last.map(String.init) ?? ""
            Text((folder.isEmpty ? "同一文件夹" : folder) + " · \(detail.playlist.count)").font(.headline)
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

    private var info: some View {
        let d = detail.detail
        let rows = [
            InfoRow(label: "文件夹", value: d.str("library_folder")),
            InfoRow(label: "演员", value: d.strings("actors").joined(separator: "、")),
            InfoRow(label: "制作", value: d.str("creator")),
            InfoRow(label: "系列", value: d.str("series")),
            InfoRow(label: "标签", value: d.list("tags").map { $0.str("name") }.filter { !$0.isEmpty }.joined(separator: " · ")),
            InfoRow(label: "简介", value: d.str("desc"))
        ].filter { !$0.value.isEmpty }
        return VStack(alignment: .leading, spacing: 12) {
            ForEach(rows, id: \.label) { row in
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text(row.label).font(.subheadline).foregroundStyle(.secondary).frame(width: 48, alignment: .leading)
                    Text(row.value).font(.subheadline).textSelection(.enabled)
                    Spacer(minLength: 0)
                }
            }
        }
    }
}
