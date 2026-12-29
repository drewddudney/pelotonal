"""The page of this home, opened on the server's own computer with a one-time link. It is the page the phones open (/gym/), with
the right to change everything, for one browser and until it is locked or left alone for half an hour.
"""
from contextlib import contextmanager
from http.server import ThreadingHTTPServer
import re
import secrets
import sys
import threading
import time

from . import owner
from .companion_api import ApiError, Companion, Handler
from .my_gym_api import page

IDLE_SECONDS = 30 * 60
MINE = re.compile(r'/v1/(?:gym|home|week|profiles/[^/]+/(?:photo|look))')
ENDED = 'This session has ended. Run the dashboard command again.'


class Owner(Companion):
    """The same answers as for a phone. The key of the link opens one session and is spent by that."""

    def __init__(self, config, household):
        super().__init__(config, household=household)
        self.guard, self.opened, self.closed = threading.Lock(), False, threading.Event()
        self.secret, self.expires, self.name = secrets.token_urlsafe(32), time.monotonic() + IDLE_SECONDS, None

    def check_caller(self, handler):
        origins = handler.headers.get_all('Origin') or []
        if (handler.client_address[0] != '127.0.0.1' or handler.headers.get_all('Host') != [self.name]
                or 'Transfer-Encoding' in handler.headers or origins not in ([], ['http://' + self.name])
                or handler.command != 'GET' and not origins or len(handler.headers.get_all('Authorization') or []) > 1):
            raise ApiError(403, 'Use the private link on this computer')

    def session(self, handler, opening=False):
        supplied = (handler.headers.get('Authorization') or '').encode('latin-1')
        with self.guard:
            if (not self.secret or time.monotonic() >= self.expires or opening == self.opened
                    or not secrets.compare_digest(supplied, ('Bearer ' + self.secret).encode())):
                raise ApiError(401, ENDED)
            self.expires = time.monotonic() + IDLE_SECONDS
            if opening:
                self.opened, self.secret = True, secrets.token_urlsafe(32)
            return self.secret

    def user(self, handler):
        self.session(handler)
        everybody = list(self.household.people())
        return {'name': 'this computer', 'profile': None, 'login': 'owner', 'via': 'this computer', 'kind': 'owner',
                'read': everybody, 'write': everybody, 'owner': True}

    def route(self, handler, method, path, query, body):
        if method == 'GET' and (path == '/' or path.startswith('/gym/')):
            return page('/gym/' if path == '/' else path, None)
        if (method, path) == ('POST', '/v1/session'):
            if body == {'action': 'lock'}:
                self.session(handler)
                self.secret = None                  # the server closes when this answer is out
                return 200, {}
            return 200, {'session': self.session(handler, opening=True)}
        if not MINE.fullmatch(path):
            raise ApiError(404, 'There is nothing here')
        user = self.user(handler)
        if path == '/v1/home' and method in ('GET', 'POST'):
            return owner.answer(self.household, method, body)
        return self.my_gym.people(handler, user, user['read'], method, path, query, body) or self._none()

    def _none(self):
        raise ApiError(404, 'There is nothing here')


class OwnerServer(ThreadingHTTPServer):
    daemon_threads, timeout = True, .5

    def __init__(self, home, port=0):
        from .service import config_for
        self.companion = Owner(config_for(home, home.home['port']), home)
        super().__init__(('127.0.0.1', port), Handler)
        self.companion.name = '127.0.0.1:%d' % self.server_port

    def finish_request(self, request, client_address):
        request.settimeout(20)
        try:
            super().finish_request(request, client_address)
        finally:
            if not self.companion.secret:
                self.companion.closed.set()

    def handle_error(self, request, client_address):
        sys.stderr.write('%s in the settings\n' % sys.exc_info()[0].__name__)

    def run(self):
        with self:
            while not self.companion.closed.is_set() and time.monotonic() < self.companion.expires:
                self.handle_request()

    def announce(self):
        print('Open this one-time link on this computer. Keep it private.')
        print('http://%s/gym/#%s' % (self.companion.name, self.companion.secret), flush=True)
        print('Lock the page when you are done. It closes after 30 minutes without use.', flush=True)


def serve(home, port=0):
    server = OwnerServer(home, port)
    server.announce()
    try:
        server.run()
    except KeyboardInterrupt:
        pass


@contextmanager
def startup_session(home):
    """The settings may close before the rest of the server."""
    server = OwnerServer(home)
    worker = threading.Thread(target=server.run, name='homegym-settings', daemon=True)
    worker.start()
    try:
        server.announce()
        yield
    finally:
        server.companion.closed.set()
        worker.join()
