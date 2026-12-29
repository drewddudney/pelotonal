import UIKit

/// Local feedback for an accepted gesture.
@MainActor
final class ArcadeHaptics {
    enum Local { case swipe, press }
    private let shift = UIImpactFeedbackGenerator(style: .light)
    private let button = UIImpactFeedbackGenerator(style: .medium)
    func prepare() {
        shift.prepare()
        button.prepare()
    }
    func play(_ event: Local) {
        let feedback = event == .swipe ? shift : button
        feedback.impactOccurred()
        feedback.prepare()
    }
}
