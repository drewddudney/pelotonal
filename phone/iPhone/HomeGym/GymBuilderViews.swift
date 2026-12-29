import SwiftUI
import RideCore

// MARK: - The library

/// Every workout saved for the Tonal, as pictures: what Lift's shelf leads to. "+" builds another one, as on Lift.
struct CustomWorkoutsView: View {
    @ObservedObject var gym: HomeGymStore
    let space: Namespace.ID
    let build: () -> Void
    @State private var search = Demo.value("demoSearch") ?? ""
    @State private var region = "All"
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let regions = ["All"] + Set(gym.workouts.compactMap { GymFormat.area($0.targetArea) }).sorted()
        let shown = gym.workouts.filter { workout in
            (region == "All" || GymFormat.area(workout.targetArea) == region)
                && (search.isEmpty || workout.title.localizedCaseInsensitiveContains(search) || (workout.targetArea ?? "").localizedCaseInsensitiveContains(search))
        }
        ScrollView {
            Gym.Column(spacing: 24) {
                if regions.count > 2 { RegionSwitch(regions: regions, region: $region) }
                if gym.workouts.isEmpty {
                    Gym.Notice(title: "No Custom Workouts", detail: gym.profile?.canWrite == true ? "Tap + to build your first Tonal workout." : nil, mark: .lift)
                } else if shown.isEmpty {
                    NothingMatches(title: "No Matching Workouts", search: $search, region: $region)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 280 : 158), spacing: 14, alignment: .top)], alignment: .leading, spacing: 26) {
                    ForEach(shown) { workout in
                        let card = "library-" + workout.id
                        NavigationLink(value: RouteFromPicture(route: .custom(workout), picture: card)) { SavedCard(workout: workout, client: gym.client, card: card, space: space) }
                            .buttonStyle(.pressable)
                    }
                }
            }
        }
        .defaultScrollAnchor(Demo.anchor)
        .background(Theme.background)
        .longTitle("Custom Workouts")
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .automatic), prompt: "Workout or body part")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(action: build) { Image(systemName: "plus") }
                    .tint(Theme.text)
                    .disabled(gym.profile?.canWrite != true)
                    .accessibilityLabel("Build a workout")
            }
        }
        .refreshable { await gym.reloadCustoms() }
    }
}

private struct SavedCard: View {
    let workout: GymCustomWorkout
    let client: HomeGymClient?
    let card: String
    let space: Namespace.ID

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Theme.card.aspectRatio(16 / 9, contentMode: .fit)
                .overlay { SavedPicture(workout: workout, client: client) }
                .clipShape(.rect(cornerRadius: 16, style: .continuous))
                .zoomSource(card, in: space, corner: 16)
                .accessibilityHidden(true)
                .padding(.bottom, 8)
            Text(workout.title).font(.subheadline.weight(.semibold)).foregroundStyle(Theme.text)
            if !workout.facts.isEmpty { Text(workout.facts).font(.footnote).foregroundStyle(Theme.secondary) }
            if let done = workout.lastDone { Text(done).font(.footnote).foregroundStyle(Theme.secondary) }
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

private extension GymCustomWorkout {
    /// "Last done Oct 18", with the year when it isn't this one.
    var lastDone: String? {
        guard let date = lastCompletedAt else { return completed ? "Done before" : nil }
        let style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        return "Last done " + date.formatted(Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? style : style.year())
    }
}

// MARK: - One workout

/// One saved workout as the Tonal will run it: its picture, then block by block the athletes, their reps or time, rest and
/// modes. The phone can't start it.
struct CustomWorkoutView: View {
    @ObservedObject var gym: HomeGymStore
    let workout: GymCustomWorkout
    @Environment(\.dismiss) private var dismiss
    @State private var detail: GymCustomWorkoutDetail?
    @State private var failure: String?
    @State private var refusal: String?
    @State private var confirmDelete = false
    @State private var movement: MovementLink?
    /// Its picture shows athletes. Otherwise the figure stands there already. Nil until the picture is there.
    @State private var pictured: Bool?

