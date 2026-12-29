#!/usr/bin/env python3
"""Pelotonal on the bike, from a Mac over the home Wi-Fi, without adb (the bike's UpdateLink, port 47832).

  bike-link.py pair 12345678      pair once, with the code from Apps > Updates > Pair a Mac
  bike-link.py status             version, rider, whether a ride is unfinished, free space, a waiting update
  bike-link.py push [apk]         send a new version; the rider taps Install (default: the newest bike/releases/*.apk, else the
                                  release bike/app built). A web engine the APK leaves out goes first, when the bike lacks it
  bike-link.py engine [apk]       only the web engine that APK needs, if it leaves one out and the bike hasn't got it
  bike-link.py logs [lines]       the app's own log (500 lines unless asked, 5000 at most)
  bike-link.py screen [out.png]   the app's screen in front, as a PNG

The bike is found by --host, else $BIKE_HOST, else the address cached in bike/.bike-host, else mDNS (_rideupdate._tcp via
dns-sd), and the address reached is cached (loopback never is). The key from pairing lives in bike/.update-key (mode 600;
--key-file or $BIKE_KEY_FILE point elsewhere, e.g. for the QA emulator). Every request but pair is signed with HMAC-SHA256
and never carries the key. Python 3 standard library only. household_link.py beside this file, when there is one, adds commands.
"""
import argparse
import hashlib
import hmac
import ipaddress
import json
import os
import re
import secrets
import select
import socket
import subprocess
import sys
import time
import zipfile
from pathlib import Path

BIKE = Path(__file__).resolve().parent.parent
KEY_FILE = BIKE / ".update-key"
HOST_FILE = BIKE / ".bike-host"
RELEASES = BIKE / "releases"
ENGINES = RELEASES / "engine"
BUILT = BIKE / "app/build/outputs/apk/release"
PORT = 47832
SERVICE = "_rideupdate._tcp"
EMPTY_SHA256 = hashlib.sha256(b"").hexdigest()
PAIR_HINT = "On the bike open Apps > Updates > Pair a Mac, then run: bike-link.py pair <code>"


class BikeError(Exception):
    """The bike answered, or the exchange broke after connecting: stop and say why."""


class Unreachable(Exception):
    """Nothing answered at this address: try the next one."""


class Extras:
    """What a home adds to this tool (household_link.py): nothing here."""
    room_tip = ""

    def status(self, answer):
        """Lines of its own under `status`."""

    def push_options(self, parser):
        """Options of its own for `push`."""

    def before_push(self, args, status):
        """Before anything is sent."""

    def commands(self, sub, common):
        """Commands of its own."""


EXTRAS = Extras()


# ---------------------------------------------------------------- finding the bike
def split_host(text):
    text = text.strip()
    m = re.fullmatch(r"\[([0-9a-fA-F:.]+)\](?::(\d+))?", text)
    if m:
        return m.group(1), int(m.group(2) or PORT)
    if text.count(":") == 1:
        host, port = text.split(":")
        return host, int(port)
    return text, PORT


def show_host(host, port):
    h = "[%s]" % host if ":" in host else host
    return h if port == PORT else "%s:%d" % (h, port)


def is_loopback(host):
    try:
        return ipaddress.ip_address(host).is_loopback
    except ValueError:
        return host == "localhost"


def run_for(cmd, seconds, until=None):
    """A command's output lines for at most `seconds` (dns-sd never exits by itself), stopping early once `until` says so."""
    try:
        p = subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)
    except OSError:
        return []
    buf, lines, end = b"", [], time.monotonic() + seconds
    try:
        while True:
            left = end - time.monotonic()
            if left <= 0:
                break
            ready, _, _ = select.select([p.stdout], [], [], left)
            if not ready:
                break
            chunk = os.read(p.stdout.fileno(), 4096)
            if not chunk:
                break
            buf += chunk
            *done, buf = buf.split(b"\n")
            for raw in done:
                line = raw.decode("utf-8", "replace").rstrip("\r")
                lines.append(line)
                if until and until(line):
                    return lines
    finally:
        p.kill()
        p.wait()
    return lines


