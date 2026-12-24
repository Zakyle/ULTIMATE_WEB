import SwiftUI

// ---------- 备份与恢复

private struct BackupItem: Identifiable {
    let id: String
    let date: Date
    let kind: String
    let summary: String

    init(_ item: JSON) {
        id = item.str("name")
        // 电脑给的是不带时区的当地时间
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX")
        parser.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        date = parser.date(from: item.str("created_at")) ?? .distantPast
        kind = ["manual": "手动", "restore": "恢复前自动存的"][item.str("kind")] ?? ""
        let counts = item.obj("counts")
        summary = "\(counts.int("comics")) 本漫画 · \(counts.int("videos")) 个视频" + (item.bool("in_extra") ? " · 已另存" : "")
    }

    var time: String { date.formatted(date: .omitted, time: .shortened) }
}

private struct BackupDay: Identifiable {
    let id: Date
    let items: [BackupItem]

    var title: String {
        let text = id.formatted(.dateTime.month().day().weekday())
        if Calendar.current.isDateInToday(id) { return "今天 · " + text }
        if Calendar.current.isDateInYesterday(id) { return "昨天 · " + text }
        return text
    }
}

struct BackupPage: View {
    let model: NativeModel
    @State private var days: [BackupDay] = []
    @State private var extraDir = ""
    @State private var extraError = ""
    @State private var loaded = false
    @State private var error = ""
    @State private var busy = ""
    @State private var asking: BackupItem?

    var body: some View {
        List {
            Section {
                Button { Task { await create() } } label: {
                    HStack {
                        Label("立即备份", systemImage: "externaldrive.badge.plus")
                        Spacer()
                        if busy == "create" { ProgressView() }
                    }
                }
                .disabled(!busy.isEmpty)
                LabeledContent("另存到") {
                    Text(extraDir.isEmpty ? "没有设置" : extraDir).lineLimit(2).multilineTextAlignment(.trailing)
                }
                if !extraError.isEmpty {
                    Text("没能存过去：\(extraError)。恢复正常后会自动补上").font(.footnote).foregroundStyle(.red)
                }
            } footer: {
                Text("库、标签、清单、进度、订阅、设置有变化时自动备份，最长留半年。不包含漫画和视频文件，也不包含平台的登录 Cookie。另存位置在电脑上的「备份与恢复」里设置。")
            }
            if days.isEmpty, loaded {
                ContentUnavailableView(error.isEmpty ? "还没有备份" : error, systemImage: "clock.arrow.circlepath")
            }
            ForEach(days) { day in
                Section(day.title) {
                    ForEach(day.items) { item in
                        Button { asking = item } label: { row(item) }
                            .disabled(!busy.isEmpty)
                    }
                }
            }
        }
        .pageList()
        .overlay { if !loaded { ProgressView() } }
        .navigationTitle("备份与恢复")
        .refreshable { await load() }
        .task { await load() }
        .alert("恢复到 \(asking.map { $0.date.formatted(date: .abbreviated, time: .shortened) } ?? "")？",
               isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            Button("恢复") { if let item = asking { Task { await restore(item) } } }
            Button("取消", role: .cancel) {}
        } message: {
            Text("库、标签、清单、进度、订阅和设置都会回到那时候，之后的改动会撤销。漫画和视频文件不受影响。现在的数据会先自动存一份，恢复错了可以再恢复回来。")
        }
    }

    private func row(_ item: BackupItem) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(item.time).font(.body.weight(.semibold)).monospacedDigit().foregroundStyle(Color.primary)
                    if !item.kind.isEmpty { Text(item.kind).font(.caption2).foregroundStyle(.secondary) }
                }
                Text(item.summary).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if busy == item.id { ProgressView() } else { Text("恢复").font(.subheadline) }
        }
    }

    private func apply(_ data: JSON) {
        let items = data.list("snapshots").map(BackupItem.init)
        days = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.date) }
            .map { BackupDay(id: $0.key, items: $0.value) }
            .sorted { $0.id > $1.id }
        extraDir = data.str("extra_dir")
        extraError = data.str("extra_error")
    }

    private func load() async {
        do {
            apply(try await model.api.object("/v1/backup/list"))
            error = ""
        } catch {
            self.error = error.localizedDescription
        }
        loaded = true
    }

    private func create() async {
        busy = "create"
        do {
            apply(try await model.api.call("/v1/backup/create", method: "POST", timeout: 120) as? JSON ?? [:])
            model.toast.show("已备份")
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = ""
    }

    private func restore(_ item: BackupItem) async {
        busy = item.id
        do {
            _ = try await model.api.call("/v1/backup/restore", method: "POST", body: ["name": item.id], timeout: 120)
            model.toast.show("已恢复")
            model.revision += 1
            model.library.refresh()
            model.comics.refresh()
        } catch {
            model.toast.show(error.localizedDescription)
        }
        busy = ""
        await load()
    }
}
