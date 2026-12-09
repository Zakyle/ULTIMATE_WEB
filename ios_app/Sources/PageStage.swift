import UIKit
import WebKit

/// 网页的切页动画。网页里切页只是换内容，画面由这里来动：推入、退出、从封面放大、跟手侧滑返回。
/// 网页那边的顺序见 comic_frontend/src/runtime/iosPages.js：prepare（给旧页面拍一张盖住）→ 网页换内容 → run（开始动）。
final class PageStage: UIView, UIGestureRecognizerDelegate {
    /// 侧滑返回划到底了，让网页返回上一页
    var onBack: (() -> Void)?

    private struct Pending {
        let kind: String
        let count: Int
        let shot: UIView
        /// 点的封面：位置、圆角、当时的样子
        var cover: (rect: CGRect, radius: CGFloat, image: UIView)?
    }

    private let web: WKWebView
    /// 装着网页，动的是它；网页自己的大小不变，不会重新排版
    private let page = UIView()
    /// 垫在下面的上一页
    private let under = UIView()
    private let shade = UIView()
    /// 前面几页的样子，没有（转过屏幕、太久以前）就是 nil
    private var history: [UIView?] = []
    private var pending: Pending?
    /// 侧滑返回后盖着，等网页真的换过去
    private var covering: UIView?
    private var ticket = 0
    /// 从手指按下的地方往右划能不能返回，每次按下时网页说
    var swipeAllowed = false
    private var lastSize = CGSize.zero
    private var watchdog: Task<Void, Never>?
    private let pan = UIPanGestureRecognizer()

    private let corner: CGFloat = 48
    private let shift: CGFloat = 0.3
    private let dim: CGFloat = 0.28

