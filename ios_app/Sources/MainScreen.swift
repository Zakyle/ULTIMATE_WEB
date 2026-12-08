import Observation
import SwiftUI
import UIKit
import WebKit

struct MainScreen: View {
    let server: Server
    let store: ServerStore
    @State private var web: WebModel

    init(server: Server, store: ServerStore) {
        self.server = server
        self.store = store
        _web = State(initialValue: WebModel(server: server))
    }

    var body: some View {
        ZStack {
            web.background.ignoresSafeArea()
            WebContainer(web: web).ignoresSafeArea()
            VStack {
                Spacer()
                if web.navVisible, !web.tabs.isEmpty {
                    GlassTabBar(web: web)
                        .padding(.horizontal, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .ignoresSafeArea(.keyboard)
            if !web.error.isEmpty { failure }
            if web.player.isOpen {
                // 小窗播放时让出界面，可以接着浏览
                PlayerScreen(model: web.player)
                    .opacity(web.player.pictureInPicture ? 0 : 1)
                    .allowsHitTesting(!web.player.pictureInPicture)
                    .transition(.asymmetric(insertion: .scale(scale: 0.94).combined(with: .opacity), removal: .opacity))
            }
        }
        .animation(.spring(duration: 0.4), value: web.navVisible)
        .animation(.smooth(duration: 0.3), value: web.player.isOpen)
        .preferredColorScheme(web.dark.map { $0 ? ColorScheme.dark : ColorScheme.light })
        .onAppear {
            web.onSwitchServer = { store.disconnect() }
            web.load()
        }
    }

    private var failure: some View {
        ContentUnavailableView {
            Label("连不上电脑", systemImage: "wifi.exclamationmark")
        } description: {
            Text("\(server.address)\n\(web.error)")
        } actions: {
            Button("重试") { web.load() }.buttonStyle(.glassProminent)
            Button("切换电脑") { store.disconnect() }.buttonStyle(.glass)
        }
        .background(Color(.systemBackground))
    }
}

// ---------- Liquid Glass 底部导航，内容由网页给；按住可以左右滑着选

struct WebTab: Identifiable, Equatable {
    let path: String
    let label: String
    let symbol: String
    var id: String { path }
}

private struct GlassTabBar: View {
    let web: WebModel
    @Namespace private var space
    @State private var held: Int?

    private var selected: String { held.flatMap { web.tabs.indices.contains($0) ? web.tabs[$0].path : nil } ?? web.activeTab }

    var body: some View {
        GlassEffectContainer {
            HStack(spacing: 0) {
                ForEach(web.tabs) { tab in
                    let on = tab.path == selected
                    Button { web.select(tab.path) } label: {
                        VStack(spacing: 3) {
                            Image(systemName: tab.symbol).font(.system(size: 19, weight: .medium)).frame(height: 24)
                            Text(tab.label).font(.system(size: 11, weight: .medium))
                        }
                        .foregroundStyle(on ? web.player.accent : Color.primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background {
                            if on {
                                Capsule().fill(Color.primary.opacity(0.1))
                                    .scaleEffect(held == nil ? 1 : 1.08)
                                    .matchedGeometryEffect(id: "selected", in: space)
                            }
                        }
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .overlay {
                GeometryReader { geo in
                    Color.clear.contentShape(.rect).gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { held = index($0.location.x, geo.size.width) }
                            .onEnded { value in
                                let i = index(value.location.x, geo.size.width)
                                held = nil
                                if web.tabs.indices.contains(i) { web.select(web.tabs[i].path) }
                            }
                    )
                }
            }
            .padding(4)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .animation(.spring(duration: 0.35, bounce: 0.25), value: selected)
        .animation(.spring(duration: 0.3, bounce: 0.3), value: held == nil)
        .sensoryFeedback(.selection, trigger: selected)
    }
}

extension GlassTabBar {
    fileprivate func index(_ x: CGFloat, _ width: CGFloat) -> Int {
        max(0, min(web.tabs.count - 1, Int(x / max(1, width) * CGFloat(web.tabs.count))))
    }
}

// ---------- 网页

@MainActor
@Observable
final class WebModel: NSObject {
    let server: Server
    let player = PlayerModel()
    private(set) var tabs: [WebTab] = []
    private(set) var activeTab = ""
    private(set) var navVisible = false
    private(set) var dark: Bool?
    private(set) var background = Color(.systemBackground)
    private(set) var error = ""

    @ObservationIgnored var onSwitchServer: (() -> Void)?
    @ObservationIgnored private var opening = false
    @ObservationIgnored private var held: [[String: Any]] = []
    @ObservationIgnored fileprivate var downloads: [ObjectIdentifier: URL] = [:]
    @ObservationIgnored fileprivate var retriedCrash = Date.distantPast

    @ObservationIgnored lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.userContentController.add(MessageTarget(self), name: "ultimate")
        config.userContentController.addScriptMessageHandler(CallTarget(self), contentWorld: .page, name: "ultimateCall")
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = self
        view.uiDelegate = self
        // 切页动画和侧滑返回自己做，见 PageStage
        view.allowsBackForwardNavigationGestures = false
        view.scrollView.contentInsetAdjustmentBehavior = .never
        view.isOpaque = false
        view.backgroundColor = .clear
        view.scrollView.backgroundColor = .clear
        // 方便在电脑上用 Safari 调试
        view.isInspectable = true
        return view
    }()

    @ObservationIgnored lazy var stage: PageStage = {
        let stage = PageStage(web: webView)
        stage.onBack = { [weak self] in self?.emit("page.back", [:]) }
        return stage
    }()

    init(server: Server) {
        self.server = server
        super.init()
        player.notify = { [weak self] type, data in self?.emit("player.\(type)", data) }
    }

    func load() {
        guard webView.url == nil || !error.isEmpty else { return }
        error = ""
        guard let url = URL(string: server.origin + "/") else { return }
        webView.load(URLRequest(url: url, timeoutInterval: 15))
    }

    /// 点底部导航；已经在这一页就滚回顶上。
    func select(_ path: String) {
        if path == activeTab {
            webView.scrollView.setContentOffset(.zero, animated: true)
        }
        emit("navigate", ["path": path])
    }

    /// 通知网页：window.__ulwApp.emit(type, data)
    func emit(_ type: String, _ data: [String: Any]) {
        webView.callAsyncJavaScript("window.__ulwApp?.emit(type, data)", arguments: ["type": type, "data": data],
                                    in: nil, in: .page)
    }

    fileprivate func receive(_ body: [String: Any]) {
        let type = body["type"] as? String ?? ""
        // 播放器还在打开，后面的消息等它开好了再处理
        if opening, type.hasPrefix("player.") { return held.append(body) }
        switch type {
        case "nav":
            tabs = (body["items"] as? [[String: Any]] ?? []).compactMap {
                guard let path = $0["path"] as? String, let label = $0["label"] as? String else { return nil }
                return WebTab(path: path, label: label, symbol: Self.symbols[$0["icon"] as? String ?? ""] ?? "circle")
            }
            activeTab = body["active"] as? String ?? ""
            navVisible = body["visible"] as? Bool ?? false
        case "theme":
            dark = body["dark"] as? Bool
            if let rgb = body["color"] as? [Double], rgb.count == 3 {
                background = Color(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255)
                webView.underPageBackgroundColor = UIColor(background)
            }
            if let rgb = body["brand"] as? [Double], rgb.count == 3 {
                player.accent = Color(red: rgb[0] / 255, green: rgb[1] / 255, blue: rgb[2] / 255)
            }
        case "haptic":
            if body["style"] as? String == "tap" {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else {
                UISelectionFeedbackGenerator().selectionChanged()
            }
        case "page.prepare": stage.prepare(body)
        case "page.run": stage.run()
        case "page.cancel": stage.cancel()
        case "page.swipe": stage.swipeAllowed = body["ok"] as? Bool ?? false
        case "connect":
            onSwitchServer?()
        case "player.open":
            opening = true
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self else { return }
                self.player.open(body, cookies: cookies, server: self.server)
                self.opening = false
                let waiting = self.held
                self.held = []
                waiting.forEach { self.receive($0) }
            }
        case "player.update": player.update(body)
        case "player.subtitles": player.setSubtitles(body)
        case "player.ass": player.setAss(body)
        case "player.flash": player.flash(body["text"] as? String ?? "")
        case "player.seek": player.seek(body["time"] as? Double ?? 0)
        case "player.play": player.play()
        case "player.pause": player.pause()
        case "player.close": player.close()
        default: break
        }
    }

    private static let symbols = [
        "library": "books.vertical", "eye": "eye", "shuffle": "shuffle", "cloud": "cloud",
        "bell": "bell", "sliders": "slider.horizontal.3"
    ]
}

/// WKUserContentController 会强引用处理者，隔一层
private final class MessageTarget: NSObject, WKScriptMessageHandler {
    weak var model: WebModel?
    init(_ model: WebModel) { self.model = model }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        // 只听电脑上那个页面的，别的网站和内嵌页不理
        guard let model, message.frameInfo.isMainFrame, message.webView?.url?.origin == model.server.origin,
              let body = message.body as? [String: Any] else { return }
        model.receive(body)
    }
}

/// 网页要等这边做完才继续的消息
private final class CallTarget: NSObject, WKScriptMessageHandlerWithReply {
    weak var model: WebModel?
    init(_ model: WebModel) { self.model = model }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        if let model, message.frameInfo.isMainFrame, message.webView?.url?.origin == model.server.origin,
           let body = message.body as? [String: Any] { model.receive(body) }
        replyHandler(nil, nil)
    }
}

extension WebModel: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping @MainActor @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust, let pin = server.pin,
              challenge.protectionSpace.host == URL(string: server.origin)?.host()
        else { return completionHandler(.performDefaultHandling, nil) }
        if Net.fingerprint(trust) == pin {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            error = "电脑的证书和上次不一样，请切换电脑后重新连接"
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url, action.targetFrame?.isMainFrame != false else { return decisionHandler(.allow) }
        if url.origin == server.origin || ["about", "blob", "data"].contains(url.scheme ?? "") {
            return decisionHandler(action.shouldPerformDownload ? .download : .allow)
        }
        // 外部网站、磁力链接等交给系统
        UIApplication.shared.open(url)
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping @MainActor @Sendable (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(response.canShowMIMEType ? .allow : .download)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            if url.origin == server.origin { webView.load(action.request) } else { UIApplication.shared.open(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError err: Error) {
        let code = (err as NSError).code
        // 主动取消、转成下载不算失败
        if code == NSURLErrorCancelled || code == 102 { return }
        if error.isEmpty { error = err.localizedDescription }
        navVisible = false
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        navVisible = false
        stage.reset()
        guard Date.now.timeIntervalSince(retriedCrash) > 10 else {
            error = "页面意外退出"
            return
        }
        retriedCrash = .now
        webView.reload()
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable () -> Void) {
        ask(message, cancel: false) { _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor @Sendable (Bool) -> Void) {
        ask(message, cancel: true, done: completionHandler)
    }

    private func ask(_ message: String, cancel: Bool, done: @escaping @MainActor (Bool) -> Void) {
        guard let top = webView.window?.rootViewController else { return done(false) }
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        if cancel { alert.addAction(UIAlertAction(title: "取消", style: .cancel) { _ in done(false) }) }
        alert.addAction(UIAlertAction(title: "确定", style: .default) { _ in done(true) })
        (top.presentedViewController ?? top).present(alert, animated: true)
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }
}

/// 下载完弹系统分享面板，可以存到「文件」或相册。
extension WebModel: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: suggestedFilename)
        downloads[ObjectIdentifier(download)] = file
        completionHandler(file)
    }

    func download(_ download: WKDownload, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping @MainActor @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        webView(webView, didReceive: challenge, completionHandler: completionHandler)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let file = downloads.removeValue(forKey: ObjectIdentifier(download)), let top = webView.window?.rootViewController else { return }
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = webView
        sheet.popoverPresentationController?.sourceRect = CGRect(x: webView.bounds.midX, y: webView.bounds.midY, width: 1, height: 1)
        top.present(sheet, animated: true)
    }
}

private struct WebContainer: UIViewRepresentable {
    let web: WebModel
    func makeUIView(context: Context) -> PageStage { web.stage }
    func updateUIView(_ view: PageStage, context: Context) {}
}
