import SwiftUI
import RideCore

// MARK: - A workout's picture from its movements

/// Up to three of a workout's movements side by side on the dark stage that the Tonal's own covers have. For workouts
/// without a cover: what the coach puts together and what friends share. It asks the signed-in client and keeps its picture in
/// the kit's store itself, because the kit's loaders draw one file, and this is one picture made of several.
struct MovementStage: View {
    /// The movements' pictures, in the workout's order.
    let assets: [String]
    let client: HomeGymClient?
    /// The Tonal's amber for its workouts, a person's color for what somebody did.
    var light = Theme.amber
    var size = Gym.hero
    @State private var loaded: (key: String, image: UIImage)?
    @State private var missing: String?
    @Environment(\.displayScale) private var scale

    private var key: String {
        let shown = assets.prefix(3)
        let from = shown.first.flatMap { client?.assetURL($0, width: Self.side, height: Self.side) }?.absoluteString ?? ""
        return ([from, client?.accessID?.uuidString ?? "", "\(Int(size.width))"] + shown).joined(separator: "|")
    }

    var body: some View {
        let current = key
        ZStack {
            Gym.Light(color: light, strength: 0.3)
            if let loaded, loaded.key == current {
                Image(uiImage: loaded.image).resizable().scaledToFill().transition(.opacity)
            } else if assets.isEmpty || missing == current {
                Gym.Mark(.lift, size: size.height * 0.36, grows: false).foregroundStyle(Theme.text).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.25), value: loaded?.key)
        .animation(.easeOut(duration: 0.25), value: missing)
        .accessibilityHidden(true)
        .task(id: current) { await load(current) }
    }

    /// The server's square pictures of movements are this large.
    private nonisolated static let side = 450

    private func load(_ current: String) async {
        guard let client, !assets.isEmpty, loaded?.key != current else { return }
        if let kept = GymPictures.cache.object(forKey: current as NSString) { loaded = (current, kept.image); return }
        let wanted = Array(assets.prefix(3)), size = size, scale = min(scale, 3)
        let found = await withTaskGroup(of: (Int, Data?).self) { group in
            for (place, asset) in wanted.enumerated() {
                group.addTask { (place, try? await client.assetData(asset, width: Self.side, height: Self.side)) }
            }
            return await group.reduce(into: [Int: Data]()) { $0[$1.0] = $1.1 }
        }
        guard !Task.isCancelled else { return }
        let ready = await Task.detached(priority: .userInitiated) {
            Self.compose(wanted.indices.compactMap { found[$0] }, size: size, scale: scale)
        }.value
        guard !Task.isCancelled else { return }
        guard let ready else { missing = current; return }
        let kept = GymPictures.Kept(ready, kind: .standing)
        // One that is missing somebody because the gym didn't answer is asked for again the next time.
        if found.count == wanted.count { GymPictures.cache.setObject(kept, forKey: current as NSString, cost: kept.cost) }
        loaded = (current, ready)
    }

    /// Everybody at one scale on one floor.
    private nonisolated static func compose(_ files: [Data], size: CGSize, scale: CGFloat) -> UIImage? {
        let cuts = files.compactMap(Cut.init)
        guard !cuts.isEmpty else { return nil }
        let gap = size.width * 0.045, room = size.width * 0.91 - gap * CGFloat(cuts.count - 1)
        let widths = cuts.map(\.body.width).reduce(0, +), height = cuts.map(\.body.height).max() ?? 1
        let side = min(size.height * 1.05, room / widths, size.height * 0.78 / height)
        // In the middle, a little low; the floor stays in the picture for somebody tall.
        let floor = min(size.height * 0.86, (size.height + height * side) / 2 + size.height * 0.04)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { drawing in
            let context = drawing.cgContext
            let line = [UIColor.white.withAlphaComponent(0).cgColor, UIColor.white.withAlphaComponent(0.26).cgColor, UIColor.white.withAlphaComponent(0).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: line as CFArray, locations: [0, 0.5, 1]) {
                context.saveGState()
                context.clip(to: CGRect(x: 0, y: floor, width: size.width, height: 1))
                context.drawLinearGradient(gradient, start: CGPoint(x: 0, y: floor), end: CGPoint(x: size.width, y: floor), options: [])
                context.restoreGState()
            }
            var x = (size.width - widths * side - gap * CGFloat(cuts.count - 1)) / 2
            for cut in cuts {
                cut.draw(in: CGRect(x: x - cut.body.minX * side, y: floor - cut.body.maxY * side, width: side, height: side), context)
                x += cut.body.width * side + gap
            }
        }
    }

