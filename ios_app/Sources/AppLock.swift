import CommonCrypto
import LocalAuthentication
import Observation
import SwiftUI
import UIKit

// ---------- 锁屏码：只存在这台设备上（加盐散列，不存明文），删掉 App 就没了。
// 锁屏放在单独的窗口里，盖住播放器、阅读器和弹出来的面板；网页不参与。

@MainActor
@Observable
final class AppLock {
    static let shared = AppLock()
    static let lengths = [4, 6]
    static let timeouts = [0, 1, 5, 15, 60]

    static func label(_ minutes: Int) -> String {
        minutes == 0 ? "一离开就锁" : minutes == 60 ? "离开 1 小时后" : "离开 \(minutes) 分钟后"
    }

    private static let freeTries = 5
    private static let waits = [30, 60, 300, 900]

    private(set) var enabled: Bool
    private(set) var locked: Bool
    private(set) var length: Int
    /// 离开几分钟后要锁；0 = 一离开就锁
    var timeout: Int { didSet { store.set(timeout, forKey: "lock.timeout") } }
    /// 用面容 / 指纹解锁
    var biometric: Bool { didSet { store.set(biometric, forKey: "lock.biometric") } }
    /// 切换 App 的界面里不显示画面
    var hidePreview: Bool { didSet { store.set(hidePreview, forKey: "lock.hidePreview") } }

    /// 系统锁屏、控制中心的播放卡片不写片名和封面
    var hideMedia: Bool { didSet { store.set(hideMedia, forKey: "lock.hideMedia") } }
    /// 对系统只说在放 Ultimate
    var hidesMedia: Bool { enabled && hideMedia }

    @ObservationIgnored private let store = UserDefaults.standard
    @ObservationIgnored private var window: LockWindow?
    @ObservationIgnored private weak var previous: UIWindow?
    @ObservationIgnored private var leftAt: ContinuousClock.Instant?
    /// 这次锁上后已经自动弹过面容
    @ObservationIgnored private var asked = false
    @ObservationIgnored private var asking: LAContext?

    private init() {
        let store = UserDefaults.standard
        let on = store.data(forKey: "lock.hash") != nil && store.data(forKey: "lock.salt") != nil
        enabled = on
        locked = on
        length = store.object(forKey: "lock.length") as? Int ?? 4
        timeout = store.integer(forKey: "lock.timeout")
        biometric = store.object(forKey: "lock.biometric") as? Bool ?? true
        hidePreview = store.object(forKey: "lock.hidePreview") as? Bool ?? true
        hideMedia = store.object(forKey: "lock.hideMedia") as? Bool ?? true
    }

