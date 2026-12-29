#if DEBUG
import Foundation
import RideCore

/// A stand-in bike for the simulator, which has no Bluetooth: Debug builds launched with `-bikeDemo <scene>` get a
/// Ride Together bike that publishes v2 ride-state and now-playing packets (encoded and parsed with the real
/// `BikePackets` functions, through `BikeSensor`) and answers ride and music commands the way the bike does. The
/// workout runs on a demo clock instead of HealthKit, and nothing is saved to Health. Release builds don't contain it.
///
/// Pass a server profile key as -bikeDemoWearer and -bikeDemoRider. The
/// autostart scene begins armed, then publishes a recording. The lift scene
/// publishes a Tonal workout. With -bikeDemoAct save either machine reports
/// completion after 2.5 seconds.
final class BikeDemo {
    enum Scene: String { case ready, autostart, metrics, controls, music, end, offline, lift, unassigned }

    static let scene: Scene? = UserDefaults.standard.string(forKey: "bikeDemo").flatMap(Scene.init(rawValue:))
    /// Uses the same directory decoder as the phone, with no radio, Health
    /// access, saved assignments or transfers to an actual paired device.
    static let directory: HouseholdDirectory = {
        let json = #"{"version":1,"user":{},"profiles":[{"name":"Alex","key":"alex","canWrite":true,"watchSlot":0},{"name":"Sam","key":"sam","canWrite":false,"watchSlot":1},{"name":"Kai","key":"kai","canWrite":false}]}"#
        let address = try! CompanionAddress("https://gym.example")
        return try! HouseholdDirectory(account: JSONDecoder().decode(GymMe.self, from: Data(json.utf8)), address: address)
    }()
    static var cyclist: Rider {
        directory.rider(key: UserDefaults.standard.string(forKey: "bikeDemoRider")?.lowercased()) ?? directory.riders[0]
    }
    static var profile: WatchProfile {
        let wearer = directory.rider(key: UserDefaults.standard.string(forKey: "bikeDemoWearer")?.lowercased()) ?? cyclist
        return WatchProfile(directory: directory, selection: .init(scope: directory.scope, ownerID: wearer.id),
                            automatic: !UserDefaults.standard.bool(forKey: "bikeDemoManual"))
    }
    /// A lift's moment (TonalLink.simulateLift) and the page to open on ("controls", "music" or "place").
    static let moment = UserDefaults.standard.string(forKey: "bikeDemoMoment") ?? ""
    static let small = UserDefaults.standard.bool(forKey: "bikeDemoSmall")
    static let page = UserDefaults.standard.string(forKey: "bikeDemoPage")
    static let act: String? = UserDefaults.standard.string(forKey: "bikeDemoAct")
    /// 220 minus 35: zones to colour the demo heart rate.
    static let maxHeart = 185
    private static let session: UInt32 = 0x5A17_C0DE
    private static let tracks = [("Midnight City", "M83"), ("Dog Days Are Over", "Florence + The Machine"),
                                 ("Levitating", "Dua Lipa"), ("Blinding Lights", "The Weeknd")]

    let scene: Scene
    private weak var sensor: BikeSensor?
    private let rider: Rider
    private var state: BikeRideState
    private var playing: BikeNowPlaying?
    private var track = 0
    private var bikeClock = RideClock()
    private var timer: Timer?
    private var lastPublished = Date.distantPast

    init(scene: Scene, sensor: BikeSensor) {
        self.scene = scene
        self.sensor = sensor
        rider = Self.cyclist
        state = BikeRideState(phase: .none, rider: rider, mode: .free, session: 0)
    }

    /// Where the demo workout's clock starts: a ride already under way, for the screenshots of its pages.
    var seedElapsed: TimeInterval { scene == .autostart ? 0 : 23 * 60 + 41 }
    var showsStartMoment: Bool { scene == .autostart }
    /// The start moment stays up long enough to capture in the autostart scene.
    var startMomentHold: TimeInterval { scene == .autostart ? 30 : 2.6 }

