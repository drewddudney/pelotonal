import Foundation

/// Typing on the bike from the phone (Ride Together's `text_v1`): the phone keeps one text field and the bike types at
/// its own cursor, so each change to the field becomes "backspace over what changed, then type the rest". Typing,
/// autocorrect and dictation revising its words as it listens all come out the same way. Counts are in characters as a
/// person sees them (an emoji, an accented letter), which is what one backspace removes on the Mac and on the bike.
public enum TextSync {
    public enum Edit: Equatable, Sendable {
        case delete(Int)
        case insert(String)
    }

    /// The bike's limits on one message: backspaces, and characters typed.
    public static let maxDelete = 200
    public static let maxInsert = 1000

    /// The edits that turn `old` into `new` at the end of the bike's text: delete the changed tail, then insert the new one.
    /// Long edits are split to stay under the bike's limits. Empty when nothing changed.
    public static func edits(from old: String, to new: String) -> [Edit] {
        let shared = commonPrefixCount(old, new)
        var out: [Edit] = []
        var gone = old.count - shared
        while gone > 0 {
            let n = min(gone, maxDelete)
            out.append(.delete(n))
            gone -= n
        }
        let added = String(new.dropFirst(shared))
        out += chunks(added).map(Edit.insert)
        return out
    }

    /// `text` in pieces of at most `limit` characters (whole characters, never a split emoji), each under the bike's
    /// 4,096-unit insert limit and its 8 KB message limit.
    public static func chunks(_ text: String, limit: Int = maxInsert) -> [String] {
        guard !text.isEmpty else { return [] }
        var out: [String] = []
        var rest = Substring(text)
        while !rest.isEmpty {
            out.append(String(rest.prefix(limit)))
            rest = rest.dropFirst(limit)
        }
        return out
    }

    /// How many characters `a` and `b` share at the start.
    static func commonPrefixCount(_ a: String, _ b: String) -> Int {
        var n = 0
        for (x, y) in zip(a, b) {
            guard x == y else { break }
            n += 1
        }
        return n
    }
}
