import SwiftUI

extension Gym {
    /// The gym's own drawing of a body, from the front and from the back, with the trained muscles in the person's color.
    /// The Tonal's pages show the same one (its app, `BodyArt.java`: a change here belongs there too).
    ///
    /// It takes the server's muscle groups ("Chest", "Quads") and its areas ("UPPER BODY") in any mix. `close` steps
    /// nearer to the trained half, for a picture that is wider than high.
    struct BodyFigure: View {
        let muscles: [String]
        var close = false

        var body: some View {
            let trained = Muscle.trained(muscles)
            let frame = close ? Muscle.nearer(trained) : 0...710
            ZStack {
                // The halves overlap in the middle. Each on its own, or the overlap would be a hole.
                BodyShape(lists: (Drawing.body, Drawing.body), sides: [1], frame: frame).fill(Color(hex: 0x36363A))
                BodyShape(lists: (Drawing.body, Drawing.body), sides: [-1], frame: frame).fill(Color(hex: 0x36363A))
                BodyShape(lists: Drawing.lists { !trained.contains($0) }, frame: frame).fill(Color(hex: 0x4C4C51))
                BodyShape(lists: Drawing.lists(trained.contains), frame: frame).fill(Theme.accent)
            }
            .mask {
                // Where the picture's edge cuts the body it fades instead.
                LinearGradient(stops: [.init(color: .black.opacity(frame.lowerBound > 0 ? 0 : 1), location: 0), .init(color: .black, location: 0.16),
                                       .init(color: .black, location: 0.82), .init(color: .black.opacity(frame.upperBound < 700 ? 0 : 1), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .accessibilityHidden(true)
        }
    }
}

private enum Muscle: String, CaseIterable {
    case back, forearms, shoulders, triceps, chest, biceps, abs, obliques, quads, glutes, hamstrings, calves

    static func trained(_ names: [String]) -> Set<Muscle> {
        names.reduce(into: []) { all, name in
            switch name.lowercased() {
            case let area where area.hasPrefix("upper"): all.formUnion([.back, .shoulders, .triceps, .chest, .biceps])
            case let area where area.hasPrefix("lower"): all.formUnion([.quads, .glutes, .hamstrings, .calves])
            case "core": all.formUnion([.abs, .obliques])
            case let area where area.hasPrefix("full"): all.formUnion(allCases)
            case let one: if let muscle = Muscle(rawValue: one) { all.insert(muscle) }
            }
        }
    }

    /// Head to hips, hips to feet, or all of it.
    static func nearer(_ trained: Set<Muscle>) -> ClosedRange<CGFloat> {
        let legs = trained.intersection([.quads, .glutes, .hamstrings, .calves])
        if legs.isEmpty { return -8...404 }
        return legs.count == trained.count ? 236...734 : -36...734
    }
}

/// Soft shapes through the middle of every edge of a list of corner points, and their mirror images.
private struct BodyShape: Shape {
    /// The front's lists and the back's.
    let lists: (front: [[CGFloat]], back: [[CGFloat]])
    var sides: [CGFloat] = [1, -1]
    /// The part of the body that fills the height; it is 710 high and 220 wide.
    let frame: ClosedRange<CGFloat>

    func path(in rect: CGRect) -> Path {
        let scale = min(rect.height / (frame.upperBound - frame.lowerBound), rect.width / 520)
        let gap = min(150 * scale, rect.width / 4)
        var path = Path()
        for (points, middle) in [(lists.front, -1.0), (lists.back, 1)] {
            for side in sides {
                let place = CGAffineTransform(translationX: rect.midX + middle * gap, y: rect.midY - (frame.lowerBound + frame.upperBound) / 2 * scale)
                    .scaledBy(x: scale * side, y: scale)
                for list in points { path.addPath(Self.blob(list), transform: place) }
            }
        }
        return path
    }

    private static func blob(_ p: [CGFloat]) -> Path {
        var path = Path()
        let n = p.count
        path.move(to: CGPoint(x: (p[n - 2] + p[0]) / 2, y: (p[n - 1] + p[1]) / 2))
        for i in stride(from: 0, to: n, by: 2) {
            path.addQuadCurve(to: CGPoint(x: (p[i] + p[(i + 2) % n]) / 2, y: (p[i + 1] + p[(i + 3) % n]) / 2), control: CGPoint(x: p[i], y: p[i + 1]))
        }
        path.closeSubpath()
        return path
    }
}

/// The right half as corner points, x from the middle, 700 high.
private enum Drawing {
    static let body: [[CGFloat]] = [
        [-14, -1, 15, -1, 30, 4, 33, 28, 32, 42, 27, 62, 14, 80, -14, 80],
        [-14, 50, 20, 50, 19, 82, 24, 96, 40, 106, 20, 130, -14, 130],
        [-14, 98, 22, 98, 52, 107, 78, 116, 98, 132, 104, 158, 108, 196, 106, 230, 110, 250, 110, 292, 104, 330, 108, 350, 110, 380, 100, 404,
         92, 396, 90, 360, 88, 330, 82, 292, 80, 250, 76, 228, 72, 262, 68, 292, 72, 330, 78, 372, 78, 430, 68, 490, 66, 520, 70, 556, 62, 610,
         56, 640, 58, 668, 64, 690, 40, 702, 28, 696, 30, 664, 28, 620, 24, 570, 26, 520, 20, 470, 10, 410, 3, 372, -14, 366],
    ]

    static func lists(_ wanted: (Muscle) -> Bool) -> (front: [[CGFloat]], back: [[CGFloat]]) {
        (front.filter { wanted($0.0) }.flatMap(\.1), rear.filter { wanted($0.0) }.flatMap(\.1))
    }

    private static let front: [(Muscle, [[CGFloat]])] = [
        (.back, [[16, 86, 24, 102, 52, 112, 44, 122, 12, 120]]),
        (.forearms, [[84, 246, 96, 250, 108, 244, 110, 276, 106, 306, 100, 334, 90, 334, 84, 300, 82, 270]]),
        (.shoulders, [[50, 112, 78, 115, 99, 132, 104, 158, 100, 184, 86, 168, 80, 146, 66, 128, 46, 122]]),
        (.chest, [[3, 128, 18, 124, 52, 126, 72, 140, 77, 160, 70, 182, 48, 192, 20, 190, 3, 186]]),
        (.biceps, [[82, 176, 100, 184, 108, 208, 106, 238, 94, 250, 82, 238, 77, 212, 76, 188]]),
        (.abs, [[4, 196, 22, 194, 40, 200, 42, 216, 26, 222, 4, 222], [4, 228, 26, 228, 42, 224, 43, 242, 28, 248, 4, 248],
                [4, 254, 28, 254, 43, 250, 43, 268, 28, 274, 4, 274], [4, 280, 28, 280, 42, 276, 42, 300, 32, 338, 16, 360, 4, 362]]),
        (.obliques, [[72, 196, 74, 212, 70, 246, 66, 282, 60, 316, 50, 302, 48, 262, 50, 226, 58, 204]]),
        (.quads, [[64, 332, 74, 366, 77, 410, 74, 454, 64, 494, 48, 506, 34, 488, 24, 440, 20, 404, 30, 384, 48, 356]]),
        (.calves, [[62, 540, 68, 560, 66, 596, 58, 632, 50, 628, 48, 590, 52, 556], [30, 540, 38, 560, 42, 600, 38, 632, 32, 620, 26, 582, 26, 556]]),
    ]
    private static let rear: [(Muscle, [[CGFloat]])] = [
        (.back, [[3, 90, 16, 92, 26, 104, 56, 114, 62, 128, 54, 146, 46, 168, 66, 178, 74, 196, 70, 232, 62, 262, 48, 280, 30, 262, 14, 250, 3, 248]]),
        (.forearms, [[84, 248, 96, 252, 108, 244, 110, 276, 106, 306, 100, 334, 90, 334, 84, 300, 82, 270]]),
        (.shoulders, [[62, 116, 80, 118, 98, 134, 102, 158, 96, 178, 82, 172, 62, 170, 54, 166, 60, 146, 68, 128]]),
        (.triceps, [[80, 180, 98, 184, 106, 206, 104, 232, 92, 246, 82, 232, 78, 206]]),
        (.glutes, [[4, 318, 20, 302, 44, 292, 62, 302, 74, 330, 76, 358, 66, 378, 42, 384, 18, 380, 4, 366]]),
        (.hamstrings, [[76, 376, 78, 410, 74, 452, 64, 494, 52, 512, 40, 492, 28, 452, 22, 410, 20, 388, 42, 392, 66, 386]]),
        (.calves, [[54, 536, 66, 546, 70, 570, 66, 604, 56, 624, 48, 600, 46, 560], [42, 540, 44, 566, 44, 604, 38, 622, 30, 596, 26, 562, 32, 544]]),
    ]
}
