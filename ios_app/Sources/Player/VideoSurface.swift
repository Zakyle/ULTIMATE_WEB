import AVFoundation
import CoreImage
import UIKit

enum SmoothMode: String, CaseIterable, Identifiable {
    case off, fps60, fps120
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: "关"
        case .fps60: "60 帧"
        case .fps120: "120 帧"
        }
    }
    var target: Double { self == .fps120 ? 120 : 60 }
}

enum HdrMode: String, CaseIterable, Identifiable {
    case off, soft, standard, vivid
    var id: String { rawValue }
    var label: String {
        switch self {
        case .off: "关"
        case .soft: "柔和"
        case .standard: "标准"
        case .vivid: "强烈"
        }
    }
    /// 高光最亮到普通白色的几倍、加深色彩的程度
    var look: (peak: Float, saturation: Float) {
        switch self {
        case .off: (1, 0)
        case .soft: (1.8, 0.06)
        case .standard: (2.8, 0.12)
        case .vivid: (4.2, 0.2)
        }
    }
}

struct EnhanceSettings: Equatable {
    var smooth = SmoothMode.off
    var upscale = false
    var hdr = HdrMode.off
    /// 总开关；关着时上面几项保留，下次打开还是这样
    var on = true
    var chosen: Bool { smooth != .off || upscale || hdr != .off }
    var active: Bool { on && chosen }

    static func load() -> EnhanceSettings {
        let d = UserDefaults.standard
        return EnhanceSettings(smooth: SmoothMode(rawValue: d.string(forKey: "smooth") ?? "") ?? .off,
                               upscale: d.bool(forKey: "upscale"),
                               hdr: HdrMode(rawValue: d.string(forKey: "hdr") ?? "") ?? .off)
    }

    func save() {
        let d = UserDefaults.standard
        d.set(smooth.rawValue, forKey: "smooth")
        d.set(upscale, forKey: "upscale")
        d.set(hdr.rawValue, forKey: "hdr")
    }
}

struct SourceInfo: Equatable {
    var width = 0
    var height = 0
    var fps = 0.0
    /// 视频自带的旋转：顺时针几个 90°
    var turns = 0
    var isHDR = false
    /// 这台手机放得出画面
    var decodable = true
}

