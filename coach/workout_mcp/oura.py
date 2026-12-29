"""Oura (cloud API v2) for the Daily Lift runner and the coach service (standard library only).

Each person connects their own Oura account once, in a browser (OAuth2 authorization code with PKCE); after that the
day's readiness, sleep and recovery numbers can be read for their profile.

- The OAuth application is set up once by whoever runs these tools, at https://cloud.ouraring.com/oauth/applications,
  with this service's callback URL as its redirect URI. Its settings are an owner-only JSON file (OuraApp.load):
  {"client_id": "...", "client_secret_file": "~/...", "redirect_uri": "https://.../v1/oura/callback",
   "token_dir": "~/.config/workout-mcp/oura"}  (client_secret may be inline instead; the file must then be 0600).
- A person may use an Oura application of their own (for example one they connected before, for another tool): name
  it under "profiles": {"<profile>": {"client_id": "...", "client_secret_file": "~/...", "redirect_uri": "..."}}
  (redirect_uri optional, the shared one otherwise). That profile then signs in and refreshes with it. Tokens from such
  an earlier connection can be kept: put them in token_dir/<profile>.json as {"access_token", "refresh_token",
  "expires_at"} and the first read refreshes them (after which the earlier tool's refresh token no longer works).
- Tokens are kept per profile in owner-only files, token_dir/<profile>.json. Oura's refresh tokens are single-use,
  so a refresh runs under a file lock and saves the new pair before anything else uses it.
- Only the "daily" scope is asked for by default (daily summaries of sleep, activity and readiness, and the sleep
  periods with HRV); a route the grant does not cover reads as missing numbers, not as an error.
- Nothing here prints, logs or returns tokens, secrets or codes.
"""
import base64
import contextlib
import datetime as dt
import hashlib
import json
import os
import secrets
import socket
import ssl
import threading
import time
import urllib.error
import urllib.parse
import urllib.request

from . import __version__
from .config import PROFILE_KEY, owner_only

try:
    import fcntl
except ImportError:          # Windows: in-process locking only
    fcntl = None

AUTHORIZE_URL = 'https://cloud.ouraring.com/oauth/authorize'
TOKEN_URL = 'https://api.ouraring.com/oauth/token'
API_BASE = 'https://api.ouraring.com/v2/usercollection/'
APPS_PAGE = 'https://cloud.ouraring.com/oauth/applications'
DEFAULT_SCOPES = ('daily',)
USER_AGENT = 'workout-mcp/%s' % __version__
TIMEOUT_S = 20
REFRESH_EARLY_S = 120            # refresh this long before the access token runs out
PENDING_TTL_S = 15 * 60          # a started sign-in must finish within this time
MAX_REPLY_BYTES = 4 * 1024 * 1024
RESILIENCE_LEVELS = ('limited', 'adequate', 'solid', 'strong', 'exceptional')

_locks = {}
_locks_guard = threading.Lock()


class OuraError(Exception):
    """kind: not_configured, not_connected, reconnect (the grant is gone or was refused), unreachable, rate_limited,
    bad_reply, bad_request."""

    def __init__(self, kind, message, status=None):
        super().__init__(message)
        self.kind = kind
        self.message = message
        self.status = status


def _expand(path):
    return os.path.abspath(os.path.expanduser(path)) if isinstance(path, str) and path.strip() else None


def _read_private(path, what):
    try:
        st = os.stat(path)
    except OSError:
        raise OuraError('not_configured', '%s %s does not exist' % (what, path))
    if not owner_only(st):
        raise OuraError('not_configured', '%s %s must be readable by its owner only (chmod 600)' % (what, path))
    with open(path, encoding='utf-8') as handle:
        return handle.read()


