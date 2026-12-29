"""My Gym over HTTP, for phones and the page (/gym/): who may see and change what is decided here, everything else in my_gym."""
import hashlib
import ipaddress
import json
from pathlib import Path
import re
import urllib.parse

from my_gym import calls, old_bikes
from my_gym.asking import Lifts
from my_gym.gym import etag
from my_gym.tables import note

from . import owner
from .coach import Answer
from .companion_api import ID, ApiError, host_name
from .installation import NO_PHONES

PAGE = Path(__file__).with_name('page')
KINDS = {'.html': 'text/html; charset=utf-8', '.css': 'text/css; charset=utf-8', '.js': 'text/javascript; charset=utf-8',
         '.png': 'image/png', '.svg': 'image/svg+xml', '.ttf': 'font/ttf', '.woff2': 'font/woff2', '.txt': 'text/plain; charset=utf-8'}
POLICY = ("default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self' blob: data:; font-src 'self'; "
          "connect-src 'self'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'")
# What the page may ask of the server it came from. Its files are in, because browsers send an Origin with fonts and modules.
PAGE_CALLS = re.compile(r'GET /gym/.*|(?:GET|POST) /v1/(?:gym|home)|GET /v1/(?:week|me)|(?:GET|PUT) /v1/profiles/%s/photo|PUT /v1/profiles/%s/look'
                        % (ID, ID))
ACTIONS = {'add': ('kind', 'name', 'room'), 'edit': ('machine', 'name', 'room'), 'code': ('machine',),
           'cancel': ('pairingId',), 'remove': ('machine',), 'look': ('person', 'color')}
PERSONAL = re.compile(r'/v1/profiles/(%s)/(photo|look|move)' % ID)
CHART = re.compile(r'/v1/rides/(%s)/trace' % ID)