    /// A movement cut out of its background, and where the athlete is in it, in parts of the whole.
    private struct Cut {
        let image: CGImage
        let body: CGRect

        init?(_ file: Data) {
            guard let image = UIImage(data: file)?.cgImage else { return nil }
            let side = 90
            var dots = [UInt8](repeating: 0, count: side * side * 4)
            dots.withUnsafeMutableBytes { bytes in
                CGContext(data: bytes.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            }
            var left = side, right = -1, top = side, bottom = -1
            for y in 0..<side { for x in 0..<side where dots[(y * side + x) * 4 + 3] > 40 {
                left = min(left, x); right = max(right, x); top = min(top, y); bottom = max(bottom, y)
            } }
            // Nothing in it, or a photograph with its background, which can't stand among the others.
            guard right > left, bottom > top, dots[3] < 128 || dots[(side - 1) * 4 + 3] < 128 else { return nil }
            self.image = image
            body = CGRect(x: CGFloat(left) / CGFloat(side), y: CGFloat(top) / CGFloat(side),
                          width: CGFloat(right - left + 1) / CGFloat(side), height: CGFloat(bottom - top + 1) / CGFloat(side))
        }

        /// What the photograph's edge cut off, mostly the machine, fades out there.
        func draw(in frame: CGRect, _ context: CGContext) {
            context.saveGState()
            context.beginTransparencyLayer(in: frame, auxiliaryInfo: nil)
            UIImage(cgImage: image).draw(in: frame)
            context.setBlendMode(.destinationOut)
            let away = [UIColor.black.cgColor, UIColor.black.withAlphaComponent(0).cgColor]
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: away as CFArray, locations: [0, 1]) {
                func fade(_ from: CGPoint, _ to: CGPoint) { context.drawLinearGradient(gradient, start: from, end: to, options: []) }
                let far = frame.width * 0.12
                if body.minY < 0.03 { fade(CGPoint(x: 0, y: frame.minY), CGPoint(x: 0, y: frame.minY + far)) }
                if body.minX < 0.03 { fade(CGPoint(x: frame.minX, y: 0), CGPoint(x: frame.minX + far, y: 0)) }
                if body.maxX > 0.97 { fade(CGPoint(x: frame.maxX, y: 0), CGPoint(x: frame.maxX - far, y: 0)) }
            }
            context.endTransparencyLayer()
            context.restoreGState()
        }
    }
}

extension MovementCatalog {
    @MainActor private static var names: (of: [GymMovement], assets: [String: String]) = ([], [:])

    /// A movement's picture by its name: the coach's words and a friend's post come without one. Nothing until the catalog is
    /// there (`loadCatalog`).
    @MainActor func picture(of name: String) -> String? {
        // The same array answers this without looking at its movements.
        if Self.names.of != ordered {
            var assets: [String: String] = [:]
            for movement in ordered { if let asset = movement.imageAssetId, assets[movement.name.lowercased()] == nil { assets[movement.name.lowercased()] = asset } }
            Self.names = (ordered, assets)
        }
        return Self.names.assets[name.lowercased()]
    }

    /// Who stands on the stage of a plan: the first movement of each block, then the second ones.
    @MainActor func stage(of plan: CoachPlan) -> [String] {
        let blocks = plan.blocks.map { $0.items.map { $0.imageAssetId ?? picture(of: $0.name) } }
        var found: [String] = []
        for place in 0..<(blocks.map(\.count).max() ?? 0) {
            for block in blocks where place < block.count {
                if let asset = block[place], !found.contains(asset) { found.append(asset) }
            }
        }
        return Array(found.prefix(3))
    }
}

// MARK: - The coach's words

/// The coach's words for a phone: the lead in full size, then the points as a list with hanging bullets. Markdown's
/// **bold** and `code` are drawn.
struct CoachWordsView: View {
    let text: String
    var lead: Font = .body
    /// Folded: only the first `limit` pieces, each on a few lines (`CoachFoldedWords`).
    var limit: Int?

    var body: some View {
        let all = CoachWords.blocks(text)
        let blocks = limit.map { Array(all.prefix($0)) } ?? all
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                switch block {
                case .paragraph(let words):
                    Text(Self.styled(words))
                        .lineLimit(limit == nil ? nil : 4)
                        .font(index == 0 ? lead : .body)
                        .foregroundStyle(index == 0 ? Theme.text : Theme.soft)
                case .point(let marker, let words):
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(marker).font(.body).foregroundStyle(Theme.secondary)
                            .frame(minWidth: 12, alignment: .leading)
                            .accessibilityHidden(true)
                        Text(Self.styled(words)).font(.body).foregroundStyle(Theme.text)
                            .lineLimit(limit == nil ? nil : 2)
                    }
                }
            }
        }
        .lineSpacing(3)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .textSelection(.enabled)
    }

    static func styled(_ text: String) -> AttributedString {
        (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
    }
}