class OuraApp:
    """The OAuth application's settings. Raise OuraError('not_configured') when they are missing or unsafe."""

    def __init__(self, client_id, client_secret, redirect_uri, token_dir, scopes=DEFAULT_SCOPES, profiles=None):
        self.client_id = client_id
        self.client_secret = client_secret
        self.redirect_uri = redirect_uri
        self.token_dir = token_dir
        self.scopes = tuple(scopes)
        self.profiles = dict(profiles or {})     # profile -> (client_id, client_secret, redirect_uri or None)

    def __repr__(self):                       # never shows the secret
        return 'OuraApp(client_id=%r, redirect_uri=%r, own_apps=%r)' % (
            self.client_id, self.redirect_uri, sorted(self.profiles))

    def for_profile(self, profile):
        """The application this profile signs in and refreshes with: its own when "profiles" names one, else this."""
        own = self.profiles.get(profile)
        if not own:
            return self
        return OuraApp(own[0], own[1], own[2] or self.redirect_uri, self.token_dir, self.scopes)

    @classmethod
    def load(cls, path):
        path = _expand(path)
        if not path:
            raise OuraError('not_configured', 'no Oura application file is configured')
        try:
            data = json.loads(_read_private(path, 'the Oura application file'))
        except ValueError:
            raise OuraError('not_configured', 'the Oura application file is not valid JSON')
        if not isinstance(data, dict):
            raise OuraError('not_configured', 'the Oura application file must hold a JSON object')
        client_id = data.get('client_id')
        secret = data.get('client_secret')
        if secret is None and data.get('client_secret_file'):
            secret = _read_private(_expand(data['client_secret_file']), 'the Oura client secret file').strip()
        redirect = data.get('redirect_uri')
        token_dir = _expand(data.get('token_dir') or os.path.join(os.path.dirname(path), 'oura'))
        scopes = data.get('scopes') or list(DEFAULT_SCOPES)
        problems = []
        if not isinstance(client_id, str) or not client_id.strip():
            problems.append('client_id')
        if not isinstance(secret, str) or not secret.strip():
            problems.append('client_secret (or client_secret_file)')
        if not isinstance(redirect, str) or not redirect.startswith('https://'):
            problems.append('redirect_uri (an https:// URL)')
        if not (isinstance(scopes, list) and scopes and all(isinstance(s, str) and s.isalnum() for s in scopes)):
            problems.append('scopes (a list of scope names)')
        own_apps = cls._own_apps(data.get('profiles'), problems)
        if problems:
            raise OuraError('not_configured', 'the Oura application file needs %s' % ', '.join(problems))
        return cls(client_id.strip(), secret.strip(), redirect.strip(), token_dir, scopes, own_apps)

    @staticmethod
    def _own_apps(raw, problems):
        """"profiles": {profile: {client_id, client_secret | client_secret_file, redirect_uri?}} -> {profile: (...)}."""
        if raw is None:
            return {}
        if not isinstance(raw, dict):
            problems.append('profiles (an object: profile key -> its own application)')
            return {}
        out = {}
        for key, entry in raw.items():
            where = 'profiles.%s' % key
            if not isinstance(key, str) or not PROFILE_KEY.match(key) or not isinstance(entry, dict):
                problems.append('%s (a profile key and an object)' % where)
                continue
            own_id, own_secret, own_redirect = entry.get('client_id'), entry.get('client_secret'), entry.get(
                'redirect_uri')
            if own_secret is None and entry.get('client_secret_file'):
                own_secret = _read_private(_expand(entry['client_secret_file']),
                                           'the Oura client secret file of %s' % where).strip()
            bad = []
            if not isinstance(own_id, str) or not own_id.strip():
                bad.append('%s.client_id' % where)
            if not isinstance(own_secret, str) or not own_secret.strip():
                bad.append('%s.client_secret (or client_secret_file)' % where)
            if own_redirect is not None and not (isinstance(own_redirect, str) and own_redirect.startswith('https://')):
                bad.append('%s.redirect_uri (an https:// URL)' % where)
            if bad:
                problems.extend(bad)
                continue
            out[key] = (own_id.strip(), own_secret.strip(), own_redirect.strip() if own_redirect else None)
        return out


# ------------------------------------------------------------------------------------------------ sign-in
def _b64(raw):
    return base64.urlsafe_b64encode(raw).rstrip(b'=').decode('ascii')


def start_sign_in(app, profile, now=None):
    """(authorize URL, pending) for one person's sign-in. Keep `pending` (it holds the PKCE verifier) until the
    callback; match the callback's state against pending['state']."""
    _check_profile(profile)
    app = app.for_profile(profile)
    verifier = _b64(secrets.token_bytes(48))
    pending = {'state': _b64(secrets.token_bytes(24)), 'verifier': verifier, 'profile': profile,
               'created': now if now is not None else time.time()}
    query = {'response_type': 'code', 'client_id': app.client_id, 'redirect_uri': app.redirect_uri,
             'scope': ' '.join(app.scopes), 'state': pending['state'],
             'code_challenge': _b64(hashlib.sha256(verifier.encode('ascii')).digest()),
             'code_challenge_method': 'S256'}
    return AUTHORIZE_URL + '?' + urllib.parse.urlencode(query, quote_via=urllib.parse.quote), pending


