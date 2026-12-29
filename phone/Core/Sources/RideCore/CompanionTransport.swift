import Foundation

/// Both clients build and validate their own requests. The transport owns
/// only delivery and can be replaced without installing URL handlers.
public protocol CompanionTransport: Sendable {
    func companionData(for request: URLRequest) async throws -> (Data, URLResponse)
}

extension URLSession: CompanionTransport {
    public func companionData(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await data(for: request, delegate: CompanionRequestPolicy.shared)
    }
}

/// Both companion services use explicit addresses and per-request
/// credentials. No shared cookies, stored logins or redirect destinations.
final class CompanionRequestPolicy: NSObject, URLSessionTaskDelegate {
    static let shared = CompanionRequestPolicy()
    static let transport: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        return URLSession(configuration: config)
    }()

    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
