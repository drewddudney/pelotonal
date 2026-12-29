import SwiftUI

/// Shared animation and Reduce Motion choices for the phone.
enum Motion {
    /// Bars, rings and numbers settling to their values.
    static let fill = Animation.spring(response: 0.8, dampingFraction: 0.86)
    /// Sections rising into place.
    static let entrance = Animation.spring(response: 0.6, dampingFraction: 0.88)
    /// Press feedback: quick and soft.
    static let press = Animation.spring(response: 0.26, dampingFraction: 0.72)
    /// What Reduce Motion gets instead of movement.
    static let fade = Animation.easeInOut(duration: 0.25)

    /// `animation`, or a plain fade when Reduce Motion is on.
    static func choose(_ animation: Animation, reduce: Bool) -> Animation { reduce ? fade : animation }
}

// MARK: - Entrance, press, numbers

private struct StaggeredEntrance: ViewModifier {
    let index: Int
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .opacity(visible ? 1 : 0)
            .offset(y: visible || reduceMotion ? 0 : 22)
            .animation(reduceMotion ? Motion.fade : Motion.entrance.delay(0.04 + Double(index) * 0.065), value: visible)
    }
}

extension View {
    /// Fades and rises in when `visible` turns true, `index` steps later than the card above it. Fade only under Reduce Motion.
    func staggeredEntrance(_ index: Int, visible: Bool) -> some View { modifier(StaggeredEntrance(index: index, visible: visible)) }
    /// A soft light sweeping across, for placeholders while the first load is in flight. Still under Reduce Motion.
    func shimmering(_ active: Bool = true) -> some View { modifier(Shimmer(active: active)) }
}

/// Tappable cards and rows: a gentle press-in on touch, never blocking the scroll.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    func makeBody(configuration: Configuration) -> some View { PressedLabel(configuration: configuration, scale: scale) }
    private struct PressedLabel: View {
        let configuration: Configuration
        let scale: CGFloat
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        var body: some View {
            configuration.label
                .scaleEffect(configuration.isPressed && !reduceMotion ? scale : 1)
                .opacity(configuration.isPressed ? 0.82 : 1)
                .animation(Motion.press, value: configuration.isPressed)
        }
    }
}

extension ButtonStyle where Self == PressableStyle {
    static var pressable: PressableStyle { PressableStyle() }
}

// MARK: - Loading placeholders

private struct Shimmer: ViewModifier {
    var active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.overlay {
            if active && !reduceMotion {
                TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                    let period = 1.6
                    let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: period) / period
                    GeometryReader { proxy in
                        let width = proxy.size.width
                        LinearGradient(colors: [.white.opacity(0), .white.opacity(0.07), .white.opacity(0)], startPoint: .leading, endPoint: .trailing)
                            .frame(width: width * 0.5)
                            .offset(x: -width * 0.5 + phase * width * 1.5)
                    }
                }
                .mask(content)
                .allowsHitTesting(false)
            }
        }
    }
}

