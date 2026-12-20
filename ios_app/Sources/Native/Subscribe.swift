import SwiftUI

// ---------- 订阅：漫画订阅作者，视频订阅演员

/// 作者 / 演员接口：漫画 /v1/author，视频 /v1/actor
private func creatorBase(_ content: ContentKind) -> String { content == .video ? "/v1/actor" : "/v1/author" }
private func creatorNoun(_ content: ContentKind) -> String { content == .video ? "演员" : "作者" }

/// 作品已经在本地库 / 预览库里了
private struct Presence: Identifiable {
    let id: String
    let preview: Bool
    var label: String { preview ? "预览库" : "本地库" }

    static func list(_ work: JSON) -> [Presence] {
        var rows = work.list("library_presences")
        if rows.isEmpty, !work.obj("library_presence").isEmpty { rows = [work.obj("library_presence")] }
        return rows.filter { !$0.str("id").isEmpty }.map { Presence(id: $0.str("id"), preview: $0.str("source") == "preview") }
    }

    func route(_ content: ContentKind) -> NativeRoute {
        if preview { return .preview(id, content) }
        return content == .video ? .video(id) : .comic(id)
    }
}

struct SubscribeView: View {
    @Bindable var model: NativeModel
    @Namespace private var zoom

    var body: some View {
        NavigationStack(path: $model.subscribePath) {
            SubscribeHome(model: model)
                .navigationDestination(for: NativeRoute.self) { RouteView(model: model, route: $0, zoom: zoom) }
        }
        .nativeSheets(model, active: model.overlayRoot == nil && model.shownPage == .subscribe)
        .onChange(of: model.subscribePath.isEmpty) { _, empty in
            if empty { model.release() }
        }
    }
}

private struct SubscribeHome: View {
    let model: NativeModel
    @State private var items: [JSON] = []
    @State private var loading = false
    @State private var loaded = false
    @State private var keyword = ""
    @State private var checking = false
    @State private var adding = false
    @State private var removing: JSON?
    @State private var naming: SearchNameTarget?

