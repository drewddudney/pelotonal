#!/usr/bin/env python3
"""A stand-in for the Pelotonal companion with the Daily Lift settings routes (the companion 2.1 contract), so the
iPhone screen can be tested on the simulator without a home server. Synthetic data only; listens on loopback only.

It serves just enough of /v1 for Pelotonal's Lift tab (me, a summary, history, Custom workouts, a small catalog,
preferences) plus:

  GET /v1/profiles/{p}/daily-lift[?from=&to=]          today's Daily Lift (companion 2.0's list shape)
  GET /v1/profiles/{p}/daily-lift/settings[?date=]     the contract's full answer
  PUT /v1/profiles/{p}/daily-lift/settings             {"settings": {...}} -> 200 full answer | 400 {"error"} | 403 | 404

  python3 -B phone/tools/daily_lift_stub.py --port 8781
  curl -s -X POST http://127.0.0.1:8781/_stub/mode -d '{"settings": "old"}'   # settings 404, like companion 2.0.1
  curl -s -X POST http://127.0.0.1:8781/_stub/mode -d '{"put": 403}'          # every PUT answers 403 (or 400, 404, 429)
  curl -s -X POST http://127.0.0.1:8781/_stub/reset                          # defaults, nothing stored
  curl -s http://127.0.0.1:8781/_stub/state                                  # stored settings, modes, PUT bodies

Modes (POST /_stub/mode, any subset):
  settings  ok (default) | old (GET and PUT .../daily-lift/settings answer 404 {"error": "Unknown path"}, as the live
            companion 2.0.1 does) | none (the Daily Lift list answers 404 as well)
  put       ok (default: checked with companion 2.1's rules, 400 when it breaks one) | 400 | 403 | 404 | 429 (the
            daily cap on settings changes)
  login     write (default: /v1/me says alex canWrite) | readonly (canWrite false, and PUTs answer 403)

Lists, labels, rules and answers follow the companion's dailysettings.py: a PUT may hold some of split,
goal, length and blockSetup (the rest keep their value); unknown fields are refused; a preset split takes its own days
and refuses others (Auto has none); a custom rotation is 1-7 known day types, each once; a length sends both minutes
or neither, whole minutes 10-120, shortest first, and a custom one needs them. Answers show a preset's own days and,
for a length without stored minutes, the ones in force. The next day comes from a synthetic history (push 3 days
ago, legs 2, pull yesterday) by 2.1's rule: the rotation's day done longest ago, with 2.1's reason. Auto has none.
"""
import argparse
import copy
import datetime
import json
import re
import sys
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

PUSH, PULL = ['Chest', 'Shoulders', 'Triceps'], ['Back', 'Biceps', 'Forearms']
LEGS, CORE = ['Quads', 'Glutes', 'Hamstrings', 'Calves'], ['Abs', 'Obliques']
SPLITS = [
    {'type': 'auto', 'label': 'No split: the planner balances the week', 'rotation': []},
    {'type': 'push_pull_legs', 'label': 'Push, pull, legs', 'rotation': ['push', 'pull', 'legs']},
    {'type': 'upper_lower', 'label': 'Upper and lower body', 'rotation': ['upper', 'lower']},
    {'type': 'full_body', 'label': 'Full body', 'rotation': ['full']},
    {'type': 'body_part', 'label': 'One body part a day', 'rotation': ['chest', 'back', 'legs', 'shoulders', 'arms']},
    {'type': 'custom', 'label': 'Custom', 'rotation': []},
]
DAY_TYPES = [
    {'type': 'push', 'label': 'Push', 'muscleGroups': PUSH},
    {'type': 'pull', 'label': 'Pull', 'muscleGroups': PULL},
    {'type': 'legs', 'label': 'Legs', 'muscleGroups': LEGS},
    {'type': 'upper', 'label': 'Upper body', 'muscleGroups': PUSH + PULL},
    {'type': 'lower', 'label': 'Lower body', 'muscleGroups': LEGS},
    {'type': 'full', 'label': 'Full body', 'muscleGroups': PUSH + PULL + LEGS + CORE},
    {'type': 'chest', 'label': 'Chest', 'muscleGroups': ['Chest']},
    {'type': 'back', 'label': 'Back', 'muscleGroups': ['Back']},
    {'type': 'shoulders', 'label': 'Shoulders', 'muscleGroups': ['Shoulders']},
    {'type': 'arms', 'label': 'Arms', 'muscleGroups': ['Biceps', 'Triceps', 'Forearms']},
    {'type': 'core', 'label': 'Core', 'muscleGroups': CORE},
]
GOALS = [{'value': 'tonal', 'label': 'Follow my trainer goal'}, {'value': 'strength', 'label': 'Strength'},
         {'value': 'muscle', 'label': 'Build muscle'}, {'value': 'endurance', 'label': 'Calorie burn'}]
