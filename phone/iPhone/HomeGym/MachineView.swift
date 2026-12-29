import SwiftUI
import RideCore

/// One machine of the gym: its drawing, its name, how it is, and the way to connect it. While it waits for a code, that is
/// all the page is about.
struct MachineView: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var cloud: HouseholdCloud
    @ObservedObject var list: MachineList
    /// Its id: the machine itself changes while the page is open.
    let machine: String
    @Environment(ArcadeController.self) private var arcade
    @Environment(\.dismiss) private var dismiss
    @State private var naming: MyGym.Machine?
    @State private var removing: MyGym.Machine?
    /// As it was when it was asked about: the page looks like it until it has closed.
    @State private var leaving: MyGym.Machine?
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        let state = list.shown(gym, cloud)
        let shown = state.machine(machine) ?? leaving, code = list.code.flatMap { $0.machine == shown?.id ? $0 : nil }
        ScrollView {
            Gym.Column(spacing: 26) {
                if let shown {
                    let kind = state.kind(shown.kind)
                    Gym.MachineArt(kind: kind)
                    if let code {
                        MachineCodeView(gym: gym, list: list, code: code, machine: shown, kind: kind) { list.forgetCode() }
                            .transition(.opacity)
                    } else {
                        about(shown, kind, state).transition(.opacity)
                    }
                } else if list.state != nil {
                    Gym.Notice(title: "Not in Your Gym", detail: "This machine was removed.", mark: .other)
                } else if let problem = list.problem {
                    // Without the gym nobody can tell whether it is still there.
                    Gym.Notice(problem, mark: .other) { Task { await list.load(gym) } }
                } else {
                    ProgressView().tint(Theme.secondary).frame(maxWidth: .infinity).padding(.vertical, 64)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: list.code)
        }
        .background(Theme.background)
        .navigationTitle(code == nil ? shown?.name ?? "" : "")
        .navigationBarTitleDisplayMode(.inline)
        // The digits and what to do with them on one screen, and nothing else to press.
        .toolbar(code == nil ? .automatic : .hidden, for: .tabBar)
        .sheet(item: $naming) { machine in MachineNameSheet(gym: gym, list: list, machine: machine) }
        .refreshable { await list.load(gym) }
        // What became of a code while its page was closed is on the machine's line.
        .onAppear { if list.fate != .open { list.forgetCode() } }
        .task {
            guard Demo.flag("-demoNewCode") else { return }
            for _ in 0..<40 where list.state == nil { try? await Task.sleep(for: .milliseconds(250)) }
            newCode(machine)
        }
    }

    @ViewBuilder private func about(_ shown: MyGym.Machine, _ kind: MyGym.Kind?, _ state: MyGym) -> some View {
        VStack(spacing: 5) {
            Text(shown.name).font(.title.bold()).multilineTextAlignment(.center).titleWhenGone(shown.name)
                .accessibilityAddTraits(.isHeader)
            // Whoever may change it finds the room in its row.
            if let room = shown.room, !room.isEmpty, !state.canChange { Text(room).font(.footnote).foregroundStyle(Theme.secondary) }
            if !shown.line.isEmpty { MachineLine(line: shown.line, lit: shown.isThere).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
        if shown.state == .new, state.canChange, kind?.takesCode == true {
            Button { newCode(shown.id) } label: { Text(shown.codeTitle).frame(maxWidth: .infinity) }.buttonStyle(.filledPill).disabled(working)
        }
        if shown.state == .hand, let steps = kind?.steps, !steps.isEmpty { Steps(steps: steps) }
        VStack(spacing: 0) {
            if kind?.key == "peloton-bike" {
                Button(action: arcade.openController) { Gym.Row(.sign(.games), "Bike Controller", rule: state.canChange) }.buttonStyle(.row)
            }
            if kind?.connect.contains("backend") == true {
                NavigationLink(value: ProfileView.Route.server) { Gym.Row(.sign(.server), "Gym Server", rule: state.canChange) }.buttonStyle(.row)
            }
            if state.canChange {
                let codes = kind?.takesCode == true && shown.state != .new, removes = shown.canRemove == true
                Button { naming = shown } label: { Gym.Row(.symbol("pencil"), "Name and Room", words: shown.room, rule: codes || removes) }.buttonStyle(.row)
                if codes {
                    Button { newCode(shown.id) } label: { Gym.Row(.sign(.key), shown.codeTitle, chevron: false, rule: removes, busy: working) }
                        .buttonStyle(.row).disabled(working)
                }
                if removes {
                    Button { removing = shown; leaving = shown } label: { RemoveRow() }.buttonStyle(.row)
                        .modifier(RemoveMachine(gym: gym, list: list, machine: $removing) { refusal in
                            if let refusal { problem = refusal } else { dismiss() }
                        })
                }
            }
        }
        if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.secondary) }
        if let app = shown.app, !app.isEmpty {
            Text("Version \(app)").font(.footnote).foregroundStyle(Theme.secondary).frame(maxWidth: .infinity)
        }
    }

    private struct RemoveRow: View {
        @RowScale private var scale
        var body: some View {
            HStack(spacing: 14) {
                Image(systemName: "trash").font(.system(size: 20 * scale, weight: .medium)).frame(width: 28 * scale).accessibilityHidden(true)
                Text("Remove Machine").frame(maxWidth: .infinity, alignment: .leading)
            }
            .foregroundStyle(Theme.red)
            .frame(minHeight: 52).contentShape(Rectangle())
        }
    }

    private func newCode(_ machine: String) {
        guard !working else { return }
        working = true
        problem = nil
        Task {
            do { try await list.change(.newCode(machine: machine), gym) } catch { problem = MachineList.words(error) }
            working = false
        }
    }
}

