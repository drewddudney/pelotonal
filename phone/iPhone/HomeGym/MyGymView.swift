import SwiftUI
import RideCore

/// The gym's machines as its server keeps them (companion 2.4, `/v1/gym`). Every change is answered with the whole new state.
@MainActor
final class MachineList: ObservableObject {
    @Published private(set) var state: MyGym?
    @Published private(set) var problem: HomeGymError?
    /// The digits a machine is waiting for. The server says them only once, so they stay here when their page is closed.
    @Published private(set) var code: MachineCode?
    /// What became of them.
    @Published private(set) var fate: MachineCode.Fate?
    /// Answers can overtake each other. One counts only when it was asked for after the last change, and after the one
    /// that is shown.
    private var asked = 0, newest = 0
    /// A refresh may finish during an edit. A change of gym, loss of access or a later edit supersedes that edit.
    private var latestChange = 0
    /// Whose machines these are.
    private var client: HomeGymClient?
    private var asking: Task<Void, Never>?

    deinit { asking?.cancel() }

    func load(_ gym: HomeGymStore) async {
        guard gym.hasProfile, let client = gym.client else { return follow(nil) }
        follow(client)
        guard isKept(gym) else { return }
        asked += 1
        let mine = asked
        do {
            let answer = try await client.myGym()
            guard mine > newest, client.isSame(as: gym.client) else { return }
            newest = mine
            show(answer)
        } catch {
            guard !Task.isCancelled, mine > newest, client.isSame(as: gym.client) else { return }
            let failure = error as? HomeGymError ?? .transport(error)
            if failure.isDenied || failure.isMissingRoute { return refused(failure) }
            problem = failure
        }
        judge()
    }

    /// The server keeps this gym's machines. While its service is away for a moment `/v1/me` says nothing of it; what it
    /// has said before still stands then, an open code above all, and it is asked on.
    private func isKept(_ gym: HomeGymStore) -> Bool { gym.hasGym || state != nil }

    /// Another gym, another access to it, or none any more: nothing of the last one stays, its open code least of all, and
    /// what is still on its way is old news.
    private func follow(_ new: HomeGymClient?) {
        let same = new.map { $0.isSame(as: client) } ?? (client == nil)
        guard !same else { return }
        client = new
        outdate()
        state = nil
        problem = nil
        forgetCode()
    }

    /// What has been asked until now is old news.
    private func outdate() {
        asked += 1
        newest = asked
        latestChange = asked
    }

    /// A read-only answer may still mention the same open pairing. No earlier edit may bring its digits back.
    private func show(_ answer: MyGym) {
        if !answer.canChange {
            latestChange = newest
            if code != nil { forgetCode() }
        }
        var visible = answer
        visible.code = nil       // MachineCode is the only copy we keep.
        if state != visible { state = visible }
        if problem != nil { problem = nil }
    }

    private func refused(_ error: HomeGymError) {
        outdate()
        state = nil
        forgetCode()
        problem = error
    }

    /// The right to change the gym has ended. What is in it may still be read.
    private func readOnly() {
        outdate()
        state?.canChange = false
        forgetCode()
    }

    /// The answer to `.add` and `.newCode` carries the eight digits, once.
    @discardableResult
    func change(_ action: MyGym.Action, _ gym: HomeGymStore) async throws -> MyGym {
        guard gym.hasProfile, let client = gym.client else { throw HomeGymError.badAddress }
        follow(client)
        guard isKept(gym) else { throw HomeGymError.server(status: 503, message: "") }
        outdate()
        let mine = latestChange
        let answer: MyGym
        do {
            answer = try await client.change(action)
        } catch {
            guard mine == latestChange, gym.hasProfile, client.isSame(as: gym.client) else { throw CancellationError() }
            if (error as? HomeGymError)?.isDenied == true { readOnly() }
            throw error
        }
        guard mine == latestChange, gym.hasProfile, client.isSame(as: gym.client) else { throw CancellationError() }
        // Only the winning answer may discard reads that started while this change was in flight.
        outdate()
        switch action {
        case .add, .newCode:
            if answer.canChange, let new = MachineCode(answer) { code = new; watch(gym) }
        case .cancelCode: code = nil
        case .remove(let machine): if code?.machine == machine { code = nil }
        case .edit: break
        }
        show(answer)
        judge()
        return answer
    }

    /// Its page has said what became of the code.
    func forgetCode() {
        code = nil
        judge()
    }

