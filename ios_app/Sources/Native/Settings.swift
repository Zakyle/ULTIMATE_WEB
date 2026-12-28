import SwiftUI

// ---------- 系统设置：和桌面端一样分「通用 / 漫画 / 视频」

struct SettingsPage: View {
    let model: NativeModel
    @State private var tab = 0
    @State private var resetting = false

    var body: some View {
        Form {
            Section {
                Picker("分类", selection: $tab) {
                    Text("通用").tag(0)
                    Text("漫画").tag(1)
                    Text("视频").tag(2)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            }
            switch tab {
            case 0: GeneralSettings(model: model)
            case 1: ComicSettings(model: model)
            default: PlayerSettings(model: model)
            }
            Section {
                Button(tab == 0 ? "重置全部设置" : tab == 1 ? "恢复漫画默认设置" : "恢复播放器默认设置", role: .destructive) { resetting = true }
                    .frame(maxWidth: .infinity)
            }
        }
        .pageList()
        .navigationTitle("系统设置")
        .navigationBarTitleDisplayMode(.inline)
        .alert(tab == 0 ? "重置全部设置" : tab == 1 ? "恢复漫画默认设置" : "恢复播放器默认设置", isPresented: $resetting) {
            Button("恢复", role: .destructive) { reset() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(tab == 0 ? "通用、漫画阅读、播放器的设置都恢复为默认值。壁纸和电脑上的配置（预览图数量、日志、平台）不受影响。"
                 : tab == 1 ? "阅读设置恢复为默认值，语义检索和识图补全不受影响。" : "播放器设置恢复为默认值，音量保留。")
        }
    }

    private func reset() {
        if tab != 2 {
            ReaderSettings().save()
            ReaderSettings.forgetModes()
            NotificationCenter.default.post(name: .readerDefaultsChanged, object: nil)
        }
        if tab != 1 { model.emit?("native.playerPrefs.reset", [:]) }
        if tab == 0 {
            model.setPref(theme: "system")
            model.setPref(floating: true)
            UserDefaults.standard.removeObject(forKey: "native.episodePageSize")
            UserDefaults.standard.removeObject(forKey: "native.listMode")
            UserDefaults.standard.removeObject(forKey: "native.listPageSize")
            model.library.refresh()
            model.comics.refresh()
            model.preview.refresh()
            NotificationCenter.default.post(name: .readerDefaultsChanged, object: nil)
        }
        model.toast.show("已恢复默认设置")
    }
}

extension Notification.Name {
    static let readerDefaultsChanged = Notification.Name("ulw.readerDefaultsChanged")
}

// ---------- 通用

private struct GeneralSettings: View {
    let model: NativeModel
    @State private var loaded = false
    @State private var previewCount = 10
    @State private var debug = false
    @State private var pageSize = EpisodePaging.size
    @State private var listPaged = ListPaging.paged
    @State private var listSize = ListPaging.size
    @State private var system: JSON = [:]
    @State private var configDir: JSON = [:]
    @State private var password = ""
    @State private var confirm = ""
    @State private var savingPassword = false
    @State private var normalSpace = true

    var body: some View {
        Group {
            Section {
                Picker("界面主题", selection: Binding(get: { model.prefs.theme }, set: { model.setPref(theme: $0) })) {
                    Text("跟随系统").tag("system")
                    Text("浅色").tag("light")
                    Text("深色").tag("dark")
                    Text("护眼").tag("sepia")
                }
                Toggle("悬浮切换按钮", isOn: Binding(get: { model.prefs.floating }, set: { model.setPref(floating: $0) }))
                Picker("分P / 章节每页", selection: $pageSize) {
                    ForEach(EpisodePaging.options, id: \.self) { Text("\($0) 条").tag($0) }
                }
                .onChange(of: pageSize) { _, value in UserDefaults.standard.set(value, forKey: "native.episodePageSize") }
            } header: {
                Text("显示")
            } footer: {
                Text("这三项只保存在这台手机上。分P、选集、文件夹播放列表和漫画章节超过这个数就分页。")
            }
            WallpaperSettings(model: model)
            AppLockSettings()
            Section {
                Picker("列表加载方式", selection: $listPaged) {
                    Text("滚到底自动加载").tag(false)
                    Text("分页").tag(true)
                }
                .onChange(of: listPaged) { _, value in
                    UserDefaults.standard.set(value ? "pages" : "scroll", forKey: "native.listMode")
                    refreshLists()
                }
                if listPaged {
                    Picker("每页数量", selection: $listSize) {
                        ForEach(ListPaging.options, id: \.self) { Text("\($0) 个").tag($0) }
                    }
                    .onChange(of: listSize) { _, value in
                        UserDefaults.standard.set(value, forKey: "native.listPageSize")
                        refreshLists()
                    }
                }
                Stepper("视频预览图 \(previewCount) 张", value: $previewCount, in: 1...60)
                    .onChange(of: previewCount) { _, value in
                        guard loaded else { return }
                        save(["video_preview_count": value])
                    }
            } header: {
                Text("列表与内容")
            } footer: {
                Text("本地库、漫画库、文件夹和预览库可以滚到底自动加载，也可以分页，底部的页码点一下能直接跳页；这两项只保存在这台手机上。视频预览图是打开视频详情页时截几张，已经截好的不变。")
            }
            Section {
                Toggle("详细日志", isOn: $debug)
                    .onChange(of: debug) { _, value in
                        guard loaded else { return }
                        save(["debug_mode": value])
                    }
                if normalSpace {
                    NavigationLink("第三方平台配置") { ThirdPartyPage(model: model) }
                }
            } header: {
                Text("平台与诊断")
            } footer: {
                Text("详细日志会记录更完整的诊断信息；关闭时只保留错误和重要操作。")
            }
            Section {
                SecureField("新密码", text: $password).textContentType(.newPassword)
                SecureField("确认密码", text: $confirm).textContentType(.newPassword)
                Button {
                    Task { await savePassword() }
                } label: {
                    HStack {
                        Text(normalSpace ? "保存项目密码" : "仅正常空间可修改")
                        if savingPassword { Spacer(); ProgressView() }
                    }
                }
                .disabled(!normalSpace || password.isEmpty || savingPassword)
            } header: {
                Text("项目密码")
            } footer: {
                Text("保存后新密码立即用于之后的登录，不会显示当前密码。")
            }
            Section {
                LabeledContent("地址", value: model.api.server.address)
                let runtime = system.obj("runtime")
                if !runtime.isEmpty {
                    LabeledContent("运行模式", value: runtime.str("runtime_profile"))
                    LabeledContent("第三方平台", value: runtime.bool("third_party_enabled") ? "已启用" : "未启用")
                }
                path("数据目录", system.str("current_runtime_data_dir"))
                if !system.str("resolved_data_dir").isEmpty, system.str("resolved_data_dir") != system.str("current_runtime_data_dir") {
                    path("重启后的数据目录", system.str("resolved_data_dir"))
                }
                path("配置目录", configDir.str("runtime_config_dir"))
            } header: {
                Text("电脑")
            } footer: {
                Text("数据目录、配置目录、端口和局域网访问在电脑上的「管理 › 服务设置」里改：要迁移文件、重启服务，不适合在手机上操作。")
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .readerDefaultsChanged)) { _ in
            // 「重置全部设置」之后把这几项显示成默认值
            pageSize = EpisodePaging.size
            listPaged = ListPaging.paged
            listSize = ListPaging.size
        }
        .task {
            if let data = try? await model.api.object("/v1/config") {
                previewCount = max(1, data.int("video_preview_count"))
                debug = data.bool("debug_mode")
            }
            system = (try? await model.api.object("/v1/config/system")) ?? [:]
            configDir = (try? await model.api.object("/v1/config/system/config-dir")) ?? [:]
            if let auth = try? await model.api.object("/v1/auth/status") {
                normalSpace = auth.str("mode").isEmpty || auth.str("mode") == "normal"
            }
            // 等上面的赋值触发完 onChange 再开始保存
            try? await Task.sleep(for: .milliseconds(100))
            loaded = true
        }
    }

    @ViewBuilder private func path(_ label: String, _ value: String) -> some View {
        if !value.isEmpty {
            LabeledContent(label) {
                Text(value).font(.footnote).textSelection(.enabled)
            }
        }
    }

    private func save(_ body: JSON) {
        Task {
            do {
                _ = try await model.api.call("/v1/config", method: "PUT", body: body)
            } catch {
                model.toast.show(error.localizedDescription)
            }
        }
    }

    /// 换了加载方式，已经打开的列表从第一页重新取
    private func refreshLists() {
        model.library.refresh()
        if model.comicsCreated { model.comics.refresh() }
        if model.created.contains(.preview) { model.preview.refresh() }
    }

    private func savePassword() async {
        guard password == confirm else {
            model.toast.show("两次输入的密码不一致")
            return
        }
        savingPassword = true
        do {
            _ = try await model.api.call("/v1/auth/password", method: "PUT", body: ["password": password])
            password = ""
            confirm = ""
            model.toast.show("项目密码已更新")
        } catch {
            model.toast.show(error.localizedDescription)
        }
        savingPassword = false
    }
}

// ---------- 漫画：阅读默认值、语义检索、识图补全

private struct ComicSettings: View {
    let model: NativeModel
    @State private var reader = ReaderSettings.load()
    @State private var loaded = false
    @State private var semantic = false
    @State private var savingEngine = false
    @State private var status: JSON = [:]
    @State private var rebuilding = false
    @State private var vision: JSON = [:]
    @State private var supported = true

    private var index: JSON { status.obj("index") }
    private var rebuildRunning: Bool { status.obj("rebuild").bool("running") }

    var body: some View {
        Group {
            Section {
                Picker("翻页方式", selection: $reader.mode) {
                    ForEach(ReaderSettings.Mode.allCases) { Text($0.label).tag($0) }
                }
                if reader.mode == .paged {
                    Toggle("从右往左翻（日漫）", isOn: $reader.rightToLeft)
                }
                ReaderTurnOptions(settings: $reader)
            } header: {
                Text("翻页")
            } footer: {
                Text(reader.tapZone.hint + "阅读设置只保存在这台手机上，阅读时也能在菜单的「设置」里调，两边是同一份。")
            }
            Section("画面") {
                Picker("背景", selection: $reader.background) {
                    ForEach(ReaderSettings.Background.allCases) { Text($0.label).tag($0) }
                }
                if reader.mode == .scroll {
                    Picker("页间距", selection: $reader.pageGap) {
                        Text("无").tag(0.0)
                        Text("小").tag(8.0)
                        Text("中").tag(16.0)
                        Text("大").tag(32.0)
                    }
                    percentSlider("左右留白", value: $reader.sidePadding, in: 0...0.35, step: 0.05)
                }
                Toggle("显示页码", isOn: $reader.showPageNumber)
                Toggle("保持屏幕常亮", isOn: $reader.keepAwake)
            }
            Section("色彩") {
                percentSlider("亮度", value: $reader.brightness, in: 0.3...1.3, step: 0.05)
                percentSlider("对比度", value: $reader.contrast, in: 0.6...1.6, step: 0.05)
                percentSlider("暖色", value: $reader.warm, in: 0...1, step: 0.1)
                Toggle("黑白显示", isOn: $reader.grayscale)
                Toggle("反色", isOn: $reader.invert)
            }
            Section("自动阅读") {
                Stepper("左右翻页：每 \(Int(reader.autoInterval)) 秒一页", value: $reader.autoInterval, in: 2...30)
                Stepper("上下滚动：每秒 \(Int(reader.autoSpeed)) 点", value: $reader.autoSpeed, in: 20...400, step: 20)
            }

            if supported {
                Section {
                    Toggle(isOn: Binding(get: { semantic }, set: { value in Task { await setEngine(value) } })) {
                        HStack {
                            Text("语义检索")
                            if savingEngine { ProgressView() }
                        }
                    }
                    if semantic {
                        LabeledContent("索引状态", value: indexLabel)
                        LabeledContent("已入库", value: "\(index.int("doc_count")) 本")
                        LabeledContent("梗概 / 速览覆盖", value: "\(index.int("vibe_covered")) / \(index.int("catalog_covered"))")
                        LabeledContent("标签词表", value: "\(index.int("tag_vocabulary")) 条")
                        LabeledContent("向量召回", value: vectorLabel)
                        LabeledContent("关键词索引", value: index.str("search_index") == "fts5_trigram_like" ? "FTS5 trigram" : "LIKE 扫描")
                        Button {
                            Task { await rebuild() }
                        } label: {
                            HStack {
                                Text("重建语义索引")
                                if rebuilding || rebuildRunning { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(rebuilding || rebuildRunning)
                    }
                } header: {
                    Text("检索方式")
                } footer: {
                    Text(semantic ? hint : "开启后本地库搜关键词改用语义索引排序；关闭时用默认的索引查询。")
                }
                Section {
                    NavigationLink {
                        VisionConfigPage(model: model)
                    } label: {
                        LabeledContent("识图补全（多模态模型）", value: vision.bool("configured") ? "已配置" : "未配置")
                    }
                    NavigationLink("批量补全与待确认草稿", value: NativeRoute.page(.tasks))
                } footer: {
                    Text("读封面和目录页，让模型写梗概、速览和标签，生成草稿；确认后才写回漫画。批量识图和草稿写回在任务中心。")
                }
            }
        }
        .onChange(of: reader) { _, value in
            guard loaded else { return }
            value.save()
        }
        .onReceive(NotificationCenter.default.publisher(for: .readerDefaultsChanged)) { _ in
            loaded = false
            reader = ReaderSettings.load()
            Task {
                try? await Task.sleep(for: .milliseconds(50))
                loaded = true
            }
        }
        .task {
            if let data = try? await model.api.object("/v1/config") {
                semantic = data.str("search_engine").lowercased() == "semantic"
            }
            await refreshStatus()
            if let drafts = try? await model.api.object("/v1/semantic-search/vision/drafts") {
                vision = drafts.obj("status")
            }
            try? await Task.sleep(for: .milliseconds(100))
            loaded = true
        }
    }

    private var indexLabel: String {
        if rebuildRunning { return "构建中…" }
        if !index.bool("indexed") { return "尚未建立" }
        if index.bool("stale") { return "已过期（下次搜索自动重建）" }
        return "已就绪 · " + String(index.str("built_at").replacingOccurrences(of: "T", with: " ").prefix(16))
    }

    private var vectorLabel: String {
        if !index.bool("embedder_available") { return "不可用" }
        if !index.bool("vector_enabled") { return "模型就绪（\(index.int("embed_dim")) 维）· 待重建" }
        return "已启用 · \(index.int("embed_dim")) 维"
    }

    private var hint: String {
        if !index.bool("embedder_available") {
            return "电脑上没装 fastembed，语义检索只有「标签 + 关键词」两路。要向量召回，装 comic_backend/requirements-semantic.txt 后重建索引。"
        }
        if !index.bool("vector_enabled") { return "向量模型可用，点一次「重建语义索引」就能启用向量召回。" }
        let total = index.int("doc_count")
        let covered = index.int("vibe_covered")
        if total > 0, covered < total {
            return "标签、关键词、向量三路按 RRF 融合。还有 \(total - covered) 本没有梗概，这几本的向量只从标题和标签里取信息。"
        }
        return "标签、关键词、向量三路结果按 RRF 融合排序；没建索引时自动回落到关键词匹配。"
    }

    private func percentSlider(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, step: Double) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(Int((value.wrappedValue * 100).rounded()))%").foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
        }
    }

    private func refreshStatus() async {
        do {
            status = try await model.api.object("/v1/semantic-search/status")
        } catch {
            // 手机核心等不支持语义检索的模式
            supported = false
        }
    }

    private func setEngine(_ value: Bool) async {
        savingEngine = true
        do {
            _ = try await model.api.call("/v1/config", method: "PUT", body: ["search_engine": value ? "semantic" : "catalog"])
            semantic = value
            model.toast.show(value ? "已切换到语义检索" : "已切回默认检索")
            await refreshStatus()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        savingEngine = false
    }

    private func rebuild() async {
        rebuilding = true
        do {
            _ = try await model.api.call("/v1/semantic-search/rebuild", method: "POST", body: ["build_embeddings": true])
            // 后台构建：轮询到结束（第一次带向量可能要下载模型）
            let deadline = Date().addingTimeInterval(600)
            var finished = false
            while Date() < deadline {
                try? await Task.sleep(for: .seconds(1.5))
                await refreshStatus()
                let state = status.obj("rebuild")
                if !state.bool("running") {
                    finished = true
                    model.toast.show(state.str("error").isEmpty ? "语义索引已重建" : "重建失败：" + state.str("error"))
                    break
                }
            }
            if !finished { model.toast.show("重建还在后台进行，稍后回来看状态") }
        } catch {
            model.toast.show(error.localizedDescription)
        }
        rebuilding = false
    }
}

// ---------- 识图补全配置

private struct VisionConfigPage: View {
    let model: NativeModel
    @State private var providers: [JSON] = []
    @State private var provider = ""
    @State private var baseURL = ""
    @State private var apiKey = ""
    @State private var modelName = ""
    @State private var maxGap = 8
    @State private var maxImages = 48
    @State private var contextEnabled = true
    @State private var context: JSON = [:]
    @State private var status: JSON = [:]
    @State private var liveModels: [String] = []
    @State private var modelHint = ""
    @State private var loadingModels = false
    @State private var saving = false

    private var selected: JSON? { providers.first { $0.str("id") == provider } }

    private var modelOptions: [String] {
        var list = liveModels.isEmpty ? (selected?.strings("models") ?? []) : liveModels
        let current = modelName.trimmingCharacters(in: .whitespaces)
        if !current.isEmpty, !list.contains(current) { list.insert(current, at: 0) }
        return list
    }

    var body: some View {
        Form {
            Section {
                Picker("服务商预设", selection: $provider) {
                    Text("自定义 / 手动填写").tag("")
                    ForEach(providers.indices, id: \.self) { index in
                        let item = providers[index]
                        Text(item.str("name") + (item.bool("vision") ? "" : "（不支持图片）")).tag(item.str("id"))
                    }
                }
                .onChange(of: provider) { _, value in apply(value) }
                if let selected, !selected.str("note").isEmpty {
                    Text(selected.str("note")).font(.footnote).foregroundStyle(.secondary)
                }
                if selected != nil {
                    LabeledContent("接口地址") { Text(baseURL).font(.footnote).textSelection(.enabled) }
                } else {
                    TextField("Base URL，例如 https://api.example.com/v1", text: $baseURL)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                }
                SecureField(status.bool("configured") ? "API Key（已保存，留空不改）" : "API Key", text: $apiKey)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                    .onSubmit { Task { await refreshModels() } }
            } header: {
                Text("服务商")
            } footer: {
                Text("读封面和目录页 → 模型写梗概、速览和标签 → 生成草稿；确认后才写回漫画。")
            }
            Section {
                if modelOptions.isEmpty {
                    TextField("例如 Qwen/Qwen2.5-VL-72B-Instruct", text: $modelName)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } else {
                    Picker("模型", selection: $modelName) {
                        ForEach(modelOptions, id: \.self) { Text($0).tag($0) }
                    }
                }
                Button {
                    Task { await refreshModels() }
                } label: {
                    HStack {
                        Text("从接口拉取模型列表")
                        if loadingModels { Spacer(); ProgressView() }
                    }
                }
                .disabled(loadingModels)
            } header: {
                Text("模型")
            } footer: {
                if !modelHint.isEmpty { Text(modelHint) }
            }
            Section {
                Stepper("采样间隔上限 \(maxGap) 页", value: $maxGap, in: 1...8)
                Stepper("单本最多 \(maxImages) 张图", value: $maxImages, in: 1...96)
                Toggle("识图前附带上下文文件", isOn: $contextEnabled)
                LabeledContent("上下文文件") {
                    Text(contextLabel).font(.footnote).foregroundStyle(.secondary)
                }
            } header: {
                Text("采样")
            } footer: {
                Text("文件内容会作为 system 消息先于图片发送；改文件即刻生效。画面里有明显未成年角色时，固定追加的硬性要求优先，不生成性化描述。")
            }
            Section {
                Button {
                    Task { await save() }
                } label: {
                    HStack {
                        Text("保存识图配置").fontWeight(.semibold)
                        if saving { Spacer(); ProgressView() }
                    }
                }
                .disabled(saving)
            }
        }
        .pageList()
        .navigationTitle("识图补全")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private var contextLabel: String {
        if context.str("path").isEmpty { return "未找到内置上下文文件" }
        if !context.bool("exists") { return "文件缺失：" + context.str("path") }
        return "\(context.int("chars")) 字 · " + context.str("path")
    }

    private func apply(_ id: String) {
        liveModels = []
        modelHint = ""
        guard let item = providers.first(where: { $0.str("id") == id }) else { return }
        baseURL = item.str("base_url")
        modelName = item.strings("models").first ?? ""
        if !apiKey.isEmpty || status.bool("configured") { Task { await refreshModels() } }
    }

    private func load() async {
        if let data = try? await model.api.object("/v1/semantic-search/vision/providers") {
            providers = data.list("providers")
            context = data.obj("context")
        }
        let config = (try? await model.api.object("/v1/config"))?.obj("vision_config") ?? [:]
        baseURL = config.str("base_url")
        modelName = config.str("model")
        maxGap = config.int("max_gap") > 0 ? config.int("max_gap") : 8
        maxImages = config.int("max_images") > 0 ? config.int("max_images") : 48
        contextEnabled = config["context_enabled"] == nil || config.bool("context_enabled")
        if let drafts = try? await model.api.object("/v1/semantic-search/vision/drafts") {
            status = drafts.obj("status")
            if !status.obj("context").isEmpty { context = status.obj("context") }
        }
        // 先不触发 apply，免得覆盖已保存的模型
        let matched = providers.first { $0.str("base_url") == baseURL }?.str("id") ?? ""
        if matched != provider {
            provider = matched
            try? await Task.sleep(for: .milliseconds(50))
            baseURL = config.str("base_url")
            modelName = config.str("model")
        }
    }

    private func refreshModels() async {
        guard !loadingModels else { return }
        loadingModels = true
        modelHint = ""
        do {
            let data = try await model.api.call("/v1/semantic-search/vision/models", method: "POST",
                                                body: ["base_url": baseURL, "api_key": apiKey], timeout: 60) as? JSON ?? [:]
            liveModels = data.strings("models")
            if data.bool("live") {
                modelHint = "已从接口拉取 \(liveModels.count) 个模型"
                if modelName.isEmpty, let first = liveModels.first { modelName = first }
            } else {
                modelHint = data.str("error").isEmpty ? "显示预设模型" : "拉取失败：\(data.str("error"))（显示预设模型）"
            }
        } catch {
            modelHint = error.localizedDescription
        }
        loadingModels = false
    }

    private func save() async {
        saving = true
        var payload: JSON = ["base_url": baseURL, "model": modelName, "max_gap": maxGap, "max_images": maxImages, "context_enabled": contextEnabled]
        let key = apiKey.trimmingCharacters(in: .whitespaces)
        if !key.isEmpty { payload["api_key"] = key }
        do {
            _ = try await model.api.call("/v1/config", method: "PUT", body: ["vision_config": payload])
            apiKey = ""
            model.toast.show("识图配置已保存")
            if let drafts = try? await model.api.object("/v1/semantic-search/vision/drafts") { status = drafts.obj("status") }
        } catch {
            model.toast.show(error.localizedDescription)
        }
        saving = false
    }
}

// ---------- 第三方平台

private struct PluginRow {
    let key: String
    let label: String
    let enabledField: String
    let fields: [JSON]
    let version: String
    var hasEnabled: Bool { fields.contains { $0.str("key") == enabledField } }
}

private struct ThirdPartyPage: View {
    let model: NativeModel
    @State private var rows: [PluginRow] = []
    @State private var adapters: JSON = [:]
    @State private var loading = true
    @State private var saving = ""

    var body: some View {
        List {
            Section {
                ForEach(rows, id: \.key) { row in
                    NavigationLink {
                        PluginConfigPage(model: model, row: row, config: adapters.obj(row.key)) { config in
                            adapters[row.key] = config
                        }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.label)
                                Text([row.key, row.version.isEmpty ? "" : "v" + row.version].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if saving == row.key { ProgressView() }
                            if row.hasEnabled {
                                Toggle("启用", isOn: Binding(get: { adapters.obj(row.key).bool(row.enabledField) },
                                                           set: { value in Task { await toggle(row, value) } }))
                                    .labelsHidden()
                            }
                        }
                    }
                }
            } footer: {
                Text("开关即时生效，点进去改账号、目录等配置。安装、更新、删除扩展在电脑上做。")
            }
        }
        .pageList()
        .overlay {
            if loading, rows.isEmpty { ProgressView() }
            else if rows.isEmpty { ContentUnavailableView("暂无可配置的第三方平台", systemImage: "puzzlepiece.extension") }
        }
        .navigationTitle("第三方平台")
        .refreshable { await load() }
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        guard let data = try? await model.api.object("/v1/comic/third-party/config") else { return }
        adapters = data.obj("adapters")
        let schema = data.obj("schema")
        var descriptors: [String: JSON] = [:]
        for item in data.list("configurable_plugins") + data.list("plugins") {
            let key = item.str("config_key")
            if !key.isEmpty, descriptors[key] == nil { descriptors[key] = item }
        }
        var versions: [String: String] = [:]
        for item in data.obj("extensions").list("installed") { versions[item.str("plugin_id")] = item.str("version") }
        var order = data.strings("config_order")
        if order.isEmpty { order = schema.keys.sorted() }
        for item in data.list("plugins") where !item.str("config_key").isEmpty && !order.contains(item.str("config_key")) {
            order.append(item.str("config_key"))
        }
        rows = order.map { key in
            let entry = schema.obj(key)
            let descriptor = descriptors[key] ?? [:]
            let label = [entry.str("label"), descriptor.str("name"), key].first { !$0.isEmpty } ?? key
            let version = versions[descriptor.str("plugin_id")] ?? descriptor.str("version")
            return PluginRow(key: key, label: label, enabledField: entry.str("enabled_field").isEmpty ? "enabled" : entry.str("enabled_field"),
                             fields: entry.list("fields"), version: version)
        }
    }

    private func toggle(_ row: PluginRow, _ value: Bool) async {
        saving = row.key
        var config = adapters.obj(row.key)
        config[row.enabledField] = value
        do {
            _ = try await model.api.call("/v1/comic/third-party/config", method: "POST", body: ["adapter": row.key, "config": config])
            adapters[row.key] = config
            model.toast.show(value ? "已启用 \(row.label)" : "已停用 \(row.label)")
        } catch {
            model.toast.show(error.localizedDescription)
        }
        saving = ""
    }
}

private struct PluginConfigPage: View {
    let model: NativeModel
    let row: PluginRow
    let config: JSON
    let saved: (JSON) -> Void
    @State private var texts: [String: String] = [:]
    @State private var flags: [String: Bool] = [:]
    @State private var saving = false

    private var editable: [JSON] { row.fields.filter { !(row.hasEnabled && $0.str("key") == row.enabledField) } }

    var body: some View {
        Form {
            if editable.isEmpty {
                Text("这个平台没有可以改的配置").foregroundStyle(.secondary)
            }
            Section {
                ForEach(editable.indices, id: \.self) { index in field(editable[index]) }
            }
            if !editable.isEmpty {
                Section {
                    Button {
                        Task { await save() }
                    } label: {
                        HStack {
                            Text("保存").fontWeight(.semibold)
                            if saving { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(saving)
                } footer: {
                    Text("密码类字段不会显示已保存的值，留空表示不修改。")
                }
            }
        }
        .pageList()
        .navigationTitle(row.label)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            for item in editable {
                let key = item.str("key")
                switch item.str("type") {
                case "boolean": flags[key] = config.bool(key)
                case "password": texts[key] = ""
                default:
                    let value = config[key]
                    texts[key] = (value as? String) ?? (value as? NSNumber).map { "\($0)" } ?? ""
                }
            }
        }
    }

    @ViewBuilder private func field(_ item: JSON) -> some View {
        let key = item.str("key")
        let label = item.str("label").isEmpty ? key : item.str("label")
        let text = Binding(get: { texts[key] ?? "" }, set: { texts[key] = $0 })
        switch item.str("type") {
        case "boolean":
            Toggle(label, isOn: Binding(get: { flags[key] ?? false }, set: { flags[key] = $0 }))
        case "password":
            LabeledContent(label) {
                SecureField(config.str(key).isEmpty && config[key] == nil ? item.str("placeholder") : "已保存，留空不改", text: text)
                    .multilineTextAlignment(.trailing)
            }
        case "textarea":
            VStack(alignment: .leading, spacing: 6) {
                Text(label)
                TextEditor(text: text).frame(minHeight: 90).autocorrectionDisabled().textInputAutocapitalization(.never)
            }
        default:
            LabeledContent(label) {
                TextField(item.str("placeholder"), text: text)
                    .multilineTextAlignment(.trailing)
                    .keyboardType(item.str("type") == "number" ? .decimalPad : .default)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            }
        }
    }

    private func save() async {
        var body = config
        for item in editable {
            let key = item.str("key")
            switch item.str("type") {
            case "boolean": body[key] = flags[key] ?? false
            case "password":
                let value = texts[key] ?? ""
                if value.isEmpty { body.removeValue(forKey: key) } else { body[key] = value }
            case "number":
                let value = (texts[key] ?? "").trimmingCharacters(in: .whitespaces)
                body[key] = Double(value).map { $0.rounded() == $0 ? NSNumber(value: Int($0)) : NSNumber(value: $0) } ?? value
            default: body[key] = texts[key] ?? ""
            }
        }
        if row.hasEnabled { body[row.enabledField] = config.bool(row.enabledField) }
        saving = true
        do {
            _ = try await model.api.call("/v1/comic/third-party/config", method: "POST", body: ["adapter": row.key, "config": body])
            var merged = config
            for (key, value) in body { merged[key] = value }
            saved(merged)
            model.toast.show("\(row.label) 配置已保存")
        } catch {
            model.toast.show(error.localizedDescription)
        }
        saving = false
    }
}

// ---------- 视频：播放器偏好（和网页播放器同一份，存在网页的本地存储里）

private struct PlayerOption: Hashable {
    let value: String
    let label: String
}

private struct PlayerSettings: View {
    let model: NativeModel

    private var prefs: [String: Any] { model.playerPrefs ?? [:] }

    var body: some View {
        Group {
            if model.playerPrefs == nil {
                Section { HStack { ProgressView(); Text("正在读取播放器设置…").foregroundStyle(.secondary) } }
            } else {
                Section {
                    select("播放模式", "playMode", [("next", "顺序播放"), ("loop", "单集循环"), ("pause", "播完暂停")])
                    number("播放速度", "rate", [0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4], suffix: "x")
                    number("快进 / 快退", "seekStep", [5, 10, 15, 30], suffix: " 秒")
                    number("长按倍速", "pressRate", [1.5, 2, 3, 4], suffix: "x")
                } header: {
                    Text("播放")
                } footer: {
                    Text("播放器设置只保存在这台手机上，和播放器里改的是同一份。")
                }
                Section("画面与操作") {
                    select("画面比例", "aspect", [("fit", "适应"), ("fill", "填充"), ("stretch", "拉伸"), ("16:9", "16:9"), ("4:3", "4:3"), ("21:9", "21:9"), ("1:1", "1:1")])
                    toggle("进度条预览图", "hoverPreview")
                    toggle("滑动手势", "gestures")
                    toggle("显示视频参数", "showInfo")
                }
                Section {
                    select("提前缓冲", "bufferAhead", [("auto", "自动"), ("30", "30 秒"), ("60", "1 分钟"), ("120", "2 分钟")])
                } header: {
                    Text("流量")
                } footer: {
                    Text("自动：Wi-Fi 下提前下 40 秒，移动数据 30 秒。越长越不容易卡，中途退出或跳转时浪费的流量也越多。从下一个视频开始生效。")
                }
                Section {
                    toggle("自动显示字幕", "subAuto")
                    select("首选语言", "subLang", [("zh", "中文"), ("ja", "日语"), ("en", "英语"), ("", "不限")])
                    toggle("显示特效", "subEffects")
                    range("字号", "subScale", 50...220, step: 5)
                    range("离底部距离", "subPos", 0...85, step: 1)
                    select("文字颜色", "subColor", [("#ffffff", "白"), ("#ffe14d", "黄"), ("#5ee6ff", "青"), ("#7dff8a", "绿"), ("#ffa6d5", "粉")])
                    select("描边", "subEdge", [("none", "无"), ("shadow", "阴影"), ("thin", "细描边"), ("thick", "粗描边")])
                    range("背景不透明度", "subBg", 0...100, step: 5)
                    select("字体", "subFont", [("default", "默认"), ("serif", "宋体"), ("kai", "楷体")])
                    toggle("粗体", "subBold")
                } header: {
                    Text("字幕")
                } footer: {
                    Text("「显示特效」会让 ASS 字幕按原来的字体、位置和动画显示；关掉就用上面的样式。某个视频手动关过字幕，就不再自动打开。")
                }
            }
        }
        .task { model.emit?("native.playerPrefs.get", [:]) }
    }

    private func set(_ key: String, _ value: Any) {
        model.playerPrefs?[key] = value
        model.emit?("native.playerPrefs.set", ["patch": [key: value]])
    }

    private func toggle(_ label: String, _ key: String) -> some View {
        Toggle(label, isOn: Binding(get: { (prefs[key] as? Bool) ?? false }, set: { set(key, $0) }))
    }

    private func select(_ label: String, _ key: String, _ options: [(String, String)]) -> some View {
        let current = prefs[key] as? String ?? ""
        var list = options.map { PlayerOption(value: $0.0, label: $0.1) }
        if !list.contains(where: { $0.value == current }) { list.append(PlayerOption(value: current, label: current.isEmpty ? "不限" : current)) }
        return Picker(label, selection: Binding(get: { current }, set: { set(key, $0) })) {
            ForEach(list, id: \.self) { Text($0.label).tag($0.value) }
        }
    }

    private func number(_ label: String, _ key: String, _ options: [Double], suffix: String) -> some View {
        let current = (prefs[key] as? NSNumber)?.doubleValue ?? options[0]
        return Picker(label, selection: Binding(get: { current }, set: { set(key, $0) })) {
            ForEach(options, id: \.self) { Text($0.formatted(.number.precision(.fractionLength(0...2))) + suffix).tag($0) }
        }
    }

    private func range(_ label: String, _ key: String, _ bounds: ClosedRange<Double>, step: Double) -> some View {
        let current = (prefs[key] as? NSNumber)?.doubleValue ?? bounds.lowerBound
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text("\(Int(current))%").foregroundStyle(.secondary).monospacedDigit()
            }
            Slider(value: Binding(get: { current }, set: { model.playerPrefs?[key] = $0 }), in: bounds, step: step, onEditingChanged: { editing in
                if !editing, let value = model.playerPrefs?[key] { model.emit?("native.playerPrefs.set", ["patch": [key: value]]) }
            })
        }
    }
}
