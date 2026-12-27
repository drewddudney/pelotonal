import Charts
import GymCore
import SwiftUI

// MARK: - Pages

/// A scrolling page with the app's margins, no wider than reads well on an iPad.
struct Page<Content: View>: View {
    var spacing: CGFloat = 24
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: spacing) { content }
                .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 32)
                .frame(maxWidth: 700).frame(maxWidth: .infinity)
        }
        #if DEBUG
        .defaultScrollAnchor(DebugStart.anchor)
        #endif
        .background(Theme.page)
    }
}

/// A page that asks the server for something of its own first.
struct Loading<Value: Sendable, Content: View>: View {
    let title: String
    @ViewBuilder let content: (Value) -> Content
    private let work: @Sendable (GymClient) async throws -> Value
    @Environment(GymStore.self) private var store
    @State private var value: Value?
    @State private var problem: GymError?
    @State private var tries = 0

    init(_ title: String, _ work: @escaping @Sendable (GymClient) async throws -> Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.title = title; self.work = work; self.content = content
    }

    var body: some View {
        Group {
            if let value { content(value) }
            else if let problem { Notice(title: title, detail: problem.localizedDescription) { self.problem = nil; tries += 1 } }
            else { ProgressView().frame(maxWidth: .infinity).padding(.top, 40) }
        }
        .task(id: tries) {
            guard value == nil else { return }
            do { value = try await store.read(work) } catch is CancellationError {} catch { problem = error as? GymError ?? .unreadable("answer") }
        }
    }
}

struct SectionTitle: View {
    let title: String
    var note: String?
    var more: (title: String, place: Place)?
    init(_ title: String, note: String? = nil, more: (title: String, place: Place)? = nil) { self.title = title; self.note = note; self.more = more }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
            if let note { Text(note).font(.subheadline).foregroundStyle(.secondary) }
            Spacer(minLength: 8)
            if let more { NavigationLink(more.title, value: more.place).font(.subheadline).foregroundStyle(Theme.accent).frame(minHeight: 32) }
        }
    }
}

/// The name on top of a detail page, on as many lines as it needs, with a small line above it.
struct PageTitle: View {
    let title: String
    var over: String?
    var color: Color = .secondary
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let over, !over.isEmpty { Text(over).font(.subheadline).foregroundStyle(color) }
            Text(title).font(.title2.bold()).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader)
        }
        .accessibilityElement(children: .combine)
    }
}

/// What is wrong and what to do about it, in place of what should be here.
struct Notice: View {
    let title: String
    var detail: String?
    var retry: (() -> Void)?
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            if let detail { Text(detail).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            if let retry { Button("Try again", systemImage: "arrow.clockwise", action: retry).glass() }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One line on top of a page while the server can't be reached.
struct ConnectionLine: View {
    @Environment(GymStore.self) private var store
    var body: some View {
        if let error = store.error {
            HStack(alignment: .firstTextBaseline) {
                Label(store.lifting.summary == nil ? error.title : "\(error.title). Showing what this phone saved.", systemImage: "exclamationmark.triangle")
                Spacer(minLength: 8)
                Button("Try again") { Task { await store.refresh() } }.foregroundStyle(Theme.accent).disabled(store.loading)
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
    }
}

struct Chevron: View {
    var body: some View { Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary).accessibilityHidden(true) }
}

/// A date under the large title, on iOS 26.
struct Subtitle: ViewModifier {
    let text: String
    init(_ text: String) { self.text = text }
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.navigationSubtitle(text) } else { content }
    }
}

private struct TypeWidth: ViewModifier {
    @ScaledMetric private var width: CGFloat
    private let alignment: Alignment
    init(width: CGFloat, alignment: Alignment) { _width = ScaledMetric(wrappedValue: width); self.alignment = alignment }
    func body(content: Content) -> some View { content.frame(width: width, alignment: alignment) }
}

extension View {
    /// Liquid Glass buttons on iOS 26, bordered capsules before it.
    @ViewBuilder func glass(prominent: Bool = false) -> some View {
        let sized = controlSize(.large).buttonBorderShape(.capsule).font(.body.weight(.semibold))
        if #available(iOS 26.0, *) {
            if prominent { sized.buttonStyle(.glassProminent).tint(Theme.amber).foregroundStyle(.black) } else { sized.buttonStyle(.glass) }
        } else {
            if prominent { sized.buttonStyle(.borderedProminent).tint(Theme.amber).foregroundStyle(.black) } else { sized.buttonStyle(.bordered) }
        }
    }

    /// A column that gets wider as the text gets larger.
    func typeWidth(_ width: CGFloat, alignment: Alignment = .center) -> some View { modifier(TypeWidth(width: width, alignment: alignment)) }

    func card() -> some View { padding(18).frame(maxWidth: .infinity, alignment: .leading).background(Theme.card, in: .rect(cornerRadius: 24)) }

    /// Plain rows on the page, for the long lists.
    func openList() -> some View { listStyle(.plain).scrollContentBackground(.hidden).background(Theme.page).navigationBarTitleDisplayMode(.inline) }
}

