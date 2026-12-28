import AVFoundation
import AVKit
import MediaPlayer
import Observation
import Photos
import SwiftUI
import UIKit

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
    private(set) var bufferedEnd = 0.0
    private(set) var status = ""
    private(set) var pictureInPicture = false
    private(set) var hasPrev = false
    private(set) var hasNext = false
    private(set) var episodes: [Episode] = []
    private(set) var currentEpisode = 0
    private(set) var qualities: [Quality] = []
    private(set) var quality = 0
    private(set) var subtitles: [SubtitleOption] = []
    private(set) var activeSubtitle = ""
    private(set) var loadingSubtitle = ""
    private(set) var subtitleOffset = 0.0
    private(set) var subtitleText = ""
    private(set) var audioTracks: [AudioTrack] = []
    private(set) var activeAudio: Int?
    private(set) var details = MediaDetails()
    private(set) var rate: Float = 1
    private(set) var seekStep = 10.0
    private(set) var pressRate: Float = 2
    private(set) var playMode = PlayMode.next
    private(set) var skip = SkipRange()
    private(set) var sleep = SleepMode.off
    private(set) var sleepRemaining = ""
    /// A-B 循环：只在这一集里有效，换集清掉
    private(set) var loop = ABLoop()
    /// 循环几遍（0 一直循环）、回到 A 点前停几秒
    private(set) var loopTimes = 0
    private(set) var loopPause = 0.0
    private(set) var aspect = Aspect.fit
    private(set) var rotation = 0
    private(set) var mirror = false
    private(set) var hoverPreview = true
    private(set) var showInfo = true
    private(set) var gestures = true
    /// 设置里选的提前缓冲秒数，0 是自动
    private var bufferAhead = 0
    /// 退出应用后只放声音；关着时退出应用会变成小窗
    private(set) var backgroundAudio = UserDefaults.standard.bool(forKey: "backgroundAudio")
    private(set) var subtitleStyle = SubtitleStyle() { didSet { updatePipCaption() } }
    private(set) var thumbnail: UIImage?
    private(set) var toast: Toast?
    private(set) var networkSpeed = ""
    /// 哪个详情页给它留了窗口（空的：没有，一直全屏）；关掉以后还记着，马上又打开的话接着用
    private(set) var slot = ""
    /// 铺满全屏，还是放在详情页的窗口里
    private(set) var fullscreen = true
    /// 正在放的视频，详情页据此跟着换
    private(set) var videoId = ""
    var accent = Color(red: 0.42, green: 0.41, blue: 0.94)
    var enhance = EnhanceSettings.load() {
        didSet {
            guard enhance != oldValue else { return }
            enhance.save()
            stage.surface.settings = enhance
            // 在这个视频里开关过：下次打开这个视频还是这样
            if enhance.on != oldValue.on, !videoKey.isEmpty {
                var saved = UserDefaults.standard.dictionary(forKey: "enhanceByVideo") as? [String: Bool] ?? [:]
                saved[videoKey] = enhance.on
                UserDefaults.standard.set(saved, forKey: "enhanceByVideo")
            }
        }
    }
    /// 没开关过画质增强的视频，打开时默认开着
    private(set) var enhanceByDefault = UserDefaults.standard.bool(forKey: "enhanceByDefault")
    /// 控制栏显示着才刷新进度，藏起来时省电
    var controlsVisible = true { didSet { if controlsVisible { publish() } } }

    /// 通知网页
    @ObservationIgnored var notify: ((String, [String: Any]) -> Void)?
    /// 放到一半断了：去看看是不是电脑连不上、有没有别的地址，返回 true 表示正在看
    @ObservationIgnored var serverLost: (() -> Bool)?
    @ObservationIgnored let stage = VideoStage()

    private enum Attempt { case system, ffmpeg, remote }

    @ObservationIgnored private let system = SystemKernel()
    @ObservationIgnored private var ffmpeg: FFmpegKernel?
    @ObservationIgnored private var kernel: (any Kernel)?
    @ObservationIgnored private var attempt = Attempt.system
    @ObservationIgnored private var attempts: [Attempt] = []
    /// 这个视频从头试的顺序
    @ObservationIgnored private var plan: [Attempt] = []
    /// 等着看电脑还连不连得上的那次出错
    @ObservationIgnored private var heldFailure: String?
    /// 刚换了电脑地址：这之前网页（新地址）再发来同一个视频的 open，接上正在放的，不从头开
    @ObservationIgnored private var reattachUntil = 0.0
    /// 换地址后网页还没接上，用户就关掉了：网页再要打开时不理
    @ObservationIgnored private var closedEarly = false
    @ObservationIgnored private var keepSubtitlesUntil = 0.0
    /// 等了很久还是连不上：停在原处，点播放再重新打开
    @ObservationIgnored private var offline = false
    @ObservationIgnored private var request: MediaRequest?
    @ObservationIgnored private var fallback: URL?
    @ObservationIgnored private var ready = false
    /// 用户想放着还是暂停着
    @ObservationIgnored private var wantsPlay = true
    @ObservationIgnored private var leftAt: Double?
    @ObservationIgnored private var retriedAt = 0.0
    @ObservationIgnored private weak var attachedItem: AVPlayerItem?
    @ObservationIgnored private weak var attachedView: UIView?
    @ObservationIgnored private var infoTask: Task<Void, Never>?
    @ObservationIgnored private var pip: AVPictureInPictureController?
    @ObservationIgnored private var nowPlaying: MPNowPlayingSession?
    /// 系统锁屏、控制中心显示的片名、作者、封面
    @ObservationIgnored private var mediaInfo: [String: Any] = [:]
    /// 设了锁屏码、又没关掉「隐藏正在播放的片名」：对系统只说是 Ultimate
    private var nowPlayingInfo: [String: Any] {
        AppLock.shared.hidesMedia ? [MPMediaItemPropertyTitle: "Ultimate"] : mediaInfo
    }
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var position = 0.0
    @ObservationIgnored private var temporaryRate: Float?
    @ObservationIgnored private var lastNotified = 0.0
    @ObservationIgnored private var watched = 0.0
    @ObservationIgnored private var lastTick = 0.0
    @ObservationIgnored private var lastSecond = 0.0
    @ObservationIgnored private var meter = NetworkMeter()
    @ObservationIgnored private var seekTarget: Double?
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var oriented = false
    @ObservationIgnored private var videoKey = ""
    @ObservationIgnored private var pipOrientation: UIInterfaceOrientationMask?
    @ObservationIgnored private var pendingOrientation: UIInterfaceOrientationMask?
    /// 小窗里显示的字幕（特效字幕也给纯文字）
    @ObservationIgnored private var pipSubtitle = ""
    @ObservationIgnored private var pipCaptions: [PipCaptionView] = []
    @ObservationIgnored private var pipCaptionPlaced = false
    @ObservationIgnored private var inBackground = false
    @ObservationIgnored private var lastBeat: ContinuousClock.Instant?
    @ObservationIgnored private var pausedAt: ContinuousClock.Instant?
    /// 在后台被系统冻结过（解码器、本机转发都收走了），画面还没重新接上
    @ObservationIgnored private var stale = false
    @ObservationIgnored private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    @ObservationIgnored private var sleepEnds = Date.distantFuture
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var cues: [Cue] = []
    @ObservationIgnored private var thumbBase = ""
    @ObservationIgnored private var thumbQuery = ""
    @ObservationIgnored private var thumbBatch = ""
    @ObservationIgnored private var thumbBatchSize = 1
    @ObservationIgnored private var thumbTask: Task<Void, Never>?
    @ObservationIgnored private let seekFrames = SeekFrames()
    /// 正拖到哪里、显示的是哪一张
    @ObservationIgnored private var thumbAt: Double?
    @ObservationIgnored private var thumbShown: Int?
    /// 这次播放是从哪个详情页点的，"" 是不从详情页来的
    @ObservationIgnored private var reserved: String?
    @ObservationIgnored private var pages: Set<String> = []
    @ObservationIgnored private var closedAt = -100.0
    @ObservationIgnored private var landscape = false
    /// 这次全屏是转屏进来的
    @ObservationIgnored private var byRotation = false
    /// 用户按了「旋转屏幕」：横竖由他定，不跟着退出
    @ObservationIgnored private var byHand = false
    @ObservationIgnored private var storyboard: Storyboard?
    @ObservationIgnored private var sheets: [URL: UIImage] = [:]

    private struct AssScript {
        let key: Int
        let text: String
        let defaultFont: String
        var files: [URL]?
    }
    @ObservationIgnored private var assScript: AssScript?
    @ObservationIgnored private var assWanted = 0
    @ObservationIgnored private var assShown = 0

    override init() {
        super.init()
        stage.surface.settings = enhance
        stage.surface.onStatus = { [weak self] in self?.status = $0 }
        applyBackgroundAudio()
        seekFrames.loader = { [weak self] points, exact in await self?.loadFrames(points, exact) ?? SeekFrames.Answer() }
        seekFrames.onChange = { [weak self] in self?.showNearestFrame() }
        let center = NotificationCenter.default
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        center.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.deviceTurned() }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.inBackground = true
                // 放着的时候可能刚设了锁屏码、改了「隐藏正在播放的片名」
                if self.isOpen { self.kernel?.setNowPlaying(self.nowPlayingInfo) }
                guard self.isOpen, !self.pictureInPicture else { return }
                self.leftAt = CACurrentMediaTime()
                guard self.backgroundAudio else { return }
                self.stage.surface.suspended = true
            }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stage.surface.suspended = false }
        }
        center.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.beat()
                self.inBackground = false
                if let mask = self.pendingOrientation {
                    self.pendingOrientation = nil
                    if self.isOpen, !self.pictureInPicture { Orientation.lock(mask) }
                }
                self.returned()
            }
        }
        // 系统的小窗窗口：字幕加在它上面
        center.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let window = note.object as? UIWindow, PipWindows.isSure(window) else { return }
                if self?.pictureInPicture == true { self?.showPipCaption() }
            }
        }
        stage.onGravity = { [weak self] in self?.kernel?.setGravity($0) }
        stage.ass.clock = { [weak self] in
            guard let self, let kernel = self.kernel else { return 0 }
            return (self.seeking || self.seekTarget != nil ? self.position : kernel.time) - self.subtitleOffset
        }
    }

    // ---------- 网页发来的指令

    func open(_ data: [String: Any], cookies: [HTTPCookie], server: Server) {
        guard let url = URL(string: data["url"] as? String ?? "") else { return }
        if CACurrentMediaTime() < reattachUntil {
            if closedEarly {
                closedEarly = false
                reattachUntil = 0
                notify?("close", ["time": position])
                return
            }
            if isOpen, url == request?.url {
                reattachUntil = 0
                return reattach(data)
            }
        }
        // 网页重新打开后给的地址变了（比如没记住选的画质）：换过去，暂停着的还是暂停
        let keepPaused = CACurrentMediaTime() < reattachUntil && isOpen && ready && !isPlaying && data["videoId"] as? String == videoId
        reattachUntil = 0
        placeForOpen()
        closedEarly = false
        heldFailure = nil
        offline = false
        let start = data["start"] as? Double ?? 0
        request = MediaRequest(url: url, start: start, cookies: cookies, server: server)
        wantsPlay = !keepPaused
        fallback = (data["fallback"] as? String).flatMap { URL(string: $0) }
        videoKey = ""
        let key = data["videoKey"] as? String ?? ""
        let saved = (UserDefaults.standard.dictionary(forKey: "enhanceByVideo") as? [String: Bool])?[key]
        enhance.on = saved ?? enhanceByDefault
        videoKey = key
        oriented = isOpen
        resetLoop()
        position = start
        time = start
        duration = 0
        bufferedEnd = 0
        status = ""
        details = MediaDetails()
        cues = []
        subtitleText = ""
        subtitles = []
        activeSubtitle = ""
        loadingSubtitle = ""
        assScript = nil
        assWanted = 0
        updateAss()
        thumbBase = ""
        thumbBatch = ""
        seekFrames.reset()
        storyboard = nil
        sheets = [:]
        thumbnail = nil
        thumbShown = nil
        audioTracks = []
        activeAudio = nil
        rotation = 0
        mirror = false
        stage.rotation = 0
        stage.mirror = false
        stage.videoSize = .zero
        update(data)

        mediaInfo = [MPMediaItemPropertyTitle: title]
        if let artist = data["artist"] as? String, !artist.isEmpty { mediaInfo[MPMediaItemPropertyArtist] = artist }
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        isOpen = true
        if details.width > 0 { orient(details.width, details.height) }
        startTimer()
        // 系统播放器认得的封装先用系统的，最省电；不认得的（mkv / avi 等）用 FFmpeg；都不行再让电脑换封装
        var file = data["file"] as? String ?? ""
        if file.isEmpty { file = episodes.first { $0.index == currentEpisode }?.name ?? "" }
        plan = Self.foreign.contains(file.split(separator: ".").last?.lowercased() ?? "") ? [.ffmpeg, .remote] : [.system, .ffmpeg, .remote]
        attempts = plan
        startNext(at: start)
        loadArtwork(data["artwork"] as? String ?? "")
    }

    /// 系统播放器不认得的封装
    private static let foreign: Set<String> = [
        "mkv", "webm", "avi", "wmv", "asf", "flv", "rm", "rmvb", "mpg", "mpeg", "vob", "ts", "m2ts", "mts", "ogv", "ogm", "divx"
    ]

    /// 同一台电脑换了地址（主地址、备用地址切换）：视频换成新地址，从现在的位置接着放，暂停着的还暂停。
    func retarget(to new: Server, cookies: [HTTPCookie]) {
        guard isOpen, var next = request else { return }
        let old = next.server
        func movedText(_ text: String) -> String {
            text.hasPrefix(old.origin + "/") ? new.origin + text.dropFirst(old.origin.count) : text
        }
        func moved(_ url: URL) -> URL { URL(string: movedText(url.absoluteString)) ?? url }
        let before = next.url
        next.server = new
        next.cookies = cookies
        next.url = moved(before)
        request = next
        fallback = fallback.map { moved($0) }
        thumbBase = movedText(thumbBase)
        thumbBatch = movedText(thumbBatch)
        seekFrames.restart()
        if var board = storyboard {
            board.urls = board.urls.map { moved($0) }
            storyboard = board
        }
        heldFailure = nil
        retriedAt = 0
        closedEarly = false
        reattachUntil = CACurrentMediaTime() + 90
        // 不在这台电脑上的视频（第三方直链）不受影响，接着放
        guard next.url != before else { return }
        offline = false
        restart()
    }

    /// 网页的进程被系统收走、正在重新打开：放着的不受影响，等网页打开了再接上（见 open）
    func pageRestarting() {
        guard isOpen else { return }
        closedEarly = false
        reattachUntil = CACurrentMediaTime() + 90
    }

    /// 从现在的位置重新打开；之前能放的那种方式先试
    private func restart() {
        attempts = plan.firstIndex(of: attempt).map { ready ? Array(plan[$0...]) : plan } ?? plan
        startNext(at: position)
    }

    /// 换地址后、网页重新打开后又打开了同一个视频：接着放，只更新网页给的信息
    private func reattach(_ data: [String: Any]) {
        var data = data
        // 倍速以正在放的为准
        data["rate"] = nil
        keepSubtitlesUntil = CACurrentMediaTime() + 15
        update(data)
        notify?("rate", ["rate": rate])
        notifyTime(force: true)
    }

    /// 看完了：没有换地址。连得上又断过就接着放，不然按原来的出错处理。
    func serverSettled(found: Bool, outage: Bool) {
        guard let message = heldFailure, isOpen else { return }
        heldFailure = nil
        if found {
            outage ? restart() : failed(message)
        } else if duration > 0 {
            // 放到一半断的：别关掉，电脑连上了还能接着看
            offline = true
            buffering = false
            pause()
            flash("连不上电脑，点播放再试")
        } else {
            failed(message)
        }
    }

    /// 标题、分集、设置等，可以只给一部分。
    func update(_ data: [String: Any]) {
        if let v = data["title"] as? String { title = v }
        if let v = data["videoId"] as? String, !v.isEmpty, v != videoId { videoId = v }
        if let v = data["hasPrev"] as? Bool { hasPrev = v }
        if let v = data["hasNext"] as? Bool { hasNext = v }
        updateTrackCommands()
        if let v = data["currentEpisode"] as? Int { currentEpisode = v }
        if let v = data["quality"] as? Int { quality = v }
        if let v = data["rate"] as? Double { rate = Float(v) }
        if let v = data["seekStep"] as? Double { seekStep = v }
        if let v = data["pressRate"] as? Double { pressRate = Float(v) }
        if let v = (data["playMode"] as? String).flatMap(PlayMode.init(rawValue:)) { playMode = v }
        if let v = data["skip"] as? [String: Any] { skip = SkipRange(v) }
        if let v = (data["aspect"] as? String).flatMap(Aspect.init(rawValue:)) {
            aspect = v
            stage.aspect = v
        }
        if let v = data["hoverPreview"] as? Bool { hoverPreview = v }
        if let v = data["showInfo"] as? Bool { showInfo = v }
        if let v = data["gestures"] as? Bool { gestures = v }
        if let v = data["bufferAhead"] as? String { bufferAhead = Int(v) ?? 0 }
        if let v = data["subPrefs"] as? [String: Any] { subtitleStyle = SubtitleStyle(v) }
        if data["sleep"] as? String == "off" { sleep = .off }
        let thumbs = (thumbBase, thumbQuery)
        if let v = data["thumbBase"] as? String { thumbBase = v }
        if let v = data["thumbQuery"] as? String { thumbQuery = v }
        if let v = data["thumbBatch"] as? String { thumbBatch = v }
        if let v = data["thumbBatchSize"] as? Int { thumbBatchSize = v }
        if thumbs != (thumbBase, thumbQuery) { seekFrames.reset() }
        if let v = Storyboard(data["storyboard"] as? [String: Any]) { storyboard = v }
        if let list = data["qualities"] as? [[String: Any]] {
            qualities = list.enumerated().map { Quality(value: $1["value"] as? Int ?? $0, name: $1["name"] as? String ?? "画质 \($0 + 1)") }
        }
        if let list = data["episodes"] as? [[String: Any]] {
            episodes = list.compactMap {
                guard let index = $0["index"] as? Int else { return nil }
                return Episode(index: index, label: $0["label"] as? String ?? "\(index)", name: $0["name"] as? String ?? "")
            }
        }
        details.merge(data)
        prepareFrames()
    }

    func setSubtitles(_ data: [String: Any]) {
        // 换地址后网页刚打开、字幕还没取到：先留着正在用的
        if CACurrentMediaTime() < keepSubtitlesUntil, (data["list"] as? [Any])?.isEmpty != false { return }
        subtitles = (data["list"] as? [[String: Any]] ?? []).compactMap {
            guard let id = $0["id"] as? String else { return nil }
            return SubtitleOption(id: id, label: $0["label"] as? String ?? id, detail: $0["detail"] as? String ?? "",
                                  disabled: $0["disabled"] as? Bool ?? false)
        }
        activeSubtitle = data["active"] as? String ?? ""
        loadingSubtitle = data["loading"] as? String ?? ""
        subtitleOffset = data["offset"] as? Double ?? 0
        cues = (data["cues"] as? [[String: Any]] ?? []).compactMap {
            guard let start = $0["start"] as? Double, let end = $0["end"] as? Double, let text = $0["text"] as? String
            else { return nil }
            return Cue(start: start, end: end, text: text)
        }
        assWanted = data["ass"] as? Int ?? 0
        updateAss()
        updateSubtitle()
    }

    /// 特效字幕：字体下齐了再显示。下过的字体存在手机上，下次直接用。
    func setAss(_ data: [String: Any]) {
        guard let key = data["key"] as? Int, let text = data["text"] as? String, let request else { return }
        // 换地址后网页的编号从头数，可能和正在用的重复
        if assShown == key, assScript?.text != text {
            assShown = 0
            stage.ass.unload()
        }
        assScript = AssScript(key: key, text: text, defaultFont: data["defaultFont"] as? String ?? "", files: nil)
        let urls = (data["fonts"] as? [String] ?? []).compactMap { URL(string: $0) }
        Task { @MainActor [weak self] in
            var files: [URL] = []
            for url in urls {
                if let file = await Self.font(url, request) { files.append(file) }
            }
            guard let self, self.assScript?.key == key else { return }
            self.assScript?.files = files
            self.updateAss()
        }
    }

    private static func font(_ url: URL, _ request: MediaRequest) async -> URL? {
        let folder = URL.cachesDirectory.appending(path: "fonts")
        let file = folder.appending(path: url.lastPathComponent)
        if FileManager.default.fileExists(atPath: file.path()) { return file }
        guard let data = await fetch(url, request) else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do { try data.write(to: file, options: .atomic) } catch { return nil }
        return file
    }

    private func updateAss() {
        if assWanted != 0, let script = assScript, script.key == assWanted, let files = script.files {
            guard assShown != script.key else { return }
            assShown = script.key
            stage.ass.load(script.text, fonts: files, defaultFont: script.defaultFont)
        } else if assWanted == 0, assShown != 0 {
            assShown = 0
            stage.ass.unload()
        }
    }

    func close() {
        guard isOpen else { return }
        notifyTime(force: true)
        isOpen = false
        closedAt = CACurrentMediaTime()
        thumbAt = nil
        thumbnail = nil
        seekFrames.reset()
        heldFailure = nil
        closedEarly = CACurrentMediaTime() < reattachUntil
        timer?.invalidate()
        timer = nil
        resetLoop()
        infoTask?.cancel()
        pip?.stopPictureInPicture()
        pip = nil
        kernel?.stop()
        kernel = nil
        stage.surface.detach()
        attachedItem = nil
        attachedView = nil
        assWanted = 0
        updateAss()
        nowPlaying = nil
        sleep = .off
        sleepRemaining = ""
        isPlaying = false
        pictureInPicture = false
        stale = false
        endBackgroundTask()
        UIApplication.shared.isIdleTimerDisabled = false
        pendingOrientation = nil
        pipOrientation = nil
        hidePipCaption()
        Orientation.unlock()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        notify?("close", ["time": position])
    }

    /// 正在放第几集：地址里带的（只有一集的没有）
    var episodeInAddress: String? {
        request.flatMap { URLComponents(url: $0.url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "episode" }?.value }
    }

    // ---------- 播放

    func play() {
        wantsPlay = true
        if offline {
            offline = false
            return restart()
        }
        beat()
        // 锁屏上接着放：冻结过的话本机转发已经断了
        if let kernel, kernel.needsReload || (stale && ready && kernel.usesLoopback) { return reload() }
        kernel?.play(rate: rate)
    }

    func pause() {
        wantsPlay = false
        kernel?.pause()
    }

    /// 从后台回来：画面没了就从原来的位置重新打开，暂停着的还是暂停。
    private func returned() {
        guard let left = leftAt else { return }
        leftAt = nil
        guard isOpen, !pictureInPicture, let kernel else { return }
        // 锁屏上按的暂停，有的不经过这里
        if ready, !kernel.isPlaying { wantsPlay = false }
        let frozen = stale
        stale = false
        if kernel.needsReload || (ready && kernel.usesLoopback && !kernel.isPlaying && (frozen || CACurrentMediaTime() - left > 5)) {
            return reload()
        }
        stage.surface.refresh()
        // 暂停着不会自己出画面，原地跳一下
        if ready, !kernel.isPlaying { seek(position) }
    }

    private func reload() {
        attempts.insert(attempt, at: 0)
        startNext(at: position)
    }

    /// 定时器每次都来报到：在后台隔了好几秒没来，就是被系统冻结过
    private func beat() {
        let now = ContinuousClock.now
        if inBackground, let lastBeat, lastBeat.duration(to: now) > .seconds(3) { stale = true }
        lastBeat = now
    }

    /// 小窗里暂停久了，系统会冻结 App，收走解码器和本机转发，再播放就只剩声音：从现在的位置重新接上画面。
    private func revive() {
        guard let kernel else { return }
        stale = false
        pausedAt = nil
        wantsPlay = kernel.isPlaying
        if !seeking, seekTarget == nil, kernel.time > 0 { position = kernel.time }
        // 重新打开时有一会没声音，别让系统趁机又冻结
        endBackgroundTask()
        backgroundTask = UIApplication.shared.beginBackgroundTask { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
        kernel.revivesBySeeking ? seek(position) : reload()
    }

    private func endBackgroundTask() {
        if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
        backgroundTask = .invalid
    }

    func toggle() {
        if isPlaying {
            pause()
        } else {
            if duration > 0, position > duration - 0.5 { seek(0) }
            play()
        }
    }

    func setRate(_ value: Float) {
        rate = value
        if isPlaying { kernel?.play(rate: value) }
        notify?("rate", ["rate": value])
    }

    /// 现在这个视频最高几倍速
    var maxRate: Float { kernel?.maxRate ?? 4 }
    var pressRates: [Float] { SurfaceView.pressRates.filter { $0 <= maxRate } }

    /// 长按时的临时倍速，nil 恢复。
    func holdRate(_ value: Float?) {
        guard value != temporaryRate else { return }
        temporaryRate = value
        if isPlaying { kernel?.play(rate: value ?? rate) }
    }

    func seek(_ target: Double) {
        let t = max(0, duration > 0 ? min(target, duration - 0.1) : target)
        position = t
        time = t
        seekTarget = t
        performSeek()
    }

    func jump(_ seconds: Double) { seek(position + seconds) }

    /// 连续拖动时，一次跳转完成后再跳到最新位置。
    private func performSeek() {
        guard !seeking, let t = seekTarget, let kernel else { return }
        seeking = true
        seekTarget = nil
        kernel.seek(t) { [weak self] in
            guard let self else { return }
            self.seeking = false
            self.updateSubtitle()
            self.performSeek()
            if self.ready { self.endBackgroundTask() }
        }
    }

    // ---------- A-B 循环（和安卓的播放器一样）

    /// 底部的按钮：定 A → 定 B（开始循环）→ 取消
    func loopQuick() {
        if loop.a == nil { markA() } else if loop.b == nil { markB() } else { clearLoop() }
    }

    func markA() {
        let a = max(0, position)
        loop.a = a
        if let b = loop.b, b <= a + 0.3 { loop.b = nil }
        loop.done = 0
        flash("A 点 \(clock(a))" + (loop.b == nil ? "，再按一次定 B 点" : ""))
    }

    func markB() {
        let a = loop.a ?? 0
        guard position > a + 0.3 else { return flash("B 点要在 A 点之后") }
        loop = ABLoop(a: a, b: position)
        flash("A-B 循环 \(clock(a)) - \(clock(position))")
        // 刚定完 B 就回到 A 开始第一遍，暂停着定的也开始放
        wantsPlay = true
        startLap()
    }

    func nudgeA(_ delta: Double) {
        guard let a = loop.a else { return }
        let next = max(0, min(a + delta, loop.b.map { $0 - 0.3 } ?? .infinity))
        loop.a = next
        flash("A 点 \(clockTenths(next))")
    }

    func nudgeB(_ delta: Double) {
        guard let b = loop.b else { return }
        let next = max((loop.a ?? 0) + 0.3, min(b + delta, duration > 0 ? duration : .infinity))
        loop.b = next
        flash("B 点 \(clockTenths(next))")
    }

    func clearLoop() {
        // 正停在 A 点等着下一遍：接着放
        let waiting = loopTask != nil
        resetLoop()
        if waiting, wantsPlay { kernel?.play(rate: rate) }
        flash("A-B 循环已取消")
    }

    func jumpToA() {
        guard let a = loop.a else { return }
        seek(a)
        play()
    }

    func setLoopTimes(_ value: Int) {
        loopTimes = value
        loop.done = 0
    }

    func setLoopPause(_ value: Double) { loopPause = value }

    var loopSummary: String {
        guard let a = loop.a else { return "" }
        guard let b = loop.b else { return "A " + clockTenths(a) }
        let laps = loopTimes > 0 ? " · \(min(loop.done + 1, loopTimes))/\(loopTimes)" : ""
        return clockTenths(a) + " - " + clockTenths(b) + laps
    }

    private func resetLoop() {
        loopTask?.cancel()
        loopTask = nil
        loop = ABLoop()
    }

    /// 到了 B 点：数一遍，遍数够了就接着往下放，不然回到 A
    private func loopBack() {
        loop.done += 1
        if loopTimes > 0, loop.done >= loopTimes {
            resetLoop()
            flash("A-B 循环播完 \(loopTimes) 遍")
        } else {
            startLap()
        }
    }

    private func startLap() {
        guard let a = loop.a, loop.active, let kernel else { return }
        loopTask?.cancel()
        loopTask = nil
        guard loopPause > 0 else {
            seek(a)
            kernel.play(rate: temporaryRate ?? rate)
            return
        }
        kernel.pause()
        seek(a)
        loopTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(self?.loopPause ?? 0))
            guard !Task.isCancelled, let self else { return }
            self.loopTask = nil
            // 停着的时候自己按了暂停，就不再往下放
            if self.isOpen, self.wantsPlay { self.kernel?.play(rate: self.rate) }
        }
    }

    func selectEpisode(_ episode: Episode) { notify?("episode", ["index": episode.index]) }
    func previous() { notify?("prev", [:]) }
    func next() { notify?("next", [:]) }
    func selectSubtitle(_ id: String) { notify?("subtitle", ["id": id]) }
    func selectAudio(_ track: AudioTrack) { kernel?.selectAudio(track.id) }

    func addSubtitleFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), data.count < 32 << 20 else { return flash("字幕文件读取失败") }
        notify?("subfile", ["name": url.lastPathComponent, "data": data.base64EncodedString()])
    }

    func flash(_ text: String) {
        let value = Toast(text: text)
        toast = value
        toastTask?.cancel()
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { self?.toast = nil }
        }
    }

    func togglePictureInPicture() {
        if let pip, pip.isPictureInPictureActive { return pip.stopPictureInPicture() }
        if pip == nil { makePip() }
        guard let pip else { return flash("这个视频不能小窗播放") }
        Task { @MainActor [weak self] in
            // 刚建好的要等一下才能用
            for _ in 0..<20 where !pip.isPictureInPicturePossible { try? await Task.sleep(for: .milliseconds(50)) }
            guard let self, self.pip === pip else { return }
            pip.isPictureInPicturePossible ? pip.startPictureInPicture() : self.flash("这个视频不能小窗播放")
        }
    }

    private func makePip() {
        dropPip()
        guard let kernel, AVPictureInPictureController.isPictureInPictureSupported() else { return }
        pip = kernel.makePictureInPicture(stage.surface.playerLayer)
        pip?.canStartPictureInPictureAutomaticallyFromInline = !backgroundAudio
        pip?.delegate = self
    }

    private func dropPip() {
        pip?.canStartPictureInPictureAutomaticallyFromInline = false
        pip?.delegate = nil
        pip = nil
    }

    func toggleBackgroundAudio() {
        backgroundAudio.toggle()
        UserDefaults.standard.set(backgroundAudio, forKey: "backgroundAudio")
        applyBackgroundAudio()
        flash(backgroundAudio ? "后台播放：开，退出应用只放声音" : "后台播放：关")
    }

    private func applyBackgroundAudio() {
        // FFmpeg 内核在后台本来就接着放声音
        system.player.audiovisualBackgroundPlaybackPolicy = backgroundAudio ? .continuesIfPossible : .automatic
        // 只把自动小窗的开关关掉不管用，退出应用还是会弹：后台播放时干脆不留小窗，要用时再建
        if pictureInPicture {
            if backgroundAudio { pip?.stopPictureInPicture() }
        } else if backgroundAudio {
            dropPip()
        } else if attachedItem != nil || attachedView != nil {
            makePip()
        }
    }

    func setEnhanceByDefault(_ value: Bool) {
        enhanceByDefault = value
        UserDefaults.standard.set(value, forKey: "enhanceByDefault")
    }

    /// 关着时选了某一项就当作打开
    func changeEnhance(on turnsOn: Bool, _ change: (inout EnhanceSettings) -> Void) {
        var next = enhance
        change(&next)
        if turnsOn { next.on = true }
        enhance = next
    }

    func toggleOrientation() {
        byHand = true
        Orientation.lock(stage.bounds.width > stage.bounds.height ? .portrait : .landscape)
    }

    func capture() {
        Task { @MainActor in
            guard let image = await stage.surface.capture() else { return flash("这个视频截不了图") }
            guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
                return flash("没有相册权限，请在系统设置里打开")
            }
            do {
                try await Self.save(image)
                flash("截图已存到相册")
            } catch {
                flash("截图保存失败")
            }
        }
    }

    nonisolated private static func save(_ image: UIImage) async throws {
        try await PHPhotoLibrary.shared().performChanges { PHAssetChangeRequest.creationRequestForAsset(from: image) }
    }

    // ---------- 设置：改完通知网页记下来

    private func store(_ key: String, _ value: Any) { notify?("set", ["key": key, "value": value]) }

    func setAspect(_ value: Aspect) {
        aspect = value
        stage.aspect = value
        store("aspect", value.rawValue)
        flash("画面比例：\(value.label)")
    }

    func cycleAspect() {
        let all = Aspect.allCases
        setAspect(all[((all.firstIndex(of: aspect) ?? 0) + 1) % all.count])
    }

    func rotatePicture(_ degrees: Int) {
        rotation = (rotation + degrees + 360) % 360
        stage.rotation = rotation
    }

    func toggleMirror() {
        mirror.toggle()
        stage.mirror = mirror
    }

    func resetPicture() {
        rotation = 0
        mirror = false
        stage.rotation = 0
        stage.mirror = false
    }

    func setPlayMode(_ value: PlayMode) {
        playMode = value
        store("playMode", value.rawValue)
    }

    func setQuality(_ value: Quality) {
        quality = value.value
        store("quality", value.value)
    }

    func setSkip(_ change: (inout SkipRange) -> Void) {
        change(&skip)
        skip.intro = max(0, skip.intro.rounded())
        skip.outro = max(0, skip.outro.rounded())
        store("skip", skip.data)
    }

    func setSleep(_ value: SleepMode) {
        sleep = value
        sleepRemaining = ""
        if case let .minutes(minutes) = value { sleepEnds = .now + Double(minutes) * 60 }
        // 到点由 App 自己暂停，只有「播完这集」要网页配合
        store("sleep", value == .episode ? "episode" : "off")
        switch value {
        case .off: flash("定时关闭：关")
        case .episode: flash("播完这集后暂停")
        case let .minutes(minutes): flash("\(minutes) 分钟后暂停")
        }
    }

    func setSubtitleOffset(_ value: Double) {
        subtitleOffset = (value * 10).rounded() / 10
        store("subOffset", subtitleOffset)
        updateSubtitle()
    }

    func setSubtitleStyle(_ change: (inout SubtitleStyle) -> Void) {
        change(&subtitleStyle)
        store("subPrefs", subtitleStyle.data)
    }

    func setSeekStep(_ value: Double) {
        seekStep = value
        store("seekStep", value)
    }

    func setPressRate(_ value: Float) {
        pressRate = value
        store("pressRate", value)
    }

    func setHoverPreview(_ value: Bool) {
        hoverPreview = value
        store("hoverPreview", value)
    }

    func setShowInfo(_ value: Bool) {
        showInfo = value
        store("showInfo", value)
    }

    func setGestures(_ value: Bool) {
        gestures = value
        store("gestures", value)
    }

    // ---------- 显示用

    var kernelName: String { kernel?.name ?? "" }

    var chips: [String] {
        guard showInfo else { return [] }
        var list: [String] = []
        if !details.codec.isEmpty { list.append(details.codec.uppercased().replacingOccurrences(of: "HEVC", with: "H265")) }
        list.append(resolutionLabel(details.width, details.height))
        if details.fps > 0 { list.append("\(Int(details.fps.rounded()))FPS") }
        if details.hdr { list.append("HDR") }
        if details.kbps > 0 { list.append("\(details.kbps)kbps") }
        return list.filter { !$0.isEmpty }
    }

    /// 片头片尾在进度条上的位置，0–1
    var skipMarks: [Double] {
        guard skip.enabled, duration > 0 else { return [] }
        return [skip.intro / duration, skip.outro > 0 ? 1 - skip.outro / duration : 0].filter { $0 > 0 && $0 < 1 }
    }

    /// 拖动进度条时的预览图，由电脑截好。
    func loadThumbnail(at t: Double?) {
        thumbTask?.cancel()
        thumbAt = t
        guard let t, hoverPreview, let request else {
            thumbnail = nil
            return
        }
        if let board = storyboard {
            let index = min(board.count - 1, Int(max(0, t) / board.interval))
            let perSheet = board.columns * board.rows
            let sheet = board.urls[min(board.urls.count - 1, index / perSheet)]
            thumbTask = Task { @MainActor [weak self] in
                guard let image = await self?.sheetImage(sheet, request), !Task.isCancelled, let cg = image.cgImage else { return }
                let cell = index % perSheet
                let width = cg.width / board.columns, height = cg.height / board.rows
                let rect = CGRect(x: cell % board.columns * width, y: cell / board.columns * height, width: width, height: height)
                if let part = cg.cropping(to: rect) { self?.thumbnail = UIImage(cgImage: part) }
            }
            return
        }
        guard !thumbBase.isEmpty else { return }
        prepareFrames()
        seekFrames.want(t)
        showNearestFrame()
    }

    /// 开始放就在后台铺一批预览图，拖到哪里都马上有相近的
    private func prepareFrames() {
        guard isOpen, ready, hoverPreview, storyboard == nil, !thumbBase.isEmpty else { return }
        seekFrames.prepare(duration: duration, batchSize: thumbBatch.isEmpty ? 1 : thumbBatchSize)
    }

    private func showNearestFrame() {
        guard let t = thumbAt, storyboard == nil, let ms = seekFrames.nearest(t), let data = seekFrames.images[ms] else { return }
        if ms == thumbShown, thumbnail != nil { return }
        guard let image = UIImage(data: data) else { return }
        thumbShown = ms
        thumbnail = image
    }

    private struct FrameBatch: Decodable {
        struct Frame: Decodable {
            let ms: Int
            let data: Data
        }
        struct Body: Decodable { let frames: [Frame] }
        let data: Body
    }

    private func loadFrames(_ points: [Int], _ exact: Bool) async -> SeekFrames.Answer {
        guard let request else { return SeekFrames.Answer() }
        let tail = "exact=\(exact ? 1 : 0)\(thumbQuery)"
        if points.count > 1 {
            let at = points.map(String.init).joined(separator: ",")
            guard let url = URL(string: "\(thumbBatch)?at=\(at)&\(tail)"), let (data, status) = await Self.get(url, request), status == 200,
                  let batch = try? JSONDecoder().decode(FrameBatch.self, from: data) else { return SeekFrames.Answer() }
            return SeekFrames.Answer(images: Dictionary(batch.data.frames.map { ($0.ms, $0.data) }) { a, _ in a }, answered: true)
        }
        guard let ms = points.first, let url = URL(string: "\(thumbBase)/\(ms).jpg?\(tail)"),
              let (data, status) = await Self.get(url, request) else { return SeekFrames.Answer() }
        return SeekFrames.Answer(images: status == 200 ? [ms: data] : [:], answered: status == 200 || status == 404)
    }

    private func sheetImage(_ url: URL, _ request: MediaRequest) async -> UIImage? {
        if let image = sheets[url] { return image }
        guard let data = await Self.fetch(url, request), let image = UIImage(data: data) else { return nil }
        sheets[url] = image
        return image
    }

    private static func fetch(_ url: URL, _ request: MediaRequest) async -> Data? {
        guard let (data, status) = await get(url, request), status == 200 else { return nil }
        return data
    }

    private static func get(_ url: URL, _ request: MediaRequest) async -> (Data, Int)? {
        var get = URLRequest(url: url)
        HTTPCookie.requestHeaderFields(with: request.cookies.filter { $0.matches(url) })
            .forEach { get.setValue($1, forHTTPHeaderField: $0) }
        guard let (data, response) = try? await Net.session(pin: request.server.pin).data(for: get),
              let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
        return (data, status)
    }

    // ---------- 内部

    private func startNext(at start: Double) {
        guard isOpen, var next = request else { return }
        var chosen: (any Kernel)?
        while chosen == nil {
            guard !attempts.isEmpty else { return giveUp("放不了这个视频") }
            attempt = attempts.removeFirst()
            switch attempt {
            case .system:
                chosen = system
            case .ffmpeg:
                if ffmpeg == nil { ffmpeg = FFmpegKernel() }
                chosen = ffmpeg
            case .remote:
                if let fallback {
                    next.url = fallback
                    chosen = system
                }
            }
        }
        guard let picked = chosen else { return }
        // 小窗播放时换集，同一个播放器不能停，一停小窗就关了
        if let kernel, kernel !== picked { kernel.stop() }
        kernel = picked
        picked.delegate = self
        ready = false
        stale = false
        pausedAt = wantsPlay ? nil : pausedAt ?? ContinuousClock.now
        buffering = true
        seeking = false
        seekTarget = nil
        next.start = start
        // 自动：移动数据少下一些
        next.ahead = bufferAhead > 0 ? bufferAhead : Net.metered ? 30 : 40
        next.nowPlaying = nowPlayingInfo
        if picked === system { setupRemote() } else { nowPlaying = nil }
        updateTrackCommands()
        picked.load(next)
        wantsPlay ? picked.play(rate: rate) : picked.pause()
    }

    private func giveUp(_ message: String) {
        notify?("error", ["message": message])
        close()
        // 不是用户关的，网页可以再打开
        closedEarly = false
    }

    private func attach(_ kernel: any Kernel) {
        let item = kernel.avPlayer?.currentItem
        if item != nil || attachedItem != nil, item === attachedItem, kernel.pictureView === attachedView { return }
        attachedItem = item
        attachedView = kernel.pictureView
        stage.surface.attach(kernel.avPlayer, view: kernel.pictureView)
        kernel.setGravity(stage.surface.gravity)
        if pictureInPicture, let pip {
            kernel.refreshPictureInPicture(pip)
        } else {
            backgroundAudio ? dropPip() : makePip()
        }
        loadInfo()
    }

    private func loadInfo() {
        infoTask?.cancel()
        guard let kernel else { return }
        infoTask = Task { @MainActor [weak self] in
            let info = await kernel.sourceInfo()
            guard let self, !Task.isCancelled, kernel === self.kernel, info.width > 0 else { return }
            if !info.decodable, !self.attempts.isEmpty { return self.startNext(at: self.position) }
            self.stage.surface.source = info
            let w = info.turns % 2 == 1 ? info.height : info.width
            let h = info.turns % 2 == 1 ? info.width : info.height
            self.stage.videoSize = CGSize(width: w, height: h)
            if self.details.width == 0 {
                self.details.width = w
                self.details.height = h
                self.details.fps = info.fps
                self.details.hdr = info.isHDR
            }
            self.orient(w, h)
            if kernel.avPlayer == nil, self.enhance.active { self.status = "这个格式用不了画质增强" }
        }
    }

    /// 横版视频自动横屏；换集时不再动
    private func orient(_ w: Int, _ h: Int) {
        guard !oriented, UIDevice.current.userInterfaceIdiom == .phone else { return }
        oriented = true
        // 从详情页点的先在窗口里放，按全屏或转屏时再说
        if w > h, slot.isEmpty { Orientation.lock(.landscape) }
    }

    private func setupRemote() {
        guard nowPlaying == nil else { return }
        let session = MPNowPlayingSession(players: [system.player])
        session.automaticallyPublishesNowPlayingInfo = true
        let commands = session.remoteCommandCenter
        commands.playCommand.addTarget { [weak self] _ in self?.play(); return .success }
        commands.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        commands.togglePlayPauseCommand.addTarget { [weak self] _ in self?.toggle(); return .success }
        commands.skipForwardCommand.preferredIntervals = [NSNumber(value: seekStep)]
        commands.skipBackwardCommand.preferredIntervals = [NSNumber(value: seekStep)]
        commands.skipForwardCommand.addTarget { [weak self] _ in self?.jump(self?.seekStep ?? 10); return .success }
        commands.skipBackwardCommand.addTarget { [weak self] _ in self?.jump(-(self?.seekStep ?? 10)); return .success }
        commands.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            self?.seek(event.positionTime)
            return .success
        }
        commands.nextTrackCommand.addTarget { [weak self] _ in self?.next(); return .success }
        commands.previousTrackCommand.addTarget { [weak self] _ in self?.previous(); return .success }
        session.becomeActiveIfPossible { _ in }
        nowPlaying = session
    }

    /// 锁屏和控制中心：有上一集 / 下一集就显示切集按钮，没有就显示快进快退（系统只放得下一组），进度条都能拖
    private func updateTrackCommands() {
        let any = hasPrev || hasNext
        if let commands = nowPlaying?.remoteCommandCenter {
            commands.previousTrackCommand.isEnabled = hasPrev
            commands.nextTrackCommand.isEnabled = hasNext
            commands.skipForwardCommand.isEnabled = !any
            commands.skipBackwardCommand.isEnabled = !any
        }
        var previous: (@MainActor () -> Void)?
        var next: (@MainActor () -> Void)?
        if hasPrev { previous = { [weak self] in self?.previous() } }
        if hasNext { next = { [weak self] in self?.next() } }
        ffmpeg?.setTracks(previous: previous, next: next)
    }

    private func loadArtwork(_ address: String) {
        guard let url = URL(string: address), url.scheme?.hasPrefix("http") == true, let request else { return }
        Task { @MainActor [weak self] in
            guard let data = await Self.fetch(url, request), let image = UIImage(data: data),
                  let self, self.request?.url == request.url else { return }
            self.mediaInfo[MPMediaItemPropertyArtwork] = Self.artwork(image)
            self.kernel?.setNowPlaying(self.nowPlayingInfo)
        }
    }

    /// 系统会在别的线程来取图
    nonisolated private static func artwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { @Sendable _ in image }
    }

    private func startTimer() {
        guard timer == nil else { return }
        lastBeat = nil
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        beat()
        guard isOpen, let kernel else { return }
        if stale, pictureInPicture, ready, kernel.isPlaying { return revive() }
        let now = CACurrentMediaTime()
        if isPlaying, !buffering, ready, lastTick > 0, now - lastTick < 2 { watched += now - lastTick }
        lastTick = now
        if ready {
            let total = kernel.duration
            if total > 0, abs(total - duration) > 0.05 {
                duration = total
                prepareFrames()
            }
            if !seeking, seekTarget == nil {
                position = kernel.time
                if let b = loop.b, loop.active, loopTask == nil, isPlaying, position >= b - 0.05 { loopBack() }
            }
            updateSubtitle()
            notifyTime(force: false)
            if controlsVisible { publish() }
        }
        guard now - lastSecond >= 1 else { return }
        lastSecond = now
        if controlsVisible { networkSpeed = meter.sample() }
        // 小窗的窗口有时晚一点才出来，也可能换掉
        if pictureInPicture { showPipCaption() }
        guard case .minutes = sleep else { return }
        let left = sleepEnds.timeIntervalSinceNow
        sleepRemaining = clock(left)
        if left <= 0 {
            sleep = .off
            sleepRemaining = ""
            pause()
            flash("定时关闭：已暂停")
        }
    }

    private func publish() {
        guard let kernel, ready else { return }
        if abs(time - position) > 0.04 { time = position }
        let end = kernel.bufferedEnd
        if abs(end - bufferedEnd) > 0.5 { bufferedEnd = end }
    }

    private func notifyTime(force: Bool) {
        let now = CACurrentMediaTime()
        guard ready, force || now - lastNotified > 1 else { return }
        lastNotified = now
        notify?("time", ["time": position, "duration": duration, "playing": isPlaying, "watched": watched, "loop": loop.active])
        watched = 0
    }

    private func updateSubtitle() {
        let t = position - subtitleOffset
        // 几层叠同一句做效果的，只留一句
        var lines: [String] = []
        for cue in cues where cue.start <= t && t < cue.end && !lines.contains(cue.text) { lines.append(cue.text) }
        let text = lines.joined(separator: "\n")
        if text != pipSubtitle {
            pipSubtitle = text
            updatePipCaption()
        }
        // 特效字幕自己画，这里的纯文字只给小窗用
        let shown = assWanted != 0 ? "" : text
        if shown != subtitleText { subtitleText = shown }
    }
}

