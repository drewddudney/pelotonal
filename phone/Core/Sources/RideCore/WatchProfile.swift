import Foundation

/// Application context is a replaceable snapshot, separate from historical
/// workout transfers. Browsing a different profile never reassigns a watch.
public struct WatchProfile: Codable, Equatable, Sendable {
    public static let contextKey = "homegym.watch.profile.v1"
    public static let selectionKey = "homegym.watch.selection.v1"
    public static let autoStartKey = "watch.startWithRide"

    public struct Selection: Codable, Equatable, Sendable {
        public let scope: String
        public let ownerID: String
        public let changed: Date

        public init(scope: String, ownerID: String, changed: Date = Date()) {
            self.scope = scope
            self.ownerID = ownerID
            self.changed = changed
        }

        public func resolve(in directory: HouseholdDirectory) -> Rider? {
            guard scope == directory.scope else { return nil }
            return directory.rider(id: ownerID)
        }
    }

    public let directory: HouseholdDirectory
    public private(set) var selection: Selection?
    public var automatic: Bool
    public var owner: Rider? { selection?.resolve(in: directory) }

    public init(directory: HouseholdDirectory, selection: Selection?, automatic: Bool) {
        self.directory = directory
        self.selection = selection?.resolve(in: directory) == nil ? nil : selection
        self.automatic = automatic
    }

    /// The same wearer with the same machines: somebody has a new color or name at most. Links to the machines and a
    /// request that is under way go on.
    public func onlyLooksDiffer(from other: WatchProfile) -> Bool {
        selection == other.selection && automatic == other.automatic && directory.onlyLooksDiffer(from: other.directory)
    }

    /// A delayed report from another household or a previous choice cannot
    /// move a workout to a different person. Nil explicitly means unassigned.
    public mutating func accept(_ candidate: Selection) -> Bool {
        guard candidate.resolve(in: directory) != nil,
              candidate.changed > (selection?.changed ?? .distantPast) else { return false }
        selection = candidate
        return true
    }
}
