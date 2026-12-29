"""The home gym's AI coach in the phone app. A small HTTP service (docs/COACH_API.md) on the computer that runs
the local model and the Daily Lift runner:

- reads the trainer through the same MCP tools and token as the Daily Lift runner (in process, every tool rule
  applies), and the runner's tier files (daily_policy.lower_tier: the full and the lighter version of each day);
- reads Oura scores for people who connected their own Oura account (oura.py), and in the morning re-checks a day
  that was planned before the scores were in: when they point to the other version, it switches (auto_switch);
- writes the morning brief, a report on each finished workout and chat answers with the local model, all short
  (voice: a headline, a sentence and a cue or two; the app draws the figures); each person has their own
  conversation, and what they say that should shape coming workouts becomes a note for the planner (planner_notes:
  one file per profile, read by the Daily Lift runner for that profile only);
- sends each person a morning notice once the day's version is settled (notify_command: a program that delivers it
  to their phone), and one more if the version changes later that morning;
- switches today's version when the person taps it (tools.replace_daily_lift: one write, never during a workout).

Listens on loopback only; phones reach it through `tailscale serve`, which adds the tailnet identity
(Tailscale-User-Login). Settings: ~/.config/workout-mcp/coach.json (no secrets in it; the runner's daily.json holds
the model and MCP settings, the Oura application file holds the Oura secret).

    python3 -m workout_mcp.service --config ~/.config/workout-mcp/coach.json [--check]
"""
import argparse
import datetime as dt
import hmac
import html
import ipaddress
import json
import os
import re
import secrets
import socket
import subprocess
import sys
import threading
import time
import traceback
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

from . import workout_cards as cards
from . import __version__, away, dates, oura, gym_day
from . import voice as brain
from . import coach
from . import planner_notes as notes_store
from . import tiers as tier_store
from . import tools as tool_impl
from .companion import CompanionError
from .config import load_config
from .daily_config import load_settings, read_key_file
from .daily_state import ensure_dir, ref_of, write_private
from .log import Logger
from .model_client import ModelError, client_for
from .protocol import McpCore

PROGRAM = 'workout-mcp-coach'
API_VERSION = '1.0.0'
ENV_CONFIG = 'WORKOUT_MCP_COACH_CONFIG'
DEFAULT_CONFIG = '~/.config/workout-mcp/coach.json'
MODE_WORDS = (('warmUp', 'Warm-up'), ('burnout', 'Burnout'), ('dropSet', 'Drop set'), ('eccentric', 'Eccentric'),
              ('chains', 'Chains'), ('spotter', 'Spotter'))
SWITCH_LABELS = {'lower': 'Switch to the lighter version', 'higher': 'Switch to the full plan'}
PROFILE_RE = re.compile(r'^[a-z0-9][a-z0-9_-]{0,63}$')
MAX_BODY = 16 * 1024
NAME = 'Coach'
CHAT_TEXT_MAX = 1000
OURA_TTL_S = 600
MODEL_TTL_S = 300
LISTS_TTL_S = 20
NAMES_TTL_S = 300
JOB_RETRY_S = 300
RETRY_AFTER_S = 30
REPORTS_KEPT = 30
COMPARE_TRIES = 3            # earlier workouts of the same target area read to find one like the last
NOTICES_KEPT_DAYS = 14
NOTIFY_TIMEOUT_S = 30
LOOPBACK_HOSTS = ('127.0.0.1', '::1', 'localhost')

SPEC = {
    # The Daily Lift runner's settings: model, MCP environment (companion URL and token file), state folder, time
    # zone, the tier rule (policy.tier_readiness_min / tier_sleep_min) and the Oura application file (oura_app).
    'daily_config': ('path', '~/.config/workout-mcp/daily.json'),
    # What the coach is called, in the app and in its own words. Empty: what the home server's settings say.
    'name': ('name', ''),
    'listen': ('text', '127.0.0.1:8748'),
    'path_prefix': ('text', '/coach'),
    # The address phones use, with the prefix (https://<host>/coach); the Oura connect links start with it.
    'public_url': ('text', ''),
    # The home server asks for its phones and proves itself with this key: a file only its owner can read, holding one
    # line. The server has checked the phone and which people it may see before it asks. It is the same key this
    # service signs in with at the server (WORKOUT_MCP_TOKEN_FILE), so one file does for both.
    'server_key_file': ('path', None),
    # Tailnet logins (Tailscale-User-Login) that may use the service without the home server. Anyone else gets 403.
    'allowed_logins': ('list', []),
    # Development on one machine only: requests without a tailnet identity are let in.
    'allow_unauthenticated_loopback': ('bool', False),
    # [{"key": companion profile key, "name": what the coach calls the person}]
    'profiles': ('profiles', []),
    # Switch to the version Oura points to when today's plan was made before the scores were in (never after a
    # person picked a version, never once the workout started).
    'auto_switch': ('bool', True),
    # Local hours [from, to) in which the morning re-check runs, and how often.
    'tier_check_hours': ('pair', [5, 12]),
    'tier_check_minutes': ('int', 15),
    # Reports are written for workouts at most this many days old.
    'report_days': ('int', 3),
    # Chat messages kept per person.
    'chat_keep': ('int', 200),
    # Morning notices: a program that delivers one notice to the person's phone. It gets the notice as JSON on stdin
    # ({"id", "profile", "name", "kind": "morning" | "update", "date", "title", "body"}) and exits 0 once delivered
    # (the same id again must not notify twice). Empty: no notices.
    'notify_command': ('list', []),
    # The morning notice goes out once the day's version is settled (today's Oura scores are in, or the person has no
    # Oura), not before notify_from_hour, and by notify_wait_hour without the scores; none after the end of
    # tier_check_hours or once the workout started. Local hours.
    'notify_from_hour': ('hour', 6),
    'notify_wait_hour': ('hour', 8),
    # Changes to the runner's mcp.env for this service (for example another token file).
    'mcp_env': ('obj', {}),
    'log_level': ('choice', 'info'),
}
LOG_LEVELS = ('error', 'warn', 'info', 'debug')


class ApiError(Exception):
    def __init__(self, status, message, retry_after=None):
        super().__init__(message)
        self.status = status
        self.message = message
        self.retry_after = retry_after


def now_iso(clock=time.time):
    return dt.datetime.fromtimestamp(clock(), dt.timezone.utc).replace(microsecond=0).isoformat().replace(
        '+00:00', 'Z')


def parse_time(text):
    """An ISO 8601 time (with Z or an offset) as an aware datetime, else None."""
    if not isinstance(text, str) or not text:
        return None
    try:
        value = dt.datetime.fromisoformat(text.replace('Z', '+00:00'))
    except ValueError:
        return None
    return value if value.tzinfo else value.replace(tzinfo=dt.timezone.utc)


def message_id():
    return 'm_' + secrets.token_hex(6)


# ------------------------------------------------------------------------------------------------ settings
class ServiceSettings:
    def __init__(self):
        self.path = None
        self.problems = []
        self.server_key = None
        for key, (_, default) in SPEC.items():
            setattr(self, key, json.loads(json.dumps(default)))

    def profile_names(self):
        return {p['key']: p['name'] for p in self.profiles}


def load_service_settings(path=None, environ=None):
    """ServiceSettings from the JSON file; never raises for bad input (`problems` lists what must be fixed)."""
    env = os.environ if environ is None else environ
    out = ServiceSettings()
    out.path = os.path.expanduser(path or env.get(ENV_CONFIG) or DEFAULT_CONFIG)
    try:
        with open(out.path, encoding='utf-8') as handle:
            data = json.load(handle)
    except FileNotFoundError:
        out.problems.append('the settings file %s does not exist' % out.path)
        return out
    except (OSError, ValueError) as error:
        out.problems.append('the settings file %s cannot be read (%s)' % (out.path, type(error).__name__))
        return out
    if not isinstance(data, dict):
        out.problems.append('the settings file must hold one JSON object')
        return out
    for key, value in data.items():
        if key.startswith('_'):
            continue
        if key not in SPEC:
            out.problems.append('unknown setting "%s"' % key)
            continue
        kind = SPEC[key][0]
        good = {'path': lambda v: isinstance(v, str) and v.strip(),
                'text': lambda v: isinstance(v, str),
                'name': lambda v: isinstance(v, str) and len(' '.join(v.split())) <= 24 and v.isprintable(),
                'list': lambda v: isinstance(v, list) and all(isinstance(x, str) and x.strip() for x in v),
                'bool': lambda v: isinstance(v, bool),
                'int': lambda v: isinstance(v, int) and not isinstance(v, bool) and 1 <= v <= 1440,
                'hour': lambda v: isinstance(v, int) and not isinstance(v, bool) and 0 <= v <= 23,
                'pair': lambda v: (isinstance(v, list) and len(v) == 2 and all(isinstance(x, int) for x in v)
                                   and 0 <= v[0] < v[1] <= 24),
                'obj': lambda v: isinstance(v, dict) and all(isinstance(x, str) for x in v.values()),
                'choice': lambda v: v in LOG_LEVELS,
                'profiles': lambda v: isinstance(v, list) and all(
                    isinstance(p, dict) and set(p) <= {'key', 'name'} and isinstance(p.get('key'), str)
                    and PROFILE_RE.match(p['key']) and isinstance(p.get('name'), str)
                    and 0 < len(p['name'].strip()) <= 40 for p in v)}[kind]
        if not good(value):
            out.problems.append('setting "%s" has a value of the wrong kind' % key)
            continue
        setattr(out, key, os.path.expanduser(value) if kind == 'path' else value)
    host = out.listen.rsplit(':', 1)[0].strip('[]') if ':' in out.listen else ''
    port = out.listen.rsplit(':', 1)[-1]
    if host not in LOOPBACK_HOSTS or not port.isdigit() or not 0 < int(port) < 65536:
        out.problems.append('listen must be a loopback address and port, like 127.0.0.1:8748')
    if out.path_prefix and (not out.path_prefix.startswith('/') or out.path_prefix.endswith('/')
                            or not re.fullmatch(r'[A-Za-z0-9/_-]+', out.path_prefix)):
        out.problems.append('path_prefix must start with "/" and not end with one, like /coach')
    if out.public_url and not re.fullmatch(r'https://[A-Za-z0-9.-]+(:[0-9]+)?(/[A-Za-z0-9/_-]*)?', out.public_url):
        out.problems.append('public_url must be an https:// address without a query, like https://host/coach')
    out.public_url = out.public_url.rstrip('/')
    out.server_key = None
    if out.server_key_file:
        out.server_key = read_key_file(out.server_key_file, out.problems, 'server_key_file')
        if out.server_key and len(out.server_key) < 32:
            out.problems.append('server_key_file must hold a key of at least 32 characters')
    if not out.server_key_file and not out.allowed_logins and not out.allow_unauthenticated_loopback:
        out.problems.append('no server_key_file and no allowed_logins, so no one could use the service')
    if len({p['key'] for p in out.profiles}) != len(out.profiles):
        out.problems.append('profiles lists a key twice')
    for p in out.profiles:
        p['name'] = ' '.join(p['name'].split())
    return out