extension PlayerModel: KernelDelegate {
    func kernelReady(_ kernel: any Kernel) {
        guard isOpen, kernel === self.kernel else { return }
        ready = true
        rate = min(rate, kernel.maxRate)
        if kernel.duration > 0 { duration = kernel.duration }
        prepareFrames()
        attach(kernel)
        loadInfo()
        kernelChanged(kernel)
        notifyTime(force: true)
        if !seeking { endBackgroundTask() }
    }

    func kernelChanged(_ kernel: any Kernel) {
        guard isOpen, kernel === self.kernel else { return }
        let changed = isPlaying != kernel.isPlaying
        if changed {
            isPlaying = kernel.isPlaying
            if !isPlaying {
                pausedAt = ContinuousClock.now
            } else if let pausedAt {
                // 没被冻结，但停得久了解码器也可能被收走
                if inBackground, pictureInPicture, pausedAt.duration(to: ContinuousClock.now) > .seconds(15) { stale = true }
                self.pausedAt = nil
            }
        }
        if buffering != kernel.isBuffering { buffering = kernel.isBuffering }
        if audioTracks != kernel.audioTracks { audioTracks = kernel.audioTracks }
        if activeAudio != kernel.activeAudio { activeAudio = kernel.activeAudio }
        UIApplication.shared.isIdleTimerDisabled = isPlaying
        if changed { notifyTime(force: true) }
    }

