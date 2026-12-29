"""The AI coach of this home: whichever one the household runs (`coach/` in this project, or anything that speaks the
same API). The phones ask this server, this server asks the coach.

The phone needs no second address and no second sign-in, and the coach never has to know who is calling: the server has
already checked which person this phone may act as. The coach gets none of the phone's keys.

One key works both ways: the server shows it to the coach, and the coach signs in with it to read everybody's workouts and
to save the Daily Lifts it plans.
"""
import hmac
import http.client
import ipaddress
import json
import re
import ssl
import urllib.parse

from . import tokens
from .companion_api import ID, ApiError
from .household import text

SCHEMA = """
CREATE TABLE IF NOT EXISTS coach (
    singleton INTEGER PRIMARY KEY CHECK(singleton=1),
    url TEXT NOT NULL, name TEXT NOT NULL, key TEXT NOT NULL
);
"""

PREFIX = '/coach'
NAME = 'Coach'
MAX_NAME = 24
MAX_ANSWER = 2_000_000
MAX_BODY = 16 * 1024
ANSWER_S = 120              # a chat answer is written by a model, which can take a while on a small computer
LOOK_S = 6
TAILNET = ipaddress.ip_network('100.64.0.0/10')
PERSONAL = re.compile(r'/v1/profiles/(%s)(?:/[A-Za-z0-9_%%.~-]{1,200}){1,3}' % ID)
SIGNED_IN = '/v1/oura/callback'     # the ring maker sends the browser back here, without this server's sign-in
PASSED_ON = ('Retry-After', 'Location')


class Answer:
    """What the coach said, handed on byte for byte."""
    def __init__(self, status, kind, data, headers):
        self.status, self.kind, self.data, self.headers = status, kind, data, headers


def coach_address(value):
    """The key and everybody's training travel over this, so without HTTPS only on this computer or inside Tailscale."""
    value = text(value, 200).rstrip('/')
    url = urllib.parse.urlsplit(value)
    try:
        port = url.port
    except ValueError:
        port = 0
    if (url.scheme not in ('http', 'https') or not url.hostname or port == 0 or url.username or url.password or
            any(c in value for c in '?#@\\ ') or not re.fullmatch(r'(?:/[A-Za-z0-9_~-][A-Za-z0-9._~-]*)*', url.path)):
        raise ValueError('Enter the address of the coach, such as http://127.0.0.1:8748/coach')
    if url.scheme == 'http' and not private_line(url.hostname):
        raise ValueError('Use https:// for a coach on another computer, or its Tailscale address (100.…)')
    return value


def private_line(host):
    if host == 'localhost':
        return True
    try:
        address = ipaddress.ip_address(host)
    except ValueError:
        return False
    return address.is_loopback or (address.version == 4 and address in TAILNET)


