import Foundation

/// What the page of a home shows a new phone as a QR code: `homegym://connect/gym.example.org/home#hgc_…`, its address (always
/// https) and the key made for this phone. `phone_link` in server/companion/installation.py writes it.
public struct GymLink: Equatable, Sendable {
    public let address: CompanionAddress
    public let key: String

    public init?(_ text: String) {
        let start = "homegym://connect/", text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix(start) else { return nil }
        let parts = text.dropFirst(start.count).split(separator: "#", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].contains("://"),
              parts[1].range(of: "^hgc_[A-Za-z0-9_-]{43}$", options: .regularExpression) != nil,
              let address = try? CompanionAddress("https://" + parts[0]) else { return nil }
        self.address = address
        key = String(parts[1])
    }
}