    func start() {
        guard let sensor, scene != .offline, scene != .lift, scene != .unassigned else { sensor?.demoLink(connected: false); return }
        sensor.demoLink(connected: true)
        playing = song(playing: true)
        publishMusic()
        if scene == .ready {
            state.phase = .armed
            publish()
        } else if scene == .autostart {
            state.phase = .armed
            publish()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                self.state.phase = .recording; self.state.session = Self.session
                self.bikeClock.resume(at: .now)
                self.publish()
            }
        } else {
            bikeClock.seek(to: seedElapsed + 3, at: .now); bikeClock.resume(at: .now)
            state.phase = .recording; state.session = Self.session
            publish()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tick() }
    }

    /// Something the bike does by itself (see `act`).
    func bikeAct(_ act: String) {
        switch act {
        case "save" where state.inProgress:
            state.phase = .saved; bikeClock.pause(at: .now); publish()
        case "discard" where state.inProgress:
            state.phase = .discarded; bikeClock.pause(at: .now); publish()
        case "reconnect":
            // The link drops (the watch forgets the ride state) and comes back to the same ride.
            sensor?.demoLink(connected: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                self.sensor?.demoLink(connected: true)
                self.publish(); self.publishMusic()
            }
        case "lateSave":
            sensor?.demoLink(connected: false)
            state.phase = .saved; bikeClock.pause(at: .now)
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let self else { return }
                self.sensor?.demoLink(connected: true)
                self.publish(); self.publishMusic()
            }
        default:
            break
        }
    }

    /// Steady, slightly varying demo heart rate (zone 3 for a max of 185).
    func heart(at date: Date) -> Double { (149 + 4 * sin(date.timeIntervalSince1970 / 9)).rounded() }

    /// A command from the watch, applied as the bike would (a moment later), then notified.
    func received(_ command: BikeCommand) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            switch command {
            case .pause where self.state.phase == .recording:
                self.state.phase = .paused; self.bikeClock.pause(at: .now); self.publish()
            case .resume where self.state.phase == .paused:
                self.state.phase = .recording; self.bikeClock.resume(at: .now); self.publish()
            case .endAndSave where self.state.inProgress:
                self.state.phase = .saved; self.bikeClock.pause(at: .now); self.publish()
            case .endAndDiscard where self.state.inProgress:
                self.state.phase = .discarded; self.bikeClock.pause(at: .now); self.publish()
            case .playPause:
                self.playing?.playing.toggle(); self.publishMusic()
            case .nextTrack:
                self.track = (self.track + 1) % Self.tracks.count; self.playing = self.song(playing: true); self.publishMusic()
            case .previousTrack:
                self.track = (self.track + Self.tracks.count - 1) % Self.tracks.count; self.playing = self.song(playing: true); self.publishMusic()
            default:
                break
            }
        }
    }

    private func tick() {
        let now = Date()
        guard state.phase == .recording else { return }
        let t = now.timeIntervalSince1970
        var reading = BikeReading()
        reading.watts = TimedMetric((181 + 9 * sin(t / 7)).rounded(), at: now)
        reading.cadence = TimedMetric((87 + 3 * sin(t / 5)).rounded(), at: now)
        reading.resistance = TimedMetric(36, at: now)
        sensor?.demoReading(reading)
        // Like the bike: the state again every 5 s while recording, with the elapsed time.
        if now.timeIntervalSince(lastPublished) >= 5 { publish() }
    }

    private func song(playing: Bool) -> BikeNowPlaying {
        BikeNowPlaying(playing: playing, title: Self.tracks[track].0, artist: Self.tracks[track].1, service: "Spotify")
    }
    private func publish() {
        state.elapsed = UInt32(bikeClock.elapsed(at: .now))
        lastPublished = Date()
        sensor?.receiveRideState(BikePackets.rideStatePacket(state))
    }
    private func publishMusic() {
        sensor?.receiveNowPlaying(BikePackets.nowPlayingPacket(playing))
    }
}
#endif
