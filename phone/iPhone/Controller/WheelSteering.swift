import CoreMotion
import Foundation
import RideCore

/// Steering-wheel maths, kept pure so it can be checked on its own.
enum WheelMath {
    static let deadzone = 6.0
    static let fullLock = 50.0
    /// Light smoothing: each 60 Hz sample moves the angle 35% of the way (a time constant of about 40 ms).
    static let smoothing = 0.35
    /// Send at most 30 times a second, and only for a change of at least 0.02.
    static let minInterval = 1.0 / 30
    static let minChange = 0.02

    /// The wheel angle in degrees, in the plane of the screen, from device-motion gravity (device axes: x right and y
    /// up in portrait, z out of the screen). Turning the phone clockwise as you look at it increases it, whichever
    /// landscape way round it's held, and leaning the phone back doesn't change it.
    static func angle(gx: Double, gy: Double) -> Double { atan2(gy, gx) * 180 / .pi }

    /// a − b, wrapped into −180…180.
    static func delta(_ a: Double, from b: Double) -> Double {
        var d = (a - b).truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 } else if d < -180 { d += 360 }
        return d
    }

    /// −1 (full left) … 1 (full right) from the tilt away from the zero point.
    static func steer(tilt: Double) -> Double {
        let size = abs(tilt)
        guard size > deadzone else { return 0 }
        let amount = min(1, (size - deadzone) / (fullLock - deadzone))
        // A gentle center while preserving full steering for tight corners.
        return (tilt < 0 ? -1 : 1) * pow(amount, 1.25)
    }

    /// How far the phone is from level in landscape (either way round), in degrees: what "Hold it level" shows.
    static func level(_ angle: Double) -> Double {
        let a = delta(angle, from: 0), b = delta(angle, from: 180)
        return abs(a) < abs(b) ? a : b
    }

    /// Upright enough to steer: not lying flat (gravity mostly through the screen).
    static func isUpright(gz: Double) -> Bool { abs(gz) < 0.85 }

    /// Whether a new value should go out now.
    static func shouldSend(_ value: Double, last: Double, elapsed: TimeInterval) -> Bool {
        guard elapsed >= minInterval else { return false }
        if value == last { return false }
        // The centre and full lock always go out exactly, so the car straightens and locks precisely.
        return abs(value - last) >= minChange || value == 0 || abs(value) == 1
    }
}

/// Tilt steering: device motion at 60 Hz on a private queue → smoothing → deadzone and lock → `steer` values, sent at
/// up to 30 Hz when they change by 0.02 or more. "Hold it level" sets the zero point (on its own after a steady 1.2 s
/// near level, or at once with `calibrate()`). The link releases controls when the mode changes.
/// Only UI readings and trick gestures go to the main actor.
final class WheelSteering: @unchecked Sendable {
    struct Reading: Equatable, Sendable {
        /// Degrees from the zero point (from level before calibration).
        var tilt = 0.0
        /// −1…1, what's being sent.
        var steer = 0.0
        /// Degrees from level in landscape, for the calibration gauge.
        var level = 0.0
        var upright = true
        var calibrated = false
        /// 0…1 through the steady hold that sets the zero point.
        var steady = 0.0
    }

    /// The UI's view of the wheel, about 60 times a second, on the main actor.
    var onReading: (@MainActor (Reading) -> Void)?
    /// A value to send; called on the steering queue.
    var send: (@Sendable (Double, String?) -> Void)?
    var onShake: (@MainActor () -> Void)?
    private var shake = TrickShake()

    static let isAvailable = CMMotionManager().isDeviceMotionAvailable

    private let manager = CMMotionManager()
    private let operations: OperationQueue
    private let queue = DispatchQueue(label: AppBuild.id + ".arcade.steering", qos: .userInteractive)
    private var running = false
    private var session: String?
    #if PREVIEW
    private var synthetic: DispatchSourceTimer?
    #endif
    private var smoothed: Double?
    private var zero: Double?
    private var steadySince: TimeInterval?
    private var steadyAnchor = 0.0
    private var lastSentAt: TimeInterval = 0
    private var lastSent = 0.0

    init() {
        operations = OperationQueue()
        operations.underlyingQueue = queue
        operations.maxConcurrentOperationCount = 1
    }

    /// Associate each sample with the controller session on this serial
    /// queue. A queued tilt must not borrow a newer session from the UI.
    func setSession(_ id: String?) {
        queue.async { [self] in
            guard session != id else { return }
            session = id
            lastSent = 0
            lastSentAt = 0
        }
    }