    var body: some View {
        ScrollView {
            Gym.Column {
                VStack(alignment: .leading, spacing: 10) {
                    Stage(height: 240) {
                        Gym.WorkoutPicture(asset: workout.assetId, client: gym.client, muscles: [workout.targetArea ?? "FULL BODY"], size: CGSize(width: 402, height: 240))
                    }
                    title
                }
                if let detail {
                    ForEach(Array(detail.blocks.enumerated()), id: \.offset) { index, block in blockView(block, number: block.number ?? index + 1) }
                    actions(detail)
                } else if let failure {
                    Gym.Notice(title: "Couldn’t Load the Workout", detail: failure, retry: { Task { await load() } })
                } else {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 30)
                }
            }
        }
        .defaultScrollAnchor(Demo.anchor)
        .background(Theme.background)
        .navigationTitle(workout.title)
        .navigationBarTitleDisplayMode(.inline)
        .opensMovement($movement, gym: gym)
        .task { if detail == nil { await load() } }
        .task { await gym.loadCatalog() }
        .task {
            guard pictured == nil, let asset = workout.assetId else { return }
            let small = CGSize(width: 240, height: 135)
            let data = try? await gym.client?.assetData(asset, width: Int(small.width), height: Int(small.height))
            pictured = await Task.detached { data.flatMap { GymPictures.workout($0, pixels: small) }?.kind == .filling }.value
        }
    }

    @ViewBuilder private var title: some View {
        let items = detail?.blocks.flatMap(\.items) ?? []
        let count = items.isEmpty ? "" : "\(items.count) movement\(items.count == 1 ? "" : "s")"
        NameWithMuscles(name: workout.title,
                        lines: [[workout.facts, count].filter { !$0.isEmpty }.joined(separator: " · "),
                                [workout.madeHere ? "Built in Pelotonal" : nil, workout.lastDone].compactMap { $0 }.joined(separator: " · ")],
                        muscles: muscles(items))
        if let description = detail?.description, !description.isEmpty {
            Text(description).font(.body).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func muscles(_ items: [GymBlockItem]) -> [String]? {
        if workout.assetId == nil || pictured == false || failure != nil || gym.catalogError != nil { return [] }
        return pictured == nil || detail == nil || gym.catalog.ordered.isEmpty ? nil : items.flatMap { gym.catalog.byID[$0.movementId]?.muscleGroups ?? [] }
    }

    private func blockView(_ block: GymBlock, number: Int) -> some View {
        VStack(alignment: .leading, spacing: Gym.close) {
            BlockHeading(number: number, sets: block.rounds)
            if block.items.isEmpty { Text("No movements listed.").font(.subheadline).foregroundStyle(Theme.secondary) }
            ForEach(Array(block.items.enumerated()), id: \.offset) { index, item in
                let known = gym.catalog.byID[item.movementId], name = item.name ?? known?.name ?? "Movement"
                Button { movement = MovementLink(id: item.movementId, name: name) } label: {
                    MovementLine(name: name, asset: known?.imageAssetId, client: gym.client, words: [Text(line(item, rounds: block.rounds))],
                                 rule: index < block.items.count - 1) { Theme.Chevron() }
                }
                .buttonStyle(.row)
            }
        }
    }

    @ViewBuilder private func actions(_ detail: GymCustomWorkoutDetail) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Gym.Mark(.lift, size: 20)
                Text("Start it on the Tonal, in the Custom tab.")
            }
            .font(.footnote).foregroundStyle(Theme.secondary)
            if gym.friends?.on == true { ShareWorkoutButton(gym: gym, workout: workout) }
            if detail.madeHere && gym.profile?.canWrite == true {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Remove from the Tonal", systemImage: "trash").foregroundStyle(Theme.red)
                }
                .buttonStyle(.pill)
                .confirmationDialog("Remove “\(workout.title)” from \(gym.profile.map { "\($0.name)’s" } ?? "the") Custom tab?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Remove", role: .destructive) {
                        Task {
                            do { try await gym.delete(workout); dismiss() } catch { refusal = (error as? HomeGymError)?.changeWords ?? error.localizedDescription }
                        }
                    }
                }
                if let refusal { Text(refusal).font(.footnote).foregroundStyle(Theme.red).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }

