import Foundation
import Combine
#if canImport(WatchKit)
import WatchKit
#endif
import RideCore

/// The original Tonal watch's controls, on the gym's Tonal (TonalLink): weight up and down (buttons and the
/// Digital Crown), weight on and off, pause and resume, back and skip, and the Tonal's music.
///
/// A weight change is held as a target while you tap or turn, then sent once (0.4 s after the last change) as the
/// absolute weight, as the original watch did; the target shows until the Tonal's live weight reaches it. The Tonal
/// applies it on its own weight path and only between sets, inside its range; a refusal says why for a few seconds.
/// In a partner workout the weight is the person whose set it is (the Tonal says whose): the other watch's +, −, crown
/// and weight on say whose set it is instead. Weight off, pause, skip, back and music stay anyone's in the workout.
final class TonalControls: ObservableObject {
    /// The weight being asked for, before the Tonal shows it.
    @Published private(set) var target: Double?
    /// The command waiting for the Tonal's answer (or for the live state to follow it).
    @Published private(set) var busy: TonalCommand?
    /// Why the last command didn't happen, for a few seconds.
    @Published private(set) var note: String?

    let link: TonalLink
    private let wearer: () -> Rider
    private var sendWork: DispatchWorkItem?
    private var settleWork: DispatchWorkItem?
    private var noteWork: DispatchWorkItem?
    private var subscriptions: Set<AnyCancellable> = []

    init(link: TonalLink, wearer: @escaping () -> Rider) {
        self.link = link
        self.wearer = wearer
        link.$live.receive(on: DispatchQueue.main).sink { [weak self] live in self?.follow(live) }.store(in: &subscriptions)
    }

    var live: TonalLive? { link.live }
    /// The weight to show: the one asked for, else the Tonal's.
    var shownWeight: Double? { target ?? (live?.weightKnown == true ? live?.weight : nil) }
    /// The controls are this wearer's: a workout open on the Tonal with them in it.
    var lifting: Bool { link.takesControls && live?.lifting(for: wearer()) == true }

    // MARK: Weight

    /// One step up or down (the buttons).
    func step(_ by: Double) {
        guard let live, lifting, let from = shownWeight else { refuse(.notInWorkout); return }
        guard live.weightChangeAllowed else { refuse(.notNow); return }
        guard live.yourSet(wearer()) else { refuse(.partnersSet); return }
        let next = live.stepped(from, by: by)
        guard next != from else { WKInterfaceDevice.current().play(.failure); return }
        ask(next)
        WKInterfaceDevice.current().play(.click)
    }

    /// The Digital Crown landed on `pounds`. False when the weight can't change now (the crown should go back).
    @discardableResult
    func turn(to pounds: Double) -> Bool {
        guard let live, lifting else {
            if note == nil { refuse(.notInWorkout) }
            return false
        }
        guard live.weightChangeAllowed else {
            if note == nil { refuse(.notNow) }   // once, not a buzz for every detent
            return false
        }
        guard live.yourSet(wearer()) else {
            if note == nil { refuse(.partnersSet) }
            return false
        }
        let next = live.stepped(pounds, by: 0)
        if next != shownWeight { ask(next) }
        return true
    }

    private func ask(_ pounds: Double) {
        target = pounds
        settleWork?.cancel()
        sendWork?.cancel()
        let owner = wearer()
        let work = DispatchWorkItem { [weak self] in self?.sendTarget(for: owner) }
        sendWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func sendTarget(for owner: Rider) {
        guard let pounds = target else { return }
        // A partner can take over during the debounce interval.
        let current = wearer()
        guard current == owner, current.tonalSlot == owner.tonalSlot, let live,
              link.takesControls, live.canChangeWeight(for: owner) else {
            cancelTarget()
            return
        }
        busy = .setWeight(pounds)
        link.send(.setWeight(pounds), wearer: owner) { [weak self] result in
            guard let self else { return }
            if self.busy == .setWeight(pounds) { self.busy = nil }
            switch result {
            case .success:
                // Keep showing the target until the live weight gets there (or 3 s: the Tonal clamped or rounded it).
                let settle = DispatchWorkItem { [weak self] in if self?.target == pounds { self?.target = nil } }
                self.settleWork = settle
                DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: settle)
            case .failure(let refusal):
                if self.target == pounds { self.target = nil }
                self.refuse(refusal)
            }
        }
    }

    /// Weight on or off, the other way from now.
    func toggleWeight(shown: TonalLive) {
        // A tap intended as OFF must remain OFF even if the live value just changed.
        if shown.weightOn || live?.weightOn == true || busy == .weight(on: true) {
            send(.weight(on: false)); return
        }
        let on = TonalCommand.weight(on: true)
        guard lifting, target == nil, shown.yourSet(wearer()) else { refuse(.notNow, to: on); return }
        noteWork?.cancel(); note = nil
        send(on, shown: shown)
    }

    // MARK: Workout and music

    func pauseOrResume(paused: Bool) {
        send(paused ? .resume : .pause)
    }
    func previous() { move(.previous) }
    func next() { move(.next) }
    /// Back and Skip belong to the person whose set it is, as the weight does. A skip often ends one's own turn: the taps
    /// after it say so here instead of going to the Tonal and coming back refused.
    private func move(_ command: TonalCommand) {
        guard busy != command else { return }
        guard !lifting || live?.yourSet(wearer()) == true else { refuse(.partnersSet, to: command); return }
        send(command)
    }

    func music(_ command: TonalCommand) {
        guard link.takesControls else { refuse(.failed); return }
        send(command)
    }

    private func send(_ command: TonalCommand, shown: TonalLive? = nil) {
        guard link.takesControls else { refuse(.failed); return }
        if command.isWorkout, !lifting, command != .weight(on: false), command != .pause {
            refuse(.notInWorkout, to: command); return
        }
        busy = command
        WKInterfaceDevice.current().play(.click)
        link.send(command, wearer: wearer(), shown: shown) { [weak self] result in
            guard let self else { return }
            // A deliberate stop supersedes an outstanding ON. Don't prompt another press.
            if command == .weight(on: true), self.busy == .weight(on: false) || self.busy == .pause { return }
            if self.busy == command { self.busy = nil }
            if case .failure(let refusal) = result { self.refuse(refusal, to: command) }
        }
    }

    // MARK: Following the Tonal

    private func cancelTarget() {
        sendWork?.cancel()
        settleWork?.cancel()
        target = nil
    }

    private func follow(_ live: TonalLive?) {
        guard let target else { return }
        guard let live, live.canChangeWeight(for: wearer()) else { cancelTarget(); return }
        if abs(live.weight - target) < 0.26 { cancelTarget() }
    }

    private func refuse(_ refusal: TonalRefusal, to command: TonalCommand? = nil) {
        WKInterfaceDevice.current().play(.failure)
        // In a partner workout, name whose set it is.
        if command == .weight(on: true) {
            note = "Try again"
        } else if refusal == .partnersSet, let whose = live?.turn.sorted(by: { $0.rawValue < $1.rawValue }).first {
            note = "It’s \(whose.name)’s set"
        } else {
            note = refusal.message
        }
        noteWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.note = nil }
        noteWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    #if DEBUG
    /// Screenshots: a note on screen.
    func show(note: String) { self.note = note }
    #endif
}