SETUPS = [{'value': 'same', 'label': 'Same gear and arm position'}, {'value': 'same_gear', 'label': 'Same gear'},
          {'value': 'any', 'label': 'No rule'}]
MINUTES = {'min': 10, 'max': 120}
MAX_ROTATION, SETTINGS_KEYS, SETTINGS_CAP = 7, ('split', 'goal', 'length', 'blockSetup'), 20
DEFAULTS = {'split': {'type': 'auto', 'rotation': []}, 'goal': 'tonal',
            'length': {'source': 'tonal', 'minMinutes': None, 'maxMinutes': None}, 'blockSetup': 'same'}
# The synthetic Tonal: its goal and length, and the primary muscle group of each working set of recent workouts.
TONAL_GOAL, TONAL_GOAL_VALUE, TONAL_MINUTES = 'Build Muscle', 'muscle', (45, 60)
HISTORY = [(3, ['Chest', 'Chest', 'Shoulders', 'Triceps']), (2, ['Quads', 'Glutes', 'Hamstrings', 'Quads']),
           (1, ['Back', 'Back', 'Biceps', 'Forearms'])]   # (days ago, primaries)
PROFILES = {'alex': 'Alex', 'sam': 'Sam'}
MOVEMENTS = [
    ('m-bench', 'Bench Press', ['Chest', 'Triceps'], 'UPPER BODY'),
    ('m-press', 'Standing Overhead Press', ['Shoulders', 'Triceps'], 'UPPER BODY'),
    ('m-fly', 'Chest Fly', ['Chest'], 'UPPER BODY'),
    ('m-row', 'Seated Row', ['Back', 'Biceps'], 'UPPER BODY'),
    ('m-squat', 'Goblet Squat', ['Quads', 'Glutes'], 'LOWER BODY'),
    ('m-dead', 'Romanian Deadlift', ['Hamstrings', 'Glutes'], 'LOWER BODY'),
    ('m-tri', 'Triceps Extension', ['Triceps'], 'UPPER BODY'),
    # The two-block workout shown by -demoBuilderSample also uses these catalog entries.
    ('m-calf', 'Calf Raise', ['Calves'], 'LOWER BODY'),
    ('m-barbell-bench', 'Bar Bench Press', ['Chest', 'Triceps'], 'UPPER BODY'),
]


class State:
    def __init__(self):
        self.lock = threading.Lock()
        self.reset()

    def reset(self):
        self.settings = {}        # profile -> stored settings
        self.updated = {}         # profile -> ISO time
        self.modes = {'settings': 'ok', 'put': 'ok', 'login': 'write'}
        self.puts = []            # every PUT body received, with its answer's status


STATE = State()


def today():
    return datetime.date.today()


def iso_now():
    return datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z')


def day_type(kind):
    return next((d for d in DAY_TYPES if d['type'] == kind), {'type': kind, 'label': kind.title(), 'muscleGroups': []})


def preset(kind):
    return next((list(x['rotation']) for x in SPLITS if x['type'] == kind), None)


def ago_words(date):
    """2.1's wording for how long ago a day was: 'yesterday', '3 days ago'."""
    days = (today() - datetime.date.fromisoformat(date)).days
    return 'yesterday' if days == 1 else '%d days ago' % days


def names(kinds, dates=None):
    words = ['%s (%s)' % (day_type(k)['label'].lower(), ago_words(dates[k])) if dates else day_type(k)['label'].lower() for k in kinds]
    return ' and '.join(words) if len(words) <= 2 else ', '.join(words[:-1]) + ' and ' + words[-1]


