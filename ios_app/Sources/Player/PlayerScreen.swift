import AVKit
import SwiftUI

/// 播放器界面：布局和文字跟电脑端的播放器（VideoPlayer.vue / PlayerPanel.vue）一致，用系统的 Liquid Glass 画。
struct PlayerScreen: View {
    let model: PlayerModel
    @State private var controls = true
    @State private var locked = false
    @State private var hud: Hud?
    @State private var scrub: Double?
    @State private var panel: [PanelPage] = []
    @State private var dragDown: CGFloat = 0
    @State private var hideTask: Task<Void, Never>?

    private var shown: Bool { controls && !locked && panel.isEmpty && dragDown == 0 }
    private var bottomShown: Bool { shown || scrub != nil }

    var body: some View {
        GeometryReader { geo in layers(geo.size) }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .tint(model.accent)
        .statusBarHidden(!shown)
        .persistentSystemOverlays(.hidden)
        .animation(.smooth(duration: 0.22), value: shown)
        .animation(.smooth(duration: 0.18), value: bottomShown)
        .animation(.snappy(duration: 0.18), value: hud?.kind)
        .animation(.snappy(duration: 0.2), value: model.toast)
        .animation(.smooth(duration: 0.2), value: locked)
        .animation(.spring(duration: 0.34, bounce: 0.14), value: panel)
        .sensoryFeedback(.impact(weight: .light), trigger: locked)
        .sensoryFeedback(.selection, trigger: model.isPlaying)
        .onAppear(perform: scheduleHide)
        .onChange(of: model.isPlaying) { scheduleHide() }
        .onChange(of: panel) { scheduleHide() }
        .onChange(of: bottomShown, initial: true) { model.controlsVisible = bottomShown }
        .onChange(of: scrub) { _, value in
            model.loadThumbnail(at: value)
            if value == nil { scheduleHide() }
        }
    }

    private func layers(_ size: CGSize) -> some View {
        let wide = size.width > size.height
        let raised: CGFloat = bottomShown ? (wide ? 110 : 176) : 0
        return ZStack {
            Color.black.opacity(1 - min(0.7, dragDown / 420)).ignoresSafeArea()
            SurfaceView(model: model, locked: locked, onTap: tap, hud: $hud, scrub: $scrub, dragDown: $dragDown)
                .clipShape(.rect(cornerRadius: dragDown > 0 ? 38 : 0, style: .continuous))
                .scaleEffect(1 - min(0.16, dragDown / 2200))
                .offset(y: dragDown)
                .ignoresSafeArea()
            SubtitleLayer(model: model, raised: raised, preview: panel.last == .subtitleStyle).ignoresSafeArea()
            shades
            center
            overlays(wide)
            if let hud { HudView(hud: hud, accent: model.accent).allowsHitTesting(false).transition(.blurReplace) }
            if let toast = model.toast, hud == nil { ToastView(text: toast.text).id(toast.id).transition(.blurReplace) }
            if shown || (locked && controls) { lockButton(wide).transition(.opacity) }
            if !panel.isEmpty { panelLayer(wide, size) }
        }
    }

