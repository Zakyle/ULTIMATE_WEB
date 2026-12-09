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
        .background(Color(.systemBackground))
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
                Text(latest.isEmpty ? "暂无更新" : latest).font(.caption).foregroundStyle(.secondary).lineLimit(2)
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

// ---------- 作者 / 演员的作品

struct CreatorPage: View {
    let model: NativeModel
    let name: String
    let content: ContentKind
    @State private var subscriptionId = ""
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
                        Text(queried ? "换个名字再试试" : "点「查询作品」到网站上查")
                    } actions: {
                        Button("查询作品") { Task { await load(reset: true, remote: true) } }.buttonStyle(.glassProminent)
                    }
                    .padding(.top, 30)
                } else {
                    HStack {
                        Text(total > 0 ? "共 \(total) 个作品" : "\(works.count) 个作品").font(.footnote).foregroundStyle(.secondary)
                        Spacer()
                        Button(selection.count == works.count ? "全不选" : "全选") {
                            selection = selection.count == works.count ? [] : Set(works.map(workId))
                        }
                        .font(.footnote)
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: content == .video ? 160 : 108), spacing: 12, alignment: .top)], spacing: 16) {
                        ForEach(Array(works.enumerated()), id: \.offset) { _, work in cell(work) }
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
        .background(Color(.systemBackground))
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
        .task { if works.isEmpty, !queried { await load(reset: true, remote: false) } }
        .safeAreaInset(edge: .bottom) {
            if !selection.isEmpty {
                HStack {
                    Text("已选 \(selection.count) 项").font(.subheadline)
                    Spacer()
                    Button("导入选中") { importing = true }.buttonStyle(.glassProminent)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: .rect(cornerRadius: 26, style: .continuous))
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
            }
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
        }
    }

    private func workId(_ work: JSON) -> String {
        for key in ["id", "video_id", "album_id", "comic_id"] where !work.str(key).isEmpty { return work.str(key) }
        return ""
    }

    private func cell(_ work: JSON) -> some View {
        let id = workId(work)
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
                if !creator.isEmpty { Text(creator).font(.caption2).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: selected)
        .contextMenu {
            ForEach(Presence.list(work)) { presence in
                Button("打开\(presence.label)里的这一项", systemImage: "arrow.up.forward.app") { model.push(presence.route(content)) }
            }
        }
    }

    private func resolve() async {
        let list = (try? await model.api.call(creatorBase(content) + "/list")) as? [JSON] ?? []
        subscriptionId = list.first { $0.str("name") == name }?.str("id") ?? ""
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
        let picked = works.filter { selection.contains(workId($0)) }
        var groups: [String: [String]] = [:]
        for work in picked {
            let platform = [work.str("platform"), work.obj("display").obj("badge").str("label"), work.str("plugin_name")].first { !$0.isEmpty } ?? ""
            guard !platform.isEmpty else { continue }
            groups[platform, default: []].append(workId(work))
        }
        var created = 0
        for (platform, ids) in groups {
            let body: JSON = ["import_type": "by_list", "target": target, "platform": content == .video ? platform.uppercased() : platform,
                              "item_ids": ids, "content_type": content.rawValue]
            if (try? await model.api.call("/v1/comic/import/online", method: "POST", body: body, timeout: 60)) != nil { created += 1 }
        }
        if created > 0 {
            selection = []
            model.toast.show("已创建 \(created) 个导入任务，到「我的 › 任务中心」看进度")
        } else {
            model.toast.show("导入失败：没找到来源平台")
        }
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
