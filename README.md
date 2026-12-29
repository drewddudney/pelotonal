<p align="center"><img src="docs/pictures/logo.png" height="96" alt="The Pelotonal logo: the oto in the name, which is also a bike"></p>

# Pelotonal

**Open-source software for the smart gym you already own.** One app for your Tonal, one for your Peloton Bike+, one for your iPhone and
one for your Apple Watch, and a small server in your home that holds it all together. No subscription, no cloud, no account.

<p align="center">
  <img src="docs/pictures/trainer/together.jpg" height="240" alt="Two people lifting on the trainer, with a ghost of last time">
  <img src="docs/pictures/bike/home.jpg" height="240" alt="The bike app's home page">
  <img src="docs/pictures/phone/home.jpg" height="240" alt="Your week on the phone: lifts and rides">
  <img src="docs/pictures/watch/on.jpg" height="110" alt="Weight on and off from the watch">
</p>
<p align="center"><sub>Real screens with made-up people and simulated weight.</sub></p>

| | Runs on | What it does |
| --- | --- | --- |
| [**Trainer app**](trainer-app/) | The first Tonal ("Tonal 1") | Free lift, your own workouts, two people, records, music lights |
| [**Bike app**](bike/app/) | Peloton Bike+ | Free and scenic rides, live numbers, history |
| [**iPhone app**](phone/) | iOS 17 or newer | Every lift and ride, progress, a workout builder, your gym |
| [**Watch app**](phone/) | watchOS 10 or newer | Weight on and off, pause, skip, music, heart rate, on the trainer and on the bike |
| [**Server**](server/) | A Mac, a Linux computer or a Raspberry Pi | People, workouts, history, suggested weights |

We lift and ride with these apps at home, on our own Tonal and Bike+. This is the same code. Who lives here, our race and our addresses stand in the
server's database and in small private files, with an example of each. Only what we may not share stays out: games and a few pictures for the bike.

Take only what you have. The trainer and the bike each work on their own, and both keep going when the network or the server is down.

> [!CAUTION]
> **The trainer app controls a motor that pulls on you, and the bike app can change the resistance under your feet.** A bug, a wrong setting or a different machine can
> hurt you badly. We use these apps on **our own** machines, and those are the only ones we can speak for. The tool that puts the app on a trainer has only been tried on an
> emulator. There is no support and no promise that it works. Read [SAFETY.md](SAFETY.md) before you connect anything to a machine.

> [!IMPORTANT]
> **Not made by Tonal or Peloton, not approved by them, no connection with them.** The names Tonal and Peloton belong to them. Changing
> the software on a machine can break it and can affect your warranty and your agreement with its maker. This repository contains no videos, pictures, classes, texts
> or software of theirs.

## Look around first