def mdns():
    """Bikes advertising _rideupdate._tcp on this network, as (address, port), via macOS's dns-sd."""
    names = []

    def added(line):
        m = re.match(r"^\S+\s+Add\s+(\d+)\s+\d+\s+(\S+)\s+(\S+)\s+(.+)$", line)
        if m and m.group(4).strip() not in names:
            names.append(m.group(4).strip())
            return int(m.group(1)) & 1 == 0  # no more coming
        return False

    run_for(["dns-sd", "-B", SERVICE, "local."], 4, added)
    found = []
    for name in names:
        where = []

        def reached(line):
            m = re.search(r"can be reached at (\S+?)\.?:(\d+)", line)
            if m:
                where.append((m.group(1), int(m.group(2))))
            return bool(m)

        run_for(["dns-sd", "-L", name, SERVICE, "local."], 4, reached)
        for host, port in where:
            address = resolve(host)
            if address and (address, port) not in found:
                found.append((address, port))
    return found


def resolve(host):
    try:
        for info in socket.getaddrinfo(host, None, socket.AF_INET, socket.SOCK_STREAM):
            return info[4][0]
    except OSError:
        pass
    got = []

    def address(line):
        m = re.search(r"\sAdd\s+\S+\s+\S+\s+\S+\s+(\d+\.\d+\.\d+\.\d+)\s", line + " ")
        if m:
            got.append(m.group(1))
        return bool(m)

    run_for(["dns-sd", "-G", "v4", host], 3, address)
    return got[0] if got else None


def candidates(args):
    """Where to knock, in order. An address given by --host or $BIKE_HOST is the only one tried."""
    if args.host:
        yield split_host(args.host), "--host"
        return
    if os.environ.get("BIKE_HOST"):
        yield split_host(os.environ["BIKE_HOST"]), "$BIKE_HOST"
        return
    cached = None
    try:
        text = HOST_FILE.read_text().strip()
        if text:
            cached = split_host(text)
            yield cached, "cached"
    except OSError:
        pass
    say("Looking for the bike on the network (mDNS)…")
    for found in mdns():
        if found != cached:
            yield found, "mDNS"


def remember_host(host, port):
    if is_loopback(host):
        return  # the QA emulator's adb forward: never what the real bike is
    try:
        HOST_FILE.write_text(show_host(host, port) + "\n")
    except OSError:
        pass


# ---------------------------------------------------------------- the key
def key_path(args):
    return Path(args.key_file or os.environ.get("BIKE_KEY_FILE") or KEY_FILE)


def read_key(args):
    path = key_path(args)
    try:
        key = path.read_text().strip()
    except OSError:
        raise BikeError("This Mac isn't paired with the bike yet. " + PAIR_HINT)
    if not re.fullmatch(r"[0-9a-f]{64}", key):
        raise BikeError("%s doesn't hold a key. %s" % (path, PAIR_HINT))
    return key


def save_key(args, key):
    path = key_path(args)
    tmp = path.with_name(path.name + ".tmp")
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(key + "\n")
    os.chmod(str(tmp), 0o600)
    os.replace(str(tmp), str(path))
    return path


def signed(key, method, target, body_sha):
    """X-Ride-* headers: HMAC-SHA256(key, method \\n target \\n time \\n nonce \\n body sha256), in hex."""
    t = str(int(time.time() * 1000))
    nonce = secrets.token_urlsafe(18)
    text = "\n".join([method, target, t, nonce, body_sha]).encode()
    sig = hmac.new(bytes.fromhex(key), text, hashlib.sha256).hexdigest()
    return {"X-Ride-Time": t, "X-Ride-Nonce": nonce, "X-Ride-Body-Sha256": body_sha, "X-Ride-Signature": sig}