def pending_expired(pending, now=None):
    return (now if now is not None else time.time()) - float(pending.get('created') or 0) > PENDING_TTL_S


def finish_sign_in(app, pending, code, transport=None, now=None):
    """Exchange the callback's code and save the person's tokens. Returns the profile key."""
    if pending_expired(pending, now):
        raise OuraError('bad_request', 'this sign-in took too long; start it again')
    if not isinstance(code, str) or not code.strip() or len(code) > 2048:
        raise OuraError('bad_request', 'Oura sent back no sign-in code')
    _check_profile(pending.get('profile'))
    app = app.for_profile(pending['profile'])
    reply = _token_request(app, {'grant_type': 'authorization_code', 'code': code.strip(),
                                 'redirect_uri': app.redirect_uri, 'code_verifier': pending['verifier']}, transport)
    store = TokenStore(app.token_dir)
    with store.locked(pending['profile']):
        store.save(pending['profile'], _tokens_from(reply, now))
    return pending['profile']


def _tokens_from(reply, now=None):
    access, refresh = reply.get('access_token'), reply.get('refresh_token')
    if not isinstance(access, str) or not access or not isinstance(refresh, str) or not refresh:
        raise OuraError('bad_reply', 'Oura answered without a usable token')
    try:
        expires_in = max(60, int(reply.get('expires_in') or 86400))
    except (TypeError, ValueError):
        expires_in = 86400
    now = now if now is not None else time.time()
    return {'access_token': access, 'refresh_token': refresh, 'expires_at': int(now + expires_in),
            'connected_at': int(now), 'refreshed_at': int(now)}


def _token_request(app, fields, transport=None):
    body = dict(fields)
    body.update({'client_id': app.client_id, 'client_secret': app.client_secret})
    status, data = (transport or http_call)('POST', TOKEN_URL, form=body)
    if status == 200 and isinstance(data, dict):
        return data
    if status in (400, 401, 403):
        error = data.get('error') if isinstance(data, dict) else None
        raise OuraError('reconnect', 'Oura refused the sign-in%s; connect Oura again' % (
            ' (%s)' % error if isinstance(error, str) and error.isidentifier() else ''), status)
    if status == 429:
        raise OuraError('rate_limited', 'Oura is limiting requests right now; try again later', status)
    raise OuraError('unreachable' if status is None or status >= 500 else 'bad_reply',
                    'Oura could not be reached for a sign-in (%s)' % (status or 'no answer'), status)


# ------------------------------------------------------------------------------------------------ tokens
def _check_profile(profile):
    if not isinstance(profile, str) or not PROFILE_KEY.match(profile):
        raise OuraError('bad_request', 'unknown profile')


class TokenStore:
    """token_dir/<profile>.json, owner-only, written atomically; locked() serializes refreshes across processes."""

    def __init__(self, token_dir):
        if not token_dir:
            raise OuraError('not_configured', 'no Oura token folder is configured')
        self.dir = token_dir

    def path(self, profile):
        _check_profile(profile)
        return os.path.join(self.dir, profile + '.json')

    def load(self, profile):
        path = self.path(profile)
        try:
            st = os.stat(path)
        except OSError:
            return None
        if not owner_only(st):
            raise OuraError('reconnect', 'the saved Oura connection is readable by others; it was not used')
        try:
            with open(path, encoding='utf-8') as handle:
                data = json.load(handle)
        except (OSError, ValueError):
            raise OuraError('reconnect', 'the saved Oura connection could not be read; connect Oura again')
        return data if isinstance(data, dict) and data.get('refresh_token') else None

    def save(self, profile, tokens):
        os.makedirs(self.dir, mode=0o700, exist_ok=True)
        path = self.path(profile)
        tmp = '%s.%d.tmp' % (path, os.getpid())
        fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        try:
            os.write(fd, json.dumps(tokens).encode('utf-8'))
            os.fsync(fd)
        finally:
            os.close(fd)
        os.replace(tmp, path)

    def forget(self, profile):
        with contextlib.suppress(FileNotFoundError):
            os.remove(self.path(profile))

    @contextlib.contextmanager
    def locked(self, profile):
        path = self.path(profile)
        with _locks_guard:
            lock = _locks.setdefault(path, threading.Lock())
        with lock:
            if fcntl is None:
                yield
                return
            os.makedirs(self.dir, mode=0o700, exist_ok=True)
            fd = os.open(path + '.lock', os.O_WRONLY | os.O_CREAT, 0o600)
            try:
                fcntl.flock(fd, fcntl.LOCK_EX)
                yield
            finally:
                with contextlib.suppress(OSError):
                    fcntl.flock(fd, fcntl.LOCK_UN)
                os.close(fd)


