"""Talks to Nostr relays: small public servers that keep posts and hand them to whoever asks.

One short connection for each look, over a WebSocket (RFC 6455). A relay sees the internet address of this home, the codes
that are asked for and the posts that are sent, nothing else of the household. What it answers is not trusted.
"""
import base64
import contextlib
import hashlib
import json
import re
import secrets
import socket
import ssl
import struct
import time

from . import nostr

ADDRESS = re.compile(r'(wss?)://([a-z0-9](?:[a-z0-9.-]{0,251}[a-z0-9])?)(?::([0-9]{1,5}))?(/[!-"$-\[\]-~]*)?')
MAGIC = b'258EAFA5-E914-47DA-95CA-C5AB0DC85B11'
QUIET, MOST_BYTES, MOST_POSTS = 8, 6 * 1024 * 1024, 2000     # seconds for a connection; what one answer may bring
TEXT, BINARY, CLOSE, PING, PONG = 1, 2, 8, 9, 10


class NoAnswer(Exception):
    """This relay cannot be used now. The words are for the owner."""


def address(url):
    """The url as it is used, None when it is not one of a relay."""
    match = ADDRESS.fullmatch(url.strip().lower()) if isinstance(url, str) and len(url) <= 300 else None
    return match[0].rstrip('/') if match and 1 <= int(match[3] or 443) <= 65535 else None


def connect(host, port, secure, seconds):
    """Tests put a relay of their own here."""
    plain = socket.create_connection((host, port), seconds)
    try:
        return ssl.create_default_context().wrap_socket(plain, server_hostname=host) if secure else plain
    except BaseException:
        plain.close()
        raise


class Line:
    """An open connection."""

    def __init__(self, sock, end):
        self.sock, self.end, self.held, self.got = sock, end, b'', 0

    def _wait(self):
        left = self.end - time.monotonic()
        if left <= 0:
            raise NoAnswer('It is too slow')
        self.sock.settimeout(left)

    def _more(self):
        self._wait()
        part = self.sock.recv(65536)
        self.got += len(part)
        if not part:
            raise NoAnswer('It hung up')
        if self.got > MOST_BYTES:
            raise NoAnswer('It sent too much')
        self.held += part

    def _take(self, count):
        while len(self.held) < count:
            self._more()
        found, self.held = self.held[:count], self.held[count:]
        return found

    def greet(self, host, path):
        key = base64.b64encode(secrets.token_bytes(16))
        self._wait()
        self.sock.sendall(('GET %s HTTP/1.1\r\nHost: %s\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: %s\r\n'
                           'Sec-WebSocket-Version: 13\r\nUser-Agent: pelotonal\r\n\r\n' % (path, host, key.decode())).encode())
        while b'\r\n\r\n' not in self.held:
            if len(self.held) > 16384:
                raise NoAnswer('It is not a relay')
            self._more()
        head, _, self.held = self.held.partition(b'\r\n\r\n')
        first, *rows = head.decode('latin-1').split('\r\n')
        fields = {name.strip().lower(): value.strip() for name, _, value in (row.partition(':') for row in rows)}
        wanted = base64.b64encode(hashlib.sha1(key + MAGIC).digest()).decode()
        if not re.match(r'HTTP/1\.[01] 101(?: |$)', first) or fields.get('sec-websocket-accept') != wanted:
            raise NoAnswer('It is not a relay')

    def _frame(self, kind, data):
        size, mask = len(data), secrets.token_bytes(4)
        length = bytes([size | 128]) if size < 126 else b'\xfe' + struct.pack('>H', size) if size < 65536 else \
            b'\xff' + struct.pack('>Q', size)
        cover = (mask * (size // 4 + 1))[:size]
        hidden = (int.from_bytes(data) ^ int.from_bytes(cover)).to_bytes(size) if size else b''
        self._wait()
        self.sock.sendall(bytes([128 | kind]) + length + mask + hidden)

    def say(self, *parts):
        self._frame(TEXT, json.dumps(parts, ensure_ascii=False, separators=(',', ':')).encode())

    def hear(self):
        """The next message, [] when it is none a relay sends."""
        whole = b''
        while True:
            first, second = self._take(2)
            kind, size = first & 15, second & 127
            if second & 128 or first & 112:
                raise NoAnswer('It is not a relay')
            if size > 125:
                size = struct.unpack('>H' if size == 126 else '>Q', self._take(2 if size == 126 else 8))[0]
            if size > MOST_BYTES:
                raise NoAnswer('It sent too much')
            data = self._take(size)
            if kind == CLOSE:
                raise NoAnswer('It hung up')
            if kind == PING:
                self._frame(PONG, data)
            if kind > 7:
                continue
            whole += data
            if len(whole) > MOST_BYTES:
                raise NoAnswer('It sent too much')
            if first & 128:
                break
        try:
            found = json.loads(whole)
        except (ValueError, RecursionError):
            return []
        return found if isinstance(found, list) and found and isinstance(found[0], str) else []

    def goodbye(self):
        with contextlib.suppress(OSError, NoAnswer):
            self._frame(CLOSE, struct.pack('>H', 1000))


@contextlib.contextmanager
def _open(url, seconds):
    match = ADDRESS.fullmatch(url)
    if not match:
        raise NoAnswer('This is not the address of a relay')
    secure, host = match[1] == 'wss', match[2]
    try:
        sock = connect(host, int(match[3] or (443 if secure else 80)), secure, min(seconds, QUIET))
    except (OSError, ValueError):
        raise NoAnswer('It cannot be reached') from None
    try:
        line = Line(sock, time.monotonic() + seconds)
        line.greet(host + (':' + match[3] if match[3] else ''), match[4] or '/')
        yield line
        line.goodbye()
    except (OSError, ValueError):
        raise NoAnswer('The connection broke off') from None
    finally:
        sock.close()


def ask(url, filters, seconds=15):
    """The posts this relay has for these filters. Whether they are genuine is not looked at here."""
    name, found = secrets.token_hex(4), {}
    with _open(url, seconds) as line:
        line.say('REQ', name, *filters)
        while True:
            said = line.hear()
            if len(said) > 2 and said[:2] == ['EVENT', name]:
                if nostr.shaped(said[2]):
                    found[said[2]['id']] = said[2]
                if len(found) > MOST_POSTS:
                    raise NoAnswer('It sent too much')
            elif len(said) > 1 and said[0] == 'EOSE' and said[1] == name:
                line.say('CLOSE', name)
                return list(found.values())
            elif len(said) > 1 and said[0] == 'CLOSED' and said[1] == name:
                raise NoAnswer('It refuses: %s' % str(said[2] if len(said) > 2 else '')[:200])


def tell(url, events, seconds=15):
    """{id: '' when it was taken, otherwise why not} for every post the relay answered to."""
    waiting, answers = {event['id'] for event in events}, {}
    with contextlib.suppress(NoAnswer), _open(url, seconds) as line:
        for event in events:
            line.say('EVENT', event)
        while waiting - set(answers):
            said = line.hear()
            if len(said) > 2 and said[0] == 'OK' and said[1] in waiting:
                words = str(said[3] if len(said) > 3 else '')[:200]
                answers[said[1]] = '' if said[2] is True else words or 'It refuses'
    return answers
