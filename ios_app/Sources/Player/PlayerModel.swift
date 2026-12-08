import AVFoundation
import AVKit
import MediaPlayer
import Observation
import SwiftUI
import UIKit

struct Episode: Identifiable, Hashable {
    let index: Int
    let name: String
    var id: Int { index }
}

struct SubtitleOption: Identifiable, Hashable {
    let id: String
    let label: String
}

struct Cue {
    let start: Double
    let end: Double
    let text: String
}

/// 原生播放器。视频地址、分集、字幕、续播位置都由网页给，进度和操作再通知回网页（见 comic_frontend/src/runtime/iosShell.js）。
@MainActor
@Observable
final class PlayerModel: NSObject {
    private(set) var isOpen = false
    private(set) var title = ""
    private(set) var isPlaying = false
    private(set) var buffering = false
    private(set) var duration = 0.0
    private(set) var time = 0.0
    private(set) var status = ""
    private(set) var pictureInPicture = false
    private(set) var hasPrev = false
    private(set) var hasNext = false
    private(set) var episodes: [Episode] = []
    private(set) var currentEpisode = 0
    private(set) var subtitles: [SubtitleOption] = []
    private(set) var activeSubtitle = ""
    private(set) var subtitleScale = 1.0
    private(set) var subtitleText = ""
    private(set) var audioTracks: [AVMediaSelectionOption] = []
    private(set) var sourceLabel = ""
    private(set) var rate: Float = 1
    private(set) var seekStep = 10.0
    private(set) var pressRate: Float = 2
    private(set) var thumbnail: UIImage?
    var fill = false { didSet { surface.fill = fill } }
    var enhance = EnhanceSettings.load() {
        didSet {
            enhance.save()
            surface.settings = enhance
        }
    }

    /// 通知网页
    @ObservationIgnored var notify: ((String, [String: Any]) -> Void)?

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored let surface = VideoSurface()
    @ObservationIgnored private var pip: AVPictureInPictureController?
    @ObservationIgnored private var nowPlaying: MPNowPlayingSession?
    @ObservationIgnored private var proxy: LocalProxy?
    @ObservationIgnored private var fallback: URL?
    @ObservationIgnored private var artist = ""
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var server: Server?
    @ObservationIgnored private var cookies: [HTTPCookie] = []
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var tokens: [NSObjectProtocol] = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var cues: [Cue] = []
    @ObservationIgnored private var cueOffset = 0.0
    @ObservationIgnored private var startAt = 0.0
    @ObservationIgnored private var ready = false
    @ObservationIgnored private var temporaryRate = false
    @ObservationIgnored private var lastNotified = 0.0
    @ObservationIgnored private var watched = 0.0
    @ObservationIgnored private var lastTick = 0.0
    @ObservationIgnored private var seekTarget: Double?
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var oriented = false
    @ObservationIgnored private var thumbBase = ""
    @ObservationIgnored private var thumbQuery = ""
    @ObservationIgnored private var thumbTask: Task<Void, Never>?