# ---------------------------------------------------------------- HTTP, by hand (Connection: close, Expect: 100-continue)
class Response:
    def __init__(self, status, reason, headers, body):
        self.status, self.reason, self.headers, self.body = status, reason, headers, body

    def json(self):
        try:
            return json.loads(self.body.decode("utf-8"))
        except ValueError:
            return {}

    def error(self):
        why = self.json().get("error") if self.headers.get("content-type", "").startswith("application/json") else None
        return why or "%d %s" % (self.status, self.reason)


def read_head(stream):
    line = stream.readline(8192)
    if not line:
        raise BikeError("the bike closed the connection without answering")
    m = re.match(rb"HTTP/1\.[01] (\d{3}) ?(.*)", line)
    if not m:
        raise BikeError("not an answer from Ride Together: %r" % line[:80])
    headers = {}
    while True:
        h = stream.readline(8192)
        if h in (b"\r\n", b"\n", b""):
            break
        name, _, value = h.decode("latin-1").partition(":")
        headers[name.strip().lower()] = value.strip()
    return int(m.group(1)), m.group(2).decode("latin-1").strip(), headers


def exchange(host, port, method, target, headers, body=None, upload=None, progress=None, timeout=20):
    """One request. `upload` is (path, size) for a file sent after the bike's 100 Continue."""
    try:
        sock = socket.create_connection((host, port), timeout=4)
    except OSError as e:
        raise Unreachable("%s: %s" % (show_host(host, port), e.strerror or e))
    try:
        sock.settimeout(timeout)
        head = ["%s %s HTTP/1.1" % (method, target), "Host: %s" % show_host(host, port), "Connection: close", "User-Agent: bike-link"]
        length = len(body) if body is not None else upload[1] if upload else 0
        if body is not None or upload:
            head.append("Content-Length: %d" % length)
        if upload:
            kind = "application/vnd.android.package-archive" if target == "/update" else "application/octet-stream"
            head += ["Content-Type: " + kind, "Expect: 100-continue"]
        head += ["%s: %s" % kv for kv in headers.items()]
        sock.sendall(("\r\n".join(head) + "\r\n\r\n").encode("latin-1") + (body or b""))
        stream = sock.makefile("rb")
        if upload:
            # The bike checks the signature, size and free space first; only then does the file go.
            ready, _, _ = select.select([sock], [], [], 15)
            if ready:
                status, reason, h = read_head(stream)
                if status != 100:
                    return Response(status, reason, h, read_body(stream, h))
            send_file(sock, upload[0], upload[1], progress)
            sock.settimeout(180)  # the bike reads an APK back before answering
        status, reason, h = read_head(stream)
        while status == 100:
            status, reason, h = read_head(stream)
        return Response(status, reason, h, read_body(stream, h))
    except socket.timeout:
        raise BikeError("the bike stopped answering (timed out)")
    except (ConnectionError, OSError) as e:
        raise BikeError("the connection broke: %s" % (e.strerror or e))
    finally:
        sock.close()


def read_body(stream, headers):
    n = headers.get("content-length")
    if n is not None and n.isdigit():
        data = stream.read(int(n))
        if len(data) < int(n):
            raise BikeError("the answer was cut short")
        return data
    return stream.read()


def send_file(sock, path, size, progress):
    sent, start = 0, time.monotonic()
    with open(path, "rb") as f:
        while True:
            chunk = f.read(1 << 20)
            if not chunk:
                break
            sock.sendall(chunk)
            sent += len(chunk)
            if progress:
                progress(sent, size, time.monotonic() - start)