    init(web: WKWebView) {
        self.web = web
        super.init(frame: .zero)
        clipsToBounds = true
        under.clipsToBounds = true
        under.isUserInteractionEnabled = false
        under.isHidden = true
        shade.backgroundColor = .black
        shade.isUserInteractionEnabled = false
        shade.alpha = 0
        page.clipsToBounds = true
        page.layer.cornerCurve = .continuous
        [under, shade, page].forEach(addSubview)
        page.addSubview(web)
        pan.addTarget(self, action: #selector(panned(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = self
        addGestureRecognizer(pan)
        web.scrollView.panGestureRecognizer.require(toFail: pan)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.size != lastSize else { return }
        if lastSize != .zero {
            settle()
            dropCover()
            history = history.map { _ in nil }
        }
        lastSize = bounds.size
        [under, shade, page].forEach { $0.frame = bounds }
        web.frame = page.bounds
    }

    // ---------- 网页发来的

    func prepare(_ data: [String: Any]) {
        run()
        settle()
        dropCover()
        guard bounds.width > 0, let shot = web.snapshotView(afterScreenUpdates: false) else { return }
        var next = Pending(kind: data["kind"] as? String ?? "push", count: data["count"] as? Int ?? 1, shot: shot)
        if let box = data["cover"] as? [String: Any], let x = box["x"] as? Double, let y = box["y"] as? Double,
           let w = box["width"] as? Double, let h = box["height"] as? Double, w > 0, h > 0 {
            let rect = CGRect(x: x, y: y, width: w, height: h)
            if let image = web.resizableSnapshotView(from: rect, afterScreenUpdates: false, withCapInsets: .zero) {
                next.cover = (rect, CGFloat(box["radius"] as? Double ?? 12), image)
            }
        }
        pending = next
        // 先用旧画面盖住，网页在底下换内容
        shot.frame = bounds
        shot.isUserInteractionEnabled = false
        addSubview(shot)
        wait(1.2) { [weak self] in self?.run() }
    }

    func run() {
        watchdog?.cancel()
        guard let next = pending else { return dropCover(animated: true) }
        pending = nil
        switch next.kind {
        case "pop", "up": pop(next)
        case "tab": tab(next)
        default: push(next)
        }
    }

    /// 没切成：撤掉盖着的画面。
    func cancel() {
        watchdog?.cancel()
        pending?.shot.removeFromSuperview()
        pending = nil
        // 侧滑返回没走成，还在原来那一页
        if let covering { history.append(covering) }
        dropCover(animated: true)
    }

    func reset() {
        cancel()
        swipeAllowed = false
        history = []
    }

    // ---------- 动画

    private func animate(_ duration: Double, _ body: @escaping () -> Void, done: @escaping () -> Void) {
        ticket += 1
        let mine = ticket
        UIView.animate(springDuration: duration, bounce: 0, options: [.allowUserInteraction, .beginFromCurrentState], animations: body) { [weak self] _ in
            guard let self, mine == self.ticket else { return }
            done()
            self.settle()
        }
    }

    /// 停掉动画，全部归位。
    private func settle() {
        ticket += 1
        for view in [under, shade, page] {
            view.layer.removeAllAnimations()
            view.transform = .identity
        }
        page.mask = nil
        page.layer.cornerRadius = 0
        page.subviews.filter { $0 !== web }.forEach { $0.removeFromSuperview() }
        under.subviews.forEach { $0.removeFromSuperview() }
        under.isHidden = true
        shade.alpha = 0
        sendSubviewToBack(shade)
        sendSubviewToBack(under)
    }

    private func showUnder(_ view: UIView?) {
        let shown = view ?? UIView()
        if view == nil { shown.backgroundColor = web.underPageBackgroundColor }
        shown.transform = .identity
        shown.alpha = 1
        shown.frame = bounds
        under.addSubview(shown)
        under.isHidden = false
    }

    private func remember(_ shot: UIView) {
        history.append(shot)
        // 截图占内存，太久以前的不留
        if history.count > 8 { history[history.count - 9] = nil }
    }

    private func push(_ next: Pending) {
        remember(next.shot)
        showUnder(next.shot)
        if let cover = next.cover { return zoom(cover) }
        page.transform = CGAffineTransform(translationX: bounds.width, y: 0)
        page.layer.cornerRadius = corner
        animate(0.38, { [self] in
            page.transform = .identity
            under.transform = CGAffineTransform(translationX: -bounds.width * shift, y: 0)
            shade.alpha = dim
        }, done: {})
    }

    /// 新页面从点的封面放大出来。
    private func zoom(_ cover: (rect: CGRect, radius: CGFloat, image: UIView)) {
        let scale = cover.rect.width / bounds.width
        let start = CGRect(x: 0, y: 0, width: bounds.width, height: cover.rect.height / scale)
        let mask = UIView(frame: start)
        mask.backgroundColor = .black
        mask.layer.cornerCurve = .continuous
        mask.layer.cornerRadius = cover.radius / scale
        page.mask = mask
        page.transform = CGAffineTransform(
            translationX: cover.rect.minX - (bounds.width - bounds.width * scale) / 2,
            y: cover.rect.minY - (bounds.height - bounds.height * scale) / 2
        ).scaledBy(x: scale, y: scale)
        cover.image.frame = start
        page.addSubview(cover.image)
        UIView.animate(withDuration: 0.18, delay: 0.03, options: .curveEaseOut) { cover.image.alpha = 0 }
        animate(0.4, { [self] in
            page.transform = .identity
            mask.frame = bounds
            mask.layer.cornerRadius = corner
            under.transform = CGAffineTransform(scaleX: 0.95, y: 0.95)
            shade.alpha = dim
        }, done: {})
    }

    private func pop(_ next: Pending) {
        let shot = next.shot
        // 动画是返回，实际是往前走了一步
        if next.kind == "up" { remember(shot) } else { history.removeLast(min(next.count, history.count)) }
        shot.clipsToBounds = true
        shot.layer.cornerCurve = .continuous
        shot.layer.cornerRadius = corner
        insertSubview(shade, belowSubview: shot)
        shade.alpha = dim
        page.transform = CGAffineTransform(translationX: -bounds.width * shift, y: 0)
        animate(0.35, { [self] in
            page.transform = .identity
            shade.alpha = 0
            shot.transform = CGAffineTransform(translationX: bounds.width, y: 0)
        }, done: {})
        remove(shot, after: 0.5)
    }

    private func tab(_ next: Pending) {
        history = []
        let shot = next.shot
        // 新页面轻轻浮上来
        page.transform = CGAffineTransform(scaleX: 0.975, y: 0.975)
        animate(0.28, { [self] in page.transform = .identity }, done: {})
        UIView.animate(withDuration: 0.16, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { shot.alpha = 0 }
        remove(shot, after: 0.25)
    }

    private func remove(_ view: UIView, after seconds: Double) {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            view.removeFromSuperview()
        }
    }

    private func dropCover(animated: Bool = false) {
        guard let view = covering else { return }
        covering = nil
        guard animated else { return view.removeFromSuperview() }
        UIView.animate(withDuration: 0.18, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { view.alpha = 0 }
        remove(view, after: 0.2)
    }

    private func wait(_ seconds: Double, _ then: @escaping @MainActor () -> Void) {
        watchdog?.cancel()
        watchdog = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { then() }
        }
    }

    // ---------- 侧滑返回

    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        guard g === pan else { return super.gestureRecognizerShouldBegin(g) }
        guard swipeAllowed, !history.isEmpty, pending == nil, covering == nil else { return false }
        let v = pan.velocity(in: self)
        return v.x > 0 && v.x > abs(v.y) * 1.3
    }

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let x = max(0, g.translation(in: self).x)
        let progress = min(1, x / max(1, bounds.width))
        switch g.state {
        case .began:
            settle()
            guard let last = history.last else { return }
            showUnder(last)
            page.layer.cornerRadius = corner
            follow(0)
        case .changed:
            follow(progress)
        case .ended, .cancelled, .failed:
            let v = g.velocity(in: self).x
            if g.state == .ended, v > 450 || (progress > 0.4 && v > -100), !history.isEmpty {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred()
                animate(0.27, { [self] in follow(1) }, done: { [weak self] in self?.wentBack() })
            } else {
                animate(0.29, { [self] in follow(0) }, done: {})
            }
        default: break
        }
    }

    private func follow(_ progress: CGFloat) {
        page.transform = CGAffineTransform(translationX: bounds.width * progress, y: 0)
        under.transform = CGAffineTransform(translationX: -bounds.width * shift * (1 - progress), y: 0)
        shade.alpha = dim * (1 - progress)
    }

    /// 上一页的样子盖在最上面，网页在底下返回。
    private func wentBack() {
        guard !history.isEmpty else { return }
        let view: UIView
        if let last = history.removeLast() {
            view = last
        } else {
            view = UIView()
            view.backgroundColor = web.underPageBackgroundColor
        }
        view.removeFromSuperview()
        view.transform = .identity
        view.frame = bounds
        view.isUserInteractionEnabled = false
        addSubview(view)
        covering = view
        onBack?()
        wait(2) { [weak self] in self?.dropCover(animated: true) }
    }
}
