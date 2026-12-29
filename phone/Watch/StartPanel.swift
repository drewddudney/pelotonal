import SwiftUI
import RideCore

/// Two workout choices with connection status visible at a glance.
struct StartPanel: View {
    var owner: Rider
    var automatic: Bool
    var tonal: Status
    var bike: Status
    var settings: () -> Void
    var startTonal: () -> Void
    var startBike: () -> Void
    var bikeSettings: () -> Void

    struct Status: Equatable {
        /// No detail means the equipment is connected and idle.
        var line: String?
        var connected: Bool
    }

    var body: some View {
        VStack(spacing: 6) {
            Button(action: settings) {
                HStack(spacing: 6) {
                    Image(systemName: "person.crop.circle.fill").foregroundStyle(Theme.rider(owner))
                    Text(owner.name).lineLimit(1).minimumScaleFactor(0.75)
                    Image(systemName: "chevron.down").font(.caption2).foregroundStyle(Theme.secondary)
                }
                .font(.barlow(16, .semibold, relativeTo: .body))
                .frame(maxWidth: .infinity, minHeight: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(owner.name), Watch settings")
            tile("Tonal", symbol: "figure.strengthtraining.traditional", color: Theme.accent,
                 status: tonal, mapped: owner.tonalSlot != nil, start: startTonal)
            tile("Bike", symbol: "figure.indoor.cycle", color: Color(hex: 0x6EDCC1),
                 status: bike, mapped: owner.bikeSlot != nil, start: startBike)
                .accessibilityAction(named: "Bike settings", bikeSettings)
        }
    }

    private func tile(_ title: String, symbol: String, color: Color, status: Status, mapped: Bool,
                      start: @escaping () -> Void) -> some View {
        let line = mapped && automatic ? (status.line ?? "Auto-start on") : "Tap to record"
        return Button(action: start) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(color)
                    .frame(width: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.barlow(22, .bold, relativeTo: .title3))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    HStack(spacing: 5) {
                        if status.connected && mapped { Theme.Dot(color: Theme.connected, size: 6) }
                        Text(line)
                            .font(.barlow(13, .semibold, relativeTo: .caption))
                            .foregroundStyle(Theme.secondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "play.fill").font(.footnote).foregroundStyle(color)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(color.opacity(0.13), in: RoundedRectangle(cornerRadius: 23, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 23, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Start \(title). \(line)")
    }
}

extension StartPanel.Status {
    /// The Tonal's line: what this watch knows over its own Bluetooth link.
    static func tonal(_ link: TonalLink, rider: Rider) -> StartPanel.Status {
        guard link.connected else {
            switch link.status {
            case .bluetoothOff: return .init(line: "Bluetooth is off", connected: false)
            case .unauthorized: return .init(line: "Allow Bluetooth in Settings", connected: false)
            default: return .init(line: "Not connected", connected: false)
            }
        }
        if let state = link.state, state.phase == .lifting {
            return .init(line: state.lifting(for: rider) ? "Your lift is open" : "In use", connected: true)
        }
        return .init(connected: true)
    }

    static func bike(_ sensor: BikeSensor, rider: Rider) -> StartPanel.Status {
        guard sensor.connected else {
            if sensor.reconnecting { return .init(line: "Reconnecting…", connected: false) }
            if sensor.rememberedName != nil { return .init(line: "Looking for bike", connected: false) }
            return .init(line: "Not connected", connected: false)
        }
        guard sensor.followsBike, let ride = sensor.rideState else {
            return .init(line: "Connected", connected: true)
        }
        if ride.rider != rider { return .init(line: ride.inProgress ? "In use" : nil, connected: true) }
        switch ride.phase {
        case .armed: return .init(line: "Pedal to start", connected: true)
        case .recording: return .init(line: "Ride in progress", connected: true)
        case .paused: return .init(line: "Ride paused", connected: true)
        case .none, .saved, .discarded: return .init(connected: true)
        }
    }
}

struct WatchSettingsPage: View {
    var members: [Rider]
    /// Nil without an iPhone's gym, where nobody can switch it off.
    var automatic: Bool?
    var owner: Rider
    var ownerChangeable: Bool
    var chooseOwner: (Rider) -> Void
    @Binding var countdownTaps: Bool
    /// One line on the bike: connected, remembered, or none.
    var bikeLine: String
    var openBike: () -> Void
    var version: String

    var body: some View {
        ScrollView { content }
            .background(Theme.watchBackground.ignoresSafeArea())
    }

    /// The page without its scroll view (ImageRenderer draws nothing inside one, for off-watch renders).
    var content: some View {
            VStack(alignment: .leading, spacing: 0) {
                WatchSection(title: "Watch profile") {
                    OwnerPicker(members: members, owner: owner, enabled: ownerChangeable, choose: chooseOwner)
                    Text(automatic.map { $0 ? "Auto-start is on. Manage it on your iPhone." : "Auto-start is off. You can turn it on from your iPhone." }
                         ?? "Starts with your workout on the machine while this app is open.")
                        .font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                WatchSection(title: "Tonal") {
                    Toggle(isOn: $countdownTaps) {
                        Text("Countdown taps").font(.barlow(17, relativeTo: .body)).foregroundStyle(Theme.text)
                    }
                    .tint(Theme.connected)
                    Text("A tap on each of a set's last 3 reps or seconds.")
                        .font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                WatchSection(title: "Bike") {
                    Text(bikeLine).font(.barlow(13, relativeTo: .footnote)).foregroundStyle(Theme.tertiary)
                        .lineLimit(2)
                    WatchButton(title: "Bike settings", action: openBike)
                }
                Text(version).font(.barlow(12, relativeTo: .caption2)).foregroundStyle(Theme.tertiary)
                    .padding(.top, 16).padding(.bottom, 8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

struct OwnerPicker: View {
    var members: [Rider]
    var owner: Rider
    var enabled: Bool
    var choose: (Rider) -> Void
    var body: some View {
        VStack(spacing: 5) {
            ForEach(members) { rider in
                let chosen = owner == rider
                Button { choose(rider) } label: {
                    HStack(spacing: 6) {
                        Theme.Dot(color: Theme.rider(rider), size: 8)
                        Text(rider.name).font(.barlow(16, .semibold, relativeTo: .body))
                            .foregroundStyle(Theme.text).lineLimit(2)
                        Spacer(minLength: 0)
                        if chosen { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                    }
                    .padding(.horizontal, 12)
                    .frame(maxWidth: .infinity, minHeight: 42)
                    .background(Theme.control, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
            }
        }
        .disabled(!enabled)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("This watch belongs to")
    }
}

/// A watch section: a hairline, an eyebrow, then its content.
struct WatchSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Theme.Rule().padding(.top, 14).padding(.bottom, 6)
            Theme.Eyebrow(title)
            content
        }
    }
}

/// A full-width dark round button; red type for a destructive one.
struct WatchButton: View {
    let title: String
    var destructive = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.barlow(16, .semibold, relativeTo: .body))
                .foregroundStyle(destructive ? Theme.red : Theme.text)
                .lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(Theme.control, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
