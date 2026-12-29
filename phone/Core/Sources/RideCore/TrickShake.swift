import Foundation

/// Recognizes a deliberate back-and-forth shake from gravity-free acceleration.
/// Steering tilt and a single road bump do not count as a trick gesture.
public struct TrickShake: Sendable {
    private var impulse: (x: Double, y: Double, z: Double, at: Double)?
    private var lastTrick = -Double.infinity
    public init() {}
    public mutating func reset() { impulse = nil; lastTrick = -Double.infinity }
    public mutating func sample(x: Double, y: Double, z: Double, at: Double) -> Bool {
        guard x.isFinite, y.isFinite, z.isFinite, at.isFinite else { impulse = nil; return false }
        guard at - lastTrick >= 0.7 else { return false }
        let magnitude = sqrt(x*x + y*y + z*z)
        guard magnitude >= 1.15 else {
            if let previous = impulse, at - previous.at > 0.4 { impulse = nil }
            return false
        }
        if let previous = impulse {
            let elapsed = at - previous.at
            let previousMagnitude = sqrt(previous.x*previous.x + previous.y*previous.y + previous.z*previous.z)
            let opposite = x*previous.x + y*previous.y + z*previous.z < -0.35*magnitude*previousMagnitude
            if elapsed >= 0.06 && elapsed <= 0.4 && opposite {
                impulse = nil; lastTrick = at; return true
            }
            if elapsed < 0.06 { return false }
        }
        impulse = (x,y,z,at); return false
    }
}