def next_day(rotation):
    """2.1's rule on the synthetic history: the day done longest ago (none in 14 days counts as oldest), with its reason."""
    kinds = list(dict.fromkeys(rotation))
    if not kinds:
        return None
    with_core = any(set(day_type(k)['muscleGroups']) <= set(CORE) for k in kinds)
    last = {k: None for k in kinds}
    for ago, primaries in HISTORY:
        counted = [g for g in primaries if with_core or g not in CORE]
        if not counted:
            continue
        shares = {k: sum(g in day_type(k)['muscleGroups'] for g in counted) / len(counted) for k in kinds}
        top = max(shares.values())
        date = (today() - datetime.timedelta(days=ago)).isoformat()
        for k in kinds:
            if top > 0 and (shares[k] >= 0.3 or shares[k] == top) and (last[k] is None or date > last[k]):
                last[k] = date
    pick = min(kinds, key=lambda k: (last[k] is not None, last[k] or '', kinds.index(k)))
    label, never = day_type(pick)['label'], [k for k in kinds if last[k] is None]
    if len(kinds) == 1:
        reason = '%s is next: it is the only day in this split.' % label
    elif last[pick] is None and len(never) == len(kinds):
        reason = '%s is next: no workout of the last 14 days matched %s, so the rotation starts at its first day.' % (label, names(kinds))
    elif last[pick] is None and len(never) == 1:
        reason = '%s is next: it has no workout in the last 14 days.' % label
    elif last[pick] is None:
        reason = '%s is next: %s have no workout in the last 14 days, and %s comes first in the rotation.' % (label, names(never), label.lower())
    else:
        tied = [k for k in kinds if last[k] == last[pick]]
        if len(tied) > 1:
            reason = '%s is next: %s were last done together %s, and %s comes first in the rotation.' % (label, names(tied), ago_words(last[pick]), label.lower())
        else:
            reason = '%s is next: it was last done %s, longer ago than %s.' % (label, ago_words(last[pick]), names([k for k in kinds if k not in tied], last))
    return dict(day_type(pick), reason=reason, lastDone=last)


def answer_for(profile, date=None):
    settings = copy.deepcopy(STATE.settings.get(profile, DEFAULTS))
    if settings['goal'] == 'tonal':
        goal, goal_source = TONAL_GOAL_VALUE, 'tonal'
    else:
        goal, goal_source = settings['goal'], 'settings'
    if settings['length']['source'] == 'tonal':
        (low, high), length_source = TONAL_MINUTES, 'tonal'
    else:
        low, high, length_source = settings['length']['minMinutes'], settings['length']['maxMinutes'], 'settings'
    if settings['length']['minMinutes'] is None:   # 2.1's shown(): a length without stored minutes shows these
        settings['length'] = dict(settings['length'], minMinutes=low, maxMinutes=high)
    return {
        'profile': profile,
        'settings': settings,
        'effective': {'date': date or today().isoformat(), 'goal': goal, 'goalSource': goal_source, 'tonalGoal': TONAL_GOAL,
                      'minMinutes': low, 'maxMinutes': high, 'lengthSource': length_source,
                      'blockSetup': settings['blockSetup'], 'nextDay': next_day(settings['split']['rotation'])},
        'options': {'splits': SPLITS, 'dayTypes': DAY_TYPES, 'goals': GOALS, 'blockSetups': SETUPS, 'minutes': MINUTES},
        'updatedAt': STATE.updated.get(profile),
    }


class Refused(Exception):
    def __init__(self, status, message):
        super().__init__(message)
        self.status, self.message = status, message


def whole(value):
    return type(value) is int and MINUTES['min'] <= value <= MINUTES['max']


