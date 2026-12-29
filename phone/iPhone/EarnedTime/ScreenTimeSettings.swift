import SwiftUI
import RideCore

/// Controls for the lock, app selection and earning rules.
struct ScreenTimeSettingsView: View {
    @ObservedObject var earned: EarnedTimeStore
    @EnvironmentObject private var phone: PhoneStore

    var body: some View {
        Form {
            if let state = earned.state {
                Section {
                    if earned.access != .allowed {
                        Button { Task { await earned.requestAccess() } } label: {
                            Gym.Row(.sign(.time), "Allow Screen Time", detail: accessNote, words: "Allow", inList: true)
                        }
                        .buttonStyle(.plain)
                    }
                    if !earned.notificationsAllowed {
                        Button { Task { await earned.allowNotifications() } } label: {
                            Gym.Row(.sign(.bell), "Allow Notifications", detail: "The lock screen’s Use Now sends one to ask how long", words: "Allow", inList: true)
                        }
                        .buttonStyle(.plain)
                    }
                    Toggle(isOn: Binding(get: { state.enabled }, set: { earned.setEnabled($0) })) {
                        Gym.Row(.sign(.lock), "Lock My Apps", detail: lockNote(state), inList: true)
                    }
                    .disabled(!state.enabled && (earned.access != .allowed || earned.locked.isEmpty))
                    LockedAppsRows(earned: earned)
                } header: {
                    Text("Lock")
                } footer: {
                    Text(guardNote)
                }
                Section {
                    NavigationLink(value: ScreenTimeView.Route.rates) {
                        Gym.Row(.sign(.controls), "Rates and Limits", detail: ratesSummary(state.ledger.settings), inList: true)
                    }
                    NavigationLink(value: ScreenTimeView.Route.lengths) {
                        Gym.Row(.sign(.time), "Use Now Lengths", words: UseLengthsView.summary(state.ledger.settings.presetMinutes), inList: true)
                    }
                    if partner.isAssigned {
                        NavigationLink(value: ScreenTimeView.Route.partner) {
                            Gym.Row(.sign(.key), "Partner Code", words: earned.isPaired ? "Paired" : "Not paired", inList: true)
                        }
                    }
                    if phone.rider != state.ledger.owner, !earned.isPaired {
                        Button("Earn from \(phone.rider.name)’s Workouts Instead") { earned.change(owner: phone.rider) }
                    }
                } header: {
                    Text("Earning")
                } footer: {
                    VStack(alignment: .leading, spacing: 6) {
                        if !phone.members.contains(state.ledger.owner) {
                            Text("This iPhone’s bank belongs to a profile outside this gym. Its existing lock and balance are preserved.")
                        } else if phone.rider != state.ledger.owner {
                            Text("This iPhone’s bank earns from \(state.ledger.owner.name)’s workouts, even while you view another profile.")
                        }
                        Text("Apple keeps your app choices private. You can revoke Screen Time access in Settings.")
                    }
                }
            }
        }
        .gymForm()
        .navigationTitle("Screen Time Settings")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var partner: Rider { earned.pairingOwner(in: phone).partner }

    private var accessNote: String {
        switch earned.access {
        case .denied: return "Switched off. Turn it on in Settings → Screen Time, or the lock can’t hold."
        case .failed(let words): return "Couldn’t get it: \(words)"
        default: return "Lets Pelotonal put a lock screen over the apps you pick"
        }
    }

    private func lockNote(_ state: LockState) -> String {
        if state.enabled { return earned.access == .allowed ? "On" : "On, but Screen Time access is off: nothing is locked" }
        if earned.access != .allowed { return "Allow Screen Time access first" }
        if earned.locked.isEmpty { return "Pick the apps to lock first" }
        return "Off"
    }

    private var guardNote: String {
        if earned.isPaired {
            return "Making the lock stricter is free. Whatever loosens it needs \(partner.name)’s code: taking an app off, raising a rate or a limit, turning the lock off."
        }
        guard partner.isAssigned else { return "These lock settings are managed on this iPhone." }
        return "Nothing guards these settings until this iPhone is paired with \(partner.name)’s. Then whatever loosens the lock needs \(partner.name)’s code."
    }

    private func ratesSummary(_ settings: EarnSettings) -> String {
        EarnSource.inOrder.map { "\($0.name) \(Rates.text(settings.rate($0)))" }.joined(separator: " · ")
    }
}

/// What a stepper is set to: "5 min", the number heavy and the unit small, or a grey "None".
private struct SettingFigure: View {
    let text: String
    @ScaledMetric(relativeTo: .title3) private var size: CGFloat = 20
    @ScaledMetric(relativeTo: .title3) private var unit: CGFloat = 13
    var body: some View {
        Group {
            if text.first?.isNumber == true {
                TimeFigure(text: text, size: size, unit: unit)
            } else {
                Text(text).foregroundStyle(Theme.secondary)
            }
        }
        .lineLimit(1)
        .animation(Motion.fade, value: text)
    }
}

/// A line that is set in steps: what it is, what it is set to, then − and +. At the accessibility text sizes the last two
/// stand under the words, which broke in the middle beside them.
private struct StepRow<Steps: View>: View {
    var mark: GymMark?
    var color = Theme.text
    let title: String
    var detail: String?
    /// "5 min", "None".
    let value: String
    /// The stepper. Its own label is only spoken, together with what it is set to.
    @ViewBuilder var steps: Steps
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let under = type.isAccessibilitySize
        let layout = under ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 8))
        layout {
            HStack(spacing: 14) {
                if let mark { Gym.Mark(mark, size: 26).foregroundStyle(color) }
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                    if let detail { Text(detail).font(.footnote).foregroundStyle(Theme.secondary) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
            HStack(spacing: 8) {
                SettingFigure(text: value).accessibilityHidden(true)
                if under { Spacer(minLength: 4) }
                // Beside one line of words it would make the row higher than its neighbors.
                steps.labelsHidden().padding(.vertical, under ? 0 : -5)
            }
        }
    }
}