# ------------------------------------------------------------------------------------------------ files
class Store:
    """Per-person files under <state_dir>/coach/<profile ref>/: chat.json, brief.json, reports.json. Owner-only."""

    def __init__(self, folder):
        self.folder = folder
        self.lock = threading.Lock()

    def path(self, key, name):
        return os.path.join(self.folder, ref_of(key), name)

    def read(self, key, name, default):
        try:
            with open(self.path(key, name), encoding='utf-8') as handle:
                data = json.load(handle)
        except (OSError, ValueError):
            return json.loads(json.dumps(default))
        return data if isinstance(data, type(default)) else json.loads(json.dumps(default))

    def write(self, key, name, data):
        ensure_dir(os.path.join(self.folder, ref_of(key)))
        write_private(self.path(key, name), json.dumps(data, ensure_ascii=False).encode('utf-8'))

    def update(self, key, name, default, change):
        with self.lock:
            data = self.read(key, name, default)
            out = change(data)
            self.write(key, name, data if out is None else out)
            return data if out is None else out


# ------------------------------------------------------------------------------------------------ the service
class Service:
    def __init__(self, cfg, settings, log, core=None, model=None, clock=time.time, oura_transport=None):
        self.cfg = cfg
        self.s = settings
        self.log = log
        self.clock = clock
        if core is None:
            env = dict(os.environ)
            env.update(settings.mcp.env or {})
            env.update(cfg.mcp_env or {})
            core = McpCore(load_config(environ=env), log)
        self.core = core
        self.model = model or client_for(settings.model, settings.api_key, log)
        self.mcp_lock = threading.RLock()
        self.model_lock = threading.Lock()
        self.store = Store(os.path.join(settings.state_dir, 'coach'))
        self.notes_lock = threading.Lock()          # planner notes (planner_notes), one file per profile
        self.gym_lock = threading.RLock()
        self.notice_lock = threading.Lock()         # morning notices: one decision at a time, never two sends
        self.known = cfg.profile_names()            # the settings' people, or the home server's as last seen
        self.asked_names = None
        self.home_name = ''
        self.oura_transport = oura_transport
        self.oura_app, self.oura_problem = None, None
        if getattr(settings, 'oura_app', None):
            try:
                self.oura_app = oura.OuraApp.load(settings.oura_app)
            except oura.OuraError as error:
                self.oura_problem = error.message
        self.sign_ins = {}
        self.cache = {}
        self.cache_lock = threading.Lock()
        self.jobs = {}
        self.jobs_lock = threading.Lock()
        self.failures = {}
        self.model_seen = (0.0, None)
        self.zone = dates.zone_named(settings.time_zone) if settings.time_zone else dates.system_zone()
        self.stop = threading.Event()

    # ---------------------------------------------------------------------------------------------- helpers
    def ask_home(self):
        """Who the home server lets this service's key read, and what the household calls its coach. A person added or
        renamed there is known here within five minutes. While the server is away the last answer counts."""
        now = self.clock()
        if self.asked_names is not None and now - self.asked_names < NAMES_TTL_S:
            return True
        try:
            me = self.core.client.me()
            people, coach = me.get('profiles') or [], me.get('coach') or {}
            if not self.cfg.profiles:
                self.known = {p['key']: ' '.join(str(p.get('name') or p['key']).split())[:40] for p in people
                              if isinstance(p, dict) and PROFILE_RE.match(str(p.get('key')))}
            self.home_name = ' '.join(str(coach.get('name') or '').split())[:24]
            self.asked_names = now
            return True
        except (AttributeError, CompanionError):
            return False

    @property
    def names(self):
        """{profile key: name} of the people the coach talks to: those in the settings, or else everybody the home server
        lets its key read."""
        if not self.cfg.profiles and not self.ask_home() and not self.known:
            raise ApiError(503, 'The home server is not reachable right now', RETRY_AFTER_S)
        return self.known

    @property
    def name(self):
        if not self.cfg.name:
            self.ask_home()
        return self.cfg.name or self.home_name or NAME

    def profile(self, key):
        if key not in self.names:
            raise ApiError(404, 'Unknown profile')
        return {'key': key, 'name': self.names[key]}

    def call(self, name, args):
        """(ok, structured output, error text) of one MCP tool, run in process."""
        with self.mcp_lock:
            out = self.core.run_tool(self.core.by_name[name], args, None)
        if out is None:
            return False, None, 'cancelled'
        if out.get('isError'):
            content = out.get('content') or [{}]
            return False, None, content[0].get('text') or 'the tool failed'
        return True, out.get('structuredContent'), ''

    def need(self, name, args):
        ok, data, text = self.call(name, args)
        if ok:
            return data
        if 'Unknown profile' in text or 'cannot read' in text:
            raise ApiError(403, "%s can't read this person's training with the token it has" % self.name)
        if 'did not answer' in text or 'unreachable' in text.lower() or 'not set up correctly' in text:
            raise ApiError(503, 'The trainer is not reachable right now', RETRY_AFTER_S)
        if 'Too many tool calls' in text:
            raise ApiError(503, 'Too many requests; try again in a moment', 10)
        raise ApiError(502, text[:300])

    def cached(self, key, ttl, load):
        now = self.clock()
        with self.cache_lock:
            hit = self.cache.get(key)
            if hit and now - hit[0] < ttl:
                return hit[1]
        value = load()
        with self.cache_lock:
            self.cache[key] = (now, value)
        return value

    def forget(self, *prefix):
        with self.cache_lock:
            for key in [k for k in self.cache if k[:len(prefix)] == prefix]:
                del self.cache[key]

    def local_now(self):
        return dt.datetime.fromtimestamp(self.clock(), self.zone)

    # ---------------------------------------------------------------------------------------------- model
    def model_ready(self, fresh=False):
        """True when the model server answers (checked at most every MODEL_TTL_S; loads the model when the runner's
        settings say the server has a load route)."""
        seen, ok = self.model_seen
        if not fresh and ok is not None and self.clock() - seen < MODEL_TTL_S:
            return ok
        ok = False
        try:
            if self.s.model.health_url:
                self.model.health()
            if self.s.model.load_endpoint:
                self.model.load()
            if not self.s.model.health_url and not self.s.model.load_endpoint:
                self.model.list_models()                    # costs nothing, and a server that is off doesn't answer it
            ok = True
        except ModelError as error:
            self.log.warn('model server not ready (%s)' % error.kind)
        self.model_seen = (self.clock(), ok)
        return ok

    def ask(self, messages, max_tokens, schema=None):
        """The model's answer text; ApiError 503 when the model server cannot answer."""
        if not self.model_ready():
            raise ApiError(503, '%s is offline right now (the model server is not answering)' % self.name, RETRY_AFTER_S)
        payload = {'messages': messages, 'max_tokens': max(max_tokens, 256), 'temperature': self.s.model.temperature}
        if schema is not None and self.s.model.structured_output == 'json_schema':
            payload['response_format'] = {'type': 'json_schema',
                                          'json_schema': {'name': 'coach_reply', 'strict': True, 'schema': schema}}
        elif schema is not None and self.s.model.structured_output == 'json_object':
            payload['response_format'] = {'type': 'json_object'}
        try:
            with self.model_lock:
                reply = self.model.chat(payload)
        except ModelError as error:
            self.model_seen = (self.clock(), False)
            raise ApiError(503, '%s could not answer right now (%s)' % (self.name, error.kind), RETRY_AFTER_S)
        self.log.info('model answer: %d prompt + %d completion tokens, %.1f s' % (
            reply.prompt_tokens, reply.completion_tokens, reply.elapsed_ms / 1000.0))
        if not (reply.content or '').strip():
            raise ApiError(503, '%s had no answer this time; try again' % self.name, 5)
        return reply.content

    # ---------------------------------------------------------------------------------------------- jobs
    def start_job(self, name, work):
        """Run work() once in the background (one job per name at a time; a failed job waits JOB_RETRY_S before it
        runs again). True while the job is running or was just started."""
        with self.jobs_lock:
            running = self.jobs.get(name)
            if running is not None and running.is_alive():
                return True
            failed = self.failures.get(name)
            if failed and self.clock() - failed < JOB_RETRY_S:
                return False

            def run():
                try:
                    work()
                    self.failures.pop(name, None)
                except Exception as error:                  # noqa: BLE001 - a job never takes the service down
                    self.failures[name] = self.clock()
                    message = error.message if isinstance(error, ApiError) else type(error).__name__
                    self.log.warn('background %s failed: %s' % (name[0], message))
                    if not isinstance(error, ApiError):
                        self.log.debug(traceback.format_exc())
            thread = threading.Thread(target=run, name='coach-%s' % name[0], daemon=True)
            self.jobs[name] = thread
            thread.start()
            return True

    def wait_for_jobs(self, timeout=60):
        """For tests and --once: wait until no job runs."""
        end = time.monotonic() + timeout
        while time.monotonic() < end:
            with self.jobs_lock:
                alive = [t for t in self.jobs.values() if t.is_alive()]
            if not alive:
                return True
            alive[0].join(0.05)
        return False

    # ---------------------------------------------------------------------------------------------- Oura
    def oura_view(self, key, day, fresh=False):
        """today.oura: {"connected": false} | {"connected": true, "day": null | date, scores...}."""
        if self.oura_app is None:
            return {'connected': False}
        conn = oura.Connection(self.oura_app, key, transport=self.oura_transport, clock=self.clock)
        if not conn.connected():
            return {'connected': False}

        def load():
            try:
                numbers = oura.day_numbers(conn, day)
            except oura.OuraError as error:
                if error.kind in ('reconnect', 'not_connected'):
                    return {'connected': False, 'reconnect': error.kind == 'reconnect'}
                self.log.warn('Oura could not be read (%s)' % error.kind)
                return {'connected': True, 'day': None, 'error': error.kind}
            view = {'connected': True}
            for field in ('day', 'readiness', 'sleep', 'hrv', 'restingHr', 'resilience', 'temperature',
                          'sleepMinutes'):
                view[field] = numbers.get(field)
            return view
        if fresh:
            self.forget('oura', key, day)
        return self.cached(('oura', key, day), OURA_TTL_S, load)

    def oura_status(self, key):
        self.profile(key)
        configured = self.oura_app is not None
        connected = configured and oura.Connection(self.oura_app, key, transport=self.oura_transport).connected()
        link = None
        if configured and self.cfg.public_url:
            link = '%s/v1/oura/connect?profile=%s' % (self.cfg.public_url, urllib.parse.quote(key))
        latest = None
        if connected:
            latest = self.oura_view(key, self.today_date(key))
        return {'configured': configured, 'connected': bool(connected), 'connectURL': link, 'latest': latest}

    def oura_connect(self, key):
        self.profile(key)
        if self.oura_app is None:
            raise ApiError(409, 'Oura is not set up on this service yet')
        url, pending = oura.start_sign_in(self.oura_app, key, now=self.clock())
        with self.cache_lock:
            for state in [s for s, p in self.sign_ins.items() if oura.pending_expired(p, self.clock())]:
                del self.sign_ins[state]
            self.sign_ins[pending['state']] = pending
        return url

    def oura_callback(self, query):
        """(status, page title, page text) for the browser that Oura sent back."""
        state = (query.get('state') or [''])[0]
        with self.cache_lock:
            pending = self.sign_ins.pop(state, None)
        if pending is None:
            return 400, 'Oura was not connected', 'This sign-in link is old or was already used. Start again from the app.'
        name = self.names.get(pending['profile'], pending['profile'])
        if (query.get('error') or [''])[0]:
            return 200, 'Oura was not connected', 'Oura was not connected for %s. You can close this page.' % name
        try:
            oura.finish_sign_in(self.oura_app, pending, (query.get('code') or [''])[0],
                                transport=self.oura_transport, now=self.clock())
        except oura.OuraError as error:
            self.log.warn('Oura sign-in failed (%s)' % error.kind)
            return 502, 'Oura was not connected', 'Oura did not finish the sign-in (%s). Start again from the app.' % (
                error.message)
        self.forget('oura', pending['profile'])
        self.log.info('Oura connected for profile %s' % ref_of(pending['profile']))
        return 200, 'Oura is connected', 'Oura is connected for %s. You can close this page.' % name

    def oura_disconnect(self, key):
        self.profile(key)
        if self.oura_app is not None:
            oura.TokenStore(self.oura_app.token_dir).forget(key)
        self.forget('oura', key)

    # ---------------------------------------------------------------------------------------------- today
    def today_date(self, key):
        return self.daily(key)['date']

    def daily(self, key, fresh=False):
        if fresh:
            self.forget('daily', key)
        return self.cached(('daily', key), LISTS_TTL_S, lambda: self.need('get_daily_lift', {'profile': key}))

    def tier_record(self, key, daily):
        workout = daily.get('workout') or {}
        record = tier_store.load(self.s.state_dir, key, daily['date'])
        if record is None or not workout.get('workoutId') or record.get('workoutId') != workout.get('workoutId'):
            return None                     # no tiers, or the day's Daily Lift was changed somewhere else
        return record

    @staticmethod
    def plan_view(daily, record):
        workout = daily.get('workout')
        if not workout:
            return None
        blocks = []
        for block in workout.get('blocks') or []:
            items = []
            for item in block.get('items') or []:
                flags = item.get('modes') or []
                entry = {'name': item.get('name') or 'Movement', 'modes': [w for f, w in MODE_WORDS if f in flags]}
                for field in ('reps', 'seconds'):
                    if item.get(field) is not None:
                        entry[field] = item[field]
                items.append(entry)
            blocks.append({'rounds': block.get('rounds'), 'items': items})
        version = ((record or {}).get('plans') or {}).get((record or {}).get('current')) or {}
        sets = sum((b['rounds'] or 0) * len(b['items']) for b in blocks)
        return {'status': daily.get('status'), 'workoutId': workout.get('workoutId'), 'title': workout.get('title'),
                'minutes': version.get('minutes') or workout.get('durationMin'),
                'trainerMinutes': workout.get('durationMin'), 'sets': version.get('sets') or sets, 'blocks': blocks}

    @staticmethod
    def tier_view(record, daily):
        if record is None:
            return None
        alternate = tier_store.alternate(record)
        return {'current': record.get('current'), 'recommended': record.get('recommended'),
                'reason': record.get('reason'), 'canSwitch': daily.get('status') == 'planned' and bool(alternate),
                'alternate': alternate}

    def recent(self, key):
        data = self.cached(('recent', key), LISTS_TTL_S,
                           lambda: self.need('list_workouts', {'profile': key, 'days': 21, 'limit': 8}))
        return data.get('workouts') or []

    def settings_facts(self, key, day=None):
        """The person's Daily Lift settings for a prompt, with the split's day type for today and tomorrow."""
        ok, data, _ = self.call('get_daily_lift_settings', {'profile': key})
        if not ok or not isinstance(data, dict):
            return None
        chosen, effective = data.get('settings') or {}, data.get('effective') or {}
        facts = {'split': (chosen.get('split') or {}).get('type'), 'goal': effective.get('goal'),
                 'minutes': [effective.get('minMinutes'), effective.get('maxMinutes')],
                 'dayTypeToday': (effective.get('nextDay') or {}).get('label')}
        try:
            tomorrow = (dt.date.fromisoformat(day or effective.get('date') or '') + dt.timedelta(days=1)).isoformat()
        except ValueError:
            tomorrow = None
        if tomorrow and facts['split'] not in (None, 'auto'):
            ok, ahead, _ = self.call('get_daily_lift_settings', {'profile': key, 'date': tomorrow})
            if ok and isinstance(ahead, dict):
                facts['dayTypeTomorrow'] = ((ahead.get('effective') or {}).get('nextDay') or {}).get('label')
        return {k: v for k, v in facts.items() if v not in (None, [None, None])} or None

    def trip_today(self, key):
        day = self.local_now().date().isoformat()
        trip = away.load(self.s.state_dir, key)
        return day, trip if away.covers(trip, day) else None

    def gym_view(self, key, person, day, trip, start_jobs):
        with self.gym_lock:
            spec = gym_day.today(self.s.state_dir, key, day, trip)
            plan = gym_day.plan(spec)
        try:
            last = self.last_workout(person, day, start_jobs)
        except ApiError:
            last = None
        return {'date': day, 'profile': person, 'plan': plan, 'tier': None, 'oura': self.oura_view(key, day),
                'brief': gym_day.brief(spec, plan, trip.get('at') or now_iso(self.clock)), 'briefPending': False,
                'lastWorkout': last, 'away': away.view(trip, day),
                'notes': self.notes_list(key)}

    def edit_gym(self, key, person, day, trip, text):
        with self.gym_lock:
            spec = gym_day.today(self.s.state_dir, key, day, trip)
        if any(re.search(r'\b' + re.escape(other) + r'\b', text, re.I)
               for profile, other in self.names.items() if profile != key):
            return 'I kept this plan unchanged. Open the other profile to edit their workout.'
        try:
            changed, answer = gym_day.edit(self.ask, spec, person['name'], text, self.chat_thread(key), away.view(trip, day))
            if changed:
                with self.gym_lock:
                    if self.trip_today(key) != (day, trip) or gym_day.today(self.s.state_dir, key, day, trip) != spec:
                        raise ApiError(409, 'Your plan changed. Refresh Today and try again.')
                    gym_day.save(self.s.state_dir, key, changed)
            return answer
        except (TypeError, ValueError):
            return 'I couldn’t fit those changes into today’s workout. I kept your plan as it was.'

    def card_state(self, key, day, trip):
        record = self.store.read(key, 'workout-card.json', {})
        if record.get('day') == day and record.get('trip') == trip:
            return record
        return {}

    def save_custom(self, key, ident):
        """Put a Tonal preview in the profile's Custom workouts. Today's Daily Lift is not read or changed."""
        self.profile(key)
        if not isinstance(ident, str) or not ident:
            raise ApiError(400, 'Choose a workout preview.')
        with self.gym_lock:
            saved = self.store.read(key, 'custom-cards.json', {})
            if ident in saved:
                return saved[ident]
            draft = self.store.read(key, 'proposal.json', {})
            if draft.get('id') != ident:
                raise ApiError(409, 'That preview is out of date. Use the latest workout or ask for a new one.')
            if not draft.get('payload'):
                raise ApiError(409, 'Only Tonal workouts can be saved to Custom Workouts.')
            ctx = tool_impl.Context(self.core.config, self.core.client, self.log, self.core.budget,
                                    self.core.write_lock)
            try:
                with self.mcp_lock:
                    out = tool_impl.create_custom_workout(ctx, key, draft['payload'])
            except tool_impl.ToolError as error:
                raise ApiError(409, error.message)
            except CompanionError as error:
                if error.kind == 'unreachable':
                    raise ApiError(502, 'The trainer didn’t answer. Check Custom Workouts before trying again.')
                raise ApiError(503, tool_impl.explain(error))
            done = {'id': ident, 'workoutId': out['workoutId'], 'title': out['title'], 'at': now_iso(self.clock)}
            self.store.write(key, 'custom-cards.json', dict(list(saved.items())[-49:] + [(ident, done)]))
            if draft.get('spec', {}).get('custom'):
                self.store.write(key, 'proposal.json', {})

            def mark(record):
                for message in record.get('messages') or []:
                    if (message.get('workout') or {}).get('id') == ident:
                        message['workout']['savedWorkoutId'] = out['workoutId']
                return record
            self.store.update(key, 'chat.json', {'messages': []}, mark)
        return done

    def shown_lately(self, key):
        """Movements of today's lift and the last workouts shown in chat: a new workout uses others."""
        names = []
        seen = [m['workout'].get('plan') or {} for m in self.chat_thread(key, 30) if m.get('workout')][-3:]
        try:
            seen.append(self.daily(key).get('workout') or {})
        except (ApiError, CompanionError):
            pass
        for plan in seen:
            for block in plan.get('blocks') or []:
                names += [i.get('name') for i in block.get('items') or [] if i.get('name')]
        return set(names)

    def save_draft(self, key, text):
        draft = self.store.read(key, 'proposal.json', {})
        if not draft.get('payload'):
            return self.append_chat(key, text, 'Tell me which workout to build first, then I can save it.')
        try:
            done = self.save_custom(key, draft['id'])
        except ApiError as error:
            return self.append_chat(key, text, error.message)
        return self.append_chat(key, text, 'Saved “%s” to your Custom Workouts. Your Daily Lift didn’t change.'
                                % done['title'])

    def propose(self, key, person, day, trip, text, cards_version=2):
        if cards.wants_save(text):
            return self.save_draft(key, text)
        with self.gym_lock:
            snapshot = self.store.read(key, 'proposal.json', {})
            pending = snapshot
            current = self.card_state(key, day, trip)
            if pending.get('day') != day or pending.get('trip') != trip:
                pending = {}
            fresh = cards.starts_fresh(text)
            previous = None if fresh else pending.get('spec') or current.get('spec')
            if trip and not previous and not fresh:
                base = gym_day.today(self.s.state_dir, key, day, trip)
                previous = dict(
                    gym=True,
                    **{
                        k: base[k]
                        for k in ('focus', 'minutes', 'rest', 'rounds', 'reps', 'avoid')
                        if k in base
                    },
                )
                if base['gear'] != 'gym':
                    previous['items'] = [base['gear']]
        got = None
        try:
            spec = cards.interpret(text, previous, bool(trip))
            held = previous or pending.get('spec') or current.get('spec')
            if not (spec or {}).get('restDay') and cards.may_ask(text, spec, held, bool(trip)):
                # "add core to my custom workout" is about the one on screen, whatever the word custom suggests.
                got = coach.understand(self, cards.NAMED.sub(' ', text), cards.on_screen(held, (pending or current).get('plan')),
                                       [{'from': m['role'], 'text': m['text'][:300]} for m in self.chat_thread(key, 8)])
                if got['intent'] == 'save':
                    return self.save_draft(key, text)
                if got['model'] and got['intent'] == 'other' and (spec is None or not coach.ORDERS.search(text.lower())):
                    return None
                if fresh and got['intent'] == 'change':
                    fresh, previous = False, held
                    spec = cards.interpret(text, previous, bool(trip), fresh=False)
                if spec is None and got['model'] and got['intent'] != 'other':
                    spec = cards.interpret('Create a workout: ' + text, previous, bool(trip))
            if spec is None:
                return None
            if got and (got['model'] or got['areas'] and (len(got['areas']) > 1 or (held or {}).get('areas')
                                                           or got['intent'] == 'change')):
                cards.apply(spec, got, previous, text)
            if any(
                re.search(r'\b' + re.escape(name) + r'\b', text, re.I)
                for k, name in self.names.items()
                if k != key
            ):
                return self.append_chat(key, text, 'Open the other profile to plan a workout for them.')
            daily = {}
            done_today = False
            if not spec['gym'] and not spec.get('custom'):
                daily = self.daily(key, fresh=True)
                if daily['date'] == day and daily['status'] not in ('none', 'planned') and cards_version >= 2 and not trip \
                        and got and (got['add_moves'] or any(coach.mentioned(text))) and not cards.FOR_TODAY.search(text.lower()):
                    spec['custom'] = done_today = True
                elif daily['date'] != day or daily['status'] not in ('none', 'planned'):
                    return self.append_chat(
                        key,
                        text,
                        'Today’s Tonal workout has already started or finished. I’ll leave it in place. '
                        'Ask for a custom workout to get a separate one.',
                    )
            prior = {} if fresh or spec.get('change') is False else pending or current
            if bool(prior.get('spec', {}).get('custom')) != bool(spec.get('custom')):
                prior = {}
            plan, payload = cards.build(
                self, key, day, spec, text, (previous or {}).get('selected'), prior.get('plan'),
                () if spec.get('change') else self.shown_lately(key)
            )
        except cards.ConstraintError as error:
            return self.append_chat(key, text, str(error))
        except CompanionError:
            raise ApiError(503, 'I couldn’t load your movement history. Try again in a moment.')
        if prior and prior.get('plan') and prior.get('spec'):
            before = prior['plan']
            if (
                all(
                    plan.get(field) == before.get(field)
                    for field in ('kind', 'title', 'equipment', 'blocks', 'restSec', 'sets')
                )
                and prior.get('spec', {}).get('avoid') == spec.get('avoid')
                and (
                    spec['gym']
                    or spec.get('custom')
                    or prior.get('expected') == (daily.get('workout') or {}).get('workoutId')
                    or before.get('workoutId') == (daily.get('workout') or {}).get('workoutId')
                )
            ):
                if got and got.get('more'):
                    return self.append_chat(key, text, 'There are no other %s moves you’ve done on Tonal to add, so '
                                            'the workout stays as it is.' % coach.join(
                                                coach.AREAS[k][0].lower() for k in got['more']))
                return self.append_chat(
                    key,
                    text,
                    'I didn’t catch what to change, so I left the workout as it is. Tell me what to add, take out or swap, '
                    'for example “add abs”, “no lunges” or “make it 45 minutes”.',
                )
        card = dict(id=message_id(), day=day, plan=plan)
        if spec.get('custom'):
            card['custom'] = True
        draft = dict(
            card,
            trip=trip,
            spec=spec,
            payload=payload,
            base=current.get('id'),
            expected=None if spec['gym'] else (daily.get('workout') or {}).get('workoutId'),
        )
        with self.gym_lock:
            if (self.trip_today(key) != (day, trip) or self.card_state(key, day, trip) != current or
                    self.store.read(key, 'proposal.json', {}) != snapshot):
                raise ApiError(409, 'Today changed while I was planning. Ask again.')
            self.store.write(key, 'proposal.json', draft)
            message = (
                'This stays on your phone. Your Tonal schedule won’t change.'
                if spec['gym']
                else 'Save this to your Custom Workouts. Your Daily Lift stays as it is.'
                if spec.get('custom')
                else 'Add this to replace today’s Tonal plan.'
                if draft['expected']
                else 'Ready for your Tonal.'
            )
            if spec.get('areas'):
                story = coach.say(spec['areas'], (previous or {}).get('selected') or [], spec.get('selected') or [],
                                  spec.get('change'), spec.get('unknown') or ())
                message = (story + ' ' + message).strip()
            if done_today:
                message = 'Today’s lift is already started or done, so this is a separate workout. ' + message
            if spec.get('custom') and cards_version < 2:
                # Home Gym before build 72 has only Add to Today on a preview.
                message = '%s, about %d minutes: %s. Say “save it” to put it in your Custom Workouts. Your Daily Lift stays as it is.' % (
                    plan['title'], plan['minutes'], ', '.join(
                        '%s %d×%d' % (i['name'], b['rounds'], i['reps']) for b in plan['blocks'] for i in b['items']))
                card = None
            return self.append_chat(key, text, message, card=card)

    def accept(self, key, ident):
        self.profile(key)
        if not isinstance(ident, str) or not ident:
            raise ApiError(400, 'Choose a workout preview.')
        with self.gym_lock:
            day, trip = self.trip_today(key)
            current = self.card_state(key, day, trip)
            if current.get('id') == ident:
                return self.today(key)
            draft = self.store.read(key, 'proposal.json', {})
            if (
                draft.get('id') != ident
                or draft.get('day') != day
                or draft.get('trip') != trip
                or draft.get('base') != current.get('id')
            ):
                raise ApiError(
                    409, 'That preview is out of date. Use the latest workout or ask for a new one.'
                )
            if draft.get('spec', {}).get('custom'):
                raise ApiError(409, 'This one goes to your Custom Workouts. Say “save it”, or ask for a workout for today.')
            if draft['payload']:
                daily = self.daily(key, fresh=True)
                expected = draft['expected']
                if (
                    trip
                    or daily['date'] != day
                    or daily['status'] not in ('none', 'planned')
                    or (daily.get('workout') or {}).get('workoutId') != expected
                ):
                    raise ApiError(
                        409, 'The trainer plan changed or started. Refresh Today before making a new plan.'
                    )
                try:
                    if expected:
                        wid = self.replace(key, day)(expected, draft['payload'], None)
                    else:
                        wid = self.need(
                            'create_daily_lift', dict(profile=key, date=day, plan=draft['payload'])
                        )['workoutId']
                except tier_store.SwitchError as error:
                    raise ApiError(409, error.message)
                finally:
                    self.forget('daily', key)
                if not wid:
                    raise ApiError(502, 'Check Today to verify the workout before retrying.')
                draft['plan']['workoutId'] = wid
            draft['plan']['cardId'] = ident
            self.store.write(key, 'workout-card.json', draft)
        return self.today(key)

    def selected_gym(self, key, person, card, start_jobs):
        day, plan = card['day'], card['plan']
        try:
            last = self.last_workout(person, day, start_jobs)
        except ApiError:
            last = None
        line = (
            'Rest %d seconds between sets. Start light and reduce the weight if form changes.'
            % plan['restSec']
            if plan['blocks']
            else 'Recovery today.'
        )
        return dict(
            date=day,
            profile=person,
            plan=plan,
            tier=None,
            oura=self.oura_view(key, day),
            brief=dict(headline=plan['title'], line=line, text=line, tips=[]),
            briefPending=False,
            lastWorkout=last,
            away=away.view(away.load(self.s.state_dir, key), day),
            notes=self.notes_list(key),
        )

    def today(self, key, start_jobs=True):
        person = self.profile(key)
        day, trip = self.trip_today(key)
        card = self.card_state(key,day,trip)
        if card and card["plan"]["kind"]=="gym":
            return self.selected_gym(key,person,card,start_jobs)
        if trip:
            return self.gym_view(key, person, day, trip, start_jobs)
        daily = self.daily(key)
        day = daily['date']
        record = self.tier_record(key, daily)
        plan = self.plan_view(daily, record)
        if card and plan and plan.get("workoutId") == card["plan"].get("workoutId"):
            plan = dict(card["plan"],status=plan["status"])
        tier = self.tier_view(record, daily)
        numbers = self.oura_view(key, day)
        saved_notes = notes_store.load(self.s.state_dir, key)
        brief, brief_pending = self.brief_view(person, day, plan, tier, numbers, start_jobs,
                                               self.notes_before(saved_notes, day, daily))
        try:
            last = self.last_workout(person, day, start_jobs)
        except ApiError as error:
            self.log.warn('the last workout could not be read (%s)' % error.message[:80])
            last = None
        return {'date': day, 'profile': person, 'plan': plan, 'tier': tier, 'oura': numbers, 'brief': brief,
                'briefPending': brief_pending, 'lastWorkout': last,
                'away': away.view(away.load(self.s.state_dir, key), day),
                'notes': [notes_store.view(n) for n in notes_store.current(saved_notes, day)]}

    @staticmethod
    def notes_before(saved_notes, day, daily):
        """The notes the planner had for the day's plan: they count for the day and are older than the plan."""
        assigned = parse_time((daily.get('workout') or {}).get('assignedAt'))
        return [n['text'] for n in notes_store.for_date(saved_notes, day)
                if assigned is None or (parse_time(n.get('at')) or assigned) < assigned]

    # ---------------------------------------------------------------------------------------------- brief
    @staticmethod
    def brief_sig(day, plan, tier, numbers):
        """What a brief was written for: the day, the workout, its version, the coach's suggestion (set by the morning
        check, so a brief written before the check is written again) and the Oura scores' day (last)."""
        return '%s|%s|%s|%s|%s' % (day, plan.get('workoutId'), (tier or {}).get('current'),
                                   (tier or {}).get('recommended') or '-', (numbers or {}).get('day') or '-')

    @staticmethod
    def words_out(saved, fields):
        """A saved brief or report as the app gets it: its text and time, and the short pieces when it has them."""
        out = {'text': saved.get('text'), 'at': saved.get('at')}
        out.update({f: saved[f] for f in fields if saved.get(f) is not None})
        return out

    def brief_view(self, person, day, plan, tier, numbers, start_jobs=True, notes=None):
        if plan is None:
            return None, False
        key = person['key']
        sig = self.brief_sig(day, plan, tier, numbers)
        saved = self.store.read(key, 'brief.json', {})
        same_plan = (saved.get('sig') or '').rsplit('|', 1)[0] == sig.rsplit('|', 1)[0]
        if saved.get('sig') == sig or (same_plan and plan.get('status') != 'planned'):
            return self.words_out(saved, ('headline', 'line', 'tips')), False
        if plan.get('status') != 'planned' or not start_jobs or not self.model_ready():
            return None, False             # no new brief once the lift started (the report follows it)
        recent = [{'date': w.get('date'), 'title': w.get('title'), 'minutes': w.get('durationMin'),
                   'volumeLb': w.get('volumeLb')} for w in self.recent(key)[:5]]
        settings = self.settings_facts(key, day)

        def work():
            if self.store.read(key, 'brief.json', {}).get('sig') == sig:
                return                      # another request's job wrote it a moment ago
            words = brain.brief(self.ask, person['name'], day, plan, tier, numbers, recent, settings, notes,
                                coach=self.name)
            self.store.update(key, 'brief.json', {}, lambda _: dict(words, sig=sig, at=now_iso(self.clock)))
            self.after_brief(key)
        return None, self.start_job(('brief', key, sig), work)

    # ---------------------------------------------------------------------------------------------- report
    def last_workout(self, person, day, start_jobs=True):
        key = person['key']
        recent = self.recent(key)
        if not recent:
            return None
        last = recent[0]
        reports = self.store.read(key, 'reports.json', {})
        saved = reports.get(last.get('activityId'))
        view = {'activityId': last.get('activityId'), 'title': last.get('title'), 'date': last.get('date'),
                'minutes': last.get('durationMin'), 'volumeLb': last.get('volumeLb'),
                'sets': (saved or {}).get('sets'), 'report': None, 'reportPending': False}
        if saved:
            view['report'] = self.words_out(saved, ('headline', 'line', 'next'))
            view.update({f: saved[f] for f in ('stats', 'compare', 'standouts') if saved.get(f) is not None})
            if (saved.get('format') or 1) >= brain.REPORT_FORMAT:
                return view
            # an older report (a paragraph, no figures): written again in the short form while the workout is
            # fresh; the old one shows meanwhile
        try:
            age = (dt.date.fromisoformat(day) - dt.date.fromisoformat(last.get('date') or '')).days
        except ValueError:
            return view
        if age > self.cfg.report_days or not start_jobs or not self.model_ready():
            return view
        view['reportPending'] = self.start_job(('report', key, last.get('activityId')),
                                               lambda: self.write_report(person, last, recent, day))
        return view

    def write_report(self, person, last, recent, day):
        key = person['key']
        saved = self.store.read(key, 'reports.json', {}).get(last['activityId'])
        if saved and (saved.get('format') or 1) >= brain.REPORT_FORMAT:
            return                          # another request's job wrote it a moment ago
        workout = self.need('get_workout', {'profile': key, 'activityId': last['activityId']})
        # The last workout of the same kind: the same target area and enough of the same movements (up to
        # COMPARE_TRIES read), else none: no figures against a different kind of day.
        previous, tries = None, 0
        for earlier in recent[1:]:
            if tries >= COMPARE_TRIES:
                break
            if earlier.get('targetArea') == last.get('targetArea') and earlier.get('activityId'):
                tries += 1
                ok, candidate, _ = self.call('get_workout', {'profile': key, 'activityId': earlier['activityId']})
                if ok and brain.alike(workout, candidate):
                    previous = candidate
                    break
        plan_info = None
        ok, daily, _ = self.call('get_daily_lift', {'profile': key, 'date': last.get('date')})
        if ok and isinstance(daily, dict) and (daily.get('workout') or {}).get('activityId') == last['activityId']:
            record = tier_store.load(self.s.state_dir, key, last.get('date'))
            plan_info = {'wasTheDailyLift': True, 'title': (daily.get('workout') or {}).get('title')}
            if record and record.get('current'):
                plan_info['version'] = brain.VERSION_WORDS.get(record['current'])
                plan_info['why'] = record.get('reason')
        others = [{'date': w.get('date'), 'title': w.get('title'), 'minutes': w.get('durationMin'),
                   'volumeLb': w.get('volumeLb')} for w in recent[1:6]]
        shown = brain.standouts(workout, previous)
        words = brain.report(self.ask, person['name'], workout, plan_info, previous, others, shown,
                             coach=self.name)
        stats = brain.workout_stats(workout)

        def change(data):
            data[last['activityId']] = dict(words, at=now_iso(self.clock), sets=stats['sets'], date=last.get('date'),
                                            format=brain.REPORT_FORMAT, stats=stats,
                                            compare=brain.compare_view(previous), standouts=shown)
            if len(data) > REPORTS_KEPT:
                for old in sorted(data, key=lambda a: data[a].get('at') or '')[:len(data) - REPORTS_KEPT]:
                    del data[old]
        self.store.update(key, 'reports.json', {}, change)

    # ---------------------------------------------------------------------------------------------- chat
    def chat_thread(self, key, limit=50):
        self.profile(key)
        messages = self.store.read(key, 'chat.json', {'messages': []}).get('messages') or []
        return messages[-max(1, min(200, limit)):]

    def chat(self, key, text, with_cards=0):
        person = self.profile(key)
        if not isinstance(text, str) or not text.strip() or len(text) > CHAT_TEXT_MAX:
            raise ApiError(400, 'Send {"text": "..."} with 1 to %d characters' % CHAT_TEXT_MAX)
        text = text.strip()
        day, trip = self.trip_today(key)
        if with_cards:
            answer = self.propose(key,person,day,trip,text,with_cards)
            if answer is not None:
                return answer
        if not with_cards and not trip and re.search(r'\b(?:create|make|build|switch|change)\b',text,re.I) and gym_day.focus_in(text):
            return self.append_chat(key,text,'Open Home Gym build 70 or later to preview that workout and tap Add to Today.')
        if trip and not with_cards and not self.card_state(key,day,trip):
            return self.append_chat(key, text, self.edit_gym(key, person, day, trip, text))
        view = self.today(key, start_jobs=False)
        reports = self.store.read(key, 'reports.json', {})
        last = view.get('lastWorkout')
        facts = {'today': view['date'], 'todaysDailyLift': brain.plan_facts(view['plan']),
                 'version': brain.tier_facts(view['tier']), 'canSwitchVersion': bool((view['tier'] or {}).get('canSwitch')),
                 'ouraToday': brain.oura_facts(view['oura']),
                 'morningBrief': (view.get('brief') or {}).get('text'),
                 'lastWorkout': ({k: last.get(k) for k in ('title', 'date', 'minutes', 'volumeLb', 'sets')}
                                 if last else None),
                 'lastWorkoutReport': (reports.get(last['activityId']) or {}).get('text') if last else None,
                 'recentWorkouts': [{'date': w.get('date'), 'title': w.get('title'), 'minutes': w.get('durationMin'),
                                     'volumeLb': w.get('volumeLb')} for w in self.recent(key)[:8]],
                 'dailyLiftSettings': self.settings_facts(key, view['date']),
                 'away': view.get('away'),
                 'notesForThePlanner': [{k: n[k] for k in ('id', 'text', 'avoid', 'prefer', 'until')}
                                        for n in (view.get('notes') or [])[:12]]}
        thread = self.chat_thread(key, 200)
        if with_cards:
            pending=self.store.read(key,'proposal.json',{})
            if pending.get('day')==day and pending.get('trip')==trip:
                facts['latestPreview']=pending['plan']
        reply, suggest, feedback = brain.chat(self.ask, person['name'], facts, thread, text, coach=self.name)
        action = None
        tier = view.get('tier') or {}
        if suggest and tier.get('canSwitch') and (tier.get('alternate') or {}).get('tier') == suggest:
            action = {'type': 'switch_tier', 'tier': suggest, 'label': SWITCH_LABELS[suggest]}
        return self.append_chat(key, text, reply, action, view, feedback)

    def append_chat(self, key, text, reply, action=None, view=None, feedback=None, card=None):
        asked = {'id': message_id(), 'role': 'user', 'text': text, 'at': now_iso(self.clock), 'action': None}
        answer = {'id': message_id(), 'role': 'coach', 'text': reply, 'at': now_iso(self.clock), 'action': action}
        if card:
            answer['workout'] = card
        answer['noted'], answer['forgot'] = self.take_feedback(key, view, feedback, answer['id'])

        def change(data):
            messages = (data.get('messages') or []) + [asked, answer]
            data['messages'] = messages[-self.cfg.chat_keep:]
        saved = self.store.update(key, 'chat.json', {'messages': []}, change)
        return {'reply': answer, 'messages': saved['messages'][-50:]}

    def take_feedback(self, key, view, feedback, answer_id):
        """Save the planner note of a chat answer (and drop the notes it takes back). A note counts from the next
        Daily Lift: today's when today has none yet (it may still be made), else tomorrow's; it always reaches
        tomorrow's (today's may never be made, for example late in the day). Returns (noted view or None,
        [forgotten])."""
        if not feedback:
            return None, []
        day = view['date']
        with self.notes_lock:
            forgot = [{'id': n['id'], 'text': n['text']}
                      for n in notes_store.remove(self.s.state_dir, key, feedback['forget'], day)]
            tomorrow = (dt.date.fromisoformat(day) + dt.timedelta(days=1)).isoformat()
            first = day if view.get('plan') is None else tomorrow
            note = notes_store.new_note(feedback['note'], feedback['avoid'], feedback['prefer'], first,
                                        feedback['days'], message_id=answer_id, clock=self.clock,
                                        last_day_at_least=tomorrow)
            noted = notes_store.view(notes_store.add(self.s.state_dir, key, note, day)) if note else None
        if noted:
            self.log.info('planner note saved (%d words; %d to leave out, %d to favour; until %s)' % (
                len(noted['text'].split()), len(noted['avoid']), len(noted['prefer']), noted['until']))
        return noted, forgot

    # ---------------------------------------------------------------------------------------------- away
    def away_get(self, key):
        self.profile(key)
        day = self.local_now().date().isoformat()
        return {'away': away.view(away.load(self.s.state_dir, key), day)}

    def away_set(self, key, body):
        """Away from today (or `from`) until `back`: gym workouts without trainer writes or morning notices."""
        self.profile(key)
        day = self.local_now().date().isoformat()
        try:
            with self.gym_lock:
                saved = away.save(self.s.state_dir, key, body.get('back'), day, body.get('from'), clock=self.clock)
        except away.AwayError as error:
            raise ApiError(400, str(error))
        except OSError as error:
            self.log.error('the time away could not be saved (%s)' % type(error).__name__)
            raise ApiError(500, 'The time away could not be saved')
        self.log.info('profile %s away from %s, back %s' % (ref_of(key), saved['from'], saved['back']))
        return {'away': saved}

    def away_clear(self, key):
        self.profile(key)
        with self.gym_lock:
            cleared = away.clear(self.s.state_dir, key)
        if cleared:
            self.log.info('profile %s is back' % ref_of(key))

    def notes_list(self, key):
        self.profile(key)
        day = self.local_now().date().isoformat()          # local: the list needs no trainer
        return [notes_store.view(n) for n in notes_store.current(notes_store.load(self.s.state_dir, key), day)]

    def notes_delete(self, key, note_id):
        self.profile(key)
        if not isinstance(note_id, str) or not notes_store.ID_RE.match(note_id):
            raise ApiError(404, 'No such note')
        with self.notes_lock:
            gone = notes_store.remove(self.s.state_dir, key, [note_id], self.local_now().date().isoformat())
        if not gone:
            raise ApiError(404, 'No such note')

    def clear_chat(self, key):
        self.profile(key)
        with self.gym_lock:
            self.store.write(key,'proposal.json',{})
            self.store.update(key, 'chat.json', {'messages': []}, lambda _: {'messages': []})

    # ---------------------------------------------------------------------------------------------- tiers
    def replace(self, key, day):
        def run(expected, plan, workout_id):
            ctx = tool_impl.Context(self.core.config, self.core.client, self.log, self.core.budget,
                                    self.core.write_lock)
            try:
                with self.mcp_lock:
                    out = tool_impl.replace_daily_lift(ctx, key, day, expected, plan=plan, workout_id=workout_id)
            except tool_impl.ToolError as error:
                kind = 'unavailable' if 'did not answer' in error.message else 'conflict'
                raise tier_store.SwitchError(kind, error.message)
            except CompanionError as error:
                raise tier_store.SwitchError('unavailable', tool_impl.explain(error))
            if not out.get('workoutId'):
                raise tier_store.SwitchError('unavailable', 'the trainer did not say which workout it saved')
            return out['workoutId']
        return run

    def switch_tier(self, key, tier, by='person', reason=None):
        self.profile(key)
        day, trip = self.trip_today(key)
        if (self.card_state(key,day,trip).get('plan') or {}).get('kind') == 'gym':
            raise ApiError(409, 'A gym workout is selected for today. Ask for a Tonal plan in chat.')
        if trip:
            raise ApiError(409, 'You’re away. Ask %s to change today’s gym plan.' % self.name)
        if tier not in tier_store.TIERS:
            raise ApiError(400, 'Send {"tier": "lower"} or {"tier": "higher"}')
        daily = self.daily(key, fresh=True)
        record = self.tier_record(key, daily)
        if record is None:
            raise ApiError(409, "Today's lift has no other version")
        if daily.get('status') != 'planned':
            raise ApiError(409, "Today's lift was already started or done, so it stays as it is")
        try:
            new = tier_store.switch(record, tier, self.replace(key, daily['date']), by=by)
        except tier_store.SwitchError as error:
            if error.kind == 'same':
                return self.today(key)
            raise ApiError(503 if error.kind == 'unavailable' else 409, error.message,
                           RETRY_AFTER_S if error.kind == 'unavailable' else None)
        if reason:
            new['reason'] = reason
        tier_store.save(self.s.state_dir, key, daily['date'], new)
        self.forget('daily', key)
        self.log.info('profile %s: %s version on the trainer (%s)' % (ref_of(key), tier, by))
        return self.today(key)

    def tier_check(self, force=False):
        """The morning re-check: for a day planned before its Oura scores were in, read them now; when they point to
        the other version and the runner picked the current one, switch (auto_switch). Runs inside
        tier_check_hours unless force. Returns what it did per profile (for logs and tests)."""
        hour = self.local_now().hour
        low, high = self.cfg.tier_check_hours
        if not force and not low <= hour < high:
            return {}
        done = {}
        for key in self.names:
            try:
                done[key] = self.tier_check_one(key)
            except ApiError as error:
                done[key] = 'error: %s' % error.message[:80]
        return done

    def tier_check_one(self, key):
        day, trip = self.trip_today(key)
        if trip or (self.card_state(key,day,trip).get('plan') or {}).get('kind')=='gym':
            return 'away'
        daily = self.daily(key, fresh=True)
        record = self.tier_record(key, daily)
        if record is None:
            return 'no tiers today'
        if record.get('recommended') is not None or record.get('decidedBy') != 'runner':
            self.warm_brief(key)
            return 'already decided'
        numbers = self.oura_view(key, daily['date'], fresh=True)
        if not numbers.get('connected') or not numbers.get('day'):
            return 'no scores yet'
        policy = self.s.policy_for(key)
        tier, reason = oura.choose_tier(numbers, {'readiness_min': policy.tier_readiness_min,
                                                  'sleep_min': policy.tier_sleep_min})
        record = dict(record, oura=numbers, recommended=tier, checkedAt=now_iso(self.clock))
        outcome = 'kept %s' % record.get('current')
        if tier and tier != record.get('current') and self.cfg.auto_switch and daily.get('status') == 'planned' \
                and ((record.get('plans') or {}).get(tier) or {}).get('sent'):
            try:
                record = tier_store.switch(record, tier, self.replace(key, daily['date']), by='oura')
                outcome = 'switched to %s' % tier
            except tier_store.SwitchError as error:
                record['autoSwitchProblem'] = error.message[:200]
                outcome = 'could not switch (%s)' % error.kind
        if tier == record.get('current'):
            record['reason'] = reason
        else:
            record['reason'] = '%s; kept %s' % (reason, brain.VERSION_WORDS.get(record.get('current')))
        tier_store.save(self.s.state_dir, key, daily['date'], record)
        self.forget('daily', key)
        self.log.info('profile %s: morning check %s' % (ref_of(key), outcome))
        self.warm_brief(key)
        return outcome

    def warm_brief(self, key):
        """Write the morning brief ahead, so it is there when the app opens."""
        try:
            self.today(key)
        except ApiError:
            pass

    # ---------------------------------------------------------------------------------------------- notices
    def notice_hours(self):
        hour = self.local_now().hour
        return bool(self.cfg.notify_command) and self.cfg.notify_from_hour <= hour < self.cfg.tier_check_hours[1]

    def morning_notices(self):
        """Each person's morning notice when it is due (SPEC notify_*). Returns what happened per profile (for logs
        and tests)."""
        if not self.notice_hours():
            return {}
        done = {}
        for key in self.names:
            try:
                done[key] = self.morning_notice(key)
            except ApiError as error:
                done[key] = 'error: %s' % error.message[:80]
        return done

    def after_brief(self, key):
        """A brief was just written: the morning notice may have been waiting for it."""
        if self.notice_hours():
            try:
                self.morning_notice(key)
            except ApiError:
                pass

    def morning_notice(self, key):
        with self.notice_lock:
            return self._morning_notice(key)

    def _morning_notice(self, key):
        person = self.profile(key)
        daily = self.daily(key)
        day = daily['date']
        if away.covers(away.load(self.s.state_dir, key), day):
            return 'away'
        record = self.tier_record(key, daily)
        plan = self.plan_view(daily, record)
        if plan is None:
            return 'no plan'
        if plan.get('status') != 'planned':
            return 'started or done'
        tier = self.tier_view(record, daily)
        current = (tier or {}).get('current')
        sent = self.store.read(key, 'notices.json', {}).get(day) or {}
        if sent.get('morning') and (sent.get('update') or sent.get('tier') == current):
            return 'already sent'
        if sent.get('morning') and (record or {}).get('decidedBy') == 'person':
            self.note_notice(key, day, 'update', current, sent=False)
            return 'they switched it themselves'
        update_from = sent.get('tier') if sent.get('morning') else None
        if update_from:
            title, body = brain.notice_words(plan, tier, update_from=update_from)
        else:
            numbers = self.oura_view(key, day)
            settled = (not numbers.get('connected') or numbers.get('day') or record is None
                       or record.get('recommended') is not None or record.get('decidedBy') != 'runner'
                       or self.local_now().hour >= self.cfg.notify_wait_hour)
            if not settled:
                return 'waiting for Oura'
            notes = self.notes_before(notes_store.load(self.s.state_dir, key), day, daily)
            brief, pending = self.brief_view(person, day, plan, tier, numbers, True, notes)
            if brief is None and pending:
                return 'brief being written'            # its job comes back here when it is done (after_brief)
            title, body = brain.notice_words(plan, tier, brief)
        kind = 'update' if update_from else 'morning'
        notice = {'id': '%s-%s-%s' % (key, day, kind), 'profile': key, 'name': person['name'], 'kind': kind,
                  'date': day, 'title': title, 'body': body}
        if not self.send_notice(notice):
            return 'not delivered'
        self.note_notice(key, day, kind, current)
        self.log.info('profile %s: %s notice sent' % (ref_of(key), kind))
        return '%s sent' % kind

    def note_notice(self, key, day, kind, tier, sent=True):
        at = now_iso(self.clock)

        def change(data):
            entry = data.setdefault(day, {})
            entry[kind] = at if sent else 'skipped'
            entry['tier'] = tier
            for old in sorted(data)[:-NOTICES_KEPT_DAYS]:
                del data[old]
        self.store.update(key, 'notices.json', {}, change)

    def send_notice(self, notice):
        """notify_command with the notice on stdin; True when it exits 0 within NOTIFY_TIMEOUT_S."""
        ref = ref_of(notice['profile'])
        try:
            done = subprocess.run(self.cfg.notify_command, input=json.dumps(notice).encode('utf-8'),
                                  capture_output=True, timeout=NOTIFY_TIMEOUT_S, check=False)
        except (OSError, subprocess.SubprocessError) as error:
            self.log.warn('the %s notice for profile %s was not sent (%s)' % (notice['kind'], ref,
                                                                              type(error).__name__))
            return False
        if done.returncode != 0:
            why = (done.stderr or b'').decode('utf-8', 'replace').strip().splitlines()
            self.log.warn('the %s notice for profile %s was not sent (exit %d: %s)' % (
                notice['kind'], ref, done.returncode, (why[-1] if why else '')[:160]))
            return False
        return True

    # ---------------------------------------------------------------------------------------------- status
    def status(self):
        try:
            names = self.names
        except ApiError:                                    # up, but it can't say yet who it coaches
            names = {}
        return {'ok': True, 'version': API_VERSION, 'model': {'reachable': self.model_ready()},
                'oura': {'configured': self.oura_app is not None},
                'notices': {'configured': bool(self.cfg.notify_command)},
                'name': self.name, 'profiles': [{'key': key, 'name': name} for key, name in names.items()]}

    def loop(self):
        """The morning re-check every tier_check_minutes, until stop is set."""
        if self.stop.wait(10):
            return
        while True:
            try:
                self.tier_check()
            except Exception:                               # noqa: BLE001
                self.log.error('morning check failed: %s' % traceback.format_exc().splitlines()[-1][:200])
            try:
                self.morning_notices()
            except Exception:                               # noqa: BLE001
                self.log.error('morning notices failed: %s' % traceback.format_exc().splitlines()[-1][:200])
            if self.stop.wait(self.cfg.tier_check_minutes * 60):
                return


