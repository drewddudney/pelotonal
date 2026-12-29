import SwiftUI
import HealthKit
import RideCore
import WatchKit

final class WatchAppDelegate: NSObject, WKApplicationDelegate {
    /// Starts WatchConnectivity even when the system wakes the app in the background to hand it the week on the Tonal
    /// for the Lift complications, reads the week for the large complications (WeekReader) and asks for the hourly
    /// background refresh that keeps it current.
    func applicationDidFinishLaunching() {
        guard !WorkoutManager.shared.isDemo else { return }
        WeekReader.refresh(rider: WorkoutManager.shared.rider)
        WeekReader.schedule()
    }
    func handleActiveWorkoutRecovery() { WorkoutManager.shared.recover() }
    /// HealthKit opened the Watch for an indoor ride or a strength workout.
    func handle(_ workoutConfiguration: HKWorkoutConfiguration) { WorkoutManager.shared.startFromPhone(workoutConfiguration) }
}

@main
struct RideCompanionWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchAppDelegate.self) var appDelegate
    @StateObject private var workout = WorkoutManager.shared
    var body: some Scene {
        WindowGroup { WatchHome(workout: workout, sensor: workout.sensor, tonal: workout.tonal) }
            .backgroundTask(.appRefresh(WeekReader.refreshID)) {
                let rider = await MainActor.run { WorkoutManager.shared.rider }
                await WeekReader.backgroundRefresh(rider: rider)
            }
    }
}

/// Settings are reached through the wearer's name. The idle Watch has no
/// remote-control pages and no connection is needed to start manually.
enum WatchRoute: Hashable { case settings, bike }

struct WatchHome: View {
    @ObservedObject var workout: WorkoutManager
    @ObservedObject var sensor: BikeSensor
    @ObservedObject var tonal: TonalLink
    @Environment(\.scenePhase) private var scenePhase
    @State private var path: [WatchRoute] = []
    /// The Ride complication opened the bike screen: once the bike connects, go back home.
    @State private var quickStart = false
    /// Without an iPhone's gym the wearer takes a place instead.
    @State private var alone = false
    /// Why the last start didn't happen (Health permission…), shown for a few seconds over the buttons.
    @State private var note: String?
    var body: some View {
        Group {
            if workout.active {
                ActiveRideView(workout: workout, sensor: sensor)
            } else if let summary = workout.summary {
                // The workout that just saved, until Done (WorkoutSummaryView, in ActiveRideView.swift).
                WorkoutSummaryView(summary: summary, done: { workout.dismissSummary() })
            } else {
                NavigationStack(path: $path) {
                    Group {
                        if workout.rider.isAssigned { home }
                        else if !workout.members.isEmpty {
                            ScrollView {
                                Text("Who wears this Watch?").font(.headline)
                                OwnerPicker(members: workout.members, owner: .unassigned, enabled: true, choose: workout.chooseRider)
                            }
                        } else if alone {
                            ScrollView {
                                VStack(spacing: 8) {
                                    Text("Which place is yours?").font(.headline)
                                    OwnerPicker(members: HouseholdDirectory.places.riders, owner: .unassigned, enabled: true, choose: workout.take(place:))
                                    Text("Your gym’s page has a first and a second Watch for each machine.")
                                        .font(.barlow(13, relativeTo: .footnote)).foregroundStyle(Theme.secondary)
                                }
                                .multilineTextAlignment(.center)
                            }
                            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Back", systemImage: "chevron.left") { alone = false } } }
                        } else {
                            ScrollView {
                                VStack(spacing: 8) {
                                    Image(systemName: "iphone.and.arrow.right.inward")
                                        .font(.title).foregroundStyle(Theme.accent)
                                    Text("Set up Pelotonal").font(.barlow(20, .bold, relativeTo: .title3))
                                    Text("Choose a profile in Pelotonal on your iPhone to connect this Watch.")
                                        .font(.barlow(15, relativeTo: .body)).foregroundStyle(Theme.secondary)
                                    WatchButton(title: "Use Without iPhone") { alone = true }.padding(.top, 6)
                                }
                                .multilineTextAlignment(.center)
                            }
                        }
                    }
                    .navigationDestination(for: WatchRoute.self) { route in
                        switch route {
                        case .settings: settings.navigationTitle("Settings")
                        case .bike: BikeSettingsView(sensor: sensor)
                        }
                    }
                }
            }
        }
        .onOpenURL(perform: open)
        .task {
            workout.resumeEquipment()
            workout.prepareHealth()
            #if DEBUG
            // `-bikeDemoPage settings` opens Bike settings, for a simulator screenshot.
            if UserDefaults.standard.string(forKey: "bikeDemoPage") == "settings" { path = [.bike] }
            if UserDefaults.standard.string(forKey: "bikeDemoPage") == "owner" { path = [.settings] }
            if BikeDemo.page == "place" { alone = true }
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            tonal.note(.screen, phase == .active ? "on" : phase == .inactive ? "dim" : "off")   // the link diary (wrist down?)
            if phase == .active { workout.resumeEquipment(); workout.dropStaleSummary() }
        }
        .onChange(of: workout.rider) { _, rider in
            if rider.isAssigned { workout.prepareHealth(); alone = false }
            path.removeAll()
        }
        .onChange(of: sensor.connected) { _, connected in
            guard connected, quickStart else { return }
            quickStart = false
            path.removeAll()
        }
        .onChange(of: path) { _, stack in
            // Backed out of the bike screen without connecting: stop the search the complication started.
            guard stack.isEmpty, quickStart else { return }
            quickStart = false
            if sensor.scanning { sensor.stopScan() }
        }
    }