- **On an iPhone simulator, in a few minutes:** open [phone/](phone/README.md) in Xcode, run it and tap **Look Around First**. You get a made-up household with months of lifts and rides.
- **The trainer without a trainer:** an Android emulator and a stand-in for the motor: [docs/TRY_IT.md](docs/TRY_IT.md).
- **The bike without a bike:** an Android emulator with simulated pedaling: [bike/app/README.md](bike/app/README.md#try-it-without-a-bike).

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
on the trainer the next time you lift. The watch talks to the trainer and the bike directly and needs neither the phone nor the server.

## Set it up

1. **Get the code and make your household.** Python 3.11 or newer, nothing else to install:

       git clone https://github.com/drewddudney/pelotonal.git && cd pelotonal
       python3 server/setup_server.py --data ~/pelotonal-data --time-zone Europe/London --person Alex --person Sam
       python3 server/run_server.py --data ~/pelotonal-data

   All about the server, starting it by itself and backups: [docs/HOUSEHOLD.md](docs/HOUSEHOLD.md).
2. **The trainer**, only if you are used to `adb` and root. A tool on your computer fetches the newest release and puts it on the trainer. The app starts **read-only**, and
   each step towards real weight has to be proven before the next one opens: [docs/TRAINER.md](docs/TRAINER.md).
3. **The bike.** [Download the app](https://github.com/drewddudney/pelotonal/releases?q=bike) or build it, and install it with `adb`. No root: [bike/app/README.md](bike/app/README.md).
4. **Phones and the bike's connection to the server.** One command opens the page of your home, where you make a key for each phone and a code for the bike:
   [step 5 of docs/HOUSEHOLD.md](docs/HOUSEHOLD.md#5-phones-and-bikes-optional). Then build the [iPhone app](phone/README.md).
5. **Watches.** The [Watch app](phone/README.md) comes with the iPhone app.
6. **An AI coach**, if you like, with a model of your choice: at home, Claude, or any other. It plans, comments and answers on the phone: [docs/COACH.md](docs/COACH.md).
7. **Music**, if you like: with a small Linux computer the trainer shows up as an AirPlay speaker, with lights and lyrics that follow the song: [extras/airplay](extras/airplay/README.md).

## Lifting

<p align="center">
  <img src="docs/pictures/trainer/home.jpg" width="19%" alt="The trainer's home page">
  <img src="docs/pictures/trainer/ghost.jpg" width="19%" alt="Racing a ghost of your last workout">
  <img src="docs/pictures/trainer/together.jpg" width="19%" alt="Two people taking turns">
  <img src="docs/pictures/trainer/lights.jpg" width="19%" alt="Lights that move with the music">
  <img src="docs/pictures/trainer/best.jpg" width="19%" alt="A new best takes over the screen">
</p>

- Free lift, your own workouts, eight short workouts, three programs of four weeks and 63 movements with drawings of our own.
- Weight modes, a rep counter, a rest timer and a ghost of your last time to race against.
- Two people take turns on one machine, each with their own weights and history. Add or remove someone in the middle of a workout.
- Your heart rate from an Apple Watch or a Bluetooth heart rate strap.
- Beat your one-rep max, power or volume and it takes over the whole screen, with a different animation for each:

<p align="center">
  <img src="docs/pictures/moving/best-one-rep-max.webp" width="24%" alt="A new best in your one-rep max: the number cracks the screen">
  <img src="docs/pictures/moving/best-power.webp" width="24%" alt="A new best in power: lightning strikes">
  <img src="docs/pictures/moving/best-volume.webp" width="24%" alt="A new best in volume: water rises over your old best">
  <img src="docs/pictures/moving/best-several.webp" width="24%" alt="Several new bests at once: they land one after another and end in fireworks">
</p>

- Eight lights that move with your music:

<p align="center">
  <img src="docs/pictures/moving/light-pulse.webp" width="12%" alt="The light Pulse">
  <img src="docs/pictures/moving/light-disco.webp" width="12%" alt="The light Disco">
  <img src="docs/pictures/moving/light-flight.webp" width="12%" alt="The light Flight">
  <img src="docs/pictures/moving/light-edge.webp" width="12%" alt="The light Edge">
  <img src="docs/pictures/moving/light-band.webp" width="12%" alt="The light Band">
  <img src="docs/pictures/moving/light-keys.webp" width="12%" alt="The light Keys">
  <img src="docs/pictures/moving/light-strings.webp" width="12%" alt="The light Strings">
  <img src="docs/pictures/moving/light-drums.webp" width="12%" alt="The light Drums">
</p>

**Only for the first Tonal ("Tonal 1"), not for Tonal 2.** It expects Android 6, the `mt8163` board and the motor service `com.riptlabs.mcb.service` that is already on it.
The app never replaces that service and never writes firmware.

## Riding

<p align="center">
  <img src="docs/pictures/bike/ride.jpg" width="49%" alt="A ride: power, heart rate, zones and the week's goal">
  <img src="docs/pictures/bike/history.jpg" width="49%" alt="Every ride in a calendar">
</p>
<p align="center">
  <img src="docs/pictures/bike/charts.jpg" width="49%" alt="The charts of one ride">
  <img src="docs/pictures/bike/scenic.jpg" width="49%" alt="Scenic rides and streaming">
</p>

- Free rides with time, distance, power, cadence, resistance, speed, heart rate and zones. A ride starts when you pedal.
- Scenic rides: videos of real roads that run as fast as you pedal. Or a show from a streaming site that pauses when you slow down.
- Every ride in a calendar, with charts and records.
- A monthly race between the riders in your home, if you want one. It's off until you turn it on, and you choose what counts.
- **Auto resistance** holds a level or rides intervals for you. It's off until you turn it on, and the knob always wins.

**Only for the Bike+.** It reads the sensors through a service that is already on the bike. The first Peloton Bike, and a Bike+ with another version of that service, may show no readings.

## On your phone and wrist

<p align="center">
  <img src="docs/pictures/phone/home.jpg" width="19%" alt="Your week">
  <img src="docs/pictures/phone/workout.jpg" width="19%" alt="One workout, set by set">
  <img src="docs/pictures/phone/progress.jpg" width="19%" alt="Progress and top sets">
  <img src="docs/pictures/phone/builder.jpg" width="19%" alt="Building a workout">
  <img src="docs/pictures/phone/ride.jpg" width="19%" alt="Your rides">
</p>
<p align="center">
  <img src="docs/pictures/watch/on.jpg" width="13%" alt="Weight on">
  <img src="docs/pictures/watch/rest.jpg" width="13%" alt="Resting">
  <img src="docs/pictures/watch/controls.jpg" width="13%" alt="Pause, skip, back, end">
  <img src="docs/pictures/watch/music.jpg" width="13%" alt="Music">
  <img src="docs/pictures/watch/summary.jpg" width="13%" alt="Lift done">
</p>

There is no App Store version. You build both yourself with Xcode; a free Apple account is enough.

## With friends

<p align="center">
  <img src="docs/pictures/trainer/friends.jpg" width="24%" alt="What friends lifted and rode, with reactions">
  <img src="docs/pictures/trainer/friend-code.jpg" width="24%" alt="Your friend code to scan">
</p>

Follow friends in other homes, see their workouts, rides and new bests, cheer them on and save the workouts they share. It's off until you turn it on, and you
choose a nickname. What you share is public. It speaks the same language as the feed of [Swonal](https://github.com/brombomb/swonal-ui), so you can follow people there too.
It's new and hasn't been used between two real homes yet: [docs/FRIENDS.md](docs/FRIENDS.md).

## Your data

Everything lives in the `--data` folder on your computer and in the apps' own storage. Nothing is sent anywhere, with these exceptions, each only if you turn it on: looking up
lyrics sends the song's name to [lrclib.net](https://lrclib.net), looking for a new version is an ordinary download from GitHub, and what you share with
[friends](docs/FRIENDS.md) goes to public servers. Music, scenic rides and streaming on the bike are ordinary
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

### Tests

    cd server      && python3 -m unittest discover -s tests && python3 -m unittest discover -s companion/tests
    cd trainer-app && ./gradlew :app:testDebugUnitTest :simulator:testDebugUnitTest
    python3 trainer-app/tools/test_commission.py # the tool that puts the app on a trainer, against a made-up one
    python3 trainer-app/tools/test_helper.py     # the helper that runs on the trainer
    python3 trainer-app/tools/try_it.py          # the whole trainer app on an emulator, about ten minutes
    cd bike/app    && ./gradlew :ride-together:testDebugUnitTest
    cd phone/Core  && swift test                 # iPhone and Watch, on a Mac with Xcode

None of them needs a machine. Whatever changes a weight or a resistance needs a test that fails without the change.

## License

MIT, see [LICENSE](LICENSE). Fonts and other parts by other people are listed in [THIRD_PARTY.md](THIRD_PARTY.md).