# ------------------------------------------------------------------------------------------------ HTTP
ROUTES = (
    ('GET', re.compile(r'^/v1/status$'), 'status'),
    ('GET', re.compile(r'^/v1/profiles/([^/]+)/today$'), 'today'),
    ('POST', re.compile(r'^/v1/profiles/([^/]+)/today/add$'), 'accept'),
    ('POST', re.compile(r'^/v1/profiles/([^/]+)/custom/add$'), 'save_custom'),
    ('POST', re.compile(r'^/v1/profiles/([^/]+)/today/tier$'), 'tier'),
    ('GET', re.compile(r'^/v1/profiles/([^/]+)/chat$'), 'chat_get'),
    ('POST', re.compile(r'^/v1/profiles/([^/]+)/chat$'), 'chat_post'),
    ('DELETE', re.compile(r'^/v1/profiles/([^/]+)/chat$'), 'chat_clear'),
    ('GET', re.compile(r'^/v1/profiles/([^/]+)/notes$'), 'notes'),
    ('GET', re.compile(r'^/v1/profiles/([^/]+)/away$'), 'away_get'),
    ('PUT', re.compile(r'^/v1/profiles/([^/]+)/away$'), 'away_set'),
    ('DELETE', re.compile(r'^/v1/profiles/([^/]+)/away$'), 'away_clear'),
    ('DELETE', re.compile(r'^/v1/profiles/([^/]+)/notes/([^/]+)$'), 'notes_delete'),
    ('GET', re.compile(r'^/v1/profiles/([^/]+)/oura$'), 'oura'),
    ('POST', re.compile(r'^/v1/profiles/([^/]+)/oura/connect$'), 'oura_link'),
    ('POST', re.compile(r'^/v1/profiles/([^/]+)/oura/disconnect$'), 'oura_disconnect'),
    ('GET', re.compile(r'^/v1/oura/connect$'), 'oura_connect'),
    ('GET', re.compile(r'^/v1/oura/callback$'), 'oura_callback'),
)

