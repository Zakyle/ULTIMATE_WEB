import SwiftUI
import UniformTypeIdentifiers

enum PanelPage: String {
    case more, speed, playlist, quality, mode, loop, skip, enhance, picture, subtitle, subtitleStyle, audio, sleep, info, settings

    var title: String {
        switch self {
        case .more: "更多"
        case .speed: "倍速"
        case .playlist: "选集"
        case .quality: "画质"
        case .mode: "播放模式"
        case .loop: "A-B 循环"
        case .skip: "片头片尾"
        case .enhance: "画质增强"
        case .picture: "画面"
        case .subtitle: "字幕"
        case .subtitleStyle: "字幕设置"
        case .audio: "音轨"
        case .sleep: "定时关闭"
        case .info: "视频信息"
        case .settings: "更多设置"
        }
    }
}

/// 播放器里的设置面板，内容和文字跟网页的 PlayerPanel.vue 一致。
struct PlayerPanel: View {
    @Bindable var model: PlayerModel
    @Binding var stack: [PanelPage]
    @State private var importing = false

    private var page: PanelPage { stack.last ?? .more }

    var body: some View {
        VStack(spacing: 0) {
            header
            ViewThatFits(in: .vertical) {
                content
                ScrollViewReader { reader in
                    ScrollView { content }
                        .scrollIndicators(.hidden)
                        .onAppear { if page == .playlist { reader.scrollTo(model.currentEpisode, anchor: .center) } }
                }
            }
            .id(page)
            .transition(.push(from: .trailing))
        }
        .padding(10)
        .clipShape(.rect(cornerRadius: 30, style: .continuous))
        .glassEffect(.regular.tint(.black.opacity(0.45)), in: .rect(cornerRadius: 30, style: .continuous))
        .animation(.smooth(duration: 0.23), value: page)
        .sensoryFeedback(.selection, trigger: stack)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .text]) { result in
            if case let .success(url) = result { model.addSubtitleFile(url) }
        }
    }

    private var header: some View {
        HStack(spacing: 4) {
            if stack.count > 1 {
                Button { stack.removeLast() } label: {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold)).frame(width: 36, height: 36).contentShape(.rect)
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel("返回")
            }
            Text(page.title).font(.system(size: 17, weight: .bold)).padding(.leading, stack.count > 1 ? 0 : 10)
            Spacer()
            Button { stack = [] } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 32, height: 32)
                    .background(.white.opacity(0.12), in: .circle)
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("关闭")
        }
        .padding(.bottom, 6)
    }

    private func go(_ next: PanelPage) { stack.append(next) }

    private var content: some View {
        VStack(alignment: .leading, spacing: 2) {
            switch page {
            case .more: more
            case .speed: speed
            case .playlist: playlist
            case .quality: quality
            case .mode: mode
            case .loop: loop
            case .skip: skip
            case .enhance: enhance
            case .picture: picture
            case .subtitle: subtitle
            case .subtitleStyle: subtitleStyle
            case .audio: audio
            case .sleep: sleep
            case .info: info
            case .settings: settings
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.bottom, 4)
    }

    // ---------- 各页

    @ViewBuilder private var more: some View {
        let subtitleName = model.subtitles.first { $0.id == model.activeSubtitle }?.label ?? "关"
        link("info.circle", "视频信息", model.chips.prefix(2).joined(separator: " · ")) { go(.info) }
        link(model.playMode.symbol, "播放模式", model.playMode.label) { go(.mode) }
        link("repeat", "A-B 循环", model.loopSummary) { go(.loop) }
        link("forward.end", "片头片尾", model.skip.enabled && model.skip.intro + model.skip.outro > 0 ? "已开启" : "") { go(.skip) }
        link("sparkles", "画质增强", model.enhance.active ? "已开启" : "") { go(.enhance) }
        link("photo", "画面", model.aspect.label) { go(.picture) }
        link("captions.bubble", "字幕", subtitleName) { go(.subtitle) }
        link("music.note", "音轨", model.audioTracks.isEmpty ? "" : "\(model.audioTracks.count) 条") { go(.audio) }
        link("timer", "定时关闭", model.sleep == .episode ? "播完这集" : model.sleepRemaining) { go(.sleep) }
        link("gearshape", "更多设置", "") { go(.settings) }
    }

    @ViewBuilder private var speed: some View {
        let rates = ([0.5, 0.75, 1, 1.25, 1.5, 2, 3, 4] as [Float]).filter { $0 <= model.maxRate }
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(rates, id: \.self) { value in
                chip(rateLabel(value), on: value == model.rate, wide: true) { model.setRate(value) }
            }
        }
        .padding(.horizontal, 8)
        note("长按画面临时倍速，按住左右移动换倍数")
        if model.maxRate < 3 { note("这个视频的格式最高 2 倍速，再快画面和字幕会乱") }
    }

    private var playlist: some View {
        VStack(spacing: 6) {
            ForEach(model.episodes) { episode in
                let on = episode.index == model.currentEpisode
                Button { model.selectEpisode(episode) } label: {
                    HStack(spacing: 12) {
                        Text(episode.label).font(.system(size: 15, weight: .bold)).monospacedDigit().frame(minWidth: 30)
                        Text(episode.name).font(.system(size: 14)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        if on { Image(systemName: "waveform").symbolEffect(.variableColor, isActive: model.isPlaying) }
                    }
                    .padding(12)
                    .background(on ? model.accent.opacity(0.4) : Color.white.opacity(0.07), in: .rect(cornerRadius: 16, style: .continuous))
                    .contentShape(.rect)
                }
                .buttonStyle(RowStyle())
                .id(episode.index)
            }
        }
    }

    private var quality: some View {
        ForEach(model.qualities) { item in
            option(item.name, on: item.value == model.quality) { model.setQuality(item) }
        }
    }

    private var mode: some View {
        ForEach(PlayMode.allCases) { item in
            option(item.label, item.detail, on: item == model.playMode) { model.setPlayMode(item) }
        }
    }

    @ViewBuilder private var loop: some View {
        HStack {
            Text(model.loop.active ? "正在循环" : model.loop.a != nil ? "已定 A 点" : "未设置")
            Spacer()
            Text(model.loopSummary.isEmpty ? "—" : model.loopSummary).fontWeight(.semibold).monospacedDigit()
        }
        .font(.system(size: 15))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        chips {
            chip("当前位置设为 A") { model.markA() }
            chip("当前位置设为 B") { model.markB() }
            if model.loop.a != nil {
                chip("跳到 A") { model.jumpToA() }
                chip("取消循环") { model.clearLoop() }
            }
        }
        if model.loop.a != nil { nudges("微调 A 点") { model.nudgeA($0) } }
        if model.loop.b != nil { nudges("微调 B 点") { model.nudgeB($0) } }
        section("循环次数")
        chips {
            ForEach([0, 3, 5, 10], id: \.self) { value in
                chip(value == 0 ? "一直" : "\(value) 遍", on: value == model.loopTimes) { model.setLoopTimes(value) }
            }
        }
        section("回到 A 点前停顿")
        chips {
            ForEach([0, 1, 2, 3], id: \.self) { value in
                chip(value == 0 ? "不停" : "\(value) 秒", on: Double(value) == model.loopPause) { model.setLoopPause(Double(value)) }
            }
        }
        section("练习速度")
        chips {
            ForEach([0.5, 0.75, 1, 1.25] as [Float], id: \.self) { value in
                chip(rateLabel(value), on: value == model.rate) { model.setRate(value) }
            }
        }
        note("底部的「A-B」按钮：按一次定 A 点，再按一次定 B 点开始循环，第三次取消；长按打开这里。换集后自动清掉。")
    }

    @ViewBuilder private func nudges(_ label: String, move: @escaping (Double) -> Void) -> some View {
        section(label)
        chips {
            ForEach([-1, -0.1, 0.1, 1], id: \.self) { value in
                chip((value > 0 ? "+" : "−") + (abs(value) < 1 ? "0.1" : "1") + " 秒") { move(value) }
            }
        }
    }

    @ViewBuilder private var skip: some View {
        toggle("跳过片头片尾", "对这个视频的所有分集生效，进度条上会标出位置",
               Binding(get: { model.skip.enabled }, set: { value in model.setSkip { $0.enabled = value } }))
        skipPart("片头", \.intro, "当前位置设为片头结束") {
            let t = model.time.rounded(.down)
            model.setSkip { $0.intro = t }
            model.flash("片头：\(clock(t))")
        }
        skipPart("片尾", \.outro, "从当前位置开始算片尾") {
            let t = max(0, model.duration - model.time).rounded(.up)
            model.setSkip { $0.outro = t }
            model.flash("片尾：最后 \(clock(t))")
        }
        note("片头：从开头跳到这里；片尾：剩这么多时直接按「播放完」处理（连播下一集）。")
    }

    @ViewBuilder private func skipPart(_ label: String, _ path: WritableKeyPath<SkipRange, Double>, _ markLabel: String,
                                       mark: @escaping () -> Void) -> some View {
        let value = model.skip[keyPath: path]
        HStack {
            Text(label)
            Spacer()
            Text(value > 0 ? clock(value) : "未设置").fontWeight(.semibold).monospacedDigit()
        }
        .font(.system(size: 15))
        .padding(.horizontal, 10)
        .padding(.top, 10)
        chips {
            chip("-5 秒") { model.setSkip { $0[keyPath: path] -= 5 } }
            chip("+5 秒") { model.setSkip { $0[keyPath: path] += 5 } }
            chip(markLabel, on: true, action: mark)
            if value > 0 { chip("清除") { model.setSkip { $0[keyPath: path] = 0 } } }
        }
    }

    @ViewBuilder private var enhance: some View {
        toggle("开启画质增强", "只对这个视频，下次打开还是这样；新视频默认开不开在「更多设置」里选", $model.enhance.on)
        section("插帧")
        chips {
            ForEach(SmoothMode.allCases) { item in
                chip(item.label, on: model.enhance.on ? item == model.enhance.smooth : item == .off) { model.changeEnhance(on: item != .off) { $0.smooth = item } }
            }
        }
        .disabled(!InterpolationStage.supported)
        note(InterpolationStage.supported ? "用神经网络引擎补出中间画面，动作更流畅。发热时会自动降档。" : "这台设备不支持插帧。")
        toggle("超分", "低清视频用 AI 放大，高清视频放大到屏幕分辨率并适度锐化",
               Binding(get: { model.enhance.on && model.enhance.upscale }, set: { v in model.changeEnhance(on: v) { $0.upscale = v } }))
        section("HDR")
        chips {
            ForEach(HdrMode.allCases) { item in
                chip(item.label, on: model.enhance.on ? item == model.enhance.hdr : item == .off) { model.changeEnhance(on: item != .off) { $0.hdr = item } }
            }
        }
        note("把普通视频的高光提亮，肤色和暗部基本不变。")
        if !model.status.isEmpty {
            section("当前状态")
            Text(model.status).font(.system(size: 14)).monospacedDigit().padding(.horizontal, 10)
        }
    }

    @ViewBuilder private var picture: some View {
        section("画面比例")
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(Aspect.allCases) { item in
                chip(item.label, on: item == model.aspect, wide: true) { model.setAspect(item) }
            }
        }
        .padding(.horizontal, 8)
        section("旋转 / 镜像")
        chips {
            chip("向左转") { model.rotatePicture(-90) }
            chip("向右转") { model.rotatePicture(90) }
            chip("左右镜像", on: model.mirror) { model.toggleMirror() }
            if model.rotation != 0 || model.mirror { chip("复原") { model.resetPicture() } }
        }
    }

    @ViewBuilder private var subtitle: some View {
        option("关闭字幕", on: model.activeSubtitle.isEmpty) { model.selectSubtitle("") }
        ForEach(model.subtitles) { item in
            option(item.label, item.id == model.loadingSubtitle ? "正在读取字幕，大文件要等一会儿…" : item.detail,
                   on: item.id == model.activeSubtitle) { model.selectSubtitle(item.id) }
                .disabled(item.disabled)
                .opacity(item.disabled ? 0.5 : 1)
        }
        link("doc", "打开手机里的字幕文件…", "", chevron: false) { importing = true }
        link("slider.horizontal.3", "字幕设置", "\(Int(model.subtitleStyle.scale))%") { go(.subtitleStyle) }
        if !model.activeSubtitle.isEmpty {
            section("字幕时间　\(model.subtitleOffset > 0 ? "+" : "")\(String(format: "%.1f", model.subtitleOffset)) 秒")
            chips {
                chip("提前 0.5 秒") { model.setSubtitleOffset(model.subtitleOffset - 0.5) }
                chip("延后 0.5 秒") { model.setSubtitleOffset(model.subtitleOffset + 0.5) }
                if model.subtitleOffset != 0 { chip("归零") { model.setSubtitleOffset(0) } }
            }
        }
        if model.subtitles.isEmpty {
            note("这个视频没有可选的字幕（印在画面上的字幕关不掉，也不会列在这里）。把 .srt / .ass / .vtt 字幕放在视频同目录、文件名和视频一样（可以带 .chs 之类的后缀），这里会自动列出来。")
        }
    }

    @ViewBuilder private var subtitleStyle: some View {
        let style = model.subtitleStyle
        toggle("显示特效", "ASS 字幕按原来的字体、位置和动画显示；关掉就用下面的样式", styleBinding(\.effects))
        slider("字号", styleBinding(\.scale), 50...220, 5)
        slider("离底部距离", styleBinding(\.position), 0...85, 1)
        section("文字颜色")
        chips {
            ForEach(SubtitleStyle.colors, id: \.0) { value, label in
                chip(label, on: style.color == value, dot: Color(hex: value)) { model.setSubtitleStyle { $0.color = value } }
            }
        }
        section("描边")
        chips {
            ForEach(SubtitleStyle.edges, id: \.0) { value, label in
                chip(label, on: style.edge == value) { model.setSubtitleStyle { $0.edge = value } }
            }
        }
        slider("背景不透明度", styleBinding(\.background), 0...100, 5)
        if !fonts.isEmpty {
            section("字体")
            chips {
                ForEach([("default", "默认")] + fonts, id: \.0) { value, label in
                    chip(label, on: style.font == value) { model.setSubtitleStyle { $0.font = value } }
                }
            }
        }
        toggle("粗体", "", styleBinding(\.bold))
        toggle("自动显示字幕", "视频带字幕时自动打开；某个视频手动关过就不再自动打开", styleBinding(\.auto))
        section("首选语言")
        chips {
            ForEach(SubtitleStyle.languages, id: \.0) { value, label in
                chip(label, on: style.language == value) { model.setSubtitleStyle { $0.language = value } }
            }
        }
        chips { chip("恢复默认") { model.setSubtitleStyle { $0 = SubtitleStyle() } } }
    }

    /// 手机上有才列出来
    private var fonts: [(String, String)] {
        [("serif", "宋体", SubtitleText.serif), ("kai", "楷体", SubtitleText.kai)]
            .filter { UIFont(name: $0.2, size: 12) != nil }
            .map { ($0.0, $0.1) }
    }

    private func styleBinding<Value>(_ path: WritableKeyPath<SubtitleStyle, Value>) -> Binding<Value> {
        Binding(get: { model.subtitleStyle[keyPath: path] }, set: { value in model.setSubtitleStyle { $0[keyPath: path] = value } })
    }

    @ViewBuilder private var audio: some View {
        if model.audioTracks.isEmpty {
            ForEach(Array(model.details.audio.enumerated()), id: \.offset) { _, label in
                Text(label).font(.system(size: 15)).padding(10)
            }
            note("这个视频只有一条音轨。")
        } else {
            ForEach(model.audioTracks) { track in
                option(track.label, track.detail, on: track.id == model.activeAudio) { model.selectAudio(track) }
            }
        }
    }

    private var sleep: some View {
        ForEach(SleepMode.all) { item in
            let on = item == model.sleep
            option(item.label, on && !model.sleepRemaining.isEmpty ? "剩 \(model.sleepRemaining)" : "", on: on) { model.setSleep(item) }
        }
    }

    private var info: some View {
        Grid(alignment: .topLeading, horizontalSpacing: 16, verticalSpacing: 10) {
            ForEach(infoRows, id: \.0) { label, value in
                GridRow {
                    Text(label).foregroundStyle(.white.opacity(0.55)).fixedSize()
                    Text(value).monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.system(size: 14))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var infoRows: [(String, String)] {
        let d = model.details
        var rows: [(String, String)] = []
        if !d.fileName.isEmpty { rows.append(("文件", d.fileName)) }
        if d.fileSize > 0 { rows.append(("大小", ByteCountFormatter.string(fromByteCount: Int64(d.fileSize), countStyle: .binary))) }
        if !d.container.isEmpty { rows.append(("封装", d.container.uppercased())) }
        rows.append(("时长", clock(model.duration)))
        if !d.codec.isEmpty { rows.append(("视频编码", d.codec.uppercased() + (d.hdr ? " · HDR" : ""))) }
        if d.width > 0 { rows.append(("分辨率", "\(d.width) × \(d.height)")) }
        if d.fps > 0 { rows.append(("帧率", d.fps.formatted(.number.precision(.fractionLength(0...3))) + " fps")) }
        if d.kbps > 0 { rows.append(("码率", "\(d.kbps) kbps")) }
        for (i, label) in d.audio.enumerated() { rows.append(("音轨 \(i + 1)", label)) }
        rows.append(("已缓冲", String(format: "%.1f 秒", max(0, model.bufferedEnd - model.time))))
        rows.append(("播放内核", model.kernelName))
        return rows
    }

    @ViewBuilder private var settings: some View {
        toggle("默认开启画质增强", "新打开的视频自动开启；在视频里开关过的，按那个视频上次的来",
               Binding(get: { model.enhanceByDefault }, set: { model.setEnhanceByDefault($0) }))
        toggle("进度条预览图", "拖动进度条时显示画面", Binding(get: { model.hoverPreview }, set: { model.setHoverPreview($0) }))
        toggle("显示视频参数", "左下角显示编码、分辨率、帧率、码率", Binding(get: { model.showInfo }, set: { model.setShowInfo($0) }))
        toggle("滑动手势", "左侧调亮度、右侧调音量，左右滑拖进度", Binding(get: { model.gestures }, set: { model.setGestures($0) }))
        section("长按倍速（默认倍数）")
        chips {
            ForEach(SurfaceView.pressRates, id: \.self) { value in
                chip(rateLabel(value), on: value == model.pressRate) { model.setPressRate(value) }
            }
        }
        section("快进 / 快退步长")
        chips {
            ForEach([5, 10, 15, 30], id: \.self) { value in
                chip("\(value) 秒", on: Double(value) == model.seekStep) { model.setSeekStep(Double(value)) }
            }
        }
    }

    // ---------- 小组件

    private func link(_ symbol: String, _ label: String, _ value: String, chevron: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 24)
                Text(label).font(.system(size: 15)).fixedSize()
                Spacer(minLength: 8)
                Text(value).font(.system(size: 14)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
                if chevron { Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(.white.opacity(0.4)) }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 40)
            .contentShape(.rect)
        }
        .buttonStyle(RowStyle())
    }

    private func option(_ label: String, _ detail: String = "", on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).font(.system(size: 15, weight: on ? .semibold : .regular))
                    if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)) }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 8)
                if on { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Color(hex: "#a9a7ff")) }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(minHeight: 40)
            .contentShape(.rect)
        }
        .buttonStyle(RowStyle())
    }

    private func toggle(_ label: String, _ detail: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 2) {
                Text(label).font(.system(size: 15))
                if !detail.isEmpty { Text(detail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.55)) }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(minHeight: 40)
    }

    private func slider(_ label: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(label)
                Spacer()
                Text("\(Int(value.wrappedValue))%").fontWeight(.semibold).monospacedDigit()
            }
            .font(.system(size: 15))
            Slider(value: value, in: range, step: step)
        }
        .padding(10)
    }

    private func section(_ label: String) -> some View {
        Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.6))
            .padding(.horizontal, 10).padding(.top, 12).padding(.bottom, 4)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).lineSpacing(3).foregroundStyle(.white.opacity(0.55))
            .padding(.horizontal, 10).padding(.vertical, 6)
    }

    private func chips<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        Flow().callAsFunction(content).padding(.horizontal, 8).padding(.vertical, 4)
    }

    private func chip(_ label: String, on: Bool = false, wide: Bool = false, dot: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let dot { Circle().fill(dot).frame(width: 11, height: 11) }
                Text(label).font(.system(size: 14, weight: on ? .semibold : .regular)).lineLimit(1)
            }
            .padding(.horizontal, wide ? 4 : 14)
            .frame(minHeight: 34)
            .frame(maxWidth: wide ? .infinity : nil)
            .background(on ? model.accent.opacity(0.45) : Color.white.opacity(0.1), in: .capsule)
            .overlay(Capsule().strokeBorder(on ? model.accent : Color.clear))
            .contentShape(.capsule)
        }
        .buttonStyle(PressStyle())
    }
}

struct RowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(Color.white.opacity(configuration.isPressed ? 0.12 : 0), in: .rect(cornerRadius: 16, style: .continuous))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.smooth(duration: 0.18), value: configuration.isPressed)
    }
}

/// 一行放不下自动换行
struct Flow: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, point) in zip(subviews, arrange(subviews, bounds.width).points) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y), proposal: .unspecified)
        }
    }

    private func arrange(_ subviews: Subviews, _ width: CGFloat) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += row + spacing
                row = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: widest, height: y + row))
    }
}