    func kernelPictureChanged(_ kernel: any Kernel) {
        guard isOpen, kernel === self.kernel else { return }
        attach(kernel)
    }

    func kernelEnded(_ kernel: any Kernel) {
        guard isOpen, kernel === self.kernel else { return }
        // B 点定在最后：放到头也是回到 A
        if loop.active {
            loopBack()
            if loop.active { return }
        }
        notifyTime(force: true)
        notify?("ended", [:])
    }

    func kernelFailed(_ kernel: any Kernel, message: String) {
        guard isOpen, kernel === self.kernel else { return }
        // 多半是换了网络：先看有没有别的地址能连，别急着换播放方式或放弃
        if serverLost?() == true {
            heldFailure = message
            buffering = true
            return
        }
        failed(message)
    }

    private func failed(_ message: String) {
        guard let kernel else { return }
        // 小窗上的播放、暂停不经过 play / pause；出错时会先停一下，那不算暂停
        if pictureInPicture { wantsPlay = pausedAt.map { $0.duration(to: ContinuousClock.now) < .seconds(2) } ?? true }
        if !ready { return attempts.isEmpty ? giveUp(message) : startNext(at: position) }
        // 暂停着在后台断的：回来再重新打开
        if !wantsPlay, leftAt != nil { return }
        // 片尾缺几帧，当作播完
        if duration > 0, position > duration - 10 { return kernelEnded(kernel) }
        // 放到一半断了：从断的地方重来一次
        let now = CACurrentMediaTime()
        guard now - retriedAt > 20 else { return giveUp(message) }
        retriedAt = now
        attempts.insert(attempt, at: 0)
        startNext(at: position)
    }
}

