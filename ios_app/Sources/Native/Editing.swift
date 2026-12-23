import AVKit
import SwiftUI

// ---------- 改视频、导入、清理用到的接口

extension Catalog {
    func edit(_ id: String, _ fields: JSON) async throws {
        var body = fields
        body["video_id"] = id
        _ = try await api.call("/v1/video/edit", method: "PUT", body: body)
    }

    /// 按番号联网补全信息
    func refreshMetadata(_ id: String) async throws {
        _ = try await api.call("/v1/video/local-metadata/refresh", method: "POST", body: ["video_id": id], timeout: 300)
    }

    /// 预览图：auto 时只补缺的、不联网
    func generateThumbnails(_ id: String, auto: Bool) async throws {
        _ = try await api.call("/v1/video/local-thumbnails/generate", method: "POST", body: ["video_id": id, "auto": auto], timeout: 600)
    }

    /// 选预览图当封面：index 从 0 开始，-1 用网站的原封面
    func selectCover(_ id: String, index: Int) async throws {
        _ = try await api.call("/v1/video/local-thumbnails/cover", method: "PUT", body: ["video_id": id, "thumbnail_index": index])
    }

    func refreshPreviewVideo(_ id: String) async throws {
        _ = try await api.call("/v1/video/preview-video/refresh", method: "POST", body: ["video_id": id, "source": "local"], timeout: 120)
    }

    func removeEpisode(_ id: String, index: Int) async throws {
        _ = try await api.call("/v1/video/local-episodes/remove", method: "POST", body: ["video_id": id, "episode_index": index])
    }

    func mergeParts(target: String, sources: [String]) async throws {
        _ = try await api.call("/v1/video/local-episodes/merge", method: "POST", body: ["target_id": target, "source_ids": sources])
    }

    /// 后台批量任务：补全信息、更新预览图
    func batchTask(_ path: String, videos: [String]) async throws {
        _ = try await api.call(path, method: "POST", body: ["video_ids": videos], timeout: 120)
    }

    func importFolder(path: String, mode: String, grouping: String, kind: String) async throws -> JSON {
        try await api.call("/v1/video/local-import/from-path", method: "POST",
                           body: ["source_path": path, "import_mode": mode, "grouping_mode": grouping, "kind": kind],
                           timeout: 3600) as? JSON ?? [:]
    }

    func missing(refresh: Bool) async throws -> JSON {
        var query = [("content_type", content.rawValue)]
        if refresh { query.append(("refresh", "1")) }
        return try await api.call("/v1/local-library/missing", query, timeout: 300) as? JSON ?? [:]
    }

    func cleanupMissing(ids: [String]?) async throws -> JSON {
        var body: JSON = ["content_type": content.rawValue]
        if let ids { body["ids"] = ids } else { body["all"] = true }
        return try await api.call("/v1/local-library/missing/cleanup", method: "POST", body: body, timeout: 300) as? JSON ?? [:]
    }

    func listDirectory(_ path: String) async throws -> JSON {
        try await api.object("/v1/config/list-directory", [("path", path)])
    }
}

// ---------- 编辑信息

