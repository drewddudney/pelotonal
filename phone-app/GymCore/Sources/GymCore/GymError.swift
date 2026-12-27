import Foundation

/// Everything that can go wrong between the phone and the server, in words for the screen.
public enum GymError: Error, LocalizedError, Equatable, Sendable {
    /// What was typed isn't an address.
    case badAddress
    /// `http://` to another device.
    case notSecure
    /// What was typed doesn't look like a phone key.
    case badKey
    /// The server doesn't know this key (any more).
    case wrongKey
    /// The key is known, but it may not see or change this.
    case notAllowed
    /// Something answered, but it isn't a Pelotonal server.
    case notAGymServer
    /// The server was set up with another address and refuses this one.
    case otherName
    /// The phone has no connection at all.
    case offline
    /// Nobody has this name.
    case unknownName
    /// The computer is there, the server isn't.
    case refused
    /// No answer.
    case timedOut
    /// The certificate isn't trusted.
    case untrusted
    /// The server is up, but the part with the workouts isn't.
    case notReady
    /// Another refusal, with the server's own words.
    case server(status: Int, message: String)
    /// An answer in a form this app doesn't know.
    case unreadable(String)
    /// Nothing was saved for this page yet.
    case nothingSaved
    /// The phone's keychain didn't take the key.
    case keyNotKept

    public var title: String {
        switch self {
        case .badAddress, .notSecure: return "Check the address"
        case .badKey, .wrongKey: return "Check the key"
        case .notAllowed: return "Not allowed"
        case .notAGymServer, .otherName: return "Wrong address"
        case .offline: return "You’re offline"
        case .unknownName, .refused, .timedOut: return "Can’t reach your server"
        case .untrusted: return "Connection isn’t secure"
        case .notReady: return "Server isn’t ready"
        case .server, .unreadable, .nothingSaved, .keyNotKept: return "That didn’t work"
        }
    }

    public var errorDescription: String? {
        switch self {
        case .badAddress: return "Type the address the way the server printed it, such as gym.example.org or gym.example.org:8443."
        case .notSecure: return "The phone only talks to the server over https."
        case .badKey: return "A phone key starts with hgc_ and has 47 characters. Copy the whole key."
        case .wrongKey: return "The server doesn’t know this key. It was taken back or copied incompletely. Make a new one on the server’s settings page."
        case .notAllowed: return "This phone’s key doesn’t allow that. Change what it may do on the server’s settings page."
        case .notAGymServer: return "Something answered at this address, but it isn’t a gym server. Check the port and the path."
        case .otherName: return "The server was set up with a different address. Use the one it printed."
        case .offline: return "Turn on Wi-Fi or mobile data. The app tries again by itself."
        case .unknownName: return "Nobody answers to this name. Check the spelling. If the address belongs to a private network such as Tailscale, turn that on first."
        case .refused: return "The computer is there, but the server isn’t running. Start it and try again."
        case .timedOut: return "There was no answer. Check that the server is on and that this phone is on the same network, or on your private network such as Tailscale."
        case .untrusted: return "This phone doesn’t trust the server’s certificate. Use a certificate it knows, or install yours in Settings."
        case .notReady: return "The server answers, but its workouts aren’t available right now. The app tries again by itself."
        case .server(let status, let message):
            return message.isEmpty ? "The server refused (\(status)). Try again in a moment." : message
        case .unreadable(let what): return "The server’s answer is in a form this app doesn’t know (\(what)). One of the two may need an update."
        case .nothingSaved: return "Nothing is saved on this phone yet."
        case .keyNotKept: return "This phone couldn’t keep the key safely. Unlock it once and try again."
        }
    }

    /// Worth another try without anybody doing something in the app.
    public var passes: Bool {
        switch self {
        case .offline, .unknownName, .refused, .timedOut, .notReady: return true
        default: return false
        }
    }

    /// The key doesn't work any more, so saved answers must not be shown either.
    public var isRefusal: Bool { self == .wrongKey || self == .notAllowed }

    static func transport(_ error: Error) -> GymError {
        if let known = error as? GymError { return known }
        switch (error as? URLError)?.code {
        case .notConnectedToInternet?, .dataNotAllowed?, .internationalRoamingOff?: return .offline
        case .cannotFindHost?, .dnsLookupFailed?: return .unknownName
        case .cannotConnectToHost?: return .refused
        case .secureConnectionFailed?, .serverCertificateUntrusted?, .serverCertificateHasBadDate?, .serverCertificateNotYetValid?,
             .serverCertificateHasUnknownRoot?, .clientCertificateRejected?, .appTransportSecurityRequiresSecureConnection?:
            return .untrusted
        default: return .timedOut
        }
    }

    static func status(_ status: Int, message: String) -> GymError {
        switch status {
        case 401: return .wrongKey
        case 403: return .notAllowed
        case 421: return .otherName
        case 502...504: return .notReady
        default: return .server(status: status, message: message)
        }
    }
}