extension PlayerModel: AVPictureInPictureControllerDelegate {
    /// 退出应用时小窗自动弹出，动画没完 App 就进后台了：先告诉内核，不然它以为没人看，软件解码时只放声音
    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) {
        kernel?.pictureInPictureChanged(true)
        pipCaptionPlaced = false
    }

    func pictureInPictureController(_ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error) {
        kernel?.pictureInPictureChanged(false)
    }

    func pictureInPictureControllerDidStartPictureInPicture(_ controller: AVPictureInPictureController) {
        pictureInPicture = true
        kernel?.pictureInPictureChanged(true)
        pipOrientation = Orientation.mask
        Orientation.unlock()
        showPipCaption()
        // 窗口有时晚一点才出来
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            if self?.pictureInPicture == true { self?.showPipCaption() }
        }
    }

    func pictureInPictureControllerWillStopPictureInPicture(_ controller: AVPictureInPictureController) {
        hidePipCaption()
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) {
        pictureInPicture = false
        kernel?.pictureInPictureChanged(false)
        hidePipCaption()
        if backgroundAudio, controller === pip { dropPip() }
        if inBackground {
            // 在别的应用里关掉的小窗：回来时看画面还在不在
            if isOpen, leftAt == nil { leftAt = CACurrentMediaTime() }
        } else if isOpen {
            if stale, ready { revive() }
            if !pipCaptionPlaced, !cues.isEmpty { flash("系统没给出小窗的窗口，字幕没显示出来") }
        }
        // 回到进小窗之前的横竖屏；还在别的应用里就等回来再转
        let mask = pipOrientation
        pipOrientation = nil
        guard isOpen, let mask, mask != .allButUpsideDown, mask != .all else {
            // 小窗期间转过屏：现在补上
            rotated(landscape)
            return
        }
        if UIApplication.shared.applicationState == .background { pendingOrientation = mask } else { Orientation.lock(mask) }
    }

    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) { completionHandler(true) }
}

