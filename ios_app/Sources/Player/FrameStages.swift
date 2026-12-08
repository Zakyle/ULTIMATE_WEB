import CoreMedia
import CoreVideo
import Foundation
@preconcurrency import VideoToolbox

struct VideoFrame: @unchecked Sendable {
    let buffer: CVPixelBuffer
    let time: Double
}

/// 按处理器要求的格式、尺寸转换像素缓冲（硬件完成，开销很小）。
private final class BufferConverter {
    private let pool: CVPixelBufferPool
    private let session: VTPixelTransferSession

    init?(attributes: [String: Any]) {
        var session: VTPixelTransferSession?
        VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session)
        guard let session, let pool = makePool(attributes) else { return nil }
        self.pool = pool
        self.session = session
    }

    func convert(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        guard let out = makeBuffer(pool),
              VTPixelTransferSessionTransferImage(session, from: source, to: out) == noErr
        else { return nil }
        CVBufferPropagateAttachments(source, out)
        return out
    }
}

private func makePool(_ attributes: [String: Any]) -> CVPixelBufferPool? {
    var attrs = attributes
    attrs[kCVPixelBufferMetalCompatibilityKey as String] = true
    if attrs[kCVPixelBufferIOSurfacePropertiesKey as String] == nil {
        attrs[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]()
    }
    // 处理器可能列出多种可用格式，取普通的 8 位 NV12
    if let formats = attrs[kCVPixelBufferPixelFormatTypeKey as String] as? [NSNumber] {
        let nv12 = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        attrs[kCVPixelBufferPixelFormatTypeKey as String] = formats.first { $0.uint32Value == nv12 } ?? formats.first
    }
    var pool: CVPixelBufferPool?
    CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
    return pool
}

private func makeBuffer(_ pool: CVPixelBufferPool) -> CVPixelBuffer? {
    var buffer: CVPixelBuffer?
    CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
    return buffer
}

private func processorFrame(_ buffer: CVPixelBuffer, _ time: Double) -> VTFrameProcessorFrame? {
    VTFrameProcessorFrame(buffer: buffer, presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 90000))
}

private func run(_ processor: VTFrameProcessor, _ parameters: any VTFrameProcessorParameters) async throws {
    try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
        processor.process(parameters: parameters) { _, error in
            if let error { done.resume(throwing: error) } else { done.resume() }
        }
    }
}

/// 插帧：苹果的低延迟插帧，在神经网络引擎上跑。
final class InterpolationStage: @unchecked Sendable {
    let factor: Int
    private let processor = VTFrameProcessor()
    private let converter: BufferConverter
    private let outputPool: CVPixelBufferPool
    private var previous: VideoFrame?

    static var supported: Bool { VTLowLatencyFrameInterpolationConfiguration.isSupported }

    /// 处理器有像素上限，超出就缩到上限以内（原始帧仍按原分辨率显示）。
    private static func fit(_ w: Int, _ h: Int) -> (Int, Int) {
        var maxPixels = 1280 * 720
        var maxSide = 1280
        // 只有 iOS 27 的开发包里有
        #if compiler(>=6.4)
        if #available(iOS 27.0, *) {
            maxPixels = VTLowLatencyFrameInterpolationConfiguration.maximumPixelCount(forSpatialScaleFactor: 1) ?? maxPixels
            maxSide = VTLowLatencyFrameInterpolationConfiguration.maximumDimension(forSpatialScaleFactor: 1) ?? maxSide
        }
        #endif
        let scale = min(1, Double(maxSide) / Double(max(w, h)), (Double(maxPixels) / Double(w * h)).squareRoot())
        return (Int(Double(w) * scale) / 2 * 2, Int(Double(h) * scale) / 2 * 2)
    }

    /// factor 只能是 2 或 4。会加载模型，别在主线程调用。
    init?(sourceWidth: Int, sourceHeight: Int, factor: Int) {
        let (w, h) = Self.fit(sourceWidth, sourceHeight)
        // 这里的 numberOfInterpolatedFrames 是级数：1 级补 1 帧，2 级补 3 帧
        guard Self.supported,
              let config = VTLowLatencyFrameInterpolationConfiguration(
                frameWidth: w, frameHeight: h, numberOfInterpolatedFrames: factor == 4 ? 2 : 1),
              let converter = BufferConverter(attributes: config.sourcePixelBufferAttributes),
              let pool = makePool(config.destinationPixelBufferAttributes)
        else { return nil }
        self.factor = factor
        self.converter = converter
        outputPool = pool
        do { try processor.startSession(configuration: config) } catch { return nil }
    }

    deinit { processor.endSession() }

    func reset() { previous = nil }

    /// 返回上一帧和这一帧之间补出来的画面。
    func process(_ frame: VideoFrame) async throws -> [VideoFrame] {
        guard let converted = converter.convert(frame.buffer) else { return [] }
        let current = VideoFrame(buffer: converted, time: frame.time)
        let last = previous
        previous = current
        guard let last, frame.time > last.time, frame.time - last.time < 0.2 else { return [] }

        let phases: [Float] = factor == 4 ? [0.25, 0.5, 0.75] : [0.5]
        var outputs: [VideoFrame] = []
        for phase in phases {
            guard let buffer = makeBuffer(outputPool) else { return [] }
            outputs.append(VideoFrame(buffer: buffer, time: last.time + (frame.time - last.time) * Double(phase)))
        }
        let destinations = outputs.compactMap { processorFrame($0.buffer, $0.time) }
        guard destinations.count == outputs.count,
              let source = processorFrame(current.buffer, current.time),
              let prev = processorFrame(last.buffer, last.time),
              let parameters = VTLowLatencyFrameInterpolationParameters(
                sourceFrame: source, previousFrame: prev, interpolationPhase: phases, destinationFrames: destinations)
        else { return [] }
        try await run(processor, parameters)
        for output in outputs { CVBufferPropagateAttachments(current.buffer, output.buffer) }
        return outputs
    }
}

