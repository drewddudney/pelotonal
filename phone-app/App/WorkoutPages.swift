import GymCore
import SwiftUI

/// Everything on somebody's Custom Workouts page on the trainer.
struct WorkoutList: View {
    @Environment(GymStore.self) private var store
    @State private var isBuilding = false

    var body: some View {
        let workouts = store.lifting.workouts ?? []
        List(workouts) { workout in
            NavigationLink(value: Place.workout(workout)) { WorkoutRow(workout: workout) }.listRowBackground(Color.clear)
        }
        .openList()
        .overlay { if workouts.isEmpty { ContentUnavailableView("No saved workouts", systemImage: "list.bullet.rectangle") } }
        .navigationTitle("Saved workouts")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Build a workout", systemImage: "plus") { isBuilding = true }.disabled(!store.person.canWrite)
            }
        }
        .refreshable { await store.refresh() }
        .sheet(isPresented: $isBuilding) { BuilderView() }
    }
}

struct WorkoutRow: View {
    let workout: GymCustomWorkout
    @Environment(GymStore.self) private var store
    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(workout.title).font(.body.weight(.medium)).lineLimit(2)
                let detail = Words.joined([Words.area(workout.targetArea), workout.lastCompletedAt.map { "last done \(store.calendar.day($0))" }])
                if !detail.isEmpty { Text(detail).font(.footnote).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 4)
            if let time = Words.minutes(workout.durationSec) { Text(time).font(.subheadline.weight(.semibold)).monospacedDigit() }
        }
        .padding(.vertical, 6)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// One saved workout the way the trainer runs it.
