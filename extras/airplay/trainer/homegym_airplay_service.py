"""AirPlay on the trainer: takes the phone's music from the relay on the server and serves it to the trainer app.

phone --AirPlay 2--> airplay2_relay.py on the server --one TCP link, opened from here--> this service --loopback--> app

The sound waits in a jitter buffer (2.25 s), so a short Wi-Fi hiccup is not heard. music.py, the same file as on the
server, answers the app. It must lie next to this one. Only loopback is opened here. Sound, passes and song names are
never logged. Python 3.11, standard library only.
"""
import argparse
import collections
import http.server
import json
import os
import re
import signal
import socket
import struct
import sys
import threading
import time

import music

LOG_MAX = 512 * 1024
BYTES_PER_SECOND = music.RATE * 4        # 16 bit, stereo
BLOCK_SECONDS = 0.02
BLOCK_BYTES = BYTES_PER_SECOND // 50
# The prefill stays only a little above music.PAUSE_AFTER, so refilling after a stall does not look like a pause.
# After a long gap a wider cushion holds until the next pause, skip or end. The maximum leaves room for a burst.
PREFILL_SECONDS, RECOVERY_SECONDS, MAX_SECONDS = 2.25, 4.0, 6.0
LONG_GAP_MS = 100
TAIL_AFTER = 0.3        # no new sound for this long: play out what is there
PREFILL_IDLE = 1.25     # the same while filling; a pause after the first burst is normal there
FLUSH_GUARD = 0.15      # sound arriving this soon after a flush was sent before it
TRIM_ABOVE = 0.2        # silence this far above the cushion is dropped
SESSION_IDLE = 6.0      # nothing for this long: the session's JITTER line is written
STATS_EVERY = 300.0     # and one every 5 minutes in between
LINK_HEAD = struct.Struct('>cI')
LINK_MAX = 6 * 1024 * 1024
LINK_HEARTBEAT, LINK_TIMEOUT = 2.0, 10.0
CONTROL_WAIT, WORDS_WAIT = 12.0, 60.0

_log_lock = threading.Lock()
_log_path = None


def log(message):
    line = time.strftime('%Y-%m-%d %H:%M:%S ') + message + '\n'
    with _log_lock:
        try:
            if os.path.exists(_log_path) and os.path.getsize(_log_path) > LOG_MAX:
                os.replace(_log_path, _log_path + '.1')
            with open(_log_path, 'a') as f:
                f.write(line)
        except OSError:
            pass


def quiet(block):
    """Only silence, or the faint noise (+/-1) shairport-sync adds to it."""
    block = bytes(block)
    if block.strip(b'\x00\x01\xff') or len(block) % 2:
        return False                               # cheap: almost every block of music stops here
    samples = memoryview(block).cast('h')
    return max(samples, default=0) <= 1 and min(samples, default=0) >= -1


