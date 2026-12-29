import SwiftUI
import WidgetKit

/// Pelotonal's iPhone widgets: the household race on the home screen and lock screen; earned app time on both, as a
/// Live Activity while the locked apps are open, and in Control Center (iOS 18 and later).
@main
struct RideCompanionWidgets: WidgetBundle {
    var body: some Widget {
        HouseholdRaceWidget()
        AppTimeWidget()
        AppTimeLiveActivity()
        if #available(iOS 18.0, *) {
            AppTimeToggleControl()
            UseAppTimeControl()
            LockAppTimeControl()
        }
    }
}

#Preview("Small", as: .systemSmall) {
    HouseholdRaceWidget()
} timeline: {
    RaceEntry(date: .now, snapshot: .sample())
    RaceEntry(date: .now, snapshot: nil)
}

#Preview("Medium", as: .systemMedium) {
    HouseholdRaceWidget()
} timeline: {
    RaceEntry(date: .now, snapshot: .sample())
    RaceEntry(date: .now, snapshot: nil)
}

#Preview("Large", as: .systemLarge) {
    HouseholdRaceWidget()
} timeline: {
    RaceEntry(date: .now, snapshot: .sample())
    RaceEntry(date: .now, snapshot: nil)
}

#Preview("Lock screen", as: .accessoryRectangular) {
    HouseholdRaceWidget()
} timeline: {
    RaceEntry(date: .now, snapshot: .sample())
}

#Preview("Lock screen circle", as: .accessoryCircular) {
    HouseholdRaceWidget()
} timeline: {
    RaceEntry(date: .now, snapshot: .sample())
}

#Preview("Lock screen inline", as: .accessoryInline) {
    HouseholdRaceWidget()
} timeline: {
    RaceEntry(date: .now, snapshot: .sample())
}

#Preview("App Time small", as: .systemSmall) {
    AppTimeWidget()
} timeline: {
    AppTimeEntry(date: .now, status: .sample)
    AppTimeEntry(date: .now, status: AppTimeStatus(phase: .open, balance: 80 * 60, start: .now, end: .now.addingTimeInterval(15 * 60), paid: true, share: 1, color: 0x50A5FF))
}

#Preview("App Time medium", as: .systemMedium) {
    AppTimeWidget()
} timeline: {
    AppTimeEntry(date: .now, status: .sample)
    AppTimeEntry(date: .now, status: AppTimeStatus(phase: .open, balance: 80 * 60, start: .now, end: .now.addingTimeInterval(45 * 60), useLeft: 12 * 60, paid: true, share: 0.8, color: 0x50A5FF))
}