class MyGymApi:
    def __init__(self, companion):
        self.companion, self.home, self.gym = companion, companion.household, companion.household.gym
        backend = companion.backend
        self.gym.lifts = Lifts(lambda profile: backend.call(
            'GET', '/local/gym/%s/lifts' % companion.native_id(profile), profile)[0],
            lambda: backend.call('GET', '/local/gym/friends')[0]['friends'])
        if self.gym.paint is None:                  # the people belong to the trainer's service, in a process of its own
            self.gym.paint = lambda uid, color: backend.call(
                'POST', '/local/profiles/color', body={'nativeUserId': uid, 'color': color})

    # ---- machines sign in with a key of their own
    def machines(self, handler, method, path, query, body):
        if calls.answers(path):
            if len(handler.headers.get_all('Authorization') or []) > 1:
                raise ApiError(400, 'Send only one authorization header')
            status, value = calls.answer(self.gym, method, path, query, handler.headers, handler.raw)
            return _ready(handler, status, value) if method == 'GET' else (status, value)
        if old_bikes.answers(path):
            return old_bikes.answer(self.gym, method, path, handler.headers, body)
        return None

    # ---- people. sees: whose workouts this login may see
    def people(self, handler, user, sees, method, path, query, body):
        """(status, answer) for My Gym's routes, None for any other path."""
        if path == '/v1/rides' and method == 'GET':
            return 200, self.gym.feed(sees, _number(query, 'limit', 100, 1, 100), _number(query, 'offset', 0, 0, 2 ** 31 - 1))
        chart = CHART.fullmatch(path)
        if chart and method == 'GET':
            return 200, self.gym.chart(chart[1], sees)
        if method == 'GET' and (path == '/gym' or path.startswith('/gym/')):
            return page(path, handler.headers.get('If-None-Match'))
        if method == 'GET' and path == '/v1/week':
            return 200, self.gym.weeks(sees)
        if path == '/v1/gym' and method in ('GET', 'POST'):
            return self.state(user, sees, method, body)
        if path == '/v1/home' and method in ('GET', 'POST'):
            if not user.get('owner'):
                raise ApiError(403, 'You may not change this home', extra={'right': 'owner'})
            found = owner.answer(self.home, method, body)
            if method == 'POST':
                self.companion.audit(action='home', change=body['action'], by=user['name'], via=user['via'])
            return found
        own = PERSONAL.fullmatch(path)
        if own and (method == 'PUT' or (method, own[2]) == ('GET', 'photo')):
            return self.personal(handler, user, sees, method, own[1], own[2], query, body)
        return None

    def looks(self, user, sees):
        """Whose picture and color this login may change. The coach plans workouts and changes nobody's face."""
        return [] if user['kind'] == 'coach' else [key for key in sees if key in user['write']]

    def may_change(self, user):
        """A machine shows everybody of the home, so whoever adds one needs a right to all of them."""
        return user['kind'] != 'coach' and (user.get('owner') or set(user['write']) >= set(self.home.people()))

    def state(self, user, sees, method, body):
        may_look, may_change = self.looks(user, sees), self.may_change(user)
        if method == 'GET':
            return 200, self.gym.state(sees, may_look, may_change)
        action = body.get('action') if isinstance(body, dict) else None
        if not isinstance(action, str) or action not in ACTIONS:
            raise ApiError(400, 'Unknown action')
        if action in ('add', 'code') and self.home.network['mode'] == 'none':
            raise ApiError(409, NO_PHONES)
        change = {name: body[name] for name in ACTIONS[action] if name in body}
        if action == 'look':
            self.may_look(user, sees, change.get('person'))
        elif not may_change:
            raise ApiError(403, 'You can look at the gym, but not change it', extra={'right': 'write'})
        answer = self.gym.change(dict(change, action=action), sees, may_look, may_change)
        self.companion.audit(action='gym', change=action, by=user['name'], via=user['via'])
        return (201 if action == 'add' else 200), answer

    def may_look(self, user, sees, key):
        """The refusal names the missing right, so that an app can tell it from the end of its access."""
        self.companion.profile(user, key if isinstance(key, str) else None)
        if key not in self.looks(user, sees):
            raise ApiError(403, 'You cannot change the picture or color of this person', extra={'right': 'look'})

    def personal(self, handler, user, sees, method, key, what, query, body):
        self.companion.profile(user, key)
        if method == 'GET':
            tag, _, jpeg = self.gym.photo(key)
            fresh = tag.startswith(query.get('v', [''])[0])       # a newer picture must not be kept under an old address
            return Answer(200, 'image/jpeg', jpeg, {'ETag': '"%s"' % tag, 'Cache-Control': 'private, max-age=86400' if fresh else 'no-store'})
        body = body if isinstance(body, dict) else {}
        if what == 'move':
            if key not in self.looks(user, sees):
                raise ApiError(403, 'You cannot count for this person', extra={'right': 'write'})
            return 200, self.gym.move(key, body)
        self.may_look(user, sees, key)
        if what == 'look':
            self.gym.recolor(key, body.get('color'))
        else:
            by = 'page' if handler.headers.get('Origin') else 'icloud' if body.get('by') == 'icloud' else 'phone'
            try:
                self.gym.change_photo(key, {name: body[name] for name in ('jpeg', 'updatedAt') if name in body}, by)
            except ApiError as error:
                if error.extra.get('person'):               # there is a newer picture, and this is it
                    error.extra = {'person': next(row for row in self.profiles(user) if row['key'] == key)}
                raise
        self.companion.audit(action=what, by=user['name'], via=user['via'], profile=key)
        return 200, next(row for row in self.profiles(user) if row['key'] == key)

    def profiles(self, user):
        """The people of /v1/me. `color` is what somebody chose; `displayColor` stands in while nobody has."""
        places, out = self.home.assigned(), []
        with self.home.connect() as db:
            rows, older = self.gym.people(db), note(db, 'older ids') or {}
        looks = self.looks(user, user['read'])
        for row in rows:
            if row['key'] in user['read']:
                chosen = {'color': None, 'displayColor': row['color']} if row['automaticColor'] else {'color': row['color']}
                out.append({'key': row['key'], 'name': row['name'], 'nativeUserId': row['native'], **chosen,
                            'canWrite': row['key'] in user['write'], 'initials': row['initials'], 'photo': row['photo'],
                            'canEditLook': row['key'] in looks,
                            **({'icloud': older[row['key']]} if row['key'] in older else {}),
                            **{field: places[row['key']][field] for field in ('bikeSlot', 'tonalSlot') if field in places.get(row['key'], {})}})
        return out

    def own_page(self, handler, host, origin):
        """Whether the page this server gave out is asking for something it is made for."""
        name = host_name(host)
        try:
            here = name == 'localhost' or ipaddress.ip_address(name).is_loopback
        except ValueError:
            here = False
        call = '%s %s' % (handler.command, urllib.parse.urlsplit(handler.path).path)
        return bool(PAGE_CALLS.fullmatch(call)) and origin.lower() == '%s://%s' % ('http' if here else 'https', host.strip().lower())


def _number(query, name, default, low, high):
    given = query.get(name, [str(default)])
    if len(given) != 1 or not re.fullmatch('[0-9]{1,10}', given[0]) or not low <= int(given[0]) <= high:
        raise ApiError(400, 'Invalid ' + name)
    return int(given[0])


def _ready(handler, status, value):
    data = json.dumps(value, ensure_ascii=False, separators=(',', ':')).encode()
    tag = '"%s"' % etag(data)
    headers = {'ETag': tag, 'Cache-Control': 'private, no-cache'}
    if tag in handler.headers.get('If-None-Match', ''):
        return Answer(304, None, b'', headers)
    return Answer(status, 'application/json; charset=utf-8', data, headers)


def page(path, has):
    """A file of the page. A request can only name one of those that are there."""
    if path == '/gym':
        return Answer(301, None, b'', {'Location': 'gym/', 'Cache-Control': 'no-store'})
    files = {file.relative_to(PAGE).as_posix(): file for file in PAGE.rglob('*') if file.suffix in KINDS and file.is_file()}
    found = files.get(path[len('/gym/'):] or 'index.html')
    if found is None:
        raise ApiError(404, 'There is nothing here')
    data = found.read_bytes()
    tag = '"%s"' % hashlib.sha256(data).hexdigest()[:32]
    headers = {'Cache-Control': 'private, no-cache', 'ETag': tag, 'Content-Security-Policy': POLICY, 'Referrer-Policy': 'same-origin'}
    if tag in (has or ''):
        return Answer(304, None, b'', headers)
    return Answer(200, KINDS[found.suffix], data, headers)
