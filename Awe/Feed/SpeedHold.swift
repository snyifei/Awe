// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import SwiftUI

/// 看视频时长按画面：两边是倍速，中间出轮盘。
/// - 左右各 30%：按住 1.5 倍，左右滑换挡，往下滑锁定，松手后保持这个速度。
/// - 中间 40%：按住冒出轮盘，往一个方向滑高亮那颗，松手执行；松在中间就收起。
/// 识别器装在整个画面外层，压在文案或玻璃条上也算。
struct SpeedHold: UIGestureRecognizerRepresentable {
    let pool: PlayerPool
    @Binding var locks: Bool
    /// 画面宽度，用来分左右两边和中间
    let width: CGFloat
    /// 中间长按走轮盘：按下、手指移动、松手
    let wheel: WheelHold
    let allows: () -> Bool

    static let range: ClosedRange<Float> = 0.25...3
    private static let gear: CGFloat = 34, pull: CGFloat = 54
    /// 中间多宽算轮盘区（两边各留 30%）
    private static let middle: ClosedRange<CGFloat> = 0.3...0.7

    final class Coordinator {
        enum Mode { case none, speed, wheel }
        var mode = Mode.none
        var origin = CGPoint.zero
        let hit = UIImpactFeedbackGenerator(style: .medium), tick = UISelectionFeedbackGenerator()
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0.35
        return g
    }

    // Duo 内屏横着时窗口坐标不跟着转，左右和上下会对调；要用 SwiftUI 换算过的坐标
    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        let c = context.coordinator, at = context.converter.localLocation
        switch g.state {
        case .began:
            guard allows() else { c.mode = .none; return }
            let frac = width > 0 ? at.x / width : 0.5
            if Self.middle.contains(frac) {
                c.mode = .wheel
                wheel.began(at)
            } else {
                c.mode = .speed
                c.origin = at
                locks = false
                pool.boost = 1.5
                // 暂停着长按：直接用倍速放起来，松手后接着放
                if pool.clock.isPaused { pool.resume() }
                // 开始的那下震动交给 SwiftUI 的 sensoryFeedback（更稳），这里只把后面锁定/松手的发生器预热好
                c.hit.prepare()
                c.tick.prepare()
            }
        case .changed:
            switch c.mode {
            case .wheel: wheel.moved(at)
            case .speed:
                let down = at.y - c.origin.y > Self.pull
                if down != locks { locks = down; c.hit.impactOccurred(intensity: 0.7) }
                // 往下锁的时候手会歪，挡位不再跟着变
                guard !down else { return }
                let steps = Float(((at.x - c.origin.x) / Self.gear).rounded(.towardZero))
                let speed = min(max(1.5 + steps * 0.25, Self.range.lowerBound), Self.range.upperBound)
                if speed != pool.boost { pool.boost = speed; c.tick.selectionChanged(); c.tick.prepare() }
            case .none: break
            }
        case .ended, .cancelled, .failed:
            switch c.mode {
            case .wheel: wheel.ended(g.state == .ended)
            case .speed:
                if g.state == .ended, locks, let b = pool.boost { pool.rate = b }
                pool.boost = nil
                locks = false
                c.hit.impactOccurred()
            case .none: break
            }
            c.mode = .none
        default: break
        }
    }
}

/// 轮盘手势的回调：按下在哪、手指移到哪、松手
struct WheelHold {
    var began: (CGPoint) -> Void = { _ in }
    var moved: (CGPoint) -> Void = { _ in }
    var ended: (_ committed: Bool) -> Void = { _ in }
}

/// 胶囊倍速：档位设置里可填（逗号分隔，最多 5 个），默认 1.5 / 2 / 3；范围可选全局或单个视频
enum CapsuleSpeed {
    static var gears: [Float] {
        let raw = UserDefaults.standard.string(forKey: "play.capsuleSpeeds") ?? "1.5,2,3"
        var out: [Float] = []
        for part in raw.split(whereSeparator: { ",，、 ".contains($0) }) {
            if let v = Float(part), v > 0, v != 1, !out.contains(v) { out.append(v) }
            if out.count == 5 { break }
        }
        return out.isEmpty ? [1.5, 2, 3] : out
    }
    static var perVideo: Bool { UserDefaults.standard.bool(forKey: "play.speedPerVideo") }
    /// 正常 -> 各档位 -> 正常，依次切换
    static func next(after rate: Float) -> Float {
        let cycle = [Float(1)] + gears
        let i = cycle.firstIndex { abs($0 - rate) < 0.01 } ?? -1
        return cycle[(i + 1) % cycle.count]
    }
}

extension Float {
    /// 2× / 1.25×
    var speed: String { "\(Double(self).formatted(.number.precision(.fractionLength(0...2))))×" }
}

/// 按住时的提示，平时就在玻璃条里；面板开着、玻璃条收起来的时候单独浮在画面上
struct SpeedLabel: View {
    let speed: Float
    let locks: Bool
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: locks ? "lock.fill" : "forward.fill").font(.footnote).contentTransition(.symbolEffect(.replace))
                .frame(width: 20)
            Text(speed.speed).font(.title3.weight(.semibold)).monospacedDigit().contentTransition(.numericText(value: Double(speed)))
            Text(locks ? "松手后保持" : "左右换挡，下滑锁定").font(.footnote).foregroundStyle(.white.opacity(0.65)).contentTransition(.opacity)
        }
        .foregroundStyle(.white)
        .animation(.snappy(duration: 0.18), value: speed)
        .animation(.snappy(duration: 0.18), value: locks)
        .accessibilityElement(children: .combine)
    }
}
