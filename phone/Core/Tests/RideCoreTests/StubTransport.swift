import Foundation
@testable import RideCore

/// Each test owns its replies. No request can reach the network, even on
/// watchOS where URLSession can ignore custom URLProtocol handlers.
final class StubTransport: CompanionTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var pages: [Data] = []
    private var data = Data()
    private var status = 200
    private var failure: Error?
    private var request: URLRequest?

    var last: URLRequest? { lock.withLock { request } }
    var lastBody: Data? { last?.httpBody }
    var fail: Error? {
        get { lock.withLock { failure } }
        set { lock.withLock { failure = newValue } }
    }

    func reset() { reply(pages: []) }

    func reply(_ text: String, status: Int = 200) {
        lock.withLock {
            pages = []
            data = Data(text.utf8)
            self.status = status
            failure = nil
        }
    }

    func reply(pages responses: [String]) {
        lock.withLock {
            pages = responses.map { Data($0.utf8) }
            data = Data()
            status = 200
            failure = nil
            request = nil
        }
    }

    func companionData(for request: URLRequest) async throws -> (Data, URLResponse) {
        try lock.withLock {
            self.request = request
            if let failure { throw failure }
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
            else { throw URLError(.badURL) }
            return (pages.isEmpty ? data : pages.removeFirst(), response)
        }
    }
}