PAGE = ('<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" '
        'content="width=device-width,initial-scale=1"><title>{title}</title><style>body{{font:17px -apple-system,'
        'system-ui,sans-serif;margin:0;display:flex;min-height:100vh;align-items:center;justify-content:center;'
        'background:#0b0b0f;color:#f2f2f5}}main{{max-width:28em;padding:2em;text-align:center}}h1{{font-size:1.4em;'
        'margin:0 0 .5em}}p{{color:#b8b8c2;line-height:1.45}}</style></head><body><main><h1>{title}</h1><p>{text}</p>'
        '</main></body></html>')


def allowed(cfg, headers, client_host):
    key = headers.get('Authorization') or ''
    if key:
        return bool(cfg.server_key) and hmac.compare_digest(key.encode('utf-8', 'replace'), ('Bearer ' + cfg.server_key).encode())
    login = headers.get('Tailscale-User-Login')
    if login:
        return login in cfg.allowed_logins
    if cfg.allow_unauthenticated_loopback:
        try:
            return ipaddress.ip_address(client_host).is_loopback
        except ValueError:
            return False
    return False


def make_handler(service):
    cfg, log = service.cfg, service.log

    class Handler(BaseHTTPRequestHandler):
        server_version = 'workout-mcp-coach/%s' % __version__
        sys_version = ''
        protocol_version = 'HTTP/1.1'

        def log_message(self, *args):
            pass

        def do_GET(self):
            self.answer('GET')

        def do_POST(self):
            self.answer('POST')

        def do_PUT(self):
            self.answer('PUT')

        def do_DELETE(self):
            self.answer('DELETE')

        def body(self):
            length = int(self.headers.get('Content-Length') or 0)
            if length > MAX_BODY:
                raise ApiError(400, 'The request is too large')
            raw = self.rfile.read(length) if length else b''
            if not raw:
                return {}
            try:
                data = json.loads(raw.decode('utf-8'))
            except (UnicodeDecodeError, ValueError):
                raise ApiError(400, 'The request body must be JSON')
            if not isinstance(data, dict):
                raise ApiError(400, 'The request body must be a JSON object')
            return data

        def send(self, status, payload=None, page=None, location=None, retry_after=None):
            if location:
                raw, kind = b'', None
            elif page is not None:
                raw, kind = page.encode('utf-8'), 'text/html; charset=utf-8'
            elif payload is None:
                raw, kind = b'', None
            else:
                raw = json.dumps(payload, ensure_ascii=False, separators=(',', ':')).encode('utf-8')
                kind = 'application/json; charset=utf-8'
            self.send_response(status)
            if kind:
                self.send_header('Content-Type', kind)
            if location:
                self.send_header('Location', location)
            if retry_after:
                self.send_header('Retry-After', str(int(retry_after)))
            self.send_header('Cache-Control', 'no-store')
            self.send_header('X-Content-Type-Options', 'nosniff')
            self.send_header('Content-Length', str(len(raw)))
            self.end_headers()
            if raw:
                self.wfile.write(raw)

        def answer(self, method):
            started = time.monotonic()
            parts = urllib.parse.urlsplit(self.path)
            path = parts.path
            if cfg.path_prefix and (path == cfg.path_prefix or path.startswith(cfg.path_prefix + '/')):
                path = path[len(cfg.path_prefix):] or '/'
            query = urllib.parse.parse_qs(parts.query)
            label, status = 'unknown', 500
            try:
                if not allowed(cfg, self.headers, self.client_address[0]):
                    raise ApiError(403, 'Not allowed')
                found = [(m, r, n) for m, r, n in ROUTES if r.match(path)]
                if not found:
                    raise ApiError(404, 'Unknown route')
                match = [(r, n) for m, r, n in found if m == method]
                if not match:
                    raise ApiError(405, 'Method not allowed')
                regex, label = match[0]
                args = regex.match(path).groups()
                status = self.route(label, args, query)
            except ApiError as error:
                status = error.status
                self.send(status, {'error': error.message, **({'retryAfter': error.retry_after}
                                                               if error.retry_after else {})},
                          retry_after=error.retry_after)
            except Exception:                               # noqa: BLE001
                log.error('%s %s failed: %s' % (method, label, traceback.format_exc().splitlines()[-1][:200]))
                status = 500
                self.send(500, {'error': '%s had a problem with this request' % service.name})
            log.info('%s %s %d %d ms' % (method, label, status, int((time.monotonic() - started) * 1000)))

        def route(self, label, args, query):
            if label == 'status':
                self.send(200, service.status())
                return 200
            if label == 'oura_connect':
                key = (query.get('profile') or [''])[0]
                self.send(302, location=service.oura_connect(key))
                return 302
            if label == 'oura_callback':
                status, title, text = service.oura_callback(query)
                self.send(status, page=PAGE.format(title=html.escape(title), text=html.escape(text)))
                return status
            key = urllib.parse.unquote(args[0])
            if label == 'today':
                self.send(200, service.today(key))
            elif label == 'tier':
                self.send(200, service.switch_tier(key, self.body().get('tier')))
            elif label == 'chat_get':
                try:
                    limit = int((query.get('limit') or ['50'])[0])
                except ValueError:
                    raise ApiError(400, 'limit must be a whole number')
                self.send(200, {'messages': service.chat_thread(key, limit)})
            elif label == 'chat_post':
                body = self.body()
                self.send(200, service.chat(key, body.get('text'), {'1': 1, '2': 2}.get(body.get('cards'), 0)))
            elif label == 'accept':
                self.send(200, service.accept(key, self.body().get('id')))
            elif label == 'save_custom':
                self.send(200, service.save_custom(key, self.body().get('id')))
            elif label == 'chat_clear':
                service.clear_chat(key)
                self.send(204)
                return 204
            elif label == 'notes':
                self.send(200, {'notes': service.notes_list(key)})
            elif label == 'notes_delete':
                service.notes_delete(key, urllib.parse.unquote(args[1]))
                self.send(204)
                return 204
            elif label == 'away_get':
                self.send(200, service.away_get(key))
            elif label == 'away_set':
                self.send(200, service.away_set(key, self.body()))
            elif label == 'away_clear':
                service.away_clear(key)
                self.send(204)
                return 204
            elif label == 'oura':
                self.send(200, service.oura_status(key))
            elif label == 'oura_link':
                self.send(200, {'url': service.oura_connect(key)})
            elif label == 'oura_disconnect':
                service.oura_disconnect(key)
                self.send(204)
                return 204
            return 200
    return Handler


