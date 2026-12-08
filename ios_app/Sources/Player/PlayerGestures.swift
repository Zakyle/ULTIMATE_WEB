import AVFoundation
import MediaPlayer
import SwiftUI
import UIKit

/// 画面和上面的手势，规则跟网页播放器（useTouchGestures.js）一致：
/// 单击显示控制栏，双击两侧快进快退、中间暂停；左右滑拖进度，左边上下滑调亮度、右边调音量，中间往下滑关闭；
/// 长按临时倍速，按住左右移动换倍数；双指张开 / 捏合切换填满。
struct SurfaceView: UIViewRepresentable {
    let model: PlayerModel
    let locked: Bool
    let onTap: () -> Void
    @Binding var hud: Hud?
    @Binding var scrub: Double?
    @Binding var dragDown: CGFloat

    static let pressRates: [Float] = [1.5, 2, 3, 4]

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let host = HostView(stage: model.stage)
        let c = context.coordinator
        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        let single = UITapGestureRecognizer(target: c, action: #selector(Coordinator.singleTap))
        single.require(toFail: double)
        let pan = UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:)))
        pan.maximumNumberOfTouches = 1
        pan.delegate = c
        let press = UILongPressGestureRecognizer(target: c, action: #selector(Coordinator.press(_:)))
        press.minimumPressDuration = 0.4
        let pinch = UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:)))
        [double, single, pan, press, pinch].forEach(host.addGestureRecognizer)
        // 藏起来的系统音量条：能调系统音量，也避免弹系统的音量提示
        c.volumeView.frame = CGRect(x: -2000, y: -2000, width: 100, height: 40)
        host.addSubview(c.volumeView)
        return host
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.parent = self }

    /// 播放器画面全程只有一个，跟着当前界面走
    private final class HostView: UIView {
        private let stage: UIView

        init(stage: UIView) {
            self.stage = stage
            super.init(frame: .zero)
            addSubview(stage)
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layoutSubviews() {
            super.layoutSubviews()
            if stage.superview === self { stage.frame = bounds }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        enum Mode { case seek, brightness, volume, dismiss }
        var parent: SurfaceView
        let volumeView = MPVolumeView()
        private var mode: Mode?
        private var start = 0.0
        private var pressStart: CGFloat = 0
        private var pressBase = 0
        private var pressIndex = 0
        private var pressing = false
        private var clear: Task<Void, Never>?
        private let haptic = UISelectionFeedbackGenerator()

        init(_ parent: SurfaceView) { self.parent = parent }

        private var model: PlayerModel { parent.model }
        private var slider: UISlider? { volumeView.subviews.compactMap { $0 as? UISlider }.first }

        private func show(_ hud: Hud?, hideAfter: Double? = nil) {
            clear?.cancel()
            parent.hud = hud
            guard let hideAfter else { return }
            clear = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(hideAfter))
                if !Task.isCancelled { self?.parent.hud = nil }
            }
        }

        @objc func singleTap() { parent.onTap() }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard !parent.locked, let view = g.view else { return }
            let x = g.location(in: view).x / max(1, view.bounds.width)
            if x < 0.35 || x > 0.65 {
                let delta = x < 0.5 ? -model.seekStep : model.seekStep
                model.jump(delta)
                show(.skip(delta), hideAfter: 0.7)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } else {
                model.toggle()
            }
        }

        @objc func press(_ g: UILongPressGestureRecognizer) {
            guard !parent.locked, let view = g.view else { return }
            let rates = SurfaceView.pressRates
            switch g.state {
            case .began where model.isPlaying:
                pressing = true
                pressStart = g.location(in: view).x
                pressBase = rates.firstIndex(of: model.pressRate) ?? 1
                pressIndex = pressBase
                model.holdRate(rates[pressIndex])
                show(.press(rates[pressIndex], rates))
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            case .changed where pressing:
                let offset = Int(((g.location(in: view).x - pressStart) / 44).rounded())
                let index = max(0, min(rates.count - 1, pressBase + offset))
                guard index != pressIndex else { return }
                pressIndex = index
                model.holdRate(rates[index])
                show(.press(rates[index], rates))
                haptic.selectionChanged()
            case .ended, .cancelled, .failed:
                guard pressing else { return }
                pressing = false
                model.holdRate(nil)
                show(nil)
            default: break
            }
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            guard !parent.locked, g.state == .ended else { return }
            model.setAspect(g.scale > 1 ? .fill : .fit)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer, let view = pan.view else { return true }
            guard !parent.locked else { return false }
            // 让开屏幕上下边缘的系统手势
            let y = pan.location(in: view).y
            return y > 30 && y < view.bounds.height - 40
        }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let view = g.view else { return }
            let move = g.translation(in: view)
            let screen = view.window?.windowScene?.screen
            switch g.state {
            case .began:
                let v = g.velocity(in: view)
                let x = g.location(in: view).x / max(1, view.bounds.width)
                mode = nil
                if abs(v.x) > abs(v.y) {
                    guard model.duration > 0, model.gestures else { return }
                    mode = .seek
                    start = model.time
                } else if x > 0.35, x < 0.65 {
                    if v.y > 0 { mode = .dismiss }
                } else if model.gestures {
                    mode = x < 0.5 ? .brightness : .volume
                    start = x < 0.5 ? Double(screen?.brightness ?? 0.5)
                        : Double(slider?.value ?? AVAudioSession.sharedInstance().outputVolume)
                }
            case .changed:
                let vertical = -Double(move.y / max(1, view.bounds.height * 0.75))
                switch mode {
                case .seek:
                    // 划满一屏：短视频走完全片，长视频走 6 分钟
                    let span = min(model.duration, 360)
                    let t = max(0, min(model.duration - 0.5, start + Double(move.x / max(1, view.bounds.width)) * span))
                    parent.scrub = t
                    show(.seek(t, model.duration, t - start))
                case .brightness:
                    let value = max(0, min(1, start + vertical))
                    screen?.brightness = value
                    show(.brightness(value))
                case .volume:
                    let value = max(0, min(1, start + vertical))
                    slider?.value = Float(value)
                    slider?.sendActions(for: .valueChanged)
                    show(.volume(value))
                case .dismiss:
                    parent.dragDown = max(0, move.y)
                case nil: break
                }
            case .ended, .cancelled, .failed:
                let ended = g.state == .ended
                switch mode {
                case .seek:
                    if ended, let t = parent.scrub { model.seek(t) }
                    parent.scrub = nil
                    show(nil)
                case .dismiss:
                    if ended, move.y > 110 || g.velocity(in: view).y > 900 {
                        dismiss(view.bounds.height)
                    } else {
                        withAnimation(.spring(duration: 0.4, bounce: 0.2)) { parent.dragDown = 0 }
                    }
                case .brightness, .volume: show(parent.hud, hideAfter: 0.4)
                case nil: break
                }
                mode = nil
            default: break
            }
        }

        private func dismiss(_ height: CGFloat) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            let model = model
            withAnimation(.easeOut(duration: 0.22)) { parent.dragDown = height } completion: { model.close() }
        }
    }
}
