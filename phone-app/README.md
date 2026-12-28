# The iPhone app

An optional app for the iPhone. It shows what you lifted and rode, from your own server, and you can build workouts in it. It can't
turn weight on and doesn't talk to the trainer.

**Not tried on a phone yet:** the app this comes from is used at home. This cut-down public version has only run in the simulator,
with made-up data and with the server from this repository. Saving to Apple Health is the least tested part: it has been built, but
nobody has saved a workout with it yet.

## What it shows

- **Home:** your week, the month's race, your last workouts and rides, and today's lift if one is planned on your server.
- **Lift:** every workout set by set, your progress week by week, your best sets, and all movements with their history. **+** builds a
  workout, which is then on the trainer under Custom Workouts. It never holds a weight: the trainer chooses that from what you lifted
  before.
- **Ride:** your rides with distance, power and heart rate zones, the race of the month and three challenges a week. Rides show up
  once a bike is connected to your server.
- **Friends:** what friends in other homes lifted and rode, once you turn it on under Profile. Add somebody by pasting or scanning their code,
  cheer them on and save their workouts: [docs/FRIENDS.md](../docs/FRIENDS.md). Scanning needs a real camera, so we couldn't try it.
- **Profile:** whose workouts you see, your server, Apple Health, and light or dark.

Without a connection you see what was loaded last.

## Look around first

**Look around without one** on the first page opens a demo with two made-up people, Alex and Sam. It needs no server and no
trainer. Leave it under **Profile**.

## What you need

- a Mac with Xcode 27 or newer. An older one may do, but we haven't tried it
- an iPhone with iOS 17 or newer. We have only seen it on iOS 26
- an Apple Account. With a free one the app stops working after 7 days and has to be installed again; with a paid
  developer account it lasts a year
- for your own workouts: the server from this repository, with an address that begins with `https`

There is no download and no App Store version. You build it for your own phone.

## Install it

1. Connect the iPhone to the Mac with a cable and trust the Mac.
2. Open `phone-app/HomeGymPhone.xcodeproj` in Xcode.
3. **Xcode → Settings → Apple Accounts:** add your account.
4. Open **App.xcconfig** in the list on the left and change `org.homegym.phone` to a name of your own, such as
   `org.example.yourname.gym`.
5. Click the project at the top left, then the target **HomeGym**, then **Signing & Capabilities**, and choose your **Team**.
6. Choose your iPhone at the top of the window. Does Xcode ask for Developer Mode? Turn that on in **Settings → Privacy & Security →
   Developer Mode** on the iPhone.
7. Press **Run**. If the iPhone doesn't trust the developer, allow it in **Settings → General → VPN & Device Management**.

After 7 days with a free account: connect the iPhone and press **Run** again. Your settings stay.

To try it without a phone, choose a simulator in step 6. It needs no account and no team.

## Connect it to your server

The phone needs an address that begins with `https`, and a key. [docs/HOUSEHOLD.md](../docs/HOUSEHOLD.md#5-phones-and-bikes-optional)
explains the ways to get an address. The easiest is a private [Tailscale](https://tailscale.com) network, with their app on the phone too.

1. On the computer with the server, open its settings page:

       python3 server/manage_gym.py --data ~/pelotonal-data dashboard

2. The page shows the **gym address**. Under **Connect** choose **iPhone** and whose workouts this phone may see or change. It then shows
   the key, one single time.
3. In the app tap **Connect to your server** and enter both.

The key is kept in the phone's keychain and goes to your server only. Is the phone lost? Take the key back on the same page.

When something is wrong, the app says what and what to do about it. The two usual reasons are that the phone isn't in the same private
network as the server, and a key that was copied incompletely.

## Apple Health

Off until you turn it on under **Profile → Apple Health**. You choose one person and whether past workouts go in too. The app then saves
their lifts and rides when you open it, an hour after they ended. It leaves out what a watch or another app has already saved, so
nothing counts twice. **Remove what this app saved** takes them all out again.

## What is not in it

- no notifications and no widgets
- nothing for the watch: [the watch app](../watch-app/README.md) is separate, and neither needs the other
- no planning: it shows today's lift when something else put one on your server
- pounds, miles and English only
- no pictures of the movements. Where the server has none, the app draws the muscles instead

## For developers

| Part | What it is |
| --- | --- |
| `App/` | The app: SwiftUI, Swift Charts and HealthKit, no other packages |
| `GymCore/` | A Swift package with everything that can be tested on a Mac: the server's answers, rides, race and challenges, building a workout, what goes into Health, the demo |
| `App.xcconfig` | The app's name, bundle identifier and version, each in this one place |
| `tools/make_icon.py` | Draws the icon |

    cd phone-app/GymCore && swift test
    xcodebuild -project phone-app/HomeGymPhone.xcodeproj -scheme HomeGym -destination 'generic/platform=iOS Simulator' build

The interface is described in [server/companion/README.md](../server/companion/README.md). To try the app against a server on the same Mac,
make a household without `--tailscale` or `--url` and enter `127.0.0.1:8750` in the simulator. Plain `http` works for this one address only.

The challenges aren't kept on the server. The phone and the bike each work them out from the same rides, in `Challenges.swift` and
`ChallengeRules.java`, so change both or neither.

A debug build opens any page right away, which is handy for screenshots: `-start demo -tab lift -page builder`. `DebugStart.swift`
has the list.

The pages, the keychain and `HealthSync.swift` (saving to Health) have no tests of their own.
