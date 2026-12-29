import SwiftUI
import RideCore

/// The shared pieces of the phone's pages. This file has the small ones (a heading, a ring, a bar, a notice); the large ones
/// (hero, figures, rows, bars, shelf) are in GymKit.swift, pictures in HeroPicture.swift, the marks in GymMark.swift.
enum Gym {
    /// An activity ring: `fraction` of a circle in `color` over a faint track, round ends. Past 100% a second, darker
    /// lap goes on top, as Fitness's rings do.
    struct Ring: View {
        var fraction: Double
        var color: Color
        var lineWidth: CGFloat = 16
        var body: some View {
            let f = fraction.isFinite ? max(0, fraction) : 0
            ZStack {
                Circle().stroke(color.opacity(0.2), lineWidth: lineWidth)
                Circle().trim(from: 0, to: min(f, 1))
                    .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if f > 1 {
                    Circle().trim(from: 0, to: min(f - 1, 1))
                        .stroke(color.opacity(0.65), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
            }
            .padding(lineWidth / 2)
            .accessibilityHidden(true)
        }
    }

    /// A section's heading. When it leads somewhere the whole line is the button, a small grey chevron follows the title, and
    /// `actionTitle` ("History") is what VoiceOver says about it. `qualifier` is a few grey words at the right end, or give
    /// something else to stand there.
    struct SectionHeader<Trailing: View>: View {
        let title: String
        var action: (() -> Void)?
        var actionTitle = "See all"
        @ViewBuilder var trailing: Trailing
        @Environment(\.dynamicTypeSize) private var type

        var body: some View {
            if let action {
                // 44 to touch: the air above it and the little below, up to the first row. Nothing moves for it.
                Button(action: action) { line.padding(.top, 8).padding(.bottom, 4).contentShape(Rectangle()) }
                    .buttonStyle(.pressable)
                    .padding(.top, -8).padding(.bottom, -4)
                    .accessibilityHint(actionTitle)
            } else {
                line
            }
        }

        private var line: some View {
            let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
            return layout {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(title).font(.title2.weight(.semibold)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                    if action != nil {
                        Image(systemName: "chevron.right").font(.footnote.weight(.bold)).foregroundStyle(Theme.secondary)
                            // Up to the middle of the larger letters beside it.
                            .alignmentGuide(.firstTextBaseline) { $0[.firstTextBaseline] + $0.height * 0.17 }
                            .accessibilityHidden(true)
                    }
                }
                if !type.isAccessibilitySize { Spacer(minLength: 0) }
                trailing.font(.subheadline).foregroundStyle(Theme.secondary)
            }
            .frame(minHeight: 32)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }

    /// A progress bar that fills to `fraction` in `color`.
    struct Meter: View {
        var fraction: Double
        var color: Color = Theme.accent
        var height: CGFloat = 14
        var body: some View {
            let f = fraction.isFinite ? min(max(fraction, 0), 1) : 0
            let h = min(height, 6)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.primary.opacity(0.12))
                    if f > 0 { Capsule().fill(color).frame(width: max(h, proxy.size.width * f)) }
                }
            }
            .frame(height: h)
            .accessibilityHidden(true)
        }
    }

    /// A row of choices: the system's segmented control.
    struct Segments<Value: Hashable>: View {
        let options: [(value: Value, title: String)]
        @Binding var selection: Value
        var body: some View {
            Picker("", selection: $selection) {
                ForEach(options, id: \.value) { option in Text(option.title).tag(option.value) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }

    /// What stands where something is missing: nothing there yet, or what went wrong and what helps. No box; one thing to
    /// press. `mark` makes it a page of its own, in the middle: `Gym.Notice(title: "No Rides Yet", mark: .ride)`.
    struct Notice: View {
        let title: String
        var detail: String?
        var mark: GymMark?
        var retry: (() -> Void)?
        /// Offers to open Tailscale (the usual fix when the server can't be reached).
        var openTailscale = false

        var body: some View {
            let tailscale = openTailscale && UserDefaults.standard.string(forKey: "homegymServer").flatMap(URL.init(string:))?.host?.hasSuffix(".ts.net") == true
            VStack(alignment: mark == nil ? .leading : .center, spacing: 8) {
                if let mark { Mark(mark, size: 52).foregroundStyle(Theme.secondary).padding(.bottom, 8) }
                Text(title).font(.title2.weight(.semibold)).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
                if let detail { Text(detail).font(.subheadline).foregroundStyle(Theme.secondary) }
                if tailscale || retry != nil {
                    let buttons = Group {
                        if tailscale { Button("Open Tailscale") { Tailscale.open() }.buttonStyle(.filledPill) }
                        if let retry { Button("Try Again", action: retry).buttonStyle(.pill) }
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) { buttons }
                        VStack(alignment: mark == nil ? .leading : .center, spacing: 10) { buttons }
                    }
                    .padding(.top, 10)
                }
            }
            .multilineTextAlignment(mark == nil ? .leading : .center)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: mark == nil ? .leading : .center)
            .padding(.vertical, mark == nil ? 8 : 64)
        }
    }