class Connection:
    """One person's Oura account. get() refreshes the access token when needed (and once after a 401)."""

    def __init__(self, app, profile, transport=None, clock=time.time):
        _check_profile(profile)
        self.app, self.profile = app.for_profile(profile), profile
        self.store = TokenStore(app.token_dir)
        self.transport = transport or http_call
        self.clock = clock

    def connected(self):
        try:
            return self.store.load(self.profile) is not None
        except OuraError:
            return False

    def _access(self, force=False):
        with self.store.locked(self.profile):
            tokens = self.store.load(self.profile)       # read again under the lock: another process may have refreshed
            if tokens is None:
                raise OuraError('not_connected', 'Oura is not connected for this profile')
            if not force and int(tokens.get('expires_at') or 0) - REFRESH_EARLY_S > self.clock():
                return tokens['access_token']
            reply = _token_request(self.app, {'grant_type': 'refresh_token',
                                              'refresh_token': tokens['refresh_token']}, self.transport)
            fresh = _tokens_from(reply, self.clock())
            fresh['connected_at'] = tokens.get('connected_at') or fresh['connected_at']
            self.store.save(self.profile, fresh)
            return fresh['access_token']

    def get(self, route, params):
        url = API_BASE + route + '?' + urllib.parse.urlencode(params)
        for attempt in (0, 1):
            status, data = self.transport('GET', url, bearer=self._access(force=attempt == 1))
            if status == 401 and _scope_refusal(data):
                return None                               # the route needs a scope this connection was not given
            if status == 401 and attempt == 0:
                continue
            if status == 200 and isinstance(data, dict):
                return data
            if status in (401,):
                raise OuraError('reconnect', 'Oura no longer accepts this connection; connect Oura again', status)
            if status in (403, 404):
                return None                               # not in the grant, no membership, or no such data
            if status == 429:
                raise OuraError('rate_limited', 'Oura is limiting requests right now', status)
            raise OuraError('unreachable' if status is None or status >= 500 else 'bad_reply',
                            'Oura could not be read (%s)' % (status or 'no answer'), status)
        raise OuraError('reconnect', 'Oura no longer accepts this connection; connect Oura again', 401)


def _scope_refusal(data):
    """Oura answers 401 "Token is not authorized access <name> scope." for a route outside the grant (for example
    daily_resilience without the stress scope). That is missing data, not a dead connection: no refresh, no reconnect."""
    detail = data.get('detail') or data.get('message') if isinstance(data, dict) else None
    return isinstance(detail, str) and 'scope' in detail.lower()


# ------------------------------------------------------------------------------------------------ numbers
def _docs_for(data, day):
    docs = data.get('data') if isinstance(data, dict) else None
    return [d for d in docs or [] if isinstance(d, dict) and d.get('day') == day]


def _number(value, low=None, high=None):
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    if (low is not None and value < low) or (high is not None and value > high):
        return None
    return value