    /// Starts reading device motion (no-op if already running or there's no motion hardware).
    func start() {
        queue.async { [self] in
            guard !running else { return }
            running = true
            smoothed = nil
            steadySince = nil
            shake.reset()
            guard manager.isDeviceMotionAvailable else {
                arcadeLog.info("steering: no motion hardware here")
                return
            }
            manager.deviceMotionUpdateInterval = 1.0 / 60
            manager.startDeviceMotionUpdates(to: operations) { [weak self] motion, _ in
                guard let self, self.running, let motion else { return }
                let g = motion.gravity, a = motion.userAcceleration
                if self.shake.sample(x: a.x, y: a.y, z: a.z, at: motion.timestamp) {
                    DispatchQueue.main.async { [weak self] in
                        MainActor.assumeIsolated { self?.onShake?() }
                    }
                }
                self.feed(gx: g.x, gy: g.y, gz: g.z)
            }
            arcadeLog.info("steering: tilt on")
        }
    }

    func stop() {
        queue.async { [self] in
            guard running else { return }
            running = false
            if lastSent != 0 { send?(0, session) }
            lastSent = 0
            lastSentAt = 0
            shake.reset()
            manager.stopDeviceMotionUpdates()
            #if PREVIEW
            synthetic?.cancel()
            synthetic = nil
            #endif
            arcadeLog.info("steering: tilt off")
        }
    }

    /// Sets the zero point to the way the phone is held now.
    func calibrate() {
        queue.async { [self] in
            guard let smoothed else { return }
            setZero(smoothed)
        }
    }

    /// Forgets the zero point ("Recenter").
    func resetCalibration() {
        queue.async { [self] in
            zero = nil
            steadySince = nil
            lastSent = 0
            lastSentAt = 0
            send?(0, session)
        }
    }

    #if PREVIEW
    /// A stand-in for the motion sensors in the simulator: a phone held level for 2 s (so "Hold it level" completes),
    /// then turned smoothly left and right to ±`amplitude`°, or held at a fixed tilt.
    func startSynthetic(amplitude: Double = 40, period: Double = 4, hold: Double? = nil) {
        queue.async { [self] in
            synthetic?.cancel()
            running = true
            let start = ProcessInfo.processInfo.systemUptime
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / 60)
            timer.setEventHandler { [weak self] in
                guard let self, self.running else { return }
                let t = ProcessInfo.processInfo.systemUptime - start
                let tilt = hold ?? (t < 2 ? 0 : amplitude * sin(2 * .pi * (t - 2) / period))
                // Landscape, home indicator on the right: level is 180°; leaning back 25°.
                let a = (180 + tilt) * .pi / 180
                self.feed(gx: cos(a) * 0.9, gy: sin(a) * 0.9, gz: -0.42)
            }
            synthetic = timer
            timer.resume()
            arcadeLog.info("steering: synthetic tilt (simulator stand-in)")
        }
    }

    #endif

    // MARK: - On `queue`

    private func setZero(_ angle: Double) {
        zero = angle
        steadySince = nil
        arcadeLog.info("steering: zero set (\(String(format: "%.1f", WheelMath.level(angle)), privacy: .public)° from level)")
    }

    private func feed(gx: Double, gy: Double, gz: Double) {
        let raw = WheelMath.angle(gx: gx, gy: gy)
        let upright = WheelMath.isUpright(gz: gz)
        let angle: Double
        if let s = smoothed { angle = s + WheelMath.smoothing * WheelMath.delta(raw, from: s) } else { angle = raw }
        smoothed = angle
        let now = ProcessInfo.processInfo.systemUptime
        var reading = Reading(level: WheelMath.level(angle), upright: upright)

        if let zero {
            reading.calibrated = true
            reading.tilt = WheelMath.delta(angle, from: zero)
            // Flat on a table: hold the wheel straight rather than read noise.
            reading.steer = upright ? WheelMath.steer(tilt: reading.tilt) : 0
            if WheelMath.shouldSend(reading.steer, last: lastSent, elapsed: now - lastSentAt) {
                lastSent = reading.steer
                lastSentAt = now
                send?(reading.steer, session)
            }
        } else {
            // "Hold it level": steady within 1.5° for 1.2 s, upright and within 12° of level, sets the zero point.
            reading.tilt = reading.level
            if upright, abs(reading.level) < 12 {
                if let since = steadySince, abs(WheelMath.delta(angle, from: steadyAnchor)) < 1.5 {
                    reading.steady = min(1, (now - since) / 1.2)
                    if reading.steady >= 1 {
                        setZero(angle)
                        reading.calibrated = true
                        reading.tilt = 0
                    }
                } else {
                    steadySince = now
                    steadyAnchor = angle
                }
            } else {
                steadySince = nil
            }
        }

        if let onReading {
            let r = reading
            DispatchQueue.main.async { MainActor.assumeIsolated { onReading(r) } }
        }
    }
}
