import AVFoundation
import AVKit
import MediaPlayer
import SwiftUI

struct PlayerScreen: View {
    @Bindable var model: PlayerModel
    @State private var controls = true
    @State private var locked = false
    @State private var hud: Hud?
    @State private var scrub: Double?
    @State private var showEnhance = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            SurfaceView(model: model, locked: locked, onTap: toggleControls, hud: $hud, scrub: $scrub).ignoresSafeArea()
            subtitle
            if model.buffering { ProgressView().controlSize(.large).tint(.white).allowsHitTesting(false) }
            if let hud { HudView(hud: hud).allowsHitTesting(false).transition(.opacity) }
            if controls {
                if locked {
                    lockButton.transition(.opacity)
                } else {
                    overlay.transition(.opacity)
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .statusBarHidden(!controls || locked)
        .persistentSystemOverlays(.hidden)
        .animation(.easeInOut(duration: 0.2), value: controls)
        .animation(.easeInOut(duration: 0.15), value: hud)
        .onAppear(perform: scheduleHide)
        .onChange(of: model.isPlaying) { scheduleHide() }
        .onChange(of: scrub) { _, value in
            model.loadThumbnail(at: value)
            if value == nil { scheduleHide() }
        }
        .sheet(isPresented: $showEnhance, onDismiss: scheduleHide) { EnhanceSheet(model: model) }
    }

    private func toggleControls() {
        controls.toggle()
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard controls, model.isPlaying else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, scrub == nil, !showEnhance { controls = false }
        }
    }

    // ---------- 控制栏

