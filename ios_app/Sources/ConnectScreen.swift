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

    var body: some View {
        NavigationStack {
            List {
                if !store.servers.isEmpty {
                    Section("连过的电脑") {
                        ForEach(store.servers) { row($0) }
                            .onDelete { $0.map { store.servers[$0] }.forEach(store.remove) }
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
                Text(server.address).foregroundStyle(Color.primary)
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
        }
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