    private var content: ContentKind { model.mode == "video" ? .video : .comic }
    private var shown: [JSON] {
        let text = keyword.trimmingCharacters(in: .whitespaces).lowercased()
        return text.isEmpty ? items : items.filter { $0.str("name").lowercased().contains(text) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if items.isEmpty {
                    if !loaded {
                        ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
                    } else {
                        ContentUnavailableView {
                            Label("还没有订阅", systemImage: "person.crop.circle.badge.plus")
                        } description: {
                            Text(content == .video ? "订阅演员后可以追踪最新视频" : "订阅作者后可以追踪最新漫画")
                        } actions: {
                            Button("添加订阅") { adding = true }.buttonStyle(.glassProminent)
                        }
                        .padding(.top, 40)
                    }
                } else {
                    Text("已订阅 \(shown.count) 位\(creatorNoun(content))").font(.footnote).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 158), spacing: 12, alignment: .top)], spacing: 18) {
                        ForEach(Array(shown.enumerated()), id: \.offset) { _, item in card(item) }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 96)
        }
        .pageBackground()
        .navigationTitle(content == .video ? "演员订阅" : "作者订阅")
        .searchable(text: $keyword, placement: .navigationBarDrawer(displayMode: .always), prompt: "搜索已订阅")
        .refreshable { await load() }
        .task(id: content) {
            items = []
            loaded = false
            await load()
        }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if checking {
                    ProgressView()
                } else {
                    Button { Task { await checkUpdates() } } label: { Image(systemName: "arrow.clockwise") }
                        .accessibilityLabel("检查更新")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { adding = true } label: { Image(systemName: "plus") }.accessibilityLabel("添加订阅")
            }
        }
        .sheet(isPresented: $adding) {
            AddSubscriptionSheet(model: model, content: content) { Task { await load() } }
        }
        .sheet(item: $naming) { target in
            SearchNameSheet(model: model, target: target) { Task { await searchAgain(target.id) } }
        }
        .confirmationDialog("取消订阅「\(removing?.str("name") ?? "")」？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("取消订阅", role: .destructive) {
                if let item = removing { Task { await unsubscribe(item) } }
            }
        }
    }

    private func card(_ item: JSON) -> some View {
        let work = item.obj("latest_work")
        let coverText = [item.str("latest_work_cover_url"), work.str("cover_path_local"), work.str("cover_path"), work.str("cover_url"), item.str("avatar_url")]
            .first { !$0.isEmpty } ?? ""
        let fresh = item.int("new_work_count")
        let latest = item.str("last_work_title").isEmpty ? work.str("title") : item.str("last_work_title")
        return Button { open(item) } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    if let url = model.api.url(coverText) {
                        RemoteImage(url, size: 480)
                    } else {
                        placeholder(item.str("name"))
                    }
                }
                .aspectRatio(content == .video ? 0.72 : 0.7, contentMode: .fit)
                .frame(maxWidth: .infinity)
                .clipped()
                .overlay(alignment: .topLeading) { CoverTag(text: creatorNoun(content)).padding(5) }
                .overlay(alignment: .topTrailing) {
                    if fresh > 0 { CoverTag(text: "\(fresh) 新", tint: .red.opacity(0.9)).padding(5) }
                }
                .overlay(alignment: .bottomLeading) {
                    HStack(spacing: 4) {
                        ForEach(Presence.list(work)) { presence in
                            CoverTag(text: "已在" + presence.label, tint: presence.preview ? .orange.opacity(0.9) : .green.opacity(0.85))
                        }
                    }
                    .padding(5)
                }
                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                HStack(spacing: 4) {
                    Text(item.str("name")).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                }
                if content == .comic, item.str("search_state") == "failed" {
                    Text("上次没查成，请检查漫画插件和网络").font(.caption).foregroundStyle(.secondary).lineLimit(2)
                } else if content == .comic, item.str("search_state") == "empty" {
                    Text("没有搜到作品，长按可以设置搜索用名").font(.caption).foregroundStyle(.orange).lineLimit(2)
                } else {
                    Text(latest.isEmpty ? "暂无更新" : latest).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    let meta = content == .comic ? Format.work(work) : ""
                    if !meta.isEmpty { Text(meta).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(1) }
                }
                let checked = item.str("last_check_time")
                Text(checked.isEmpty ? "尚未检查" : "检查于 " + Format.added(checked) + (item.str("latest_work_platform").isEmpty ? "" : " · " + item.str("latest_work_platform")))
                    .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(Presence.list(work)) { presence in
                Button("打开\(presence.label)里的最新作品", systemImage: "arrow.up.forward.app") { model.push(presence.route(content)) }
            }
            if content == .comic {
                Button("搜索用名", systemImage: "character.magnify") { naming = SearchNameTarget(item) }
            }
            Button("取消订阅", systemImage: "person.crop.circle.badge.minus", role: .destructive) { removing = item }
        }
    }

    private func placeholder(_ name: String) -> some View {
        let seed = name.unicodeScalars.reduce(0) { $0 + Int($1.value) }
        let hue = Double(seed % 360) / 360
        return LinearGradient(colors: [Color(hue: hue, saturation: 0.72, brightness: 0.55), Color(hue: (Double((seed + 48) % 360)) / 360, saturation: 0.7, brightness: 0.8)],
                              startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay { Text(String(name.prefix(2))).font(.largeTitle.weight(.bold)).foregroundStyle(.white) }
    }

    private func open(_ item: JSON) {
        let id = item.str("id")
        if item.int("new_work_count") > 0, !id.isEmpty {
            model.api.send(creatorBase(content) + "/clear-new-count/" + id, body: [:])
            if let index = items.firstIndex(where: { $0.str("id") == id }) { items[index]["new_work_count"] = 0 }
        }
        model.openCreator(item.str("name"), content: content)
    }

    private func load() async {
        loading = true
        let data = try? await model.api.call(creatorBase(content) + "/list")
        items = data as? [JSON] ?? []
        loaded = true
        loading = false
    }

    /// 改了搜索用名：马上按新写法查一次这位作者
    private func searchAgain(_ id: String) async {
        model.toast.show("已保存，正在重新搜索…")
        let done = (try? await model.api.call(creatorBase(.comic) + "/check-updates", method: "POST", body: ["author_id": id], timeout: 300)) != nil
        guard content == .comic else { return }
        await load()
        switch items.first(where: { $0.str("id") == id })?.str("search_state") ?? "" {
        case "ok" where done: model.toast.show("找到作品了")
        case "empty" where done: model.toast.show("还是没有搜到作品，换个写法试试")
        default: model.toast.show("没查成，请检查漫画插件和网络")
        }
    }

    private func checkUpdates() async {
        checking = true
        do {
            let data = try await model.api.call(creatorBase(content) + "/check-updates", method: "POST", body: [:], timeout: 600) as? JSON ?? [:]
            let total = data.int("total_new_works")
            model.toast.show(total > 0 ? "共 \(total) 个新作品" : "暂无新作品")
            await load()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        checking = false
    }

    private func unsubscribe(_ item: JSON) async {
        let key = content == .video ? "actor_id" : "author_id"
        do {
            _ = try await model.api.call(creatorBase(content) + "/unsubscribe", method: "DELETE", body: [key: item.str("id")])
            items.removeAll { $0.str("id") == item.str("id") }
            model.toast.show("已取消订阅")
        } catch {
            model.toast.show(error.localizedDescription)
        }
    }
}

private struct AddSubscriptionSheet: View {
    let model: NativeModel
    let content: ContentKind
    let done: () -> Void
    @State private var name = ""
    @State private var searchName = ""
    @State private var platform = ""
    @State private var source = ""
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(content == .video ? "演员名称" : "作者名称", text: $name)
                        .autocorrectionDisabled()
                }
                if content == .comic {
                    SearchNameSection(text: $searchName, title: "搜索用名（可选）")
                }
                if content == .video {
                    Section {
                        TextField("平台，例如 javdb", text: $platform)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        TextField("演员页链接或演员 ID", text: $source)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                    } header: {
                        Text("手动指定来源（可选）")
                    } footer: {
                        Text("同名演员或自动识别不准时用。留空就按名字自动订阅。")
                    }
                }
            }
            .disabled(busy)
            .navigationTitle(content == .video ? "添加演员订阅" : "添加作者订阅")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else {
                        Button("订阅") { Task { await save() } }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    /// 演员页链接里取出演员 ID（/actors/xxx），取不到就当它本身是 ID
    private func actorId(_ raw: String) -> String {
        let text = raw.trimmingCharacters(in: .whitespaces)
        let parts = text.split(separator: "/").map(String.init)
        if let index = parts.firstIndex(where: { ["actor", "actors", "star", "stars", "person", "persons"].contains($0.lowercased()) }), index + 1 < parts.count {
            let id = parts[index + 1].split(separator: "?").first.map(String.init) ?? ""
            return id.removingPercentEncoding ?? id
        }
        return text
    }

    private func save() async {
        let title = name.trimmingCharacters(in: .whitespaces)
        var body: JSON = ["name": title]
        let alias = searchName.trimmingCharacters(in: .whitespacesAndNewlines)
        if content == .comic, !alias.isEmpty { body["search_name"] = alias }
        if content == .video, !source.trimmingCharacters(in: .whitespaces).isEmpty {
            let key = platform.trimmingCharacters(in: .whitespaces).lowercased()
            guard !key.isEmpty else {
                model.toast.show("请填写平台名称")
                return
            }
            body["actor_refs"] = [["platform": key, "actor_id": actorId(source), "actor_name": title,
                                   "actor_url": source.contains("/") ? source.trimmingCharacters(in: .whitespaces) : ""]]
        }
        busy = true
        do {
            _ = try await model.api.call(creatorBase(content) + "/subscribe", method: "POST", body: body, timeout: 120)
            model.toast.show("已订阅")
            done()
            dismiss()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

// ---------- 搜索用名：去来源网站搜作品时用的名字，列表里照旧显示作者原名

struct SearchNameTarget: Identifiable {
    let id: String
    let name: String
    let aliases: [String]
    let searchName: String

    init(_ author: JSON) {
        id = author.str("id")
        name = author.str("name")
        aliases = author.strings("aliases")
        searchName = author.str("search_name")
    }
}

private struct SearchNameSection: View {
    @Binding var text: String
    let title: String

    var body: some View {
        Section {
            TextField("例如 group:\"罗马字名$\"", text: $text)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
        } header: {
            Text(title)
        } footer: {
            Text("填作者或社团在来源网站上的写法，也可以直接粘贴 E-Hentai 的标签链接；多个用分号隔开，结果会合并。留空就用作者名和库里的别名搜，并自动换成对应的罗马字标签。")
        }
    }
}

private struct SearchNameSheet: View {
    let model: NativeModel
    let target: SearchNameTarget
    /// 改了才调用
    let changed: () -> Void
    @State private var text: String
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    init(model: NativeModel, target: SearchNameTarget, changed: @escaping () -> Void) {
        self.model = model
        self.target = target
        self.changed = changed
        _text = State(initialValue: target.searchName)
    }

    var body: some View {
        NavigationStack {
            Form {
                SearchNameSection(text: $text, title: "搜「" + ([target.name] + target.aliases).joined(separator: "、") + "」的作品时用")
            }
            .disabled(busy)
            .navigationTitle("搜索用名")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy { ProgressView() } else { Button("保存") { Task { await save() } } }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() async {
        busy = true
        do {
            let saved = try await model.api.call("/v1/author/search-name", method: "POST",
                                                 body: ["author_id": target.id, "search_name": text.trimmingCharacters(in: .whitespacesAndNewlines)]) as? JSON ?? [:]
            dismiss()
            if saved.str("search_name") != target.searchName { changed() }
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

// ---------- 作者 / 演员的作品

struct CreatorPage: View {
    let model: NativeModel
    let name: String
    let content: ContentKind
    @State private var subscriptionId = ""
    @State private var subscription: JSON = [:]
    @State private var naming: SearchNameTarget?
    @State private var works: [JSON] = []
    @State private var total = 0
    @State private var hasMore = false
    @State private var offset = 0
    @State private var loading = false
    @State private var queried = false
    @State private var selection: Set<String> = []
    @State private var importing = false
    @State private var busy = false

    private let pageSize = 20

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                if loading, works.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                } else if works.isEmpty {
                    ContentUnavailableView {
                        Label(queried ? "没有查到作品" : "还没有缓存的作品", systemImage: "rectangle.stack")
                    } description: {
                        Text(queried ? (content == .comic && !subscriptionId.isEmpty ? "来源网站上的写法可能不一样，设置搜索用名再试试" : "换个名字再试试") : "点「查询作品」到网站上查")
                    } actions: {
                        Button("查询作品") { Task { await load(reset: true, remote: true) } }.buttonStyle(.glassProminent)
                    }
                    .padding(.top, 30)
                } else {
                    HStack {
                        Text(total > 0 ? "共 \(total) 个作品" : "\(works.count) 个作品").font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button(selection.count == works.count ? "全不选" : "全选") {
                            selection = selection.count == works.count ? [] : Set(works.map(RemoteWork.id))
                        }
                        .font(.footnote)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: content == .video ? 160 : 108), spacing: 12, alignment: .top)], spacing: 16) {
                        ForEach(Array(works.enumerated()), id: \.offset) { _, work in
                            RemoteWorkCell(model: model, work: work, content: content, selection: $selection)
                        }
                    }
                    if hasMore {
                        Button { Task { await load(reset: false, remote: true) } } label: {
                            if loading { ProgressView() } else { Text("加载更多") }
                        }
                        .frame(maxWidth: .infinity)
                        .buttonStyle(.glass)
                    }
                }
            }
            .padding(16)
            .padding(.bottom, selection.isEmpty ? 24 : 90)
        }
        .pageBackground()
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task { if works.isEmpty, !queried { await load(reset: true, remote: false) } }
        .safeAreaInset(edge: .bottom) {
            if !selection.isEmpty { ImportBar(count: selection.count) { importing = true } }
        }
        .sheet(item: $naming) { target in
            SearchNameSheet(model: model, target: target) { Task { await load(reset: true, remote: true) } }
        }
        .confirmationDialog("导入到哪里？", isPresented: $importing, titleVisibility: .visible) {
            Button("导入到本地库") { Task { await importSelected("home") } }
            Button("导入到预览库") { Task { await importSelected("recommendation") } }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                Image(systemName: "person.crop.circle.fill").font(.system(size: 52)).foregroundStyle(.tertiary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(name).font(.title3.weight(.bold))
                    Text(creatorNoun(content) + (subscriptionId.isEmpty ? " · 未订阅" : " · 已订阅")).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer()
            }
            HStack(spacing: 10) {
                if subscriptionId.isEmpty {
                    Button { Task { await toggleSubscribe() } } label: { Label("订阅", systemImage: "plus").frame(maxWidth: .infinity) }
                        .buttonStyle(.glassProminent)
                } else {
                    Button { Task { await toggleSubscribe() } } label: { Label("已订阅", systemImage: "checkmark").frame(maxWidth: .infinity) }
                        .buttonStyle(.glass)
                }
                Button { Task { await load(reset: true, remote: true) } } label: {
                    Label("查询作品", systemImage: "magnifyingglass").frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
                .disabled(loading)
            }
            .font(.subheadline)
            .disabled(busy)
            if content == .comic, !subscriptionId.isEmpty {
                Button { naming = SearchNameTarget(subscription) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "character.magnify")
                        Text(searchNameText).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var searchNameText: String {
        let saved = subscription.str("search_name")
        if !saved.isEmpty { return "搜索用名：" + saved }
        let aliases = subscription.strings("aliases")
        return aliases.isEmpty ? "设置搜索用名" : "别名：" + aliases.joined(separator: "、")
    }

    private func resolve() async {
        let list = (try? await model.api.call(creatorBase(content) + "/list")) as? [JSON] ?? []
        subscription = list.first { $0.str("name") == name } ?? [:]
        subscriptionId = subscription.str("id")
    }

    /// 订阅了的先看缓存，「查询作品」才去网站上查；没订阅的只能查网站
    private func load(reset: Bool, remote: Bool) async {
        loading = true
        if reset {
            await resolve()
            offset = 0
            selection = []
        }
        let base = creatorBase(content)
        do {
            let data: JSON
            if !subscriptionId.isEmpty {
                data = try await model.api.object(base + "/works/" + subscriptionId, [
                    ("offset", "\(offset)"), ("limit", "\(pageSize)"),
                    ("cache_only", remote ? "false" : "true"), ("force_refresh", remote && reset ? "true" : "false")
                ])
            } else if remote {
                var query: [(String, String)] = [(content == .video ? "actor_name" : "author_name", name), ("offset", "\(offset)"), ("limit", "\(pageSize)")]
                if content == .video, reset { query.append(("force_refresh", "true")) }
                data = try await model.api.object(base + "/search-works", query)
            } else {
                loading = false
                return
            }
            let rows = data.list("works")
            works = reset ? rows : works + rows
            total = data.int("total")
            hasMore = data.bool("has_more")
            offset = works.count
            if remote { queried = true }
        } catch {
            model.toast.show(error.localizedDescription)
        }
        loading = false
    }

    private func importSelected(_ target: String) async {
        if await model.importWorks(works.filter { selection.contains(RemoteWork.id($0)) }, content: content, to: target) { selection = [] }
    }

    private func toggleSubscribe() async {
        busy = true
        let base = creatorBase(content)
        do {
            if subscriptionId.isEmpty {
                _ = try await model.api.call(base + "/subscribe", method: "POST", body: ["name": name], timeout: 120)
                model.toast.show("已订阅")
            } else {
                _ = try await model.api.call(base + "/unsubscribe", method: "DELETE", body: [content == .video ? "actor_id" : "author_id": subscriptionId])
                model.toast.show("已取消订阅")
            }
            await resolve()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

// ---------- 网站上的作品：全网搜索、作者 / 演员的作品页共用

enum RemoteWork {
    static func id(_ work: JSON) -> String {
        for key in ["id", "video_id", "album_id", "comic_id"] where !work.str(key).isEmpty { return work.str(key) }
        return ""
    }

    static func platform(_ work: JSON) -> String {
        [work.str("platform"), work.obj("display").obj("badge").str("label"), work.str("plugin_name")].first { !$0.isEmpty } ?? ""
    }

    /// 网页上看这个作品详情的地址
    static func detailPath(_ id: String, _ platform: String, _ content: ContentKind) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/;&+=")
        func escaped(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: allowed) ?? text }
        return "/\(content.rawValue)/\(escaped(id))?platform=\(escaped(platform))"
    }
}

extension NativeModel {
    /// 按来源平台各建一个导入任务；建成了返回真
    func importWorks(_ works: [JSON], content: ContentKind, to target: String) async -> Bool {
        var groups: [String: [String]] = [:]
        for work in works {
            let platform = RemoteWork.platform(work)
            guard !platform.isEmpty else { continue }
            groups[platform, default: []].append(RemoteWork.id(work))
        }
        var created = 0
        var problem = ""
        for (platform, ids) in groups {
            let body: JSON = ["import_type": "by_list", "target": target, "platform": content == .video ? platform.uppercased() : platform,
                              "item_ids": ids, "content_type": content.rawValue]
            do {
                _ = try await api.call("/v1/comic/import/online", method: "POST", body: body, timeout: 60)
                created += 1
            } catch {
                problem = error.localizedDescription
            }
        }
        if created > 0 {
            toast.show("已创建 \(created) 个导入任务，到「我的 › 任务中心」看进度")
        } else {
            toast.show("导入失败：" + (problem.isEmpty ? "没找到来源平台" : problem))
        }
        return created > 0
    }
}

struct RemoteWorkCell: View {
    let model: NativeModel
    let work: JSON
    let content: ContentKind
    @Binding var selection: Set<String>

    var body: some View {
        let id = RemoteWork.id(work)
        let selected = selection.contains(id)
        let cover = [work.str("cover_url"), work.str("cover_path_local"), work.str("cover_path"), work.str("cover")].first { !$0.isEmpty } ?? ""
        let platform = platformBadge(work)
        return Button {
            if selected { selection.remove(id) } else { selection.insert(id) }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                RemoteImage(model.api.url(cover), size: 480, mode: content == .video ? .fit : .fill)
                    .aspectRatio(content == .video ? 1.5 : 0.7, contentMode: .fit)
                    .background(Color.secondary.opacity(0.12))
                    .overlay(alignment: .topLeading) { if !platform.isEmpty { CoverTag(text: platform).padding(5) } }
                    .overlay(alignment: .topTrailing) {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, selected ? Color.accentColor : Color.black.opacity(0.35))
                            .padding(5)
                    }
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 4) {
                            ForEach(Presence.list(work)) { presence in
                                CoverTag(text: presence.label, tint: presence.preview ? .orange.opacity(0.9) : .green.opacity(0.85))
                            }
                        }
                        .padding(5)
                    }
                    .clipShape(.rect(cornerRadius: 10, style: .continuous))
                Text(work.str("title")).font(.caption.weight(.semibold)).lineLimit(2)
                let creator = work.str("author").isEmpty ? work.str("actor") : work.str("author")
                let meta = content == .comic ? Format.work(work) : ""
                let line = meta.isEmpty ? creator : meta
                if !line.isEmpty { Text(line).font(.caption2).foregroundStyle(.secondary).monospacedDigit().lineLimit(2) }
            }
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: selected)
        .contextMenu {
            ForEach(Presence.list(work)) { presence in
                Button("打开\(presence.label)里的这一项", systemImage: "arrow.up.forward.app") { model.push(presence.route(content)) }
            }
            let platform = RemoteWork.platform(work)
            if !id.isEmpty, !platform.isEmpty {
                Button("看网站上的详情", systemImage: "info.circle") { model.openWeb(RemoteWork.detailPath(id, platform, content)) }
            }
        }
    }
}

/// 选了作品以后底下的导入条
struct ImportBar: View {
    let count: Int
    let action: () -> Void

    var body: some View {
        HStack {
            Text("已选 \(count) 项").font(.subheadline)
            Spacer()
            Button("导入选中", action: action).buttonStyle(.glassProminent)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 6)
    }
}
