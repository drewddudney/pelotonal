import SwiftUI
import WidgetKit
import AppIntents
import RideCore

/// Control Center (and the Lock Screen's control slots and the Action button) for earned app time, iOS 18 and later:
/// a switch that opens the locked apps for the first "Use Now" length and locks them again, and the same two actions
/// as buttons, in the color of the person whose bank it is. Their App Intents run in the app.

@available(iOS 18.0, *)
struct AppTimeControlProvider: ControlValueProvider {
    var previewValue: AppTimeStatus { .sample }

    func currentValue() async throws -> AppTimeStatus {
        let source = AppTimeSnapshot.current()
        return .make(source.state, hasLock: source.hasLock, at: Date())
    }
}

@available(iOS 18.0, *)
struct AppTimeToggleControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: AppTime.toggleKind, provider: AppTimeControlProvider()) { status in
            ControlWidgetToggle("App Time", isOn: status.isOpen, action: SetAppTimeOpenIntent()) { isOn in
                Label(isOn ? "Apps open" : bank(status), systemImage: isOn ? "lock.open.fill" : "lock.fill")
            }
            .tint(WidgetBrand.rgb(status.color))
        }
        .displayName("App Time")
        .description("Open your locked apps for your first Use Now length, or lock them again.")
    }

    private func bank(_ status: AppTimeStatus) -> String {
        switch status.phase {
        case .locked: return status.hasBank ? "\(AppTimeText.short(status.balance)) banked" : "Nothing banked"
        case .off: return "Lock off"
        case .notSetUp: return "Not set up"
        case .unavailable: return "Not in this build"
        case .open: return "Apps open"
        }
    }
}

@available(iOS 18.0, *)
struct UseAppTimeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: AppTime.useKind, provider: AppTimeControlProvider()) { status in
            ControlWidgetButton(action: UseAppTimeIntent(minutes: nil, origin: "Control Center", adding: status.isOpen)) {
                Label(status.use(0).map { (status.isOpen ? "Add " : "Use ") + AppTimeText.short($0) } ?? "Use App Time",
                      systemImage: "lock.open.fill")
            }
            .tint(WidgetBrand.rgb(status.color))
        }
        .displayName("Use App Time")
        .description("Open your locked apps for your first Use Now length.")
    }
}

@available(iOS 18.0, *)
struct LockAppTimeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: AppTime.lockKind, provider: AppTimeControlProvider()) { status in
            ControlWidgetButton(action: LockAppTimeIntent(origin: "Control Center")) {
                Label("Lock Apps", systemImage: "lock.fill")
            }
            .tint(WidgetBrand.rgb(status.color))
        }
        .displayName("Lock Apps")
        .description("Lock your apps again; unused minutes go back in the bank.")
    }
}
