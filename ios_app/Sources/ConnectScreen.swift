import SwiftUI
import VisionKit

/// 连接电脑：自动查找、扫码、手动输入。
struct ConnectScreen: View {
    let store: ServerStore
    @State private var address = ""
    @State private var found: [Server] = []
    @State private var scanning = false
    @State private var connecting = false
    @State private var showScanner = false
    @State private var error = ""
    @State private var scanRound = 0
    @State private var editingBackup: Server?

    var body: some View {
        NavigationStack {
            List {
                if !store.servers.isEmpty {
                    Section {
                        ForEach(store.servers) { server in
                            row(server)
                                .contextMenu {
                                    Button("备用地址…", systemImage: "point.3.connected.trianglepath.dotted") { editingBackup = server }
                                }
                        }
                        .onDelete { $0.map { store.servers[$0] }.forEach(store.remove) }
                    } header: { Text("连过的电脑") } footer: {
                        Text("长按可以加备用地址（比如组网或外网地址），主地址连不上时自动换过去。")
                    }
                }
                Section {
                    ForEach(found.filter { s in !store.servers.contains { $0.origin == s.origin } }) { row($0) }
                    if scanning {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("正在查找…").foregroundStyle(.secondary)
                        }
                    } else {
                        Button("重新查找", systemImage: "arrow.clockwise") { scanRound += 1 }
                    }
                } header: { Text("同一 Wi-Fi 里的电脑") } footer: {
                    Text("电脑上要开着 Ultimate。第一次查找时请允许访问本地网络。")
                }
                Section {
                    TextField("电脑地址，如 192.168.1.5:5173", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit { connect(address) }
                    Button("连接") { connect(address) }.disabled(address.isEmpty)
                } header: { Text("手动输入") } footer: {
                    if !error.isEmpty { Text(error).foregroundStyle(.red) }
                }
            }
            .navigationTitle("连接电脑")
            .disabled(connecting)
            .overlay { if connecting { ProgressView("正在连接…").padding(24).glassEffect(in: .rect(cornerRadius: 24)) } }
            .toolbar {
                if DataScannerViewController.isSupported {
                    ToolbarItem(placement: .primaryAction) {
                        Button("扫码", systemImage: "qrcode.viewfinder") { showScanner = true }
                    }
                }
            }
            .sheet(item: $editingBackup) { BackupSheet(store: store, primary: $0.origin) }
            .sheet(isPresented: $showScanner) {
                QRScanner { text in
                    showScanner = false
                    connect(text)
                }
                .ignoresSafeArea()
            }
        }
        .task(id: scanRound) {
            scanning = true
            await Net.scan { server in
                if !found.contains(where: { $0.origin == server.origin }) { found.append(server) }
            }
            scanning = false
        }
    }

    private func row(_ server: Server) -> some View {
        Button { connect(server.origin) } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(server.address).foregroundStyle(Color.primary)
                    if let backup = server.backup {
                        Text("备用 \(Server.address(backup))").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } icon: { Image(systemName: "desktopcomputer") }
        }
    }

    private func connect(_ text: String) {
        guard !connecting else { return }
        connecting = true
        error = ""
        Task { @MainActor in
            let server = await Net.resolve(text)
            connecting = false
            guard let server else {
                error = "连不上 \(text)。请确认电脑上的 Ultimate 开着，手机和电脑在同一个 Wi-Fi。"
                return
            }
            // 连过的电脑证书变了：可能是换了证书，也可能连到了别的设备
            if let old = store.servers.first(where: { $0.origin == server.origin }), let pin = old.pin, let new = server.pin, pin != new {
                error = "这台电脑的证书和上次不一样。如果是你换了证书，左滑删除这台电脑再重新连接。"
                return
            }
            store.connect(server)
            // 扫的是电脑上的二维码：带着别的地址的话，第一个设成备用地址
            if let also = Net.alsoAddresses(text).first {
                let found = await Net.resolve(also) ?? Net.guess(also, like: server)
                if let found, found.origin != server.origin { store.setBackup(found, for: server.origin) }
            }
        }
    }
}

/// 一台电脑的备用地址：同一台电脑的另一个地址，主地址连不上时自动换过去。
struct BackupSheet: View {
    let store: ServerStore
    let primary: String
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var saving = false
    @State private var error = ""
    @State private var unreachable: Server?

    private var entry: Server? { store.servers.first { $0.origin == primary } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("如 100.64.0.5:5173 或 nas.example.com", text: $address)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit(save)
                        .onChange(of: address) { unreachable = nil }
                } header: { Text("主地址 \(Server.address(primary))") } footer: {
                    if error.isEmpty {
                        Text("填同一台电脑的另一个地址，比如组网（Tailscale 等）或外网地址。打开 App 时先连主地址，连不上用备用地址；用着断了也会自动换，主地址恢复后再换回来。")
                    } else {
                        Text(error).foregroundStyle(.red)
                    }
                }
                if let unreachable {
                    Section {
                        Button("仍然保存") { finish(unreachable) }
                    } footer: {
                        Text("现在连不上也可以先存着，到时按主地址的证书来认。")
                    }
                }
                if entry?.backup != nil {
                    Section {
                        Button("不用备用地址", role: .destructive) { finish(nil) }
                    }
                }
            }
            .navigationTitle("备用地址")
            .navigationBarTitleDisplayMode(.inline)
            .disabled(saving)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    if saving {
                        ProgressView()
                    } else {
                        Button("保存", action: save).disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
            }
        }
        .onAppear { address = entry?.backup.map(Server.address) ?? "" }
    }

    private func save() {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !saving, let entry else { return }
        saving = true
        error = ""
        Task { @MainActor in
            let found = await Net.resolve(text)
            saving = false
            if let found {
                guard found.origin != primary else {
                    error = "这就是主地址"
                    return
                }
                finish(found)
                return
            }
            guard let guess = Net.guess(text, like: entry), guess.origin != primary else {
                error = "地址不对"
                return
            }
            unreachable = guess
            error = "现在连不上 \(text)。"
        }
    }

    private func finish(_ backup: Server?) {
        store.setBackup(backup, for: primary)
        dismiss()
    }
}

private struct QRScanner: UIViewControllerRepresentable {
    let onFound: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFound) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) { try? vc.startScanning() }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let onFound: (String) -> Void
        private var done = false
        init(_ onFound: @escaping (String) -> Void) { self.onFound = onFound }

        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem], allItems: [RecognizedItem]) {
            for case let .barcode(code) in added {
                guard !done, let text = code.payloadStringValue else { continue }
                done = true
                onFound(text)
            }
        }
    }
}