// MARK: - Figures

/// Figures next to each other, the first in the accent.
struct Figures: View {
    let items: [(value: String, label: String)]
    init(_ items: [(value: String, label: String)]) { self.items = items }
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.value).font(.figure(.title)).monospacedDigit().foregroundStyle(index == 0 ? Theme.accent : .primary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(item.label).font(.footnote).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// A figure with its unit behind it.
struct Figure: View {
    let value: String
    var unit = ""
    var style = Font.TextStyle.title2
    var body: some View {
        (Text(value).font(.figure(style)) + Text(unit.isEmpty ? "" : " " + unit).font(.subheadline).foregroundStyle(.secondary))
            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
    }
}

/// A circle that fills. Past the full circle a second round lies on top.
struct Ring: View {
    let share: Double
    let color: Color
    var width: CGFloat = 12
    var body: some View {
        let share = share.isFinite ? max(0, share) : 0
        ZStack {
            Circle().stroke(color.opacity(0.2), lineWidth: width)
            arc(min(share, 1), color)
            if share > 1 { arc(min(share - 1, 1), Color.primary.opacity(0.35)) }
        }
        .padding(width / 2)
        .accessibilityHidden(true)
    }
    private func arc(_ share: Double, _ color: Color) -> some View {
        Circle().trim(from: 0, to: share).stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round)).rotationEffect(.degrees(-90))
    }
}

