import SwiftUI

/// 容器中的液体，前后两层波浪缓缓平移
///
/// 由 Core Animation 播放，应用自身不逐帧计算
struct Liquid: NSViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var isStill
    @Environment(\.controlActiveState) private var activity
    /// 液面高度占容器的比例
    let level: Double
    /// 容器在整排中的位置，用于截取共用渐变
    let start: Double
    let total: Double

    func makeNSView(context: Context) -> LiquidView { LiquidView() }

    func updateNSView(_ view: LiquidView, context: Context) {
        view.update(level: level, start: start, total: total, isStill: isStill, isFlowing: !isStill && activity != .inactive)
    }
}

final class LiquidView: NSView {
    private let back = Wave(amplitude: 6, period: 11, isReversed: true, opacity: 0.4)
    private let front = Wave(amplitude: 4, period: 7.5, isReversed: false, opacity: 1)
    private var level = 0.0
    private var start = 0.0
    private var total = 1.0
    private var isStill = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        for wave in [back, front] { layer?.addSublayer(wave.body) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func update(level: Double, start: Double, total: Double, isStill: Bool, isFlowing: Bool) {
        let isRising = level != self.level && !isStill
        (self.level, self.start, self.total, self.isStill) = (level, start, total, isStill)
        arrange(isRising: isRising)
        for wave in [back, front] { wave.isFlowing = isFlowing }
    }

    override func layout() {
        super.layout()
        arrange(isRising: false)
    }

    private func arrange(isRising: Bool) {
        guard bounds.width > 0 else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for wave in [back, front] { wave.arrange(in: bounds.size, level: level, start: start, total: total, isRising: isRising) }
        CATransaction.commit()
    }
}

/// 一层波浪：渐变填充，以波形为蒙版。蒙版上下移动表示液面高度，其中的波形左右平移
@MainActor
private final class Wave {
    let body = CAGradientLayer()
    private let surface = CALayer()
    private let shape = CAShapeLayer()
    private let amplitude: Double
    private let period: Double
    private let isReversed: Bool
    private var drawn: (size: CGSize, isWavy: Bool)?

    init(amplitude: Double, period: Double, isReversed: Bool, opacity: Float) {
        self.amplitude = amplitude
        self.period = period
        self.isReversed = isReversed
        body.colors = Tide.colors.map { NSColor($0).cgColor }
        body.opacity = opacity
        body.mask = surface
        surface.addSublayer(shape)
        surface.anchorPoint = .zero
        shape.anchorPoint = .zero
        shape.speed = 0
    }

    /// 停止时波形留在原处
    var isFlowing = false {
        didSet {
            guard isFlowing != oldValue else { return }
            if isFlowing {
                let paused = shape.timeOffset
                shape.speed = 1
                shape.timeOffset = 0
                shape.beginTime = 0
                shape.beginTime = shape.convertTime(CACurrentMediaTime(), from: nil) - paused
            } else {
                shape.timeOffset = shape.convertTime(CACurrentMediaTime(), from: nil)
                shape.speed = 0
            }
        }
    }

    func arrange(in size: CGSize, level: Double, start: Double, total: Double, isRising: Bool) {
        body.frame = CGRect(origin: .zero, size: size)
        body.startPoint = CGPoint(x: -start / size.width, y: 0.5)
        body.endPoint = CGPoint(x: (total - start) / size.width, y: 0.5)
        let isWavy = size.width > 60 && level < 0.97
        if drawn?.size != size || drawn?.isWavy != isWavy {
            drawn = (size, isWavy)
            draw(size, isWavy)
        }
        // 没有可清理的内容时，把波峰也移出容器
        let height = level > 0 ? level * size.height : -amplitude - 1
        if isRising {
            let rise = CASpringAnimation(keyPath: "position.y")
            rise.fromValue = surface.presentation()?.position.y ?? surface.position.y
            rise.toValue = height
            rise.stiffness = 32
            rise.damping = 8
            rise.duration = rise.settlingDuration
            surface.add(rise, forKey: "rise")
        }
        surface.position = CGPoint(x: 0, y: height)
    }

    private func draw(_ size: CGSize, _ isWavy: Bool) {
        let length = size.width / max(1, (size.width / 150).rounded())
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: -size.height - amplitude))
        for x in stride(from: 0, through: size.width + length + 2, by: 2) {
            path.addLine(to: CGPoint(x: x, y: isWavy ? sin(x / length * 2 * .pi) * amplitude : 0))
        }
        path.addLine(to: CGPoint(x: size.width + length + 2, y: -size.height - amplitude))
        path.closeSubpath()
        shape.path = path
        shape.removeAnimation(forKey: "flow")
        guard isWavy else { return }
        let flow = CABasicAnimation(keyPath: "position.x")
        flow.fromValue = isReversed ? 0 : -length
        flow.toValue = isReversed ? -length : 0
        flow.duration = period
        flow.repeatCount = .infinity
        flow.isRemovedOnCompletion = false
        flow.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 24)
        shape.add(flow, forKey: "flow")
    }
}
