import CryptoKit
import Foundation

/// The last good answers of one server to one login, in a folder of this phone: what the app shows while its gym can't be
/// reached. Rides and pictures have places of their own. What the coach says, and today's plan, are only worth something fresh.
public final class SavedAnswers: CompanionTransport, @unchecked Sendable {
    let folder: URL
    private let next: any CompanionTransport
    private let lock = NSLock()
    private var isOver = false, isTidy = false
    /// What nobody has looked at for this long is gone.
    private static let age: TimeInterval = 30 * 86_400

    public init(for address: CompanionAddress, accessID: UUID?, in base: URL = .applicationSupportDirectory, over next: (any CompanionTransport)? = nil) {
        folder = base.appending(path: "answers").appending(path: address.scope + (accessID.map { "." + $0.uuidString } ?? ""))
        self.next = next ?? CompanionRequestPolicy.transport
    }

    /// Passes a request on and keeps a good answer.
    public func companionData(for request: URLRequest) async throws -> (Data, URLResponse) {
        let (data, response) = try await next.companionData(for: request)
        if (response as? HTTPURLResponse)?.statusCode == 200, let file = file(request) { keep(data, in: file) }
        return (data, response)
    }

    /// Answers only from what was kept.
    public var offline: any CompanionTransport { Offline(answers: self) }

    /// The last ones go. For good: an answer still on its way isn't kept any more either.
    public func forget(forGood: Bool = true) {
        lock.withLock {
            isOver = isOver || forGood
            try? FileManager.default.removeItem(at: folder)
        }
    }

    private func tidy() {
        guard !isTidy else { return }
        isTidy = true
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? [] {
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if date.timeIntervalSinceNow < -Self.age { try? FileManager.default.removeItem(at: file) }
        }
    }

    private struct Offline: CompanionTransport {
        let answers: SavedAnswers
        func companionData(for request: URLRequest) async throws -> (Data, URLResponse) {
            guard let file = answers.file(request), let url = request.url, let data = try? Data(contentsOf: file) else { throw URLError(.notConnectedToInternet) }
            return (data, HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    private func keep(_ data: Data, in file: URL) {
        lock.withLock {
            guard !isOver else { return }
            tidy()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            #if os(iOS)
            try? data.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            #else
            try? data.write(to: file, options: .atomic)
            #endif
            var place = file, values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? place.setResourceValues(values)
        }
    }

    private static let kept = ["summary", "activities", "movements", "custom-workouts"]
    private func file(_ request: URLRequest) -> URL? {
        guard request.httpMethod == "GET", let url = request.url, let start = url.path.range(of: "/v1/") else { return nil }
        let path = url.path[start.upperBound...].split(separator: "/")
        guard path.count > 2 && path[0] == "profiles" ? Self.kept.contains(String(path[2])) : ["movements", "week"].contains(path.first ?? "") else { return nil }
        let name = SHA256.hash(data: Data((url.path + "?" + (url.query ?? "")).utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
        return folder.appending(path: name + ".json")
    }
}
