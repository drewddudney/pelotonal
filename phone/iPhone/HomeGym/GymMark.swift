import SwiftUI
import RideCore

/// The gym's own marks: round lines of one weight, the same on the bike, the Tonal and the gym's page. They stand for
/// places, machines and people. A sign on a button (a plus, a chevron, an arrow) stays an SF Symbol.
///
/// The drawings are in Assets.xcassets/Marks: a box of 33 with a stroke of 3 and round ends, 27 pt in the tab bar.
enum GymMark: String, CaseIterable {
    // The tabs
    case home, lift, ride, time, person
    // Machines (`lift` and `ride` too)
    case walk, run, row, other
    // Rows
    case friends, watch, phone, heart, bell, classes, games, calendar, history, controls, server, key, lock, photo, camera,
         cup, add, about

    /// The mark a machine brings along (`MyGym.Kind.mark`, `MachineWeek.marks`). One this version can't draw is a kettlebell.
    init(machine name: String?) {
        self = [.lift, .ride, .walk, .run, .row].first { $0.rawValue == name } ?? .other
    }

    var image: Image { Image("Marks/" + rawValue) }
}

extension Gym {
    /// A mark in the color of the words around it. It grows with them, unless it stands in a frame that doesn't
    /// (`grows: false`).
    struct Mark: View {
        let mark: GymMark
        private let size: CGFloat
        private let grows: Bool
        @ScaledMetric private var grown: CGFloat

        init(_ mark: GymMark, size: CGFloat = 28, grows: Bool = true) {
            self.mark = mark
            self.size = size
            self.grows = grows
            _grown = ScaledMetric(wrappedValue: size, relativeTo: .body)
        }

        var body: some View {
            let side = grows ? grown : size
            mark.image.resizable().scaledToFit().frame(width: side, height: side).accessibilityHidden(true)
        }
    }

    /// The week's sign for a workout, beside a day or a figure: a lift is a filled dot, a ride an open ring.
    struct WeekSign: View {
        let mark: WeekMark
        @ScaledMetric(relativeTo: .footnote) private var size: CGFloat = 6
        init(mark: WeekMark) { self.mark = mark }
        var body: some View {
            Group {
                switch mark {
                case .dot: Circle().fill(Theme.accent)
                case .ring: Circle().strokeBorder(Theme.accent, lineWidth: size / 4)
                }
            }
            .frame(width: size, height: size)
            .accessibilityHidden(true)
        }
    }
}
