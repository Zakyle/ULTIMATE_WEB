import AVFoundation
import UIKit

enum Aspect: String, CaseIterable, Identifiable {
    case fit, fill, stretch
    case wide = "16:9", classic = "4:3", cinema = "21:9", square = "1:1"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .fit: "适应"
        case .fill: "填充"
        case .stretch: "拉伸"
        default: rawValue
        }
    }

    var ratio: CGFloat? {
        let parts = rawValue.split(separator: ":").compactMap { Double($0) }
        return parts.count == 2 ? CGFloat(parts[0] / parts[1]) : nil
    }
}

/// 画面 + 特效字幕：管画面比例、旋转和镜像。
final class VideoStage: UIView {
    let surface = VideoSurface()
    let ass = AssView()

    var aspect = Aspect.fit { didSet { setNeedsLayout() } }
    var rotation = 0 { didSet { setNeedsLayout() } }
    var mirror = false { didSet { setNeedsLayout() } }
    /// 视频按正常方向看的宽高
    var videoSize = CGSize.zero { didSet { setNeedsLayout() } }
    var onGravity: ((AVLayerVideoGravity) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        addSubview(surface)
        addSubview(ass)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let turned = rotation % 180 != 0
        let box = turned ? CGSize(width: bounds.height, height: bounds.width) : bounds.size
        var size = box
        var gravity = AVLayerVideoGravity.resizeAspect
        if aspect == .fill { gravity = .resizeAspectFill }
        if aspect == .stretch { gravity = .resize }
        if let ratio = aspect.ratio {
            size = Self.scale(ratio, in: box, cover: false)
            gravity = .resize
        }
        if surface.gravity != gravity {
            surface.gravity = gravity
            onGravity?(gravity)
        }
        surface.transform = .identity
        surface.bounds = CGRect(origin: .zero, size: size)
        surface.center = CGPoint(x: bounds.midX, y: bounds.midY)
        surface.transform = CGAffineTransform(rotationAngle: CGFloat(rotation) * .pi / 180).scaledBy(x: mirror ? -1 : 1, y: 1)

        // 字幕按画面的实际位置来排，始终是正的
        var shown = size
        if gravity != .resize, videoSize.width > 0, videoSize.height > 0 {
            shown = Self.scale(videoSize.width / videoSize.height, in: size, cover: gravity == .resizeAspectFill)
        }
        if turned { shown = CGSize(width: shown.height, height: shown.width) }
        ass.frame = bounds
        ass.source = videoSize
        ass.picture = CGRect(x: bounds.midX - shown.width / 2, y: bounds.midY - shown.height / 2, width: shown.width, height: shown.height)
    }

    private static func scale(_ ratio: CGFloat, in box: CGSize, cover: Bool) -> CGSize {
        guard box.width > 0, box.height > 0 else { return box }
        let byWidth = (box.width / box.height < ratio) != cover
        return byWidth ? CGSize(width: box.width, height: box.width / ratio) : CGSize(width: box.height * ratio, height: box.height)
    }
}