    /// "4 × 8 reps · Eccentric · 45 sec rest", as on the Tonal.
    private func line(_ item: GymBlockItem, rounds: Int) -> String {
        var parts = ["\(rounds) × " + (item.reps.map { "\($0) reps" } ?? item.seconds.map { "\($0) sec" } ?? "—")]
        parts += [item.warmUp ? "Warm-up" : nil, item.eccentric ? "Eccentric" : nil, item.chains ? "Chains" : nil,
                  item.burnout ? "Burnout" : nil, item.spotter ? "Spotter" : nil, item.dropSet ? "Drop set" : nil].compactMap { $0 }
        if item.restSec > 0 { parts.append("\(item.restSec) sec rest") }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        guard gym.client != nil else { return }
        do { detail = try await gym.ask { try await $0.customWorkout(profile: gym.profileKey, id: workout.workoutId) }; failure = nil }
        catch { failure = error.localizedDescription }
    }
}

// MARK: - Builder

/// Build a custom workout: name it, add blocks of movements from the Tonal's catalog, set rounds, reps or time, rest
/// and modes, then save it to the shown profile's Custom tab on the Tonal. The figure on top fills with what it trains.
struct WorkoutBuilderView: View {
    @ObservedObject var gym: HomeGymStore
    @Environment(\.dismiss) private var dismiss
    @State private var draft = GymWorkoutDraft()
    @State private var picking: UUID?
    @State private var saving = false
    @State private var saved: GymCreated?
    @State private var failure: String?

    /// Leaving would lose something.
    private var begun: Bool { saved == nil && (!draft.title.isEmpty || draft.blocks.contains { !$0.items.isEmpty }) }
    private var muscles: [String] { draft.blocks.flatMap(\.items).flatMap { gym.catalog.byID[$0.movementId]?.muscleGroups ?? [] } }