def merge(current, body):
    """2.1's PUT: {"settings": {some of split, goal, length, blockSetup}} on top of the current settings, refused
    (400) with 2.1's words at the first problem. Returns the settings to store."""
    if not isinstance(body, dict) or set(body) != {'settings'}:
        raise Refused(400, 'Send {"settings": {...}} with some of: %s' % ', '.join(SETTINGS_KEYS))
    given, out = body['settings'], copy.deepcopy(current)
    if not isinstance(given, dict):
        raise Refused(400, 'settings must be an object with some of: %s' % ', '.join(SETTINGS_KEYS))
    for where, fields, allowed in (('settings', given, SETTINGS_KEYS),
                                   ('settings.split', given.get('split') if isinstance(given.get('split'), dict) else {}, ('type', 'rotation')),
                                   ('settings.length', given.get('length') if isinstance(given.get('length'), dict) else {}, ('source', 'minMinutes', 'maxMinutes'))):
        extra = sorted(str(k) for k in fields if k not in allowed)
        if extra:
            raise Refused(400, '%s.%s: unknown field (allowed: %s)' % (where, extra[0], ', '.join(allowed)))
    if 'split' in given:
        split = given['split']
        if not isinstance(split, dict):
            raise Refused(400, 'settings.split must be an object: {"type": ..., "rotation": [...]}')
        kind, rotation = split.get('type'), split.get('rotation')
        if preset(kind) is None:
            raise Refused(400, 'settings.split.type must be one of %s' % ', '.join(x['type'] for x in SPLITS))
        if rotation is not None and not isinstance(rotation, list):
            raise Refused(400, 'settings.split.rotation must be a list of day types')
        known = [d['type'] for d in DAY_TYPES]
        if kind == 'custom':
            if rotation is None:
                raise Refused(400, 'settings.split.rotation is required for a custom split (1 to %d day types)' % MAX_ROTATION)
            if not 1 <= len(rotation) <= MAX_ROTATION or not all(isinstance(r, str) and r in known for r in rotation):
                raise Refused(400, 'settings.split.rotation needs 1 to %d day types from: %s' % (MAX_ROTATION, ', '.join(known)))
            twice = next((r for i, r in enumerate(rotation) if r in rotation[:i]), None)
            if twice:
                raise Refused(400, 'settings.split.rotation lists "%s" twice; each day type may appear once (the next day '
                                   'is always the one done longest ago)' % twice)
            out['split'] = {'type': 'custom', 'rotation': list(rotation)}
        else:
            if rotation is not None and rotation != preset(kind):
                if kind == 'auto':
                    raise Refused(400, 'settings.split.rotation must be empty for auto')
                raise Refused(400, 'settings.split.rotation of %s is always %s; use type "custom" for another rotation'
                                   % (kind, ', '.join(preset(kind))))
            out['split'] = {'type': kind, 'rotation': preset(kind)}
    if 'goal' in given:
        if given['goal'] not in [g['value'] for g in GOALS]:
            raise Refused(400, 'settings.goal must be one of %s' % ', '.join(g['value'] for g in GOALS))
        out['goal'] = given['goal']
    if 'length' in given:
        length = given['length']
        if not isinstance(length, dict):
            raise Refused(400, 'settings.length must be an object: {"source": ..., "minMinutes": ..., "maxMinutes": ...}')
        source, low, high = length.get('source'), length.get('minMinutes'), length.get('maxMinutes')
        if source not in ('tonal', 'custom'):
            raise Refused(400, 'settings.length.source must be tonal or custom')
        for name, value in (('minMinutes', low), ('maxMinutes', high)):
            if value is not None and not whole(value):
                raise Refused(400, 'settings.length.%s must be a whole number of minutes, %d to %d' % (name, MINUTES['min'], MINUTES['max']))
        if (low is None) != (high is None):
            raise Refused(400, 'settings.length needs both minMinutes and maxMinutes, or neither')
        if low is None:
            low, high = out['length']['minMinutes'], out['length']['maxMinutes']
        if source == 'custom' and low is None:
            raise Refused(400, 'settings.length needs minMinutes and maxMinutes for a custom length')
        if low is not None and low > high:
            raise Refused(400, 'settings.length.minMinutes must not be more than maxMinutes')
        out['length'] = {'source': source, 'minMinutes': low, 'maxMinutes': high}
    if 'blockSetup' in given:
        if given['blockSetup'] not in [b['value'] for b in SETUPS]:
            raise Refused(400, 'settings.blockSetup must be one of %s' % ', '.join(b['value'] for b in SETUPS))
        out['blockSetup'] = given['blockSetup']
    return out


# ---- the rest of /v1, synthetic

def me():
    write = STATE.modes['login'] == 'write'
    return {'user': {'name': 'Alex', 'profile': 'alex', 'via': 'stub'},
            'profiles': [{'key': 'alex', 'name': 'Alex', 'nativeUserId': '00000000-0000-4000-8000-000000000001', 'color': None,
                          'canWrite': write},
                         {'key': 'sam', 'name': 'Sam', 'nativeUserId': '00000000-0000-4000-8000-000000000002', 'color': None,
                          'canWrite': False}],
            'version': 1, 'apiVersion': 2}


