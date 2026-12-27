import Foundation

/// Carries one request to a server and brings its answer back. Demo mode, saved answers and the tests each have their own.
public protocol GymTransport: Sendable {
    func answer(to request: URLRequest) async throws -> (data: Data, status: Int)
}

/// The network. It keeps nothing: no cookies, no cache, no logins. It also refuses to follow a redirect, because the key
/// must only ever go to the address that was typed.
public final class NetworkTransport: NSObject, GymTransport, URLSessionTaskDelegate {
    private let session: URLSession = {
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.urlCredentialStorage = nil
        settings.waitsForConnectivity = false
        return URLSession(configuration: settings)
    }()

    public func answer(to request: URLRequest) async throws -> (data: Data, status: Int) {
        let (data, response) = try await session.data(for: request, delegate: self)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    public func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                           newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// The last good answers of one server, in a folder of this phone. They are what the app shows without a connection.
public struct SavedAnswers: GymTransport {
    public let folder: URL
    public init(folder: URL) { self.folder = folder }

    private func file(_ url: URL) -> URL {
        folder.appendingPathComponent(ServerAddress.short(url.path + "?" + (url.query ?? ""))).appendingPathExtension("json")
    }

    func keep(_ data: Data, for url: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var place = file(url)
        #if os(iOS)
        try? data.write(to: place, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try? data.write(to: place, options: .atomic)
        #endif
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? place.setResourceValues(values)
    }

    public func forget() { try? FileManager.default.removeItem(at: folder) }

    public func answer(to request: URLRequest) async throws -> (data: Data, status: Int) {
        guard request.httpMethod == "GET", let url = request.url, let data = try? Data(contentsOf: file(url)) else {
            throw GymError.nothingSaved
        }
        return (data, 200)
    }
}

/// Passes requests on and keeps every good answer.
public struct KeepingTransport: GymTransport {
    let next: any GymTransport
    let saved: SavedAnswers
    public init(_ next: any GymTransport, saved: SavedAnswers) { self.next = next; self.saved = saved }

    public func answer(to request: URLRequest) async throws -> (data: Data, status: Int) {
        let answer = try await next.answer(to: request)
        if request.httpMethod == "GET", answer.status == 200, let url = request.url { saved.keep(answer.data, for: url) }
        return answer
    }
}
