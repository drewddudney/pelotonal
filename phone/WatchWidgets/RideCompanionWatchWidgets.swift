import SwiftUI
import WidgetKit

/// Pelotonal's watch complications and Smart Stack widget: Lift (onto the Tonal, LiftWidget.swift), Ride (a one-tap
/// start, RideWidget.swift) and the household race. All appear under Pelotonal in the face editor.
@main
struct RideCompanionWatchWidgets: WidgetBundle {
    var body: some Widget {
        LiftWidget()
        RideWidget()
        HouseholdRaceWidget()
    }
}

#Preview("Rectangular", as: .accessoryRectangular) {
    HouseholdRaceWidget()
} timeline: {
    RaceEntry(date: .now, snapshot: .sample())
    RaceEntry(date: .now, snapshot: nil)
}

#Preview("Circular", as: .accessoryCircular) {
    HouseholdRaceWidget()
} timeline: {
    RaceEntry(date: .now, snapshot: .sample())
}

#Preview("Corner", as: .accessoryCorner) {
    HouseholdRaceWidget()
} timeline: {
    RaceEntry(date: .now, snapshot: .sample())
}
