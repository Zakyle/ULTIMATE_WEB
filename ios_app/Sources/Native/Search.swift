import Observation
import SwiftUI

// ---------- 全网搜索：在各个第三方平台上找，选中的导入本地库或预览库

/// 结果留着：去别的页面看一眼回来还在
@MainActor
@Observable
final class SearchState {
    struct Platform: Identifiable, Equatable {
        let id: String
        let label: String
    }

    let api: Api
    private(set) var content: ContentKind?
    var keyword = ""
    /// 已经搜过的词
    private(set) var searched = ""
    private(set) var works: [JSON] = []
    private(set) var page = 0
    private(set) var hasMore = false
    private(set) var loading = false
    private(set) var error = ""
    /// 哪些平台没搜成、为什么
    private(set) var notes: [String] = []
    var selection: Set<String> = []
    private(set) var platforms: [Platform] = []
    /// 只搜这些平台；空的就是全部
    var chosen: Set<String> = []
    /// 能按标签搜视频的平台
    private(set) var tagPlatform = ""
    @ObservationIgnored private var generation = 0

    init(api: Api) { self.api = api }

    /// 换了漫画 / 视频：清掉重来
    func prepare(_ value: ContentKind) async {
        if content != value {
            content = value
            generation += 1
            searched = ""
            works = []
            page = 0
            hasMore = false
            loading = false
            error = ""
            notes = []
            selection = []
            platforms = []
            chosen = []
        }
        guard platforms.isEmpty, let data = try? await api.object("/v1/comic/third-party/config"), content == value else { return }
        let adapters = data.obj("adapters")
        let plugins = data.list("plugins")
            .filter { $0.strings("media_types").contains { $0.lowercased() == value.rawValue } }
            .filter { plugin in
                let key = plugin.str("effective_config_key").isEmpty ? plugin.str("config_key") : plugin.str("effective_config_key")
                return adapters.obj(key).bool("enabled")
            }
            .sorted { ($0.int("order") == 0 ? 100 : $0.int("order")) < ($1.int("order") == 0 ? 100 : $1.int("order")) }
        platforms = plugins.filter { $0.strings("capabilities").contains("catalog.search") }.map { plugin in
            Platform(id: Self.name(plugin), label: [plugin.obj("configuration").str("label"), plugin.obj("identity").str("platform_label"), plugin.str("name")]
                .first { !$0.isEmpty } ?? Self.name(plugin).uppercased())
        }
        tagPlatform = value == .video ? plugins.first { $0.strings("capabilities").contains("taxonomy.tag_search") }.map(Self.name) ?? "" : ""
    }

    private static func name(_ plugin: JSON) -> String {
        let identity = plugin.obj("identity")
        return [identity.str("platform_label"), plugin.strings("lookup_names").first ?? "", identity.str("host_id_prefix"),
                plugin.str("config_key"), plugin.str("name"), plugin.str("plugin_id")].first { !$0.isEmpty }?.lowercased() ?? ""
    }

    func search() async {
        let text = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        searched = text
        works = []
        selection = []
        page = 0
        hasMore = false
        await load()
    }

    func more() async {
        guard hasMore, !loading else { return }
        await load()
    }

    private func load() async {
        guard let content else { return }
        generation += 1
        let mine = generation
        loading = true
        error = ""
        notes = []
        // 全选和不选是一回事
        let names = chosen.isEmpty || chosen.count == platforms.count ? "all" : chosen.sorted().joined(separator: ",")
        var query = [("keyword", searched), ("platform", names), ("page", "\(page + 1)")]
        if content == .comic { query.append(("limit", "40")) }
        do {
            let data = try await api.call(content == .video ? "/v1/video/third-party/search" : "/v1/comic/search-third-party", query, timeout: 180) as? JSON ?? [:]
            guard mine == generation else { return }
            works += data.list(content == .video ? "videos" : "results")
            page += 1
            hasMore = data.bool(content == .video ? "has_next" : "has_more")
            notes = data.obj("platform_errors").compactMap { name, reason in (reason as? String).map { "\(name.uppercased())：\($0)" } }.sorted()
        } catch {
            guard mine == generation else { return }
            self.error = error.localizedDescription
        }
        loading = false
    }
}

struct SearchPage: View {
    let model: NativeModel
    @State private var importing = false
    @FocusState private var focused: Bool

    private var content: ContentKind { model.mode == "video" ? .video : .comic }