/// 播放器画面。没开画质增强时直接用系统图层（最省电，也给画中画用）；
/// 开了之后在上面盖一层 Metal：提前取帧 → 超分 → 插帧 → 按时间显示。
final class VideoSurface: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }

    private let metalView = MetalView()
    private let renderer = MetalRenderer()
    private var link: CADisplayLink?

    var settings = EnhanceSettings() {
        didSet {
            guard settings != oldValue else { return }
            downgrade = 0
            note = ""
            rebuild()
        }
    }
    var source = SourceInfo() { didSet { if source != oldValue { rebuild() } } }
    var gravity = AVLayerVideoGravity.resizeAspect {
        didSet {
            playerLayer.videoGravity = gravity
            needsRedraw = true
        }
    }
    /// 显示给用户看的状态，每秒一次
    var onStatus: ((String) -> Void)?

    /// 后台播放：只放声音，画面先断开
    var suspended = false {
        didSet {
            guard suspended != oldValue else { return }
            playerLayer.player = pictureView == nil && !suspended ? player : nil
            rebuild()
        }
    }

    private weak var player: AVPlayer?
    private var pictureView: UIView?
    private var output: AVPlayerItemVideoOutput?
    private var pipeline: FramePipeline?
    private var pipelineKey = ""
    private var queue: [VideoFrame] = []
    private var lastDrawn = -1.0
    private var lastPulled = -1.0
    private var needsRedraw = true
    /// 处理得慢时画面整体往后挪的时间
    private var delay = 0.0
    private var estimatedFps = 0.0
    private var dropped = 0
    private var downgrade = 0
    private var drawnCount = 0
    private var statusAt = 0.0
    private var note = ""

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        playerLayer.videoGravity = .resizeAspect
        metalView.isHidden = true
        metalView.isUserInteractionEnabled = false
        if let renderer {
            metalView.metalLayer.device = renderer.device
            metalView.metalLayer.pixelFormat = MetalRenderer.format
            metalView.metalLayer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
            metalView.metalLayer.isOpaque = true
        }
        addSubview(metalView)
        NotificationCenter.default.addObserver(self, selector: #selector(thermalChanged),
                                               name: ProcessInfo.thermalStateDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    private var screen: UIScreen? { window?.windowScene?.screen }

    override func layoutSubviews() {
        super.layoutSubviews()
        metalView.frame = bounds
        pictureView?.frame = bounds
        let scale = traitCollection.displayScale
        metalView.metalLayer.contentsScale = scale
        metalView.metalLayer.drawableSize = CGSize(width: max(1, bounds.width * scale), height: max(1, bounds.height * scale))
        needsRedraw = true
    }

    /// 换了视频时调用，之后再设置 source。view：播放内核自带的画面，没有就用系统图层。
    func attach(_ player: AVPlayer?, view: UIView?) {
        // 播放器和画面都没换、只是换了视频：别拆下来再装，小窗正接着它，拆一下会黑
        detach(keepPicture: player === self.player && view === pictureView)
        self.player = player
        let shown = view == nil && !suspended ? player : nil
        if playerLayer.player !== shown { playerLayer.player = shown }
        pictureView = view
        if let view, view.superview !== self {
            view.isUserInteractionEnabled = false
            view.frame = bounds
            insertSubview(view, belowSubview: metalView)
        }
        output = AVPlayerItemVideoOutput(pixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
            kCVPixelBufferMetalCompatibilityKey as String: true,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
        ])
        estimatedFps = 0
        downgrade = 0
        note = ""
        lastPulled = -1
        source = SourceInfo()
        flush()
        rebuild()
    }

    func detach(keepPicture: Bool = false) {
        link?.invalidate()
        link = nil
        if let output { player?.currentItem?.remove(output) }
        if !keepPicture {
            player = nil
            playerLayer.player = nil
            pictureView?.removeFromSuperview()
            pictureView = nil
        }
        output = nil
        pipeline = nil
        pipelineKey = ""
        queue = []
        metalView.isHidden = true
    }

    // ---------- 开关

    private var enhancing: Bool {
        renderer != nil && output != nil && !suspended && !source.isHDR && settings.active && source.width > 0
    }

    private func rebuild() {
        guard let output, let item = player?.currentItem else { return }
        if enhancing {
            if !item.outputs.contains(output) { item.add(output) }
            startLink()
        } else {
            link?.invalidate()
            link = nil
            if item.outputs.contains(output) { item.remove(output) }
            metalView.isHidden = true
            onStatus?(source.isHDR && settings.active ? "HDR 片源，按原画播放" : "")
        }
        metalView.metalLayer.wantsExtendedDynamicRangeContent = settings.hdr != .off
        updatePipeline()
        needsRedraw = true
    }

    private var sourceFps: Double { source.fps > 1 ? source.fps : estimatedFps }

    private func wantedFactor() -> Int {
        guard settings.smooth != .off, sourceFps > 1, InterpolationStage.supported else { return 1 }
        let rate = Double(max(1, player?.rate ?? 1))
        let top = Double(screen?.maximumFramesPerSecond ?? 60)
        let room = min(settings.smooth.target, top) / (sourceFps * rate)
        var factor = room >= 3.8 ? 4 : room >= 1.8 ? 2 : 1
        for _ in 0..<downgrade where factor > 1 { factor /= 2 }
        switch ProcessInfo.processInfo.thermalState {
        case .serious: return min(factor, 2)
        case .critical: return 1
        default: return factor
        }
    }

    private func updatePipeline() {
        guard enhancing else {
            pipeline = nil
            pipelineKey = ""
            return
        }
        let factor = wantedFactor()
        let key = "\(source.width)x\(source.height)/\(factor)/\(settings.upscale)"
        guard key != pipelineKey else { return }
        pipelineKey = key
        pipeline = factor > 1 || settings.upscale
            ? FramePipeline(width: source.width, height: source.height, factor: factor, upscale: settings.upscale)
            : nil
        flush()
        link?.preferredFrameRateRange = frameRange(factor)
    }

    private func frameRange(_ factor: Int) -> CAFrameRateRange {
        let wanted = sourceFps * Double(factor)
        let top = Float(min(Double(screen?.maximumFramesPerSecond ?? 60), wanted > 61 ? 120 : 60))
        return CAFrameRateRange(minimum: 30, maximum: top, preferred: top)
    }

    private func flush() {
        queue = []
        lastDrawn = -1
        delay = 0
        dropped = 0
        pipeline?.reset()
        renderer?.reset()
    }

    @objc private func thermalChanged() {
        DispatchQueue.main.async { [weak self] in self?.updatePipeline() }
    }

    private func startLink() {
        guard link == nil else { return }
        let l = CADisplayLink(target: LinkTarget(self), selector: #selector(LinkTarget.tick(_:)))
        l.preferredFrameRateRange = frameRange(wantedFactor())
        l.add(to: .main, forMode: .common)
        link = l
    }

    // ---------- 每次屏幕刷新

    fileprivate func tick(_ link: CADisplayLink) {
        guard let output, let player, window != nil else { return }
        let now = output.itemTime(forHostTime: link.targetTimestamp).seconds
        guard now.isFinite else { return }
        let playing = player.rate > 0
        // 插帧要等到下一帧才能算，所以提前取帧，这样声音和画面仍然对得上
        let ahead = playing && pipeline != nil ? (2.2 / max(20, sourceFps) + 0.03) * Double(max(1, player.rate)) : 0
        let pullTime = CMTime(seconds: now + ahead, preferredTimescale: 90000)
        if output.hasNewPixelBuffer(forItemTime: pullTime) {
            var pts = CMTime.invalid
            if let buffer = output.copyPixelBuffer(forItemTime: pullTime, itemTimeForDisplay: &pts) {
                receive(VideoFrame(buffer: buffer, time: pts.isValid ? pts.seconds : now + ahead))
            }
        }

        let target = now - delay
        while queue.count > 1, queue[1].time <= target + 0.002 { queue.removeFirst() }
        if let frame = queue.first, frame.time <= target + 0.004 || lastDrawn < 0 || !playing,
           frame.time != lastDrawn || needsRedraw, let renderer {
            let headroom = Float(screen?.currentEDRHeadroom ?? 1)
            let look = settings.hdr.look
            let options = RenderOptions(hdrPeak: settings.hdr == .off ? 1 : min(look.peak, max(1.2, headroom)),
                                        hdrSaturation: look.saturation, upscale: settings.upscale,
                                        gravity: gravity, rotationTurns: source.turns)
            if renderer.draw(frame.buffer, to: metalView.metalLayer, options: options,
                             frameRate: sourceFps * Double(pipeline?.factor ?? 1)) {
                lastDrawn = frame.time
                needsRedraw = false
                drawnCount += 1
                metalView.isHidden = false
            }
        }
        report(link.timestamp)
    }

    private func receive(_ frame: VideoFrame) {
        let gap = frame.time - lastPulled
        if lastPulled < 0 || gap <= 0 || gap > 0.5 {
            // 刚开始播或跳转了
            flush()
        } else if source.fps <= 1 {
            // 在线视频（m3u8）不报帧率，自己估
            estimatedFps = estimatedFps == 0 ? 1 / gap : estimatedFps * 0.95 + 0.05 / gap
        }
        lastPulled = frame.time

        // 实际分辨率以解出来的画面为准（在线视频会随网速切换）
        let w = CVPixelBufferGetWidth(frame.buffer), h = CVPixelBufferGetHeight(frame.buffer)
        if w != source.width || h != source.height {
            var next = source
            next.width = w
            next.height = h
            source = next
        }

        guard let pipeline else {
            insert([frame])
            return
        }
        let accepted = pipeline.submit(frame) { [weak self, weak pipeline] frames in
            DispatchQueue.main.async {
                guard let self, let pipeline, pipeline === self.pipeline else { return }
                self.insert(frames)
            }
        }
        if pipeline.failed { note = "这个视频用不了 AI 插帧或超分" }
        guard !accepted else { return }
        insert([frame])
        guard pipeline.ready else { return }
        dropped += 1
        if dropped > 30 {
            dropped = 0
            downgrade += 1
            note = "算不过来，已自动降档"
            updatePipeline()
        }
    }

    private func insert(_ frames: [VideoFrame]) {
        guard let output else { return }
        let now = output.itemTime(forHostTime: CACurrentMediaTime()).seconds
        let playing = (player?.rate ?? 0) > 0
        for frame in frames where frame.time > lastDrawn {
            // 来晚了：画面整体往后挪一点点（最多 80 毫秒，听不出来）
            if playing, frame.time < now - delay - 0.005 { delay = min(0.08, delay + 0.004) }
            let index = queue.firstIndex { $0.time > frame.time } ?? queue.count
            if index > 0, queue[index - 1].time == frame.time { continue }
            queue.insert(frame, at: index)
        }
        if queue.count > 24 { queue.removeFirst(queue.count - 24) }
    }

    /// 从后台回来：屏幕上的画面可能已经被系统清掉
    func refresh() {
        if let player, pictureView == nil {
            playerLayer.player = nil
            playerLayer.player = player
        }
        needsRedraw = true
    }

    /// 当前这一帧，截图用
    func capture() async -> UIImage? {
        var buffer = link != nil ? queue.first?.buffer : nil
        if buffer == nil, let player, let item = player.currentItem {
            let grabber = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            item.add(grabber)
            defer { item.remove(grabber) }
            // 暂停时不会自己出新画面，原地跳一下
            if player.rate == 0 { await player.seek(to: item.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero) }
            for _ in 0..<20 {
                buffer = grabber.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil)
                if buffer != nil { break }
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
        guard let buffer else { return nil }
        let orientation: [CGImagePropertyOrientation] = [.up, .right, .down, .left]
        let image = CIImage(cvPixelBuffer: buffer).oriented(orientation[source.turns % 4])
        guard let cg = CIContext().createCGImage(image, from: image.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    private func report(_ time: Double) {
        guard time - statusAt >= 1 else { return }
        let fps = Int((Double(drawnCount) / max(1, time - statusAt)).rounded())
        statusAt = time
        drawnCount = 0
        updatePipeline()
        guard (player?.rate ?? 0) > 0 else { return }
        var parts: [String] = []
        if settings.smooth != .off {
            parts.append((pipeline?.factor ?? 1) > 1 ? "插帧 \(Int(sourceFps.rounded())) → \(fps)" : "\(fps) 帧")
        }
        if settings.upscale { parts.append(pipeline?.upscaled == true ? "AI 超分" : "超分") }
        if settings.hdr != .off {
            parts.append((screen?.potentialEDRHeadroom ?? 1) > 1 ? "HDR" : "屏幕不支持 HDR")
        }
        if !note.isEmpty { parts.append(note) }
        onStatus?(parts.joined(separator: " · "))
    }
}

/// CADisplayLink 会强引用目标，隔一层避免 VideoSurface 释放不掉
@MainActor
private final class LinkTarget: NSObject {
    weak var surface: VideoSurface?
    init(_ surface: VideoSurface) { self.surface = surface }
    @objc func tick(_ link: CADisplayLink) {
        guard let surface else { return link.invalidate() }
        surface.tick(link)
    }
}

private final class MetalView: UIView {
    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
}
