import SwiftUI

/// Only this screen presents game controls. The keyboard stays inside the
/// controller and never interrupts a workout or replaces the Screen Time bar.
struct ArcadeScreen: View {
    @Bindable var arcade: ArcadeController

    var body: some View {
        ZStack {
            switch arcade.screen {
            case .pairing:
                PairingView(arcade: arcade)
            case .controller:
                if arcade.welcome?.role == .copilot {
                    message("Another Phone Is Steering", detail: "Close the controller on that phone to switch devices.")
                } else if !arcade.isConnected || arcade.welcome == nil {
                    ConnectionNote(arcade: arcade)
                        .overlay(alignment: .topTrailing) { close }
                } else if arcade.supported {
                    ConsoleKartView(arcade: arcade, wheel: arcade.wheelModel)
                } else {
                    message("Controller Unavailable", detail: "Open a compatible game on the bike, then reconnect.")
                }
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .sheet(isPresented: $arcade.keyboardOpen) { BikeKeyboardSheet(arcade: arcade) }
    }

    private var close: some View { BarCloseButton(action: arcade.closeController).padding(.horizontal, 12) }

    private func message(_ title: String, detail: String) -> some View {
        PadOverlay {
            PadNoteText(title: title, message: detail)
            Button("Reconnect", action: arcade.openController).buttonStyle(.filledPill).padding(.top, 12)
        }
        .overlay(alignment: .topTrailing) { close }
    }
}