/// 超分：苹果的低延迟 AI 超分，只支持较小的画面（上限由系统给出）。更大的画面由 Metal 放大和锐化。
final class UpscaleStage: @unchecked Sendable {
    let scale: Float
    private let processor = VTFrameProcessor()
    private let converter: BufferConverter
    private let outputPool: CVPixelBufferPool

    init?(sourceWidth: Int, sourceHeight: Int) {
        guard VTLowLatencySuperResolutionScalerConfiguration.isSupported else { return nil }
        let factors: [Float] = VTLowLatencySuperResolutionScalerConfiguration
            .supportedScaleFactors(frameWidth: sourceWidth, frameHeight: sourceHeight)
        guard let scale = factors.filter({ $0 > 1 && $0 <= 2 }).max() else { return nil }
        let config = VTLowLatencySuperResolutionScalerConfiguration(
            frameWidth: sourceWidth, frameHeight: sourceHeight, scaleFactor: scale)
        guard let converter = BufferConverter(attributes: config.sourcePixelBufferAttributes),
              let pool = makePool(config.destinationPixelBufferAttributes)
        else { return nil }
        self.scale = scale
        self.converter = converter
        outputPool = pool
        do { try processor.startSession(configuration: config) } catch { return nil }
    }

    deinit { processor.endSession() }

    func process(_ frame: VideoFrame) async throws -> VideoFrame {
        guard let input = converter.convert(frame.buffer), let output = makeBuffer(outputPool),
              let source = processorFrame(input, frame.time),
              let destination = processorFrame(output, frame.time)
        else { return frame }
        try await run(processor, VTLowLatencySuperResolutionScalerParameters(sourceFrame: source, destinationFrame: destination))
        CVBufferPropagateAttachments(frame.buffer, output)
        return VideoFrame(buffer: output, time: frame.time)
    }
}

/// 超分 + 插帧，一帧一帧按顺序在后台算。
final class FramePipeline: @unchecked Sendable {
    typealias Job = @Sendable () async -> Void

    let factor: Int
    private let jobs: AsyncStream<Job>.Continuation
    private let lock = NSLock()
    private var pending = 0
    private var generation = 0
    private var state = (ready: false, failed: false, upscaled: false)
    // 只在任务队列里访问
    private var interpolation: InterpolationStage?
    private var upscale: UpscaleStage?

    var ready: Bool { lock.withLock { state.ready } }
    var failed: Bool { lock.withLock { state.failed } }
    var upscaled: Bool { lock.withLock { state.upscaled } }

    init(width: Int, height: Int, factor: Int, upscale wantsUpscale: Bool) {
        self.factor = factor
        let (stream, continuation) = AsyncStream<Job>.makeStream()
        jobs = continuation
        Task.detached(priority: .userInitiated) {
            for await job in stream { await job() }
        }
        // 加载模型要一点时间；加载好之前照常显示原画
        jobs.yield { [weak self] in
            guard let self else { return }
            var w = width, h = height
            if wantsUpscale, let stage = UpscaleStage(sourceWidth: w, sourceHeight: h) {
                self.upscale = stage
                w = Int(Float(w) * stage.scale)
                h = Int(Float(h) * stage.scale)
            }
            if factor > 1 { self.interpolation = InterpolationStage(sourceWidth: w, sourceHeight: h, factor: factor) }
            let failed = factor > 1 && self.interpolation == nil
            let upscaled = self.upscale != nil
            self.lock.withLock { self.state = (true, failed, upscaled) }
        }
    }

    deinit { jobs.finish() }

    func reset() {
        lock.withLock { generation += 1 }
        jobs.yield { [weak self] in self?.interpolation?.reset() }
    }

    /// 忙不过来返回 false，由调用方直接显示原帧。
    func submit(_ frame: VideoFrame, done: @escaping @Sendable ([VideoFrame]) -> Void) -> Bool {
        let gen: Int? = lock.withLock {
            guard state.ready, pending < 3 else { return nil }
            pending += 1
            return generation
        }
        guard let gen else { return false }
        jobs.yield { [weak self] in
            guard let self else { return }
            await self.work(frame, gen, done)
            self.lock.withLock { self.pending -= 1 }
        }
        return true
    }

    private func work(_ frame: VideoFrame, _ gen: Int, _ done: @Sendable ([VideoFrame]) -> Void) async {
        guard lock.withLock({ generation == gen }) else { return }
        var current = frame
        var extra: [VideoFrame] = []
        do {
            if let upscale { current = try await upscale.process(frame) }
            if let interpolation { extra = try await interpolation.process(current) }
        } catch {
            // 出错就不再用，原画照常播放
            upscale = nil
            interpolation = nil
            lock.withLock { state.failed = true; state.upscaled = false }
        }
        guard lock.withLock({ generation == gen }) else { return }
        done(extra + [current])
    }
}
