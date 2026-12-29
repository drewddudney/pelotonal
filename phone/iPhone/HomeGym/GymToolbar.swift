import SwiftUI
import RideCore

// What stands at the top of every tab: The coach's star and the plane at the left (`coachStar()`), the page's own buttons and
// the person's picture at the right (`ownPicture()`).

// MARK: - The own picture

/// Who the app shows, and the way to their page. PhoneHome sets it once for all tabs.
struct OwnPage {
    let rider: Rider
    let open: () -> Void
}

private struct OwnPageKey: EnvironmentKey { static let defaultValue: OwnPage? = nil }

extension EnvironmentValues {
    var ownPage: OwnPage? {
        get { self[OwnPageKey.self] }
        set { self[OwnPageKey.self] = newValue }
    }
}

extension View {
    /// The person's picture at the top right; a tap opens Profile. On every tab but Profile. It is the bar's primary action,
    /// so that it stands at the very end: a page's own buttons are `.topBarTrailing` and come left of it.
    func ownPicture() -> some View { modifier(OwnPictureItem()) }
}

private struct OwnPictureItem: ViewModifier {
    @Environment(\.ownPage) private var page

    func body(content: Content) -> some View {
        content.toolbar {
            // A face needs no glass behind it.
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .primaryAction) { picture }.sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .primaryAction) { picture }
            }
        }
    }

    @ViewBuilder private var picture: some View {
        if let page {
            // As high as the bar to touch. Not wider: the bar takes no touch beside what it gives room, and more room would
            // push the page's own buttons to the left.
            Button(action: page.open) { RiderAvatar(rider: page.rider, size: 36, ring: false).frame(height: 44).contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .accessibilityLabel("Profile for \(page.rider.name)")
        }
    }
}

// MARK: - The plane

/// Vacation beside the coach's star: grey, and in the person's color while they are away. Its sheet has every choice.
struct AwayButton: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var coach: CoachStore
    @State private var open = Demo.flag("-demoAwayOpen")

    var body: some View {
        let away = coach.away[gym.profileKey]?.value?.away
        Button { open = true } label: {
            Image(systemName: away == nil ? "airplane" : "airplane.departure")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(away == nil ? Theme.secondary : Theme.accent)
                .frame(width: 28, height: 34)
                .contentTransition(.symbolEffect(.replace))
        }
        .accessibilityLabel("Vacation")
        .accessibilityValue(away.map { "On, back \(AwaySheet.dayWords($0.back))" } ?? "Off")
        .accessibilityHint("A daily gym workout instead of the Daily Lift until the day you’re back")
        .sheet(isPresented: $open) { AwaySheet(gym: gym, coach: coach) }
    }
}
