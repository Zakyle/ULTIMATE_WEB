import SwiftUI

/// 替换文件：在电脑的文件夹里选一个新文件（漫画也可以选文件夹），评分、标签、清单、进度都不动，只换来源。
struct ReplaceSheet: View {
    let model: NativeModel
    let id: String
    let content: ContentKind
    @State private var parts: [JSON] = []
    /// 0：全部分P
    @State private var episode = 0
    @State private var folder = ""
    /// nil：已经在盘符列表，没有上一级
    @State private var parent: String?
    @State private var dirs: [JSON] = []
    @State private var files: [JSON] = []
    @State private var truncated = false
    @State private var typed = ""
    @State private var picked = ""
    @State private var loading = false
    @State private var busy = false
    @State private var error = ""
    @State private var duplicates: [JSON] = []
    @State private var askingPassword = false
    @State private var passwordNote = ""
    @State private var password = ""
    @Environment(\.dismiss) private var dismiss

    private var canPickFolder: Bool { !folder.isEmpty && (content == .comic || !files.isEmpty) }

    var body: some View {
        NavigationStack {
            List {
                current
                Section {
                    TextField("粘贴电脑上的路径", text: $typed)
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .submitLabel(.go)
                        .onSubmit { Task { await openTyped() } }
                    if let parent {
                        Button("上一级", systemImage: "arrow.up") { Task { await open(parent) } }
                    }
                    if canPickFolder {
                        row("用当前这个文件夹", note: content == .comic ? "里面的图片和压缩包都算这一本" : "\(files.count) 个视频，按文件名排成分P",
                            icon: "checkmark.rectangle.stack", path: folder)
                    }
                }
                Section {
                    ForEach(Array(dirs.enumerated()), id: \.offset) { _, dir in
                        Button { Task { await open(dir.str("path")) } } label: {
                            Label(dir.str("name"), systemImage: "folder").foregroundStyle(Color.primary)
                        }
                    }
                    ForEach(Array(files.enumerated()), id: \.offset) { _, file in
                        row(file.str("name"), note: Format.size(file.num("size")) + " · " + file.str("modified"),
                            icon: content == .comic ? "doc.zipper" : "film", path: file.str("path"))
                    }
                } footer: {
                    if !error.isEmpty {
                        Text(error).foregroundStyle(.red)
                    } else if truncated {
                        Text("东西太多，只列出了前面的；可以直接粘贴完整路径。")
                    } else if !loading, dirs.isEmpty, files.isEmpty {
                        Text(content == .comic ? "这里没有子文件夹和压缩包" : "这里没有视频文件")
                    }
                }
            }
            .disabled(busy)
            .overlay { if loading { ProgressView() } }
            .navigationTitle("替换文件")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(busy) }
                ToolbarItem(placement: .confirmationAction) {
                    if busy {
                        ProgressView()
                    } else {
                        Button("替换") { Task { await submit() } }.disabled(picked.isEmpty)
                    }
                }
            }
            .confirmationDialog("这个文件已经在库里了", isPresented: Binding(get: { !duplicates.isEmpty }, set: { if !$0 { duplicates = [] } }),
                                titleVisibility: .visible) {
                Button("继续替换") { Task { await submit(confirm: true) } }
            } message: {
                Text("继续的话归到当前这一条：\n" + duplicates.map {
                    "「\($0.str("title"))」" + ($0.int("keeps_parts") > 0 ? "去掉这个分P" : "从库里去掉（文件不动）")
                }.joined(separator: "\n"))
            }
            .alert("压缩包密码", isPresented: $askingPassword) {
                SecureField("密码", text: $password)
                Button("确定") { Task { await submit() } }
                Button("取消", role: .cancel) { password = "" }
            } message: {
                Text(passwordNote)
            }
        }
        .interactiveDismissDisabled(busy)
        .task { await start() }
    }

    private var current: some View {
        Section {
            if parts.count > 1 {
                Picker("替换", selection: $episode) {
                    Text("全部 \(parts.count) 个分P").tag(0)
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, part in
                        Text("只换 P\(part.int("index")) \(part.str("name"))").tag(part.int("index"))
                    }
                }
                .pickerStyle(.navigationLink)
            } else if let part = parts.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text(part.bool("exists") ? "现在的文件" : "现在的文件（已经不在了）").font(.caption).foregroundStyle(.secondary)
                    Text(part.str("path")).font(.callout)
                }
            }
        } footer: {
            Text("记录不变（评分、标签、清单、进度都留着），只换成新的文件。原来的文件不会删除，也不会再被同步进来。")
        }
    }

    private func row(_ title: String, note: String, icon: String, path: String) -> some View {
        Button { picked = path } label: {
            HStack {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).foregroundStyle(Color.primary)
                        Text(note).font(.caption).foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: icon)
                }
                Spacer()
                if picked == path { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
            }
        }
        .accessibilityAddTraits(picked == path ? .isSelected : [])
    }

    private func start() async {
        do {
            let data = try await model.api.object("/v1/local-library/source", [("content_type", content.rawValue), ("id", id)])
            parts = data.list("parts")
            await open(data.str("start_dir"))
        } catch {
            self.error = error.localizedDescription
        }
    }

    @discardableResult
    private func open(_ path: String) async -> Bool {
        loading = true
        defer { loading = false }
        do {
            let data = try await model.api.object("/v1/local-library/browse", [("content_type", content.rawValue), ("path", path)])
            folder = data.str("path")
            typed = folder
            parent = data["parent"] as? String
            dirs = data.list("dirs")
            files = data.list("files")
            truncated = data.bool("truncated")
            picked = ""
            error = ""
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }

    /// 粘贴的可能是文件夹，也可能直接是文件
    private func openTyped() async {
        let path = typed.trimmingCharacters(in: CharacterSet(charactersIn: "\"' \n"))
        if let cut = path.lastIndex(where: { $0 == "\\" || $0 == "/" }), path[cut...].contains(".") {
            let head = String(path[..<cut])
            let name = path[path.index(after: cut)...].lowercased()
            if await open(head.hasSuffix(":") ? head + "\\" : head),
               let file = files.first(where: { $0.str("name").lowercased() == name }) {
                picked = file.str("path")
                return
            }
        }
        await open(path)
    }

    private func submit(confirm: Bool = false) async {
        guard !picked.isEmpty, !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let body: JSON = [
                "content_type": content.rawValue, "id": id, "path": picked, "episode_index": episode,
                "password": password, "confirm": confirm
            ]
            let data = try await model.api.call("/v1/local-library/source/replace", method: "POST", body: body, timeout: 600) as? JSON ?? [:]
            if data["password_required"] is JSON {
                passwordNote = data.obj("password_required").str("message")
                password = ""
                askingPassword = true
                return
            }
            if !data.bool("replaced") {
                duplicates = data.list("duplicates")
                return
            }
            // 正在放的是旧文件
            if content == .video, model.player.videoId == id { model.player.close() }
            model.revision += 1
            if content == .video { model.library.refresh() } else { model.comics.refresh() }
            model.toast.show(content == .comic ? "已替换，共 \(data.int("pages")) 页" : "已替换")
            dismiss()
        } catch {
            model.toast.show(error.localizedDescription)
        }
    }
}