    private var overlay: some View {
        VStack(spacing: 0) {
            topBar
            Spacer()
            center
            Spacer()
            bottomBar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .simultaneousGesture(TapGesture().onEnded { scheduleHide() })
    }

    private var topBar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack(spacing: 12) {
                glassButton("xmark", "关闭") { model.close() }
                VStack(alignment: .leading, spacing: 2) {
                    Text(model.title).font(.headline).lineLimit(1)
                    let info = [model.sourceLabel, model.status].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !info.isEmpty { Text(info).font(.caption).monospacedDigit().opacity(0.75).lineLimit(1) }
                }
                .shadow(color: .black.opacity(0.6), radius: 4)
                Spacer(minLength: 8)
                HStack(spacing: 4) {
                    barButton("pip.enter", "小窗播放") { model.togglePictureInPicture() }
                    RoutePicker().frame(width: 40, height: 44)
                    barButton("rectangle.landscape.rotate", "旋转屏幕") { model.toggleOrientation() }
                }
                .padding(.horizontal, 6)
                .glassEffect(.regular.interactive(), in: .capsule)
            }
        }
        .foregroundStyle(.white)
    }

    private var center: some View {
        GlassEffectContainer(spacing: 30) {
            HStack(spacing: 30) {
                transport("gobackward.\(stepName)", 56) { model.skip(-model.seekStep) }
                transport(model.isPlaying ? "pause.fill" : "play.fill", 76) { model.toggle() }
                    .contentTransition(.symbolEffect(.replace))
                transport("goforward.\(stepName)", 56) { model.skip(model.seekStep) }
            }
        }
        .foregroundStyle(.white)
    }

    private var stepName: String { [5, 10, 15, 30].contains(Int(model.seekStep)) ? "\(Int(model.seekStep))" : "10" }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if let t = scrub {
                VStack(spacing: 6) {
                    if let image = model.thumbnail {
                        Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: 200, maxHeight: 150)
                            .clipShape(.rect(cornerRadius: 12))
                    }
                    Text(clock(t)).font(.headline).monospacedDigit().shadow(radius: 4)
                }
            }
            Scrubber(time: scrub ?? model.time, duration: model.duration, scrub: $scrub) { model.seek($0) }
            HStack(spacing: 4) {
                barButton("lock.open", "锁定") { locked = true }
                Spacer()
                if model.hasPrev || model.hasNext {
                    barButton("backward.end.fill", "上一集") { model.previous() }.disabled(!model.hasPrev)
                    barButton("forward.end.fill", "下一集") { model.next() }.disabled(!model.hasNext)
                }
                if model.episodes.count > 1 {
                    Menu {
                        ForEach(model.episodes) { episode in
                            Button { model.selectEpisode(episode) } label: {
                                checked(episode.name, episode.index == model.currentEpisode)
                            }
                        }
                    } label: { icon("list.bullet") }
                }
                if !model.subtitles.isEmpty {
                    Menu {
                        Button { model.selectSubtitle("") } label: { checked("关闭字幕", model.activeSubtitle.isEmpty) }
                        ForEach(model.subtitles) { sub in
                            Button { model.selectSubtitle(sub.id) } label: { checked(sub.label, sub.id == model.activeSubtitle) }
                        }
                    } label: { icon("captions.bubble") }
                }
                if model.audioTracks.count > 1 {
                    Menu {
                        ForEach(model.audioTracks, id: \.self) { track in
                            Button(track.displayName) { model.selectAudio(track) }
                        }
                    } label: { icon("waveform") }
                }
                Menu {
                    ForEach([4, 3, 2, 1.5, 1.25, 1, 0.75, 0.5] as [Float], id: \.self) { value in
                        Button { model.setRate(value) } label: { checked(value.formatted() + "x", value == model.rate) }
                    }
                } label: { icon("gauge.with.dots.needle.67percent") }
                barButton(model.fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                          "填满屏幕") { model.fill.toggle() }
                barButton("sparkles", "画质增强", tint: model.enhance.active) { showEnhance = true }
            }
            .menuOrder(.fixed)
            .padding(.horizontal, 6)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
        .foregroundStyle(.white)
    }

    private var lockButton: some View {
        HStack {
            glassButton("lock.fill", "解锁") {
                locked = false
                scheduleHide()
            }
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    private var subtitle: some View {
        GeometryReader { geo in
            VStack {
                Spacer()
                if !model.subtitleText.isEmpty {
                    Text(model.subtitleText)
                        .font(.system(size: max(15, min(geo.size.width, geo.size.height) * 0.05) * model.subtitleScale, weight: .semibold))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.white)
                        .shadow(color: .black, radius: 1)
                        .shadow(color: .black.opacity(0.9), radius: 4)
                        .padding(.horizontal, 40)
                        .padding(.bottom, controls && !locked ? 130 : 30)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .allowsHitTesting(false)
    }

    // ---------- 小组件

    private func icon(_ name: String, tint: Bool = false) -> some View {
        Image(systemName: name).font(.system(size: 18, weight: .medium))
            .foregroundStyle(tint ? Color.yellow : Color.white)
            .frame(minWidth: 30, maxWidth: 42)
            .frame(height: 44)
            .contentShape(.rect)
    }

    private func barButton(_ name: String, _ label: String, tint: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { icon(name, tint: tint) }.buttonStyle(.plain).accessibilityLabel(label)
    }

    private func glassButton(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { icon(name).frame(width: 44) }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(label)
    }

    private func transport(_ name: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: size * 0.42, weight: .semibold))
                .frame(width: size, height: size)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
    }

    @ViewBuilder private func checked(_ text: String, _ on: Bool) -> some View {
        if on { Label(text, systemImage: "checkmark") } else { Text(text) }
    }
}

func clock(_ value: Double) -> String {
    let total = max(0, Int(value.isFinite ? value : 0))
    let h = total / 3600, m = total / 60 % 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%02d:%02d", m, s)
}

// ---------- 进度条

private struct Scrubber: View {
    let time: Double
    let duration: Double
    @Binding var scrub: Double?
    let seek: (Double) -> Void

    var body: some View {
        HStack(spacing: 12) {
            Text(clock(time))
            GeometryReader { geo in
                let ratio = duration > 0 ? min(1, max(0, time / duration)) : 0
                let height: CGFloat = scrub == nil ? 7 : 14
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.28))
                    Capsule().fill(.white).frame(width: max(height, geo.size.width * ratio))
                }
                .frame(height: height)
                .frame(maxHeight: .infinity)
                .contentShape(.rect)
                .animation(.spring(duration: 0.25), value: scrub == nil)
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { scrub = max(0, min(1, $0.location.x / max(1, geo.size.width))) * duration }
                        .onEnded { _ in
                            if let t = scrub { seek(t) }
                            scrub = nil
                        }
                )
                .disabled(duration <= 0)
            }
            .frame(height: 32)
            Text(clock(duration))
        }
        .font(.footnote.weight(.medium))
        .monospacedDigit()
        .padding(.horizontal, 18)
        .padding(.vertical, 4)
        .glassEffect(.regular, in: .capsule)
    }
}

