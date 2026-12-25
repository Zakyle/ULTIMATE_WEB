import Foundation

/// 进度条预览图该取哪些、先取哪张，规则和安卓的 SeekFrames.java 一样：
/// - 先均匀取几十张铺满全片，拖到哪里都有相近的图可以先显示
/// - 拖动时只取最后停的那个位置：电脑一秒只截得了几张，途中经过的全排队的话要等很久才轮到当前位置
@MainActor
final class SeekFrames {
    struct Answer {
        var images: [Int: Data] = [:]
        /// 电脑回答了：没给的那些是截不出来，不用再要。断网时是 false
        var answered = false
    }

    /// 铺底的张数：至少 30 张；能一批一批取时，长片按 30 秒一张加密，最多 120 张
    private static let spreadMin = 30, spreadMax = 120
    private static let spreadInterval = 30.0
    private static let step = 2000
    /// 短视频可能整段只有一两个关键帧，要精确到帧
    private static let exactMaxDuration = 120.0

    var loader: ((_ points: [Int], _ exact: Bool) async -> Answer)?
    var onChange: (() -> Void)?
    /// 毫秒数 → 图片文件（一张几 KB，存着不解码）
    private(set) var images: [Int: Data] = [:]
    private var missing: Set<Int> = []
    private var spread: [Int] = []
    private var spreadBusy: Set<Int> = []
    private var wanted: Int?
    private var wantedBusy: Int?
    private var duration = 0.0
    private var batchSize = 1
    private var generation = 0

    /// 换了视频：以前的都作废，还在路上的回来也不认
    func reset() {
        images = [:]
        missing = []
        restart()
    }

    /// 电脑换了地址：取到的留着，没取到的重新铺
    func restart() {
        generation += 1
        spread = []
        spreadBusy = []
        wanted = nil
        wantedBusy = nil
        duration = 0
    }

    /// batchSize：电脑一次肯给几张（老版本只能一张张要，就是 1）
    func prepare(duration seconds: Double, batchSize size: Int) {
        guard seconds > 0, seconds.isFinite else { return }
        batchSize = max(1, size)
        guard abs(seconds - duration) > max(1, duration * 0.01) else { return }
        duration = seconds
        let dense = batchSize > 1 ? Int(min(Double(Self.spreadMax), seconds / Self.spreadInterval)) : 0
        let count = max(1, min(max(Self.spreadMin, dense), Int(seconds)))
        spread = Self.spreadOrder(count).map { Int(((Double($0) + 0.5) * seconds / Double(count) * 1000).rounded()) }
        pump()
    }

    /// 要看这个位置
    func want(_ seconds: Double) {
        let ms = Int(max(0, seconds) * 1000) / Self.step * Self.step
        wanted = images[ms] != nil || missing.contains(ms) ? nil : ms
        pump()
    }

    /// 手里最接近的一张
    func nearest(_ seconds: Double) -> Int? {
        let ms = Int(max(0, seconds) * 1000)
        return images.keys.min { abs($0 - ms) < abs($1 - ms) }
    }

    private func done(_ mark: Int, _ points: [Int], _ answer: Answer) {
        guard mark == generation else { return }
        for ms in points {
            if wantedBusy == ms { wantedBusy = nil }
            spreadBusy.remove(ms)
            if let data = answer.images[ms] {
                images[ms] = data
            } else if answer.answered {
                missing.insert(ms)
            }
            // 断网之类的失败：再拖一下会再要
            if wanted == ms { wanted = nil }
        }
        pump()
        if !answer.images.isEmpty { onChange?() }
    }

    private func pump() {
        guard duration > 0 else { return }
        if wantedBusy == nil, let ms = wanted, !spreadBusy.contains(ms) {
            wantedBusy = ms
            load([ms])
        }
        // 视频多半在机械硬盘上：铺底的一批取完再取下一批，正在取要看的那张时先让开
        guard wantedBusy == nil, spreadBusy.isEmpty else { return }
        var points: [Int] = []
        while points.count < batchSize, !spread.isEmpty {
            let next = spread.removeFirst()
            if images[next] == nil, !missing.contains(next) { points.append(next) }
        }
        guard !points.isEmpty else { return }
        spreadBusy.formUnion(points)
        load(points)
    }

    private func load(_ points: [Int]) {
        let mark = generation
        let exact = duration <= Self.exactMaxDuration
        Task { @MainActor [weak self] in
            guard let loader = self?.loader else { return }
            let answer = await loader(points, exact)
            self?.done(mark, points, answer)
        }
    }

    /// 0..<count 先隔得远、再逐步加密：刚开始取就能覆盖全片
    private static func spreadOrder(_ count: Int) -> [Int] {
        var order: [Int] = []
        var seen: Set<Int> = []
        var step = 1
        while step < count { step *= 2 }
        while step >= 1 {
            for index in stride(from: 0, to: count, by: step) where seen.insert(index).inserted { order.append(index) }
            step /= 2
        }
        return order
    }
}