enum Rates {
    /// "5", "1.5": a rate without a trailing ".0".
    static func text(_ value: Double) -> String {
        value == value.rounded() ? String(Int(value)) : String(format: "%.1f", value)
    }
}

// MARK: - Rates and limits

/// Evaluate rate and limit changes against the saved lock policy before applying them.
struct EarnedRatesView: View {
    @ObservedObject var earned: EarnedTimeStore
    @State private var draft = EarnSettings()
    @State private var loaded = false

    var body: some View {
        Form {
            Section {
                rate(.tension, value: $draft.perTensionMinute, range: 0...20, step: 1)
                rate(.bike, value: $draft.perBikeMile, range: 0...10, step: 0.5)
                rate(.workout, value: $draft.perWorkoutMinute, range: 0...10, step: 0.5)
                rate(.steps, value: $draft.perThousandSteps, range: 0...30, step: 1)
            } header: {
                Text("What Earns")
            } footer: {
                Text("App minutes for each. A new rate pays only for what comes after it.")
            }
            Section {
                Toggle("Count Only Time in the Apps", isOn: $draft.countsUse)
            } header: {
                Text("How an Unlock Counts")
            } footer: {
                Text(draft.countsUse
                     ? "An unlock ends when its minutes are used, or after three times its length by the clock (half an hour at least). What you didn’t use goes back in the bank. Apple does the counting, and it can’t leave out an always-open app that belongs to a locked category."
                     : "An unlock runs by the clock from the moment you open it. Lock Now gives back what’s left.")
            }
            Section("Limits") {
                Toggle("Keep Unused Time Overnight", isOn: $draft.carryOver)
                stepper("Bank Limit", value: draft.capSeconds.map(EarnedTime.minutesText) ?? "None",
                        down: { draft.capMinutes = draft.capStepped(up: false) }, up: { draft.capMinutes = draft.capStepped(up: true) })
                stepper("Emergency Pass", value: draft.emergencyMinutes == 0 ? "Off" : "\(draft.emergencyMinutes) min",
                        down: { draft.emergencyMinutes = max(0, draft.emergencyMinutes - 1) },
                        up: { draft.emergencyMinutes = min(EarnSettings.emergencyRange.upperBound, draft.emergencyMinutes + 1) })
            }
            Section {
                if draft != standard {
                    Button("Restore Defaults") { draft = standard }
                }
            } footer: {
                Text(note)
            }
        }
        .gymForm()
        .navigationTitle("Rates and Limits")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let saved = earned.ledger?.settings, saved != draft {
                ToolbarItem(placement: .cancellationAction) { Button("Undo") { draft = saved }.tint(Theme.text) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(loosens(saved) ? "Save…" : "Save") { earned.change(settings: draft) }
                        .fontWeight(.semibold)
                }
            }
        }
        .navigationBarBackButtonHidden(earned.ledger?.settings != nil && earned.ledger?.settings != draft)
        .onAppear { if !loaded, let saved = earned.ledger?.settings { draft = saved; loaded = true } }
        .onChange(of: earned.ledger?.settings) { _, saved in if let saved { draft = saved } }
    }

    private func rate(_ source: EarnSource, value: Binding<Double>, range: ClosedRange<Double>, step: Double) -> some View {
        let minutes = Rates.text(value.wrappedValue)
        return StepRow(mark: source.mark, color: EarnColor.of(source.onDial, for: earned.owner ?? .unassigned),
                       title: source.rateName, detail: source.unit, value: "\(minutes) min") {
            Stepper("\(source.rateName), \(source.unit)", value: value, in: range, step: step).accessibilityValue("\(minutes) minutes")
        }
    }

    private func stepper(_ title: String, value: String, down: @escaping () -> Void, up: @escaping () -> Void) -> some View {
        StepRow(title: title, value: value) {
            Stepper(title, onIncrement: up, onDecrement: down).accessibilityValue(value)
        }
    }

    private var partner: String { (earned.owner ?? .unassigned).partner.name }
    /// The deal as it comes, keeping the "Use Now" lengths: they have their own page.
    private var standard: EarnSettings {
        var settings = EarnSettings()
        settings.presetMinutes = draft.presetMinutes
        return settings
    }
    private func policy(_ settings: EarnSettings) -> LockPolicy { LockPolicy(enabled: true, owner: earned.owner ?? .unassigned, settings: settings) }
    private func loosens(_ saved: EarnSettings) -> Bool {
        !LockPolicy.weakenings(from: policy(saved), to: policy(draft)).isEmpty && earned.isOn && earned.isPaired
    }
    private var note: String {
        if !earned.isOn { return "The lock is off, so these can be changed freely." }
        if !earned.isPaired { return "Not paired with \(partner)’s iPhone yet, so nothing guards these." }
        return "Lowering any of these is free. Raising one, taking the limit away, keeping time overnight or counting only time in the apps needs \(partner)’s code."
    }
}

