import ObjectiveC
import SwiftUI
import UIKit

/// 小窗里的字幕：系统只把视频画面放进小窗，字幕要自己加到小窗的窗口上。
/// 自己画，不用 SwiftUI：App 退到后台后 SwiftUI 不再刷新，字幕会一直停在进小窗的那一刻。
final class PipCaptionView: UIView {
    private var text = ""
    private var style = SubtitleStyle()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
        autoresizingMask = [.flexibleWidth, .flexibleHeight]
        contentScaleFactor = max(2, traitCollection.displayScale)
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ text: String, _ style: SubtitleStyle) {
        guard text != self.text || style != self.style else { return }
        self.text = text
        self.style = style
        setNeedsDisplay()
        // 后台时界面不一定按时提交，直接交给系统
        layer.displayIfNeeded()
        CATransaction.flush()
    }

    private func font(_ size: CGFloat) -> UIFont {
        let name = style.font == "serif" ? SubtitleText.serif : style.font == "kai" ? SubtitleText.kai : ""
        guard !name.isEmpty, let font = UIFont(name: name, size: size) else {
            return .systemFont(ofSize: size, weight: style.bold ? .bold : .medium)
        }
        guard style.bold, let bold = font.fontDescriptor.withSymbolicTraits(.traitBold) else { return font }
        return UIFont(descriptor: bold, size: size)
    }

    override func draw(_ rect: CGRect) {
        guard !text.isEmpty, bounds.width > 40, bounds.height > 20 else { return }
        // 大小跟着小窗走
        let size = max(10, bounds.height * 0.07) * CGFloat(style.scale / 100)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        var fill: [NSAttributedString.Key: Any] = [
            .font: font(size), .paragraphStyle: paragraph, .foregroundColor: UIColor(Color(hex: style.color))
        ]
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let limit = CGSize(width: bounds.width - 32, height: bounds.height * 0.9)
        let string = text as NSString
        let needed = string.boundingRect(with: limit, options: options, attributes: fill, context: nil).size
        let width = min(limit.width, ceil(needed.width) + 2), height = min(limit.height, ceil(needed.height))
        let box = CGRect(x: bounds.midX - width / 2, y: bounds.height * 0.95 - height - 2, width: width, height: height)

        if style.background > 0 {
            UIColor.black.withAlphaComponent(CGFloat(style.background / 100)).setFill()
            UIBezierPath(roundedRect: box.insetBy(dx: -8, dy: -2), cornerRadius: 6).fill()
        }
        // 描边一半在字里面，所以是看到的两倍宽；单位是字号的百分之几
        let edge = style.edge == "thin" ? 10 : style.edge == "thick" ? 20 : 0
        if edge > 0 {
            var outline = fill
            outline[.strokeColor] = UIColor.black
            outline[.strokeWidth] = edge
            UIGraphicsGetCurrentContext()?.setLineJoin(.round)
            string.draw(with: box, options: options, attributes: outline, context: nil)
        }
        if style.edge == "shadow" {
            let shadow = NSShadow()
            shadow.shadowColor = UIColor.black.withAlphaComponent(0.9)
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = CGSize(width: 0, height: 1)
            fill[.shadow] = shadow
        }
        string.draw(with: box, options: options, attributes: fill, context: nil)
    }
}

/// 找系统的小窗窗口。每建一个小窗控制器系统就会多一个，换过视频后可能有好几个，都给出来。
@MainActor
enum PipWindows {
    static func find(besides main: UIWindow?) -> [UIWindow] {
        let all = everyWindow()
        let sure = all.filter { isSure($0) }
        if !sure.isEmpty { return sure }
        // 有的系统上就是个普通窗口，层级也正常：只能看大小，它比屏幕小得多
        return all.filter { window in
            guard type(of: window) == UIWindow.self, window !== main, !window.isKeyWindow else { return false }
            let screen = window.screen.bounds.size, size = window.bounds.size
            return size.width > 40 && size.height > 40 && size.width < screen.width * 0.95 && size.height < screen.height * 0.7
        }
    }

    static func isSure(_ window: UIWindow) -> Bool {
        NSStringFromClass(type(of: window)).contains("PGHosted") || window.windowLevel.rawValue == -10_000_000
    }

    private static func everyWindow() -> [UIWindow] {
        var list = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        // 小窗的窗口不一定算在 App 的场景里，要连系统内部的窗口一起列
        let name = NSSelectorFromString("allWindowsIncludingInternalWindows:onlyVisibleWindows:")
        if let method = class_getClassMethod(UIWindow.self, name) {
            typealias Lister = @convention(c) (AnyClass, Selector, Bool, Bool) -> Unmanaged<NSArray>?
            let lister = unsafeBitCast(method_getImplementation(method), to: Lister.self)
            for case let window as UIWindow in lister(UIWindow.self, name, true, false)?.takeUnretainedValue() ?? []
            where !list.contains(where: { $0 === window }) { list.append(window) }
        }
        return list
    }
}
