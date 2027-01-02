# The bike's app

An app for the tablet of a **Peloton Bike+**. It shows and records your rides without a subscription and without a cloud. Not made or
approved by Peloton. "Peloton" and "Bike+" are used here only to say which machine it is for.

> [!CAUTION]
> It can change the resistance while you ride, if you turn that on. Read [Safety](#safety) first. You use it at your own risk.

## What it does

- **Free rides.** Time, distance, power, cadence, resistance, speed and calories, with a power chart. A ride starts when you pedal.
- **History.** A calendar, all rides, records and the charts of every ride.
- **People.** Everybody gets a profile, with their own rides, goal and savings fund.
- **A race between riders** (optional). Off until you turn it on in the Control Center, under **Race**. You choose what counts: distance,
  calories, ride time, the number of rides, or points for time in the heart rate zones. Two riders can add three challenges a week.
- **Heart rate** from a Bluetooth strap, with zones. For those, tap **Heart rate** and set your max heart rate or your age.
  Without it there are no zones, and the app says so.
- **Auto resistance.** Holds one resistance, or changes between two every two minutes. Off until you turn it on, for that ride only.
- **Scenic rides.** YouTube videos of roads that run as fast as you pedal.
- **Watch and Music.** Streaming sites and YouTube Music as ordinary web pages with your own accounts. If you like, a show pauses when you
  pedal too slowly.
- **Home server** (optional). The people, the goals and the race of your home come from it, every ride and its chart is kept on it, and a new
  or reset bike gets its rides back. **My Gym** shows what was lifted on the other machines.

Speed and distance are worked out from your power, for a flat road without wind (`RoadSpeed.java`). They aren't Peloton's numbers.

## Only the Bike+

The app reads the sensors through Peloton's own service on the tablet. On anything else, also the first Peloton Bike, it opens but shows no
readings. It knows version code 3002001 of that service; with any other version Auto resistance stays off. A Peloton update can stop all of
this at any time.

## Safety

Resistance that goes up while you stand on the pedals can hurt you. The app does this about it:

- Auto resistance is off at every start, and you turn it on for one ride.
- **The knob wins.** Turn it and Auto stops. It goes on only when you put the knob back on the target yourself, or tap Auto.
- It never raises anything in the first two minutes, or before you have pedaled steadily at 50 rpm or more. Below 30 rpm it asks for nothing.
- It goes one point at a time, two points a second at most, and never above the maximum you set for each rider.
- It stops when the bike doesn't confirm a change within 1.5 seconds, when readings get old, and when the bike reports a fault. After that
  you have to turn it on again.
- When you pause or end, it sends nothing more. **The resistance stays where it is**, it doesn't drop to zero.
- One place sends commands (`RideService`), and only one kind: a resistance from 0 to 100. The bike's service has other commands, and some
  of them can erase its calibration or serial number. Never try them out. The rules are in `AutoResistance.java`, with tests.
- A build for the emulator (below) never sends a command to a bike.

None of this is a safety system. Ride with Auto off first and check that the readings are right. The first time with Auto, set a low
maximum and keep a hand near the knob. Pushing the knob down is the bike's own brake and doesn't need the app. Keep children and pets away from
the wheel and the pedals.

## Build it

JDK 17 and the Android SDK with platform 37.2. The first build fetches GeckoView (Firefox's engine), so the app is about 110 MB. In this folder:

    ./gradlew :ride-together:testDebugUnitTest :assembleDebug

For the bike you want a release build, signed with a key of your own. Make one and keep a copy somewhere safe, because every update has to be
signed with the same key:

    keytool -genkeypair -keystore pelotonal-bike.jks -alias bike -keyalg RSA -keysize 4096 -validity 10000

Copy `app.properties.example` to `app.properties` and fill in the key. You can also choose the app's id there. Git ignores the file and the key.
Then `./gradlew :assembleRelease`; the app is in `build/outputs/apk/release/`.

## Try it without a bike

On an emulator with a 1920 x 1080 screen, arm64 and Android 10 or newer. This build is an app of its own beside the real one:

    ./gradlew :assembleDebug -PrideQa=true
    adb install -r build/outputs/apk/debug/bike-app-debug.apk
    BIKE=app.homegym.bike.qa/app.homegym.bike.MainActivity
    adb shell am start -n $BIKE --ez demo true                    # Alex and Sam, with six weeks of rides
    adb shell am start -n $BIKE --es race distance --ez challenges true
    adb shell am start -n $BIKE --ei watts 165 --ei cadence 84 --ei resistance 38 --ei heart 142
    adb shell am start -n $BIKE --ez still true                   # stops the made-up readings
    adb shell am start -n $BIKE --ez picture true                 # doesn't call them made up, for pictures of the app

The demo works while there are no profiles yet. Rides with made-up readings never go to a server.

## Put it on the bike

At your own risk. It can cost you Peloton's warranty or support.

1. Turn on developer options and USB debugging in the Android settings of the tablet.
2. Connect a computer with `adb` (from Android's [SDK Platform Tools](https://developer.android.com/tools/releases/platform-tools)), allow it
   on the tablet, and check with `adb devices` that it is the bike.
3. Download `pelotonal-bike-….apk` from the newest **bike app** in [Releases](https://github.com/drewddudney/pelotonal/releases?q=bike) and install
   it: `adb install -r pelotonal-bike-….apk`. Or [build it](#build-it) and install `build/outputs/apk/release/bike-app-release.apk`. Stay with
   one of the two: they are signed with different keys.
4. Open **Pelotonal** and make a profile, or connect your home server.

Peloton's app stays installed. If you want the bike to start with this one, open Control Center and **Home Setup**.

**Updates.** Install the next version the same way, or without a cable: on the bike open Apps, **Updates**, **Pair a Mac**, then
`../tools/bike-link.py pair <code>` once and `../tools/bike-link.py push` for every version (Python 3; the rider taps **Install**). Android
needs room for an update several times over; the tool says when the bike is too full. Your rides stay.

**Going back.** Apps, **This Bike**, **Home App** opens Android's setting: choose the bike's own home app there. To remove this app use
`adb uninstall app.homegym.bike`. **That deletes the rides stored on the bike.** You also have to uninstall when you change to a build with
another key.

## The home server

On the bike, open Control Center and **My Gym**. Type the address that My Gym shows beside the code, such as `gym.example.org` or
`10.0.0.20:8443`; it has to answer over HTTPS. With a certificate Android doesn't know, such as one the server made itself, the app shows
the **check number** of what answered and goes on only when you say it's the number on your server. Then type the code the server made for
this bike. Neither the code nor anything else is sent before the certificate is accepted. **Address** at the bottom changes it later.

The server gets the summary of each saved ride (title, time, distance, work, heart rate and zones), its chart, your goals and funds. Deleting
a ride deletes it in both places.

## Your data

Rides, charts and settings stay in the app on the bike and, if you connect one, on your home server. There is no account and no tracking. The
sites you open in Watch, Music and Scenic see what any browser shows them.

## A build with your home in it

A new bike can know your people, race and server without typing. Copy `../ride-together/household.example.json` to
`../ride-together/src/private/assets/household.json` (git ignores the folder), change it, and build with `-PridePrivate=true`. Every part may be
left out, and what your home server says wins.

| Field | What |
| --- | --- |
| `timeZone` | The home's time zone, for days, weeks and months |
| `server.address`, `server.certificate` | The address to suggest, and the SHA-256 of its certificate (64 hex digits), which is then trusted without asking |
| `riders[]` | `id` (their rides are kept under it: never change it), `name`, `color`, `slot` (0 or 1, the watch), `maxResistance`, `fund` (its name) |
| `race.challengesFrom` | The Monday of the first week with challenges |
| `race.months[]` | From month `from` on: `counts` (`distance`, `calories`, `time`, `rides`, `points`, or `move` for the calories of the watch), `challenges`, `dollars` for the winner's fund, `percent` of their score that counts, by rider |

## A watch or another app

The bike sends its power, cadence and resistance as a standard Bluetooth power meter and indoor bike (services 1818 and 1826). It also has a
service of its own, `C0DE0001-7269-6465-746F-676574686572`, for a watch app that sends heart rate and shows the ride.

**Apple Watch** in Control Center has to be on, and the rider needs one of the two watches in **Edit Profile**. There is no pairing and no
password: anybody in Bluetooth range can read this and can pause or end a ride. Nobody can change the resistance this way. Turn
it off if you don't use it.

The wearer is 0 for the first watch and 1 for the second. Numbers are little-endian. In the ids only the first eight characters change.

| Characteristic | Way | Bytes |
| --- | --- | --- |
| `C0DE0002` heart | write | 1, wearer, bpm |
| `C0DE0003` ride | read, notify | 2, state, wearer, mode, seconds (4 bytes), ride number (4 bytes) |
| `C0DE0004` music | read, notify | `playing\|title\|artist\|service` in UTF-8, 180 bytes at most |
| `C0DE0005` command | write | 3, command, wearer |
| `C0DE0006` profile | write | 4, wearer, max heart rate |

- State: 0 none, 1 ready, 2 recording, 3 paused, 4 saved, 5 discarded. Mode: 0 free, 1 class, 2 with a video, 3 game.
- Command: 1 pause, 2 go on, 3 end and save, 4 end and discard, 10 play or pause music, 11 next, 12 previous.

The bike ignores heart rate and commands that carry the other rider's number.

## Not in here

Peloton's classes and accounts, games, streaming services' logos and photos of roads: the scenery is drawn by the app, and streaming sites are
listed by name. A build may add such things of its own in one place (`Extras.java`); the app works the same without.

## Where things are

This folder only makes the app; the code is in `../ride-together/src/main/java`.

| | What |
| --- | --- |
| `BikeTelemetry`, `BikePacketReader`, `BikeHardware` | Read the bike |
| `RideService`, `RideEngine` | The ride, also while another screen is in front |
| `AutoResistance` | When the resistance may change |
| `HomeServer`, `HomeClient`, `HomeAnswer`, `HomeOutbox` | The home server |
| `Race`, `Prize`, `CalorieRace`, `ChallengeRules` | The race and its weekly challenges |
| `MainActivity`, `*Screen` | The pages |
| `WatchBroadcast`, `BlePackets` | Bluetooth for watches and other apps |

The typeface is Inter, under the [Open Font License](../ride-together/src/main/assets/OFL-Inter.txt). GeckoView is under the Mozilla Public
License 2.0. Gradle downloads it with the libraries it needs from Google; they end up in the app and aren't part of this repository.