class JitterBuffer:
    """Sound from the link -> ``sink``, at a steady pace on this trainer's clock.

    It fills up to the cushion, then hands on one 20 ms block every 20 ms. Above MAX_SECONDS the oldest sound goes.
    While more than the cushion waits, leading silence is dropped (shairport-sync starts with 2 s of it in one burst);
    music is never trimmed. When it runs dry in the middle of the music it fills up again. flush() (pause, skip, end)
    empties it at once, or the old song would run on for seconds.

    One JITTER line per session goes to the log. Underruns above 0: the Wi-Fi was away for longer than the cushion."""

    def __init__(self, sink, prefill=PREFILL_SECONDS, maximum=MAX_SECONDS, clock=time.monotonic):
        self.sink, self.clock = sink, clock
        self.prefill_bytes = int(prefill * BYTES_PER_SECOND) // 4 * 4
        self.max_bytes = int(maximum * BYTES_PER_SECOND) // 4 * 4
        self.target_bytes = self.prefill_bytes
        self.recovery_bytes = max(self.prefill_bytes, min(self.max_bytes - BLOCK_BYTES,
                                                          int(RECOVERY_SECONDS * BYTES_PER_SECOND)))
        self.trim_margin = int(TRIM_ABOVE * BYTES_PER_SECOND) // 4 * 4
        self.cond = threading.Condition()
        self.data = bytearray()
        self.playing = False
        self.last_in = -1e9
        self.dry_at = None        # ran dry while playing: an underrun if more sound comes before a flush
        self.flushed_at = -1e9
        self.session = None
        self.underrun_logged = -1e9

    def _ms(self, n):
        return int(n * 1000 // BYTES_PER_SECOND)

    def waiting_ms(self):
        with self.cond:
            return self._ms(len(self.data))

    def _report(self, why):
        s = self.session
        s['reportedAt'] = self.clock()
        log('JITTER %s secs=%d underruns=%d gapMs=%d minMs=%s avgMs=%s maxMs=%d droppedMs=%d trimmedMs=%d flushes=%d '
            'flushedMs=%d pcmMs=%d late=%d end=%s'
            % (why, int(self.clock() - s['startedAt']), s['underruns'], s['gapMs'],
               '-' if s['minFill'] is None else self._ms(s['minFill']),
               self._ms(s['fillSum'] // s['ticks']) if s['ticks'] else '-', self._ms(s['maxFill']),
               self._ms(s['dropped']), self._ms(s['trimmed']), s['flushes'], self._ms(s['flushed']), self._ms(s['pcm']),
               s['late'], s.get('end', '-')))

    def put(self, chunk):
        with self.cond:
            now = self.clock()
            if self.session is None:
                self.target_bytes = self.prefill_bytes
                self.session = {'startedAt': now, 'reportedAt': now, 'pcm': 0, 'underruns': 0, 'gapMs': 0,
                                'minFill': None, 'maxFill': 0, 'dropped': 0, 'flushes': 0, 'flushed': 0, 'late': 0,
                                'trimmed': 0, 'fillSum': 0, 'ticks': 0}
            s = self.session
            if now - self.flushed_at < FLUSH_GUARD:
                s['flushed'] += len(chunk)
                return
            if self.dry_at is not None:
                gap = int((now - self.dry_at) * 1000)
                s['underruns'] += 1
                s['gapMs'] += gap
                if gap >= LONG_GAP_MS:
                    self.target_bytes = self.recovery_bytes
                self.dry_at = None
                if now - self.underrun_logged > 10:
                    self.underrun_logged = now
                    log('JITTER_UNDERRUN gapMs=%d inputGapMs=%d targetMs=%d' %
                        (gap, int((now - self.last_in) * 1000), self._ms(self.target_bytes)))
            self.data += chunk
            self.last_in = now
            s['pcm'] += len(chunk)
            over = len(self.data) - self.max_bytes
            while over > 0 and len(self.data) >= BLOCK_BYTES and quiet(self.data[:BLOCK_BYTES]):
                del self.data[:BLOCK_BYTES]            # leading silence goes first
                s['trimmed'] += BLOCK_BYTES
                over -= BLOCK_BYTES
            if over > 0:
                over = (over + 3) // 4 * 4
                del self.data[:over]
                s['dropped'] += over
            self.cond.notify()

    def flush(self):
        with self.cond:
            if self.session is not None:
                self.session['flushes'] += 1
                self.session['flushed'] += len(self.data)
            self.data.clear()
            self.playing = False
            self.dry_at = None
            self.target_bytes = self.prefill_bytes
            self.flushed_at = self.clock()
            self.cond.notify()

    def run(self, stop):
        next_at = 0.0
        while not stop.is_set():
            block = None
            with self.cond:
                now = self.clock()
                s = self.session
                if s is not None and now - s['reportedAt'] >= STATS_EVERY:
                    self._report('running')
                if not self.playing:
                    if self.data and (len(self.data) >= self.target_bytes or now - self.last_in >= PREFILL_IDLE):
                        self.playing, next_at = True, now
                    else:
                        if s is not None and not self.data and now - self.last_in >= SESSION_IDLE:
                            s['end'] = 'dry' if self.dry_at is not None else 'flush'
                            self._report('session')
                            self.session, self.dry_at = None, None
                        self.cond.wait(0.05)
                        continue
                if now < next_at:
                    self.cond.wait(next_at - now)
                    continue
                fill = len(self.data)
                while fill >= self.target_bytes + self.trim_margin and quiet(self.data[:BLOCK_BYTES]):
                    del self.data[:BLOCK_BYTES]
                    fill -= BLOCK_BYTES
                    s['trimmed'] += BLOCK_BYTES
                if fill >= BLOCK_BYTES:
                    block = bytes(self.data[:BLOCK_BYTES])
                    del self.data[:BLOCK_BYTES]
                    s['minFill'] = fill if s['minFill'] is None else min(s['minFill'], fill)
                    s['maxFill'] = max(s['maxFill'], fill)
                    s['fillSum'] += fill
                    s['ticks'] += 1
                else:
                    if fill:
                        block = bytes(self.data)   # the last of what came
                        self.data.clear()
                    if now - self.last_in < TAIL_AFTER or not fill:
                        self.playing = False
                        self.dry_at = now
                next_at += BLOCK_SECONDS
                if now - next_at > 0.25:           # this thread itself was held up: carry on from now, no burst
                    next_at = now
                    s['late'] += 1
            if block:
                # Real silence for the faint noise: music.py takes only that for a pause.
                self.sink(bytes(len(block)) if quiet(block) else block)


class Link:
    """The one connection to the relay (frames: see airplay2_relay.py), opened again when it breaks: after 1 s, then up
    to 5 s apart. Sound goes to the jitter buffer, metadata to music.py, buttons and questions out, their answers in."""

    def __init__(self, host, port, cast, jitter):
        self.host, self.port, self.cast, self.jitter = host, port, cast, jitter
        self.send_lock, self.lock = threading.Lock(), threading.Lock()
        self.sock = None
        self.waiting, self.serial = {}, 0
        self.finds_words = False        # an older relay hangs up when it is asked

    def send(self, kind, payload):
        sock = self.sock
        if sock is None:
            raise OSError('link down')
        with self.send_lock:
            sock.sendall(LINK_HEAD.pack(kind, len(payload)) + payload)

    def ask(self, kind, question, wait):
        """The relay's answer, or None when none came in time. OSError = there is no link."""
        with self.lock:
            self.serial += 1
            ident, slot = self.serial, [threading.Event(), None]
            self.waiting[ident] = slot
        try:
            self.send(kind, json.dumps({'id': ident, **question}).encode())
            slot[0].wait(wait)
            return slot[1]
        finally:
            with self.lock:
                del self.waiting[ident]

    def press(self, action):
        """One button of the app. True = the phone took it."""
        try:
            result = self.ask(b'C', {'action': action}, CONTROL_WAIT) or {'via': 'link', 'status': 'timeout'}
        except OSError as error:
            result = {'via': 'none', 'status': type(error).__name__}
        log('CONTROL action=%s via=%s status=%s' % (action, self._plain(result.get('via')),
                                                    self._plain(result.get('status'))))
        return result.get('ok') is True

    def words(self, title, artist, album, seconds):
        """The words of a song, looked up by the relay: the trainer itself needs no internet."""
        if not self.finds_words:
            raise OSError('the relay cannot look up words')
        answer = self.ask(b'L', {'title': title, 'artist': artist, 'album': album, 'seconds': seconds}, WORDS_WAIT)
        lines = answer.get('lines') if answer else None
        if not isinstance(lines, list):
            raise OSError('no answer')
        return lines

    def _answer(self, payload):
        value = json.loads(payload)
        with self.lock:
            slot = self.waiting.get(value.get('id'))
            if slot is not None:
                slot[1] = value
                slot[0].set()

    @staticmethod
    def _plain(text):
        return re.sub(r'[^A-Za-z0-9._:=/-]', '_', str(text))[:100]

    @staticmethod
    def _recv(sock, n):
        data = b''
        while len(data) < n:
            chunk = sock.recv(n - len(data))
            if not chunk:
                raise EOFError
            data += chunk
        return data

    def _beat(self, sock, done):
        while not done.wait(LINK_HEARTBEAT):
            try:
                self.send(b'H', b'')
            except OSError:
                try:
                    sock.shutdown(socket.SHUT_RDWR)
                except OSError:
                    pass
                return

    def run(self, stop):
        delay, failures, logged_at = 1.0, 0, -1e9
        while not stop.is_set():
            try:
                sock = socket.create_connection((self.host, self.port), timeout=5)
            except OSError as error:
                failures += 1
                if failures == 1 or time.monotonic() - logged_at > 300:
                    logged_at = time.monotonic()
                    log('LINK_FAILED %s:%d %s tries=%d' % (self.host, self.port, type(error).__name__, failures))
                stop.wait(delay)
                delay = min(delay * 2, 5.0)
                continue
            delay, failures = 1.0, 0
            self.session(sock, stop)
            stop.wait(1.0)

    def session(self, sock, stop):
        sock.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_KEEPALIVE, 1)
        sock.settimeout(LINK_TIMEOUT)
        started, counts, reason = time.monotonic(), collections.Counter(), 'closed'
        self.sock = sock
        log('LINK_UP peer=%s:%d' % (self.host, self.port))
        parser, done = music.Metadata(), threading.Event()
        threading.Thread(target=self._beat, args=(sock, done), daemon=True, name='link-beat').start()
        try:
            self.send(b'S', b'homegym-airplay')
            while not stop.is_set():
                kind, length = LINK_HEAD.unpack(self._recv(sock, LINK_HEAD.size))
                if length > LINK_MAX:
                    raise ValueError('frame too long')
                payload = self._recv(sock, length)
                counts[kind] += length
                if kind == b'P':
                    self.jitter.put(payload)
                elif kind == b'M':
                    for value in parser.feed(payload):
                        if value.get('playing') is False:
                            self.jitter.flush()
                        self.cast.tell(value)
                elif kind in (b'C', b'L'):
                    self._answer(payload)
                elif kind == b'S':
                    self.finds_words = json.loads(payload).get('lyrics') is True
                elif kind != b'H':
                    raise ValueError('unknown frame')
        except EOFError:
            reason = 'peer-closed'
        except socket.timeout:
            reason = 'silent'
        except (OSError, ValueError, AttributeError, struct.error) as error:
            reason = type(error).__name__
        finally:
            done.set()
            self.sock, self.finds_words = None, False
            sock.close()
            self.cast.tell({'playing': False})
            log('LINK_DOWN reason=%s secs=%d pcmBytes=%d metaBytes=%d' % (reason, int(time.monotonic() - started),
                                                                          counts[b'P'], counts[b'M']))


class Handler(http.server.BaseHTTPRequestHandler):
    """What the app asks for, on loopback. music.py does the work; every answer closes its connection."""
    protocol_version = 'HTTP/1.1'

    def end_headers(self):
        self.send_header('Connection', 'close')
        super().end_headers()

    def log_message(self, *args):
        pass

    def do_GET(self):
        if music.handles(self.command, self.path):
            music.handle(self)
        else:
            self.reply(404, b'{"error":"Not served here"}', {})
    do_POST = do_GET

    def reply(self, status, raw, headers):
        self.send_response(status)
        for name, value in {'Content-Type': 'application/json; charset=utf-8', 'Content-Length': str(len(raw)),
                            'Cache-Control': 'no-store', **headers}.items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(raw)

    def signed_in(self):
        return False                                # the people live on the server


def serve(host, port, name, http_port, stop):
    """Starts everything and returns the HTTP server, not yet serving."""
    server = http.server.ThreadingHTTPServer(('127.0.0.1', http_port), Handler)
    server.daemon_threads = True
    cast = music.attach(server, name=name)
    jitter = JitterBuffer(cast.sound)
    link = Link(host, port, cast, jitter)
    cast.remote, cast.words, cast.waiting = link.press, music.Words(link.words), jitter.waiting_ms
    threading.Thread(target=jitter.run, args=(stop,), daemon=True, name='jitter').start()
    threading.Thread(target=link.run, args=(stop,), daemon=True, name='link').start()
    log('SERVICE_READY http=%d relay=%s:%d name=%s' % (server.server_port, host, port, name))
    return server


def main():
    global _log_path
    folder = os.path.dirname(os.path.abspath(__file__))
    p = argparse.ArgumentParser(description='Plays the music of the AirPlay relay through the trainer app.')
    p.add_argument('--relay', required=True, help="the server's address and port, like 10.0.0.5:8766")
    p.add_argument('--name', default=music.NAME, help='the speaker name, as the app sees it')
    p.add_argument('--port', type=int, default=8758, help='loopback port; the same as musicPort in the app')
    p.add_argument('--log', default=os.path.join(folder, 'service.log'))
    a = p.parse_args()
    host, _, port = a.relay.rpartition(':')
    if not host or not port.isdigit():
        p.error('--relay needs an address and a port, like 10.0.0.5:8766')
    _log_path = a.log
    with open(os.path.join(folder, 'service.pid'), 'w') as f:
        f.write(str(os.getpid()))
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    try:
        os.nice(-10)   # sound goes before ordinary background work
    except OSError:
        pass
    stop = threading.Event()
    server = serve(host, int(port), a.name, a.port, stop)
    try:
        server.serve_forever()
    finally:
        stop.set()
        log('SERVICE_STOPPED')


if __name__ == '__main__':
    main()