    private func tap() {
        if !panel.isEmpty {
            panel = []
            return
        }
        controls.toggle()
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard controls, model.isPlaying, panel.isEmpty else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, scrub == nil { controls = false }
        }
    }

    private func open(_ page: PanelPage) { panel = [page] }

    // ---------- 背景

    private var shades: some View {
        VStack {
            LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: 110).opacity(shown ? 1 : 0)
            Spacer()
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .frame(height: 180).opacity(bottomShown ? 1 : 0)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    @ViewBuilder private var center: some View {
        if model.buffering, hud == nil {
            ProgressView().controlSize(.large).tint(.white).allowsHitTesting(false)
        } else if !model.isPlaying, shown, hud == nil, scrub == nil {
            Button { model.toggle() } label: {
                Image(systemName: "play.fill").font(.system(size: 28, weight: .semibold)).frame(width: 68, height: 68)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .transition(.scale(scale: 0.7).combined(with: .opacity))
            .accessibilityLabel("播放")
        }
    }

    // ---------- 控制栏

    private func overlays(_ wide: Bool) -> some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                // 竖屏两边放满了按钮，标题单独一行；时间、电量有系统的状态栏
                if !wide { name }
                toolbar(wide)
            }
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : -18)
            .allowsHitTesting(shown)
            Spacer(minLength: 0)
            VStack(spacing: wide ? 0 : 4) {
                metaRow
                ProgressRow(model: model, scrub: $scrub)
                if wide { wideRow } else { tallRows }
            }
            .opacity(bottomShown ? 1 : 0)
            .offset(y: bottomShown ? 0 : 18)
            .allowsHitTesting(bottomShown)
        }
        .padding(.horizontal, wide ? 6 : 16)
        .padding(.top, wide ? 6 : 2)
        .padding(.bottom, wide ? 0 : 4)
        .simultaneousGesture(TapGesture().onEnded { scheduleHide() })
    }

    private var name: some View {
        Text(model.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
    }

    /// 横屏：标题和时间、网速、电量夹在两组按钮中间。标题再长也只是截断，不会挤到别的
    private var heading: some View {
        VStack(alignment: .leading, spacing: 1) {
            name
            HStack(spacing: 10) {
                TimelineView(.everyMinute) { Text($0.date, format: .dateTime.hour().minute()) }
                Text(model.networkSpeed).frame(minWidth: 58, alignment: .leading)
                BatteryView()
            }
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .opacity(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toolbar(_ wide: Bool) -> some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: wide ? 12 : 6) {
                group {
                    if model.slot.isEmpty {
                        icon("xmark", "关闭") { model.leave() }
                    } else {
                        icon("arrow.down.right.and.arrow.up.left", "退出全屏") { model.leave() }
                    }
                    RoutePicker(accent: model.accent).frame(width: 40, height: 40).accessibilityLabel("投屏")
                    icon("aspectratio", "画面比例") { model.cycleAspect() }
                    icon("rectangle.landscape.rotate", "旋转屏幕") { model.toggleOrientation() }
                }
                if wide { heading } else { Spacer(minLength: 0) }
                group {
                    icon("pip.enter", "小窗播放", on: model.pictureInPicture) { model.togglePictureInPicture() }
                    icon("headphones", model.backgroundAudio ? "关闭后台播放" : "后台播放", on: model.backgroundAudio) { model.toggleBackgroundAudio() }
                    icon("camera", "截图") { model.capture() }
                    Button { open(.speed) } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "gauge.with.dots.needle.67percent").font(.system(size: 17, weight: .medium))
                            if model.rate != 1 { Text(rateLabel(model.rate)).font(.system(size: 13, weight: .semibold)) }
                        }
                        .frame(minWidth: 40, minHeight: 40)
                        .contentShape(.rect)
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("倍速")
                }
            }
        }
    }

    private var metaRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                ForEach(model.chips, id: \.self) { chip in
                    Text(chip)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.16), in: .rect(cornerRadius: 6, style: .continuous))
                }
                if !model.status.isEmpty { Text(model.status).foregroundStyle(Color(hex: "#c9c8ff")).lineLimit(1) }
            }
            .font(.system(size: 11, weight: .semibold))
            .monospacedDigit()
            .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var extras: some View {
        icon("music.note", "音轨") { open(.audio) }
        icon("captions.bubble", "字幕", on: !model.activeSubtitle.isEmpty) { open(.subtitle) }
        icon(model.playMode.symbol, "播放模式") { open(.mode) }
        loopButton
    }

    /// 按一下定 A、再按定 B、第三下取消；长按打开面板
    private var loopButton: some View {
        Text(model.loop.a != nil && !model.loop.active ? "A-?" : "A-B")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(model.loop.a != nil ? Color(hex: "#a9a7ff") : .white)
            .frame(width: 40, height: 40)
            .contentShape(.rect)
            .onTapGesture { model.loopQuick() }
            .onLongPressGesture { open(.loop) }
            .accessibilityLabel("A-B 循环")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.loopQuick() }
    }

    private var moreButton: some View { icon("ellipsis.circle", "更多") { open(.more) } }

    private var wideRow: some View {
        ZStack {
            HStack {
                group { extras }
                Spacer()
                group {
                    trailing
                    moreButton
                }
            }
            transport
        }
    }

    private var tallRows: some View {
        VStack(spacing: 6) {
            transport
            group {
                trailing
                extras
                moreButton
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        if model.qualities.count > 1 {
            Button { open(.quality) } label: {
                Text(model.qualities.first { $0.value == model.quality }?.name ?? "画质")
                    .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    .padding(.horizontal, 6).frame(minHeight: 40).contentShape(.rect)
            }
            .buttonStyle(PressStyle())
        }
        icon("sparkles", "画质增强", on: model.enhance.active) { open(.enhance) }
        if model.episodes.count > 1 { icon("list.bullet", "选集") { open(.playlist) } }
    }

    private var transport: some View {
        HStack(spacing: 6) {
            step("backward.end.fill", "上一集", 20) { model.previous() }.disabled(!model.hasPrev).opacity(model.hasPrev ? 1 : 0.35)
            step("gobackward\(stepSuffix)", "快退", 23) { model.jump(-model.seekStep) }
            Button { model.toggle() } label: {
                Image(systemName: model.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 52, height: 52)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(model.isPlaying ? "暂停" : "播放")
            step("goforward\(stepSuffix)", "快进", 23) { model.jump(model.seekStep) }
            step("forward.end.fill", "下一集", 20) { model.next() }.disabled(!model.hasNext).opacity(model.hasNext ? 1 : 0.35)
        }
    }

    private var stepSuffix: String { [5, 10, 15, 30].contains(Int(model.seekStep)) ? ".\(Int(model.seekStep))" : "" }

    /// 单独放在左侧中间，锁定、解锁在同一个位置
    private func lockButton(_ wide: Bool) -> some View {
        HStack {
            Button {
                locked.toggle()
                controls = true
                scheduleHide()
            } label: {
                Image(systemName: locked ? "lock.fill" : "lock.open")
                    .font(.system(size: 18, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 48, height: 48)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .glassEffect(.regular.interactive(), in: .circle)
            .accessibilityLabel(locked ? "解锁" : "锁定")
            Spacer()
        }
        .padding(.horizontal, wide ? 6 : 16)
    }

    // ---------- 面板：横屏从右边出来，竖屏从底下出来

    private func panelLayer(_ wide: Bool, _ size: CGSize) -> some View {
        ZStack(alignment: wide ? .trailing : .bottom) {
            Color.black.opacity(0.001).ignoresSafeArea().onTapGesture { panel = [] }
            PlayerPanel(model: model, stack: $panel)
                .frame(width: wide ? 320 : nil)
                .frame(maxWidth: wide ? nil : .infinity, maxHeight: wide ? size.height - 12 : size.height * 0.62,
                       alignment: wide ? .trailing : .bottom)
                .padding(.horizontal, wide ? 0 : 10)
                .padding(.vertical, 6)
        }
        .transition(.move(edge: wide ? .trailing : .bottom).combined(with: .opacity))
    }

    // ---------- 小组件

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 0, content: content).padding(.horizontal, 4).glassEffect(.regular.interactive(), in: .capsule)
    }

    private func icon(_ name: String, _ label: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(on ? Color(hex: "#a9a7ff") : .white)
                .frame(width: 40, height: 40)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }

    private func step(_ name: String, _ label: String, _ size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.system(size: size, weight: .medium)).frame(width: 46, height: 48).contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }
}

/// 详情页窗口里的播放器：只有播放 / 暂停、进度条和全屏，其他的进了全屏才有
struct InlinePlayer: View {
    let model: PlayerModel
    @State private var controls = true
    @State private var hud: Hud?
    @State private var scrub: Double?
    @State private var hideTask: Task<Void, Never>?

    private var shown: Bool { controls || scrub != nil }

    var body: some View {
        ZStack {
            SurfaceView(model: model, locked: false, onTap: tap, hud: $hud, scrub: $scrub, dragDown: .constant(0), inline: true)
            SubtitleLayer(model: model, raised: shown ? 48 : 0, preview: false)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom).frame(height: 76)
            }
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(false)
            if model.buffering, hud == nil {
                ProgressView().controlSize(.large).tint(.white).allowsHitTesting(false)
            }
            if let hud { HudView(hud: hud, accent: model.accent, top: 10).allowsHitTesting(false).transition(.blurReplace) }
            if let toast = model.toast, hud == nil { ToastView(text: toast.text, top: 10).id(toast.id).transition(.blurReplace) }
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    button(model.isPlaying ? "pause.fill" : "play.fill", model.isPlaying ? "暂停" : "播放") { model.toggle() }
                    ProgressRow(model: model, scrub: $scrub, small: true)
                    button("arrow.up.left.and.arrow.down.right", "全屏") { model.setFullscreen(true) }
                }
                .padding(.horizontal, 4)
            }
            .opacity(shown ? 1 : 0)
            .allowsHitTesting(shown)
            .simultaneousGesture(TapGesture().onEnded { scheduleHide() })
            if model.pictureInPicture {
                Color.black
                Label("正在小窗播放", systemImage: "pip").font(.subheadline.weight(.medium)).opacity(0.8)
            }
        }
        .environment(\.colorScheme, .dark)
        .foregroundStyle(.white)
        .tint(model.accent)
        .animation(.smooth(duration: 0.22), value: shown)
        .animation(.snappy(duration: 0.18), value: hud?.kind)
        .animation(.snappy(duration: 0.2), value: model.toast)
        .onAppear(perform: scheduleHide)
        .onChange(of: model.isPlaying) { _, playing in
            if !playing { controls = true }
            scheduleHide()
        }
        .onChange(of: shown, initial: true) { model.controlsVisible = shown }
        .onChange(of: scrub) { _, value in
            model.loadThumbnail(at: value)
            if value == nil { scheduleHide() }
        }
    }

    private func button(_ name: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 17, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }

    private func tap() {
        controls.toggle()
        scheduleHide()
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard controls, model.isPlaying else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled, scrub == nil { controls = false }
        }
    }
}

struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.86 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.spring(duration: 0.3, bounce: 0.4), value: configuration.isPressed)
    }
}

// ---------- 进度条

private struct ProgressRow: View {
    let model: PlayerModel
    @Binding var scrub: Double?
    /// 窗口里的，预览图也小一些
    var small = false
    @GestureState private var dragging = false

    var body: some View {
        let shown = scrub ?? model.time
        HStack(spacing: 12) {
            Text(clock(shown))
            GeometryReader { geo in track(shown, geo.size.width) }.frame(height: 32)
            Text(clock(model.duration))
        }
        .font(.system(size: small ? 12 : 13, weight: .semibold))
        .monospacedDigit()
    }

    private func track(_ shown: Double, _ width: CGFloat) -> some View {
        let total = model.duration
        let ratio: CGFloat = total > 0 ? CGFloat(min(1, max(0, shown / total))) : 0
        let buffer: CGFloat = total > 0 ? CGFloat(min(1, max(0, model.bufferedEnd / total))) : 0
        let height: CGFloat = scrub == nil ? 5 : 9
        let knob: CGFloat = scrub == nil ? 15 : 24
        return ZStack(alignment: .leading) {
            Capsule().fill(.white.opacity(0.25)).frame(height: height)
            Capsule().fill(.white.opacity(0.35)).frame(width: width * buffer, height: height)
            Capsule().fill(model.accent).frame(width: max(height, width * ratio), height: height)
            if total > 0, let a = model.loop.a {
                // A-B 区间；只定了 A 就只画一条线
                let from = width * CGFloat(min(1, a / total))
                let to = model.loop.b.map { width * CGFloat(min(1, $0 / total)) } ?? from
                Capsule().fill(Color(hex: "#4ade80")).frame(width: max(3, to - from), height: height + 4).offset(x: from)
            }
            ForEach(model.skipMarks, id: \.self) { mark in
                Capsule().fill(Color(hex: "#fbbf24")).frame(width: 3, height: height + 6).offset(x: width * CGFloat(mark) - 1.5)
            }
            Circle().fill(.white).frame(width: knob, height: knob)
                .shadow(color: .black.opacity(0.35), radius: 3)
                .offset(x: width * ratio - knob / 2)
        }
        .frame(width: width, height: 32, alignment: .leading)
        .contentShape(.rect)
        .animation(.spring(duration: 0.28), value: scrub == nil)
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($dragging) { _, state, _ in state = true }
                .onChanged { scrub = Double(max(0, min(1, $0.location.x / max(1, width)))) * total }
                .onEnded {
                    model.seek(Double(max(0, min(1, $0.location.x / max(1, width)))) * total)
                    scrub = nil
                }
        )
        // 被页面滚动等打断时没有 onEnded：不跳，收起预览图
        .onChange(of: dragging) { _, on in
            if !on { scrub = nil }
        }
        .disabled(total <= 0)
        .overlay(alignment: .bottomLeading) {
            if scrub != nil { preview(shown, width * ratio, width) }
        }
    }

    private func previewSize(_ image: UIImage?) -> CGSize {
        guard let image, image.size.width > 0, image.size.height > 0 else { return CGSize(width: 76, height: 0) }
        let ratio = image.size.width / image.size.height
        let long: CGFloat = small ? 150 : 190, tall: CGFloat = small ? 112 : 150
        return ratio >= 1 ? CGSize(width: long, height: long / ratio) : CGSize(width: tall * ratio, height: tall)
    }

    private func preview(_ time: Double, _ x: CGFloat, _ width: CGFloat) -> some View {
        let image = model.thumbnail
        let size = previewSize(image)
        return VStack(spacing: 6) {
            if let image {
                Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                    .clipShape(.rect(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.25)))
            }
            Text(clock(time)).font(.system(size: 15, weight: .bold)).monospacedDigit().shadow(color: .black, radius: 3)
        }
        .frame(width: size.width)
        .offset(x: max(0, min(width - size.width, x - size.width / 2)), y: -34)
        .allowsHitTesting(false)
    }
}