// ---------- 窗口 / 全屏：从详情页点的先放在封面位置的窗口里，点全屏按钮或把手机横过来才铺满；平板常横着用，只听按钮的

extension PlayerModel {
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// 正在这一页的窗口里放（或者从这一页进的全屏）
    func inSlot(_ key: String) -> Bool { isOpen && slot == key }

    /// 要播放了：page 是点播放的那个详情页，空的表示不从详情页来
    func reserve(_ page: String) { reserved = page }

    private func placeForOpen() {
        // 换集、网页那边关了马上又开：窗口还是全屏都不变
        if reserved == nil, isOpen || CACurrentMediaTime() - closedAt < 3 { return }
        let page = reserved ?? ""
        reserved = nil
        if isOpen, page == slot { return }
        slot = page
        byHand = false
        // 横着拿手机点播放：窗口在横屏里太小，直接全屏
        byRotation = !page.isEmpty && isPhone && landscape
        fullscreen = page.isEmpty || byRotation
    }

    func setFullscreen(_ on: Bool) {
        guard isOpen, on != fullscreen, on || !slot.isEmpty else { return }
        byRotation = false
        byHand = false
        fullscreen = on
        guard isPhone else { return }
        if on {
            // 竖版视频竖着全屏
            if stage.videoSize.width >= stage.videoSize.height { Orientation.lock(.landscape) }
        } else if landscape || Orientation.mask != .allButUpsideDown {
            Orientation.portrait()
        }
    }