struct Meter: View {
    let share: Double
    var color = Theme.amber
    var height: CGFloat = 6
    var body: some View {
        let share = share.isFinite ? min(max(share, 0), 1) : 0
        GeometryReader { place in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.quiet)
                if share > 0 { Capsule().fill(color).frame(width: max(height, place.size.width * share)) }
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// Two people's shares of one bar.
struct SplitBar: View {
    let share: Double
    let left: Color
    let right: Color
    var height: CGFloat = 6
    var body: some View {
        GeometryReader { place in
            HStack(spacing: 3) {
                Capsule().fill(left).frame(width: max(height, (place.size.width - 3) * min(max(share, 0), 1)))
                Capsule().fill(right)
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct Sparkline: View {
    let values: [Double]
    var body: some View {
        Chart(Array(values.enumerated()), id: \.offset) { index, value in
            LineMark(x: .value("Workout", index), y: .value("Weight", value))
                .foregroundStyle(Theme.amber).lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
            if index == values.count - 1 { PointMark(x: .value("Workout", index), y: .value("Weight", value)).foregroundStyle(Color.primary).symbolSize(30) }
        }
        .chartXAxis(.hidden).chartYAxis(.hidden)
        .chartYScale(domain: (values.min() ?? 0) * 0.9...max((values.max() ?? 1) * 1.05, 1))
        .accessibilityHidden(true)
    }
}

/// One line: a symbol, what it was and when, and its result.
struct ResultRow: View {
    let symbol: String
    let color: Color
    let title: String
    let detail: String
    var value: String?
    var unit = ""
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(color)
                .frame(width: 38, height: 38).background(color.opacity(0.14), in: .circle).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium)).lineLimit(2).multilineTextAlignment(.leading)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let value {
                (Text(value).font(.body.weight(.semibold)) + Text(" " + unit).font(.footnote).foregroundStyle(.secondary)).monospacedDigit()
            }
            Chevron()
        }
        .padding(.vertical, 8)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Movement pictures

/// A movement's picture from the server, or our own drawing of the muscles it trains.
struct MovementPicture: View {
    let movement: GymMovement?
    var asset: String?
    var muscles: [String] = []
    var size: CGFloat = 48
    @Environment(GymStore.self) private var store
    @State private var picture: UIImage?

    init(_ movement: GymMovement?, size: CGFloat = 48) {
        self.movement = movement; asset = movement?.imageAssetId; muscles = movement?.muscleGroups ?? []; self.size = size
    }

    private static let kept: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 300
        return cache
    }()

    var body: some View {
        ZStack {
            if let picture { Image(uiImage: picture).resizable().scaledToFill() } else { BodyFigure(muscles: muscles).padding(size * 0.1) }
        }
        .frame(width: size, height: size)
        .background(Theme.quiet.opacity(0.5))
        .clipShape(.rect(cornerRadius: size / 4))
        .accessibilityHidden(true)
        .task(id: asset) {
            picture = nil
            guard let asset else { return }
            let name = "\(store.address.folderName)/\(asset)/\(Int(size))" as NSString, points = Int(size)
            if let kept = Self.kept.object(forKey: name) { picture = kept; return }
            guard let data = try? await store.read({ try await $0.picture(asset, points: points) }), let image = UIImage(data: data),
                  let ready = await image.byPreparingForDisplay(), !Task.isCancelled else { return }
            Self.kept.setObject(ready, forKey: name)
            picture = ready
        }
    }
}

/// A small person, seen from the side where the first muscle is, with the trained muscles in amber.
struct BodyFigure: View {
    let muscles: [String]

    private struct Part { let muscle: String?, box: CGRect, round: CGFloat, turn: Double }
    private static func part(_ muscle: String?, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ round: CGFloat = 99, turn: Double = 0) -> Part {
        Part(muscle: muscle, box: CGRect(x: x - width / 2, y: y - height / 2, width: width, height: height), round: round, turn: turn)
    }
    /// The left half in a square of 100. The right half is its mirror image.
    private static let front = [
        part("shoulders", 32, 26, 13, 13), part("chest", 43, 28.5, 12.5, 13, 4), part("obliques", 39.5, 43.5, 5, 14, 2.5),
        part("abs", 46.2, 43.5, 6.6, 15, 2.5), part("biceps", 28, 39, 8.5, 17, turn: 8), part("forearms", 25, 56, 7, 16, turn: 6),
        part(nil, 44, 54.5, 11, 6, 3), part("quads", 42.5, 69, 11, 25, turn: 4), part("shins", 41, 90, 7.5, 18, turn: 2),
    ]
    private static let back = [
        part("shoulders", 32, 26, 13, 13), part("back", 43, 34, 13, 25, 5), part("triceps", 28, 39, 8.5, 17, turn: 8),
        part("forearms", 25, 56, 7, 16, turn: 6), part("glutes", 43.6, 53.5, 12, 12, 5), part("hamstrings", 42.5, 71, 10.5, 21, turn: 4),
        part("calves", 41, 90, 8.5, 18, turn: 2),
    ]
    private static let behind: Set = ["back", "triceps", "glutes", "hamstrings", "calves"]

    var body: some View {
        let trained = Set(muscles.map { $0.lowercased() })
        let parts = Self.behind.contains(muscles.first?.lowercased() ?? "") ? Self.back : Self.front
        Canvas { canvas, size in
            let scale = min(size.width, size.height) / 100
            canvas.translateBy(x: (size.width - 100 * scale) / 2, y: (size.height - 100 * scale) / 2)
            canvas.scaleBy(x: scale, y: scale)
            let rest = GraphicsContext.Shading.color(.primary.opacity(0.28))
            canvas.fill(Path(ellipseIn: CGRect(x: 43, y: 2, width: 14, height: 16)), with: rest)
            for mirrored in [false, true] {
                var half = canvas
                if mirrored { half.translateBy(x: 100, y: 0); half.scaleBy(x: -1, y: 1) }
                for part in parts {
                    var place = half
                    place.translateBy(x: part.box.midX, y: part.box.midY)
                    place.rotate(by: .degrees(part.turn))
                    let box = CGRect(x: -part.box.width / 2, y: -part.box.height / 2, width: part.box.width, height: part.box.height)
                    let round = min(part.round, box.width / 2, box.height / 2)
                    place.fill(Path(roundedRect: box, cornerRadius: round), with: part.muscle.map(trained.contains) == true ? .color(Theme.amber) : rest)
                }
            }
        }
    }
}

// MARK: - People

/// Somebody's picture, kept on this phone only, or their first letter.
struct Avatar: View {
    let person: Person
    var size: CGFloat = 40
    @Environment(GymStore.self) private var store
    var body: some View {
        Group {
            if let picture = Pictures.shared.picture(of: person, in: store) {
                Image(uiImage: picture).resizable().scaledToFill()
            } else {
                Text(person.name.prefix(1).uppercased()).font(.system(size: size * 0.44, weight: .bold, design: .rounded)).foregroundStyle(.black.opacity(0.8))
                    .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.fill(person).gradient)
            }
        }
        .frame(width: size, height: size).clipShape(.circle)
        .accessibilityHidden(true)
    }
}

@MainActor @Observable
final class Pictures {
    static let shared = Pictures()
    private var changes = 0
    @ObservationIgnored private var kept: [URL: UIImage?] = [:]

    private func folder(_ address: ServerAddress) -> URL { URL.applicationSupportDirectory.appending(path: "people").appending(path: address.folderName) }
    private func file(_ person: Person, _ store: GymStore) -> URL { folder(store.address).appending(path: person.key + ".jpg") }
    func forget(_ address: ServerAddress) {
        try? FileManager.default.removeItem(at: folder(address))
        kept = [:]
        changes += 1
    }
    func picture(of person: Person, in store: GymStore) -> UIImage? {
        _ = changes
        let file = file(person, store)
        if let known = kept[file] { return known }
        let picture = UIImage(contentsOfFile: file.path)
        kept[file] = .some(picture)
        return picture
    }
    /// Keeps the middle square of a picture, small, or removes the one there is.
    func keep(_ picture: UIImage?, of person: Person, in store: GymStore) {
        let file = file(person, store)
        defer { changes += 1 }
        guard let picture else {
            try? FileManager.default.removeItem(at: file)
            kept[file] = .some(nil)
            return
        }
        let side = CGFloat(360), scale = side / max(1, min(picture.size.width, picture.size.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let square = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { _ in
            let size = CGSize(width: picture.size.width * scale, height: picture.size.height * scale)
            picture.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? square.jpegData(compressionQuality: 0.85)?.write(to: file, options: .atomic)
        kept[file] = square
    }
}