    override init() {
        super.init()
        surface.settings = enhance
        surface.onStatus = { [weak self] in self?.status = $0 }
        player.allowsExternalPlayback = true
        observers = [
            player.observe(\.timeControlStatus) { [weak self] player, _ in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isPlaying = player.timeControlStatus != .paused
                    self.buffering = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                    UIApplication.shared.isIdleTimerDisabled = self.isOpen && self.isPlaying
                    if self.isOpen { self.notifyTime(force: true) }
                }
            }
        ]
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.1, preferredTimescale: 600), queue: .main
        ) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
    }

    // ---------- 网页发来的指令

    func open(_ data: [String: Any], cookies: [HTTPCookie], server: Server) {
        guard let url = URL(string: data["url"] as? String ?? "") else { return }
        self.cookies = cookies
        self.server = server
        startAt = data["start"] as? Double ?? 0
        fallback = (data["fallback"] as? String).flatMap { URL(string: $0) }
        artist = data["artist"] as? String ?? ""
        ready = false
        oriented = isOpen
        time = startAt
        duration = 0
        status = ""
        sourceLabel = ""
        cues = []
        subtitleText = ""
        thumbBase = ""
        subtitles = []
        activeSubtitle = ""
        audioTracks = []
        update(data)

        load(url)
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        setupSystemControls()
        isOpen = true
    }

    private func load(_ url: URL) {
        guard let server else { return }
        ready = false
        buffering = true
        player.pause()
        seeking = false
        seekTarget = nil
        loadTask?.cancel()
        loadTask = Task { @MainActor [weak self, cookies = self.cookies] in
            var target = url
            var proxy: LocalProxy?
            // 自签名证书系统播放器不认：经本机转发
            if url.scheme == "https", server.pin != nil, url.origin == server.origin {
                let headers = HTTPCookie.requestHeaderFields(with: cookies.filter { $0.matches(url) })
                proxy = LocalProxy(server: server, headers: headers)
                if let proxy, let port = await proxy.start(), let local = proxy.url(for: url, port: port) { target = local }
            }
            guard let self, !Task.isCancelled, self.isOpen else { return }
            self.proxy = proxy
            let asset = AVURLAsset(url: target, options: [AVURLAssetHTTPCookiesKey: cookies])
            let item = AVPlayerItem(asset: asset)
            item.audioTimePitchAlgorithm = .timeDomain
            self.watch(item)
            var metadata: [String: Any] = [MPMediaItemPropertyTitle: self.title]
            if !self.artist.isEmpty { metadata[MPMediaItemPropertyArtist] = self.artist }
            item.nowPlayingInfo = metadata
            self.player.replaceCurrentItem(with: item)
            self.surface.attach(self.player)
            self.loadInfo(asset, item)
            self.play()
        }
    }

    /// 标题、分集、倍速等，可以只给一部分。
    func update(_ data: [String: Any]) {
        if let v = data["title"] as? String { title = v }
        if let v = data["hasPrev"] as? Bool { hasPrev = v }
        if let v = data["hasNext"] as? Bool { hasNext = v }
        if let v = data["currentEpisode"] as? Int { currentEpisode = v }
        if let v = data["rate"] as? Double { rate = Float(v) }
        if let v = data["seekStep"] as? Double { seekStep = v }
        if let v = data["pressRate"] as? Double { pressRate = Float(v) }
        if let v = data["subScale"] as? Double { subtitleScale = v / 100 }
        if let v = data["thumbBase"] as? String { thumbBase = v }
        if let v = data["thumbQuery"] as? String { thumbQuery = v }
        if let list = data["episodes"] as? [[String: Any]] {
            episodes = list.compactMap {
                guard let index = $0["index"] as? Int else { return nil }
                return Episode(index: index, name: $0["name"] as? String ?? "第 \(index) 集")
            }
        }
    }

    func setSubtitles(_ data: [String: Any]) {
        subtitles = (data["list"] as? [[String: Any]] ?? []).compactMap {
            guard let id = $0["id"] as? String else { return nil }
            return SubtitleOption(id: id, label: $0["label"] as? String ?? id)
        }
        activeSubtitle = data["active"] as? String ?? ""
        cueOffset = data["offset"] as? Double ?? 0
        cues = (data["cues"] as? [[String: Any]] ?? []).compactMap {
            guard let start = $0["start"] as? Double, let end = $0["end"] as? Double, let text = $0["text"] as? String
            else { return nil }
            return Cue(start: start, end: end, text: text)
        }
        updateSubtitle()
    }

    func close() {
        guard isOpen else { return }
        notifyTime(force: true)
        isOpen = false
        loadTask?.cancel()
        player.pause()
        player.replaceCurrentItem(with: nil)
        surface.detach()
        pip?.stopPictureInPicture()
        pip = nil
        nowPlaying = nil
        proxy = nil
        fallback = nil
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        tokens = []
        observers.removeLast(observers.count - 1)
        UIApplication.shared.isIdleTimerDisabled = false
        Orientation.unlock()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        notify?("close", ["time": time])
    }

    // ---------- 操作

    func play() {
        player.defaultRate = rate
        player.play()
    }

    func pause() { player.pause() }

    func toggle() {
        if isPlaying {
            pause()
        } else {
            if duration > 0, time > duration - 0.5 { seek(0) }
            play()
        }
    }

    func setRate(_ value: Float) {
        rate = value
        player.defaultRate = value
        if isPlaying { player.rate = value }
        notify?("rate", ["rate": value])
    }

    func holdRate(_ on: Bool) {
        guard on != temporaryRate, !on || isPlaying else { return }
        temporaryRate = on
        if isPlaying { player.rate = on ? pressRate : rate }
    }

    func seek(_ target: Double) {
        let t = max(0, duration > 0 ? min(target, duration - 0.1) : target)
        time = t
        seekTarget = t
        performSeek()
    }

    func skip(_ seconds: Double) { seek(time + seconds) }

    /// 连续拖动时，一次跳转完成后再跳到最新位置。
    private func performSeek() {
        guard !seeking, let t = seekTarget else { return }
        seeking = true
        seekTarget = nil
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.seeking = false
                self.updateSubtitle()
                self.performSeek()
            }
        }
    }

    func selectEpisode(_ episode: Episode) { notify?("episode", ["index": episode.index]) }
    func previous() { notify?("prev", [:]) }
    func next() { notify?("next", [:]) }
    func selectSubtitle(_ id: String) { notify?("subtitle", ["id": id]) }

    func selectAudio(_ option: AVMediaSelectionOption) {
        guard let item = player.currentItem else { return }
        Task { @MainActor in
            if let group = try? await item.asset.loadMediaSelectionGroup(for: .audible) { item.select(option, in: group) }
        }
    }

    func togglePictureInPicture() {
        guard let pip else { return }
        pip.isPictureInPictureActive ? pip.stopPictureInPicture() : pip.startPictureInPicture()
    }

    func toggleOrientation() {
        Orientation.lock(surface.bounds.width > surface.bounds.height ? .portrait : .landscape)
    }

    /// 拖动进度条时的预览图，由电脑截好。
    func loadThumbnail(at t: Double?) {
        guard let t, !thumbBase.isEmpty else {
            thumbTask?.cancel()
            thumbnail = nil
            return
        }
        thumbTask?.cancel()
        let step = max(1, duration / 300)
        let ms = Int((t / step).rounded() * step * 1000)
        guard let url = URL(string: "\(thumbBase)/\(ms).jpg?exact=0\(thumbQuery)"), let server else { return }
        var request = URLRequest(url: url)
        HTTPCookie.requestHeaderFields(with: cookies.filter { $0.matches(url) }).forEach { request.setValue($1, forHTTPHeaderField: $0) }
        thumbTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled,
                  let (data, _) = try? await Net.session(pin: server.pin).data(for: request),
                  !Task.isCancelled, let image = UIImage(data: data)
            else { return }
            self?.thumbnail = image
        }
    }

    // ---------- 内部

    private func watch(_ item: AVPlayerItem) {
        tokens.forEach { NotificationCenter.default.removeObserver($0) }
        observers.removeLast(observers.count - 1)
        observers.append(item.observe(\.status) { [weak self, weak item] _, _ in
            DispatchQueue.main.async {
                guard let self, let item, item === self.player.currentItem else { return }
                if item.status == .readyToPlay { self.becameReady(item) }
                if item.status == .failed { self.fail(item.error) }
            }
        })
        tokens = [
            NotificationCenter.default.addObserver(
                forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.notifyTime(force: true)
                    self.notify?("ended", [:])
                }
            },
            NotificationCenter.default.addObserver(
                forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main
            ) { [weak self] note in
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                MainActor.assumeIsolated { self?.fail(error) }
            }
        ]
    }

    private func becameReady(_ item: AVPlayerItem) {
        guard !ready else { return }
        ready = true
        let total = item.duration.seconds
        duration = total.isFinite ? total : 0
        if startAt > 1, duration == 0 || startAt < duration - 5 { seek(startAt) }
        notifyTime(force: true)
    }

    private func fail(_ error: Error?) {
        guard isOpen else { return }
        // 系统播放器不认的格式（mkv / avi 等）：让电脑实时换封装
        if !ready, let url = fallback {
            fallback = nil
            load(url)
            return
        }
        // 片尾缺几帧，当作播完
        if ready, duration > 0, time > duration - 10 {
            notify?("ended", [:])
            return
        }
        let message = error?.localizedDescription ?? "未知错误"
        notify?("error", ["message": message])
        close()
    }

    private func loadInfo(_ asset: AVURLAsset, _ item: AVPlayerItem) {
        Task { @MainActor [weak self] in
            var info = SourceInfo()
            var size = CGSize.zero
            var track = try? await asset.loadTracks(withMediaType: .video).first
            if track == nil {
                // HLS 没有现成的轨道信息：等画面出来
                for _ in 0..<100 {
                    track = item.tracks.compactMap(\.assetTrack).first { $0.mediaType == .video }
                    if item.presentationSize.width > 0, track != nil { break }
                    try? await Task.sleep(for: .milliseconds(200))
                    guard let self, item === self.player.currentItem else { return }
                }
            }
            if let track {
                let values = try? await track.load(.naturalSize, .nominalFrameRate, .preferredTransform)
                if let (natural, fps, transform) = values {
                    size = natural
                    info.width = Int(natural.width)
                    info.height = Int(natural.height)
                    info.fps = Double(fps)
                    let degrees = (atan2(transform.b, transform.a) * 180 / .pi).rounded()
                    info.turns = (Int(degrees) + 360) % 360 / 90
                }
                let characteristics = (try? await track.load(.mediaCharacteristics)) ?? []
                info.isHDR = characteristics.contains(.containsHDRVideo)
            }
            if size.width < 1 {
                size = item.presentationSize
                info.width = Int(size.width)
                info.height = Int(size.height)
            }
            guard let self, item === self.player.currentItem else { return }
            self.surface.source = info
            if size.width > 0 {
                let w = info.turns % 2 == 1 ? size.height : size.width
                let h = info.turns % 2 == 1 ? size.width : size.height
                self.sourceLabel = "\(Int(min(w, h)))p" + (info.fps > 1 ? " · \(Int(info.fps.rounded())) 帧" : "") + (info.isHDR ? " · HDR" : "")
                // 横版视频自动横屏；换集时不再动
                if !self.oriented, UIDevice.current.userInterfaceIdiom == .phone {
                    self.oriented = true
                    if w > h { Orientation.lock(.landscape) }
                }
            }
            if let group = try? await asset.loadMediaSelectionGroup(for: .audible), item === self.player.currentItem {
                self.audioTracks = group.options
            }
        }
    }

    private func setupSystemControls() {
        if pip == nil, AVPictureInPictureController.isPictureInPictureSupported() {
            pip = AVPictureInPictureController(playerLayer: surface.playerLayer)
            pip?.canStartPictureInPictureAutomaticallyFromInline = true
            pip?.delegate = self
        }
        guard nowPlaying == nil else { return }
        let session = MPNowPlayingSession(players: [player])
        session.automaticallyPublishesNowPlayingInfo = true
        let commands = session.remoteCommandCenter
        commands.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        commands.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        commands.skipForwardCommand.preferredIntervals = [NSNumber(value: seekStep)]
        commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: seekStep)]
        commands.skipForwardCommand.addTarget { [weak self] _ in self?.skip(self?.seekStep ?? 10); return .success }
        commands.skipBackwardCommand.addTarget { [weak self] _ in self?.skip(-(self?.seekStep ?? 10)); return .success }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(event.positionTime)
            return .success
        }
        session.becomeActiveIfPossible { _ in }
        nowPlaying = session
    }

    private func tick(_ t: Double) {
        guard isOpen, ready, t.isFinite else { return }
        if !seeking, seekTarget == nil { time = t }
        let now = CACurrentMediaTime()
        if player.rate > 0, lastTick > 0, now - lastTick < 2 { watched += now - lastTick }
        lastTick = now
        updateSubtitle()
        notifyTime(force: false)
    }

    private func notifyTime(force: Bool) {
        let now = CACurrentMediaTime()
        guard ready, force || now - lastNotified > 1 else { return }
        lastNotified = now
        notify?("time", ["time": time, "duration": duration, "playing": isPlaying, "watched": watched])
        watched = 0
    }

    private func updateSubtitle() {
        let t = time - cueOffset
        // ASS 常用几层叠同一句做特效，只留一句
        var lines: [String] = []
        for cue in cues where cue.start <= t && t < cue.end && !lines.contains(cue.text) { lines.append(cue.text) }
        let text = lines.joined(separator: "\n")
        if text != subtitleText { subtitleText = text }
    }
}