class _Server6(ThreadingHTTPServer):
    address_family = socket.AF_INET6


def serve(service):
    host, port = service.cfg.listen.rsplit(':', 1)
    host = host.strip('[]')
    kind = _Server6 if ':' in host else ThreadingHTTPServer
    server = kind((host, int(port)), make_handler(service))
    server.daemon_threads = True
    return server


# ------------------------------------------------------------------------------------------------ command line
def build_parser():
    parser = argparse.ArgumentParser(prog=PROGRAM, description='The home gym\'s AI coach for the phone app.')
    parser.add_argument('--config', help='settings file (default %s or $%s)' % (DEFAULT_CONFIG, ENV_CONFIG))
    parser.add_argument('--check', action='store_true', help='check the settings and what the service reaches, then exit')
    parser.add_argument('--tier-check', action='store_true', help='run the morning re-check once now, then exit')
    parser.add_argument('--notices', action='store_true',
                        help='run the morning re-check and send any morning notice that is due now, then exit')
    return parser


def load_all(args, err):
    cfg = load_service_settings(args.config)
    log = Logger(cfg.log_level if not cfg.problems else 'info', err, name=PROGRAM)
    settings = load_settings(cfg.daily_config) if not cfg.problems else None
    problems = list(cfg.problems) + (['daily_config: ' + p for p in settings.problems] if settings else [])
    if settings is not None:
        log.add_secret(settings.api_key)
    return cfg, settings, log, problems