// ---------- 普通字幕（特效字幕在 AssRenderer）

/// 小窗里的字幕，大小跟着小窗走
struct PipCaptionView: View {
    let model: PlayerModel

    var body: some View {
        GeometryReader { geo in
            let style = model.subtitleStyle
            let text = model.pipSubtitle
            if !text.isEmpty {
                VStack {
                    Spacer(minLength: 0)
                    SubtitleText(text: text, style: style, size: max(10, geo.size.height * 0.07) * CGFloat(style.scale / 100))
                        .padding(.horizontal, 8)
                        .padding(.bottom, geo.size.height * 0.05)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

private struct SubtitleLayer: View {
    let model: PlayerModel
    let raised: CGFloat
    let preview: Bool

    var body: some View {
        GeometryReader { geo in
            let style = model.subtitleStyle
            let text = model.subtitleText.isEmpty && preview ? "字幕预览 Subtitle" : model.subtitleText
            if !text.isEmpty {
                let base: CGFloat = max(15, min(48, geo.size.width * 0.0125 + 9.5))
                let size: CGFloat = base * CGFloat(style.scale / 100)
                let bottom: CGFloat = geo.size.height * CGFloat(style.position / 100)
                VStack {
                    Spacer(minLength: 0)
                    SubtitleText(text: text, style: style, size: size)
                        .padding(.horizontal, 40)
                        .padding(.bottom, max(bottom, raised))
                }
                .frame(maxWidth: .infinity)
                .animation(.smooth(duration: 0.25), value: raised)
            }
        }
        .allowsHitTesting(false)
    }
}

struct SubtitleText: View {
    let text: String
    let style: SubtitleStyle
    let size: CGFloat

    static let serif = "STSongti-SC-Regular"
    static let kai = "STKaitiSC-Regular"

    private var font: Font {
        let weight: Font.Weight = style.bold ? .bold : .medium
        switch style.font {
        case "serif": return .custom(Self.serif, fixedSize: size).weight(weight)
        case "kai": return .custom(Self.kai, fixedSize: size).weight(weight)
        default: return .system(size: size, weight: weight)
        }
    }

    var body: some View {
        let label = Text(text).font(font).multilineTextAlignment(.center)
        let width: CGFloat = style.edge == "thin" ? size * 0.05 : style.edge == "thick" ? size * 0.1 : 0
        ZStack {
            if width > 0 {
                // SwiftUI 的文字没有描边：往四周各画一遍黑的
                ForEach(0..<12, id: \.self) { i in
                    let angle = Double(i) / 12 * 2 * .pi
                    label.foregroundStyle(.black).offset(x: cos(angle) * width, y: sin(angle) * width)
                }
            }
            label.foregroundStyle(Color(hex: style.color))
        }
        .shadow(color: .black.opacity(style.edge == "shadow" ? 0.9 : 0), radius: 1.5, y: 1)
        .shadow(color: .black.opacity(style.edge == "shadow" ? 0.7 : 0), radius: 3)
        .padding(.horizontal, 8)
        .padding(.vertical, 2)
        .background(.black.opacity(style.background / 100), in: .rect(cornerRadius: 6, style: .continuous))
    }
}

// ---------- 提示

enum Hud: Equatable {
    case seek(Double, Double, Double)
    case press(Float, [Float])
    case brightness(Double)
    case volume(Double)
    case skip(Double)

    /// 同一种提示只换数字，不重新进场
    var kind: Int {
        switch self {
        case .seek: 0
        case .press: 1
        case .brightness: 2
        case .volume: 3
        case .skip: 4
        }
    }
}

private struct HudView: View {
    let hud: Hud
    let accent: Color
    var top: CGFloat = 72

    var body: some View {
        VStack {
            content
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: .rect(cornerRadius: 22, style: .continuous))
            Spacer()
        }
        .padding(.top, top)
    }

    @ViewBuilder private var content: some View {
        switch hud {
        case let .seek(t, total, delta):
            VStack(spacing: 2) {
                Text("\(clock(t)) / \(clock(total))").font(.title3.weight(.semibold))
                Text((delta >= 0 ? "+" : "-") + clock(abs(delta))).font(.subheadline).opacity(0.75)
            }
            .monospacedDigit()
        case let .press(rate, rates):
            VStack(spacing: 8) {
                Label("\(rateLabel(rate)) 倍速播放中", systemImage: "forward.fill").font(.headline)
                HStack(spacing: 6) {
                    ForEach(rates, id: \.self) { value in
                        Text(rateLabel(value))
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 46, height: 26)
                            .background(value == rate ? accent : Color.white.opacity(0.12), in: .capsule)
                    }
                }
            }
        case let .skip(value):
            Label("\(Int(abs(value))) 秒", systemImage: value > 0 ? "forward.fill" : "backward.fill").font(.headline)
        case let .brightness(value): level("sun.max.fill", value)
        case let .volume(value): level(value <= 0.001 ? "speaker.slash.fill" : value < 0.5 ? "speaker.wave.1.fill" : "speaker.wave.3.fill", value)
        }
    }

    private func level(_ symbol: String, _ value: Double) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).frame(width: 26)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(.white).frame(width: 130 * min(1, max(0, value)))
            }
            .frame(width: 130, height: 6)
            Text("\(Int((value * 100).rounded()))").monospacedDigit().frame(width: 34, alignment: .trailing)
        }
        .font(.headline)
    }
}

private struct ToastView: View {
    let text: String
    var top: CGFloat = 72

    var body: some View {
        VStack {
            Text(text).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .glassEffect(.regular, in: .capsule)
            Spacer()
        }
        .padding(.top, top)
        .allowsHitTesting(false)
    }
}

private struct BatteryView: View {
    @State private var level: Float = -1
    @State private var charging = false

    var body: some View {
        HStack(spacing: 4) {
            if level >= 0 {
                Text("\(Int((level * 100).rounded()))%")
                Image(systemName: charging ? "battery.100percent.bolt" : symbol)
                    .foregroundStyle(charging ? .green : level < 0.2 ? .red : .white)
            }
        }
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            read()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in read() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in read() }
    }

    private var symbol: String {
        let step = level > 0.87 ? 100 : level > 0.62 ? 75 : level > 0.37 ? 50 : level > 0.1 ? 25 : 0
        return "battery.\(step)percent"
    }

    private func read() {
        level = UIDevice.current.batteryLevel
        charging = [.charging, .full].contains(UIDevice.current.batteryState)
    }
}

private struct RoutePicker: UIViewRepresentable {
    let accent: Color

    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = UIColor(accent)
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}
