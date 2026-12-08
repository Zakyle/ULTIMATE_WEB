import SwiftLibass
import UIKit

/// 特效字幕（ASS）：用 libass 画成图片。全部在自己的队列里做，不卡画面。
final class AssRenderer: @unchecked Sendable {
    struct Layout: Equatable, Sendable {
        /// 屏幕，像素
        var screen = CGSize.zero
        /// 画面在屏幕里的位置，像素；填满屏幕时会超出去
        var picture = CGRect.zero
        /// 视频原始尺寸
        var source = CGSize.zero
    }

    struct Tile: @unchecked Sendable {
        let rect: CGRect
        let image: CGImage
    }

    private let queue = DispatchQueue(label: "ass-renderer", qos: .userInitiated)
    private var library: OpaquePointer?
    private var renderer: OpaquePointer?
    private var track: UnsafeMutablePointer<ASS_Track>?
    private var layout = Layout()
    private var fresh = true

    deinit { close() }

    func load(_ text: String, fonts: [URL], defaultFont: String) {
        queue.async { [self] in
            close()
            guard let library = ass_library_init() else { return }
            self.library = library
            // 字幕文件自带的字体
            ass_set_extract_fonts(library, 1)
            for url in fonts {
                guard let data = try? Data(contentsOf: url) else { continue }
                data.withUnsafeBytes { raw in
                    ass_add_font(library, url.lastPathComponent, raw.bindMemory(to: CChar.self).baseAddress, Int32(raw.count))
                }
            }
            guard let renderer = ass_renderer_init(library) else { return }
            self.renderer = renderer
            let family: String? = defaultFont.isEmpty ? nil : defaultFont
            ass_set_fonts(renderer, nil, family, Int32(ASS_FONTPROVIDER_AUTODETECT.rawValue), nil, 1)
            var bytes = Array(text.utf8CString)
            track = bytes.withUnsafeMutableBufferPointer { ass_read_memory(library, $0.baseAddress, $0.count - 1, nil) }
            layout = Layout()
            fresh = true
        }
    }

    func unload() {
        queue.async { [self] in close() }
    }

    /// 画面没变时给 nil。
    func render(at time: Double, layout: Layout, done: @escaping @MainActor ([Tile]?) -> Void) {
        queue.async { [self] in
            let tiles = draw(time, layout)
            DispatchQueue.main.async { MainActor.assumeIsolated { done(tiles) } }
        }
    }

    private func close() {
        if let track { ass_free_track(track) }
        if let renderer { ass_renderer_done(renderer) }
        if let library { ass_library_done(library) }
        track = nil
        renderer = nil
        library = nil
    }

    private func draw(_ time: Double, _ next: Layout) -> [Tile]? {
        guard let renderer, let track, next.screen.width >= 1, next.screen.height >= 1 else { return [] }
        if next != layout {
            layout = next
            fresh = true
            let picture = next.picture
            ass_set_frame_size(renderer, Int32(next.screen.width), Int32(next.screen.height))
            ass_set_storage_size(renderer, Int32(next.source.width), Int32(next.source.height))
            let top = Int32(picture.minY), left = Int32(picture.minX)
            ass_set_margins(renderer, top, Int32(next.screen.height - picture.maxY), left, Int32(next.screen.width - picture.maxX))
            // 填满屏幕时画面上下被裁掉一截，对白往里挪，不跟着裁
            ass_set_use_margins(renderer, top < 0 || left < 0 ? 1 : 0)
        }
        var changed: Int32 = 0
        var cursor: UnsafeMutablePointer<ASS_Image>? = ass_render_frame(renderer, track, Int64((time * 1000).rounded()), &changed)
        guard changed != 0 || fresh else { return nil }
        fresh = false
        var images: [ASS_Image] = []
        while let image = cursor?.pointee {
            if image.w > 0, image.h > 0 { images.append(image) }
            cursor = image.next
        }
        let rects = images.map { CGRect(x: Int($0.dst_x), y: Int($0.dst_y), width: Int($0.w), height: Int($0.h)) }
        return Self.group(rects).compactMap { group in
            Self.paint(group.items.map { images[$0] }, in: group.rect).map { Tile(rect: group.rect, image: $0) }
        }
    }

    /// 挨着的合成一张图，离得远的分开，不用每次都画整个屏幕。
    private static func group(_ rects: [CGRect]) -> [(rect: CGRect, items: [Int])] {
        var groups: [(rect: CGRect, items: [Int])] = []
        for (i, rect) in rects.enumerated() {
            var merged = (rect: rect, items: [i])
            var k = 0
            while k < groups.count {
                if groups[k].rect.insetBy(dx: -24, dy: -24).intersects(merged.rect) {
                    let other = groups.remove(at: k)
                    merged.rect = merged.rect.union(other.rect)
                    merged.items += other.items
                    // 范围变大了，可能又碰到前面的
                    k = 0
                } else {
                    k += 1
                }
            }
            groups.append(merged)
        }
        // 先后顺序就是上下层顺序
        return groups.map { (rect: $0.rect, items: $0.items.sorted()) }
    }