    private func judge() {
        let new = code.flatMap { code in state.map { code.fate(in: $0) } }
        if fate != new { fate = new }
    }

    /// While a code is open, the gym is asked every two seconds whether the machine has come in, whatever page is open.
    private func watch(_ gym: HomeGymStore) {
        asking?.cancel()
        asking = Task { [weak self, weak gym] in
            while true {
                try? await Task.sleep(for: .seconds(2))
                guard let self, let gym, !Task.isCancelled, fate == .open else { return }
                await load(gym)
            }
        }
    }

    /// For a change that didn't work.
    static func words(_ error: Error) -> String {
        if error is CancellationError { return "The gym or its machines changed." }
        guard let problem = error as? HomeGymError else { return error.localizedDescription }
        return problem.isDenied ? mayLook : problem.changeWords
    }
    static let mayLook = "This account can look at the gym, but not change it."
}

extension MachineList {
    /// What My Gym shows. Without the server's service (or before it has ever answered) that is what the phone knows by
    /// itself: a gym's server is the Tonal's own, and somebody rides the bike.
    func shown(_ gym: HomeGymStore, _ cloud: HouseholdCloud) -> MyGym {
        if let state { return state }
        let calendar = LiftWeek.calendar(gym.timeZone)
        let lift = gym.history.first { $0.start != nil }?.start
        let ride = cloud.rides.filter { $0.completedAt != nil }.max { $0.completedAt! < $1.completedAt! }
        return .known(tonal: lift.map { MyGym.lastUse(gym.rider.name, "lifted", at: $0, calendar: calendar) } ?? "",
                      bike: ride.map { MyGym.lastUse($0.rider.name, "rode", at: $0.completedAt!, calendar: calendar) })
    }
}

/// "My Gym" on Profile: the household's machines, each as its drawing on its own light, with how it is. The Apple Watch
/// stands among them, and the last place is for the next machine. Holding a finger on one offers what its page has.
struct MyGymView: View {
    @ObservedObject var gym: HomeGymStore
    @ObservedObject var cloud: HouseholdCloud
    @ObservedObject var list: MachineList
    /// The Apple Watch's line: "Connected".
    let watch: String
    /// A machine's page opens out of its drawing.
    let space: Namespace.ID
    /// Opens a machine's page, for a new code from the menu.
    var open: (String) -> Void = { _ in }
    @EnvironmentObject private var phone: PhoneStore
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.horizontalSizeClass) private var width
    @State private var adding = false
    @State private var naming: MyGym.Machine?
    @State private var removing: MyGym.Machine?
    @State private var refused: String?

    var body: some View {
        let state = list.shown(gym, cloud)
        // The first answers take a moment. Nothing may jump when they come.
        let waiting = list.state == nil && list.problem == nil && (gym.hasGym || gym.me == nil && gym.error == nil)
        let canAdd = state.canChange && state.kinds.contains { $0.canAdd != false }
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Gym.SectionHeader(title: "My Gym")
                if let problem = list.problem, problem.isConnectivity { Gym.QuietLine(problem) }
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: 24) {
                if waiting {
                    ForEach(0..<2, id: \.self) { _ in MachineTile.waiting }
                } else {
                    ForEach(state.machines) { machine in tile(machine, in: state) }
                }
                NavigationLink(value: ProfileView.Route.watch) {
                    MachineTile(kind: .watch, name: "Apple Watch", line: watch, lit: phone.connection == "Watch connected", zoom: ("watch", space))
                }
                .buttonStyle(.pressable)
                if canAdd, !type.isAccessibilitySize {
                    Button { adding = true } label: { MachineTile.next }.buttonStyle(.pressable)
                }
            }
            .animation(.easeInOut(duration: 0.25), value: state.machines.map(\.id))
            if canAdd, type.isAccessibilitySize {
                Button { adding = true } label: { Label("Add Machine", systemImage: "plus") }.buttonStyle(.pill)
            }
            if let refused { Text(refused).font(.footnote).foregroundStyle(Theme.secondary) }
        }
        .task(id: gym.hasGym ? gym.server + (gym.client?.accessID?.uuidString ?? "") : "") {
            await list.load(gym)
            if Demo.flag("-demoAdd"), list.state != nil { adding = true }
        }
        .sheet(isPresented: $adding) { AddMachineSheet(gym: gym, list: list) }
        .sheet(item: $naming) { machine in MachineNameSheet(gym: gym, list: list, machine: machine) }
        .onChange(of: list.state?.canChange) { _, allowed in
            // Whoever was about to change something reads why that has closed.
            if allowed == true { refused = nil } else if allowed == false, adding || naming != nil || removing != nil { refused = MachineList.mayLook }
            guard allowed != true else { return }
            adding = false
            naming = nil
            removing = nil
        }
    }

    private var columns: [GridItem] {
        let count = type.isAccessibilitySize ? 1 : width == .regular ? 3 : 2
        return Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: count)
    }

    private func tile(_ machine: MyGym.Machine, in state: MyGym) -> some View {
        let kind = state.kind(machine.kind)
        return NavigationLink(value: ProfileView.Route.machine(machine.id)) {
            MachineTile(kind: kind, name: machine.name, room: machine.room, line: machine.line, lit: machine.isThere, zoom: (machine.id, space))
        }
        .buttonStyle(.pressable)
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 20, style: .continuous))
        .contextMenu {
            if state.canChange {
                Group {
                    Button("Name and Room", systemImage: "pencil") { naming = machine }
                    if kind?.takesCode == true {
                        Button(machine.codeTitle, systemImage: "key") { newCode(machine) }
                    }
                    if machine.canRemove == true {
                        Button("Remove Machine", systemImage: "trash", role: .destructive) { removing = machine }
                    }
                }
                .tint(nil)
            }
        }
        // The question stands at its own tile.
        .modifier(RemoveMachine(gym: gym, list: list, machine: Binding(get: { removing?.id == machine.id ? removing : nil }, set: { removing = $0 })) {
            refused = $0
        })
    }

    private func newCode(_ machine: MyGym.Machine) {
        refused = nil
        Task {
            do {
                try await list.change(.newCode(machine: machine.id), gym)
                open(machine.id)
            } catch { refused = MachineList.words(error) }
        }
    }
}

