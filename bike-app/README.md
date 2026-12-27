# The bike's app

An app for the tablet of a **Peloton Bike+**. It shows and records your rides without a subscription and without a cloud. Not made or
approved by Peloton. "Peloton" and "Bike+" are used here only to say which machine it is for.

> [!CAUTION]
> The app this one comes from is used on our own Bike+. **This cut-down public version has only run on an emulator, with made-up
> readings.** It can change the resistance while you ride, if you turn that on. Read [Safety](#safety) first. You use it at your own risk.

## What it does

- **Free rides.** Time, distance, power, cadence, resistance, speed and calories, with a power chart. A ride starts when you pedal.
- **History.** A calendar, all rides, records and the charts of every ride.
- **People.** Everybody gets a profile. Two or more get a monthly board and weekly challenges.
- **Heart rate** from a Bluetooth strap, with zones and points. For those, tap **Heart rate** and set your max heart rate or your age.
  Without it there are no zones and no points, and the app says so.
- **Auto resistance.** Holds one resistance, or changes between two every two minutes. Off until you turn it on, for that ride only.
- **Scenic rides.** YouTube videos of roads that run as fast as you pedal.
- **Watch and Music.** Streaming sites and YouTube Music as ordinary web pages with your own accounts. If you like, a show pauses when you
  pedal too slowly.
- **Home server** (optional). Shares ride summaries with [the server in this repository](../server/companion/README.md).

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
- One place sends commands (`RideService`), and only one kind: a resistance from 0 to 100. The bike's service
  has other commands, and some of them can erase its calibration or serial number. Never try them out. The rules are in `AutoResistance.java`,
  with tests.
- A debug build never sends a command to the bike.

None of this is a safety system. Ride with Auto off first and check that the readings are right. The first time with Auto, set a low
maximum and keep a hand near the knob. Pushing the knob down is the bike's own brake and doesn't need the app. Keep children and pets away from
the wheel and the pedals.

## Get the ready-made app

Download the newest `pelotonal-bike-….apk` from [Releases](https://github.com/drewddudney/pelotonal/releases?q=bike), about 100 MB. It's marked **Pre-release** because it has never run on a real
bike. Compare its SHA-256 with the one in the release text (`shasum -a 256 pelotonal-bike-*.apk`), then [put it on the bike](#put-it-on-the-bike).

The app doesn't look for updates by itself. For a newer version, download it and install it the same way. Your rides stay.

## Or build it yourself

JDK 17 and the Android SDK with platform 37.2. The first build fetches GeckoView (Firefox's engine), so the app is about 110 MB.

    ./gradlew :app:testDebugUnitTest :app:assembleDebug

For the bike you want a release build, signed with a key of your own (the ready-made app has ours). Make one and keep a copy somewhere safe, because
every update has to be signed with the same key:

    keytool -genkeypair -keystore pelotonal-bike.jks -alias bike -keyalg RSA -keysize 4096 -validity 10000

Put a file `signing.properties` in this folder. Git ignores it and the key:

    storeFile=pelotonal-bike.jks
    storePassword=...
    keyAlias=bike
    keyPassword=...

Then `./gradlew :app:assembleRelease`. The app is in `app/build/outputs/apk/release/`.

## Try it without a bike

On an emulator with a 1920 x 1080 screen, arm64 and Android 10 or newer:

    adb install app/build/outputs/apk/debug/app-debug.apk
    adb shell am start -n app.homegym.bike/.MainActivity --ez demo true     # Alex and Sam, with six weeks of rides
    adb shell am start -n app.homegym.bike/.MainActivity --ei watts 165 --ei cadence 84 --ei resistance 38 --ei heart 142
    adb shell am start -n app.homegym.bike/.MainActivity --ez still true    # stops the made-up readings

Only debug builds can do this. The demo works while there are no profiles yet. Rides with made-up readings never go to a server.

## Put it on the bike

At your own risk. It can cost you Peloton's warranty or support.

1. Turn on developer options and USB debugging in the Android settings of the tablet.
2. Connect a computer with `adb`, allow it on the tablet, and check with `adb devices` that it is the bike.
3. `adb install -r pelotonal-bike-0.1.2.apk`, with the name of the file you downloaded. Your own build is `app/build/outputs/apk/release/app-release.apk`.
4. Open **Pelotonal** and make a profile.

Peloton's app stays installed. If you want the bike to start with this one, open Control Center and **Home setup**.

**Going back.** Control Center, **Home app** opens Android's setting: choose the bike's own home app there. To remove this app use
`adb uninstall app.homegym.bike`. **That deletes the rides stored on the bike.** You also have to uninstall when you change between
the ready-made app, a release build of your own and a debug build, because they have different keys.

## Your data

Rides, charts and settings stay in the app on the bike. There is no account and no tracking. If you connect a home server, it gets your
goals and a summary of each saved ride (such as title, time, distance, work, heart rate and zones), but not the charts. The sites you open
in Watch, Music and Scenic see what any browser shows them.

To connect, set up [phones and bikes](../docs/HOUSEHOLD.md#5-phones-and-bikes-optional) on the server and make a code with `manage_gym.py ... bike`.
On the bike, open **Who's riding?**, tap **Connect a home server** and enter the address and the code. The bike has to reach that address,
and it has to be HTTPS with a certificate Android trusts. A self-signed one doesn't work.

## A watch or another app

The bike sends its power, cadence and resistance as a standard Bluetooth power meter and indoor bike (services 1818 and 1826). It also has a
service of its own, `C0DE0001-686F-6D65-6779-6D2D62696B65`, for a watch app that sends heart rate and shows the ride. **There is no such
watch app in this repository**; the one here is for the trainer. This is for people who want to write one.

**Watch link** in Control Center has to be on, and the rider needs Watch 1 or Watch 2 in **Edit profiles**. There is no pairing and no
password: anybody in Bluetooth range can read this and can pause or end a ride. Nobody can change the resistance this way. Turn
**Watch link** off if you don't use it.

The wearer is 0 for Watch 1 and 1 for Watch 2. Numbers are little-endian. In the ids only the first eight characters change.

| Characteristic | Way | Bytes |
| --- | --- | --- |
| `C0DE0002` heart | write | 1, wearer, bpm |
| `C0DE0003` ride | read, notify | 2, state, wearer, mode, seconds (4 bytes), ride number (4 bytes) |
| `C0DE0004` music | read, notify | `playing\|title\|artist\|service` in UTF-8, 180 bytes at most |
| `C0DE0005` command | write | 3, command, wearer |
| `C0DE0006` profile | write | 4, wearer, max heart rate |

- State: 0 none, 1 ready, 2 recording, 3 paused, 4 saved, 5 discarded. Mode: 0 free, 2 with a video.
- Command: 1 pause, 2 go on, 3 end and save, 4 end and discard, 10 play or pause music, 11 next, 12 previous.

The bike ignores heart rate and commands that carry the other rider's number.

## Not in here

Peloton's classes and accounts, games, a phone as a remote control, automatic updates and cloud sync. The scenery is drawn by the app, and
streaming sites are listed by name only.

## Where things are

| In `app/src/main/java/app/homegym/bike` | What |
| --- | --- |
| `BikeTelemetry`, `BikePacketReader`, `BikeHardware` | Read the bike |
| `RideService`, `RideEngine` | The ride, also while another screen is in front |
| `AutoResistance` | When the resistance may change |
| `GymSync`, `GymClient` | The home server |
| `MainActivity`, `*Screen` | The pages |
| `WatchBroadcast`, `BlePackets` | Bluetooth for watches and other apps |

The name is one line in `app/src/main/res/values/strings.xml`. The typeface is Barlow, under the
[Open Font License](app/src/main/assets/OFL-Barlow.txt). GeckoView is under the Mozilla Public License 2.0.