    var body: some View {
        NavigationStack {
            Group {
                if let saved { done(saved) } else { form }
            }
            .navigationTitle(saved == nil ? "Build a Workout" : "Saved")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if saved == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.tint(Theme.text) }
                    ToolbarItem(placement: .confirmationAction) {
                        if saving { ProgressView() } else {
                            Button("Save") { Task { await save() } }.disabled(draft.problem != nil).fontWeight(.semibold)
                        }
                    }
                }
            }
            .sheet(item: Binding(get: { picking.map { PickTarget(block: $0) } }, set: { picking = $0?.block })) { target in
                MovementPickerView(gym: gym) { movement in
                    guard let index = draft.blocks.firstIndex(where: { $0.id == target.block }) else { return }
                    draft.blocks[index].items.append(GymWorkoutDraft.Item(movementId: movement.id,
                                                                          reps: movement.countReps ? 10 : nil,
                                                                          seconds: movement.countReps ? nil : 45))
                }
            }
        }
        .interactiveDismissDisabled(begun || saving)
        .sensoryFeedback(.success, trigger: saved != nil)
        .sensoryFeedback(.error, trigger: failure) { _, new in new != nil }
        .task { await gym.loadCatalog(); fillDemo() }
    }

    private struct PickTarget: Identifiable { let block: UUID; var id: UUID { block } }

    private var form: some View {
        ScrollViewReader { proxy in
            Form {
                Section {
                    Gym.BodyFigure(muscles: muscles).frame(height: 176).frame(maxWidth: .infinity)
                        .animation(.easeOut(duration: 0.3), value: muscles)
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                Section {
                    TextField("Workout name", text: $draft.title).font(.title3.weight(.semibold)).submitLabel(.done)
                    TextField("Notes (optional)", text: Binding(get: { draft.description ?? "" }, set: { draft.description = $0.isEmpty ? nil : $0 }), axis: .vertical)
                        .lineLimit(1...4)
                } footer: {
                    Text("For \(gym.profile?.name ?? "this profile")’s Custom tab on the Tonal")
                }
                ForEach($draft.blocks) { $block in blockSection($block) }
                Section {
                    Button("Add Block", systemImage: "plus.rectangle.on.rectangle") {
                        withAnimation { draft.blocks.append(GymWorkoutDraft.Block(rounds: 3, restSec: draft.blocks.last?.restSec ?? 30)) }
                    }
                    .id("end")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(draft.problem ?? "\(draft.sets) set\(draft.sets == 1 ? "" : "s") on the Tonal")
                        if let failure { Text(failure).foregroundStyle(Theme.red) }
                    }
                }
            }
            .gymForm()
            .listSectionSpacing(.compact)
            .defaultScrollAnchor(Demo.anchor)
            .scrollDismissesKeyboard(.interactively)
            // Save is at the top, the reason it didn't work under the last block.
            .onChange(of: failure) { _, new in
                if new != nil { withAnimation(.snappy) { proxy.scrollTo("end", anchor: .center) } }
            }
        }
    }

    private func blockSection(_ block: Binding<GymWorkoutDraft.Block>) -> some View {
        let number = (draft.blocks.firstIndex { $0.id == block.wrappedValue.id } ?? 0) + 1
        return Section {
            Stepper(value: block.rounds, in: 1...10) {
                LabeledContent("Sets", value: "\(block.wrappedValue.rounds)")
            }
            Stepper(value: block.restSec, in: 0...180, step: 15) {
                LabeledContent("Rest After Each Set", value: block.wrappedValue.restSec == 0 ? "None" : "\(block.wrappedValue.restSec) sec")
            }
            ForEach(block.items) { $item in itemRow($item, in: block) }
            .onDelete { block.wrappedValue.items.remove(atOffsets: $0) }
            .onMove { block.wrappedValue.items.move(fromOffsets: $0, toOffset: $1) }
            Button("Add Movement", systemImage: "plus") { picking = block.wrappedValue.id }
        } header: {
            HStack {
                Text("Block \(number)").font(.headline).foregroundStyle(Theme.text)
                Spacer()
                if draft.blocks.count > 1 {
                    Button(role: .destructive) { withAnimation { draft.blocks.removeAll { $0.id == block.wrappedValue.id } } } label: {
                        Image(systemName: "trash").font(.subheadline).foregroundStyle(Theme.secondary)
                            .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, -10).padding(.trailing, -10)
                    .accessibilityLabel("Remove block \(number)")
                }
            }
            .textCase(nil)
        }
    }

    private func itemRow(_ item: Binding<GymWorkoutDraft.Item>, in block: Binding<GymWorkoutDraft.Block>) -> some View {
        let movement = gym.catalog.byID[item.wrappedValue.movementId]
        let modes = modeNames(item.wrappedValue)
        return HStack(alignment: .top, spacing: 14) {
            MovementTile(asset: movement?.imageAssetId, client: gym.client, size: 60)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .top, spacing: 4) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(movement?.name ?? "Movement").font(.body.weight(.semibold)).foregroundStyle(Theme.text)
                        if !modes.isEmpty { Text(modes.joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.secondary) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    options(item, name: movement?.name ?? "movement", in: block)
                }
                if let seconds = item.wrappedValue.seconds {
                    Stepper(value: Binding(get: { seconds }, set: { item.wrappedValue.seconds = $0 }), in: 5...600, step: 5) {
                        Text("\(seconds) sec").monospacedDigit().foregroundStyle(Theme.secondary)
                    }
                } else {
                    Stepper(value: Binding(get: { item.wrappedValue.reps ?? 10 }, set: { item.wrappedValue.reps = $0 }), in: 1...100) {
                        Text("\(item.wrappedValue.reps ?? 10) reps").monospacedDigit().foregroundStyle(Theme.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func options(_ item: Binding<GymWorkoutDraft.Item>, name: String, in block: Binding<GymWorkoutDraft.Block>) -> some View {
        let timed = item.wrappedValue.seconds != nil, id = item.wrappedValue.id
        let items = block.wrappedValue.items, index = items.firstIndex { $0.id == id } ?? 0
        return Menu {
            // As for a day of the rotation: not everybody finds out that a row can be held and dragged.
            ControlGroup {
                Button { withAnimation { block.wrappedValue.items.swapAt(index, index - 1) } } label: { Label("Move Up", systemImage: "arrow.up") }
                    .disabled(index == 0)
                Button { withAnimation { block.wrappedValue.items.swapAt(index, index + 1) } } label: { Label("Move Down", systemImage: "arrow.down") }
                    .disabled(index >= items.count - 1)
                Button(role: .destructive) { withAnimation { block.wrappedValue.items.removeAll { $0.id == id } } } label: { Label("Remove", systemImage: "trash") }
            }
            Section {
                Toggle("Warm-up", isOn: flag(item, \.warmUp))
                Toggle("Eccentric", isOn: flag(item, \.eccentric))
                Toggle("Chains", isOn: flag(item, \.chains))
                Toggle("Burnout", isOn: flag(item, \.burnout))
                Toggle("Spotter", isOn: flag(item, \.spotter))
                Toggle("Drop set", isOn: flag(item, \.dropSet))
            }
            // Often more than one is wanted.
            .menuActionDismissBehavior(.disabled)
            Button(timed ? "Count Reps Instead" : "Time It Instead", systemImage: timed ? "number" : "timer") {
                if timed { item.wrappedValue.seconds = nil; item.wrappedValue.reps = 10 }
                else { item.wrappedValue.reps = nil; item.wrappedValue.seconds = 45 }
            }
        } label: {
            Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(Theme.secondary)
                .frame(minWidth: 44, minHeight: 44, alignment: .trailing).contentShape(Rectangle())
        }
        // 44 to touch, in a line of 32.
        .padding(.vertical, -6)
        .menuOrder(.fixed)
        .accessibilityLabel("Options for \(name)")
    }

    private func flag(_ item: Binding<GymWorkoutDraft.Item>, _ key: WritableKeyPath<GymWorkoutDraft.Item, Bool?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue[keyPath: key] ?? false }, set: { item.wrappedValue[keyPath: key] = $0 ? true : nil })
    }

    private func modeNames(_ item: GymWorkoutDraft.Item) -> [String] {
        [item.warmUp == true ? "Warm-up" : nil, item.eccentric == true ? "Eccentric" : nil, item.chains == true ? "Chains" : nil,
         item.burnout == true ? "Burnout" : nil, item.spotter == true ? "Spotter" : nil, item.dropSet == true ? "Drop set" : nil].compactMap { $0 }
    }

    private func done(_ saved: GymCreated) -> some View {
        ScrollView {
            Gym.Column(spacing: 22) {
                Gym.Hero(saved.title, facts: "\(draft.sets) set\(draft.sets == 1 ? "" : "s") · about \(GymFormat.minutes(saved.durationSec))", end: .none) {
                    Gym.WorkoutPicture(asset: nil, client: nil, muscles: muscles)
                }
                Label {
                    Text("It’s in \(gym.profile?.name ?? "the profile")’s Custom tab on the Tonal now.").foregroundStyle(Theme.soft)
                } icon: {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.connected)
                }
                Button("Done") { dismiss() }.buttonStyle(.filledPill)
            }
        }
        .background(Theme.background)
    }

    private func save() async {
        saving = true
        failure = nil
        defer { saving = false }
        do { saved = try await gym.create(draft) } catch { failure = (error as? HomeGymError)?.changeWords ?? error.localizedDescription }
    }

    /// `-demoBuilderSample` fills a two-block workout from the catalog, for simulator screenshots (never saved);
    /// `-demoMovementPicker` opens the picker.
    private func fillDemo() {
        if Demo.flag("-demoMovementPicker") { picking = draft.blocks.first?.id }
        guard Demo.flag("-demoBuilderSample"), draft.title.isEmpty, !gym.catalog.ordered.isEmpty else { return }
        func id(_ name: String) -> String? { gym.catalog.ordered.first { $0.name == name }?.id }
        var first = GymWorkoutDraft.Block(rounds: 3, restSec: 30)
        if let squat = id("Goblet Squat") { var item = GymWorkoutDraft.Item(movementId: squat, reps: 10); item.warmUp = true; first.items.append(item) }
        if let calf = id("Calf Raise") { first.items.append(GymWorkoutDraft.Item(movementId: calf, reps: 14)) }
        var second = GymWorkoutDraft.Block(rounds: 2, restSec: 45)
        if let bench = id("Bar Bench Press") { var item = GymWorkoutDraft.Item(movementId: bench, reps: 8); item.eccentric = true; second.items.append(item) }
        draft = GymWorkoutDraft(title: "Thursday Legs + Press", blocks: [first, second])
    }
}

