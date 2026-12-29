import Foundation
import RideCore
#if APPLOCK
import os
#endif

/// The lock's state on disk (`LockState`: on or off, the bank, the partner-code record), in the App Group so the app
/// and its three Screen Time extensions all read and change the same bank.
///
/// Reading is a plain read: every write is atomic, so a reader always sees a whole file. (Under a file coordinator the
/// lock-screen extension gets nothing back on a phone, and Apple's plain screen shows.) A copy of the state is also kept
/// in the group's UserDefaults, a second way in for an extension that can't read the file. Changes are read, altered and
/// written back under a file coordinator, so a "Use 15 min" on a lock screen and a credit in the app can't overwrite each
/// other; where coordination isn't available the change is made without it rather than lost.
///
/// Who can write, as seen on a phone: the app, the button extension and the monitor extension can. The lock-screen
/// (shield) extension can only read: nothing it writes here, file or UserDefaults, ever arrives.
enum LockFile {
    static let appGroup = AppBuild.group
    static var folder: URL? { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) }
    static var url: URL? { folder?.appendingPathComponent("applock-state-v1.json") }

    #if APPLOCK
    // Keep the decoder cache in the app only. Screen Time extensions have a much smaller memory budget.
    private static let decoder = OSAllocatedUnfairLock(initialState: LockStateDecoder())
    #endif

    private static var store: LockStore {
        let copy = UserDefaults(suiteName: appGroup)
        #if APPLOCK
        return LockStore(url: url, copy: copy) { data in
            decoder.withLock { $0.decode(data) }
        }
        #else
        return LockStore(url: url, copy: copy)
        #endif
    }

    static func load() -> LockState? { store.load() }

    /// Writes a new state (setting the lock up).
    static func create(_ state: LockState) { store.create(state) }

    /// Changes the state on disk and returns it as saved: what the next read sees, so a change whose write failed
    /// comes back as the state it didn't replace. Nil when the lock was never set up.
    @discardableResult
    static func mutate(_ change: (inout LockState) -> Void) -> LockState? { store.change(change).state }

    /// `mutate`, also saying whether the change landed: what the closure worked out along the way (a receipt, an
    /// unlock) only happened if it did.
    @discardableResult
    static func change(_ change: (inout LockState) -> Void) -> (state: LockState?, landed: Bool) { store.change(change) }

    /// A lock-screen button saved an unlock: the lock screens come down only if what is on disk now is open and a
    /// re-lock is set for it (`LockStore.lowerIfRelocked`); one Screen Time set no re-lock for is taken back.
    /// True when they came down.
    static func lowerIfRelocked(before: LockState?, saved: LockState?, now: Date,
                                follow: (LockState?, Date) -> (state: LockState?, relocks: Bool), lower: () -> Void) -> Bool {
        store.lowerIfRelocked(before: before, saved: saved, now: now, follow: follow, lower: lower) {
            LockLog.note("\($0); now \(LockLog.brief(load(), now: now))")
        }
    }
}

/// A short diary of what the lock did, kept in the App Group's Library/Caches where it can be read off a phone from
/// the Mac (`devicectl device copy from --domain-type appGroupDataContainer … --source Library/Caches/applock-log.txt`).
/// The lock screens and the re-lock only run on a real phone, inside Apple's extensions, with no other way to see
/// what they did. It holds times, button presses and minutes: never which apps are locked. The lock-screen extension
/// can't write, so a lock screen being drawn leaves no line; its buttons and the re-lock do.
enum LockLog {
    private static let limit = 96_000

    static var url: URL? { LockFile.folder?.appendingPathComponent("Library/Caches/applock-log.txt") }

    /// Who is writing: "app", or the extension ("lockaction", "lockmonitor").
    private static let who: String = {
        let id = Bundle.main.bundleIdentifier ?? "?"
        return id == AppBuild.id ? "app" : (id.split(separator: ".").last.map(String.init) ?? id)
    }()

    /// The memory this process is using, the way iOS counts it against the process's limit; nil if it can't be read.
    static func memory() -> Int? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Int(info.phys_footprint) : nil
    }

    /// "3.4 MB".
    static func megabytes(_ bytes: Int) -> String { String(format: "%.1f MB", Double(bytes) / 1_048_576) }

    /// The lock's own extensions end each line with the memory they're using ("[3.4 MB]"). Apple stops the monitor
    /// extension at about 6 MB, a stopped monitor counts no use and puts no lock screen back, and nothing but this
    /// says how near it runs on a real phone.
    private static let showsMemory = who.hasPrefix("lock")

    static func note(_ what: String) {
        guard let url else { return }
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withInternetDateTime])
        let memory = showsMemory ? Self.memory().map { " [\(megabytes($0))]" } ?? "" : ""
        let line = Data("\(stamp) \(who) \(what)\(memory)\n".utf8)
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            if let size = try? handle.seekToEnd(), size > UInt64(limit) {
                // Keep the newer half.
                if let old = try? Data(contentsOf: url) {
                    try? (old.suffix(limit / 2) + line).write(to: url, options: .atomic)
                    return
                }
            }
            try? handle.write(contentsOf: line)
        } else {
            try? line.write(to: url, options: .atomic)
        }
    }

    /// A state in a few words: "on bank=2851s open 300s more" / "on bank=900s open, 3:00 of 15:00 used, 2400s to its
    /// latest end" / "off bank=0s locked".
    static func brief(_ state: LockState?, now: Date = Date()) -> String {
        guard let state else { return "no state" }
        let window = state.ledger.window.map { window -> String in
            guard state.ledger.isOpen(at: now) else { return "unlock ran out" }
            let more = Int(window.end.timeIntervalSince(now))
            guard let meter = window.meter else { return "open \(more)s more" }
            return "open, \(clock(meter.used)) of \(clock(meter.allowance)) used, \(more)s to its latest end"
        } ?? "locked"
        // Unlocks that ran their whole length with nothing counted: at 2, the day's later ones go by the clock.
        let silent = state.ledger.silentUnlocks.map { $0 > 0 ? " silent=\($0)" : "" } ?? ""
        return "\(state.enabled ? "on" : "off") bank=\(state.ledger.balance)s \(window)\(silent)"
    }

    /// Seconds as "3:00", for a count of use.
    static func clock(_ seconds: Int) -> String { EarnedTime.clockText(seconds) }
}