    /// App 启动时调用一次
    func start() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.left() }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.returned() }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.active() }
        }
    }

    // ---------- 离开、回来

    private func left() {
        asking?.invalidate()
        asking = nil
        asked = false
        guard enabled else { return }
        if leftAt == nil { leftAt = ContinuousClock.now }
        if timeout == 0 { locked = true }
        // 系统在这之后给 App 拍切换界面里的画面，先盖上。小窗在单独的窗口里，不受影响
        if locked || hidePreview { cover() }
    }

    private func returned() {
        if enabled, let leftAt, leftAt.duration(to: ContinuousClock.now) >= .seconds(timeout * 60) { locked = true }
        leftAt = nil
        if locked { cover() } else { uncover() }
    }

    private func active() {
        if locked { cover() } else { uncover() }
        guard locked, !asked else { return }
        unlockWithBiometrics()
    }

    func lockNow() {
        guard enabled else { return }
        asked = false
        locked = true
        cover()
        unlockWithBiometrics()
    }

    private func unlock() {
        store.removeObject(forKey: "lock.fails")
        store.removeObject(forKey: "lock.until")
        locked = false
        uncover()
    }

    // ---------- 盖住 App 的窗口

    private func cover() {
        if let window, !window.isHidden {
            // 离开时只是盖着，回来发现要锁
            if locked, !window.isKeyWindow {
                previous?.endEditing(true)
                window.makeKey()
            }
            return
        }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let main = scene.windows.first { $0.isKeyWindow } ?? scene.windows.first
        if locked { main?.endEditing(true) }
        previous = main
        let shield = window ?? LockWindow(windowScene: scene)
        window = shield
        shield.windowLevel = .alert + 100
        shield.backgroundColor = .systemGroupedBackground
        shield.overrideUserInterfaceStyle = main?.rootViewController?.traitCollection.userInterfaceStyle ?? .unspecified
        if shield.rootViewController == nil {
            let host = UIHostingController(rootView: LockScreen(lock: self))
            host.view.backgroundColor = .clear
            shield.rootViewController = host
        }
        // 外接键盘的按键也归它，不会漏给后面的页面
        if locked { shield.makeKeyAndVisible() } else { shield.isHidden = false }
        shield.layoutIfNeeded()
    }

    private func uncover() {
        guard let window, !window.isHidden else { return }
        let wasKey = window.isKeyWindow
        window.isHidden = true
        if wasKey { previous?.makeKey() }
    }

    // ---------- 锁屏码

    /// 错太多次，还要等几秒
    var waitSeconds: Int {
        let left = Int((store.double(forKey: "lock.until") - Date().timeIntervalSince1970).rounded(.up))
        // 系统时间被往回调过时，最多也只等一轮
        return max(0, min(Self.waits.last ?? 0, left))
    }

    func check(_ pin: String) async -> Bool {
        guard waitSeconds == 0, let salt = store.data(forKey: "lock.salt"), let saved = store.data(forKey: "lock.hash") else { return false }
        let hash = await Task.detached { Self.hash(pin, salt) }.value
        if let hash, hash == saved {
            store.removeObject(forKey: "lock.fails")
            store.removeObject(forKey: "lock.until")
            return true
        }
        let fails = store.integer(forKey: "lock.fails") + 1
        store.set(fails, forKey: "lock.fails")
        if fails >= Self.freeTries {
            let wait = Self.waits[min(fails - Self.freeTries, Self.waits.count - 1)]
            store.set(Date().timeIntervalSince1970 + Double(wait), forKey: "lock.until")
        }
        return false
    }

    func tryUnlock(_ pin: String) async -> Bool {
        guard await check(pin) else { return false }
        if locked { unlock() }
        return true
    }

    func save(_ pin: String) async -> Bool {
        var bytes = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return false }
        let salt = Data(bytes)
        guard let hash = await Task.detached(operation: { Self.hash(pin, salt) }).value else { return false }
        store.set(salt, forKey: "lock.salt")
        store.set(hash, forKey: "lock.hash")
        store.set(pin.count, forKey: "lock.length")
        length = pin.count
        enabled = true
        return true
    }

    func remove() {
        for key in ["hash", "salt", "length", "fails", "until"] { store.removeObject(forKey: "lock." + key) }
        enabled = false
        locked = false
        uncover()
    }

    nonisolated private static func hash(_ pin: String, _ salt: Data) -> Data? {
        let salt = [UInt8](salt)
        var out = [UInt8](repeating: 0, count: 32)
        let status = CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pin, pin.utf8.count, salt, salt.count,
                                          CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 100_000, &out, 32)
        return status == Int32(kCCSuccess) ? Data(out) : nil
    }

    // ---------- 面容 / 指纹

    /// 设备上能用的叫什么、什么图标；没有或没录过是 nil
    var biometry: (name: String, symbol: String)? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else { return nil }
        switch context.biometryType {
        case .faceID: return ("面容", "faceid")
        case .touchID: return ("指纹", "touchid")
        default: return ("生物识别", "person.badge.key")
        }
    }

    func unlockWithBiometrics() {
        guard locked, biometric, asking == nil, UIApplication.shared.applicationState != .background, biometry != nil else { return }
        asked = true
        let context = LAContext()
        // 不要系统的「输入密码」按钮，用我们自己的锁屏码
        context.localizedFallbackTitle = ""
        context.localizedCancelTitle = "用锁屏码"
        asking = context
        let id = ObjectIdentifier(context)
        // 结果在别的线程给
        context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "解锁 Ultimate") { @Sendable [weak self] ok, _ in
            Task { @MainActor [weak self] in
                // 中途离开过的不算
                guard let self, let asking = self.asking, ObjectIdentifier(asking) == id else { return }
                self.asking = nil
                if ok, self.locked { self.unlock() }
            }
        }
    }
}

