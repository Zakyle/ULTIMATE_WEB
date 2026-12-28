import AetherEngine
import AVFoundation
import AVKit
import Combine
import MediaPlayer
import UIKit

struct AudioTrack: Identifiable, Equatable {
    let id: Int
    let label: String
    let detail: String
}

struct MediaRequest {
    var url: URL
    var start = 0.0
    var cookies: [HTTPCookie] = []
    var server: Server
    var nowPlaying: [String: Any] = [:]
    /// 提前下多少秒
    var ahead = 40

    var headers: [String: String] { HTTPCookie.requestHeaderFields(with: cookies.filter { $0.matches(url) }) }
}

@MainActor
protocol KernelDelegate: AnyObject {
    func kernelReady(_ kernel: any Kernel)
    /// 播放、暂停、缓冲、音轨变了
    func kernelChanged(_ kernel: any Kernel)
    /// 画面换了来源，要重新接到界面上
    func kernelPictureChanged(_ kernel: any Kernel)
    func kernelEnded(_ kernel: any Kernel)
    func kernelFailed(_ kernel: any Kernel, message: String)
}

/// 播放内核。系统播放器认得的格式用 SystemKernel，其他的（mkv / avi / wmv / flv…）用 FFmpegKernel。
@MainActor
protocol Kernel: AnyObject {
    var delegate: (any KernelDelegate)? { get set }
    var name: String { get }
    /// 有 AVPlayer 才能取到每一帧，做插帧、超分和 HDR
    var avPlayer: AVPlayer? { get }
    /// 自带的画面；没有就用界面上的 AVPlayerLayer
    var pictureView: UIView? { get }
    var time: Double { get }
    var duration: Double { get }
    var bufferedEnd: Double { get }
    var isPlaying: Bool { get }
    /// 最高几倍速
    var maxRate: Float { get }
    var isBuffering: Bool { get }
    var audioTracks: [AudioTrack] { get }
    var activeAudio: Int? { get }

    /// 在后台被系统收走了，要重新打开才能接着放
    var needsReload: Bool { get }
    /// 经本机转发：App 被冻结过，连接就断了
    var usesLoopback: Bool { get }

    func load(_ request: MediaRequest)
    func play(rate: Float)
    func pause()
    func seek(_ time: Double, done: @escaping @MainActor () -> Void)
    func setGravity(_ gravity: AVLayerVideoGravity)
    func selectAudio(_ id: Int)
    func sourceInfo() async -> SourceInfo
    func setNowPlaying(_ info: [String: Any])
    func makePictureInPicture(_ layer: AVPlayerLayer) -> AVPictureInPictureController?
    func pictureInPictureChanged(_ active: Bool)
    /// 小窗开着时换了视频：画面换了图层的话，让小窗接上新的
    func refreshPictureInPicture(_ controller: AVPictureInPictureController)
    /// 冻结过之后原地跳一下就能恢复画面；不行的要重新打开
    var revivesBySeeking: Bool { get }
    func stop()
}

// ---------- 系统播放器

@MainActor
final class SystemKernel: Kernel {
    weak var delegate: (any KernelDelegate)?
    let name = "系统播放器"
    let pictureView: UIView? = nil
    let player = AVPlayer()
    var avPlayer: AVPlayer? { player }
    private(set) var audioTracks: [AudioTrack] = []
    private(set) var activeAudio: Int?

    private var statusObserver: NSKeyValueObservation?
    private var itemObserver: NSKeyValueObservation?
    private var tokens: [NSObjectProtocol] = []
    private var proxy: LocalProxy?
    private var loadTask: Task<Void, Never>?
    private var audioGroup: AVMediaSelectionGroup?
    private(set) var maxRate: Float = 4
    private var ready = false
    private var wantsPlay = false
    /// 正在换成新的视频，播放器里还是上一个
    private var swapping = false