// ---------- 画质增强

private struct EnhanceSheet: View {
    @Bindable var model: PlayerModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("插帧", selection: $model.enhance.smooth) {
                        ForEach(SmoothMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .disabled(!InterpolationStage.supported)
                } header: { Text("插帧") } footer: {
                    Text(InterpolationStage.supported
                         ? "用苹果的神经网络引擎补出中间画面，让动作更流畅。发热时会自动降档。"
                         : "这台设备不支持插帧。")
                }
                Section {
                    Toggle("超分", isOn: $model.enhance.upscale)
                } footer: { Text("低清视频用 AI 放大，高清视频放大到屏幕分辨率并适度锐化。") }
                Section {
                    Picker("HDR", selection: $model.enhance.hdr) {
                        ForEach(HdrMode.allCases) { Text($0.label).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: { Text("HDR") } footer: { Text("把普通视频的高光提亮，肤色和暗部基本不变。") }
                if !model.status.isEmpty {
                    Section("当前状态") { Text(model.status).monospacedDigit() }
                }
            }
            .navigationTitle("画质增强")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}

// ---------- 提示

enum Hud: Equatable {
    case seek(Double, Double)
    case rate(Float)
    case brightness(Double)
    case volume(Double)
    case skip(Double)
}

private struct HudView: View {
    let hud: Hud

    var body: some View {
        VStack {
            Group {
                switch hud {
                case let .seek(t, total):
                    Text("\(clock(t)) / \(clock(total))").font(.title3.weight(.semibold)).monospacedDigit()
                case let .rate(value):
                    Label("\(value.formatted())x 倍速", systemImage: "forward.fill")
                case let .skip(value):
                    Label("\(Int(abs(value))) 秒", systemImage: value > 0 ? "forward.fill" : "backward.fill")
                case let .brightness(value):
                    level("sun.max.fill", value)
                case let .volume(value):
                    level(value <= 0.001 ? "speaker.slash.fill" : "speaker.wave.2.fill", value)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
            .glassEffect(.regular, in: .capsule)
            Spacer()
        }
        .padding(.top, 70)
        .foregroundStyle(.white)
    }

    private func level(_ symbol: String, _ value: Double) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
            ProgressView(value: min(1, max(0, value))).frame(width: 120).tint(.white)
        }
    }
}

// ---------- 画面与手势

private struct SurfaceView: UIViewRepresentable {
    let model: PlayerModel
    let locked: Bool
    let onTap: () -> Void
    @Binding var hud: Hud?
    @Binding var scrub: Double?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let host = HostView(surface: model.surface)
        let c = context.coordinator
        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: c, action: #selector(Coordinator.singleTap))
        single.require(toFail: double)
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = c
        let press = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0.35
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:)))
        [double, single, pan, press, pinch].forEach(host.addGestureRecognizer)
        // 藏起来的系统音量条：能调系统音量，也避免弹系统的音量提示
        c.volumeView.frame = CGRect(x: -2000, y: -2000, width: 100, height: 40)
        host.addSubview(c.volumeView)
        return host
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