def request(args, method, target, body=None, upload=None, sign=True, progress=None, timeout=20):
    """Tries each address in turn until one answers; caches it. Returns (response, address it reached)."""
    key = read_key(args) if sign else None
    tried = []
    for (host, port), how in candidates(args):
        for attempt in range(2):
            headers = {}
            if sign:  # signed afresh each time: a nonce is good once
                sha = upload[2] if upload else hashlib.sha256(body).hexdigest() if body is not None else EMPTY_SHA256
                headers = signed(key, method, target, sha)
            try:
                resp = exchange(host, port, method, target, headers, body, upload[:2] if upload else None, progress, timeout)
            except Unreachable as e:
                tried.append("%s (%s)" % (e, how))
                break
            if resp.status == 429 and attempt == 0 and "code" not in resp.error():
                time.sleep(1.5)  # a few requests a second at most: wait our turn once
                continue
            remember_host(host, port)
            return resp, show_host(host, port)
    raise Unreachable("Couldn't reach the bike" + (": tried " + "; ".join(tried) if tried else ": nothing answered to mDNS")
                      + ".\nIs it awake on the home Wi-Fi with Ride Together running? Try --host <bike address>.")


def checked(resp):
    if resp.status == 200:
        return resp
    why = resp.error()
    if resp.status == 401 and "code" not in why:
        why += "\n" + PAIR_HINT
    raise BikeError("The bike said no (%d): %s" % (resp.status, why))


# ---------------------------------------------------------------- commands
def say(text):
    print(text, file=sys.stderr, flush=True)


def mac_name():
    try:
        name = subprocess.run(["scutil", "--get", "ComputerName"], capture_output=True, text=True, timeout=3).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        name = ""
    return name or socket.gethostname()


def cmd_pair(args):
    code = re.sub(r"\D", "", args.code)
    if len(code) != 8:
        raise BikeError("The pairing code is 8 digits, as shown on the bike.")
    body = json.dumps({"code": code, "name": mac_name()}).encode()
    resp, where = request(args, "POST", "/pair", body=body, sign=False)
    if resp.status != 200:
        raise BikeError("Pairing didn't work (%d): %s" % (resp.status, resp.error()))
    answer = resp.json()
    key = answer.get("key", "")
    if not re.fullmatch(r"[0-9a-f]{64}", key):
        raise BikeError("The bike's answer had no key.")
    path = save_key(args, key)
    print("Paired with %s %s at %s. The key is in %s." % (answer.get("bike", "Ride Together"), answer.get("versionName", ""), where, path))


def size_text(n):
    return "%.2f GB" % (n / 1024 ** 3) if n >= 1024 ** 3 else "%.0f MB" % (n / 1024 ** 2)


