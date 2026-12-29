"""A door of its own in the home network, for machines that cannot reach the address of the phones: a bike has no Tailscale.

HTTPS with a certificate this server makes itself. Nobody vouches for it, so its check number stands beside the code and the
machine shows the same one before it sends anything. The door knows only the routes of machines.
"""
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import ipaddress
import json
import os
from pathlib import Path
import re
import socket
import socketserver
import ssl
import subprocess
import sys
import tempfile
import threading
import time
import traceback
from urllib.parse import parse_qs, urlsplit

from . import calls
from .checks import ApiError, need
from .gym import etag

BODY = 256000                   # bytes of one request
SILENCE, LIFETIME = 15, 30      # idle and absolute seconds, including TLS, headers and body
SLOTS, PER_ADDRESS = 12, 4      # leave room for other machines when one is busy
AGAIN = 30                      # seconds until the door is tried again: this computer has no address yet


def check_number(der):
    """The first 40 bits of the certificate's SHA-256, in words of digits that are easy to compare."""
    digits = '%013d' % int.from_bytes(hashlib.sha256(der).digest()[:5], 'big')
    return ' '.join((digits[:5], digits[5:9], digits[9:]))


def certificate(folder):
    """(certificate, key) of this door. Made once: machines keep trusting exactly this one."""
    folder = Path(folder)
    folder.mkdir(mode=0o700, parents=True, exist_ok=True)
    cert, key = folder / 'door.pem', folder / 'door.key'
    if not (cert.exists() and key.exists()):
        with tempfile.TemporaryDirectory(dir=folder) as half:
            made = Path(half)
            try:
                subprocess.run(['openssl', 'req', '-x509', '-newkey', 'rsa:2048', '-sha256', '-nodes', '-days', '9000',
                                '-subj', '/CN=Pelotonal at home', '-keyout', made / 'key', '-out', made / 'cert'],
                               check=True, capture_output=True, timeout=60)
            except (OSError, subprocess.SubprocessError) as error:
                raise ValueError('Install openssl on this computer first. It makes the certificate of this door') from error
            for path in made.iterdir():
                os.chmod(path, 0o600)
            os.replace(made / 'key', key)
            os.replace(made / 'cert', cert)
    return cert, key


def says(settings, folder):
    """What stands beside a code, for a machine to find this door and to know it again."""
    cert = Path(settings['cert']) if settings.get('cert') else Path(folder) / 'door.pem'
    out = {'address': 'https://%s:%d' % (settings['host'], settings['port'])}
    try:
        return {**out, 'check': check_number(ssl.PEM_cert_to_DER_cert(cert.read_text()))}
    except (OSError, ValueError):
        return out


def settings(host, port, cert=None, key=None):
    """The checked settings of a door."""
    address = ipaddress.IPv4Address(host)
    if not address.is_private or address.is_loopback or address.is_unspecified:
        raise ValueError('Use the address of this computer in your home network, such as 192.168.1.20')
    if type(port) is not int or not 1024 <= port <= 65535:
        raise ValueError('Use a port from 1024 to 65535')
    if (cert is None) != (key is None):
        raise ValueError('A certificate and its key belong together')
    return {'host': str(address), 'port': port, **({'cert': str(cert), 'key': str(key)} if cert else {})}


def say(words):
    """One line of the log. Never a code, a token, a name, a picture or a path."""
    sys.stderr.write(time.strftime('%Y-%m-%d %H:%M:%S ') + words + '\n')
    sys.stderr.flush()


class Handler(BaseHTTPRequestHandler):
    """One request on every line."""
    protocol_version, timeout = 'HTTP/1.1', SILENCE

    def version_string(self):
        return 'Pelotonal'

    def log_message(self, *args):
        pass

    def log_request(self, code='-', size='-'):
        say('machine %s %s' % (self.command if hasattr(self, 'do_%s' % self.command) else '-', code))

    def send_error(self, code, message=None, explain=None):
        """What http.server itself refuses."""
        self.close_connection = True
        self._send(code, {'error': 'This is not a request this server understands'})

    def _serve(self):
        self.close_connection = True
        try:
            raw = self._body()
            need(self.headers.get_all('Host') == [self.server.host] and 'Origin' not in self.headers
                 and len(self.headers.get_all('Authorization', [])) < 2, 'This door is not for web pages', 403)
            url = urlsplit(self.path)
            status, value = calls.answer(self.server.gym, self.command, url.path, parse_qs(url.query), self.headers, raw)
        except ApiError as refused:
            status, value = refused.status, {'error': refused.message, **refused.extra}
        except (ConnectionError, TimeoutError, ssl.SSLError):
            return                                          # nobody is there any more
        except Exception as error:
            last = traceback.extract_tb(error.__traceback__)[-1]
            say('%s in %s:%d' % (type(error).__name__, Path(last.filename).name, last.lineno))
            status, value = 500, {'error': 'Something went wrong on your home server'}
        self._send(status, value)

    do_GET = do_POST = do_PUT = _serve

    def _body(self):
        """The body as it came. It is read before anything is refused: whoever is still sending does not listen."""
        sizes = self.headers.get_all('Content-Length', [])
        need('Transfer-Encoding' not in self.headers and len(sizes) < 2 and all(re.fullmatch('[0-9]{1,9}', size) for size in sizes),
             'Send the body in one piece, with its length')
        size = int(sizes[0]) if sizes else 0
        if size > BODY:
            # Let a sender finish a modest overrun so it can read the refusal. Never keep its body.
            left = min(size, 8 * BODY)
            while left and (piece := self.rfile.read(min(left, 65536))):
                left -= len(piece)
            need(False, 'This is too large', 413)
        raw = self.rfile.read(size)
        need(len(raw) == size, 'A part of this is missing')
        return raw

    def _send(self, status, value):
        data = json.dumps(value, ensure_ascii=False, separators=(',', ':')).encode()
        mark = etag(data) if status == 200 and self.command == 'GET' else None
        same = mark and '"%s"' % mark in self.headers.get('If-None-Match', '')
        try:
            self.send_response(304 if same else status)
            if not same:
                self.send_header('Content-Type', 'application/json; charset=utf-8')
                self.send_header('Content-Length', str(len(data)))
            if mark:
                self.send_header('ETag', '"%s"' % mark)
            if status == 401:
                self.send_header('WWW-Authenticate', 'Bearer')
            self.send_header('Cache-Control', 'private, no-cache' if mark else 'no-store')
            self.send_header('X-Content-Type-Options', 'nosniff')
            self.send_header('Connection', 'close')
            self.end_headers()
            if not same:
                self.wfile.write(data)
        except OSError:
            pass                                            # nobody is there any more


