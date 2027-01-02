<p align="center"><img src="docs/pictures/logo.png" height="88" alt="The Pelotonal logo: the oto in the name, which is also a bike"></p>
<h1 align="center">Pelotonal</h1>
<p align="center"><b>Open-source software for the smart gym you already own.</b><br>
One app each for your Tonal, your Peloton Bike+, your iPhone and your Apple Watch,<br>and a small server at home that ties them together.<br>No subscription, no cloud, no account.</p>
<p align="center"><a href="#set-it-up">Set it up</a> &nbsp;·&nbsp; <a href="#look-around-first">Look around first</a> &nbsp;·&nbsp; <a href="https://github.com/drewddudney/pelotonal/releases">Releases</a> &nbsp;·&nbsp; <a href="SAFETY.md">Safety</a></p>

<p align="center"><img src="docs/pictures/hero.webp" width="100%" alt="Lifting on the Tonal, riding on the Bike+, the week on the iPhone and the weight on the Apple Watch"></p>

<p align="center"><sub>Every picture on this page is a real screen, with made-up people and simulated weight.</sub></p>

> [!CAUTION]
> **The trainer app controls a motor that pulls on you, and the bike app can change the resistance under your feet.** A bug, a wrong setting or a different machine can
> hurt you badly. We use these apps on **our own** machines, and those are the only ones we can speak for. The tool that puts the app on a trainer has only been tried on an
> emulator. There is no support and no promise that it works. Read [SAFETY.md](SAFETY.md) before you connect anything to a machine.
>
> **Not made by Tonal or Peloton, and not approved by them.** Changing the software on a machine can break it and can affect your warranty: [License](#license).

## One home

<p align="center"><img src="docs/pictures/home.webp" width="100%" alt="The page of the home: the week of Alex and Sam, a Tonal and a Bike+"></p>

Lift on one machine, ride on another, and it's one week. Everybody has one name, one picture and one color on every screen, and the page of your home is where you
add people, phones and machines.

Take only what you have. The trainer and the bike each work on their own, and both keep going when the network or the server is down.

## Lifting

<p align="center"><img src="docs/pictures/lift.webp" width="100%" alt="Four pages of the trainer app: today's workout with your strength score and best lifts, a set with lights that follow the music, a set of a partner, and the rest after it"></p>

- **Today first:** the next workout of your program, and how much stronger your best lifts got this week or this month, in percent.
- **Your workouts:** free lift, workouts you build yourself, eight short ones, three programs of four weeks and 353 movements, 96 of them with moving drawings of our own.
- **A ghost of last time** to race against, weight modes, a rep counter and a rest timer.
- **Two people** take turns on one machine, each with their own weights and history. Add or remove someone in the middle of a workout.
- **Your heart rate** from an Apple Watch or a Bluetooth strap.

**Beat your one-rep max, power or volume** and it takes over the whole screen:

<p align="center">
  <img src="docs/pictures/moving/best-one-rep-max.webp" width="24%" alt="A new best in your one-rep max: the number cracks the screen">
  <img src="docs/pictures/moving/best-power.webp" width="24%" alt="A new best in power: lightning strikes">
  <img src="docs/pictures/moving/best-volume.webp" width="24%" alt="A new best in volume: water rises over your old best">
  <img src="docs/pictures/moving/best-several.webp" width="24%" alt="Several new bests at once: they land one after another and end in fireworks">
</p>

**Eight lights** move with your music:

<p align="center">
  <img src="docs/pictures/moving/light-pulse.webp" width="11%" alt="The light Pulse">
  <img src="docs/pictures/moving/light-disco.webp" width="11%" alt="The light Disco">
  <img src="docs/pictures/moving/light-flight.webp" width="11%" alt="The light Flight">
  <img src="docs/pictures/moving/light-edge.webp" width="11%" alt="The light Edge">
  <img src="docs/pictures/moving/light-band.webp" width="11%" alt="The light Band">
  <img src="docs/pictures/moving/light-keys.webp" width="11%" alt="The light Keys">
  <img src="docs/pictures/moving/light-strings.webp" width="11%" alt="The light Strings">
  <img src="docs/pictures/moving/light-drums.webp" width="11%" alt="The light Drums">
</p>

> **Only for the first Tonal ("Tonal 1"), not for Tonal 2.** It expects Android 6, the `mt8163` board and the motor service `com.riptlabs.mcb.service` that is already on it.
> The app never replaces that service and never writes firmware.

## Riding

<p align="center"><img src="docs/pictures/ride.webp" width="100%" alt="The bike app: a ride with resistance, power and heart rate, the home page, and the charts of a ride"></p>

- **Free rides** with time, distance, power, cadence, resistance, speed, heart rate and zones. A ride starts when you pedal.
- **Scenic rides:** videos of real roads that run as fast as you pedal. Or a show from a streaming site that pauses when you slow down.
- **Auto resistance** holds a level or rides intervals for you. It's off until you turn it on, and the knob always wins.
- **Every ride in a calendar,** with charts and records.
- **A monthly race** between the riders in your home, if you want one. It's off until you turn it on, and you choose what counts.

<p align="center"><img src="docs/pictures/scenic.webp" width="100%" alt="Scenic rides and streaming sites, and every ride in a calendar"></p>

> **Only for the Bike+.** It reads the sensors through a service that is already on the bike. The first Peloton Bike, and a Bike+ with another version of that service, may show no readings.

## On your phone

<p align="center"><img src="docs/pictures/phone.webp" width="100%" alt="Five pages of the iPhone app: your time by activity, progress, one workout, the rides and the coach"></p>

Your whole week in one ring: lifts, rides and, if you connect Apple Health, workouts from your other apps. Behind it are your progress, every
workout set by set, and a builder that sends workouts to the trainer.

**A coach, if you want one.** Pick the AI: a model at home, Claude, or any other. It plans the day, looks back at the last workout and answers questions. It never picks a
weight. [docs/COACH.md](docs/COACH.md)

## On your wrist

<p align="center"><img src="docs/pictures/watch.webp" width="100%" alt="Five pages of the Watch app: weight on, resting, the controls, music and a ride"></p>

The weight or your heart rate fills the screen. Swipe one way for pause, skip and end, the other way for music. It works on the trainer and on the bike. The Watch talks to the machines directly and needs neither the phone nor the server.

There is no App Store version. You build the iPhone and Watch apps yourself with Xcode, on a Mac.

## Look around first

- **On an iPhone simulator, in a few minutes:** open [phone/](phone/README.md) in Xcode, run it and tap **Look Around First**. You get a made-up household with months of lifts and rides.
- **The trainer without a trainer:** an Android emulator and a stand-in for the motor: [docs/TRY_IT.md](docs/TRY_IT.md).
- **The bike without a bike:** an Android emulator with simulated pedaling: [bike/app/README.md](bike/app/README.md#try-it-without-a-bike).

## Set it up

**What do you have?** Each one works without the others.

| | What it takes | Begin with |
| --- | --- | --- |
| **iPhone and Apple Watch** | The server. A Mac with Xcode, because there is no App Store version | [The server](#the-server), then [your phone](#your-iphone-and-watch) |
| **Peloton Bike+** | A computer with `adb` and a cable, once. No root and no server. Not the first Peloton Bike | [Your bike](#your-bike) |
| **The first Tonal ("Tonal 1")** | **Root on the Tonal:** you open it, connect a cable and change its startup software. Also the server, a computer with `adb`, and a second person for the first tests. Not a Tonal 2 | [Root your Tonal](#root-your-tonal), then [your Tonal](#your-tonal) |

Only the trainer app needs root. Nothing else here does.

### The server

It runs on a Mac, a Linux computer or a Raspberry Pi that stays on, with Python 3.11 or newer and nothing else. `python3 --version` says which one you have; the
one that comes with a Mac is too old, so get a newer one from [python.org](https://www.python.org/downloads/).

    git clone https://github.com/drewddudney/pelotonal.git && cd pelotonal
    python3 server/setup_server.py --data ~/pelotonal-data --time-zone Europe/London --person Alex --person Sam
    python3 server/run_server.py --data ~/pelotonal-data

Use your own time zone and names. Starting it by itself, backups and everything else: [docs/HOUSEHOLD.md](docs/HOUSEHOLD.md).

### Your iPhone and Watch

1. **Give the server an address.** The easiest is [Tailscale](https://tailscale.com), a private network: sign in on the server's computer and on the iPhone. Then, on
   the server, run this and start the server again. [Ways without Tailscale](docs/HOUSEHOLD.md#5-phones-and-bikes-optional).

       python3 server/manage_gym.py --data ~/pelotonal-data network --tailscale

2. **Build the app** with Xcode and put it on your iPhone: [phone/README.md](phone/README.md#put-it-on-your-own-iphone). The Watch app comes with it. We use a paid Apple
   account. A free one should do, but nobody has tried it, and the app then stops every 7 days until you press Run again.
3. **Scan the code.** This prints a link to the page of your home. There choose **Phones**, **Add a Phone**, and point the app's camera at the code:

       python3 server/manage_gym.py --data ~/pelotonal-data dashboard

4. **The Watch:** open Pelotonal on it once and allow Health and Bluetooth. Then choose whose Watch each machine knows:
   [phone/README.md](phone/README.md#the-watch).

### Your bike

1. Read [Safety](bike/app/README.md#safety). Then download the newest **bike app** from [Releases](https://github.com/drewddudney/pelotonal/releases?q=bike) and install it
   with `adb`: [bike/app/README.md](bike/app/README.md#put-it-on-the-bike).
2. Make a profile on the bike and ride. That's all it needs.
3. With a server: [open a door for the bike](docs/HOUSEHOLD.md#5-phones-and-bikes-optional), then choose **Add Machine** on the page of your home and type its code on the bike.

### Root your Tonal

Root means full access to the Android computer inside the Tonal. Other people worked out how to get it and share it as open source. We link to their work and
**have not tried these steps ourselves**.

> [!WARNING]
> **Your Tonal may turn out not to fit, and you can only see that after the work.** Our app accepts one motor board, `500-0102` with firmware `5.2.18.0`. The guide below
> reports `500-0104`, which our app refuses. We know of no way to read the number before `adb` works.
>
> There is high voltage inside, and the arms can move when the power comes on. A mistake can leave the Tonal unable to start. It can also cost you the warranty, and Tonal may
> block your account or the machine. Only do this on a Tonal you own, and look up whether it is allowed where you live.

| Project | What it is for |
| --- | --- |
| [Rooting guide of swonal-ui](https://github.com/brombomb/swonal-ui/blob/main/RUNBOOK-Tonal%20V1%20Rooting%20%26%20On-Device%20Setup%20Guide.md) | **Follow this one.** Every step with pictures, for Linux and Mac |
| [tonal-freedom](https://github.com/sedwardsnowden-hub/tonal-freedom) | The shorter guide it builds on, after work by [voided404](https://github.com/voided404/MagiskScripts). For Linux |
| [mtkclient](https://github.com/bkerler/mtkclient) | Reads and writes the Tonal's storage over the cable |
| [Magisk](https://github.com/topjohnwu/Magisk) | Gives the root access. The guide needs version 27.0 |

You need a Linux computer or a Mac, a spare Android phone or tablet for step 3, a micro-USB cable that carries data, a security Torx screwdriver, and about 30 GB of free space
in two places. Plan several hours. This is the way through the guide; the commands are there:

1. **Open it with the power off and the plug out.** Touch only the Android board on the inside of the door. Connect the cable, lead it out and close the door again before
   the power comes back.
2. **Copy everything that is on it,** which takes about three hours. Check the copy and keep a second one somewhere else. It is your way back. Don't go on without it.
3. **Change a copy of `boot.bin`,** never the original. Take the guide's **Option B**: it keeps the Tonal closed to computers it doesn't know. The script of tonal-freedom
   by itself turns that check off, and then anybody on your Wi-Fi could get in once `adb` works over Wi-Fi.
4. **Write it to the Tonal** and start it. If it doesn't start, write your original `boot.bin` back.
5. **Finish Magisk.** Open it on the Tonal and say OK to "Requires Additional Setup". Without that our helper doesn't start with the Tonal.
6. **Switch off the maker's updates,** as in the guide's Phase 2. An update can take root away again.
7. **Stop before Phase 3.** It installs another app with its own motor program. Ours needs the motor service that came with the Tonal, and the two must not run together.

Then check it from your computer:

    adb shell "su -c id"
    adb shell "su -c 'grep CapEff /proc/self/status'"
    adb shell "su -c 'ls /data/adb/magisk'"
    adb shell "cat /sys/bus/usb/devices/*/product"

The first has to say `uid=0(root)`. The second must not be all zeros: [one owner](https://github.com/SedwardSnowdenthe2nd/Tonal-Freedom-2) got a root that could do nothing. The
third lists Magisk's files. Among the lines of the last is the motor board. **If it doesn't begin with `500-0102`, stop here.**

Stuck on a step? Ask in the project whose guide it is. We can't help with rooting.

### Your Tonal

1. **Check first that yours fits:** [What you need](docs/TRAINER.md#what-you-need) in docs/TRAINER.md. It has to be a first Tonal with root, with the same motor service and
   firmware as ours. Read [SAFETY.md](SAFETY.md).
2. Tell [the server](#the-server) which Tonal it is, while the server is stopped. Without this no workout is saved there:

       python3 server/manage_gym.py --data ~/pelotonal-data trainer "$(adb shell getprop ro.serialno | tr -d '\r')"

3. Follow [docs/TRAINER.md](docs/TRAINER.md). A tool on your computer fetches the newest release and puts it on the Tonal. The app starts **read-only**, and each step
   towards real weight has to be proven before the next one opens. The tool has only been tried on an emulator.

### If you like

- **An AI coach,** with a model of your choice: at home, Claude, or any other. It plans, comments and answers on the phone: [docs/COACH.md](docs/COACH.md).
- **Music:** with a small Linux computer the trainer shows up as an AirPlay speaker, with lights and lyrics that follow the song: [extras/airplay](extras/airplay/README.md).

## How it fits together

```mermaid
flowchart LR
  T["Trainer app<br/>(Tonal)"] <-->|"home network"| S[("Your server<br/>at home")]
  B["Bike app<br/>(Peloton Bike+)"] <-->|"home network"| S
  P["Phone app"] <-->|"private https"| S
  W["Watch app"] <-->|"Bluetooth"| T
  W <-->|"Bluetooth"| B
```

The machines save everything themselves and send it to the server when they can reach it. The phone reads it from there, and a workout you build on the phone waits
on the trainer the next time you lift.

We use these apps at home, on our own Tonal and Bike+, and this is the same code. Who lives here, our race and our addresses stand in the
server's database and in small private files, with an example of each. Only what we may not share stays out: games and a few pictures for the bike.

## Your data

Everything lives in the `--data` folder on your computer and in the apps' own storage. Nothing is sent anywhere, with two exceptions, each only if you turn it on: looking up
lyrics sends the song's name to [lrclib.net](https://lrclib.net), and looking for a new version is an ordinary download from GitHub. Music, scenic rides and streaming on the bike are ordinary
web pages of their owners, with your own accounts. The data folder holds private health data. Keep it out of any repository and back it up.

**The trainer's port has no password.** Never put it on the internet. [docs/HOUSEHOLD.md](docs/HOUSEHOLD.md) shows private ways to connect.

## What is in here

| Folder | What it is |
| --- | --- |
| `trainer-app/` | The Android app for the trainer |
| `bike/` | The Android app for the bike: `app/` builds it, `ride-together/` is its code |
| `phone/` | The iPhone, Watch and widget apps |
| `server/` | The household server |
| `starter/` | Our movements, starter workouts and programs. Easy to read and to extend |
| `simulator/` | A stand-in for the trainer's motor service, so you can try everything on a computer |
| `extras/airplay/` | The optional music part |
| `docs/` | Setting up, and how it works |

## Helping out

Reports from other machines are the most useful thing you can send, above all "it refused to start on mine, and this is what it said".
Please leave out names, serial numbers and history files. New movements are welcome: one line in `starter/build.py`, in your own words.
Don't send anything taken from a maker's app, website or videos.

<details>
<summary><b>Tests</b></summary>

    cd server      && python3 -m unittest discover -s tests && python3 -m unittest discover -s companion/tests
    cd trainer-app && ./gradlew :app:testDebugUnitTest :simulator:testDebugUnitTest
    python3 trainer-app/tools/test_commission.py # the tool that puts the app on a trainer, against a made-up one
    python3 trainer-app/tools/test_helper.py     # the helper that runs on the trainer
    python3 trainer-app/tools/try_it.py          # the whole trainer app on an emulator, about ten minutes
    cd bike/app    && ./gradlew :ride-together:testDebugUnitTest
    cd phone/Core  && swift test                 # iPhone and Watch, on a Mac with Xcode


None of them needs a machine. Whatever changes a weight or a resistance needs a test that fails without the change.

</details>

## License

MIT, see [LICENSE](LICENSE). Fonts and other parts by other people are listed in [THIRD_PARTY.md](THIRD_PARTY.md).

**Not made by Tonal or Peloton, not approved by them, no connection with them.** The names Tonal and Peloton belong to them. Changing
the software on a machine can break it and can affect your warranty and your agreement with its maker. This repository contains no videos, pictures, classes, texts
or software of theirs.