    /// Start Tonal and Start Bike, filling the screen. Each says in one line how this watch's own Tonal or bike link
    /// stands; nothing about anyone else.
    private var home: some View {
        StartPanel(owner: workout.rider, automatic: workout.automatic,
                   tonal: .tonal(tonal, rider: workout.rider),
                   bike: .bike(sensor, rider: workout.rider),
                   settings: { path = [.settings] },
                   startTonal: workout.startTonal,
                   startBike: workout.start,
                   bikeSettings: { path = [.bike] })
            .padding(.horizontal, 2)
            .background(Theme.watchBackground.ignoresSafeArea())
            .overlay(alignment: .bottom) {
                if let note {
                    Text(note).font(.barlow(13, .semibold, relativeTo: .footnote)).foregroundStyle(Theme.text)
                        .multilineTextAlignment(.center).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Theme.sheet, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .transition(.opacity)
                }
            }
            .onChange(of: workout.message) { _, message in
                // A start that didn't happen says why, briefly; otherwise the home stays just the two buttons.
                guard !workout.active, workout.phase == "idle", !message.isEmpty else { return }
                withAnimation { note = message }
                Task { try? await Task.sleep(for: .seconds(4)); withAnimation { if note == message { note = nil } } }
            }
    }

    /// Settings: whose watch this is, the Tonal's countdown taps, the bike, the version.
    private var settings: some View {
        WatchSettingsPage(members: workout.members, automatic: workout.watchProfile?.directory.isPlaces == true ? nil : workout.automatic, owner: workout.rider, ownerChangeable: workout.ownerChangeable,
                          chooseOwner: { workout.chooseRider($0) },
                          countdownTaps: Binding(get: { workout.countdownTaps }, set: { workout.countdownTaps = $0 }),
                          bikeLine: sensor.connected ? "Connected to \(sensor.rememberedName ?? "the bike")"
                                  : sensor.rememberedName.map { "Remembers \($0)" } ?? "No bike set up",
                          openBike: { path = [.bike] },
                          version: "Pelotonal " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")
                              + " · build " + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))
    }

    /// The Ride complication's tap (ridecompanion://ride) lands on the ride: the workout screen if a ride is in
    /// progress, home when the bike is connected (a v2 bike then starts the workout with its ride), otherwise it
    /// reconnects to the remembered bike, or opens the bike screen already looking for one.
    private func open(_ url: URL) {
        guard workout.rider.isAssigned else { return }
        if RideLink.isLift(url) { return openLift() }
        guard RideLink.isQuickStart(url) else { return }
        if workout.active || sensor.connected || workout.rider.bikeSlot == nil {
            quickStart = false
            path.removeAll()
        } else if sensor.rememberedName != nil {
            quickStart = false
            path.removeAll()
            sensor.resume()
        } else {
            quickStart = true
            path = [.bike]
            if !sensor.scanning { sensor.scan(autoPick: true) }
        }
    }

    /// The Lift complication's tap (ridecompanion://lift): the workout screen if one is running, otherwise home with
    /// the watch connecting to the Tonal.
    private func openLift() {
        quickStart = false
        if sensor.scanning, sensor.rememberedName == nil { sensor.stopScan() }
        path.removeAll()
        tonal.resume()
    }
}