/// The coach's words, folded when long (a brief or report written before the short form, a long answer): the first few
/// pieces, and More.
struct CoachFoldedWords: View {
    let text: String
    var lead: Font = .body
    var limit = 3
    @State private var open = false

    var body: some View {
        let long = CoachWords.blocks(text).count > limit || text.count > 320
        VStack(alignment: .leading, spacing: 4) {
            CoachWordsView(text: text, lead: lead, limit: long && !open ? limit : nil)
            if long {
                Button { withAnimation(.snappy) { open.toggle() } } label: {
                    Text(open ? "Less" : "More").font(.body.weight(.semibold)).foregroundStyle(Theme.accent)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// What the coach says on a page of its own words: the star, one headline and one line. A note written before the short form
/// folds to a few lines.
struct CoachSays: View {
    let note: CoachNote?
    var mood = CoachMood.idle
    /// Small and grey over the headline: the greeting, on Today.
    var hello: String?
    /// Instead of a note: what the coach is writing.
    var waiting: String?
    /// With neither, the day.
    var day: String?
    /// Asks once more for writing that takes long.
    var again: (() -> Void)?
    @RowScale private var scale

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            CoachView(mood: waiting == nil ? mood : .scanning, size: 48 * scale)
            VStack(alignment: .leading, spacing: 3) {
                if let hello {
                    Text(hello).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.secondary).accessibilityAddTraits(.isHeader)
                }
                if let note, note.isShort, let headline = note.headline, let line = note.line {
                    Text(CoachWordsView.styled(headline)).font(.title2.bold()).foregroundStyle(Theme.text)
                    Text(CoachWordsView.styled(line)).font(.subheadline).foregroundStyle(Theme.secondary)
                } else if let note {
                    CoachFoldedWords(text: note.text, lead: .title3.weight(.semibold))
                } else if let words = waiting ?? day {
                    Text(words).font(.title3.weight(.semibold)).foregroundStyle(Theme.text)
                    if let again { Button("Check Again", action: again).buttonStyle(.pill).padding(.top, 9) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            // One line alone stands in the middle of the star.
            .frame(maxWidth: .infinity, minHeight: 48 * scale, alignment: .leading)
            .textSelection(.enabled)
        }
        .accessibilityElement(children: again == nil ? .combine : .contain)
    }
}

/// The whole page, when the coach doesn't answer. Tailscale only helps with an address of its own.
struct CoachProblemView: View {
    let error: CoachError
    let server: String
    let retry: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            CoachView(mood: .sleeping, size: 116).padding(.bottom, 12)
            Text(error.title.heading).font(.title2.weight(.semibold)).foregroundStyle(Theme.text).accessibilityAddTraits(.isHeader)
            Text(error.errorDescription ?? "").font(.subheadline).foregroundStyle(Theme.secondary)
            let buttons = Group {
                if error.isUnreachable, URL(string: server)?.host?.hasSuffix(".ts.net") == true {
                    Button("Open Tailscale") { Tailscale.open() }.buttonStyle(.filledPill)
                }
                Button("Try Again", action: retry).buttonStyle(.pill)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { buttons }
                VStack(spacing: 10) { buttons }
            }
            .padding(.top, 14)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        .padding(.top, 72)
    }
}

// MARK: - Today

/// Oura's readiness as the page's one large figure, in the color of its band; sleep, heart rate variability and the
/// resting pulse under it. Only with scores: an empty ring would make nothing the largest thing on the page.
struct CoachReadiness: View {
    let oura: CoachOura
    /// The trainer's day: the scores' day is named when it isn't this one.
    let today: String?
    @ScaledMetric(relativeTo: .largeTitle) private var grown: CGFloat = 100
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var filled = false

    var body: some View {
        VStack(spacing: 26) {
            if let score = oura.readiness { ring(score) }
            if !figures.isEmpty { Gym.Stats(figures) }
            if oura.readiness == nil, let day { Text(day).font(.footnote).foregroundStyle(Theme.secondary) }
        }
        .frame(maxWidth: .infinity)
    }

    private func ring(_ score: Int) -> some View {
        let scale = min(max(grown / 100, 0.9), 1.4)
        return ZStack {
            Gym.Ring(fraction: filled ? Double(score) / 100 : 0, color: Self.band(score), lineWidth: 16)
            VStack(spacing: 0) {
                Text("\(score)").font(.system(size: 68 * scale, weight: .bold)).foregroundStyle(Theme.text)
                Text("Readiness").font(.subheadline).foregroundStyle(Theme.secondary)
                if let day { Text(day).font(.footnote).foregroundStyle(Theme.secondary) }
            }
            .multilineTextAlignment(.center)
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        }
        .frame(width: 204 * scale, height: 204 * scale)
        .animation(Motion.choose(Motion.fill, reduce: reduceMotion), value: filled)
        .onAppear { filled = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Readiness \(score) of 100, from Oura")
        .accessibilityValue(day ?? "")
    }

    private var figures: [Gym.Stat] {
        [oura.sleep.map { .init(value: "\($0)", label: "Sleep", spoken: "Sleep \($0) of 100") },
         oura.hrv.map { .init(value: "\(Int($0.rounded()))", unit: "ms", label: "HRV", spoken: "Heart rate variability \(Int($0.rounded())) milliseconds") },
         oura.restingHr.map { .init(value: "\(Int($0.rounded()))", unit: "bpm", label: "Resting", spoken: "Resting heart rate \(Int($0.rounded()))") }]
            .compactMap { $0 }
    }

    private var day: String? {
        guard oura.hasScores, let day = oura.day, day != today else { return nil }
        return CoachFormat.day(day)
    }

    /// As Oura bands it: 85 and up optimal, 70 good, below that pay attention.
    static func band(_ score: Int) -> Color {
        score >= 85 ? Theme.connected : score >= 70 ? Theme.amber : Theme.red
    }
}

/// Today's plan as a hero: its cover, or its movements on a stage.
struct CoachPlanHero: View {
    let plan: CoachPlan
    @ObservedObject var gym: HomeGymStore
    /// "Full version": the one on the trainer.
    var version: String?

    var body: some View {
        let cover = gym.workouts.first { $0.workoutId == plan.workoutId }?.assetId
        Gym.Hero(title: CoachFormat.title(plan.title) ?? (plan.isGym ? "Gym Workout" : "Today’s Daily Lift"), facts: facts, end: .none) {
            if let cover { Gym.WorkoutPicture(asset: cover, client: gym.client) }
            else { MovementStage(assets: gym.catalog.stage(of: plan), client: gym.client) }
        }
    }

    private var facts: Text? {
        let words = [plan.minutes.flatMap { $0 > 0 ? GymFormat.minutes(Double($0) * 60) : nil }, plan.sets.flatMap { $0 > 0 ? CoachFormat.count($0, "set") : nil }, version]
            .compactMap { $0 }.joined(separator: " · ")
        let after = Text(words.isEmpty ? "" : " · " + words)
        switch plan.status {
        case CoachPlan.Status.completed?:
            return Text("\(Text("\(Image(systemName: "checkmark.circle.fill")) Done").foregroundStyle(Theme.connected))\(after)")
        case CoachPlan.Status.inProgress?:
            return Text("\(Text("In progress").fontWeight(.semibold).foregroundStyle(Theme.accent))\(after)")
        default:
            return words.isEmpty ? nil : Text(words)
        }
    }
}

/// The plan's blocks as on the Tonal: "Block 1" and its sets, then each movement with its picture, reps and modes.
struct CoachBlocks: View {
    let blocks: [CoachPlan.Block]
    @ObservedObject var gym: HomeGymStore

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                VStack(alignment: .leading, spacing: 2) {
                    BlockHeading(number: index + 1, sets: block.rounds)
                    ForEach(Array(block.items.enumerated()), id: \.offset) { row, item in
                        let words = [item.reps.map { CoachFormat.count($0, "rep") }] + item.modes
                        MovementLine(name: item.name, asset: item.imageAssetId ?? gym.catalog.picture(of: item.name), client: gym.client,
                                     words: words.compactMap { $0 }.isEmpty ? [] : [Text(words.compactMap { $0 }.joined(separator: " · "))],
                                     rule: row < block.items.count - 1)
                    }
                }
            }
        }
    }
}

/// Puts a version of today's plan on the Tonal (today's switch, and a chat message's action). Once that version is
/// on the Tonal it says so instead.
struct CoachTierButton: View {
    @ObservedObject var coach: CoachStore
    let profile: String
    let tier: String
    let title: String
    var prominent = false

    var body: some View {
        let today = coach.today[profile]?.value
        let current = today?.tier?.current
        let busy = coach.switching[profile] == tier
        VStack(alignment: .leading, spacing: 8) {
            if current == tier {
                CoachDone("The \(CoachTier.name(tier).lowercased()) is on the Tonal")
            } else if let today, let locked = Self.locked(today) {
                // A chat suggestion the day can't take any more: say why instead of a button that would be refused.
                Text(locked).font(.footnote).foregroundStyle(Theme.secondary)
            } else {
                Button {
                    // Its own task: it changes the trainer, so closing the sheet mustn't cancel it.
                    Task { await coach.switchTier(to: tier, profile: profile) }
                } label: {
                    HStack(spacing: 8) {
                        if busy { ProgressView().controlSize(.small).tint(prominent ? Theme.onAccent : Theme.text) }
                        Text(busy ? "Switching…" : title).lineLimit(3).multilineTextAlignment(.leading)
                    }
                }
                .buttonStyle(PillStyle(filled: prominent))
                .disabled(coach.switching[profile] != nil)
                if case .failed(let asked, let error)? = coach.switched[profile], asked == tier {
                    Text(error.errorDescription ?? error.title).font(.footnote).foregroundStyle(Theme.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Why today's plan can't change version now, or nil when it can.
    static func locked(_ today: CoachToday) -> String? {
        guard let plan = today.plan else { return "There’s no Daily Lift today to switch." }
        switch plan.status {
        case CoachPlan.Status.inProgress?: return "The workout has started, so its version stays."
        case CoachPlan.Status.completed?: return "Today’s workout is done."
        default: break
        }
        guard let tier = today.tier else { return "Today’s plan has no other version." }
        return tier.canSwitch ? nil : "Today’s plan can’t switch versions now."
    }
}

/// A green tick and what was done.
struct CoachDone: View {
    let words: String
    init(_ words: String) { self.words = words }
    var body: some View {
        Label { Text(words).foregroundStyle(Theme.text) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.connected) }
            .font(.subheadline.weight(.semibold))
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Review

/// How the last workout went: a picture, the pounds as the one large figure and against which workout, then the rest of
/// its figures with their change, the coach's words, the movements worth a look, and what to do next time.
struct CoachReviewView: View {
    let last: CoachLastWorkout
    @ObservedObject var gym: HomeGymStore
    /// What the coach is still writing, or nil, and the way to ask again when it takes long.
    let waiting: String?
    var again: (() -> Void)?
    @ScaledMetric(relativeTo: .largeTitle) private var large: CGFloat = 56

    var body: some View {
        let figures = last.figures, before = last.compare
        VStack(alignment: .leading, spacing: 28) {
            Gym.Hero(CoachFormat.title(last.title) ?? "Workout", facts: CoachFormat.day(last.date), end: .none) { picture }
            VStack(alignment: .leading, spacing: 22) {
                if let pounds = figures.volumeLb, pounds > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(Text(GymFormat.number(pounds)).font(.system(size: min(large, 84), weight: .bold)).foregroundStyle(Theme.text))\(Text(" lb").font(.title3).foregroundStyle(Theme.secondary))")
                            .lineLimit(1).minimumScaleFactor(0.6)
                        if let before, let words = CoachFormat.against(before, pounds: pounds) {
                            Text(words).font(.subheadline).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                let stats = [CoachFormat.stat(figures.minutes, before?.minutes, "min", "minute"),
                             CoachFormat.stat(figures.sets, before?.sets, figures.sets == 1 ? "set" : "sets", "set"),
                             CoachFormat.stat(figures.reps, before?.reps, figures.reps == 1 ? "rep" : "reps", "rep")].compactMap { $0 }
                if !stats.isEmpty { Gym.Stats(stats) }
            }
            if last.report != nil || waiting != nil {
                VStack(alignment: .leading, spacing: 14) {
                    CoachSays(note: last.report, mood: .idle, waiting: last.report == nil ? waiting : nil, again: again)
                    if last.report != nil, !last.standouts.isEmpty { standouts }
                }
            }
            if let next = last.report?.next {
                VStack(alignment: .leading, spacing: Gym.close) {
                    Gym.SectionHeader(title: "Next Time")
                    Text(CoachWordsView.styled(next)).font(.body).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// The movements the coach names, in the person's light: this is what they did. Without any, the workout's own cover or the
    /// muscles it was for.
    @ViewBuilder private var picture: some View {
        let named = last.standouts.compactMap { gym.catalog.picture(of: $0.name) }
        let done = gym.history.first { $0.id == last.activityId }
        let cover = done?.workoutId.flatMap { id in gym.workouts.first { $0.workoutId == id }?.assetId }
        let muscles = done?.targetArea.map { [$0] } ?? CoachFormat.muscles(of: last.title)
        if named.isEmpty, cover != nil || !muscles.isEmpty { Gym.WorkoutPicture(asset: cover, client: gym.client, muscles: muscles) }
        else { MovementStage(assets: named, client: gym.client, light: Theme.accent) }
    }

    private var standouts: some View {
        VStack(spacing: 0) {
            ForEach(Array(last.standouts.enumerated()), id: \.offset) { index, standout in
                MovementLine(name: standout.name, asset: gym.catalog.picture(of: standout.name), client: gym.client,
                             words: [Text(CoachWordsView.styled(standout.text))], rule: index < last.standouts.count - 1) {
                    Image(systemName: CoachFormat.symbol(standout.kind)).font(.title2).foregroundStyle(CoachFormat.color(standout.kind))
                        .accessibilityLabel(CoachFormat.word(standout.kind))
                }
            }
        }
    }
}

// MARK: - A workout the coach put together

/// A draft in the conversation, before anything changes on the trainer. The service accepts just its ID. The newest one
/// stands there as a workout with its picture; an older one is a line that opens.
struct WorkoutPreview: View {
    let card: CoachWorkoutCard
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var coach: CoachStore
    let profile: String
    let latest: Bool
    let viewToday: () -> Void
    @State private var expanded = false
    @State private var opened = false

    private var plan: CoachPlan { card.plan }
    private var title: String { CoachFormat.title(plan.title) ?? "Workout" }
    private func facts(rest: Bool = true) -> String {
        [plan.isGym ? "Gym" : "Tonal", plan.minutes.flatMap { $0 > 0 ? GymFormat.minutes(Double($0) * 60) : nil }, plan.sets.flatMap { $0 > 0 ? CoachFormat.count($0, "set") : nil },
         rest ? plan.restSec.map { "\($0) sec rest" } : nil].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        let added = coach.today[profile]?.value?.plan?.cardId == card.id
        let active = latest && card.day == coach.today[profile]?.value?.date
        VStack(alignment: .leading, spacing: 0) {
            if active || added || opened {
                Gym.Hero(title, facts: facts(), end: .none) {
                    MovementStage(assets: gym.catalog.stage(of: plan), client: gym.client)
                }
                if plan.isGym, let gear = plan.equipment {
                    Text(gear).font(.subheadline).foregroundStyle(Theme.secondary).padding(.top, 4)
                }
                GymExercises(plan: plan, gym: gym, limit: 3, expanded: $expanded).padding(.top, 4)
                actions(added: added, active: active).padding(.top, plan.blocks.count > 3 || plan.isGym ? 0 : 14)
            } else {
                Button { withAnimation(.snappy) { opened = true } } label: { line }.buttonStyle(.row)
                    .accessibilityHint("Shows its movements")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// A draft from before: small, and out of the way of what was said since.
    private var line: some View {
        HStack(spacing: 14) {
            MovementStage(assets: gym.catalog.stage(of: plan), client: gym.client, size: CGSize(width: 104, height: 60))
                .frame(width: 104, height: 60).clipShape(.rect(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                Text(facts(rest: false)).font(.footnote).foregroundStyle(Theme.secondary)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
            Image(systemName: "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(Theme.chevron)
        }
        .padding(.vertical, 6)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func actions(added: Bool, active: Bool) -> some View {
        let busy = coach.adding[profile] != nil, saving = coach.savingCustom[profile] == card.id
        let saved = !plan.isGym && (card.savedWorkoutId != nil || coach.savedCustom.contains(card.id))
        let blocked = busy || saving || coach.asking[profile] != nil
        VStack(alignment: .leading, spacing: 12) {
            if added {
                Button(action: viewToday) {
                    Label { Text("Added · View Today").lineLimit(2) } icon: { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.connected) }
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.pill)
            } else if active, !card.custom {
                Button { Task { await coach.add(card, profile: profile, gym: gym) } } label: {
                    HStack(spacing: 8) {
                        if busy { ProgressView().controlSize(.small).tint(Theme.onAccent) }
                        Text(busy ? "Adding…" : "Add to Today")
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.filledPill)
                .disabled(blocked || coach.switching[profile] != nil)
            }
            if active, !added, !saved, !plan.isGym {
                Button { Task { await coach.saveCustom(card, profile: profile, gym: gym) } } label: {
                    HStack(spacing: 8) {
                        if saving { ProgressView().controlSize(.small).tint(card.custom ? Theme.onAccent : Theme.text) }
                        Text(saving ? "Saving…" : "Save to Custom Workouts").lineLimit(2)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillStyle(filled: card.custom))
                .disabled(blocked)
            }
            if saved { CoachDone("Saved to Custom Workouts") }
            if let error = coach.addError[card.id] {
                Text(error).font(.footnote).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true)
            }
            // What the button changes, before it is pressed.
            if active, !added, !(card.custom && saved) {
                Text(card.custom ? "Apart from your Daily Lift. The Tonal picks the weights."
                     : plan.isGym ? "Only on this phone. Your Tonal plan stays in place." : "Sets today’s workout. The Tonal picks the weights.")
                    .font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity)
            }
        }
        .sensoryFeedback(.success, trigger: added) { $1 }
        .sensoryFeedback(.success, trigger: saved) { $1 }
    }
}

/// A plan's movements with their pictures, sets and reps, and for a regular gym what to try lifting.
struct GymExercises: View {
    let plan: CoachPlan
    @ObservedObject var gym: HomeGymStore
    /// Only so many at first.
    var limit: Int?
    /// With it the list has its own way to show the others, in the place of the rest between sets.
    var expanded: Binding<Bool>?
    @State private var references = false

    var body: some View {
        let shown = expanded?.wrappedValue == true ? plan.blocks.count : limit ?? plan.blocks.count
        let lines = plan.blocks.prefix(shown).flatMap { block in block.items.map { (rounds: block.rounds, item: $0) } }
        VStack(alignment: .leading, spacing: 0) {
            // A whole list ends its page: under it, what the guide says would open out of sight.
            if expanded == nil { guide.padding(.bottom, 4) }
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                MovementLine(name: line.item.name, asset: line.item.imageAssetId ?? gym.catalog.picture(of: line.item.name), client: gym.client,
                             words: words(line.item, rounds: line.rounds), rule: index < lines.count - 1)
            }
            if expanded != nil { guide }
        }
        // Plans without pictures of their own take the catalog's.
        .task { if plan.blocks.contains(where: { $0.items.contains { $0.imageAssetId == nil } }) { await gym.loadCatalog() } }
    }

    /// The rest between sets, or the way to the other movements; and at a regular gym where the weights to try come from.
    @ViewBuilder private var guide: some View {
        let more = plan.blocks.count > (limit ?? plan.blocks.count) ? expanded : nil
        if !plan.blocks.isEmpty, more != nil || plan.isGym || (plan.restSec != nil && expanded == nil) {
            HStack {
                if let more {
                    let all = plan.blocks.reduce(0) { $0 + $1.items.count }
                    toggle(more.wrappedValue ? "Show Less" : "View All \(all)") { more.wrappedValue.toggle() }
                        .accessibilityLabel(more.wrappedValue ? "Show less" : "View all \(CoachFormat.count(all, "movement"))")
                } else if let rest = plan.restSec, expanded == nil {
                    Text("\(rest) sec rest").foregroundStyle(Theme.secondary)
                }
                Spacer()
                if plan.isGym {
                    toggle(references ? "Hide Guidance" : "Weight Guide") { references.toggle() }
                }
            }
            .font(.subheadline)
            .frame(minHeight: 40)
        }
        if references {
            Text("Photos show related Tonal movements. Try at most half your recent median, or a quarter for Spotter or Chains, rounded down. This is a first test, not a weight conversion. Start lighter if needed for 12–15 comfortable reps. Skip a weight if it exceeds your limit.")
                .font(.footnote).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func toggle(_ title: String, _ change: @escaping () -> Void) -> some View {
        Button { withAnimation(.snappy, change) } label: {
            Text(title).fontWeight(.semibold).foregroundStyle(Theme.accent).frame(minHeight: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func words(_ item: CoachPlan.Item, rounds: Int?) -> [Text] {
        var words: [Text] = []
        if let reps = item.reps {
            words.append(Text(rounds.map { "\($0) × \(CoachFormat.count(reps, "rep"))" } ?? CoachFormat.count(reps, "rep")))
        }
        if let hint = item.loadHint { words.append(Text(hint).fontWeight(.semibold).foregroundStyle(Theme.accent)) }
        if references, let basis = item.basis { words.append(Text(basis)) }
        return words
    }
}

// MARK: - Formatting

enum CoachFormat {
    /// "Legs — Squat & Hinge": the plans' names without the words that all of them begin with.
    static func title(_ text: String?) -> String? {
        guard let text = text?.replacingOccurrences(of: "Daily Lift: ", with: ""), !text.isEmpty else { return nil }
        return text
    }

    /// The muscles a Daily Lift is for, from its name, which begins with the kind of day: "Push — Chest, Shoulders & Triceps".
    static func muscles(of title: String?) -> [String] {
        let words = (title ?? "").lowercased().split { !$0.isLetter }.map(String.init)
        return DailyLiftOptions.fallback.dayTypes.filter { words.contains($0.type) }.flatMap(\.muscleGroups)
    }

    /// "Today", "Yesterday", "Tue, Dec 8" for the trainer's day "2026-12-08".
    static func day(_ text: String?) -> String? {
        guard let text, let date = GymFormat.day(text) else { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    /// "4 blocks", "1 movement".
    static func count(_ number: Int, _ noun: String) -> String { "\(number) \(noun)\(number == 1 ? "" : "s")" }

    /// The plan's minutes are the person's own pace; the Tonal shows its own: "66 min at your pace, 58 min on the Tonal."
    static func pace(_ plan: CoachPlan) -> String? {
        guard !plan.isGym, let minutes = plan.minutes, minutes > 0, let trainer = plan.trainerMinutes, trainer > 0, trainer != minutes else { return nil }
        return "\(minutes) min at your pace, \(trainer) min on the Tonal."
    }

    /// A figure of a finished workout with its change against the last one like it: "60", "min · +5".
    static func stat(_ now: Int?, _ before: Int?, _ label: String, _ spoken: String) -> Gym.Stat? {
        guard let now, now > 0 else { return nil }
        guard let before, before > 0 else { return .init(value: "\(now)", label: label, spoken: count(now, spoken)) }
        let change = now - before
        return .init(value: "\(now)", label: label + (change == 0 ? "" : " · \(change > 0 ? "+" : "−")\(abs(change))"),
                     spoken: count(now, spoken) + ", " + (change == 0 ? "the same as last time" : "\(abs(change)) \(change > 0 ? "more" : "fewer") than last time"))
    }

    /// "8% more than Push on Fri, Dec 4", "As much as Push yesterday": which workout the pounds and the changes are against.
    static func against(_ before: CoachWorkoutFigures, pounds: Double) -> String? {
        guard let day = day(before.date) else { return nil }
        let than = (title(before.title) ?? "the last one like it") + (["Today", "Yesterday"].contains(day) ? " " + day.lowercased() : " on " + day)
        guard let volume = before.volumeLb, volume > 0 else { return "After " + than }
        let percent = Int(((pounds - volume) / volume * 100).rounded())
        return percent == 0 ? "As much as " + than : "\(abs(percent))% \(percent > 0 ? "more" : "less") than " + than
    }

    /// A standout's sign, color and what VoiceOver says: heavier green, faded amber, lighter orange, held grey.
    static func symbol(_ kind: CoachStandout.Kind?) -> String {
        switch kind {
        case .up: return "arrow.up.circle.fill"
        case .faded: return "arrow.down.right.circle.fill"
        case .down: return "arrow.down.circle.fill"
        case .held: return "equal.circle.fill"
        case nil: return "circle.fill"
        }
    }
    static func color(_ kind: CoachStandout.Kind?) -> Color {
        switch kind {
        case .up: return Theme.connected
        case .faded: return Theme.amber
        case .down: return Theme.amberDeep
        case .held, nil: return Theme.secondary
        }
    }
    static func word(_ kind: CoachStandout.Kind?) -> String {
        switch kind {
        case .up: return "Up"
        case .faded: return "Faded"
        case .down: return "Down"
        case .held: return "Held"
        case nil: return ""
        }
    }

    /// Over what was said some time later: "Today 9:15 AM", "Yesterday 6:40 PM", "Dec 8, 7:10 AM".
    static func stamp(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened), calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today " + time }
        if calendar.isDateInYesterday(date) { return "Yesterday " + time }
        return "\(date.formatted(.dateTime.month(.abbreviated).day())), \(time)"
    }

    /// "Leaving out: lunges", "More of: rows, pull-ups": what the planner does with a note.
    static func noteTerms(_ note: CoachPlanningNote) -> [String] {
        var lines: [String] = []
        if !note.avoid.isEmpty { lines.append("Leaving out: " + note.avoid.joined(separator: ", ")) }
        if !note.prefer.isEmpty { lines.append("More of: " + note.prefer.joined(separator: ", ")) }
        return lines
    }

    /// "Until Dec 17" for a note's last day ("2026-12-17"); "Until today", "Until tomorrow".
    static func until(_ day: String?) -> String? {
        guard let day, let date = GymFormat.day(day) else { return nil }
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Until today" }
        if calendar.isDateInTomorrow(date) { return "Until tomorrow" }
        return "Until " + date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// "4 s", "1 min 5 s".
    static func elapsed(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds))
        return whole < 60 ? "\(whole) s" : "\(whole / 60) min \(whole % 60) s"
    }
}
