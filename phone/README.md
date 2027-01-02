# The iPhone and Watch app

One app for the iPhone with its Apple Watch app and widgets. It shows what everybody in your home lifted and rode, from your own
server, and the Watch works the trainer and the bike from your wrist. There is no download: you build it for yourself with Xcode.

> [!CAUTION]
> **The Watch can turn the trainer's weight on.** Read [SAFETY.md](../SAFETY.md) first. Stand where you can see the trainer's screen, and
> look that nobody else has the cables in their hands.

## What it does

- **Home** shows your time by activity. Tap an activity for its daily chart and workout details. Connect Apple Health on Home to
  include workouts from other apps and see today’s rings. The gym calendar and your plan follow the overview.
- **Lift:** every workout set by set, your progress and records, and every movement with its history. **+** builds a workout, which is
  then on the trainer under your own workouts. It never holds a weight: the trainer takes that from what you lifted before.
- **Ride:** your rides with their charts and heart rate zones, and the race between riders if your home turned one on.
- **Profile:** the people and machines of your home, their pictures and colors, Apple Health and,
  if you set one up, an AI coach ([docs/COACH.md](../docs/COACH.md)).
- **Screen Time**, only in one of the two builds below: lock apps on your own iPhone and open them with minutes you earned by training.
- **Widgets** for the race and the earned minutes, and shortcuts to a lift or a ride for the Watch face.
- **The Watch:** the weight, the rest and the buttons of the trainer, a ride's numbers, music, and your heart rate for both machines.

Without a connection you see what was loaded last. It speaks English, and counts in pounds and miles.

**What has been tried.** This is the app we use at home, installed with a paid developer account. A build for somebody else, without our
own settings, has only run in the simulator: with the made-up gym and with the server from this repository. Nobody has tried a free
account yet.

## Look around first

1. Open `phone/RideCompanion.xcodeproj` in Xcode 27 or newer. An older Xcode may do, but we haven't tried it.
2. Choose the scheme **RideCompanion** and an iPhone simulator, and press **Run**. That needs no account.
3. Tap **Look Around First**. You get a made-up gym with two people, Alex and Sam, and months of lifts and rides. It needs no server and
   stays on the phone. **Leave the Demo** is under **Profile → Gym Server**.

## Put it on your own iPhone

You need a Mac with Xcode, an iPhone with iOS 17 or newer, an Apple Account, and for the Watch app an Apple Watch with watchOS 10 or newer. We
have only seen it on iOS 26 and watchOS 26.

**1. Your own settings.** Copy `Private/App.example.xcconfig` to `Private/App.xcconfig` and put two lines in it. Git ignores that file.

    APP_ID = org.example.yourname.gym
    DEVELOPMENT_TEAM = ABCDE12345