class Server(ThreadingHTTPServer):
    daemon_threads, request_queue_size = True, 32

    def __init__(self, gym, host, port, cert, key):
        self.gym, self._slots, self._lock = gym, {}, threading.Lock()
        self._tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        self._tls.minimum_version = ssl.TLSVersion.TLSv1_2
        self._tls.load_cert_chain(cert, key)
        super().__init__((host, port), Handler)
        self.host = '%s:%d' % (host, self.server_port)

    def server_bind(self):                                  # without asking the network for the name of this computer
        socketserver.TCPServer.server_bind(self)
        self.server_name, self.server_port = self.server_address[:2]

    def verify_request(self, request, client_address):
        address = ipaddress.ip_address(client_address[0])
        return address.is_private or address.is_loopback

    def handle_error(self, request, client_address):
        say('%s on a line' % sys.exc_info()[0].__name__)

    def get_request(self):
        request, address = super().get_request()
        return self._tls.wrap_socket(request, server_side=True, do_handshake_on_connect=False), address

    def process_request(self, request, client_address):
        host = client_address[0]
        with self._lock:
            used = self._slots.get(host, 0)
            room = used < PER_ADDRESS and sum(self._slots.values()) < SLOTS
            if room:
                self._slots[host] = used + 1
        if not room:
            return self.shutdown_request(request)
        try:
            super().process_request(request, client_address)
        except BaseException:
            self._release(host)
            raise

    def _release(self, host):
        with self._lock:
            self._slots[host] -= 1
            if not self._slots[host]:
                del self._slots[host]

    def process_request_thread(self, request, client_address):
        # settimeout alone starts over on every byte. Cover the handshake and the request with one deadline.
        def expire():
            try:
                socket.socket.shutdown(request, socket.SHUT_RDWR)
            except OSError:
                pass                                        # already closed
        deadline = threading.Timer(LIFETIME, expire)
        deadline.daemon = True
        deadline.start()
        try:
            super().process_request_thread(request, client_address)
        finally:
            deadline.cancel()
            self._release(client_address[0])

    def finish_request(self, request, client_address):
        """The greeting is here and not where lines are taken, so that somebody who says nothing keeps nobody waiting."""
        request.settimeout(SILENCE)
        try:
            request.do_handshake()
        except OSError:
            return
        super().finish_request(request, client_address)


class Door:
    """Opens as soon as this computer has its address, and closes with the server."""

    def __init__(self, gym, settings, folder):
        self.gym, self.settings, self.folder = gym, settings, folder
        self.server, self._why, self._stopping = None, None, threading.Event()
        self._worker = threading.Thread(target=self._run, name='homegym-door', daemon=True)

    def __enter__(self):
        self._worker.start()
        return self

    def __exit__(self, *_):
        self._stopping.set()
        self._worker.join()
        if self.server:
            self.server.shutdown()
            self.server.server_close()

    def _run(self):
        while not self._stopping.is_set():
            try:
                cert, key = ((self.settings['cert'], self.settings['key']) if self.settings.get('cert') else certificate(self.folder))
                self.server = Server(self.gym, self.settings['host'], self.settings['port'], cert, key)
            except (OSError, ValueError) as error:
                why = type(error).__name__
                if why != self._why:
                    say('the door for machines stays closed: ' + why)
                self._why = why
                self._stopping.wait(AGAIN)
            else:
                threading.Thread(target=self.server.serve_forever, name='homegym-machines', daemon=True).start()
                say('machines may connect on ' + self.server.host)
                return