def monday(day):
    return day - datetime.timedelta(days=day.weekday())


def summary():
    t = today()
    weeks = []
    for i in range(25, -1, -1):
        start = monday(t) - datetime.timedelta(weeks=i)
        volume = 52000 + (i * 7919) % 31000
        weeks.append({'start': start.isoformat(), 'volume': volume, 'workouts': 4 + i % 3, 'minutes': 180 + i % 5 * 20})
    days = []
    for i in range(34, -7, -1):
        day = t - datetime.timedelta(days=i)
        lifted = (i % 7) in (1, 2, 4, 5)
        days.append({'date': day.isoformat(), 'volume': 12000 + (i * 389) % 7000 if lifted and i >= 0 else 0,
                     'workouts': 1 if lifted and i >= 0 else 0, 'future': i < 0})
    this_week = sum(d['volume'] for d in days if d['date'] >= monday(t).isoformat() and not d['future'])
    return {'dashboard': {'weeks': weeks, 'days': days,
                          'trend': [dict(w, power=40 + n % 9) for n, w in enumerate(weeks)],
                          'lifts': [{'movementId': m[0], 'name': m[1], 'current': 60 + n * 12, 'best': 75 + n * 12, 'sessions': 30 - n,
                                     'series': [50 + n * 10 + k for k in range(0, 14, 2)]} for n, m in enumerate(MOVEMENTS[:4])],
                          'bests': {'days': 60, 'count': 2, 'items': [
                              {'movementId': 'm-bench', 'name': 'Bench Press', 'before': 92, 'after': 98, 'gain': 6, 'date': t.isoformat()},
                              {'movementId': 'm-row', 'name': 'Seated Row', 'before': 70, 'after': 74, 'gain': 4, 'date': t.isoformat()}]},
                          'mix': [{'label': 'Upper body', 'workouts': 40, 'volume': 500000}],
                          'recent': [],
                          'summary': {'thisWeekVolume': this_week, 'lastWeekVolume': 61000, 'bestWeekVolume': 83000,
                                      'avgWorkoutsPerWeek': 4.5, 'activeDays30': 17, 'totalWorkouts': 412, 'totalVolume': 4100000,
                                      'avgWeekVolume12': 64000}},
            'streak': {'currentWeeks': 12, 'maxWeeks': 20},
            'totals': {'volumeLb': 4100000, 'workouts': 412, 'durationSec': 1400000, 'avgWorkoutsPerWeek': 4.5, 'movements': len(MOVEMENTS)}}


def activities(query):
    t = datetime.datetime.combine(today(), datetime.time(17, 30), tzinfo=datetime.timezone.utc)
    titles = ['Pull Day', 'Push Day', 'Legs and Core', 'Upper Strength', 'Full Body Flow']
    items = []
    for n, title in enumerate(titles):
        start = t - datetime.timedelta(days=n + 1)
        items.append({'id': f'a{n + 1}', 'workoutId': f'w{n + 1}', 'title': title,
                      'start': start.isoformat().replace('+00:00', 'Z'),
                      'end': (start + datetime.timedelta(minutes=41)).isoformat().replace('+00:00', 'Z'),
                      'durationSec': 2460, 'volumeLb': 14000 - n * 900, 'reps': 180, 'workJ': 30000, 'workoutType': 'Custom',
                      'targetArea': 'UPPER BODY', 'hasSets': True})
    return {'total': len(items), 'offset': 0, 'limit': int((query.get('limit') or ['30'])[0]), 'items': items}


def daily_lift_id():
    return 'dl-' + today().isoformat()


def customs():
    return {'items': [
        {'workoutId': daily_lift_id(), 'title': 'Chest & Shoulders Push', 'durationSec': 1740, 'targetArea': 'UPPER BODY',
         'completed': False, 'lastCompletedAt': None, 'assetId': None, 'madeHere': False},
        {'workoutId': 'c-legs', 'title': 'Leg Day', 'durationSec': 2330, 'targetArea': 'LOWER BODY', 'completed': True,
         'lastCompletedAt': (today() - datetime.timedelta(days=3)).isoformat() + 'T18:57:08.844Z', 'assetId': None, 'madeHere': True}]}