    private static func paint(_ images: [ASS_Image], in rect: CGRect) -> CGImage? {
        let width = Int(rect.width), height = Int(rect.height), left = Int(rect.minX), top = Int(rect.minY)
        let size = width * height * 4
        guard let memory = calloc(size, 1) else { return nil }
        let pixels = memory.bindMemory(to: UInt8.self, capacity: size)
        for image in images {
            let color = image.color
            let alpha = 255 - (color & 0xff)
            guard alpha > 0, let bitmap = image.bitmap else { continue }
            let r = (color >> 24) & 0xff, g = (color >> 16) & 0xff, b = (color >> 8) & 0xff
            let columns = Int(image.w)
            for y in 0..<Int(image.h) {
                let source = bitmap + y * Int(image.stride)
                var target = pixels + ((Int(image.dst_y) - top + y) * width + Int(image.dst_x) - left) * 4
                for x in 0..<columns {
                    let k = UInt32(source[x]) &* alpha / 255
                    if k > 0 {
                        let rest = 255 &- k
                        target[0] = UInt8(truncatingIfNeeded: (b &* k &+ UInt32(target[0]) &* rest) / 255)
                        target[1] = UInt8(truncatingIfNeeded: (g &* k &+ UInt32(target[1]) &* rest) / 255)
                        target[2] = UInt8(truncatingIfNeeded: (r &* k &+ UInt32(target[2]) &* rest) / 255)
                        target[3] = UInt8(truncatingIfNeeded: k &+ UInt32(target[3]) &* rest / 255)
                    }
                    target += 4
                }
            }
        }
        guard let provider = CGDataProvider(dataInfo: nil, data: memory, size: size, releaseData: { _, data, _ in
            free(UnsafeMutableRawPointer(mutating: data))
        }), let space = CGColorSpace(name: CGColorSpace.sRGB) else {
            free(memory)
            return nil
        }
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4, space: space,
                       bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}

/// 叠在画面上的特效字幕层。
final class AssView: UIView {
    /// 现在该显示哪个时间的字幕
    var clock: (() -> Double)?
    /// 画面的位置和视频原始尺寸
    var picture = CGRect.zero
    var source = CGSize.zero

    private let renderer = AssRenderer()
    private var link: CADisplayLink?
    private var tiles: [CALayer] = []
    private var busy = false
    private var loaded = false
    private var lastTime = -1.0
    private var lastLayout = AssRenderer.Layout()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) { fatalError() }

    func load(_ text: String, fonts: [URL], defaultFont: String) {
        renderer.load(text, fonts: fonts, defaultFont: defaultFont)
        loaded = true
        lastTime = -1
        guard link == nil else { return }
        let l = CADisplayLink(target: AssTicker(self), selector: #selector(AssTicker.tick(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
        l.add(to: .main, forMode: .common)
        link = l
    }

    func unload() {
        guard loaded else { return }
        loaded = false
        link?.invalidate()
        link = nil
        renderer.unload()
        show([])
    }

    fileprivate func tick() {
        guard loaded, !busy, window != nil, let time = clock?() else { return }
        let scale = traitCollection.displayScale
        let layout = AssRenderer.Layout(
            screen: CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded()),
            picture: picture.applying(CGAffineTransform(scaleX: scale, y: scale)).integral,
            source: source
        )
        guard time != lastTime || layout != lastLayout else { return }
        lastTime = time
        lastLayout = layout
        busy = true
        renderer.render(at: time, layout: layout) { [weak self] tiles in
            guard let self else { return }
            busy = false
            if loaded, let tiles { show(tiles) }
        }
    }

    private func show(_ list: [AssRenderer.Tile]) {
        let scale = traitCollection.displayScale
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        while tiles.count < list.count {
            let tile = CALayer()
            layer.addSublayer(tile)
            tiles.append(tile)
        }
        for (i, tile) in tiles.enumerated() {
            tile.isHidden = i >= list.count
            guard i < list.count else {
                tile.contents = nil
                continue
            }
            let rect = list[i].rect
            tile.contents = list[i].image
            tile.contentsScale = scale
            tile.frame = CGRect(x: rect.minX / scale, y: rect.minY / scale, width: rect.width / scale, height: rect.height / scale)
        }
        CATransaction.commit()
    }
}

/// CADisplayLink 会强引用目标，隔一层
@MainActor
private final class AssTicker: NSObject {
    weak var view: AssView?
    init(_ view: AssView) { self.view = view }
    @objc func tick(_ link: CADisplayLink) {
        guard let view else { return link.invalidate() }
        view.tick()
    }
}
