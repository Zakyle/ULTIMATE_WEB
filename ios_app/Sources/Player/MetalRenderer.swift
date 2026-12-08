import AVFoundation
import CoreVideo
import Metal
import MetalFX
import QuartzCore

struct RenderOptions {
    var hdrPeak: Float = 1      // 1 表示不做 HDR
    var hdrSaturation: Float = 0
    var upscale = false
    var gravity = AVLayerVideoGravity.resizeAspect
    var rotationTurns = 0
}

/// 把视频帧画到 CAMetalLayer：转 RGB → MetalFX 放大 → 锐化 + SDR 转 HDR。
final class MetalRenderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let yuvPipe: MTLRenderPipelineState
    private let gridPipe: MTLRenderPipelineState
    private let localPipe: MTLRenderPipelineState
    private let finalPipe: MTLRenderPipelineState
    private let grid: MTLTexture
    private let local: MTLTexture
    private var cache: CVMetalTextureCache?
    private var rgbTexture: MTLTexture?
    private var upTexture: MTLTexture?
    private var scaler: (any MTLFXSpatialScaler)?
    // 插出来的帧可能比原始帧小：统一按见过的最大尺寸画，免得来回换贴图
    private var base = (w: 0, h: 0)
    private var fresh = true
    private var seed: Float = 0

    private struct YuvUniforms { var coeff: SIMD4<Float>; var range: SIMD4<Float> }
    private struct FinalUniforms {
        var peak: Float, sat: Float, seed: Float, ease: Float, hdr: Float, sharpen: Float
        var texel: SIMD2<Float>
    }

    static let format = MTLPixelFormat.rgba16Float

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let grid = Self.makeTexture(device, 64, 36, [.renderTarget, .shaderRead]),
              let local = Self.makeTexture(device, 16, 9, [.renderTarget, .shaderRead])
        else { return nil }
        func pipe(_ fragment: String, blend: Bool = false) -> MTLRenderPipelineState? {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "fullscreenVertex")
            d.fragmentFunction = library.makeFunction(name: fragment)
            let c = d.colorAttachments[0]!
            c.pixelFormat = Self.format
            if blend {
                c.isBlendingEnabled = true
                c.sourceRGBBlendFactor = .sourceAlpha
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            }
            return try? device.makeRenderPipelineState(descriptor: d)
        }
        guard let yuv = pipe("yuvFragment"), let gridP = pipe("gridFragment"),
              let localP = pipe("localFragment", blend: true), let finalP = pipe("finalFragment")
        else { return nil }
        self.device = device
        self.queue = queue
        self.grid = grid
        self.local = local
        yuvPipe = yuv
        gridPipe = gridP
        localPipe = localP
        finalPipe = finalP
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
    }

    private static func makeTexture(_ device: MTLDevice, _ w: Int, _ h: Int, _ usage: MTLTextureUsage) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: w, height: h, mipmapped: false)
        d.usage = usage
        d.storageMode = .private
        return device.makeTexture(descriptor: d)
    }

    func reset() {
        fresh = true
        base = (0, 0)
    }

    private func plane(_ buffer: CVPixelBuffer, _ index: Int, _ format: MTLPixelFormat) -> CVMetalTexture? {
        guard let cache else { return nil }
        var texture: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            nil, cache, buffer, nil, format,
            CVPixelBufferGetWidthOfPlane(buffer, index), CVPixelBufferGetHeightOfPlane(buffer, index), index, &texture)
        return texture
    }

    private func yuvUniforms(_ buffer: CVPixelBuffer, turns: Int) -> YuvUniforms {
        let name = CVBufferCopyAttachment(buffer, kCVImageBufferYCbCrMatrixKey, nil) as? String
        let coeff: SIMD4<Float>
        if name == (kCVImageBufferYCbCrMatrix_ITU_R_601_4 as String) {
            coeff = [1.402, 0.344136, 0.714136, 1.772]
        } else if name == (kCVImageBufferYCbCrMatrix_ITU_R_2020 as String) {
            coeff = [1.4746, 0.164553, 0.571353, 1.8814]
        } else {
            coeff = [1.5748, 0.187324, 0.468124, 1.8556]
        }
        let full = CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        let range: SIMD4<Float> = full
            ? [0, 1, 1, Float(turns)]
            : [16.0 / 255.0, 255.0 / 219.0, 255.0 / 224.0, Float(turns)]
        return YuvUniforms(coeff: coeff, range: range)
    }

    /// frameRate：实际显示帧率，决定局部亮度跟随的快慢。返回是否画成功。
    func draw(_ buffer: CVPixelBuffer, to layer: CAMetalLayer, options: RenderOptions, frameRate: Double) -> Bool {
        guard CVPixelBufferGetPlaneCount(buffer) == 2,
              let yRef = plane(buffer, 0, .r8Unorm), let uvRef = plane(buffer, 1, .rg8Unorm),
              let yTex = CVMetalTextureGetTexture(yRef), let uvTex = CVMetalTextureGetTexture(uvRef),
              let drawable = layer.nextDrawable(), let commands = queue.makeCommandBuffer()
        else { return false }

        let swapped = options.rotationTurns % 2 == 1
        let fw = swapped ? yTex.height : yTex.width
        let fh = swapped ? yTex.width : yTex.height
        if fw * fh > base.w * base.h { base = (fw, fh) }
        let w = base.w, h = base.h
        if rgbTexture?.width != w || rgbTexture?.height != h {
            rgbTexture = Self.makeTexture(device, w, h, [.renderTarget, .shaderRead])
            scaler = nil
        }
        guard let rgb = rgbTexture else { return false }

        var yuv = yuvUniforms(buffer, turns: options.rotationTurns)
        pass(commands, rgb, yuvPipe) { e in
            e.setFragmentTexture(yTex, index: 0)
            e.setFragmentTexture(uvTex, index: 1)
            e.setFragmentBytes(&yuv, length: MemoryLayout<YuvUniforms>.stride, index: 0)
        }

        // 画面在屏幕上的位置
        let dw = Double(drawable.texture.width), dh = Double(drawable.texture.height)
        let rx = dw / Double(w), ry = dh / Double(h)
        let ratio = options.gravity == .resizeAspectFill ? max(rx, ry) : min(rx, ry)
        let stretch = options.gravity == .resize
        let vw = stretch ? dw : Double(w) * ratio, vh = stretch ? dh : Double(h) * ratio
        let viewport = MTLViewport(originX: (dw - vw) / 2, originY: (dh - vh) / 2, width: vw, height: vh, znear: 0, zfar: 1)

        var shown = rgb
        if options.upscale, ratio > 1.05, MTLFXSpatialScalerDescriptor.supportsDevice(device) {
            let ow = Int(vw.rounded()), oh = Int(vh.rounded())
            if scaler == nil || upTexture?.width != ow || upTexture?.height != oh {
                let d = MTLFXSpatialScalerDescriptor()
                d.inputWidth = w
                d.inputHeight = h
                d.outputWidth = ow
                d.outputHeight = oh
                d.colorTextureFormat = Self.format
                d.outputTextureFormat = Self.format
                d.colorProcessingMode = .perceptual
                scaler = d.makeSpatialScaler(device: device)
                if let scaler {
                    upTexture = Self.makeTexture(device, ow, oh, [scaler.outputTextureUsage, .shaderRead, .renderTarget])
                }
            }
            if let scaler, let up = upTexture {
                scaler.colorTexture = rgb
                scaler.outputTexture = up
                scaler.encode(commandBuffer: commands)
                shown = up
            }
        }

        seed = (seed + 7.31).truncatingRemainder(dividingBy: 97)
        let hdr = options.hdrPeak > 1.01
        var uniforms = FinalUniforms(
            peak: options.hdrPeak, sat: options.hdrSaturation, seed: seed,
            ease: fresh ? 1 : Float(min(1, 6 / max(24, frameRate))), hdr: hdr ? 1 : 0,
            sharpen: options.upscale ? 0.35 : 0,
            texel: SIMD2<Float>(1 / Float(shown.width), 1 / Float(shown.height)))
        let size = MemoryLayout<FinalUniforms>.stride
        if hdr {
            pass(commands, grid, gridPipe) { $0.setFragmentTexture(rgb, index: 0) }
            pass(commands, local, localPipe, load: fresh ? .clear : .load) { e in
                e.setFragmentTexture(grid, index: 0)
                e.setFragmentBytes(&uniforms, length: size, index: 0)
            }
            fresh = false
        }
        pass(commands, drawable.texture, finalPipe) { e in
            e.setViewport(viewport)
            e.setFragmentTexture(shown, index: 0)
            e.setFragmentTexture(local, index: 1)
            e.setFragmentBytes(&uniforms, length: size, index: 0)
        }
        commands.present(drawable)
        // 画完之前要留着这些贴图
        commands.addCompletedHandler { _ in withExtendedLifetime((yRef, uvRef, buffer)) {} }
        commands.commit()
        return true
    }

    private func pass(_ commands: MTLCommandBuffer, _ target: MTLTexture, _ pipe: MTLRenderPipelineState,
                      load: MTLLoadAction = .clear, _ setup: (MTLRenderCommandEncoder) -> Void) {
        let d = MTLRenderPassDescriptor()
        d.colorAttachments[0].texture = target
        d.colorAttachments[0].loadAction = load
        d.colorAttachments[0].storeAction = .store
        d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: d) else { return }
        encoder.setRenderPipelineState(pipe)
        setup(encoder)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}
