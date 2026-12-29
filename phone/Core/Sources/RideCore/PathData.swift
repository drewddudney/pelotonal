import Foundation

/// The path of an SVG drawing as steps an app can draw: every command there is (M L H V C S Q T A Z), absolute or
/// relative. The server sends its machines this way (`MyGym.Stroke`), so a new kind of machine brings its own drawing.
/// Arcs become curves.
public struct PathData: Equatable, Sendable {
    public enum Step: Equatable, Sendable {
        case move(CGPoint)
        case line(CGPoint)
        case curve(CGPoint, CGPoint, to: CGPoint)
        case quad(CGPoint, to: CGPoint)
        case close
    }
    public let steps: [Step]

    /// Nil when anything in it can't be read: half a drawing looks broken, none leaves room for the mark.
    public init?(_ text: String) {
        var scan = Scan(text: Array(text.utf8))
        var steps: [Step] = [], at = CGPoint.zero, start = CGPoint.zero
        var command: UInt8 = 0
        // The last curve's second handle: S and T go on in its direction.
        var handle: (cubic: CGPoint?, quad: CGPoint?) = (nil, nil)
        while !scan.atEnd {
            // Numbers without a letter repeat the last command; nothing repeats a Z.
            if let next = scan.command() { command = next } else if command | 32 == UInt8(ascii: "z") { return nil }
            let relative = command > 96
            func point(_ x: Double, _ y: Double) -> CGPoint {
                relative ? CGPoint(x: at.x + x, y: at.y + y) : CGPoint(x: x, y: y)
            }
            func onward(_ last: CGPoint?) -> CGPoint {
                last.map { CGPoint(x: 2 * at.x - $0.x, y: 2 * at.y - $0.y) } ?? at
            }
            guard !steps.isEmpty || command | 32 == UInt8(ascii: "m") else { return nil }
            var next: (cubic: CGPoint?, quad: CGPoint?) = (nil, nil)
            defer { handle = next }
            switch command | 32 {
            case UInt8(ascii: "m"):
                guard let x = scan.number(), let y = scan.number() else { return nil }
                at = point(x, y)
                start = at
                steps.append(.move(at))
                // Further pairs after a move are lines.
                command = relative ? UInt8(ascii: "l") : UInt8(ascii: "L")
            case UInt8(ascii: "l"):
                guard let x = scan.number(), let y = scan.number() else { return nil }
                at = point(x, y)
                steps.append(.line(at))
            case UInt8(ascii: "h"):
                guard let x = scan.number() else { return nil }
                at.x = relative ? at.x + x : x
                steps.append(.line(at))
            case UInt8(ascii: "v"):
                guard let y = scan.number() else { return nil }
                at.y = relative ? at.y + y : y
                steps.append(.line(at))
            case UInt8(ascii: "c"):
                guard let a = scan.number(), let b = scan.number(), let c = scan.number(), let d = scan.number(),
                      let x = scan.number(), let y = scan.number() else { return nil }
                let two = point(c, d), end = point(x, y)
                steps.append(.curve(point(a, b), two, to: end))
                next.cubic = two
                at = end
            case UInt8(ascii: "s"):
                guard let c = scan.number(), let d = scan.number(), let x = scan.number(), let y = scan.number() else { return nil }
                let two = point(c, d), end = point(x, y)
                steps.append(.curve(onward(handle.cubic), two, to: end))
                next.cubic = two
                at = end
            case UInt8(ascii: "q"):
                guard let a = scan.number(), let b = scan.number(), let x = scan.number(), let y = scan.number() else { return nil }
                let bend = point(a, b), end = point(x, y)
                steps.append(.quad(bend, to: end))
                next.quad = bend
                at = end
            case UInt8(ascii: "t"):
                guard let x = scan.number(), let y = scan.number() else { return nil }
                let bend = onward(handle.quad), end = point(x, y)
                steps.append(.quad(bend, to: end))
                next.quad = bend
                at = end
            case UInt8(ascii: "a"):
                guard let rx = scan.number(), let ry = scan.number(), let turn = scan.number(),
                      let large = scan.flag(), let sweep = scan.flag(), let x = scan.number(), let y = scan.number() else { return nil }
                let end = point(x, y)
                steps += Self.arc(from: at, to: end, rx: abs(rx), ry: abs(ry), degrees: turn, large: large, sweep: sweep)
                at = end
            case UInt8(ascii: "z"):
                steps.append(.close)
                at = start
            default: return nil
            }
        }
        guard !steps.isEmpty else { return nil }
        self.steps = steps
    }

