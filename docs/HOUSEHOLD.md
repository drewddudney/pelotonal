# The household server

The server keeps the people, the workouts, the history and the suggested weights of one household. It runs on a computer
in your home: a Mac, a Linux computer or a Raspberry Pi. Ours is a Raspberry Pi 5 with Debian 12, and it was tried on a Mac and on
Ubuntu 24.04 (64-bit ARM). The tunnel steps below are written from the manuals and not tried. It needs Python 3.11 or newer and
nothing else; the Python that comes with a Mac is too old. The trainer app also works while the server is off; it sends its workouts later.

Run all commands from the top folder of this repository.

## 1. Make a household

    python3 server/setup_server.py --data ~/pelotonal-data --time-zone Europe/London \
        --person Alex --person Sam --trainer-serial YOUR_SERIAL --trainer-only

- `--data`: a new folder outside this repository. Everything private goes there.
- `--time-zone`: decides when a day begins. Any name from the
  [list](https://en.wikipedia.org/wiki/List_of_tz_database_time_zones).
- `--person`: once for each person, up to 32. More can be added later, here or on the trainer.
- `--trainer-serial`: what `adb shell getprop ro.serialno` prints. Workouts are only accepted from this trainer. For the
  emulator it is `test-tablet`. Don't have it yet? Leave it out and add it later, with the server stopped:
  `python3 server/manage_gym.py --data ~/pelotonal-data trainer YOUR_SERIAL`
- `--trainer-only`: no access for phones. That can come later, see step 5.

Everybody begins with the same 353 movements, eight short workouts and three programs, and with no weights: see
[MOVEMENTS.md](MOVEMENTS.md).

## 2. Start it

    python3 server/run_server.py --data ~/pelotonal-data

It says `Pelotonal ... for the trainer on 127.0.0.1:8744`. Stop it with Ctrl-C.

On a Linux computer that is always on, let systemd start it. Save this as `~/.config/systemd/user/pelotonal.service` with your
own folders (`%h` is your home folder):

    [Unit]
    Description=Pelotonal

    [Service]
    ExecStart=/usr/bin/python3 -B %h/pelotonal/server/run_server.py --data %h/pelotonal-data
    Restart=on-failure

    [Install]
    WantedBy=default.target

Then switch it on. The second line lets it run while nobody is signed in:

    systemctl --user enable --now pelotonal
    sudo loginctl enable-linger $USER

Run only one server for a data folder.

## 3. Connect the trainer

**The trainer's port has no password.** Whoever reaches it can read and change everything. That's why the server only
listens on its own computer. Never open the port to your network or the internet. Bring the trainer to it by a private way:

- **USB cable**, for trying: `adb reverse tcp:8744 tcp:8744`
- **SSH tunnel**, for every day. The trainer opens it to the server, and the app finds the server on its own
  `127.0.0.1:8744`: `ssh -N -L 127.0.0.1:8744:127.0.0.1:8744 you@your-server`. Android has no `ssh` of its own, so you
  need one that runs on the trainer, started as root and started again after a drop. Give it a key of its own that may do
  nothing else: in the server's `authorized_keys` file, put this in front of it:
  `restrict,port-forwarding,permitopen="127.0.0.1:8744"`
- **A private network such as WireGuard or Tailscale** with a forwarder on the server also works. If it calls the server by
  another name than `127.0.0.1`, give that name to `setup_server.py` with `--tunnel-name`.

How the app gets onto the trainer is in [TRAINER.md](TRAINER.md).

## 4. Watches (optional)

An Apple Watch links to the trainer over Bluetooth and needs neither a phone nor this server while you lift. The app is in
[phone/](../phone/README.md). Each machine has two places for watches, and you choose who gets them. The first name is
`Watch 1` in the watch app and the second is `Watch 2`; a dash leaves a place empty:

    python3 server/manage_gym.py --data ~/pelotonal-data slots --trainer Alex Sam

## 5. Phones and bikes (optional)

Nothing on the trainer needs this. It's for the [iPhone app](../phone/README.md) and the [bike app](../bike/app/README.md):
a second service with its own port, where every device needs a key. If you want to write an app of your own, the interface is
described in [server/companion/README.md](../server/companion/README.md).

    python3 server/manage_gym.py --data ~/pelotonal-data network --tailscale

Then start the server again. Made your household with `--trainer-only`? Then stop the server and run this once instead:
`python3 server/setup_server.py --data ~/pelotonal-data --upgrade --tailscale`. Choose one way to reach it, always with HTTPS:

| Option | For |
| --- | --- |
| `--tailscale` | A private [Tailscale](https://tailscale.com) network. This computer has to be signed in. It takes a port of its own, 8443, and leaves your other Tailscale settings alone |
| `--url https://gym.example.org/home` | Your own private proxy. It forwards to `http://127.0.0.1:8750`, takes `/home` away and passes on the `Authorization` header |
| `--url ... --bind ... --cert ... --key ...` | HTTPS straight from this server on a private address, with your own certificate |
| none of them | Only programs on this computer |

You can change it later in the same way, with one of the first three.

**Open the page of your home.** One page shows who trained this week, the machines and the race, and it is where you change things. This
prints a link that works once, on this computer only:

    python3 server/manage_gym.py --data ~/pelotonal-data dashboard

On a computer without a screen, add `--port 8790` and open the link on your own computer through
`ssh -L 127.0.0.1:8790:127.0.0.1:8790 you@your-server`.

**A phone** gets in with a code: *Phones*, *Add a Phone*, and scan it in the app under *Connect Your Gym*. The code holds the address and a key for
this phone, so show it to nobody else. Without a screen, `manage_gym.py ... phone Alex` prints the same code in the terminal.

There you also add and rename people, change whose workouts a phone may see or change, and take its key back when a phone
gets lost. Taking it back can't delete what is already on that phone. You also choose who gets the two places for watches on each
machine.

Phones and computers with access find the same page at `/gym/` behind your address. Everybody can choose their own color and picture
there. Changing machines takes the right to change everybody. A key made with *the whole home* may do everything the page on the server can: give
it only to somebody you would hand this computer to.

**Machines.** A bike joins with a code that works once, for ten minutes: *Add* on the page, or `manage_gym.py ... machine add peloton-bike`. The bike app asks for
the address and the code. From then on it knows the people of your home with their colors and pictures, sends its rides here and gets them back
when it is set up again. Choose the people under *Who uses it*. A second bike, a walking pad or a rower joins the same way. So far the bike is the only
one with an app of its own; for the others there is an interface, see [server/companion/README.md](../server/companion/README.md).

**A door in the home network.** A bike can't sign in to Tailscale. If your server has no HTTPS address that the bike can reach, open a door for machines:

    python3 server/manage_gym.py --data ~/pelotonal-data door 192.168.1.20

Take the address of the server at home, and give it a fixed one in your router. Restart the server. Only machines with a key or a code get in there, always
encrypted, and phones don't. The page shows a check number next to the code. Compare it with the one the bike shows: the same number means the bike talks to your
server and to nothing in between. `door off` closes it.

**A race between riders** is off until you turn it on, under *Race*. You choose what it counts: distance, calories, ride time, the number of
rides, the calories of the Move ring, or points for time in the heart rate zones. You can add three weekly challenges for two riders, what
the winner gets, and how much of a rider's score counts, for a fair race between a beginner and somebody who rides every day. A changed rule begins with the month you
choose; months that are over keep theirs. The bike and the phones then show the month's standings, and nothing of it while it's off.

**A gym nearby.** If yours publishes its class plan for the phone app, connect it with `club NAME URL`.

## 6. An AI coach (optional)

It plans the Daily Lift, says a few words about each workout and answers questions on the phone, with the AI model you
choose. It's off until you connect one: [COACH.md](COACH.md).

## The same without a browser

    python3 server/manage_gym.py --data ~/pelotonal-data status
    python3 server/manage_gym.py --data ~/pelotonal-data add Casey --color '#22634D'
    python3 server/manage_gym.py --data ~/pelotonal-data edit Casey 'Casey Lee'
    python3 server/manage_gym.py --data ~/pelotonal-data phone Alex --name 'Alex phone' --read Sam
    python3 server/manage_gym.py --data ~/pelotonal-data login Sam TAILSCALE_LOGIN --read Alex
    python3 server/manage_gym.py --data ~/pelotonal-data permissions DEVICE_ID --write Alex --read Sam
    python3 server/manage_gym.py --data ~/pelotonal-data revoke DEVICE_ID
    python3 server/manage_gym.py --data ~/pelotonal-data slots --trainer Alex Sam --bike Sam -
    python3 server/manage_gym.py --data ~/pelotonal-data phone Alex --name 'Alex laptop' --whole-home
    python3 server/manage_gym.py --data ~/pelotonal-data machine add peloton-bike --name Studio --person Alex --person Sam
    python3 server/manage_gym.py --data ~/pelotonal-data machine code Studio
    python3 server/manage_gym.py --data ~/pelotonal-data machine remove Studio
    python3 server/manage_gym.py --data ~/pelotonal-data race distance --challenges
    python3 server/manage_gym.py --data ~/pelotonal-data coach http://127.0.0.1:8748/coach --name Coach

`login` works only with `--tailscale`. `permissions` replaces the whole list, and `--write` includes reading. With `slots`
the first name gets the first place, and a dash leaves a place empty. A key is shown once, when it's made: don't keep it in a log.

## Backup and moving

- **Backup:** stop the server, copy the whole data folder, start it again. It holds private health data, so keep the
  copy private too.
- **Another computer:** stop the server here, copy the folder there, start it there. Never run both.
- **Earlier workouts:** `manage_gym.py --data "$DATA" bring workouts.jsonl` takes in what people did before they had this
  server: finished workouts with their sets, own and shared workouts, movements, programs, profiles, what somebody saved and rows for the
  page Explore. The file has one JSON object per line;
  [server/gym/bring.py](../server/gym/bring.py) says which. Each workout has the form in which this server shows one
  (`/v6/api/formatted/users/…/workout-summaries/{id}` and `/v6/users/…/workout-activities/{id}`). They count in every total,
  record and suggested weight. What is here already stays as it is, so the same file can come twice. Restart the server
  afterwards.
- **Your own clips of movements:** put `demos/ID.mp4` into the data folder, with the id of the movement as
  `GET /v6/api/movements` shows it (H.264, up to 8 MB). The trainer app plays it instead of its drawing.
- **Your own pictures:** put `pictures/ID.jpg` or `.png` into the data folder, with the `assetId` of a workout or the
  `imageAssetId` of a movement. The iPhone shows it instead of the drawn muscles.
- **Music from a phone** is a separate part: [extras/airplay](../extras/airplay/README.md).

## Updating

**First the server, then the app.** A new app may need a newer server; a newer server also works with the app you have.

**The server.** Nobody should be lifting. Stop it, copy the data folder as above, then get the new version and start it again:

    git pull
    python3 server/run_server.py --data ~/pelotonal-data

With systemd: `systemctl --user stop pelotonal`, copy, `git pull`, `systemctl --user start pelotonal`.

**The app on the trainer.** You can let the server look for new versions. That is off until you turn it on, and it needs no restart:

    python3 server/manage_gym.py --data ~/pelotonal-data updates on
    python3 server/manage_gym.py --data ~/pelotonal-data updates check
    python3 server/manage_gym.py --data ~/pelotonal-data updates off

- `on`: while it runs, the server asks GitHub once a day for the newest release of this project, and also when somebody taps **Look now** on the
  trainer. After a failure it tries again an hour later. `check` looks right away and says what it found.
- Only the computer with the server contacts GitHub (`api.github.com`, `github.com` and `*.githubusercontent.com`, always HTTPS). It is an ordinary
  download: GitHub sees your internet address, as with every page you open, and the name `pelotonal`. No name, serial number, workout or key goes
  along. The trainer itself never contacts the internet; it gets the file from your server.
- The file waits in the folder `updates` of your data folder. `off` stops the questions.
- Where the releases are is in `release.json` in the top folder. A copy of this project with its own releases changes that one line, and both the server and
  `commission.py` follow. For your home only: `updates on --repository OWNER/NAME`, and `--repository ''` for the usual ones again.

When there is one, the trainer has a small mark at **Update** in the controls (pull down from the top). Nothing else happens, and nothing installs
by itself. The page says what is new. **Install** works only while no workout is open and the weight is off. The app then looks at the file once more: it
has to be the announced one, newer, and signed with the same key as the app that runs. An app you signed yourself therefore only takes your own
builds: [TRAINER.md](TRAINER.md) says how to update it.

Installing needs the small helper that also does sleep and restart, see step 8 of [TRAINER.md](TRAINER.md).
Without it, or if you like it better, do it from the computer: `python3 trainer-app/tools/commission.py update --owner-approved`.

Your weight limit stays as you set it. Should a version change how weight is controlled, the page says so before you install, and the limit is 5 lb again until you raise it.

**Going back.** If the new app does not start properly, the helper puts the one from before back by itself, with everything it had stored, and the page
says so. If it starts but you don't like it, [TRAINER.md](TRAINER.md) says how to put the old one back by hand. The server: stop it, `git checkout`
the version you had, and use the copy of the data folder you made before. What was lifted in between is only in the newer folder.

## When something doesn't work

| What you see | What it means |
| --- | --- |
| The trainer says "Offline copy" and new workouts don't arrive | The way in step 3 is down, or the serial isn't the one of this trainer. `manage_gym.py ... status` says whether a trainer is set. A wrong serial: stop the server, correct `trainerSerial` in `household.json`, start it |
| `Address already in use` | Another program, or a second server, has the port. Stop it, or make the household with `--port`, write the same `serverPort` into `trainer-app/trainer.json` and run `commission.py apply` ([TRAINER.md](TRAINER.md)) |
| `No household in ...` | `--data` points to another folder |
| `household.json is not one of this server` | The folder was made by something else, or changed by hand |
| **Update** on the trainer says "That did not work" | The page has the reason under it. "Does not answer": the computer with the server is not on the internet, or a firewall keeps `github.com`, `api.github.com` or `*.githubusercontent.com` away. "Certificate check": its clock is wrong, or it is missing the usual certificates |
| It says "Update your home server first" | `git pull` and a restart of the server, see [Updating](#updating) |
| It says "The helper did not do it" | The helper is not on the trainer or not running (step 8 of [TRAINER.md](TRAINER.md)), or it could not prove that the weight is off: put the handles back |
| A phone gets "unauthorized" | Its key was taken back, or it was copied incompletely. Make a new one |