// MARK: - The code

/// The eight digits a machine wants to hear, large enough to read from in front of it. When it has come in, or when the
/// digits are no longer good, the page says so by itself.
struct MachineCodeView: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var list: MachineList
    let code: MachineCode
    let machine: MyGym.Machine
    let kind: MyGym.Kind?
    /// It is connected, and that has been read.
    let done: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var size: CGFloat = 64
    @State private var working = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 24) {
            stage
            if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.3), value: list.fate)
        .sensoryFeedback(trigger: list.fate) { _, new in Self.feedback(new) }
        // The iPhone lies on the machine while somebody types. Once the digits are used or too old it may sleep again.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = waiting }
        .onChange(of: waiting) { _, waiting in UIApplication.shared.isIdleTimerDisabled = waiting }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var waiting: Bool { (list.fate ?? .open) == .open }

    @ViewBuilder private var stage: some View {
        switch list.fate ?? .open {
        case .open: open.transition(.opacity)
        case .connected: connected.transition(.opacity)
        case .used: again("This code has been used", "If \(machine.name) still asks for a code, get a new one.")
        case .gone, .removed: again("This code no longer works", "Get a new one when you stand in front of \(machine.name).")
        case .expired: again("This code has expired", "Get a new one when you stand in front of \(machine.name).")
        }
    }

    private static func feedback(_ fate: MachineCode.Fate?) -> SensoryFeedback? {
        switch fate {
        case .connected: return .success
        case .used, .gone, .removed, .expired: return .warning
        case .open, nil: return nil
        }
    }

    @ViewBuilder private var connected: some View {
        VStack(spacing: 22) {
            ConnectedTick()
            words("\(machine.name) is connected", "What you do on it shows up here.")
        }
        Button(action: done) { Text("Done").frame(maxWidth: .infinity) }.buttonStyle(.filledPill)
    }

    @ViewBuilder private var open: some View {
        VStack(spacing: 8) {
            Text("Connect \(machine.name)").font(.title2.bold()).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
            Text(MyGym.spaced(code.digits)).font(.system(size: size, weight: .bold))
                .lineLimit(1).minimumScaleFactor(0.4)
                .accessibilityLabel("Code " + code.digits.map(String.init).joined(separator: " "))
            TimelineView(.periodic(from: .now, by: 1)) { now in
                HStack(spacing: 14) {
                    Gym.Meter(fraction: code.share(at: now.date), color: Theme.accent)
                    Text("\(code.left(at: now.date)) left").font(.footnote).monospacedDigit().foregroundStyle(Theme.secondary)
                }
                .accessibilityElement(children: .combine)
            }
        }
        if let address = code.address { MachineAddress(address: address, check: code.check, machine: machine.name) }
        Steps(steps: kind?.steps.isEmpty == false ? kind?.steps ?? [] : ["Type this code on \(machine.name)."])
        HStack(spacing: 8) {
            ProgressView().controlSize(.small).tint(Theme.secondary)
            Text(list.problem == nil ? "Waiting for \(machine.name)" : list.problem?.title ?? "")
        }
        .font(.subheadline).foregroundStyle(Theme.secondary)
        Button("Cancel Code") { change(.cancelCode(pairing: code.pairing)) }.buttonStyle(.pill).disabled(working)
    }

    @ViewBuilder private func again(_ title: String, _ line: String) -> some View {
        words(title, line).transition(.opacity)
        VStack(spacing: 12) {
            Button { change(.newCode(machine: machine.id)) } label: { Text("New Code").frame(maxWidth: .infinity) }.buttonStyle(.filledPill)
            Button(action: done) { Text("Not Now").frame(maxWidth: .infinity) }.buttonStyle(.pill)
        }
        .disabled(working)
    }

    private func words(_ title: String, _ line: String) -> some View {
        VStack(spacing: 6) {
            Text(title).font(.title.bold()).accessibilityAddTraits(.isHeader)
            Text(line).font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func change(_ action: MyGym.Action) {
        guard !working else { return }
        working = true
        problem = nil
        Task {
            do { try await list.change(action, gym) } catch { problem = MachineList.words(error) }
            working = false
        }
    }
}

/// What else the machine asks for: the server's address and, for a server with a certificate of its own, the number both show.
private struct MachineAddress: View {
    let address: String
    let check: String?
    let machine: String
    @Environment(\.dynamicTypeSize) private var type

    var body: some View {
        let sides = type >= .xxLarge ? AnyLayout(VStackLayout(alignment: .leading, spacing: 14)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        VStack(alignment: .leading, spacing: 12) {
            sides {
                part("Address", address.replacing("https://", with: ""), copy: address, spoken: address)
                if let check { part("Check number", check, copy: check, spoken: check.map(String.init).joined(separator: " ")) }
            }
            if check != nil {
                Text("\(machine) shows a check number, too. Go on only if it’s the same.").font(.footnote).foregroundStyle(Theme.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func part(_ title: String, _ value: String, copy: String, spoken: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.footnote).foregroundStyle(Theme.secondary)
            Text(value).font(.headline).monospacedDigit().foregroundStyle(Theme.text)
                .lineLimit(type.isAccessibilitySize ? 3 : 1).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .contextMenu { Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = copy } }
        .accessibilityElement(children: .ignore).accessibilityLabel("\(title), \(spoken)")
    }
}

/// A machine has come in: a tick on the person's color, drawn once.
private struct ConnectedTick: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var there = false
    var body: some View {
        Image(systemName: "checkmark").font(.system(size: 34, weight: .bold)).foregroundStyle(Theme.onAccent)
            .frame(width: 88, height: 88).background(Theme.accent, in: .circle)
            .scaleEffect(there || reduceMotion ? 1 : 0.5).opacity(there ? 1 : 0)
            .animation(Motion.choose(.spring(response: 0.45, dampingFraction: 0.62), reduce: reduceMotion), value: there)
            .onAppear { there = true }
            .accessibilityHidden(true)
    }
}

/// What to do, one thing after the other.
private struct Steps: View {
    let steps: [String]
    @RowScale private var scale
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                HStack(spacing: 14) {
                    if steps.count > 1 {
                        Text("\(index + 1)").font(.system(size: 14 * scale, weight: .semibold)).foregroundStyle(Theme.text)
                            .frame(width: 30 * scale, height: 30 * scale).background(Theme.card, in: .circle)
                    }
                    Text(step).foregroundStyle(Theme.soft).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: steps.count > 1 ? .leading : .center)
    }
}

// MARK: - Adding, naming, removing

/// "Add a Machine": every kind the server knows, as its drawing. Then what it is called, and the code it wants.
/// (`-demoAdd [KIND]` opens it in the Preview app, `-demoAddNow` adds that kind.)
struct AddMachineSheet: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var list: MachineList
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var type
    @State private var path: [String] = []
    @Namespace private var space

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: type.isAccessibilitySize ? 1 : 2), spacing: 22) {
                    ForEach((list.state?.kinds ?? []).filter { $0.canAdd != false }) { kind in
                        NavigationLink(value: kind.key) {
                            VStack(alignment: .leading, spacing: 10) {
                                Gym.MachineArt(kind: kind, corner: 20).zoomSource(kind.key, in: space, corner: 20)
                                Text(kind.name).font(.body.weight(.semibold)).foregroundStyle(Theme.text).multilineTextAlignment(.leading)
                            }
                            .accessibilityElement(children: .combine)
                        }
                        .buttonStyle(.pressable)
                    }
                }
                .padding(.horizontal, Gym.margin).padding(.top, 8).padding(.bottom, 32)
                .readableColumn()
            }
            .background(Theme.background)
            .longTitle("Add a Machine")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.tint(Theme.text) } }
            .navigationDestination(for: String.self) { key in
                if let kind = list.state?.kind(key) { AddKindView(gym: gym, list: list, kind: kind) { dismiss() }.zoomTarget(key, in: space) }
            }
        }
        .onAppear { if let kind = Demo.value("demoAdd"), list.state?.kind(kind) != nil { path = [kind] } }
    }
}