def ago(ms):
    s = max(0, time.time() - ms / 1000)
    return "just now" if s < 60 else "%d min ago" % (s // 60) if s < 3600 else "%d h ago" % (s // 3600) if s < 86400 else time.strftime("%b %d", time.localtime(ms / 1000))


def cmd_performance(args):
    resp, _ = request(args, "GET", "/performance")
    print(json.dumps(checked(resp).json(), ensure_ascii=False))


def cmd_status(args):
    resp, where = request(args, "GET", "/status?storage=1" if args.storage else "/status", timeout=60 if args.storage else 20)
    s = checked(resp).json()
    if args.json:
        print(json.dumps(s, indent=2, ensure_ascii=False))
        return
    print("Ride Together %s (%s) at %s" % (s.get("versionName"), s.get("versionCode"), where))
    print("Rider: %s · %s" % (s.get("rider"), "a ride is active or unfinished" if s.get("riding") else "not riding"))
    print("Free space: %s" % size_text(s.get("freeBytes") or 0))
    print("Update waiting: %s" % (("Ride Together %s (the rider taps Install)" % s["updateReady"]) if s.get("updateReady") else "none"))
    if s.get("lastUpdateAt"):
        print("Last update from the Mac: %s" % ago(s["lastUpdateAt"]))
    engine = s.get("engine")
    if engine:
        if engine.get("inApk"):
            print("Web engine: inside the app")
        elif engine.get("ready"):
            print("Web engine: ready (%s)" % size_text(engine.get("bytes") or 0))
        else:
            print("Web engine: not on the bike yet: send it with bike-link.py engine")
        waiting = [h for h in engine.get("have") or [] if h != engine.get("sha256")]
        if waiting:
            print("  also kept for a newer version: %s" % ", ".join(h[:12] for h in waiting))
    EXTRAS.status(s)
    if "roomBytes" in s:
        # Android keeps a reserve free for itself; this is what an install may use, and an update needs ~1.9x its APK of it.
        print("Usable for installs: %s" % size_text(s.get("roomBytes") or 0))
    if s.get("storage"):
        print("Ride Together's storage%s:" % (" (approximate)" if s["storage"].get("approximate") else ""))
        for name, size in s["storage"].items():
            if name != "approximate":
                print("  %10s  %s" % (size_text(size), name))


def version_key(path):
    m = re.search(r"(\d+(?:\.\d+)*)\.apk$", path.name)
    return tuple(int(x) for x in m.group(1).split(".")) if m else ()


def release_apk(name):
    if name:
        apk = Path(name)
    else:
        apks = sorted((p for p in RELEASES.glob("*.apk") if version_key(p)), key=version_key) or sorted(BUILT.glob("*.apk"))
        if not apks:
            raise BikeError("No APK given and none in %s or %s." % (RELEASES, BUILT))
        apk = apks[-1]
    if not apk.is_file():
        raise BikeError("No such APK: %s" % apk)
    return apk


INSTALL_SLACK = 16 * 1024 * 1024


def install_room(apk):
    """Room the bike needs before an upload: the saved APK, then Android 10's own check, which unpacks the native libraries
    into its session and counts the APK and the libraries again (UpdateRules.installRoom on the bike)."""
    with zipfile.ZipFile(apk) as z:
        libs = sum(i.file_size for i in z.infolist()
                   if i.filename.startswith("lib/arm64-v8a/") and i.filename.endswith(".so") and i.filename.count("/") == 2)
    size = apk.stat().st_size
    return size + size + 2 * libs + INSTALL_SLACK


def apk_engine(apk):
    """The web engine an APK needs (its assets/engine.json: sha256, bytes, versionCode, versionName), or None when it's inside."""
    with zipfile.ZipFile(apk) as z:
        try:
            data = z.read("assets/engine.json")
        except KeyError:
            return None
    try:
        need = json.loads(data.decode("utf-8"))
    except ValueError:
        need = {}
    if not re.fullmatch(r"[0-9a-f]{64}", str(need.get("sha256"))) or type(need.get("bytes")) is not int or need["bytes"] <= 0:
        raise BikeError("%s's assets/engine.json doesn't name a web engine." % apk.name)
    return need


def engine_file(need):
    """The engine on this Mac (bike/releases/engine/<sha256>.so), checked against its name."""
    path = ENGINES / (need["sha256"] + ".so")
    if not path.is_file():
        raise BikeError("The web engine %s needs isn't on this Mac (%s). Building the release puts it there."
                        % (need.get("versionName") or "this version", path))
    if path.stat().st_size != need["bytes"] or file_sha(path) != need["sha256"]:
        raise BikeError("%s isn't the engine its name says (wrong size or SHA-256). Build the release again." % path)
    return path


ENGINE_SPARE = 64 * 1024 * 1024  # EngineRules.SPARE: room the bike keeps over an engine it stores


def bike_status(args):
    resp, _ = request(args, "GET", "/status?storage=1", timeout=60)
    return checked(resp).json()


def send_engine(args, need, path):
    say("Sending the web engine %s (%s)…" % (need["sha256"][:12], size_text(need["bytes"])))
    resp, where = request(args, "POST", "/engine", upload=(str(path), need["bytes"], need["sha256"]), progress=progress_bar(), timeout=60)
    if resp.status != 200:
        raise BikeError("The bike refused the web engine (%d): %s" % (resp.status, resp.error()) + ("\n" + PAIR_HINT if resp.status == 401 else ""))
    a = resp.json()
    if not a.get("received"):
        print("The bike at %s already had web engine %s." % (where, need["sha256"][:12]))
    elif a.get("inUse"):
        print("Web engine %s is on the bike at %s%s." % (need["sha256"][:12], where, " and ready" if a.get("ready") else ""))
    else:
        print("Web engine %s is on the bike at %s, kept for %s." % (need["sha256"][:12], where, need.get("versionName") or "the version that needs it"))


def short_of_room(what, need, room):
    return ("The bike can't take %s yet: it needs %s free and the bike has %s. Free about %s first%s, "
            "or send it with --anyway." % (what, size_text(need), size_text(room), size_text(need - room), EXTRAS.room_tip))


def cmd_push(args):
    apk = release_apk(args.apk)
    size, sha = apk.stat().st_size, file_sha(apk)
    need = apk_engine(apk)
    status = bike_status(args)
    running, takes_engine = status.get("versionCode"), status.get("engine") is not None
    have = set((status.get("engine") or {}).get("have") or [])
    installed = need is not None and type(running) is int and running == need.get("versionCode")
    engine = need is not None and takes_engine and need["sha256"] not in have
    if installed and not engine:
        print("The bike already runs Ride Together %s (%s) and has its web engine: nothing to send." % (status.get("versionName"), running))
        return
    path = engine_file(need) if engine else None
    # Room for everything that goes (EngineRules.pushRoom on the bike): the engine, then the APK and its install.
    room = status.get("roomBytes")
    want = (need["bytes"] if engine else 0) + (ENGINE_SPARE if installed else install_room(apk))
    if not args.anyway and type(room) is int and room < want:
        what = "the web engine" if installed else ("the web engine and " if engine else "") + apk.name
        raise BikeError(short_of_room(what, want, room))
    EXTRAS.before_push(args, status)
    if engine:
        send_engine(args, need, path)
    if installed:
        return
    say("Sending %s (%s)…" % (apk.name, size_text(size)))
    resp, where = request(args, "POST", "/update", upload=(str(apk), size, sha), progress=progress_bar())
    if resp.status != 200:
        raise BikeError("The bike refused the update (%d): %s" % (resp.status, resp.error()) + ("\n" + PAIR_HINT if resp.status == 401 else ""))
    a = resp.json()
    print("Ride Together %s (%s) is ready on the bike at %s." % (a.get("versionName"), a.get("versionCode"), where))
    if a.get("riding"):
        print("A ride is active or unfinished: the bike offers the update once it ends.")
    else:
        print("Tap Install on the bike (Home asks; Android confirms).")
    if need is not None and not takes_engine:
        print("Its web engine (%s) goes separately, and the Ride Together running now (%s) can't take it. Once %s is installed, "
              "run this again (or bike-link.py engine) to send it; until then Music, Watch and Scenic say the engine is "
              "missing, and the rest works." % (size_text(need["bytes"]), status.get("versionName"), a.get("versionName")))


def cmd_engine(args):
    """Only the web engine an APK needs (no APK): for a bike that has just installed it, or ahead of a newer version."""
    apk = release_apk(args.apk)
    need = apk_engine(apk)
    if need is None:
        raise BikeError("%s carries its web engine inside: there's nothing to send on its own." % apk.name)
    status = bike_status(args)
    if status.get("engine") is None:
        raise BikeError("The bike's Ride Together (%s) can't take the web engine yet: send %s with bike-link.py push, tap Install, "
                        "then run this again." % (status.get("versionName"), apk.name))
    if need["sha256"] in (status["engine"].get("have") or []):
        print("The bike already has web engine %s." % need["sha256"][:12])
        return
    path = engine_file(need)
    room, want = status.get("roomBytes"), need["bytes"] + ENGINE_SPARE
    if not args.anyway and type(room) is int and room < want:
        raise BikeError(short_of_room("the web engine", want, room))
    send_engine(args, need, path)


def file_sha(path):
    sha = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            sha.update(chunk)
    return sha.hexdigest()


def progress_bar():
    shown = [0.0]

    def progress(sent, total, seconds):
        now = time.monotonic()
        if sent < total and now - shown[0] < 0.2:
            return
        shown[0] = now
        rate = sent / max(seconds, 0.001) / 1024 ** 2
        sys.stderr.write("\r  %5.1f%%  %s of %s  %.1f MB/s   " % (100.0 * sent / total, size_text(sent), size_text(total), rate))
        sys.stderr.flush()
        if sent >= total:
            sys.stderr.write("\n  Sent. The bike is checking it…\n")
    return progress


def cmd_logs(args):
    lines = args.lines or 500
    resp, _ = request(args, "GET", "/logs?lines=%d" % lines, timeout=30)
    sys.stdout.buffer.write(checked(resp).body)


def cmd_screen(args):
    out = Path(args.out or "bike-screen-%s.png" % time.strftime("%Y%m%d-%H%M%S"))
    resp, where = request(args, "GET", "/screen", timeout=30)
    data = checked(resp).body
    if not data.startswith(b"\x89PNG"):
        raise BikeError("The bike's answer wasn't a PNG.")
    out.write_bytes(data)
    print("Saved the screen from %s to %s (%s)." % (where, out, size_text(len(data)) if len(data) >= 1024 ** 2 else "%d KB" % (len(data) // 1024)))


def main():
    def options(default):
        o = argparse.ArgumentParser(add_help=False)
        o.add_argument("--host", default=default, help="the bike's address (host or host:port); skips the cache and mDNS")
        o.add_argument("--key-file", default=default, help="where the pairing key lives (default bike/.update-key)")
        return o
    # The options work before or after the command; the command's copy mustn't reset one given before it.
    common = options(argparse.SUPPRESS)
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0], parents=[options(None)],
                                     epilog="Pair once: " + PAIR_HINT)
    sub = parser.add_subparsers(dest="command", required=True)
    p = sub.add_parser("pair", parents=[common], help="pair this Mac with the code shown on the bike")
    p.add_argument("code")
    p.set_defaults(run=cmd_pair)
    p = sub.add_parser("status", parents=[common], help="the bike's version, rider and any waiting update")
    p.add_argument("--json", action="store_true", help="print the raw answer")
    p.add_argument("--storage", action="store_true", help="also list what's using the app's space, folder by folder")
    p.set_defaults(run=cmd_status)
    p = sub.add_parser("performance", parents=[common], help="read-only memory and CPU counters as JSON")
    p.set_defaults(run=cmd_performance)
    p = sub.add_parser("push", parents=[common], help="send a new version (default: the newest)")
    p.add_argument("apk", nargs="?")
    p.add_argument("--anyway", action="store_true", help="send it even if the bike looks too full to install it")
    EXTRAS.push_options(p)
    p.set_defaults(run=cmd_push)
    p = sub.add_parser("engine", parents=[common], help="send only the web engine an APK needs (default: the newest)")
    p.add_argument("apk", nargs="?")
    p.add_argument("--anyway", action="store_true", help="send it even if the bike looks too full")
    p.set_defaults(run=cmd_engine)
    p = sub.add_parser("logs", parents=[common], help="Ride Together's own log")
    p.add_argument("lines", nargs="?", type=int)
    p.set_defaults(run=cmd_logs)
    p = sub.add_parser("screen", parents=[common], help="save the screen in front as a PNG")
    p.add_argument("out", nargs="?")
    p.set_defaults(run=cmd_screen)
    EXTRAS.commands(sub, common)
    args = parser.parse_args()
    try:
        args.run(args)
    except Unreachable as e:
        say(str(e))
        return 3
    except BikeError as e:
        say(str(e).strip())
        return 1
    except KeyboardInterrupt:
        return 130
    return 0


if __name__ == "__main__":
    if (Path(__file__).resolve().parent / "household_link.py").is_file():
        sys.dont_write_bytecode = True
        import household_link
        EXTRAS = household_link.extras(sys.modules["__main__"])
    sys.exit(main())