    var body: some View {
        @Bindable var state = model.search
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if state.platforms.count > 1 { platformRow(state) }
                if !state.searched.isEmpty {
                    Button { model.searchLibrary(state.searched, content) } label: {
                        Label("在本地库里搜「\(state.searched)」", systemImage: "books.vertical").lineLimit(1)
                    }
                    .font(.footnote)
                }
                ForEach(state.notes, id: \.self) { note in
                    Label(note, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
                results(state)
            }
            .padding(16)
            .padding(.bottom, state.selection.isEmpty ? 24 : 90)
        }
        .pageBackground()
        .navigationTitle("全网搜索")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $state.keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索全网\(content.noun)")
        .searchFocused($focused)
        .autocorrectionDisabled()
        .textInputAutocapitalization(.never)
        .onSubmit(of: .search) { run() }
        .toolbar {
            if !state.tagPlatform.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("标签搜索", systemImage: "tag") {
                        model.openWeb("/video-tag-search?platform=" + (state.tagPlatform.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""))
                    }
                }
            }
        }
        .task(id: content) {
            await state.prepare(content)
            if state.searched.isEmpty, state.keyword.isEmpty { focused = true }
        }
        .safeAreaInset(edge: .bottom) {
            if !state.selection.isEmpty { ImportBar(count: state.selection.count) { importing = true } }
        }
        .confirmationDialog("导入到哪里？", isPresented: $importing, titleVisibility: .visible) {
            Button("导入到本地库") { add("home") }
            Button("导入到预览库") { add("recommendation") }
        }
    }

    private func run() {
        focused = false
        Task { await model.search.search() }
    }

    private func add(_ target: String) {
        let state = model.search
        Task {
            if await model.importWorks(state.works.filter { state.selection.contains(RemoteWork.id($0)) }, content: content, to: target) { state.selection = [] }
        }
    }

    /// 只在选中的平台上搜
    private func platformRow(_ state: SearchState) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                platformChip("全部平台", on: state.chosen.isEmpty) { state.chosen = [] }
                ForEach(state.platforms) { platform in
                    platformChip(platform.label, on: state.chosen.contains(platform.id)) {
                        if state.chosen.contains(platform.id) { state.chosen.remove(platform.id) } else { state.chosen.insert(platform.id) }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
    }

    private func platformChip(_ label: String, on: Bool, change: @escaping () -> Void) -> some View {
        Button {
            change()
            // 已经搜过的，换了平台接着搜同一个词
            if !model.search.searched.isEmpty { run() }
        } label: {
            Text(label)
                .font(.footnote.weight(on ? .semibold : .regular))
                .foregroundStyle(on ? Color.white : Color.primary)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(on ? Color.accentColor : Color.secondary.opacity(0.14), in: .capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    @ViewBuilder private func results(_ state: SearchState) -> some View {
        @Bindable var bound = state
        if state.loading, state.works.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                Text("正在各个平台上找，可能要等一会儿").font(.footnote).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 80)
        } else if state.works.isEmpty {
            ContentUnavailableView {
                Label(state.searched.isEmpty ? "搜索全网\(content.noun)" : state.error.isEmpty ? "没有找到" : "搜索失败", systemImage: "magnifyingglass")
            } description: {
                Text(state.searched.isEmpty ? "输入关键词，按键盘上的搜索" : state.error.isEmpty ? "换个关键词再试试" : state.error)
            } actions: {
                if !state.error.isEmpty { Button("重试") { run() }.buttonStyle(.glass) }
            }
            .padding(.top, 40)
        } else {
            let all = state.selection.count == Set(state.works.map(RemoteWork.id)).count
            HStack {
                Text("\(state.works.count) 个结果 · 点封面选中").font(.footnote).foregroundStyle(.secondary)
                Spacer()
                Button(all ? "全不选" : "全选") { state.selection = all ? [] : Set(state.works.map(RemoteWork.id)) }.font(.footnote)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: content == .video ? 160 : 108), spacing: 12, alignment: .top)], spacing: 16) {
                ForEach(Array(state.works.enumerated()), id: \.offset) { _, work in
                    RemoteWorkCell(model: model, work: work, content: content, selection: $bound.selection)
                }
            }
            if !state.error.isEmpty { Text(state.error).font(.footnote).foregroundStyle(.red) }
            if state.hasMore {
                Button { Task { await state.more() } } label: {
                    if state.loading { ProgressView() } else { Text("加载更多") }
                }
                .frame(maxWidth: .infinity)
                .buttonStyle(.glass)
            }
        }
    }
}