/// One kind of machine on its way into the gym.
private struct AddKindView: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var list: MachineList
    let kind: MyGym.Kind
    let close: () -> Void
    @State private var name = ""
    @State private var room = ""
    /// The machine, once it is one.
    @State private var added: String?
    /// The gym's machines before the first try to add this one.
    @State private var before: Set<String>?
    /// It's not the one the gym has already, or it is.
    @State private var another = false
    @State private var reconnecting = false
    @State private var working = false
    @State private var problem: String?

    /// One of this kind that was disconnected, or whose app was put on anew, is still in the gym with everything it has
    /// recorded. Added again, it would stand there twice. Its state doesn't tell: it is "On now" for ten minutes more.
    private var here: [MyGym.Machine] {
        kind.takesCode ? (list.state?.machines ?? []).filter { $0.kind == kind.key } : []
    }

    var body: some View {
        let machine = added.flatMap { id in list.state?.machines.first { $0.id == id } }
        ScrollView {
            Gym.Column(spacing: 26) {
                Gym.MachineArt(kind: kind)
                if let machine {
                    if let code = list.code, code.machine == machine.id {
                        MachineCodeView(gym: gym, list: list, code: code, machine: machine, kind: kind, done: close).transition(.opacity)
                    } else {
                        finished(machine).transition(.opacity)
                    }
                } else if !another, !here.isEmpty {
                    known(here).transition(.opacity)
                } else {
                    form.transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: added)
            .animation(.easeInOut(duration: 0.25), value: another)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.background)
        .navigationTitle(machine == nil ? kind.name : "")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(machine != nil)
        .toolbar {
            if machine != nil { ToolbarItem(placement: .cancellationAction) { Gym.CloseSign(action: close) } }
        }
        .onDisappear { if list.fate != .open { list.forgetCode() } }
        .task {
            guard Demo.flag("-demoAddNow") else { return }
            try? await Task.sleep(for: .seconds(1))
            add()
        }
    }

    @ViewBuilder private func known(_ machines: [MyGym.Machine]) -> some View {
        VStack(spacing: 6) {
            Text(machines.count == 1 ? "\(machines[0].name) is already here" : "\(machines.count) are already here")
                .font(.title2.bold()).accessibilityAddTraits(.isHeader)
            Text("If it’s the same one, a new code connects it again.").font(.subheadline).foregroundStyle(Theme.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        VStack(spacing: 12) {
            ForEach(machines) { machine in
                Button { connectAgain(machine) } label: {
                    Text(machines.count == 1 ? machine.codeTitle : [machine.codeTitle, machine.name, machine.room ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.filledPill).disabled(working)
            }
            Button { another = true } label: { Text("Add Another One").frame(maxWidth: .infinity) }.buttonStyle(.pill).disabled(working)
            if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var form: some View {
        VStack(spacing: 18) {
            GymField(title: "Name", prompt: kind.name, text: $name)
            GymField(title: "Room", prompt: "Optional", text: $room)
        }
        VStack(spacing: 12) {
            Button(action: add) {
                HStack(spacing: 8) {
                    if working { ProgressView().controlSize(.small).tint(Theme.onAccent) }
                    Text("Add Machine")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.filledPill).disabled(working)
            if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.secondary).multilineTextAlignment(.center) }
        }
        .frame(maxWidth: .infinity)
    }

    /// One without a program of its own is in the gym at once. One whose code was dropped waits there for the next.
    @ViewBuilder private func finished(_ machine: MyGym.Machine) -> some View {
        VStack(spacing: 6) {
            Text(reconnecting ? machine.name : "\(machine.name) added").font(.title.bold()).accessibilityAddTraits(.isHeader)
            if kind.takesCode { Text("To connect it, get a code on its page.").font(.subheadline).foregroundStyle(Theme.secondary) }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity)
        if !kind.takesCode, !kind.steps.isEmpty { Steps(steps: kind.steps) }
        Button(action: close) { Text("Done").frame(maxWidth: .infinity) }.buttonStyle(.filledPill)
    }

    private func connectAgain(_ machine: MyGym.Machine) {
        guard !working, added == nil else { return }
        working = true
        problem = nil
        Task {
            do {
                try await list.change(.newCode(machine: machine.id), gym)
                reconnecting = true
                added = machine.id
            } catch { problem = MachineList.words(error) }
            working = false
        }
    }

    private func add() {
        guard !working, added == nil else { return }
        working = true
        problem = nil
        let again = before != nil, before = before ?? Set(list.state?.machines.map(\.id) ?? [])
        self.before = before
        Task {
            defer { working = false }
            if again, await made(before) { return }
            do {
                let name = name.trimmingCharacters(in: .whitespacesAndNewlines), room = room.trimmingCharacters(in: .whitespacesAndNewlines)
                let answer = try await list.change(.add(kind: kind.key, name: name.isEmpty ? nil : name, room: room.isEmpty ? nil : room), gym)
                // An older server doesn't say which one it made.
                added = answer.addedMachine ?? answer.machines.first { !before.contains($0.id) }?.id
                if added == nil { close() }
            } catch {
                problem = MachineList.words(error)
                if (error as? HomeGymError)?.isDenied != true, await made(before) { problem = nil }
            }
        }
    }

    /// An answer can get lost after the gym has made the machine. Added once more, it would stand there twice: the one that
    /// is new there is taken for it, and a fresh code stands in for the one that was lost.
    private func made(_ before: Set<String>) async -> Bool {
        await list.load(gym)
        guard let new = list.state?.machines.first(where: { !before.contains($0.id) && $0.kind == kind.key }) else { return false }
        if kind.takesCode { _ = try? await list.change(.newCode(machine: new.id), gym) }
        added = new.id
        return true
    }
}

/// What a machine is called and where it stands.
struct MachineNameSheet: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var list: MachineList
    let machine: MyGym.Machine
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var room: String
    @State private var working = false
    @State private var problem: String?
    @FocusState private var typing: Bool

    init(gym: HomeGymStore, list: MachineList, machine: MyGym.Machine) {
        self.gym = gym
        self.list = list
        self.machine = machine
        _name = State(initialValue: machine.name)
        _room = State(initialValue: machine.room ?? "")
    }

    var body: some View {
        let new = (name: name.trimmingCharacters(in: .whitespacesAndNewlines), room: room.trimmingCharacters(in: .whitespacesAndNewlines))
        let ready = !working && !new.name.isEmpty && (new.name != machine.name || new.room != (machine.room ?? ""))
        NavigationStack {
            ScrollView {
                Gym.Column(spacing: 18) {
                    GymField(title: "Name", prompt: "Name", text: $name, typing: $typing)
                    GymField(title: "Room", prompt: "Optional", text: $room)
                    if let problem { Text(problem).font(.footnote).foregroundStyle(Theme.secondary) }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .submitLabel(.done).onSubmit { if ready { save(new.name, new.room) } }
            .onAppear { typing = true }
            .background(Theme.background)
            .navigationTitle("Name and Room").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.tint(Theme.text) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(new.name, new.room) }.disabled(!ready)
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save(_ name: String, _ room: String) {
        working = true
        problem = nil
        Task {
            do {
                try await list.change(.edit(machine: machine.id, name: name, room: room), gym)
                dismiss()
            } catch { problem = MachineList.words(error) }
            working = false
        }
    }
}

/// Asks before a machine leaves the gym. `then` gets nil once it has, or why it hasn't.
struct RemoveMachine: ViewModifier {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var list: MachineList
    @Binding var machine: MyGym.Machine?
    let then: (String?) -> Void
    /// Its name stays while the question closes.
    @State private var last: MyGym.Machine?

    func body(content: Content) -> some View {
        let asked = machine ?? last
        // One without a program of its own needs no code to come back.
        let code = asked.flatMap { list.state?.kind($0.kind)?.takesCode } == true
        content
            .onChange(of: machine) { _, new in if let new { last = new } }
            .confirmationDialog("Remove \(asked?.name ?? "")?", isPresented: Binding(get: { machine != nil }, set: { if !$0 { machine = nil } }),
                                titleVisibility: .visible, presenting: machine) { machine in
                Button("Remove Machine", role: .destructive) {
                    Task {
                        do {
                            try await list.change(.remove(machine: machine.id), gym)
                            then(nil)
                        } catch { then(MachineList.words(error)) }
                    }
                }
            } message: { _ in
                Text(code ? "Its workouts stay. To use it here again, it needs a new code." : "Its workouts stay.")
            }
    }
}

/// A field with its name above it, on a quiet ground. The server takes 40 letters.
private struct GymField: View {
    let title: String
    let prompt: String
    @Binding var text: String
    var typing: FocusState<Bool>.Binding?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.footnote).foregroundStyle(Theme.secondary).padding(.leading, 4).accessibilityHidden(true)
            field
                .fieldShape()
                .onChange(of: text) { _, new in if new.unicodeScalars.count > 40 { text = String(new.unicodeScalars.prefix(40)) } }
        }
    }

    @ViewBuilder private var field: some View {
        let field = TextField(title, text: $text, prompt: Text(prompt).foregroundStyle(Theme.secondary))
        if let typing { field.focused(typing) } else { field }
    }
}