class Coach:
    def __init__(self, home):
        self.home = home
        with home.connect(write=True) as db:
            db.executescript(SCHEMA)

    def _row(self, db=None):
        if db is None:
            with self.home.connect() as db:
                return db.execute('SELECT url,name,key FROM coach').fetchone()
        return db.execute('SELECT url,name,key FROM coach').fetchone()

    def current(self, db=None):
        """What the page and the phones may know. The key stays here."""
        row = self._row(db)
        return {'url': row['url'], 'name': row['name']} if row else None

    def for_phone(self):
        row = self._row()
        return {'name': row['name'], 'path': PREFIX} if row else None

    def connect(self, url, name=None, new_key=False):
        """Returns the key the coach has to have (server_key_file), when it is a new one."""
        url = coach_address(url)
        with self.home.connect(write=True) as db:
            row = self._row(db)
            name = text(name, MAX_NAME) if name else row['name'] if row else NAME
            # A key goes to one place only. Another address gets its own.
            fresh = new_key or row is None or row['url'] != url
            key = tokens.new_token() if fresh else row['key']
            db.execute('INSERT OR REPLACE INTO coach VALUES(1, ?, ?, ?)', (url, name, key))
        return key if fresh else None

    def disconnect(self):
        with self.home.connect(write=True) as db:
            db.execute('DELETE FROM coach')

    def signs_in(self, token, people):
        """The coach at this server's door: everybody it may coach, today's new person included."""
        row = self._row()
        if row is None or not hmac.compare_digest(row['key'].encode(), token.encode()):
            return None
        return {'name': row['name'], 'profile': None, 'login': 'coach', 'via': 'token', 'kind': 'coach',
                'read': list(people), 'write': list(people)}

    # ---- asking the coach
    def ask(self, method, path, query='', body=None, seconds=ANSWER_S):
        row = self._row()
        if row is None:
            raise ApiError(404, 'This home has no AI coach')
        url = urllib.parse.urlsplit(row['url'])
        kind = http.client.HTTPSConnection if url.scheme == 'https' else http.client.HTTPConnection
        link = kind(url.hostname, url.port, timeout=seconds,
                    **({'context': ssl.create_default_context()} if url.scheme == 'https' else {}))
        headers = {'Authorization': 'Bearer ' + row['key'], 'Accept': 'application/json'}
        if body is not None:
            headers['Content-Type'] = 'application/json'
        try:
            link.request(method, url.path + path + ('?' + query if query else ''), body, headers)
            reply = link.getresponse()
            data = reply.read(MAX_ANSWER + 1)
        except (OSError, http.client.HTTPException):
            raise ApiError(503, '%s is not answering right now' % row['name'], {'Retry-After': '30'},
                           {'retryAfter': 30}) from None
        finally:
            link.close()
        if len(data) > MAX_ANSWER:
            raise ApiError(502, '%s sent an answer that is too long' % row['name'])
        if reply.status in (401, 403):
            # Not the phone's fault, and a phone would take it for its own sign-in.
            raise ApiError(502, '%s does not accept this home’s key' % row['name'])
        return Answer(reply.status, reply.getheader('Content-Type'), data,
                      {h: reply.getheader(h) for h in PASSED_ON if reply.getheader(h)})

    def route(self, companion, user, method, path, query, raw):
        """`user` is None for a browser that comes back from the ring maker: the coach knows it by its one-time state."""
        path = path[len(PREFIX):]
        if user is None:
            return self.ask('GET', SIGNED_IN, query, seconds=30)
        if path == '/v1/status' and method == 'GET':
            return self.status(companion.readable(user))
        personal = PERSONAL.fullmatch(path)
        if not personal or '..' in urllib.parse.unquote(path):
            raise ApiError(404, 'Unknown path')
        # Talks, notes and sleep belong to one person: only for whoever may act as them, also to look.
        companion.profile(user, personal.group(1), True)
        if raw is not None and len(raw) > MAX_BODY:
            raise ApiError(400, 'The request is too large')
        answer = self.ask(method, path, query, raw or None)
        if method != 'GET':
            companion.audit(action='coach', by=user.get('name'), via=user.get('via'), profile=personal.group(1),
                            status=answer.status)
        return answer

    def status(self, keys):
        """The coach's own status, naming only the people this phone may see."""
        answer = self.ask('GET', '/v1/status', seconds=LOOK_S)
        try:
            state = json.loads(answer.data)
            state['profiles'] = [p for p in state.get('profiles') or [] if p.get('key') in keys]
        except (ValueError, TypeError, AttributeError):
            raise ApiError(502, 'The address of the coach does not answer like a coach') from None
        state['name'] = self._row()['name']
        return Answer(answer.status, answer.kind, json.dumps(state).encode(), answer.headers)

    def look(self):
        """For the page: one sentence on whether the coach works."""
        try:
            state = json.loads(self.status(set(self.home.people())).data)
        except ApiError as error:
            return {'ok': False, 'text': error.message + '.'}
        if not state.get('ok'):
            return {'ok': False, 'text': 'The coach answers, but is not ready.'}
        if (state.get('model') or {}).get('reachable') is False:
            return {'ok': False, 'text': 'The coach answers, but cannot reach its model.'}
        return {'ok': True, 'text': 'The coach is ready.'}