    /// 播放器上的关闭：有窗口就回到窗口接着放，没有就关掉
    func leave() {
        if fullscreen, !slot.isEmpty { setFullscreen(false) } else { close() }
    }

    /// 界面横过来 / 竖过来了
    func rotated(_ value: Bool) {
        landscape = value
        guard isOpen, !slot.isEmpty, isPhone, !pictureInPicture else { return }
        if value {
            guard !fullscreen else { return }
            byRotation = true
            byHand = false
            fullscreen = true
        } else if fullscreen, !byHand, byRotation || stage.videoSize.width >= stage.videoSize.height {
            byRotation = false
            fullscreen = false
        }
    }

    /// 按按钮进的全屏锁着横屏；手机真的横过来以后放开，再转回竖屏就能退出。开着系统的方向锁定时收不到这个，用按钮退出
    private func deviceTurned() {
        guard isOpen, !slot.isEmpty, fullscreen, !byHand, isPhone, !pictureInPicture,
              Orientation.mask == .landscape, UIDevice.current.orientation.isLandscape else { return }
        Orientation.widen()
    }

    func pageShown(_ key: String) { pages.insert(key) }

    /// 离开了详情页：窗口没了就关掉，小窗接着放
    func pageHidden(_ key: String) {
        pages.remove(key)
        Task { @MainActor [weak self] in
            // 换电脑地址时界面会重建，同一页马上又出来
            try? await Task.sleep(for: .seconds(0.4))
            guard let self, self.inSlot(key), !self.pages.contains(key) else { return }
            if self.pictureInPicture || self.fullscreen {
                self.slot = ""
                self.fullscreen = true
            } else {
                self.close()
            }
        }
    }
}

// ---------- 小窗字幕：系统只把视频画面放进小窗，字幕要自己加到小窗的窗口上

extension PlayerModel {
    private func showPipCaption() {
        for window in PipWindows.find(besides: stage.window) {
            pipCaptionPlaced = true
            let caption = pipCaptions.first { $0.superview === window } ?? PipCaptionView(frame: window.bounds)
            if caption.superview == nil {
                pipCaptions.append(caption)
                window.addSubview(caption)
            }
            if caption.frame != window.bounds { caption.frame = window.bounds }
            if window.subviews.last !== caption { window.bringSubviewToFront(caption) }
        }
        updatePipCaption()
    }

    private func updatePipCaption() {
        for caption in pipCaptions { caption.show(pipSubtitle, subtitleStyle) }
    }

    private func hidePipCaption() {
        pipCaptions.forEach { $0.removeFromSuperview() }
        pipCaptions = []
    }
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
        portrait()
    }

    /// 允许自由旋转，已经横着的不动
    static func widen() {
        mask = .allButUpsideDown
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }

    static func portrait() {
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