def custom_detail(workout_id):
    if workout_id != daily_lift_id():
        raise Refused(404, 'No such workout')
    def item(movement, reps):
        return {'movementId': movement, 'name': next(m[1] for m in MOVEMENTS if m[0] == movement), 'reps': reps, 'seconds': None,
                'restSec': 45, 'warmUp': False, 'eccentric': False, 'chains': False, 'burnout': False, 'spotter': False, 'dropSet': False}
    return {'workoutId': workout_id, 'title': 'Chest & Shoulders Push', 'description': 'Planned by the local model (stub).',
            'durationSec': 1740, 'targetArea': 'UPPER BODY', 'madeHere': False,
            'blocks': [{'number': 1, 'rounds': 3, 'items': [item('m-bench', 8), item('m-fly', 10)]},
                       {'number': 2, 'rounds': 3, 'items': [item('m-press', 8), item('m-tri', 12)]}]}


def catalog():
    return {'items': [{'id': m[0], 'name': m[1], 'shortName': m[1], 'muscleGroups': m[2], 'bodyRegion': m[3], 'family': None,
                       'onMachine': True, 'countReps': True, 'twoSided': False, 'imageAssetId': None,
                       'accessory': 'Bar' if m[0] == 'm-barbell-bench' else 'Handles'}
                      for m in MOVEMENTS]}


def daily_lift_list(query):
    t = today()
    start = (query.get('from') or [(t - datetime.timedelta(days=1)).isoformat()])[0]
    end = (query.get('to') or [(t + datetime.timedelta(days=14)).isoformat()])[0]
    items = [{'date': t.isoformat(), 'workoutId': daily_lift_id(), 'title': 'Chest & Shoulders Push', 'durationSec': 1740,
              'live': True, 'modelMade': True, 'assignedAt': iso_now(), 'requestedBy': 'daily-lift-planner',
              'provenance': {'source': 'stub', 'model': 'local model'}, 'status': 'planned', 'activityId': None}]
    items = [i for i in items if start <= i['date'] <= end]
    return {'from': start, 'to': end, 'today': t.isoformat(), 'timeZone': 'America/Winnipeg', 'calendarSource': 'backend',
            'items': items, 'provenance': {}}


def preferences():
    return {'level': 'intermediate', 'primaryGoal': {'goalId': 'g-muscle', 'name': TONAL_GOAL}, 'goals': [],
            'workoutsPerWeek': 5, 'durationMinSec': TONAL_MINUTES[0] * 60, 'durationMaxSec': TONAL_MINUTES[1] * 60, 'provenance': {}}