extension MyGym.Machine {
    /// It answers: a small green dot beside its line.
    var isThere: Bool { state == .on || state == .ready }
    /// A machine that has had one asks for another.
    var codeTitle: String { state == .new || state == .hand ? "Get a Code" : "New Code" }
}

/// A machine as its drawing, its name, and one line about it.
private struct MachineTile: View {
    let kind: MyGym.Kind?
    let name: String
    var room: String?
    let line: String
    let lit: Bool
    let zoom: (id: String, space: Namespace.ID)

    var body: some View {
        MachineTile.shape(name: name, room: room, line: line, lit: lit) {
            Gym.MachineArt(kind: kind, corner: 20).zoomSource(zoom.id, in: zoom.space, corner: 20)
        }
    }

    /// The last place in the gym is for the next machine.
    static var next: some View {
        shape(name: "Add Machine") {
            place.overlay {
                Image(systemName: "plus").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.text)
                    .frame(width: 48, height: 48).background(Theme.sheet, in: .circle)
            }
        }
    }

    /// Before the server has answered.
    static var waiting: some View {
        VStack(alignment: .leading, spacing: 10) {
            place
            VStack(alignment: .leading, spacing: 8) {
                SkeletonBlock(width: 84, height: 13)
                SkeletonBlock(width: 118, height: 10)
            }
            .padding(.vertical, 5)
        }
        .shimmering()
        .accessibilityHidden(true)
    }

    private static var place: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.ground).aspectRatio(1.36, contentMode: .fit)
    }

    private static func shape(name: String, room: String? = nil, line: String = "", lit: Bool = false, @ViewBuilder picture: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            picture()
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(name).font(.body.weight(.semibold)).foregroundStyle(Theme.text).layoutPriority(1)
                    if let room, !room.isEmpty { Text(room).font(.footnote).foregroundStyle(Theme.secondary) }
                }
                .lineLimit(1)
                if !line.isEmpty { MachineLine(line: line, lit: lit) }
            }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

/// "On now · Alex rode yesterday", with a green dot when the machine answers. Where one line is too short for it, it breaks
/// between its facts.
struct MachineLine: View {
    let line: String
    let lit: Bool
    @ScaledMetric(relativeTo: .footnote) private var dot: CGFloat = 7

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(line)
            row(line.replacingOccurrences(of: " · ", with: "\n"))
        }
        .font(.footnote).foregroundStyle(Theme.secondary)
    }

    private func row(_ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            // On the middle of the first line's small letters.
            if lit { Theme.Dot(color: Theme.connected, size: dot).alignmentGuide(.firstTextBaseline) { $0[.bottom] + dot * 0.2 } }
            Text(words).fixedSize(horizontal: false, vertical: true)
        }
    }
}
