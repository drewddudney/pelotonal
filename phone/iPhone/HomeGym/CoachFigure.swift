import RideCore
import SwiftUI

// Portraits rendered from Forge CoachKit / CoachMesh with Omni’s settled face pose.
enum CoachMood: Hashable, Sendable {
    case idle, scanning, ideaReady, sleeping

    var spoken: String {
        switch self {
        case .idle: "Quiet"
        case .scanning: "Working"
        case .ideaReady: "Has something for you"
        case .sleeping: "Asleep"
        }
    }
}

struct CoachView: View {
    var mood: CoachMood
    var size: CGFloat = 44
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var portrait: String {
        switch mood {
        case .idle: "Coach"
        case .scanning: "Coach-thinking"
        case .ideaReady: "Coach-happy"
        case .sleeping: "Coach-sleepy"
        }
    }

    var body: some View {
        Image(portrait).renderingMode(.original).resizable().interpolation(.high).scaledToFit()
            .frame(width: size, height: size)
            .contentTransition(.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: mood)
            .accessibilityLabel("\(Coach.name)")
            .accessibilityValue(mood.spoken)
    }
}