/// Finding, connecting and forgetting the bike, and the Grupetto scale. Whose watch this is is on the Settings page
/// (left of Start); connected to a v2 bike, a ride is the bike's rider's.
struct BikeSettingsView: View {
    @ObservedObject var sensor: BikeSensor
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 6) {
                    Theme.Dot(color: sensor.connected ? Theme.connected : Theme.unlit, size: 7)
                    Text(sensor.connected ? "Connected" : sensor.scanning ? "Searching…" : "Not connected")
                        .font(.barlow(13, .semibold, relativeTo: .footnote)).foregroundStyle(Theme.tertiary)
                }
                if sensor.status != "Not connected" {
                    Text(sensor.status).font(.barlow(15, relativeTo: .body)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 4)
                }

                VStack(spacing: 8) {
                    if sensor.connected {
                        if sensor.followsBike {
                            Text("Follows the bike’s rides").font(.barlow(13, relativeTo: .footnote)).foregroundStyle(Theme.tertiary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        WatchButton(title: "Disconnect bike") { sensor.disconnect() }
                    } else {
                        WatchButton(title: sensor.scanning ? "Stop scanning" : "Find bike") {
                            if sensor.scanning { sensor.stopScan() } else { sensor.scan() }
                        }
                        ForEach(sensor.devices) { device in WatchButton(title: device.name) { sensor.connect(device.id) } }
                    }
                    if let name = sensor.rememberedName {
                        WatchButton(title: "Forget \(name)", destructive: true) { sensor.forget() }
                    }
                }
                .padding(.top, 12)

                WatchSection(title: "Resistance scale") {
                    Toggle(isOn: Binding(get: { sensor.grupettoLevels }, set: { sensor.grupettoLevels = $0 })) {
                        Text("Grupetto levels").font(.barlow(17, relativeTo: .body)).foregroundStyle(Theme.text)
                    }
                    .tint(Theme.connected)
                    Text("Keep this on for Grupetto’s Peloton resistance scale. Turn it off for a standard FTMS sensor.")
                        .font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                WatchSection(title: "About") {
                    Text("Enable Connect watch in Pelotonal on the bike. The watch remembers the bike and reconnects whenever the app is open. Grupetto is also supported.")
                        .font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Pelotonal " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "") + " · build " + (Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""))
                        .font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary)
                }
                .padding(.bottom, 8)
            }
            .padding(.horizontal, 4)
        }
        .background(Theme.watchBackground.ignoresSafeArea())
        .navigationTitle("Bike")
    }
}

func watchClock(_ seconds: Double) -> String {
    let seconds = max(0, Int(seconds))
    if seconds >= 3600 { return String(format: "%d:%02d:%02d", seconds / 3600, seconds / 60 % 60, seconds % 60) }
    return String(format: "%02d:%02d", seconds / 60, seconds % 60)
}