/// 单独一个类：找小窗的窗口时好把它排除掉
final class LockWindow: UIWindow {}

// ---------- 界面

private struct LockScreen: View {
    let lock: AppLock

    var body: some View {
        Group {
            if lock.locked {
                PinPad(title: "输入锁屏码", length: lock.length, waits: true,
                       biometry: lock.biometric ? lock.biometry : nil,
                       onBiometry: { lock.unlockWithBiometrics() },
                       hint: "忘了的话，删掉 App 再重装就没有锁屏码了，之后要重新连接电脑。") { pin in
                    await lock.tryUnlock(pin) ? nil : "锁屏码不对"
                }
            } else {
                Image(systemName: "lock.fill").font(.system(size: 40)).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemGroupedBackground).ignoresSafeArea())
    }
}

/// 数字键盘。输满后交给 submit，返回要显示的错误，nil 是通过。
private struct PinPad: View {
    let title: String
    let length: Int
    /// 核对锁屏码：错太多次要等
    var waits = false
    var biometry: (name: String, symbol: String)?
    var onBiometry: () -> Void = {}
    /// 点「忘记锁屏码」时显示
    var hint = ""
    let submit: (String) async -> String?

    @State private var code = ""
    @State private var message = ""
    @State private var forgot = false
    @State private var busy = false
    @State private var shakes = 0.0
    @State private var wait = 0
    @State private var wrong = 0
    @FocusState private var focused: Bool
    @Environment(\.verticalSizeClass) private var height

    var body: some View {
        // 手机横着放不下，改成左右
        let layout = height == .compact ? AnyLayout(HStackLayout(spacing: 56)) : AnyLayout(VStackLayout(spacing: 32))
        layout {
            VStack(spacing: 0) {
                Image(systemName: "lock.fill").font(.system(size: 28)).foregroundStyle(.tint)
                Text(title).font(.title3.weight(.semibold)).padding(.top, 14)
                HStack(spacing: 18) {
                    ForEach(0..<length, id: \.self) { index in
                        Circle()
                            .strokeBorder(.secondary, lineWidth: index < code.count ? 0 : 1.5)
                            .background(Circle().fill(index < code.count ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear)))
                            .frame(width: 14, height: 14)
                    }
                }
                .padding(.top, 22)
                .modifier(Shake(times: shakes))
                .accessibilityElement()
                .accessibilityLabel("已输入 \(code.count) 位，共 \(length) 位")
                Text(wait > 0 ? "错太多次了，\(wait >= 60 ? "\(wait / 60) 分 " : "")\(wait % 60) 秒后再试" : forgot ? hint : message)
                    .font(.footnote)
                    .foregroundStyle(wait > 0 || !forgot ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                    .multilineTextAlignment(.center)
                    .monospacedDigit()
                    .frame(width: 270)
                    .frame(minHeight: 40)
                    .padding(.top, 12)
                if !hint.isEmpty {
                    Button("忘记锁屏码") { forgot = true }.font(.footnote)
                }
            }
            Grid(horizontalSpacing: 22, verticalSpacing: height == .compact ? 10 : 14) {
                ForEach(0..<3, id: \.self) { row in
                    GridRow {
                        ForEach(1..<4, id: \.self) { column in digit(row * 3 + column) }
                    }
                }
                GridRow {
                    if let biometry {
                        key(biometry.symbol, "用\(biometry.name)解锁", action: onBiometry)
                    } else {
                        Color.clear.frame(width: size, height: size)
                    }
                    digit(0)
                    key("delete.left", "删除一位") { if !busy, !code.isEmpty { code.removeLast() } }
                }
            }
            .opacity(wait > 0 ? 0.45 : 1)
        }
        .sensoryFeedback(.selection, trigger: code.count)
        .sensoryFeedback(.error, trigger: wrong)
        // 外接键盘也能输
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(phases: .down) { press in
            if let number = press.characters.first?.wholeNumberValue, press.characters.count == 1, (0...9).contains(number) {
                enter(number)
                return .handled
            }
            guard press.key == .delete, !busy, !code.isEmpty else { return .ignored }
            code.removeLast()
            return .handled
        }
        .onAppear { focused = true }
        .task {
            // 错太多次的倒计时
            while waits, !Task.isCancelled {
                wait = AppLock.shared.waitSeconds
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private var size: CGFloat { height == .compact ? 60 : 74 }

    private func digit(_ number: Int) -> some View {
        Button { enter(number) } label: {
            Text("\(number)")
                .font(.system(size: height == .compact ? 24 : 30))
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
    }

    private func key(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 25))
                .foregroundStyle(.secondary)
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func enter(_ number: Int) {
        guard !busy, wait == 0, code.count < length else { return }
        message = ""
        forgot = false
        code += "\(number)"
        guard code.count == length else { return }
        busy = true
        let pin = code
        Task {
            let error = await submit(pin)
            code = ""
            busy = false
            guard let error else { return }
            message = error
            wrong += 1
            if waits { wait = AppLock.shared.waitSeconds }
            withAnimation(.linear(duration: 0.4)) { shakes += 1 }
        }
    }
}

private struct Shake: GeometryEffect {
    var times: Double
    var animatableData: Double {
        get { times }
        set { times = newValue }
    }

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 9 * sin(times * .pi * 6), y: 0))
    }
}