class Handler(BaseHTTPRequestHandler):
    server_version = 'daily-lift-stub/1'

    def log_message(self, fmt, *args):
        sys.stdout.write('%s %s\n' % (datetime.datetime.now().strftime('%H:%M:%S'), fmt % args))
        sys.stdout.flush()

    def reply(self, status, body=None):
        data = b'' if body is None else json.dumps(body).encode()
        self.send_response(status)
        if body is not None:
            self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        length = int(self.headers.get('Content-Length') or 0)
        raw = self.rfile.read(length) if length else b''
        try:
            return json.loads(raw or b'null'), raw
        except ValueError:
            return Ellipsis, raw

    def do_GET(self):
        self.handle_any('GET')

    def do_PUT(self):
        self.handle_any('PUT')

    def do_POST(self):
        self.handle_any('POST')

    def do_DELETE(self):
        self.handle_any('DELETE')

    def handle_any(self, method):
        parts = urlsplit(self.path)
        path, query = parts.path, parse_qs(parts.query)
        try:
            with STATE.lock:
                status, body = self.route(method, path, query)
        except Refused as refused:
            status, body = refused.status, {'error': refused.message}
        self.reply(status, body)

    def route(self, method, path, query):
        if path.startswith('/_stub/'):
            return self.admin(method, path)
        if method == 'GET' and path == '/v1/health':
            return 200, {'ok': True, 'version': 1, 'backend': True, 'apiVersion': 2}
        if method == 'GET' and path == '/v1/me':
            return 200, me()
        if method == 'GET' and path == '/v1/movements':
            return 200, catalog()
        if path.startswith('/v1/assets/'):
            raise Refused(404, 'No pictures in the stub')
        m = re.fullmatch(r'/v1/profiles/([a-z]+)(/.*)?', path)
        if not m or m.group(1) not in PROFILES:
            raise Refused(404, 'Unknown path')
        profile, rest = m.group(1), m.group(2) or ''
        if method == 'GET' and rest == '/summary':
            return 200, summary()
        if method == 'GET' and rest == '/activities':
            return 200, activities(query)
        if method == 'GET' and rest == '/custom-workouts':
            return 200, customs()
        mm = re.fullmatch(r'/custom-workouts/([A-Za-z0-9_-]+)', rest)
        if method == 'GET' and mm:
            return 200, custom_detail(mm.group(1))
        if method == 'GET' and rest == '/movements':
            return 200, {'items': []}
        if method == 'GET' and rest == '/preferences':
            return 200, preferences()
        modes = STATE.modes
        if method == 'GET' and rest == '/daily-lift':
            if modes['settings'] == 'none':
                raise Refused(404, 'Unknown path')
            return 200, daily_lift_list(query)
        if rest == '/daily-lift/settings' and method in ('GET', 'PUT'):
            if modes['settings'] in ('old', 'none'):
                raise Refused(404, 'Unknown path')
            if method == 'GET':
                date = (query.get('date') or [None])[0]
                if date is not None and not re.fullmatch(r'\d{4}-\d{2}-\d{2}', date):
                    raise Refused(400, 'date must be YYYY-MM-DD')
                return 200, answer_for(profile, date)
            body, raw = self.body()
            record = {'at': iso_now(), 'profile': profile, 'contentType': self.headers.get('Content-Type'),
                      'body': body if body is not Ellipsis else raw.decode('utf-8', 'replace')}
            try:
                if modes['put'] in ('400', '403', '404', '429'):
                    forced = {'400': 'The server refused these settings (stub: every PUT answers 400)',
                              '403': 'You cannot change this profile',
                              '404': 'Unknown path',
                              '429': 'Settings change limit reached for this profile today (%d)' % SETTINGS_CAP}[modes['put']]
                    raise Refused(int(modes['put']), forced)
                if modes['login'] == 'readonly' or profile != 'alex':
                    raise Refused(403, 'You cannot change this profile')
                if body is Ellipsis:
                    raise Refused(400, 'The body is not JSON')
                if (self.headers.get('Content-Type') or '').split(';')[0].strip() != 'application/json':
                    raise Refused(415, 'Send application/json')
                current = STATE.settings.get(profile, DEFAULTS)
                new = merge(current, body)
                record['status'] = 200
                if new != current:   # the same settings again change nothing, not even updatedAt
                    STATE.settings[profile] = new
                    STATE.updated[profile] = iso_now()
                return 200, answer_for(profile)
            except Refused as refused:
                record['status'] = refused.status
                record['error'] = refused.message
                raise
            finally:
                STATE.puts.append(record)
        raise Refused(404, 'Unknown path')

    def admin(self, method, path):
        if method == 'GET' and path == '/_stub/state':
            return 200, {'modes': STATE.modes, 'settings': STATE.settings, 'updatedAt': STATE.updated, 'puts': STATE.puts}
        if method == 'POST' and path == '/_stub/reset':
            STATE.reset()
            return 200, {'ok': True}
        if method == 'POST' and path == '/_stub/mode':
            body, _ = self.body()
            if not isinstance(body, dict):
                raise Refused(400, 'Send {"settings"?, "put"?, "login"?}')
            allowed = {'settings': ('ok', 'old', 'none'), 'put': ('ok', '400', '403', '404', '429'), 'login': ('write', 'readonly')}
            for key, value in body.items():
                value = str(value)
                if key not in allowed or value not in allowed[key]:
                    raise Refused(400, f'{key}: one of {allowed.get(key)}')
                STATE.modes[key] = value
            return 200, {'modes': STATE.modes}
        raise Refused(404, 'Unknown stub path')


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('--port', type=int, required=True)
    args = parser.parse_args()
    server = ThreadingHTTPServer(('127.0.0.1', args.port), Handler)
    print(f'daily-lift stub on http://127.0.0.1:{args.port}', flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == '__main__':
    main()