    init() {
        player.allowsExternalPlayback = true
        statusObserver = player.observe(\.timeControlStatus) { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.delegate?.kernelChanged(self)
            }
        }
    }

    var time: Double {
        let t = player.currentTime().seconds
        return t.isFinite ? t : 0
    }

    var duration: Double {
        let t = player.currentItem?.duration.seconds ?? 0
        return t.isFinite ? t : 0
    }

    var bufferedEnd: Double {
        guard let item = player.currentItem else { return 0 }
        let now = time
        for range in item.loadedTimeRanges.map(\.timeRangeValue)
        where range.start.seconds <= now + 0.5 && range.end.seconds >= now { return range.end.seconds }
        return now
    }

    var isPlaying: Bool { swapping ? wantsPlay : player.timeControlStatus != .paused }
    var isBuffering: Bool { player.timeControlStatus == .waitingToPlayAtSpecifiedRate || (loadTask != nil && !ready) }

    var needsReload: Bool { !swapping && (player.status == .failed || player.currentItem?.status == .failed) }
    var usesLoopback: Bool { proxy != nil }

    func load(_ request: MediaRequest) {
        reset()
        // m3u8 超过 2 倍速只会跳着放关键帧
        maxRate = request.url.pathExtension.lowercased() == "m3u8" ? 2 : 4
        swapping = true
        loadTask = Task { @MainActor [weak self] in
            var target = request.url
            var proxy: LocalProxy?
            // 自签名证书系统播放器不认：经本机转发
            if request.url.scheme == "https", request.server.pin != nil, request.url.origin == request.server.origin {
                proxy = LocalProxy(server: request.server, headers: request.headers)
                if let proxy, let port = await proxy.start(), let local = proxy.url(for: request.url, port: port) { target = local }
            }
            guard let self, !Task.isCancelled else { return }
            self.proxy = proxy
            let asset = AVURLAsset(url: target, options: [AVURLAssetHTTPCookiesKey: request.cookies])
            let item = AVPlayerItem(asset: asset)
            item.audioTimePitchAlgorithm = .timeDomain
            // 不设的话由系统决定，看一半退出时可能白下很多
            item.preferredForwardBufferDuration = Double(request.ahead)
            item.nowPlayingInfo = request.nowPlaying
            self.watch(item, start: request.start)
            self.player.replaceCurrentItem(with: item)
            self.swapping = false
            self.delegate?.kernelPictureChanged(self)
            if self.wantsPlay { self.player.play() }
        }
    }

    func play(rate: Float) {
        wantsPlay = true
        player.defaultRate = min(rate, maxRate)
        guard !swapping else { return }
        if isPlaying { player.rate = min(rate, maxRate) } else { player.play() }
    }

    func pause() {
        wantsPlay = false
        player.pause()
    }

    func setNowPlaying(_ info: [String: Any]) { player.currentItem?.nowPlayingInfo = info }

    func seek(_ time: Double, done: @escaping @MainActor () -> Void) {
        player.seek(to: CMTime(seconds: time, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { _ in
            DispatchQueue.main.async { done() }
        }
    }

    func setGravity(_ gravity: AVLayerVideoGravity) {}

    func selectAudio(_ id: Int) {
        guard let item = player.currentItem, let group = audioGroup, group.options.indices.contains(id) else { return }
        item.select(group.options[id], in: group)
        activeAudio = id
        delegate?.kernelChanged(self)
    }

    func makePictureInPicture(_ layer: AVPlayerLayer) -> AVPictureInPictureController? {
        AVPictureInPictureController(playerLayer: layer)
    }

    func pictureInPictureChanged(_ active: Bool) {}
    func refreshPictureInPicture(_ controller: AVPictureInPictureController) {}
    let revivesBySeeking = false

    func stop() {
        reset()
        swapping = false
        player.replaceCurrentItem(with: nil)
    }

    private func reset() {
        loadTask?.cancel()
        loadTask = nil
        ready = false
        wantsPlay = false
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        tokens = []
        itemObserver = nil
        audioTracks = []
        activeAudio = nil
        audioGroup = nil
        player.pause()
        proxy = nil
    }

    private func watch(_ item: AVPlayerItem, start: Double) {
        itemObserver = item.observe(\.status) { [weak self, weak item] _, _ in
            DispatchQueue.main.async {
                guard let self, let item, item === self.player.currentItem else { return }
                if item.status == .readyToPlay { self.becameReady(item, start: start) }
                if item.status == .failed { self.delegate?.kernelFailed(self, message: item.error?.localizedDescription ?? "未知错误") }
            }
        }
        tokens = [
            NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.delegate?.kernelEnded(self)
                }
            },
            NotificationCenter.default.addObserver(
                forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self] note in
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.delegate?.kernelFailed(self, message: error?.localizedDescription ?? "播放中断")
                }
            }
        ]
    }

    private func becameReady(_ item: AVPlayerItem, start: Double) {
        guard !ready else { return }
        ready = true
        if start > 1, duration == 0 || start < duration - 5 {
            player.seek(to: CMTime(seconds: start, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        }
        delegate?.kernelReady(self)
        Task { @MainActor [weak self] in
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .audible),
                  let self, item === self.player.currentItem else { return }
            self.audioGroup = group
            self.audioTracks = group.options.enumerated().map { AudioTrack(id: $0.offset, label: $0.element.displayName, detail: "") }
            if let option = item.currentMediaSelection.selectedMediaOption(in: group) {
                self.activeAudio = group.options.firstIndex(of: option)
            }
            self.delegate?.kernelChanged(self)
        }
    }

    func sourceInfo() async -> SourceInfo {
        var info = SourceInfo()
        guard let item = player.currentItem else { return info }
        var track = try? await item.asset.loadTracks(withMediaType: .video).first
        if track == nil {
            // HLS 没有现成的轨道信息：等画面出来
            for _ in 0..<100 {
                track = item.tracks.compactMap(\.assetTrack).first { $0.mediaType == .video }
                if item.presentationSize.width > 0, track != nil { break }
                try? await Task.sleep(for: .milliseconds(200))
                guard item === player.currentItem else { return info }
            }
        }
        if let track {
            if let (size, fps, transform) = try? await track.load(.naturalSize, .nominalFrameRate, .preferredTransform) {
                info.width = Int(size.width)
                info.height = Int(size.height)
                info.fps = Double(fps)
                let degrees = (atan2(transform.b, transform.a) * 180 / .pi).rounded()
                info.turns = (Int(degrees) + 360) % 360 / 90
            }
            let characteristics = (try? await track.load(.mediaCharacteristics)) ?? []
            info.isHDR = characteristics.contains(.containsHDRVideo)
            info.decodable = (try? await track.load(.isDecodable)) ?? true
        }
        if info.width < 1 {
            info.width = Int(item.presentationSize.width)
            info.height = Int(item.presentationSize.height)
        }
        return info
    }
}