def main(argv=None, out=sys.stdout, err=sys.stderr):
    args = build_parser().parse_args(argv)
    cfg, settings, log, problems = load_all(args, err)
    if problems:
        for problem in problems:
            print('%s: %s' % (PROGRAM, problem), file=err)
        return 78
    service = Service(cfg, settings, log)
    if service.oura_problem:
        log.warn('Oura is not set up: %s' % service.oura_problem)
    if args.check:
        print('%s %s' % (PROGRAM, __version__), file=out)
        print('  listen            %s (prefix %s)' % (cfg.listen, cfg.path_prefix or '-'), file=out)
        print('  public_url        %s' % (cfg.public_url or '(not set: no Oura connect links)'), file=out)
        print('  profiles          %s' % ', '.join(service.names) or 'none', file=out)
        print('  allowed_logins    %d' % len(cfg.allowed_logins), file=out)
        print('  model             %s' % ('reachable' if service.model_ready(fresh=True) else 'NOT reachable'), file=out)
        print('  Oura              %s' % ('configured' if service.oura_app else (service.oura_problem or 'not configured')),
              file=out)
        program = (cfg.notify_command or [None])[0]
        print('  notices           %s' % (
            'off (notify_command not set)' if not program else
            'from %d:00, by %d:00 without Oura' % (cfg.notify_from_hour, cfg.notify_wait_hour)
            if os.path.isfile(program) and os.access(program, os.X_OK) else 'NOT ready: %s is not a program' % program),
            file=out)
        for key in service.names:
            ok, data, text = service.call('get_daily_lift', {'profile': key})
            print('  profile %-9s %s' % (key, ('readable (today %s, %s)' % (data['date'], data['status'])) if ok
                                         else 'NOT readable: ' + text[:120]), file=out)
        return 0
    if args.tier_check:
        print(json.dumps(service.tier_check(force=True)), file=out)
        service.wait_for_jobs(180)
        return 0
    if args.notices:
        service.tier_check()
        print(json.dumps(service.morning_notices()), file=out)
        service.wait_for_jobs(180)
        return 0
    server = serve(service)
    loop = threading.Thread(target=service.loop, name='coach-morning', daemon=True)
    loop.start()
    log.info('listening on %s (prefix %s)' % (cfg.listen, cfg.path_prefix or '-'))
    try:
        server.serve_forever(poll_interval=0.5)
    except KeyboardInterrupt:
        pass
    finally:
        service.stop.set()
        server.server_close()
    return 0


if __name__ == '__main__':
    sys.exit(main())
