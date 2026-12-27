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
        _web = State(initialValue: WebModel(server: server, previous: store.previous))
    }

    var body: some View {
        let native = web.native
        let shown = native.shownPage
        let libraryShown = shown == .video
        let covering = shown != nil || native.overlayRoot != nil || native.reader != nil
        // 停在原生首页（本地库、我的）的第一层：底部导航、悬浮按钮照常显示
        let nativeRoot = native.atRoot && native.overlayRoot == nil && native.reader == nil
        let showTabs = !web.tabs.isEmpty && (nativeRoot || (web.navVisible && !covering))
        let showMode = (nativeRoot && web.modeAllowed) || (web.modeVisible && !covering)
        let wallpaper = Wallpaper.shared.shown != nil
        ZStack {
            // 开了壁纸：网页那边不铺底色，透出这里画的
            if wallpaper { PageBackdrop() } else { web.background.ignoresSafeArea() }
            WebContainer(web: web).ignoresSafeArea()
            if native.libraryCreated {
                // 不在本地库时只是藏起来，回来还在原来的位置
                VideoLibraryView(model: native)
                    .opacity(libraryShown ? 1 : 0)
                    .allowsHitTesting(libraryShown)
                    .accessibilityHidden(!libraryShown)
            }
            if native.comicsCreated {
                ComicLibraryView(model: native)
                    .opacity(shown == .comic ? 1 : 0)
                    .allowsHitTesting(shown == .comic)
                    .accessibilityHidden(shown != .comic)
            }
            if native.created.contains(.home) {
                HomeView(model: native)
                    .opacity(shown == .home ? 1 : 0)
                    .allowsHitTesting(shown == .home)
                    .accessibilityHidden(shown != .home)
            }
            if native.mineCreated {
                MineView(model: native)
                    .opacity(shown == .mine ? 1 : 0)
                    .allowsHitTesting(shown == .mine)
                    .accessibilityHidden(shown != .mine)
            }
            if native.created.contains(.preview) {
                PreviewLibraryView(model: native)
                    .opacity(shown == .preview ? 1 : 0)
                    .allowsHitTesting(shown == .preview)
                    .accessibilityHidden(shown != .preview)
            }
            if native.created.contains(.random) {
                RandomFeedView(model: native)
                    .opacity(shown == .random ? 1 : 0)
                    .allowsHitTesting(shown == .random)
                    .accessibilityHidden(shown != .random)
            }
            if native.created.contains(.subscribe) {
                SubscribeView(model: native)
                    .opacity(shown == .subscribe ? 1 : 0)
                    .allowsHitTesting(shown == .subscribe)
                    .accessibilityHidden(shown != .subscribe)
            }
            if let root = native.overlayRoot {
                NativeOverlay(model: native, root: root)
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            }
            VStack {
                Spacer()
                if showTabs {
                    GlassTabBar(web: web)
                        .padding(.horizontal, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .ignoresSafeArea(.keyboard)
            .zIndex(2)
            if showMode {
                GlassModeButton(web: web)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                    .zIndex(2)
            }
            if !web.error.isEmpty { failure.zIndex(3) }
            NativeToastView(toast: native.toast).zIndex(3)
            if let reader = native.reader {
                ReaderScreen(model: reader)
                    .transition(.opacity)
                    .zIndex(4)
            }
            // 从详情页点的先在那一页的窗口里放（PlayerSlot），全屏时才到这里
            if web.player.isOpen, web.player.fullscreen {
                // 小窗播放时让出界面，可以接着浏览
                PlayerScreen(model: web.player)
                    .opacity(web.player.pictureInPicture ? 0 : 1)
                    .allowsHitTesting(!web.player.pictureInPicture)
                    .transition(.asymmetric(insertion: .scale(scale: 0.94).combined(with: .opacity), removal: .opacity))
                    .zIndex(5)
            }
        }
        .tint(web.player.accent)
        .watchMissingFiles(native)
        .animation(.spring(duration: 0.32), value: showTabs)
        .animation(.smooth(duration: 0.3), value: native.overlayRoot)
        .onChange(of: web.player.isOpen) { _, open in
            if !open { native.playerClosed() }
        }
        .animation(.spring(duration: 0.28, bounce: 0.2), value: showMode)
        .animation(.smooth(duration: 0.25), value: web.player.isOpen)
        .animation(.smooth(duration: 0.25), value: web.player.fullscreen)
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { web.player.rotated($0) }
        .preferredColorScheme(web.dark.map { $0 ? ColorScheme.dark : ColorScheme.light })
        .onChange(of: wallpaper) { _, on in web.emit("native.wallpaper", ["on": on]) }
        .onAppear {
            web.connectPlayer()
            store.previous = nil
            web.onSwitchServer = { store.disconnect() }
            web.native.servers = store
            let model = web
            store.busy = { [weak model] in model?.player.isOpen == true || model?.native.reader != nil }
            store.beforeSwitch = { [weak model, weak store] server in
                store?.previous = model
                return await model?.prepareSwitch(to: server)
            }
            store.settled = { [weak model] found, outage in
                model?.player.serverSettled(found: found, outage: outage)
                // 网页没打开、地址其实连得上（网络刚接通时常见）：再开一次
                if found, model?.error.isEmpty == false { model?.load() }
            }
            web.player.serverLost = { [weak store] in store?.recheck(returnToPrimary: false) ?? false }
            store.readerState = { [weak model] in model?.native.reader.map { (id: $0.id, page: $0.page, preview: $0.preview) } }
            web.load(path: store.takeResumePath())
            // 换地址前正在看漫画：接着看
            if let reader = store.takeResumeReader() { web.native.openReader(reader.id, page: reader.page, preview: reader.preview) }
        }
    }

    private var failure: some View {
        ContentUnavailableView {
            Label("连不上电脑", systemImage: "wifi.exclamationmark")
        } description: {
            Text("\(server.address)\n\(web.error)")
        } actions: {
            Button("重试") {
                web.load()
                store.recheck(returnToPrimary: true)
            }
            .buttonStyle(.glassProminent)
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
        .animation(.spring(duration: 0.28, bounce: 0.25), value: selected)
        .animation(.spring(duration: 0.25, bounce: 0.3), value: held == nil)
        .sensoryFeedback(.selection, trigger: selected)
    }
}

extension GlassTabBar {
    fileprivate func index(_ x: CGFloat, _ width: CGFloat) -> Int {
        max(0, min(web.tabs.count - 1, Int(x / max(1, width) * CGFloat(web.tabs.count))))
    }
}

/// 漫画 / 视频悬浮按钮：点一下切换，可以拖着贴边放。
private struct GlassModeButton: View {
    let web: WebModel
    @AppStorage("modeButtonX") private var x = 1.0
    @AppStorage("modeButtonY") private var y = 1.0
    @State private var drag = CGSize.zero
    @State private var held = false

    private let size: CGFloat = 50

    var body: some View {
        GeometryReader { geo in
            // 中心能到的范围，下面让开底部导航
            let left = 14 + size / 2
            let top = 10 + size / 2
            let width = max(1, geo.size.width - left * 2)
            let height = max(1, geo.size.height - top * 2 - 66)
            Image(systemName: web.mode == "video" ? "play.rectangle.fill" : "book.fill")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(web.player.accent)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .contentShape(.circle)
                .glassEffect(.regular.interactive(), in: .circle)
                .scaleEffect(held ? 1.12 : 1)
                .gesture(
                    DragGesture(minimumDistance: 0, coordinateSpace: .global)
                        .onChanged { value in
                            held = true
                            drag = abs(value.translation.width) + abs(value.translation.height) > 8 ? value.translation : .zero
                        }
                        .onEnded { value in
                            held = false
                            guard drag != .zero else { return web.toggleMode() }
                            let end = value.predictedEndTranslation
                            withAnimation(.spring(duration: 0.4, bounce: 0.3)) {
                                x = x * width + end.width > width / 2 ? 1 : 0
                                y = max(0, min(1, y + end.height / height))
                                drag = .zero
                            }
                        }
                )
                .accessibilityLabel(web.mode == "video" ? "切换到漫画" : "切换到视频")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { web.toggleMode() }
                .position(x: left + x * width + drag.width, y: top + y * height + drag.height)
        }
        .ignoresSafeArea(.keyboard)
        .animation(.spring(duration: 0.25, bounce: 0.4), value: held)
        .animation(.smooth(duration: 0.25), value: web.mode)
        .sensoryFeedback(.impact(weight: .light), trigger: web.mode)
    }
}

// ---------- 网页

@MainActor
@Observable
final class WebModel: NSObject {
    let server: Server
    let player: PlayerModel
    let native: NativeModel
    /// 播放器已经交给新地址的界面，这边的网页不能再动它
    @ObservationIgnored private var handedOver = false
    private(set) var tabs: [WebTab] = []
    private(set) var activeTab = ""
    private(set) var navVisible = false
    private(set) var mode = ""
    private(set) var modeVisible = false
    /// 设置里开着悬浮按钮（原生首页上要知道）
    private(set) var modeAllowed = false
    private(set) var dark: Bool?
    private(set) var background = Color(.systemBackground)
    private(set) var error = ""

    @ObservationIgnored var onSwitchServer: (() -> Void)?
    @ObservationIgnored private var opening = false
    /// 没打开成功的那一页，重试时还开它
    @ObservationIgnored private var wantedPath = "/"
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var held: [[String: Any]] = []
    @ObservationIgnored fileprivate var downloads: [ObjectIdentifier: URL] = [:]
    @ObservationIgnored fileprivate var retriedCrash = Date.distantPast
    /// 网页意外退出后重新打开的是一个带自动播放的页面，而那时没在放视频：在这之前的那一次播放不理
    @ObservationIgnored fileprivate var ignoreOpenUntil = Date.distantPast

    @ObservationIgnored lazy var webView: WKWebView = {
        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        // 后台播放换下一集要靠网页，别让它睡着
        config.preferences.inactiveSchedulingPolicy = .none
        config.mediaTypesRequiringUserActionForPlayback = []
        // 网页里的返回键等用系统的 Liquid Glass（-apple-visual-effect）；系统没有这个开关就用网页自己画的
        if config.preferences.responds(to: NSSelectorFromString("_setUseSystemAppearance:")) {
            config.preferences.setValue(true, forKey: "useSystemAppearance")
        }
        config.userContentController.add(MessageTarget(self), name: "ultimate")
        // 告诉网页这个版本的 App 会什么
        config.userContentController.addUserScript(WKUserScript(
            source: "window.__ulwFeatures = ['modeSwitch', 'native', 'nativeComic', 'nativeMine', 'nativeTabs', 'nativeHome']", injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        config.userContentController.addScriptMessageHandler(CallTarget(self), contentWorld: .page, name: "ultimateCall")
        // 刚换了地址：把原来地址上的网页设置写进来
        if let carry = WebStorageCarry.takeScript() {
            config.userContentController.addUserScript(WKUserScript(source: carry, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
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

    /// previous：同一台电脑换地址前的界面，播放器接着用，原生页面停在原来那一层。
    /// SwiftUI 会多次建这个对象、只留第一个：这里不能动 previous 里的东西，接管放在 connectPlayer。
    init(server: Server, previous: WebModel? = nil) {
        self.server = server
        player = previous?.player ?? PlayerModel()
        native = NativeModel(server: server, player: player)
        super.init()
        if let previous {
            native.restore(previous.native)
            mode = previous.mode
            modeAllowed = previous.modeAllowed
            dark = previous.dark
            background = previous.background
        }
        native.emit = { [weak self] type, data in
            // 用户自己点了播放
            if type == "native.play" { self?.ignoreOpenUntil = .distantPast }
            self?.emit(type, data)
        }
        native.switchServer = { [weak self] in self?.onSwitchServer?() }
    }

    /// 界面真的用上了：播放器的事件以后发给这边的网页
    func connectPlayer() {
        player.notify = { [weak self] type, data in self?.emit("player.\(type)", data) }
    }

    /// path：换了地址时接着开原来那一页
    func load(path: String? = nil) {
        guard webView.url == nil || !error.isEmpty else { return }
        error = ""
        if let path { wantedPath = path }
        guard let url = URL(string: server.origin + wantedPath) else { return }
        webView.load(URLRequest(url: url, timeoutInterval: 15))
    }

    /// 要换到同一台电脑的另一个地址：视频马上换过去接着放，记下网页设置，返回网页现在在哪一页。
    /// 在看视频时带上 autoplay=1：新地址的网页打开后接上正在放的（见 PlayerModel.open）。
    func prepareSwitch(to target: Server) async -> String? {
        // 在后台时界面不会重建，可能换出去又换回来：这边的网页还是能用的
        handedOver = target.origin != server.origin
        let playing = player.isOpen
        if playing {
            let cookies = await webView.configuration.websiteDataStore.httpCookieStore.allCookies()
            player.retarget(to: target, cookies: cookies)
        }
        // 网页设置存在 localStorage 里，按地址分开：带到新地址（页面已经打开，断网也取得到）。
        // 再带上这一页的上一页：新地址的网页没有浏览记录，返回时用
        let dump = "JSON.stringify(Object.assign({}, localStorage, {'ulw.switch.back': String((history.state || {}).back || '')}))"
        if let json = try? await webView.evaluateJavaScript(dump) as? String {
            WebStorageCarry.save(json)
        }
        guard let url = webView.url, url.origin == server.origin,
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = nil
        parts.host = nil
        parts.port = nil
        // 看的时候换过集：网址里还是一开始那一集
        if playing, let episode = player.episodeInAddress {
            parts.queryItems = (parts.queryItems ?? []).filter { $0.name != "ep" } + [URLQueryItem(name: "ep", value: episode)]
        }
        guard var path = parts.string, path.hasPrefix("/"), path != "/" else { return nil }
        if playing, !path.contains("autoplay=1") {
            let hash = path.firstIndex(of: "#")
            var head = hash.map { String(path[..<$0]) } ?? path
            let tail = hash.map { String(path[$0...]) } ?? ""
            head += (head.contains("?") ? "&" : "?") + "autoplay=1"
            path = head + tail
        }
        return path
    }

    /// 点底部导航；已经在这一页就滚回顶上。
    func select(_ path: String) {
        // 原生页面：点当前这一栏回到第一层
        if path == "/library", native.shownPage == .video {
            native.libraryPath = []
            return
        }
        if path == "/library", native.shownPage == .comic {
            native.comicPath = []
            return
        }
        if path == "/mine", native.shownPage == .mine {
            native.minePath = []
            return
        }
        let tabPages: [String: NativePage] = ["/home": .home, "/preview": .preview, "/random-feed": .random, "/subscribe": .subscribe]
        if let page = tabPages[path], native.shownPage == page {
            native.resetPath(page)
            return
        }
        if path == activeTab {
            webView.scrollView.setContentOffset(.zero, animated: true)
        }
        emit("navigate", ["path": path])
    }

    func toggleMode() { emit("mode.toggle", [:]) }

    /// 通知网页：window.__ulwApp.emit(type, data)
    func emit(_ type: String, _ data: [String: Any]) {
        // 在后台播完一集、在锁屏上切集：声音停了系统很快会冻结 App，多争取几秒让网页换到那一集
        if ["player.ended", "player.prev", "player.next"].contains(type), UIApplication.shared.applicationState == .background {
            endBackgroundTask()
            backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
                MainActor.assumeIsolated { self?.endBackgroundTask() }
            }
            webView.callAsyncJavaScript(
                "window.__ulwApp?.emit(type, data); await new Promise(r => setTimeout(r, 10000))",
                arguments: ["type": type, "data": data], in: nil, in: .page
            ) { [weak self] _ in self?.endBackgroundTask() }
            return
        }
        webView.callAsyncJavaScript("window.__ulwApp?.emit(type, data)", arguments: ["type": type, "data": data],
                                    in: nil, in: .page)
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
        backgroundTask = .invalid
    }

    fileprivate func receive(_ body: [String: Any]) {
        let type = body["type"] as? String ?? ""
        // 播放器还在打开，后面的消息等它开好了再处理
        if handedOver, type.hasPrefix("player.") { return }
        if opening, type.hasPrefix("player.") { return held.append(body) }
        switch type {
        case "nav":
            tabs = (body["items"] as? [[String: Any]] ?? []).compactMap {
                guard let path = $0["path"] as? String, let label = $0["label"] as? String else { return nil }
                return WebTab(path: path, label: label, symbol: Self.symbols[$0["icon"] as? String ?? ""] ?? "circle")
            }
            activeTab = body["active"] as? String ?? ""
            navVisible = body["visible"] as? Bool ?? false
            mode = body["mode"] as? String ?? mode
            native.modeChanged(mode)
            modeVisible = body["modeSwitch"] as? Bool ?? false
            if let prefs = body["prefs"] as? [String: Any] {
                let floating = prefs["floatingSwitch"] as? Bool ?? true
                native.prefsChanged(theme: prefs["appTheme"] as? String ?? "system", floating: floating)
                modeAllowed = floating
            } else if modeVisible {
                modeAllowed = true
            }
        case "route":
            native.routeChanged(path: body["path"] as? String ?? "", native: body["native"] as? Bool ?? false,
                                web: body["web"] as? Bool ?? false)
        case "native.video":
            if let id = body["id"] as? String { native.openVideo(id) }
        case "native.comic":
            if let id = body["id"] as? String { native.openComic(id) }
        case "native.preview":
            if let id = body["id"] as? String { native.openPreview(id, content: body["content"] as? String == "video" ? .video : .comic) }
        case "native.playerPrefs":
            native.playerPrefs = body["prefs"] as? [String: Any] ?? [:]
        case "native.progress":
            native.home.positions = (body["positions"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.doubleValue }
        case "native.creator":
            if let name = body["name"] as? String { native.openCreator(name, content: native.mode == "video" ? .video : .comic) }
        case "native.reader":
            if let id = body["id"] as? String {
                withAnimation(.easeOut(duration: 0.22)) { native.openReader(id, page: body["page"] as? Int ?? 0) }
            }
        case "theme":
            // 网页开好了：告诉它这边有没有壁纸
            emit("native.wallpaper", ["on": Wallpaper.shared.shown != nil])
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
        case "net.down":
            // 网页的接口连不上电脑
            Net.reportUnreachable()
        case "player.open":
            if Date.now < ignoreOpenUntil, !player.isOpen {
                ignoreOpenUntil = .distantPast
                return emit("player.close", ["time": body["start"] as? Double ?? 0])
            }
            opening = true
            webView.configuration.websiteDataStore.httpCookieStore.getAllCookies { [weak self] cookies in
                guard let self, !self.handedOver else { return }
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
        "home": "house", "library": "books.vertical", "eye": "eye", "shuffle": "shuffle", "cloud": "cloud",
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
        Net.reportIfUnreachable(err)
        if error.isEmpty { error = err.localizedDescription }
        navVisible = false
        modeVisible = false
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        navVisible = false
        modeVisible = false
        stage.reset()
        opening = false
        held = []
        // 视频是原生播放器放的，不用跟着停；没在放的话，重新打开的网页也别自己放起来
        player.pageRestarting()
        ignoreOpenUntil = player.isOpen ? Date.distantPast : Date.now.addingTimeInterval(30)
        guard Date.now.timeIntervalSince(retriedCrash) > 10 else {
            guard player.isOpen else {
                error = "页面意外退出"
                return
            }
            // 正在看视频：别盖上出错页，过一会儿再试
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(10))
                guard let self else { return }
                self.retriedCrash = .now
                self.player.pageRestarting()
                self.webView.reload()
            }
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