// ---------- FFmpeg（AetherEngine）：手机上直接拆封装，画面仍由硬件解码；硬件解不了的格式用软件解

@MainActor
final class FFmpegKernel: Kernel {
    weak var delegate: (any KernelDelegate)?
    private let engine: AetherEngine
    private let picture = AetherPlayerView(frame: .zero)
    private var bag = Set<AnyCancellable>()
    private var loadTask: Task<Void, Never>?
    private var request: MediaRequest?
    private var ready = false
    private var failed = false
    private var wantsPlay = true
    private var rate: Float = 1
    private var lastRaw = -1.0
    private var lastRawAt = 0.0
    private var lastShown = 0.0
    /// 小窗接着的图层
    private weak var pipLayer: CALayer?

    init?() {
        guard let engine = try? AetherEngine() else { return nil }
        self.engine = engine
        engine.nativeAudioSessionActivationEnabled = true
        // 锁屏和控制中心的播放控制
        engine.ownsVideoNowPlayingSession = true
        engine.ownsVideoNowPlayingCommands = true
        engine.ownsSoftwareNowPlaying = true
        engine.bind(view: picture)
        engine.$state.receive(on: DispatchQueue.main).sink { [weak self] state in
            MainActor.assumeIsolated { self?.stateChanged(state) }
        }.store(in: &bag)
        engine.$isBuffering.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.changed() }
        }.store(in: &bag)
        engine.$audioTracks.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.changed() }
        }.store(in: &bag)
        engine.$activeAudioTrackIndex.receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated { self?.changed() }
        }.store(in: &bag)
        engine.$currentAVPlayerItem.removeDuplicates().receive(on: DispatchQueue.main).sink { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.request != nil else { return }
                self.delegate?.kernelPictureChanged(self)
            }
        }.store(in: &bag)
    }

    var name: String { engine.videoRoute == .software ? "FFmpeg（软件解码）" : "FFmpeg" }
    var avPlayer: AVPlayer? { engine.currentAVPlayer }
    var pictureView: UIView? { picture }
    /// 它喂给系统播放器的是本机 HLS：超过 2 倍速只跳着放关键帧，画面、声音、字幕全乱
    let maxRate: Float = 2

    /// 内核的时间每秒只更新十来次，中间按倍速推算，特效字幕才跟得上
    var time: Double {
        let raw = engine.currentTime
        let now = CACurrentMediaTime()
        if raw != lastRaw {
            lastRaw = raw
            lastRawAt = now
        }
        let speed = Double(min(rate, maxRate))
        guard engine.state == .playing, !engine.isBuffering else {
            lastShown = raw
            return raw
        }
        let value = raw + min(now - lastRawAt, 0.25) * speed
        // 推算得快了一点：等它追上来，不往回跳
        if value < lastShown, lastShown - value < 0.25 * speed { return lastShown }
        lastShown = value
        return value
    }

    var duration: Double { engine.duration }
    var bufferedEnd: Double { engine.bufferedPosition }

    var isPlaying: Bool {
        switch engine.state {
        case .playing: true
        case .loading, .seeking: wantsPlay
        default: false
        }
    }

    var isBuffering: Bool { engine.isBuffering || engine.state == .loading || engine.state == .seeking }

    var audioTracks: [AudioTrack] {
        engine.audioTracks.map { track in
            let channels = track.channels > 2 ? "\(track.channels) 声道" : ""
            return AudioTrack(id: track.id, label: track.name,
                              detail: [track.codec.uppercased(), channels].filter { !$0.isEmpty }.joined(separator: " · "))
        }
    }

    var activeAudio: Int? { engine.activeAudioTrackIndex }

    /// 暂停着退到后台，过十几秒内核会自己把画面拆掉
    var needsReload: Bool { ready && (engine.needsForegroundVideoRestore || engine.state == .idle) }
    let usesLoopback = false

    func load(_ request: MediaRequest) {
        loadTask?.cancel()
        self.request = request
        ready = false
        failed = false
        wantsPlay = true
        let pin = request.server.pin
        let host = URL(string: request.server.origin)?.host()
        EngineTLS.serverTrustEvaluator = { space in
            guard let pin, space.host == host, let trust = space.serverTrust else { return false }
            return Net.fingerprint(trust) == pin
        }
        var options = LoadOptions()
        options.httpHeaders = request.headers
        options.generatesBackgroundScrubPreviews = false
        // 一段约 4 秒
        options.forwardBufferSegments = max(4, (request.ahead + 3) / 4)
        // 字幕和字体由电脑给
        options.skipsContainerAttachments = true
        engine.setNowPlayingInfo(request.nowPlaying)
        loadTask = Task { @MainActor [weak self, engine, options] in
            var options = options
            if let self { options.autoplay = self.wantsPlay }
            do {
                try await engine.load(url: request.url, startPosition: request.start > 1 ? request.start : nil, options: options)
                guard let self, !Task.isCancelled else { return }
                self.ready = true
                if self.rate != 1, self.wantsPlay { self.apply(self.rate) }
                self.delegate?.kernelReady(self)
                self.delegate?.kernelPictureChanged(self)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.fail(error.localizedDescription)
            }
        }
    }

    func play(rate: Float) {
        self.rate = rate
        wantsPlay = true
        // 播完之后要重新打开才能再播
        if engine.state == .ended {
            reload(at: 0)
            return
        }
        guard ready else { return }
        engine.play()
        apply(rate)
        changed()
    }

    func pause() {
        wantsPlay = false
        engine.pause()
        changed()
    }

    func seek(_ time: Double, done: @escaping @MainActor () -> Void) {
        if engine.state == .ended {
            reload(at: time)
            return done()
        }
        Task { @MainActor [engine] in
            await engine.seek(to: time, exact: true)
            done()
        }
    }

    func setGravity(_ gravity: AVLayerVideoGravity) { engine.videoGravity = gravity }
    func setNowPlaying(_ info: [String: Any]) { engine.setNowPlayingInfo(info) }
    func selectAudio(_ id: Int) { engine.selectAudioTrack(index: id) }
    /// 锁屏上的上一集 / 下一集，没有的给 nil；给了一个，快进快退按钮就换成切集
    func setTracks(previous: (@MainActor () -> Void)?, next: (@MainActor () -> Void)?) {
        engine.setNowPlayingTrackCommands(next: next, previous: previous)
    }
    func pictureInPictureChanged(_ active: Bool) { engine.pictureInPictureActive = active }

    func makePictureInPicture(_ layer: AVPlayerLayer) -> AVPictureInPictureController? {
        if let own = engine.nativePlayerLayer {
            pipLayer = own
            return AVPictureInPictureController(playerLayer: own)
        }
        pipLayer = engine.softwarePiPSource?.layer
        return engine.softwarePiPSource?.makePictureInPictureController()
    }

    func refreshPictureInPicture(_ controller: AVPictureInPictureController) {
        if let own = engine.nativePlayerLayer {
            guard own !== pipLayer else { return }
            pipLayer = own
            controller.contentSource = AVPictureInPictureController.ContentSource(playerLayer: own)
        } else if let source = engine.softwarePiPSource, source.layer !== pipLayer {
            // 软件解码每次打开都是新图层，不换的话小窗里只剩声音
            pipLayer = source.layer
            controller.contentSource = AVPictureInPictureController.ContentSource(
                sampleBufferDisplayLayer: source.layer, playbackDelegate: source.playbackDelegate)
        }
    }

    /// 软件解码：跳转时会把解码器和图层一起重置
    var revivesBySeeking: Bool { engine.videoRoute == .software }

    func sourceInfo() async -> SourceInfo {
        var info = SourceInfo()
        info.width = Int(engine.sourceVideoWidth)
        info.height = Int(engine.sourceVideoHeight)
        info.fps = engine.sourceVideoFrameRate ?? 0
        info.isHDR = engine.sourceVideoFormat != .sdr
        return info
    }

    func stop() {
        loadTask?.cancel()
        loadTask = nil
        request = nil
        ready = false
        engine.stop()
    }

    private func reload(at time: Double) {
        guard var next = request else { return }
        next.start = time
        load(next)
    }

    private func apply(_ rate: Float) { engine.setRate(min(rate, maxRate)) }

    private func changed() {
        guard request != nil else { return }
        delegate?.kernelChanged(self)
    }

    private func stateChanged(_ state: PlaybackState) {
        guard request != nil else { return }
        // 小窗和锁屏上的播放、暂停不经过这里的 play / pause
        if ready {
            if state == .playing { wantsPlay = true }
            if state == .paused { wantsPlay = false }
        }
        switch state {
        case .ended: delegate?.kernelEnded(self)
        case .error(let message): fail(message)
        default: changed()
        }
    }

    private func fail(_ message: String) {
        guard !failed else { return }
        failed = true
        delegate?.kernelFailed(self, message: message)
    }
}
