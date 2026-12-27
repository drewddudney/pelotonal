import CryptoKit
import Foundation

/// Where a household's server answers. Phones only use HTTPS. Plain HTTP is accepted for a server on the same
/// computer, which is how the simulator reaches one during development.
public struct ServerAddress: Codable, Hashable, Sendable {
    public let url: URL

    /// Accepts what people type: with or without `https://`, with a port and with a path, such as `gym.example.org/home`.
    public init(_ text: String) throws {
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, !typed.contains(where: \.isWhitespace) else { throw GymError.badAddress }
        let hasScheme = typed.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
        guard var parts = URLComponents(string: hasScheme ? typed : "https://" + typed),
              let host = parts.host?.lowercased(), !host.isEmpty else { throw GymError.badAddress }
        let onThisComputer = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        if !hasScheme && onThisComputer { parts.scheme = "http" }
        let scheme = parts.scheme?.lowercased()
        guard scheme == "https" || (scheme == "http" && onThisComputer) else { throw GymError.notSecure }
        guard parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { throw GymError.badAddress }
        parts.scheme = scheme
        parts.host = host
        while parts.path.hasSuffix("/") { parts.path.removeLast() }
        guard !parts.path.contains(".."), let url = parts.url else { throw GymError.badAddress }
        self.url = url
    }

    /// The address as shown, without the scheme when it is the usual one.
    public var text: String {
        url.absoluteString.hasPrefix("https://") ? String(url.absoluteString.dropFirst(8)) : url.absoluteString
    }

    /// Names the folder with saved answers. It says nothing about the address itself.
    public var folderName: String { Self.short(url.absoluteString) }

    static func short(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }
}

/// The key one phone gets on the server's settings page.
public struct PhoneKey: Hashable, Sendable {
    public let text: String

    public init(_ typed: String) throws {
        let text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let rest = text.dropFirst(4)
        guard text.hasPrefix("hgc_"), rest.utf8.count == 43, rest.unicodeScalars.allSatisfy({
            ("a"..."z").contains($0) || ("A"..."Z").contains($0) || ("0"..."9").contains($0) || $0 == "_" || $0 == "-"
        }) else { throw GymError.badKey }
        self.text = text
    }
}