// MARK: - Use Now lengths

/// These presets are shortcuts to durations the bank already allows.
/// Editing them has no effect on earning rates or partner approval.
struct UseLengthsView: View {
    @ObservedObject var earned: EarnedTimeStore
    private static let places = ["First", "Second", "Third"]

    /// "15 · 30 min", "30 min · 1 h 30 min"
    static func summary(_ lengths: [Int]) -> String {
        lengths.contains { $0 >= 60 } ? lengths.map { EarnedTime.minutesText($0 * 60) }.joined(separator: " · ")
                                      : lengths.map(String.init).joined(separator: " · ") + " min"
    }

    var body: some View {
        let settings = earned.ledger?.settings ?? EarnSettings()
        let lengths = settings.presetMinutes
        Form {
            Section {
                ForEach(Array(lengths.enumerated()), id: \.offset) { index, minutes in
                    let place = Self.places[min(index, Self.places.count - 1)], length = EarnedTime.minutesText(minutes * 60)
                    StepRow(title: place, value: length) {
                        Stepper(place, onIncrement: { earned.change(lengths: settings.presetsStepping(index, up: true)) },
                                onDecrement: { earned.change(lengths: settings.presetsStepping(index, up: false)) })
                            .accessibilityValue(length)
                    }
                }
                if lengths.count < EarnSettings.mostPresets, settings.presetsAdding() != lengths {
                    Button { earned.change(lengths: settings.presetsAdding()) } label: { Text("Add a Length").foregroundStyle(Theme.accent) }
                }
                if lengths.count > 1 {
                    Button(role: .destructive) { earned.change(lengths: settings.presetsDroppingLast()) } label: { Text("Remove the Last").foregroundStyle(Theme.red) }
                }
            } header: {
                Text("Lengths")
            } footer: {
                Text("Offered wherever you use time: here, on the bar and the widgets, on the lock screen and in the “How long?” notification. Up to three, each up to \(EarnedTime.minutesText(EarnSettings.presetRange.upperBound * 60)).")
            }
            Section {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Lock Screen Menu")
                    Text(Self.menu(lengths)).font(.footnote).foregroundStyle(Theme.secondary)
                }
            } footer: {
                Text(lengths.count < EarnSettings.mostPresets
                     ? "Other Amount… sends the notification, and tapping that opens the picker. Changing these needs no code: they don’t change what you earn."
                     : "Apple’s menu has three lines, so with three lengths other amounts are picked in Pelotonal. Changing these needs no code: they don’t change what you earn.")
            }
            if lengths != EarnSettings.defaultPresets {
                Section {
                    Button("Restore 15 and 30") { earned.change(lengths: EarnSettings.defaultPresets) }
                }
            }
        }
        .gymForm()
        .navigationTitle("Use Now Lengths")
        .navigationBarTitleDisplayMode(.inline)
        .animation(Motion.fade, value: lengths)
    }

    /// The lock screen's menu for these lengths with plenty banked: "15 minutes · 30 minutes · Other Amount…".
    private static func menu(_ lengths: [Int]) -> String {
        let plenty = 24 * 3600
        return UnlockChoices.menu(balance: plenty, presets: lengths, canAsk: true).map { UnlockChoices.menuLabel($0, balance: plenty) }.joined(separator: " · ")
    }
}