private extension GymWorkoutDraft {
    /// What a person calls sets. `setCount` and the server's answer have the rests among them, for the Tonal's limit.
    var sets: Int { blocks.reduce(0) { $0 + $1.rounds * $1.items.count } }
}

/// The Tonal's catalog to pick from, athlete by athlete: search by name or muscle, keep to one part of the body. What needs the
/// Tonal comes first.
struct MovementPickerView: View {
    @ObservedObject var gym: HomeGymStore
    let pick: (GymMovement) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var search = Demo.value("demoSearch") ?? ""
    @State private var region = "All"

    var body: some View {
        NavigationStack {
            let shown = gym.catalog.matching(search, region: region)
            ScrollView {
                Gym.Column(spacing: 26) {
                    if gym.catalog.regions.count > 2 { RegionSwitch(regions: gym.catalog.regions, region: $region) }
                    grid("On the Tonal", shown.filter(\.onMachine))
                    grid("Off the Tonal", shown.filter { !$0.onMachine })
                    if let error = gym.catalogError {
                        Gym.Notice(error, retry: { Task { await gym.loadCatalog() } })
                    } else if gym.loadingCatalog {
                        ProgressView("Loading movements…").frame(maxWidth: .infinity).padding(.top, 72)
                    } else if gym.catalog.ordered.isEmpty {
                        Gym.Notice(title: "No Movements Available", mark: .lift, retry: { Task { await gym.loadCatalog() } })
                    } else if shown.isEmpty {
                        NothingMatches(title: "No Matching Movements", search: $search, region: $region)
                    }
                }
            }
            .background(Theme.background)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Movement or muscle")
            .navigationTitle("Add a Movement")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.tint(Theme.text) } }
        }
        .task { await gym.loadCatalog() }
    }

    @ViewBuilder private func grid(_ title: String, _ movements: [GymMovement]) -> some View {
        if !movements.isEmpty {
            VStack(alignment: .leading, spacing: Gym.under) {
                Gym.SectionHeader(title: title)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: type.isAccessibilitySize ? 150 : 104), spacing: 12, alignment: .top)], alignment: .leading, spacing: 20) {
                    ForEach(movements) { movement in
                        Button { pick(movement); dismiss() } label: { card(movement) }.buttonStyle(.pressable)
                    }
                }
            }
        }
    }

    private func card(_ movement: GymMovement) -> some View {
        let large = type.isAccessibilitySize
        return VStack(alignment: .leading, spacing: 1) {
            Theme.card.aspectRatio(1, contentMode: .fit)
                .overlay { Gym.MovementImage(asset: movement.imageAssetId, client: gym.client, size: large ? 150 : 104) }
                .clipShape(.rect(cornerRadius: 18, style: .continuous))
                .padding(.bottom, 7)
            Text(movement.name).font(.footnote.weight(.semibold)).foregroundStyle(Theme.text).lineLimit(large ? nil : 3)
            Text(movement.muscleGroups.prefix(3).joined(separator: " · ").dotted).font(.caption).foregroundStyle(Theme.secondary).lineLimit(large ? nil : 2)
        }
        .multilineTextAlignment(.leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