struct WorkoutPage: View {
    let workout: GymCustomWorkout
    @Environment(GymStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var isRemoving = false
    @State private var problem: GymError?

    var body: some View {
        let person = store.person.key, id = workout.workoutId
        Page {
            PageTitle(title: workout.title, over: Words.joined([Words.minutes(workout.durationSec), Words.area(workout.targetArea)]))
            Loading("Couldn’t load the workout") { try await $0.customWorkout(person, id: id) } content: { detail in
                VStack(alignment: .leading, spacing: 24) {
                    if let text = detail.description, !text.isEmpty { Text(text).foregroundStyle(.secondary) }
                    ForEach(Array(detail.blocks.enumerated()), id: \.offset) { block($1, number: $1.number ?? $0 + 1) }
                    Label("Start it on the trainer, under Custom Workouts.", systemImage: "dumbbell").font(.footnote).foregroundStyle(.secondary)
                }
            }
            if store.friends?.on == true { ShareWorkoutButton(workout: workout) }
            if workout.madeHere == true, store.person.canWrite {
                Button("Remove from the trainer", systemImage: "trash", role: .destructive) { isRemoving = true }.glass()
                    .confirmationDialog("Remove “\(workout.title)”? What was already lifted stays.", isPresented: $isRemoving, titleVisibility: .visible) {
                        Button("Remove", role: .destructive) {
                            Task { do { try await store.delete(workout); dismiss() } catch { problem = error as? GymError } }
                        }
                    }
                if let problem { Text(problem.localizedDescription).font(.footnote).foregroundStyle(Theme.bad) }
            }
        }
        .navigationTitle("Workout").navigationBarTitleDisplayMode(.inline)
    }

    private func block(_ block: GymBlock, number: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionTitle("Block \(number)", note: Words.count(block.rounds, "round"))
            ForEach(Array(block.items.enumerated()), id: \.offset) { index, item in
                if index > 0 { Divider() }
                HStack(spacing: 12) {
                    MovementPicture(store.movement[item.movementId], size: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name ?? store.movement[item.movementId]?.name ?? "Movement").font(.body.weight(.medium))
                        Text(Words.joined([item.reps.map { Words.count($0, "rep") } ?? item.seconds.map { "\($0) seconds" },
                                           item.restSec.flatMap { $0 > 0 ? "\($0) s rest" : nil }] + item.modes)).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: - Building

/// Makes a workout for the person shown. It never holds a weight: the trainer takes that from what was lifted before.
struct BuilderView: View {
    private struct Target: Identifiable { let id: UUID }
    @Environment(GymStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var draft = WorkoutDraft()
    @State private var adding: Target?
    @State private var isSaving = false
    @State private var made: GymCreated?
    @State private var problem: GymError?

    var body: some View {
        NavigationStack {
            Group { if let made { done(made) } else { form } }
                .navigationTitle(made == nil ? "Build a workout" : "Saved").navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if made == nil {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                        ToolbarItem(placement: .confirmationAction) {
                            if isSaving { ProgressView() } else { Button("Save") { Task { await save() } }.disabled(draft.problem != nil) }
                        }
                    }
                }
                .sheet(item: $adding) { target in
                    MovementPicker { movement in
                        guard let index = draft.blocks.firstIndex(where: { $0.id == target.id }) else { return }
                        draft.blocks[index].items.append(.init(movement))
                    }
                }
        }
        .interactiveDismissDisabled(made == nil && draft.setCount > 0)
        #if DEBUG
        .task {
            if DebugStart.isFilled { draft = DebugStart.draft(store) }
            if DebugStart.isSaved { await save() }
        }
        #endif
    }

    private var form: some View {
        Form {
            Section {
                TextField("Name", text: $draft.title).font(.title3.weight(.medium)).submitLabel(.done)
                TextField("Notes (optional)", text: $draft.notes, axis: .vertical).lineLimit(1...4)
            } footer: {
                Text("For \(store.person.name), under Custom Workouts on the trainer.")
            }
            ForEach($draft.blocks) { $block in
                let number = (draft.blocks.firstIndex { $0.id == block.id } ?? 0) + 1
                Section {
                    Stepper(Words.count(block.rounds, "round"), value: $block.rounds, in: WorkoutDraft.rounds)
                    Stepper(block.restSec == 0 ? "No rest" : "\(block.restSec) s rest after each set", value: $block.restSec, in: WorkoutDraft.rest, step: 15)
                    ForEach($block.items) { $item in
                        ItemRow(item: $item, movement: store.movement[item.movementId]) { block.items.removeAll { $0.id == item.id } }
                    }
                    .onDelete { block.items.remove(atOffsets: $0) }
                    .onMove { block.items.move(fromOffsets: $0, toOffset: $1) }
                    if block.items.count < WorkoutDraft.mostMovements {
                        Button("Add a movement", systemImage: "plus") { adding = Target(id: block.id) }.foregroundStyle(Theme.accent)
                    }
                } header: {
                    HStack {
                        Text("Block \(number)").font(.headline).foregroundStyle(Color.primary)
                        Spacer()
                        if draft.blocks.count > 1 {
                            Button("Remove block \(number)", systemImage: "trash") { draft.blocks.removeAll { $0.id == block.id } }
                                .labelStyle(.iconOnly).foregroundStyle(.secondary)
                        }
                    }
                    .textCase(nil)
                }
            }
            Section {
                if draft.blocks.count < WorkoutDraft.mostBlocks {
                    Button("Add a block", systemImage: "plus.rectangle.on.rectangle") {
                        draft.blocks.append(.init(restSec: draft.blocks.last?.restSec ?? 30))
                    }
                    .foregroundStyle(Theme.accent)
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    Text(draft.problem ?? "\(Words.count(draft.setCount, "set")) in all. The trainer chooses the weights from what was lifted before.")
                    if let problem { Text(problem.localizedDescription).foregroundStyle(Theme.bad) }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func done(_ made: GymCreated) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "checkmark").font(.title2.bold()).foregroundStyle(.black).frame(width: 54, height: 54).background(Theme.amber, in: .circle)
            Text(made.title).font(.title2.bold())
            Text(Words.joined([Words.count(draft.setCount, "set"), Words.minutes(made.durationSec).map { "about \($0)" }])).foregroundStyle(.secondary)
            Text("It’s on the trainer now, under Custom Workouts of \(store.person.name).")
            Button("Done") { dismiss() }.glass(prominent: true).padding(.top, 8)
            Spacer()
        }
        .padding(24).frame(maxWidth: .infinity, alignment: .leading).background(Theme.page)
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        do { made = try await store.create(draft); problem = nil } catch { problem = error as? GymError }
    }
}

private struct ItemRow: View {
    @Binding var item: WorkoutDraft.Item
    let movement: GymMovement?
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                MovementPicture(movement, size: 40)
                Text(movement?.name ?? "Movement").font(.body.weight(.medium)).lineLimit(2)
                Spacer(minLength: 4)
                Menu {
                    ForEach(LiftMode.allCases.filter { movement?.allows($0) == true }, id: \.self) { mode in
                        Toggle(mode.title, isOn: Binding { item.modes.contains(mode) } set: { item.set(mode, $0) })
                    }
                    Divider()
                    switch item.amount {
                    case .reps: Button("Go by time", systemImage: "timer") { item.amount = .seconds(45) }
                    case .seconds: if movement?.countReps == true { Button("Count reps", systemImage: "repeat") { item.amount = .reps(10) } }
                    }
                    Button("Remove", systemImage: "trash", role: .destructive, action: remove)
                } label: {
                    Image(systemName: "ellipsis").font(.body.weight(.semibold)).foregroundStyle(.secondary).frame(width: 40, height: 40).contentShape(.rect)
                }
                .accessibilityLabel("Options for \(movement?.name ?? "this movement")")
            }
            switch item.amount {
            case .reps(let reps): Stepper(Words.count(reps, "rep"), value: Binding { reps } set: { item.amount = .reps($0) }, in: WorkoutDraft.reps)
            case .seconds(let seconds): Stepper("\(seconds) seconds", value: Binding { seconds } set: { item.amount = .seconds($0) }, in: WorkoutDraft.seconds, step: 5)
            }
            if !item.modes.isEmpty {
                Text(LiftMode.allCases.filter(item.modes.contains).map(\.title).joined(separator: " · ")).font(.footnote).foregroundStyle(Theme.accent)
            }
        }
        .buttonStyle(.borderless)
    }
}

struct MovementPicker: View {
    let pick: (GymMovement) -> Void
    @Environment(GymStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var search = MovementSearch()

    var body: some View {
        let all = store.movements.filter(\.isPlannable)
        let shown = all.filter { search.finds($0.name, $0.muscleGroups, $0.bodyRegion) }
        NavigationStack {
            List {
                RegionPicker(search: $search, regions: all.map(\.bodyRegion))
                ForEach(shown) { movement in
                    Button { pick(movement); dismiss() } label: {
                        HStack(spacing: 12) {
                            MovementPicture(movement, size: 48)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(movement.name).font(.body.weight(.medium))
                                Text(Words.joined([movement.muscleGroups.prefix(3).joined(separator: ", "), movement.onMachine ? nil : "without the trainer"]))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain).listRowBackground(Color.clear)
                }
            }
            .openList()
            .overlay {
                if all.isEmpty { ContentUnavailableView("No movements yet", systemImage: "dumbbell", description: Text(store.error?.localizedDescription ?? "Try again in a moment.")) }
                else if shown.isEmpty { NothingFound(search: $search) }
            }
            .searchable(text: $search.text, placement: .navigationBarDrawer(displayMode: .always), prompt: "Movement or muscle")
            .navigationTitle("Add a movement")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