// ---------- 设置页里的一组

struct AppLockSettings: View {
    @State private var lock = AppLock.shared
    @State private var setup: LockSetup.Kind?

    var body: some View {
        Section {
            Toggle("锁屏码", isOn: Binding(get: { lock.enabled }, set: { setup = $0 ? .set : .disable }))
                .sheet(item: $setup) { LockSetup(kind: $0) }
            if lock.enabled {
                Picker("自动锁定", selection: $lock.timeout) {
                    ForEach(AppLock.timeouts, id: \.self) { Text(AppLock.label($0)).tag($0) }
                }
                if let biometry = lock.biometry {
                    Toggle("\(biometry.name)解锁", isOn: $lock.biometric)
                }
                Toggle("切换 App 时隐藏画面", isOn: $lock.hidePreview)
                Toggle("隐藏正在播放的片名", isOn: $lock.hideMedia)
                Button("更改锁屏码") { setup = .change }
                Button("立即锁定") { lock.lockNow() }
            }
        } header: {
            Text("锁屏")
        } footer: {
            Text("打开 App 或离开一会儿再回来时要输锁屏码。只对这台设备有效，和项目密码无关。隐藏片名后，系统锁屏和控制中心的播放卡片只显示「Ultimate」，没有片名和封面。")
        }
    }
}

private struct LockSetup: View {
    enum Kind: Int, Identifiable {
        case set, change, disable
        var id: Int { rawValue }
    }

    private enum Step { case check, new, again }

    let kind: Kind
    @State private var step: Step
    @State private var length: Int
    @State private var first = ""
    @State private var retry = ""
    @Environment(\.dismiss) private var dismiss

    init(kind: Kind) {
        self.kind = kind
        _step = State(initialValue: kind == .set ? .new : .check)
        _length = State(initialValue: kind == .set ? 4 : AppLock.shared.length)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                PinPad(title: step == .check ? "输入现在的锁屏码" : step == .new ? "设置锁屏码" : "再输一次",
                       length: length, waits: step == .check, submit: submit)
                    // 换一步、换位数都从头输
                    .id("\(step)-\(length)")
                Text(step == .new ? retry : "").font(.footnote).foregroundStyle(.red)
                if step == .new {
                    Button("改用 \(length == 4 ? 6 : 4) 位数字") { length = length == 4 ? 6 : 4 }.font(.footnote)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
            }
        }
    }

    private func submit(_ pin: String) async -> String? {
        let lock = AppLock.shared
        switch step {
        case .check:
            guard await lock.check(pin) else { return "锁屏码不对" }
            if kind == .disable {
                lock.remove()
                dismiss()
            } else {
                step = .new
            }
        case .new:
            first = pin
            retry = ""
            step = .again
        case .again:
            guard pin == first else {
                retry = "两次输的不一样，重新设一个"
                step = .new
                return nil
            }
            guard await lock.save(pin) else { return "没保存成功，再试一次" }
            dismiss()
        }
        return nil
    }
}