    /// An elliptical arc as curves of a quarter turn at most (SVG 1.1, appendix F.6).
    private static func arc(from a: CGPoint, to b: CGPoint, rx: Double, ry: Double, degrees: Double,
                            large: Bool, sweep: Bool) -> [Step] {
        guard a != b else { return [] }
        guard rx > 0, ry > 0 else { return [.line(b)] }
        let turn = degrees * .pi / 180, cosine = cos(turn), sine = sin(turn)
        let dx = (a.x - b.x) / 2, dy = (a.y - b.y) / 2
        let x = cosine * dx + sine * dy, y = -sine * dx + cosine * dy
        // An arc too small to reach its end grows until it does.
        let grow = max(1, ((x * x) / (rx * rx) + (y * y) / (ry * ry)).squareRoot())
        let rx = rx * grow, ry = ry * grow
        let below = rx * rx * y * y + ry * ry * x * x
        let share = max(0, (rx * rx * ry * ry - below) / below).squareRoot() * (large == sweep ? -1 : 1)
        let cx = share * rx * y / ry, cy = -share * ry * x / rx
        let center = CGPoint(x: cosine * cx - sine * cy + (a.x + b.x) / 2, y: sine * cx + cosine * cy + (a.y + b.y) / 2)
        let from = atan2((y - cy) / ry, (x - cx) / rx)
        var sweepAngle = atan2((-y - cy) / ry, (-x - cx) / rx) - from
        if sweep, sweepAngle < 0 { sweepAngle += 2 * .pi }
        if !sweep, sweepAngle > 0 { sweepAngle -= 2 * .pi }

        let pieces = max(1, Int((abs(sweepAngle) / (.pi / 2) - 1e-6).rounded(.up)))
        let step = sweepAngle / Double(pieces), handle = 4 / 3 * tan(step / 4)
        func place(_ u: Double, _ v: Double) -> CGPoint {
            CGPoint(x: center.x + cosine * rx * u - sine * ry * v, y: center.y + sine * rx * u + cosine * ry * v)
        }
        return (0..<pieces).map { index in
            let one = from + Double(index) * step, two = one + step
            return .curve(place(cos(one) - handle * sin(one), sin(one) + handle * cos(one)),
                          place(cos(two) + handle * sin(two), sin(two) - handle * cos(two)),
                          to: index == pieces - 1 ? b : place(cos(two), sin(two)))
        }
    }

    /// Reads numbers written as tightly as SVG allows: "M4-10-6 0", "a.5.5 0 014 4".
    private struct Scan {
        let text: [UInt8]
        var place = 0

        var atEnd: Bool {
            mutating get { skip(); return place >= text.count }
        }
        private mutating func skip() {
            while place < text.count, [32, 9, 10, 13, 44].contains(text[place]) { place += 1 }
        }
        mutating func command() -> UInt8? {
            skip()
            guard place < text.count else { return nil }
            let byte = text[place]
            guard (65...90).contains(byte) || (97...122).contains(byte) else { return nil }
            place += 1
            return byte
        }
        mutating func flag() -> Bool? {
            skip()
            guard place < text.count, text[place] == 48 || text[place] == 49 else { return nil }
            place += 1
            return text[place - 1] == 49
        }
        mutating func number() -> Double? {
            skip()
            let start = place
            func digits() { while place < text.count, (48...57).contains(text[place]) { place += 1 } }
            if place < text.count, text[place] == 45 || text[place] == 43 { place += 1 }
            digits()
            if place < text.count, text[place] == 46 { place += 1; digits() }
            if place < text.count, text[place] | 32 == 101 {
                place += 1
                if place < text.count, text[place] == 45 || text[place] == 43 { place += 1 }
                digits()
            }
            guard place > start, let value = Double(String(decoding: text[start..<place], as: UTF8.self)), value.isFinite else { return nil }
            return value
        }
    }
}