`APP_ID` is any name nobody else has; the Watch app and the widgets take theirs from it. Keep it: another one is another app, which
begins empty. `DEVELOPMENT_TEAM` is the ten letters and digits of your team. With a paid account they are on
[developer.apple.com](https://developer.apple.com/account) under Membership. With a free one, add your account in **Xcode → Settings →
Apple Accounts**, make an *Apple Development* certificate under **Manage Certificates** and open it in the Keychain Access app: it's the
Organizational Unit. All settings are in [Private/README.md](Private/README.md); most homes need no others.

**2. Which build.**

| Scheme | What it is | Account |
| --- | --- | --- |
| `RideCompanion` | The app with its Watch app and widgets | free or paid |
| `HomeGymLock` | The same and the Screen Time lock | paid |
| `RideCompanionPreview` | For looking at single pages in a simulator | none |

**3. Run it.** Connect the iPhone with a cable, choose it at the top of the window and press **Run**. If Xcode asks for Developer Mode, turn
it on in **Settings → Privacy & Security** on the iPhone, and on the Watch as well. The Watch app comes with the iPhone app; if it doesn't
appear, install it in the iPhone's **Watch** app.

### With a free account

Going by [Apple's list](https://developer.apple.com/help/account/reference/supported-capabilities-ios), a free account may use what the
scheme `RideCompanion` asks for, and not the rest. We haven't tried it.

| | Free account |
| --- | --- |
| Apple Health, on the iPhone and the Watch | yes |
| Widgets, which share an app group with the app | yes |
| Screen Time lock (Family Controls) | no: use `RideCompanion`, not `HomeGymLock` |
| iCloud and push messages | no. The app uses them only with `USE_ICLOUD`, which you don't need: rides come from your server |

Apple also [says](https://developer.apple.com/support/compare-memberships/) that such an app stops working after 7 days: connect the
iPhone and press **Run** again. A free account gets ten app ids in 7 days, and this app takes four. Keep your `APP_ID` and your settings
stay.

With a paid account the Screen Time lock works on your own devices. To give that build to others, through TestFlight for example, you
first have to ask Apple for the Family Controls entitlement.

## Connect it to your server

The phone needs an address that begins with `https` and a key. [docs/HOUSEHOLD.md](../docs/HOUSEHOLD.md#5-phones-and-bikes-optional) shows
the ways to an address. The easiest is a private [Tailscale](https://tailscale.com) network, with their app on the phone too.

1. On the computer with the server open the page of your home:

       python3 server/manage_gym.py --data ~/pelotonal-data dashboard

   There choose **Phones** and **Add a Phone**, and whose workouts it may see and change. You see the code one single time.
2. In the app tap **Connect Your Gym** and scan the code. It holds the address and the key, and the app opens as the person you made it for, who
   also wears this iPhone's Watch. Both can change later under **Profile**. The Camera app can scan it too; the app then asks before it connects.

Without a camera, type the address, turn on **Access Token** and paste the key: they are on the same page under **Type it instead**. A server that
knows you by your Tailscale login needs no key.

Plain `http` works only for a server on the same Mac, from the simulator. Is the phone lost? Take its key back on the same page.

## The Watch

Open Pelotonal on the Watch once and allow Health and Bluetooth. The Watch takes its person from the iPhone. While you train it talks to
the machines directly, without the iPhone and without pairing.

**Places.** Each machine has two places for watches, and the server knows who has them. You choose on the page of your home, or with:

    python3 server/manage_gym.py --data ~/pelotonal-data slots --trainer Alex Sam --bike Alex Sam

The first name has the first place; a dash leaves one empty. Give each person the same place on both machines if you can. Without a connected
iPhone tap **Use Without iPhone** on the Watch and choose the place yourself: Alex takes **Watch 1**, Sam **Watch 2**, on both machines. A wrong
choice sends your heart rate to the other person and gives you their turn at the weight.

**On the trainer** the Watch shows the movement, the weight and your rest. Change the weight with − and + or the Digital Crown between
sets. Swipe right for live stats, back, pause, skip and end. Swipe left for music. The Watch taps your wrist for the last reps or
seconds of a set. When two people
train, the weight belongs to the one whose set it is; weight off and pause always work for both. **End** asks first and ends your workout
on the trainer too. A partner goes on.

It never turns weight on by itself. One tap counts for one picture of the trainer that is less than two seconds old, and is never sent
again: if the link drops or the trainer says no, you tap again. The trainer decides, not the Watch.

The trainer holds three Bluetooth links at most. Once the watches of everybody who lifts are linked, no other device can find it.

**On the bike** the Watch shows your heart rate and zone above time, power, cadence, resistance and calories. Swipe right for
controls or left for music. The Watch never moves the resistance.

With **Start Workouts Automatically** under **Profile → Apple Watch** the iPhone opens the app on the Watch when your ride or lift begins. That
works only while the iPhone app runs in the background: don't swipe it away.

## Apple Health

- **The Watch** saves the lift or ride it recorded, with heart rate and calories.
- **The iPhone** saves nothing until you turn it on under **Profile → Apple Health**, lifts and rides each by themselves and for one person. It
  leaves out what a watch or another app has already saved, so nothing counts twice.
- **Remove What Was Saved** on the same page takes everything out again that the iPhone app put in. What the Watch recorded stays; delete that in the Health app.

## Privacy

The app talks to your server and to nobody else. It has no account, no statistics about you and no advertising. The key stays in the iPhone's
keychain and goes only to your server's address.

What the app reads in Apple Health stays on the iPhone and the Watch, with two exceptions. While you train, your heart rate and calories go to
the machine, which keeps them with the workout; the bike also gets the highest heart rate for your age, for the zones. And if your home's race
counts the Move ring and you agree, the month's total goes to your server. Which apps you lock stays on the iPhone; not even this app can see
their names.

A server with an AI coach passes on what [COACH.md](../docs/COACH.md) says.

## For developers

| Folder | What is in it |
| --- | --- |
| `iPhone/` | The iPhone app: SwiftUI, Swift Charts, HealthKit |
| `Watch/`, `WatchWidgets/` | The Watch app and what it puts on the Watch face |
| `Widgets/` | Widgets, Live Activities and controls of the iPhone |
| `Lock/` | The Screen Time lock and its three extensions |
| `Shared/` | What several of them use: colors, letters, stored data |
| `Core/` | RideCore, a Swift package without pages: the server's answers, the race, what goes into Health, the messages to the trainer and the bike, the made-up gym. With its tests |
| `Private/` | Your own settings. Git keeps only the examples |
| `tools/` | `lock-project.rb` adds a new file to every build that needs it; two stand-ins for a coach |

    cd phone/Core && swift test
    xcodebuild -project phone/RideCompanion.xcodeproj -scheme RideCompanion -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build

The tests need only the Mac. The pages, Bluetooth and saving to Health have none of their own. After adding a file to the iPhone app run
`ruby phone/tools/lock-project.rb` (it needs `gem install xcodeproj`) and build both `RideCompanion` and `HomeGymLock`.

The Watch and the [trainer app](../trainer-app/) are tested against the same bytes, `trainer-app/app/src/test/resources/watch.json`. The bike's
end of its messages is in the [bike app](../bike/app/README.md). Change both ends or neither.

`RideCompanionPreview` opens a page right away, for example with the launch arguments `-homegymServer https://demo.invalid -demoProfile alex
-demoTab lift -demoLiftRoute builder`. A debug build of the Watch app shows a made-up workout with `-bikeDemo lift` or `-bikeDemo metrics`: see
`Watch/BikeDemo.swift`.
