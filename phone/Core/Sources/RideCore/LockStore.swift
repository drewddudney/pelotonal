import Foundation

/// The lock's saved state (`LockState`) as one file plus a copy in a UserDefaults domain. The app and its Screen Time
/// extensions point it at the App Group (`LockFile`); it lives here so its rules are tested with the rest of RideCore.
///
/// Reads prefer the file and fall back to the copy (for a reader that can't read the file). Changes are read,
/// altered and written back under a file coordinator, or without one where coordination isn't available.
public struct LockStore {
    public static let copyKey = "applock-state-v1"

    public let url: URL?
    public let copy: UserDefaults?

    private let decode: (Data) -> LockState?

    public init(url: URL?, copy: UserDefaults?,
                decode: @escaping (Data) -> LockState? = { try? JSONDecoder().decode(LockState.self, from: $0) }) {
        self.url = url
        self.copy = copy
        self.decode = decode
    }

    private func read(_ at: URL?) -> LockState? {
        at.flatMap { try? Data(contentsOf: $0) }.flatMap(decode)
            ?? copy?.data(forKey: Self.copyKey).flatMap(decode)
    }

    public func load() -> LockState? { read(url) }

    /// The primary file wins when a save fails. Only use the group copy as the
    /// writable fallback when the file really is missing or undecodable.
    @discardableResult
    private func write(_ state: LockState, to at: URL) -> Bool {
        guard let data = try? JSONEncoder().encode(state) else { return false }
        do {
            try data.write(to: at, options: .atomic)
            copy?.set(data, forKey: Self.copyKey)
            return true
        } catch {
            do {
                let existing = try Data(contentsOf: at)
                if decode(existing) != nil {
                    copy?.set(existing, forKey: Self.copyKey)
                    return false
                }
            } catch CocoaError.fileReadNoSuchFile {
                // The containing folder may be read-only, but the defaults copy is available.
            } catch {
                // File protection may make a valid file temporarily unreadable.
                return false
            }
            guard let copy else { return false }
            copy.set(data, forKey: Self.copyKey)
            return copy.data(forKey: Self.copyKey) == data
        }
    }

    /// Writes a new state (setting the lock up).
    public func create(_ state: LockState) {
        guard let url else { return }
        var failure: NSError?
        var done = false
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &failure) { at in
            write(state, to: at); done = true
        }
        if !done { write(state, to: url) }
    }

    /// Changes the saved state. Returns it as saved, which is what the next read sees, so a change whose write failed
    /// comes back as the state it didn't replace; and whether the change landed, since what `body` worked out along the
    /// way (an unlock opened, a receipt) only happened if it did. A change that changes nothing has landed.
    /// Nil and false when there is no state.
    @discardableResult
    public func change(_ body: (inout LockState) -> Void) -> (state: LockState?, landed: Bool) {
        guard let url else { return (nil, false) }
        var result: LockState?
        var landed = false
        func apply(at: URL) {
            guard var state = read(at) else { return }
            let before = state
            body(&state)
            result = state
            landed = true
            if state != before, !write(state, to: at) {
                result = read(at)
                landed = false
            }
        }
        var failure: NSError?
        var ran = false
        NSFileCoordinator().coordinate(writingItemAt: url, options: [], error: &failure) { at in ran = true; apply(at: at) }
        if !ran { apply(at: url) }
        return (result, landed)
    }

    /// Before lowering shields, check the time limit was scheduled for the
    /// currently saved window. A refusal may undo only this press. A credit,
    /// setting or newer unlock written by another process must survive.
    @discardableResult
    public func lowerIfRelocked(before: LockState?, saved: LockState?, now: Date,
                                follow: (LockState?, Date) -> (state: LockState?, relocks: Bool),
                                lower: () -> Void, note: (String) -> Void = { _ in }) -> Bool {
        let followed = follow(saved, now)
        guard let state = followed.state, let current = load() else { return false }
        guard current.enabled else {
            lower()
            return true
        }
        guard !current.shouldShield(at: now), current.ledger.owner == state.ledger.owner,
              current.ledger.window == state.ledger.window else { return false }
        if followed.relocks {
            lower()
            return true
        }
        guard let before, let saved, state.isSamePurchase(as: saved) else { return false }
        var restored = false
        let result = change { value in
            guard value == state else { return }
            value = before
            value.ledger.keepAlarmSequence(from: state.ledger)
            restored = true
        }
        note(restored && result.landed ? "Relock unavailable. Restored the previous balance."
                                      : "Relock unavailable. Saved state changed or could not be restored.")
        return false
    }
}

private extension LockState {
    /// Arming a meter can change its set number or switch the same unlock
    /// to wall time. Every other field must still match the original write.
    func isSamePurchase(as saved: LockState) -> Bool {
        guard let window = ledger.window, window.opener == saved.ledger.window?.opener else { return false }
        var copy = self
        copy.ledger.normalizeSchedule(from: saved.ledger)
        return copy == saved
    }
}