def day_numbers(conn, day):
    """The person's numbers for the date (YYYY-MM-DD): {day, readiness, sleep, hrv, restingHr, sleepMinutes,
    resilience, temperature, contributors{...}}. `day` is None while Oura has no readiness and no sleep score for the
    date yet (the ring syncs after waking). Raises OuraError for connection problems."""
    target = dt.date.fromisoformat(day)
    window = {'start_date': (target - dt.timedelta(days=1)).isoformat(),
              'end_date': (target + dt.timedelta(days=1)).isoformat()}
    out = {'day': None, 'readiness': None, 'sleep': None, 'hrv': None, 'restingHr': None, 'sleepMinutes': None,
           'resilience': None, 'temperature': None, 'contributors': {}}
    readiness = _docs_for(conn.get('daily_readiness', window), day)
    if readiness:
        doc = readiness[-1]
        out['readiness'] = _number(doc.get('score'), 0, 100)
        out['temperature'] = _number(doc.get('temperature_deviation'), -10, 10)
        contributors = doc.get('contributors') if isinstance(doc.get('contributors'), dict) else {}
        out['contributors'] = {k: v for k, v in contributors.items()
                               if isinstance(k, str) and _number(v, 0, 100) is not None}
    sleep = _docs_for(conn.get('daily_sleep', window), day)
    if sleep:
        out['sleep'] = _number(sleep[-1].get('score'), 0, 100)
    periods = [p for p in _docs_for(conn.get('sleep', window), day) if p.get('type') in ('long_sleep', 'sleep')]
    if periods:
        main = max(periods, key=lambda p: _number(p.get('total_sleep_duration'), 0) or 0)
        hrv = _number(main.get('average_hrv'), 1, 400)
        rhr = _number(main.get('lowest_heart_rate'), 20, 200)
        total = _number(main.get('total_sleep_duration'), 0, 24 * 3600)
        out['hrv'] = int(round(hrv)) if hrv is not None else None
        out['restingHr'] = int(round(rhr)) if rhr is not None else None
        out['sleepMinutes'] = int(round(total / 60.0)) if total is not None else None
    resilience = _docs_for(conn.get('daily_resilience', window), day)
    if resilience and resilience[-1].get('level') in RESILIENCE_LEVELS:
        out['resilience'] = resilience[-1]['level']
    if out['readiness'] is not None or out['sleep'] is not None:
        out['day'] = day
    return out


# ------------------------------------------------------------------------------------------------ tiers
DEFAULT_RULE = {'readiness_min': 70, 'sleep_min': 60, 'low_resilience': ['limited']}


def choose_tier(numbers, rule=None):
    """('higher' | 'lower' | None, reason) from the day's numbers. None: no numbers for the day (the caller keeps its
    default). Lower when readiness is under readiness_min, sleep under sleep_min, or resilience is a low level."""
    rule = dict(DEFAULT_RULE, **(rule or {}))
    if not numbers or numbers.get('day') is None:
        return None, 'No Oura numbers for today yet'
    readiness, sleep, level = numbers.get('readiness'), numbers.get('sleep'), numbers.get('resilience')
    why = []
    if readiness is not None and readiness < rule['readiness_min']:
        why.append('readiness %d is under %d' % (readiness, rule['readiness_min']))
    if sleep is not None and sleep < rule['sleep_min']:
        why.append('sleep %d is under %d' % (sleep, rule['sleep_min']))
    if level in (rule.get('low_resilience') or []):
        why.append('resilience is %s' % level)
    if why:
        return 'lower', _sentence(' and '.join(why)) + ', so the lighter version'
    seen = []
    if readiness is not None:
        seen.append('readiness %d' % readiness)
    if sleep is not None:
        seen.append('sleep %d' % sleep)
    return 'higher', _sentence(' and '.join(seen) or 'Oura looks fine') + ', so the full plan'


def _sentence(text):
    return text[:1].upper() + text[1:]


# ------------------------------------------------------------------------------------------------ HTTP
class _NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


_OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}), _NoRedirect(),
                                      urllib.request.HTTPSHandler(context=ssl.create_default_context()))


def http_call(method, url, form=None, bearer=None, timeout=TIMEOUT_S):
    """(status or None, parsed JSON or None). Only https://*.ouraring.com is ever called; proxies and redirects are
    ignored so tokens cannot leave for another host."""
    parts = urllib.parse.urlsplit(url)
    if parts.scheme != 'https' or not (parts.hostname or '').endswith('.ouraring.com'):
        raise OuraError('bad_request', 'refusing to call a host other than Oura')
    headers = {'User-Agent': USER_AGENT, 'Accept': 'application/json'}
    data = None
    if form is not None:
        data = urllib.parse.urlencode(form).encode('utf-8')
        headers['Content-Type'] = 'application/x-www-form-urlencoded'
    if bearer:
        headers['Authorization'] = 'Bearer ' + bearer
    request = urllib.request.Request(url, data=data, method=method, headers=headers)
    try:
        with _OPENER.open(request, timeout=timeout) as reply:
            return reply.status, _json(reply.read(MAX_REPLY_BYTES + 1))
    except urllib.error.HTTPError as error:
        try:
            body = _json(error.read(64 * 1024))
        except Exception:
            body = None
        return error.code, body
    except (urllib.error.URLError, socket.timeout, ConnectionError, ssl.SSLError, OSError):
        return None, None


def _json(raw):
    if len(raw) > MAX_REPLY_BYTES:
        return None
    try:
        return json.loads(raw.decode('utf-8'))
    except (UnicodeDecodeError, ValueError):
        return None