    /// One quiet line over what a page still shows: why it is old, and maybe a word to press.
    struct QuietLine: View {
        let text: String
        var systemImage = "wifi.slash"
        var action: (title: String, run: () -> Void)?

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: systemImage).accessibilityHidden(true)
                Text(text).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
                if let action {
                    Button(action: action.run) {
                        Text(action.title).fontWeight(.semibold).foregroundStyle(Theme.accent)
                            .frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, -6)
                }
            }
            .font(.footnote).foregroundStyle(Theme.secondary)
        }
    }

    /// A movement's square picture, through the same signed-in client and into the same small store as `WorkoutPicture`.
    struct MovementImage: View {
        let asset: String?
        let client: HomeGymClient?
        var size: CGFloat = 64
        @State private var loaded: (key: String, image: UIImage)?

        private var key: String? {
            guard let client, let asset, let url = client.assetURL(asset, size: Int(size)) else { return nil }
            return url.absoluteString + "|" + (client.accessID?.uuidString ?? "")
        }

        var body: some View {
            let current = key
            ZStack {
                if let loaded, current == loaded.key {
                    Image(uiImage: loaded.image).resizable().scaledToFit()
                } else {
                    Mark(.lift, size: size * 0.5, grows: false).foregroundStyle(Theme.chevron)
                }
            }
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: min(12, size / 5)))
            .accessibilityHidden(true)
            .task(id: current) {
                guard let current, let client, let asset else { return }
                if let cached = GymPictures.cache.object(forKey: current as NSString) {
                    loaded = (current, cached.image)
                    return
                }
                guard let data = try? await client.assetData(asset, size: Int(size)),
                      !Task.isCancelled, let image = UIImage(data: data),
                      let ready = await image.byPreparingThumbnail(ofSize: CGSize(width: size * 2, height: size * 2)),
                      !Task.isCancelled else { return }
                GymPictures.cache.setObject(GymPictures.Kept(ready, kind: .standing), forKey: current as NSString, cost: Int(size * size * 16))
                loaded = (current, ready)
            }
        }
    }
}

extension Gym.Notice {
    /// What went wrong on the way to the gym, and what helps.
    init(_ error: HomeGymError, mark: GymMark? = nil, retry: (() -> Void)?) {
        self.init(title: error.title.heading, detail: error.localizedDescription, mark: mark, retry: retry, openTailscale: error.needsTailscale)
    }
}

extension Gym.QuietLine {
    /// Above a page that shows what it loaded before, because the gym doesn't answer.
    init(_ error: HomeGymError) { self.init(text: "\(error.title) · Showing saved data") }
}

extension String {
    /// "Can’t reach your gym" as it stands over a page or a notice: "Can’t Reach Your Gym". An iPhone stays one.
    var heading: String {
        split(separator: " ").enumerated().map { index, word in
            index > 0 && ["a", "the", "of", "to", "in", "on"].contains(word) || word.dropFirst().contains(where: \.isUppercase)
                ? String(word) : word.prefix(1).uppercased() + word.dropFirst()
        }
        .joined(separator: " ")
    }
}

extension Gym.SectionHeader where Trailing == Text? {
    init(title: String, qualifier: String? = nil, action: (() -> Void)? = nil, actionTitle: String = "See all") {
        self.init(title: title, action: action, actionTitle: actionTitle) { qualifier.map { Text($0) } }
    }
}

// MARK: - Tabs

/// The tabs (native tab bar, Liquid Glass on iOS 26): Home (the household), Lift (the Tonal), Ride (the Peloton, with History
/// inside it), Screen Time (earned app time) and Profile.
enum GymTab: String, CaseIterable, Hashable {
    case home, lift, ride, time, profile
    /// `-demoTab history` (old screenshot scripts) lands on Ride.
    init?(demo: String) {
        if demo == "history" { self = .ride } else if demo == "screentime" || demo == "earned" { self = .time } else { self.init(rawValue: demo) }
    }
    var title: String {
        switch self {
        case .home: return "Home"
        case .lift: return "Lift"
        case .ride: return "Ride"
        case .time: return "Screen Time"
        case .profile: return "Profile"
        }
    }
    var mark: GymMark {
        switch self {
        case .home: return .home
        case .lift: return .lift
        case .ride: return .ride
        case .time: return .time
        case .profile: return .person
        }
    }
    /// The gym's marks in the system's tab bar.
    var label: some View { Label { Text(title) } icon: { mark.image } }
}

// MARK: - Formatting

enum GymFormat {
    static func pounds(_ value: Double?) -> String {
        guard let value else { return "—" }
        return "\(Int(value.rounded()).formatted()) lb"
    }
    static func number(_ value: Double?) -> String {
        guard let value else { return "—" }
        return Int(value.rounded()).formatted()
    }
    /// 8.04M, 124K, 950.
    static func compact(_ value: Double?) -> String {
        guard let value else { return "—" }
        switch abs(value) {
        case 1_000_000...: return String(format: "%.2fM", value / 1_000_000)
        case 10_000...: return String(format: "%.0fK", value / 1000)
        case 1000...: return String(format: "%.1fK", value / 1000)
        default: return Int(value.rounded()).formatted()
        }
    }
    /// 5:50, 1:47:31.
    static func duration(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "—" }
        let total = Int(seconds.rounded())
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
    /// How long a lift took or will take, in the words a ride has: "49 min", "1 h 20 min".
    static func minutes(_ seconds: Double?) -> String {
        guard let seconds, seconds > 0 else { return "—" }
        return shortDuration(max(60, seconds))
    }
    /// "2026-11-16" as a date (local midnight).
    static func day(_ text: String) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
    /// "LOWER BODY" → "Lower body".
    static func area(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        return text.lowercased().prefix(1).uppercased() + text.lowercased().dropFirst()
    }
}