/// A rounded placeholder bar the size of the text or number it stands in for.
struct SkeletonBlock: View {
    var width: CGFloat? = nil
    var height: CGFloat = 12
    var fill: Color = Theme.rowRule
    var body: some View {
        RoundedRectangle(cornerRadius: height / 2.5, style: .continuous)
            .fill(fill)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

// MARK: - Celebration

/// A screen point kept outside SwiftUI state, so tracking it while scrolling doesn't re-render anything.
final class ScreenPoint {
    var point: CGPoint?
}

/// A one-shot burst of brand-coloured confetti and tiny rings. Increase `shots` to fire; it bursts from `origin()`
/// (global coordinates) or the upper middle of its frame. Drawn in a Canvas from closed-form motion, so nothing is
/// stored per frame; touches pass through, and it never fires under Reduce Motion.
struct ConfettiBurst: View {
    let shots: Int
    var origin: () -> CGPoint? = { nil }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pieces: [ConfettiPiece] = []
    @State private var start = Date.distantPast
    @State private var frame = CGRect.zero
    var body: some View {
        TimelineView(.animation(paused: pieces.isEmpty)) { context in
            Canvas { canvas, _ in
                let t = context.date.timeIntervalSince(start)
                for piece in pieces { piece.draw(in: canvas, at: t) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
        .task(id: shots) {
            guard shots > 0, !reduceMotion else { return }
            let global = origin() ?? CGPoint(x: frame.midX, y: frame.minY + frame.height * 0.3)
            pieces = ConfettiPiece.burst(at: CGPoint(x: global.x - frame.minX, y: global.y - frame.minY), width: frame.width)
            start = .now
            try? await Task.sleep(for: .seconds(ConfettiPiece.longestLife))
            pieces = []
        }
    }
}

private struct ConfettiPiece {
    enum Shape { case strip, dot, ring }
    static let longestLife = 3.8
    var shape: Shape
    var color: Color
    var origin: CGPoint
    var velocity: CGVector
    var drag: Double
    var fall: Double
    var size: Double
    var spin: Double
    var flip: Double
    var sway: Double
    var swayRate: Double
    var phase: Double
    var delay: Double
    var life: Double

    /// Bursts up and out, slows with air drag, then drifts down at a gentle terminal speed with a little sway.
    func position(at t: Double) -> CGPoint {
        let e = (1 - exp(-drag * t)) / drag
        return CGPoint(x: origin.x + velocity.dx * e + sin(phase + swayRate * t) * sway * min(1, t),
                       y: origin.y + velocity.dy * e + fall * (t - e))
    }

    func draw(in canvas: GraphicsContext, at time: Double) {
        let age = time - delay
        guard age > 0, age < life else { return }
        let p = position(at: age)
        var c = canvas
        c.opacity = min(1, age / 0.08) * min(1, (life - age) / 0.7)
        c.translateBy(x: p.x, y: p.y)
        c.rotate(by: .radians(phase + spin * age))
        c.scaleBy(x: cos(phase + flip * age), y: 1)
        switch shape {
        case .strip:
            c.fill(Path(roundedRect: CGRect(x: -size * 0.32, y: -size * 0.7, width: size * 0.64, height: size * 1.4), cornerRadius: 1.2), with: .color(color))
        case .dot:
            c.fill(Path(ellipseIn: CGRect(x: -size / 2, y: -size / 2, width: size, height: size)), with: .color(color))
        case .ring:
            c.stroke(Path(ellipseIn: CGRect(x: -size / 2, y: -size / 2, width: size, height: size)), with: .color(color), lineWidth: size * 0.26)
        }
    }

    static func burst(at origin: CGPoint, width: Double, count: Int = 90) -> [ConfettiPiece] {
        let palette: [Color] = [Theme.gold, Theme.gold, Theme.goldLight, Theme.live, Theme.tracked, Theme.amberDeep, .white]
        // Lean the fan toward the open side of the screen.
        let lean = origin.x < width * 0.4 ? 25.0 : origin.x > width * 0.6 ? -25.0 : 0
        return (0..<count).map { i in
            let angle = (Double.random(in: -150 ... -30) + lean) * .pi / 180
            let speed = Double.random(in: 380 ... 900)
            let roll = Double.random(in: 0..<1)
            return ConfettiPiece(shape: roll < 0.55 ? .strip : roll < 0.75 ? .dot : .ring,
                                 color: palette[i % palette.count], origin: origin,
                                 velocity: CGVector(dx: cos(angle) * speed, dy: sin(angle) * speed),
                                 drag: Double.random(in: 2.2 ... 3.2), fall: Double.random(in: 120 ... 210),
                                 size: Double.random(in: 6 ... 10), spin: Double.random(in: -6 ... 6),
                                 flip: Double.random(in: 4 ... 11), sway: Double.random(in: 6 ... 18),
                                 swayRate: Double.random(in: 2.5 ... 5.5), phase: Double.random(in: 0 ..< 2 * .pi),
                                 delay: i < count * 2 / 3 ? 0 : Double.random(in: 0.08 ... 0.2),
                                 life: Double.random(in: 2.6 ... longestLife - 0.05))
        }
    }
}