extension PlayerModel: AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        pictureInPicture = true
        Orientation.unlock()
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) { pictureInPicture = false }
    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) { completionHandler(true) }
}

/// 播放器里锁定横屏 / 竖屏。
@MainActor
enum Orientation {
    static var mask: UIInterfaceOrientationMask = .allButUpsideDown

    static func lock(_ value: UIInterfaceOrientationMask) { apply(value) }

    /// 手机先转回竖屏（开着系统的方向锁定也能回来），再允许自由旋转
    static func unlock() {
        guard UIDevice.current.userInterfaceIdiom == .phone else { return apply(.all) }
        guard mask != .allButUpsideDown else { return }
        apply(.portrait)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.6))
            if mask == .portrait { mask = .allButUpsideDown }
        }
    }

    private static func apply(_ value: UIInterfaceOrientationMask) {
        mask = value
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: value)) { _ in }
        }
    }
}

extension HTTPCookie {
    func matches(_ url: URL) -> Bool {
        guard let host = url.host() else { return false }
        let name = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        return (host == name || host.hasSuffix("." + name)) && url.path.hasPrefix(path) && (!isSecure || url.scheme == "https")
    }
}

extension URL {
    var origin: String {
        "\(scheme ?? "")://\(host() ?? "")" + (port.map { ":\($0)" } ?? "")
    }
}