struct EditInfoSheet: View {
    let model: NativeModel
    let id: String
    @State private var title = ""
    @State private var code = ""
    @State private var date = ""
    @State private var series = ""
    @State private var maker = ""
    @State private var actors = ""
    @State private var desc = ""
    @State private var autoBadges = true
    @State private var badges: [String] = []
    @State private var general = false
    @State private var loaded = false
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    static let badgeOptions = ["LTX去码", "普通去码", "无码"]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("标题", text: $title, axis: .vertical)
                    if !general {
                        TextField("番号", text: $code)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                    }
                    TextField(general ? "日期" : "发行日期（2024-01-31）", text: $date)
                        .keyboardType(.numbersAndPunctuation)
                }
                if !general {
                    Section {
                        TextField("演员，多个用逗号隔开", text: $actors, axis: .vertical)
                        TextField("片商", text: $maker)
                        TextField("系列", text: $series)
                    }
                }
                Section("简介") {
                    TextField("简介", text: $desc, axis: .vertical).lineLimit(3...10)
                }
                Section {
                    Toggle("按文件名自动识别", isOn: $autoBadges)
                    if !autoBadges {
                        ForEach(Self.badgeOptions, id: \.self) { badge in
                            Button {
                                if badges.contains(badge) { badges.removeAll { $0 == badge } } else { badges.append(badge) }
                            } label: {
                                HStack {
                                    Text(badge).foregroundStyle(Color.primary)
                                    Spacer()
                                    if badges.contains(badge) { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                                }
                            }
                        }
                    }
                } header: {
                    Text("版本标签")
                } footer: {
                    if !autoBadges, badges.isEmpty { Text("一个都不选就不显示版本标签。") }
                }
            }
            .disabled(!loaded || busy)
            .overlay { if !loaded { ProgressView() } }
            .navigationTitle("编辑信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save() } }.disabled(!loaded || busy)
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let d = try? await model.api.object("/v1/video/detail", [("video_id", id)]) else {
            model.toast.show("取不到视频信息")
            dismiss()
            return
        }
        title = d.str("title")
        code = d.str("code")
        date = d.str("date")
        series = d.str("series")
        maker = d.str("creator")
        actors = d.strings("actors").joined(separator: ", ")
        desc = d.str("desc")
        general = d.str("video_kind") == "general"
        autoBadges = !d.bool("name_badges_manual")
        badges = d["version_badges"] is [Any] ? d.strings("version_badges") : d.strings("name_badges")
        loaded = true
    }

    private func save() async {
        busy = true
        let names = actors.replacingOccurrences(of: "，", with: ",").split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let trim = { (text: String) in text.trimmingCharacters(in: .whitespacesAndNewlines) }
        let fields: JSON = [
            "title": trim(title), "code": trim(code), "date": trim(date), "series": trim(series),
            "actors": names, "creator": trim(maker), "desc": trim(desc),
            "version_badges": autoBadges ? "auto" as Any : badges as Any
        ]
        do {
            try await model.catalog.edit(id, fields)
            model.revision += 1
            model.library.refresh()
            model.toast.show("已保存")
            dismiss()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

// ---------- 选封面

private struct CoverOption: Identifiable {
    let index: Int
    let url: URL
    var id: Int { index }
}

struct CoverPickerSheet: View {
    let model: NativeModel
    let id: String
    @State private var options: [CoverOption] = []
    @State private var current = -2
    @State private var selected = -2
    @State private var loaded = false
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if loaded, options.isEmpty {
                    ContentUnavailableView("还没有预览图", systemImage: "photo.on.rectangle",
                                           description: Text("先在详情页获取预览图，再从里面选封面。"))
                        .padding(.top, 60)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                    ForEach(options) { option in
                        Button { selected = option.index } label: {
                            RemoteImage(option.url, size: 600)
                                .aspectRatio(16 / 9, contentMode: .fit)
                                .clipShape(.rect(cornerRadius: 10, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(selected == option.index ? Color.accentColor : .clear, lineWidth: 3)
                                }
                                .overlay(alignment: .bottomLeading) {
                                    let text = option.index == -1 ? (current == -1 ? "网站封面 · 当前" : "网站封面")
                                        : (current == option.index ? "当前封面" : "")
                                    if !text.isEmpty {
                                        Text(text)
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(.black.opacity(0.6), in: .capsule)
                                            .padding(6)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .overlay { if !loaded { ProgressView() } }
            .navigationTitle("选择封面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("设为封面") { Task { await save() } }.disabled(busy || selected == current || selected < -1)
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        guard let d = try? await model.api.object("/v1/video/detail", [("video_id", id)]) else { return }
        let api = model.api
        var list: [CoverOption] = []
        if let site = api.url(d.str("cover_path")), !d.str("cover_path").isEmpty { list.append(CoverOption(index: -1, url: site)) }
        let local = d.strings("thumbnail_images_local").filter { !$0.isEmpty }
        for (index, path) in local.enumerated() {
            if let url = api.url(path) { list.append(CoverOption(index: index, url: url)) }
        }
        options = list
        let raw = d.int("local_cover_thumbnail_index")
        if !d.str("cover_path_local").isEmpty, raw >= 0, raw < local.count {
            current = raw
        } else {
            current = d.str("cover_path").isEmpty ? -2 : -1
        }
        selected = current
        loaded = true
    }

    private func save() async {
        busy = true
        do {
            try await model.catalog.selectCover(id, index: selected)
            model.revision += 1
            model.library.refresh()
            model.toast.show("封面已更新")
            dismiss()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

// ---------- 封面显示区域：卡片（7:10 竖版）上显示原图的哪一块

struct CoverCropSheet: View {
    let model: NativeModel
    let id: String
    @State private var image: UIImage?
    /// 框，原图上的比例（0～1）
    @State private var frame = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
    @State private var start: CGRect?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    /// 卡片的宽 / 高
    private let aspect: CGFloat = 7 / 10

    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                if let image {
                    editor(image)
                    HStack(alignment: .top, spacing: 16) {
                        preview(image)
                        Text("拖动框选择要显示的部分，双指缩放框的大小。")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 20)
                } else {
                    ProgressView().frame(maxHeight: .infinity)
                }
                Spacer(minLength: 0)
            }
            .padding(.top, 12)
            .navigationTitle("调整封面显示区域")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { Task { await save(crop: true) } }.disabled(busy || image == nil)
                }
                ToolbarItem(placement: .bottomBar) {
                    Button("恢复默认") { Task { await save(crop: false) } }.disabled(busy)
                }
            }
        }
        .task { await load() }
    }

    private func editor(_ image: UIImage) -> some View {
        let ratio = image.size.width / max(1, image.size.height)
        return GeometryReader { geo in
            let size = fitted(ratio, in: geo.size)
            ZStack(alignment: .topLeading) {
                Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                Rectangle()
                    .fill(.black.opacity(0.5))
                    .frame(width: size.width, height: size.height)
                    .mask {
                        Rectangle()
                            .overlay {
                                Rectangle()
                                    .frame(width: frame.width * size.width, height: frame.height * size.height)
                                    .position(x: frame.midX * size.width, y: frame.midY * size.height)
                                    .blendMode(.destinationOut)
                            }
                            .compositingGroup()
                    }
                Rectangle()
                    .strokeBorder(.white, lineWidth: 2)
                    .frame(width: frame.width * size.width, height: frame.height * size.height)
                    .position(x: frame.midX * size.width, y: frame.midY * size.height)
            }
            .frame(width: size.width, height: size.height)
            .contentShape(.rect)
            .gesture(
                DragGesture()
                    .onChanged { value in
                        let base = start ?? frame
                        start = base
                        var next = base
                        next.origin.x += value.translation.width / size.width
                        next.origin.y += value.translation.height / size.height
                        frame = clamp(next)
                    }
                    .onEnded { _ in start = nil }
                    .simultaneously(with: MagnifyGesture()
                        .onChanged { value in
                            let base = start ?? frame
                            start = base
                            var width = base.width * (1 / value.magnification)
                            width = min(max(width, 0.08), 1)
                            var next = CGRect(x: 0, y: 0, width: width, height: width * ratio / aspect)
                            if next.height > 1 { next.size = CGSize(width: aspect / ratio, height: 1) }
                            next.origin = CGPoint(x: base.midX - next.width / 2, y: base.midY - next.height / 2)
                            frame = clamp(next)
                        }
                        .onEnded { _ in start = nil })
            )
            .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
        .frame(height: 300)
        .padding(.horizontal, 20)
    }

    private func preview(_ image: UIImage) -> some View {
        CoverImage(image: image, mode: .fill, focus: .crop(frame))
            .frame(width: 98, height: 140)
            .clipShape(.rect(cornerRadius: 10, style: .continuous))
    }

    private func fitted(_ ratio: CGFloat, in size: CGSize) -> CGSize {
        size.width / size.height > ratio
            ? CGSize(width: size.height * ratio, height: size.height)
            : CGSize(width: size.width, height: size.width / ratio)
    }

    private func clamp(_ rect: CGRect) -> CGRect {
        var next = rect
        next.size.width = min(next.width, 1)
        next.size.height = min(next.height, 1)
        next.origin.x = min(max(0, next.minX), 1 - next.width)
        next.origin.y = min(max(0, next.minY), 1 - next.height)
        return next
    }

    private func load() async {
        guard let d = try? await model.api.object("/v1/video/detail", [("video_id", id)]),
              let url = model.api.url(d.str("cover_url")) else { return }
        let loaded = await ImageStore.shared.image(url, size: 1600)
        guard let loaded else { return }
        let ratio = loaded.size.width / max(1, loaded.size.height)
        let crop = d.obj("display").obj("cover_crop")
        if crop.num("w") > 0, crop.num("h") > 0 {
            frame = clamp(CGRect(x: crop.num("x"), y: crop.num("y"), width: crop.num("w"), height: crop.num("h")))
        } else {
            // 默认和卡片一样：横版封面显示右边
            let height: CGFloat = min(1, ratio / aspect)
            let width = height * aspect / ratio
            frame = CGRect(x: 1 - width, y: (1 - height) / 2, width: width, height: height)
        }
        image = loaded
    }

    private func save(crop: Bool) async {
        busy = true
        let value: Any = crop
            ? ["x": frame.minX, "y": frame.minY, "w": frame.width, "h": frame.height] as JSON
            : NSNull()
        do {
            try await model.catalog.edit(id, ["cover_crop": value])
            model.library.refresh()
            model.revision += 1
            model.toast.show(crop ? "封面显示区域已保存" : "已恢复默认显示")
            dismiss()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

// ---------- 分P

struct PartsSheet: View {
    let model: NativeModel
    let id: String
    @State private var parts: [EpisodeItem] = []
    @State private var removing: EpisodeItem?
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(parts) { part in
                        HStack {
                            Text("P\(part.index)").monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .leading)
                            Text(part.name).lineLimit(2)
                        }
                        .swipeActions {
                            Button("移除", role: .destructive) { removing = part }
                        }
                    }
                } footer: {
                    Text("左滑移除合并错的分P。只改库里的记录，文件不会删除；移除的分P会变回单独的视频。")
                }
            }
            .disabled(busy)
            .navigationTitle("整理分P")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
            .confirmationDialog("移除这个分P？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                                titleVisibility: .visible, presenting: removing) { part in
                Button("移除 P\(part.index)", role: .destructive) { Task { await remove(part) } }
            } message: { part in
                Text(part.name)
            }
        }
        .presentationDetents([.medium, .large])
        .task { await load() }
    }

    private func load() async {
        guard let d = try? await model.api.object("/v1/video/detail", [("video_id", id)]) else { return }
        parts = d.obj("playback").obj("primary").list("episodes").map { EpisodeItem(index: $0.int("index"), name: $0.str("name")) }
    }

    private func remove(_ part: EpisodeItem) async {
        busy = true
        do {
            try await model.catalog.removeEpisode(id, index: part.index)
            model.revision += 1
            model.library.refresh()
            await load()
            model.toast.show("已移除")
            if parts.count < 2 { dismiss() }
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

/// 多选的视频合并成一个的分P，可以拖动排顺序，第一个是主视频
struct MergeSheet: View {
    let model: NativeModel
    @State private var order: [VideoCard]
    @State private var busy = false
    @Environment(\.dismiss) private var dismiss

    init(model: NativeModel, ids: [String]) {
        self.model = model
        let chosen = Set(ids)
        _order = State(initialValue: model.library.list.items.filter { chosen.contains($0.id) })
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(Array(order.enumerated()), id: \.element.id) { index, card in
                        HStack(spacing: 12) {
                            Text("P\(index + 1)").monospacedDigit().foregroundStyle(.secondary).frame(width: 34, alignment: .leading)
                            Text(card.title).lineLimit(2)
                            Spacer()
                            if index == 0 { Text("主视频").font(.caption).foregroundStyle(Color.accentColor) }
                        }
                    }
                    .onMove { order.move(fromOffsets: $0, toOffset: $1) }
                } footer: {
                    Text("拖动排顺序。后面的视频会追加为第一个视频的分P，标签、清单一并带上；文件不会移动或删除。")
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("合并为分P")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("合并") { Task { await merge() } }.disabled(busy || order.count < 2)
                }
            }
        }
    }

    private func merge() async {
        guard let first = order.first else { return }
        busy = true
        do {
            try await model.catalog.mergeParts(target: first.id, sources: order.dropFirst().map(\.id))
            model.library.selecting = false
            model.library.refresh()
            model.toast.show("合并完成")
            dismiss()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

// ---------- 导入

struct ImportSheet: View {
    let model: NativeModel
    @State private var path = ""
    @State private var reference = true
    @State private var kind = ""
    @State private var grouping = "smart"
    @State private var busy = false
    @State private var confirmMove = false
    @State private var result: JSON?
    @Environment(\.dismiss) private var dismiss

    private let groupings = [
        ("smart", "智能识别分P", "同一目录里「P1 / P2」「第1集」「上 / 下」这类文件合并成一个视频的多个分P，其余各自独立。"),
        ("per_file", "每个视频单独导入", "每个视频一条；识别到相同番号时并入已有视频作为新分集。"),
        ("leaf_dir", "叶子目录合并为多集", "同一个最底层文件夹里的视频，按番号拆组，其余合并为一个多集视频。")
    ]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink {
                        DirectoryBrowser(model: model, path: $path)
                    } label: {
                        LabeledContent("文件夹", value: path.isEmpty ? "选择电脑上的文件夹" : path)
                    }
                    TextField("或直接输入路径，例如 D:\\Videos", text: $path)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                } footer: {
                    Text("会扫描文件夹里（含子文件夹）的常见视频文件。")
                }
                Section {
                    Picker("类型", selection: $kind) {
                        Text("影片").tag("")
                        Text("普通视频").tag("general")
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text(kind == "general" ? "普通视频：不联网，标题用文件名，每个文件一条，按文件夹浏览。" : "影片：按文件名里的番号联网补全标题、封面、演员。")
                }
                if kind != "general" {
                    Section {
                        Picker("导入粒度", selection: $grouping) {
                            ForEach(groupings.indices, id: \.self) { Text(groupings[$0].1).tag(groupings[$0].0) }
                        }
                    } footer: {
                        Text(groupings.first { $0.0 == grouping }?.2 ?? "")
                    }
                }
                Section {
                    Toggle("引用导入（不动原文件）", isOn: $reference)
                } footer: {
                    Text(reference ? "直接引用原来的位置，文件不移动。" : "托管导入：把文件移进库目录。路径填错会让原文件夹里的文件被移走。")
                }
                if let result {
                    Section("结果") {
                        LabeledContent("导入", value: "\(result.int("imported_count"))")
                        LabeledContent("跳过", value: "\(result.int("skipped_count"))")
                        LabeledContent("失败", value: "\(result.int("failed_count"))")
                        ForEach(Array(result.list("failed_items").prefix(10).enumerated()), id: \.offset) { _, item in
                            Text(item.str("path").isEmpty ? item.str("name") : item.str("path"))
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
            .disabled(busy)
            .navigationTitle("导入视频")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(result == nil ? "取消" : "完成") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView()
                    } else {
                        Button("导入") {
                            if reference { Task { await run() } } else { confirmMove = true }
                        }
                        .disabled(path.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
            .confirmationDialog("托管导入会把文件移进库目录，确定吗？", isPresented: $confirmMove, titleVisibility: .visible) {
                Button("继续导入") { Task { await run() } }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    private func run() async {
        busy = true
        result = nil
        do {
            let data = try await model.catalog.importFolder(
                path: path.trimmingCharacters(in: .whitespaces), mode: reference ? "softlink_ref" : "hardlink_move",
                grouping: kind == "general" ? "per_file" : grouping, kind: kind)
            result = data
            model.library.refresh()
            let queued = data.int("auto_processing_queued")
            model.toast.show(queued > 0 ? "导入完成，\(queued) 个视频正在后台处理" : "导入完成")
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

/// 浏览电脑上的文件夹
struct DirectoryBrowser: View {
    let model: NativeModel
    @Binding var path: String
    @State private var current = ""
    @State private var entries: [JSON] = []
    @State private var loading = false
    @State private var error = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if !error.isEmpty {
                Text(error).foregroundStyle(.red)
            }
            if !current.isEmpty {
                Button("上一级", systemImage: "arrow.up") { Task { await open(parent(current)) } }
            }
            ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                Button {
                    Task { await open(entry.str("path")) }
                } label: {
                    Label(entry.str("name"), systemImage: entry.str("type") == "drive" ? "internaldrive" : "folder")
                        .foregroundStyle(Color.primary)
                }
            }
        }
        .overlay { if loading { ProgressView() } }
        .navigationTitle(current.isEmpty ? "选择文件夹" : current)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("选这个") {
                    path = current
                    dismiss()
                }
                .disabled(current.isEmpty)
            }
        }
        .task { await open(path) }
    }

    private func open(_ target: String) async {
        loading = true
        do {
            let data = try await model.catalog.listDirectory(target)
            current = data.str("current_path")
            entries = data.list("entries").filter { $0.bool("is_dir") }
            error = ""
        } catch {
            if !target.isEmpty {
                await open("")
                return
            }
            self.error = error.localizedDescription
        }
        loading = false
    }

    private func parent(_ value: String) -> String {
        var text = value
        while text.hasSuffix("\\") || text.hasSuffix("/") { text.removeLast() }
        guard let cut = text.lastIndex(where: { $0 == "\\" || $0 == "/" }) else { return "" }
        let head = String(text[..<cut])
        // "D:" 回到 "D:\"
        return head.hasSuffix(":") ? head + "\\" : head
    }
}

// ---------- 本地文件失效的视频、漫画

/// 自动检查失效的本地文件，发现新的就弹出清理页。
/// 打开 App、回到前台（最多 2 分钟一次）、每 10 分钟查一次；弹过的同一批不再弹。磁盘没连上的不算。
@MainActor
final class MissingWatch {
    private var pending: [ContentKind: [String]] = [:]
    private var lastCheck = Date.distantPast

    /// App 在前台时一直运行，退到后台由外面取消
    func run(_ model: NativeModel) async {
        var gap: TimeInterval = 120
        while true {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            if Date.now.timeIntervalSince(lastCheck) >= gap {
                lastCheck = .now
                await check(model)
                guard !Task.isCancelled else { return }
            }
            gap = 600
            show(model)
        }
    }

    private func check(_ model: NativeModel) async {
        for content in [ContentKind.comic, .video] {
            // 没连上：下次再查
            guard let data = try? await model.catalogFor(content).missing(refresh: false) else { continue }
            if content == .video { model.library.missingCount = data.int("count") }
            // 视频又丢了几个分P，也算新的失效
            let marks = data.list("items").filter { !$0.bool("offline") }
                .map { "\($0.str("id")):\(($0["missing_episodes"] as? [Any])?.count ?? 0)" }
            let seen = Set(UserDefaults.standard.stringArray(forKey: key(content)) ?? [])
            pending[content] = marks.allSatisfy(seen.contains) ? nil : marks
        }
    }

    /// 停在原生首页第一层、没在看漫画、放视频、也没有别的面板时才弹
    private func show(_ model: NativeModel) {
        guard model.atRoot, model.overlayRoot == nil, model.reader == nil, !model.playerOpen(),
              model.sheet == nil, model.gallery == nil, model.pendingTrash.isEmpty else { return }
        let order: [ContentKind] = model.mode == "video" ? [.video, .comic] : [.comic, .video]
        guard let content = order.first(where: { pending[$0] != nil }), let marks = pending[content] else { return }
        pending[content] = nil
        UserDefaults.standard.set(marks, forKey: key(content))
        model.sheet = .missing(content, auto: true)
    }

    private func key(_ content: ContentKind) -> String { "native.missingSeen." + content.rawValue }
}

private struct MissingWatcher: ViewModifier {
    let model: NativeModel
    @Environment(\.scenePhase) private var phase

    func body(content: Content) -> some View {
        content.task(id: phase) {
            if phase == .active { await model.missingWatch.run(model) }
        }
    }
}

extension View {
    func watchMissingFiles(_ model: NativeModel) -> some View { modifier(MissingWatcher(model: model)) }
}

struct MissingSheet: View {
    let model: NativeModel
    var content = ContentKind.video
    /// 自动弹出来的
    var auto = false
    @State private var items: [JSON] = []
    @State private var chosen: Set<String> = []
    @State private var loading = false
    @State private var busy = false
    @State private var confirming: [String]??
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if !loading, items.isEmpty {
                    ContentUnavailableView("没有失效的\(content.noun)", systemImage: "checkmark.circle")
                }
                Section {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                        let id = item.str("id")
                        Button {
                            if chosen.contains(id) { chosen.remove(id) } else { chosen.insert(id) }
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                Image(systemName: chosen.contains(id) ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(chosen.contains(id) ? Color.accentColor : Color.secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(item.str("title")).foregroundStyle(Color.primary)
                                    Text(item.str("reason")).font(.caption).foregroundStyle(item.bool("offline") ? Color.secondary : Color.red)
                                    Text(item.str("location")).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                }
                            }
                        }
                    }
                } footer: {
                    if !items.isEmpty {
                        Text("清理只删除库里的记录。文件只是换了位置的话，可以重新导入新位置。"
                            + (items.contains { $0.bool("offline") } ? "磁盘没连上的先接好再检查，全部清理会跳过它们。" : "")
                            + (auto ? "关掉后不再提醒，直到又有新的失效文件。" : ""))
                    }
                }
            }
            .refreshable { await load(refresh: true) }
            .overlay { if loading { ProgressView() } }
            .disabled(busy)
            .navigationTitle("失效的\(content.noun)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Menu("清理") {
                        Button("清理选中的 \(chosen.count) 个") { confirming = .some(Array(chosen)) }.disabled(chosen.isEmpty)
                        Button("全部清理", role: .destructive) { confirming = .some(nil) }
                            .disabled(items.allSatisfy { $0.bool("offline") })
                    }
                    .disabled(items.isEmpty || busy)
                }
            }
            .confirmationDialog("从库里删掉这些记录？", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                                titleVisibility: .visible) {
                Button("清理", role: .destructive) {
                    let ids = confirming ?? nil
                    Task { await cleanup(ids) }
                }
            }
        }
        .task { await load(refresh: false) }
    }

    private func load(refresh: Bool) async {
        loading = true
        if let data = try? await model.catalogFor(content).missing(refresh: refresh) {
            items = data.list("items")
            if content == .video { model.library.missingCount = data.int("count") }
        }
        chosen = chosen.filter { id in items.contains { $0.str("id") == id } }
        loading = false
    }

    private func cleanup(_ ids: [String]?) async {
        busy = true
        do {
            let result = try await model.catalogFor(content).cleanupMissing(ids: ids)
            var parts: [String] = []
            if result.int("removed_count") > 0 { parts.append("移除 \(result.int("removed_count")) 个") }
            if result.int("pruned_count") > 0 { parts.append("\(result.int("pruned_count")) 个视频去掉了失效分P") }
            model.toast.show(parts.isEmpty ? "没有需要清理的" : parts.joined(separator: "，"))
            if content == .video { model.library.refresh() } else { model.comics.refresh() }
            chosen = []
            await load(refresh: true)
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = false
    }
}

// ---------- 预览视频：先下载到手机再放（电脑的证书是自签名的，系统播放器连不上）

struct PreviewVideoView: View {
    let api: Api
    let url: URL
    @State private var player: AVPlayer?
    @State private var loading = false
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black
            if let player {
                VideoPlayer(player: player)
            } else if loading {
                ProgressView().tint(.white)
            } else {
                Button { Task { await load() } } label: {
                    VStack(spacing: 8) {
                        Image(systemName: failed ? "arrow.clockwise" : "play.rectangle.fill").font(.system(size: 30))
                        Text(failed ? "加载失败，点一下重试" : "播放预览视频").font(.subheadline)
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .aspectRatio(16 / 9, contentMode: .fit)
        .clipShape(.rect(cornerRadius: 14, style: .continuous))
        .onDisappear { player?.pause() }
    }

    private func load() async {
        loading = true
        failed = false
        if let data = await api.data(url) {
            let ext = url.pathExtension.isEmpty ? "mp4" : url.pathExtension
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("preview-\(abs(url.absoluteString.hashValue)).\(ext)")
            do {
                try data.write(to: file, options: .atomic)
                let next = AVPlayer(url: file)
                player = next
                next.play()
            } catch {
                failed = true
            }
        } else {
            failed = true
        }
        loading = false
    }
}