    /// 播放器画面全程只有一个，跟着当前界面走
    private final class HostView: UIView {
        private let surface: UIView
        init(surface: UIView) {
            self.surface = surface
            super.init(frame: .zero)
            surface.isUserInteractionEnabled = false
            addSubview(surface)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layoutSubviews() {
            super.layoutSubviews()
            surface.frame = bounds
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        enum Mode { case seek, brightness, volume }
        var parent: SurfaceView
        let volumeView = MPVolumeView()
        private var mode: Mode?
        private var start = 0.0
        private var clear: Task<Void, Never>?

        init(_ parent: SurfaceView) { self.parent = parent }

        private var model: PlayerModel { parent.model }
        private var slider: UISlider? { volumeView.subviews.compactMap { $0 as? UISlider }.first }

        private func show(_ hud: Hud?, autoHide: Bool = false) {
            clear?.cancel()
            parent.hud = hud
            guard autoHide else { return }
            clear = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(700))
                if !Task.isCancelled { self?.parent.hud = nil }
            }
        }

        @objc func singleTap() { parent.onTap() }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard !parent.locked, let view = g.view else { return }
            let x = g.location(in: view).x / max(1, view.bounds.width)
            if x < 0.35 || x > 0.65 {
                let delta = x < 0.5 ? -model.seekStep : model.seekStep
                model.skip(delta)
                show(.skip(delta), autoHide: true)
            } else {
                model.toggle()
            }
        }

        @objc func press(_ g: UILongPressGestureRecognizer) {
            guard !parent.locked else { return }
            switch g.state {
            case .began where model.isPlaying:
                model.holdRate(true)
                show(.rate(model.pressRate))
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .ended, .cancelled, .failed:
                model.holdRate(false)
                show(nil)
            default: break
            }
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            guard !parent.locked, g.state == .ended else { return }
            model.fill = g.scale > 1
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer, let view = pan.view else { return true }
            guard !parent.locked else { return false }
            // 让开屏幕上下边缘的系统手势
            let y = pan.location(in: view).y
            return y > 40 && y < view.bounds.height - 40
        }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let view = g.view else { return }
            let move = g.translation(in: view)
            let screen = view.window?.windowScene?.screen
            switch g.state {
            case .began:
                let v = g.velocity(in: view)
                if abs(v.x) > abs(v.y) {
                    guard model.duration > 0 else { return }
                    mode = .seek
                    start = model.time
                } else if g.location(in: view).x < view.bounds.width / 2 {
                    mode = .brightness
                    start = Double(screen?.brightness ?? 0.5)
                } else {
                    mode = .volume
                    start = Double(slider?.value ?? AVAudioSession.sharedInstance().outputVolume)
                }
            case .changed:
                let vertical = -Double(move.y / max(1, view.bounds.height)) * 1.4
                switch mode {
                case .seek:
                    // 划满一屏：短视频走完全片，长视频走 3 分钟
                    let span = min(model.duration, 180)
                    let t = max(0, min(model.duration, start + Double(move.x / max(1, view.bounds.width)) * span))
                    parent.scrub = t
                    show(.seek(t, model.duration))
                case .brightness:
                    let value = max(0, min(1, start + vertical))
                    screen?.brightness = value
                    show(.brightness(value))
                case .volume:
                    let value = max(0, min(1, start + vertical))
                    slider?.value = Float(value)
                    slider?.sendActions(for: .valueChanged)
                    show(.volume(value))
                case nil: break
                }
            case .ended, .cancelled, .failed:
                if mode == .seek, g.state == .ended, let t = parent.scrub { model.seek(t) }
                parent.scrub = nil
                mode = nil
                show(nil)
            default: break
            }
        }
    }
}

private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .systemYellow
        view.prioritizesVideoDevices = true
        return view
    }
    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
