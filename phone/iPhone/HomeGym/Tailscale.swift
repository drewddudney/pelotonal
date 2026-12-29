import UIKit

/// The Tailscale app, which can connect this iPhone to the home server. It opens the app when it answers to its link,
/// else its App Store page (where Open starts it, or Get installs it).
enum Tailscale {
    static let appStore = URL(string: "https://apps.apple.com/app/id1470499037")!

    @MainActor static func open() {
        guard let app = URL(string: "tailscale://") else { UIApplication.shared.open(appStore); return }
        UIApplication.shared.open(app) { opened in
            if !opened { UIApplication.shared.open(appStore) }
        }
    }
}
