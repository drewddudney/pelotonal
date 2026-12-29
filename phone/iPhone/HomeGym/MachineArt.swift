import SwiftUI
import RideCore

extension Path {
    /// A drawing the server sent, on its own box.
    init(_ data: PathData) {
        self.init()
        for step in data.steps {
            switch step {
            case .move(let to): move(to: to)
            case .line(let to): addLine(to: to)
            case .curve(let one, let two, let to): addCurve(to: to, control1: one, control2: two)
            case .quad(let bend, let to): addQuadCurve(to: to, control: bend)
            case .close: closeSubpath()
            }
        }
    }
}

extension Gym {
    /// A machine's own drawing on its soft light, as on the gym's page. The server brings both along (`MyGym.Kind`), so a new
    /// kind of machine needs no new app; one without a drawing shows its mark.
    struct MachineArt: View {
        let kind: MyGym.Kind?
        var corner: CGFloat = 24

        var body: some View {
            let glow = PersonColor.rgb(kind?.glow).map { Color(uiColor: UIColor(rgb: $0)) } ?? Color(hex: 0x8E8E96)
            let lines = (kind?.art ?? []).compactMap { line in PathData(line.d).map { (line: line, path: Path($0)) } }
            Light(color: glow, strength: 0.3)
                .overlay {
                    if lines.isEmpty || lines.count < (kind?.art.count ?? 0) {
                        GeometryReader { space in
                            Mark(GymMark(machine: kind?.mark), size: space.size.height * 0.42, grows: false).foregroundStyle(.white)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    } else {
                        Canvas { canvas, size in
                            // 200 by 150, over seven tenths of the width.
                            let scale = size.width * 0.7 / 200
                            canvas.translateBy(x: (size.width - 200 * scale) / 2, y: (size.height - 150 * scale) / 2)
                            canvas.scaleBy(x: scale, y: scale)
                            for (line, path) in lines {
                                if let fill = PersonColor.rgb(line.fill) { canvas.fill(path, with: .color(Color(uiColor: UIColor(rgb: fill)))) }
                                if line.width > 0 {
                                    canvas.stroke(path, with: .color(line.quiet ? Color(hex: 0x8E8E96) : .white),
                                                  style: StrokeStyle(lineWidth: line.width, lineCap: .round, lineJoin: .round))
                                }
                            }
                        }
                    }
                }
                .aspectRatio(1.36, contentMode: .fit)
                .clipShape(.rect(cornerRadius: corner, style: .continuous))
                .accessibilityHidden(true)
        }
    }
}
