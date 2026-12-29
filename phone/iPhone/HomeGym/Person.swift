import os
import SwiftUI
import UIKit
import RideCore

/// The people of the gym as they look right now: each one's color and letters, and whose turn it is on this iPhone.
///
/// `Theme.accent` and `Theme.rider(_:)` are single UIKit colors that look here while they are being drawn. What makes a
/// page that is already open draw again is a trait on the window (`PeopleTrait`): its number changes with the person and
/// with every color, and whatever is drawn in one of those colors follows, sheets and the tab bar included. No view is
/// rebuilt, so a new color never closes a page. Nothing may put the color into an `id(…)`.
enum People {
    private struct Table: Equatable, Sendable {
        /// Nobody is chosen yet: white, like the words around it.
        var me = PersonColor.white
        var colors: [String: UInt32] = [:]
        var letters: [String: String] = [:]
        var revision = 0
        /// The trait's number: the color of the person shown, and a count that moves with everybody else's looks.
        var mark: Int { Int(me) | revision << 24 }
    }
    /// Colors are resolved on SwiftUI's own threads too.
    private static let table = OSAllocatedUnfairLock(initialState: Table())

    /// The current household and whose page the app shows. Called for every new directory and every switch.
    static func show(_ directory: HouseholdDirectory?, me rider: Rider) {
        let colors = Dictionary((directory?.riders ?? []).map { ($0.id, PersonColor.legible($0.color)) }, uniquingKeysWith: { first, _ in first })
        let own = rider.isAssigned ? colors[rider.id] ?? PersonColor.legible(rider.color) : PersonColor.white
        change { table in
            table.colors = colors
            table.me = own
            #if PREVIEW
            if let demo = Demos.now {
                table.me = demo
                if rider.isAssigned { table.colors[rider.id] = demo }
            }
            #endif
        }
        #if PREVIEW
        Demos.run { show(directory, me: rider) }
        #endif
    }

    /// The server's own letters by rider ID, so that every device writes the same.
    static func write(_ letters: [String: String]) { change { $0.letters = letters } }

    private static func change(_ edit: @Sendable (inout Table) -> Void) {
        let changed = table.withLock { table in
            let before = table
            edit(&table)
            guard table != before else { return false }
            table.revision = before.revision % 0xFFFF + 1
            return true
        }
        guard changed else { return }
        if Thread.isMainThread { MainActor.assumeIsolated(paint) } else { DispatchQueue.main.async { paint() } }
    }

    // MARK: Asking

    /// The color of the person the app shows, exactly as the server sends it (lighter only when it couldn't be read).
    static var me: UInt32 { table.withLock { $0.me } }
    /// Somebody's color. The directory's own is newer than the one a saved ride or pairing carries.
    static func rgb(of rider: Rider) -> UInt32 { table.withLock { $0.colors[rider.id] } ?? PersonColor.legible(rider.color) }
    static func initials(of rider: Rider) -> String { table.withLock { $0.letters[rider.id] } ?? PersonInitials.of(rider.name) }

    // MARK: Colors for drawing

    /// For UIKit. SwiftUI uses `Theme.accent`.
    static let accent = UIColor { UIColor(rgb: shown(in: $0)) }
    static let onAccent = UIColor { UIColor(rgb: PersonColor.ink(on: shown(in: $0))) }
    static let accentDim = UIColor { UIColor(rgb: PersonColor.dimmed(shown(in: $0))) }

    /// A window that hasn't heard yet asks the table itself.
    private static func shown(in traits: UITraitCollection) -> UInt32 {
        let mark = traits[PeopleTrait.self]
        return mark == 0 ? me : UInt32(mark & 0xFFFFFF)
    }

    /// One color per person for as long as the app runs, so that comparing two of them still says whether they match.
    static func color(of rider: Rider) -> Color {
        let id = rider.id, saved = rider.color
        return made.withLock { made in
            let key = "\(id)#\(saved)"
            if let color = made[key] { return color }
            let color = Color(uiColor: UIColor { _ in UIColor(rgb: table.withLock { $0.colors[id] } ?? PersonColor.legible(saved)) })
            made[key] = color
            return color
        }
    }
    private static let made = OSAllocatedUnfairLock(initialState: [String: Color]())

    // MARK: Painting

    @MainActor private static func paint() {
        for scene in UIApplication.shared.connectedScenes { paint(scene as? UIWindowScene) }
    }
    /// On the scene, not on the pages: sheets and alerts take their traits from there. The new number is compared with
    /// what the scene shows, because UIKit stops the app when an override is read that was never set.
    @MainActor static func paint(_ scene: UIWindowScene?) {
        guard let scene else { return }
        let mark = table.withLock { $0.mark }
        if scene.traitCollection[PeopleTrait.self] != mark { scene.traitOverrides[PeopleTrait.self] = mark }
    }

    #if PREVIEW
    /// `-demoColor DCFF31` shows the person in any color. Several ("DCFF31,FF4D49") take turns every four seconds, to
    /// see that open pages, sheets and the tab bar follow without closing.
    private enum Demos {
        static let colors = (Demo.value("demoColor") ?? "").split(separator: ",").compactMap { PersonColor.rgb(String($0)) }
        nonisolated(unsafe) static var turn = 0
        nonisolated(unsafe) static var timer: Timer?
        nonisolated(unsafe) static var again: () -> Void = {}
        static var now: UInt32? { colors.isEmpty ? nil : colors[turn % colors.count] }
        static func run(_ show: @escaping () -> Void) {
            guard colors.count > 1 else { return }
            again = show
            if timer == nil { timer = .scheduledTimer(withTimeInterval: 4, repeats: true) { _ in turn += 1; again() } }
        }
    }
    #endif
}

// MARK: - The trait

private struct PeopleTrait: UITraitDefinition {
    static let defaultValue = 0
    static let affectsColorAppearance = true
    static let name = "People"
    static let identifier = AppBuild.id + ".people"
}

private struct PeopleKey: UITraitBridgedEnvironmentKey {
    static let defaultValue = 0
    static func read(from traits: UITraitCollection) -> Int { traits[PeopleTrait.self] }
    static func write(to traits: inout UIMutableTraits, value: Int) { traits[PeopleTrait.self] = value }
}

extension EnvironmentValues {
    /// Moves whenever anybody's color or letters do. Read it where something other than a color depends on them
    /// (letters, a drawing in a Canvas).
    var people: Int { self[PeopleKey.self] }
}

/// Tells a window that has just opened who the app is showing. Behind the app's root view.
struct PeopleWindow: UIViewRepresentable {
    final class Post: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            People.paint(window?.windowScene)
        }
    }
    func makeUIView(context: Context) -> Post {
        let post = Post()
        post.isUserInteractionEnabled = false
        post.isAccessibilityElement = false
        return post
    }
    func updateUIView(_ post: Post, context: Context) {}
}

// MARK: - Ink

/// Black or white, whichever is read on the color behind it: `.foregroundStyle(.ink(on: color))`. One rule on every
/// device of the gym (`PersonColor.takesBlack`).
struct InkStyle: ShapeStyle {
    let color: Color
    func resolve(in environment: EnvironmentValues) -> Color {
        let color = color.resolve(in: environment)
        return PersonColor.takesBlack(red: Double(color.red) * 255, green: Double(color.green) * 255, blue: Double(color.blue) * 255) ? .black : .white
    }
}

extension ShapeStyle where Self == InkStyle {
    static func ink(on color: Color) -> InkStyle { InkStyle(color: color) }
}

extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat(rgb >> 16 & 255) / 255, green: CGFloat(rgb >> 8 & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}
