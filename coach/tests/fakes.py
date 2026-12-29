"""A synthetic companion API for the tests. Every name, id and number here is made up.

FakeCompanion serves the companion's /v1 routes on 127.0.0.1 (a free port) in one of two modes:
  'v2'  every route the MCP server reads (status, readiness, preferences, Daily Lift, the plan dry run) and the
        normalised `units` objects on recorded sets
  'v1'  only the routes and fields of the first companion version; the others answer 404 "Unknown path"

Test hooks: `token` (require a bearer token), `fail` (route prefix -> (status, body) or a callable), `delay`
(seconds before answering), `requests` (what was asked: method, path, query, headers seen, body).

Companion 2.1 additions, off unless asked for: `arms` (movementId -> (armHeight, armAngle) as the catalog labels them,
"High", "Middle" or "Low"; any value turns on the armHeight/armAngle fields of catalog entries) and `settings`
(profile -> the GET /daily-lift/settings answer; the companion's own plan check then follows its
effective.blockSetup). use_settings() fills both with a typical 2.1 answer.
"""
import datetime as dt
import hashlib
import json
import os
import re
import tempfile
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

NS = uuid.NAMESPACE_URL
SYNTHETIC_TOKEN = 'synthetic-test-token-' + 'x' * 16
USER_NAME = 'Synthetic User'
PROFILE_LABELS = {'alpha': 'Profile Alpha', 'beta': 'Profile Beta'}


def sid(text):
    """A stable made-up id."""
    return str(uuid.uuid5(NS, 'urn:workout-mcp-test:' + text))


PLACEHOLDER = '00000000-0000-0000-0000-0000000000a1'
M = {letter: sid('movement-' + letter) for letter in 'ABCDEFG'}

# id -> catalog entry as companion v1 shapes it (v2 adds fields in catalog_entry())
CATALOG = {
    M['A']: dict(name='Movement A', shortName='Move A', muscleGroups=['Group A', 'Group B'], bodyRegion='Region A',
                 family='Family A', onMachine=True, countReps=True, twoSided=False, accessory='Accessory 1'),
    M['B']: dict(name='Movement B', shortName='Move B', muscleGroups=['Group C'], bodyRegion='Region A',
                 family='Family B', onMachine=True, countReps=True, twoSided=True, accessory='Accessory 1'),
    M['C']: dict(name='Movement C', shortName='Move C', muscleGroups=['Group D'], bodyRegion='Region B',
                 family='Family C', onMachine=True, countReps=False, twoSided=False, accessory='Accessory 2'),
    M['D']: dict(name='Movement D', shortName='Move D', muscleGroups=['Group A'], bodyRegion='Region B',
                 family='Family D', onMachine=False, countReps=True, twoSided=False, accessory=None),
    M['E']: dict(name='Movement E', shortName='Move E', muscleGroups=['Group B'], bodyRegion='Region A',
                 family='Family A', onMachine=True, countReps=True, twoSided=False, accessory='Accessory 1'),
    M['F']: dict(name='Movement F', shortName='Move F', muscleGroups=['Group C'], bodyRegion='Region B',
                 family='Family B', onMachine=True, countReps=True, twoSided=False, accessory='Accessory 2'),
    M['G']: dict(name='Movement G', shortName='Move G', muscleGroups=['Group A', 'Group D'],
                 bodyRegion='Region A', family='Family E', onMachine=True, countReps=True, twoSided=False,
                 accessory='Accessory Bar'),
    PLACEHOLDER: dict(name='Placeholder', shortName='Placeholder', muscleGroups=[], bodyRegion=None, family=None,
                      onMachine=True, countReps=True, twoSided=False, accessory=None),
}
# profile -> movementId -> (total sets, latest 1RM lb, best 1RM lb, days since last done)
STATS = {
    'alpha': {M['A']: (30, 100, 110, 1), M['B']: (12, 40, 44, 3), M['C']: (6, 0, 0, 5), M['D']: (5, None, None, 7),
              M['F']: (4, 0, 0, 40), M['G']: (10, 120, 125, 3)},
    'beta': {M['A']: (8, 60, 62, 2)},
}
WORKOUT_TYPES = ('Type A', 'Type B')
AREAS = ('Area A', 'Area B', 'Area C')


def today_utc():
    return dt.datetime.now(dt.timezone.utc).date()


def stamp(day, hour=12):
    return '%sT%02d:00:00.000Z' % (day.isoformat(), hour)


def build_activities(profile, count):
    """Newest first: activity i happens at noon UTC, 2i+1 days ago (never today, so 'today' is stable)."""
    rows = []
    for i in range(count):
        day = today_utc() - dt.timedelta(days=2 * i + 1)
        rows.append({'id': sid('%s-activity-%d' % (profile, i)), 'workoutId': sid('%s-workout-%d' % (profile, i)),
                     'title': 'Workout %d' % (i + 1), 'start': stamp(day), 'end': stamp(day, 13),
                     'durationSec': 1800 + 60 * i, 'volumeLb': 5000 + 100 * i, 'reps': 100 + i, 'workJ': 9000,
                     'workoutType': WORKOUT_TYPES[i % 2], 'targetArea': AREAS[i % 3], 'hasSets': True})
    return rows


def set_row(day, reps, weight, warm=False, seconds=None, **flags):
    out = {'round': 1, 'rounds': 3, 'reps': reps, 'repGoal': reps, 'weightLb': weight,
           'volumeLb': round(weight * reps) if weight is not None and reps is not None else None,
           'durationSec': seconds, 'oneRepMaxLb': None, 'warmUp': warm, 'dropSet': False, 'burnout': False,
           'spotter': False, 'eccentric': False, 'chains': False, 'start': stamp(day)}
    out.update(flags)
    return out


class FakeCompanion:
    def __init__(self, mode='v2', token=None, profiles=('alpha', 'beta'), writable=('alpha',), activities=12,
                 time_zone='UTC'):
        self.mode = mode
        self.token = token
        self.profiles = list(profiles)
        self.writable = set(writable)
        self.owner = 'alpha'             # None: a key that is nobody's own, such as the coach's
        self.time_zone = time_zone
        self.activities = {p: build_activities(p, activities if p == 'alpha' else 3) for p in self.profiles}
        self.fail = {}
        self.delay = 0.0
        self.delay_prefix = ''
        self.open_workout = {}           # profile -> True/False; a profile not listed reports null ("unavailable")
        self.server_errors = []
        self.coach_name = None
        self.features = None             # companion 2.2: /v1/status companion.dailyLiftFeatures (None: not listed)
        self.disabled_modes = {}         # movement id -> catalog disabledModes (v2)
        self.budget = {}
        self.budget_limit = 5
        self.assigned = {}               # (profile, date) -> assignment
        self.workouts = {}               # workoutId -> {'profile', 'plan'}
        self.requests = []
        self.arms = {}                   # companion 2.1: movementId -> (armHeight, armAngle) labels
        self.settings = None             # companion 2.1: profile -> settings answer (None: no settings route)
        self.lock = threading.Lock()
        self.httpd = ThreadingHTTPServer(('127.0.0.1', 0), self._handler())
        self.httpd.daemon_threads = True
        self.port = self.httpd.server_address[1]
        self.url = 'http://127.0.0.1:%d' % self.port
        self.thread = threading.Thread(target=self.httpd.serve_forever, kwargs={'poll_interval': 0.05}, daemon=True)

    def __enter__(self):
        self.thread.start()
        return self

    def __exit__(self, *exc):
        self.close()

    def start(self):
        self.thread.start()
        return self

    def close(self):
        self.httpd.shutdown()
        self.httpd.server_close()

    def use_settings(self, block_setup='same', goal='muscle', minutes=(30, 45), next_day=None, arms=None):
        """Turn on the 2.1 fields: arm positions for the catalog and a settings answer for every profile."""
        self.arms = dict(arms or {M['A']: ('Middle', 'Middle'), M['B']: ('Middle', 'Middle'), M['C']: ('Low', 'Low'),
                                  M['E']: ('Middle', 'Middle'), M['F']: ('High', 'High'), M['G']: ('Low', 'Low')})
        self.settings = {}
        for key in self.profiles:
            self.settings[key] = {
                'profile': key,
                'settings': {'split': {'type': 'auto', 'rotation': []}, 'goal': goal,
                             'length': {'source': 'custom', 'minMinutes': minutes[0], 'maxMinutes': minutes[1]},
                             'blockSetup': block_setup},
                'effective': {'date': today_utc().isoformat(), 'goal': goal, 'goalSource': 'settings',
                              'tonalGoal': 'Goal A', 'minMinutes': minutes[0], 'maxMinutes': minutes[1],
                              'lengthSource': 'settings', 'blockSetup': block_setup, 'nextDay': next_day},
                'options': {'minutes': {'min': 10, 'max': 120}}, 'updatedAt': None}
        return self

    def setup_errors(self, key, plan):
        """The companion's block setup rule, written independently of the package (shorter wording)."""
        rule = (((self.settings or {}).get(key) or {}).get('effective') or {}).get('blockSetup')
        if not self.arms or rule not in ('same', 'same_gear'):
            return []
        errors = []
        for number, block in enumerate(plan.get('blocks') or []):
            seen = set()
            for item in block.get('items') or []:
                info = CATALOG.get(item.get('movementId')) or {}
                arm = self.arms.get(item.get('movementId'), (None, None))
                seen.add((info.get('accessory'),) if rule == 'same_gear' else (info.get('accessory'),) + tuple(arm))
            if len(seen) > 1:
                errors.append('blocks[%d]: block setup "%s" means one gear and arm position per block, but this '
                              'block mixes setups' % (number, rule))
        return errors

    def count(self, prefix, method='GET'):
        with self.lock:
            return sum(1 for r in self.requests if r['method'] == method and r['path'].startswith(prefix))

    # ------------------------------------------------------------------------------------ data shapes
    def catalog_entry(self, movement_id):
        base = dict(CATALOG[movement_id], id=movement_id, imageAssetId=sid('image-' + movement_id))
        if self.mode == 'v2':
            base.update(alternating=False, bilateral=not base['twoSided'],
                        disabledModes=list(self.disabled_modes.get(movement_id, [])), offMachineAccessories=[],
                        secondsPerRep=4, hideReps=False, skillLevel=1, pushPull=None, inFreeLift=True,
                        hiddenInMovePicker=False, generic=movement_id == PLACEHOLDER, publishState='published',
                        bodyRegionKey='REGION', familyKey='FAMILY')
        if self.arms:
            height, angle = self.arms.get(movement_id, (None, None))
            base.update(armHeight=height.lower() if height else None, armAngle=angle.lower() if angle else None)
        return base

    def stat_entry(self, profile, movement_id):
        sets, latest, best, ago = STATS[profile][movement_id]
        info = CATALOG[movement_id]
        last = today_utc() - dt.timedelta(days=ago)
        out = {'movementId': movement_id, 'name': info['name'], 'muscleGroups': info['muscleGroups'],
               'bodyRegion': info['bodyRegion'], 'onMachine': info['onMachine'],
               'imageAssetId': sid('image-' + movement_id), 'totalSets': sets, 'lastPerformed': stamp(last, 18),
               'best1RMLb': best, 'best1RMDate': stamp(last, 18) if best else None, 'latest1RMLb': latest,
               'bestBlockVolumeLb': 1500, 'bestPowerW': 300}
        if self.mode == 'v2':
            out.update(accessory=info['accessory'], twoSided=info['twoSided'], alternating=False,
                       countReps=info['countReps'])
        return out

    def units(self, movement_id, weight, sides=None):
        info = CATALOG[movement_id]
        bar = info['accessory'] == 'Accessory Bar'
        return {'perMotorLb': weight, 'displayedLb': None if weight is None else (weight * 2 if bar else weight),
                'volumeLb': None, 'weightBasis': 'per-motor' if info['onMachine'] else 'off-machine',
                'repsPerSide': sides}

    def activity_detail(self, profile, row):
        day = dt.date.fromisoformat(row['start'][:10])
        groups = []
        plan = [(M['A'], [set_row(day, 10, 20, warm=True), set_row(day, 10, 50), set_row(day, 8, 55)]),
                (M['B'], [set_row(day, 12, 20), set_row(day, 12, 22, dropSet=True)]),
                (M['G'], [set_row(day, 6, 60)]),
                (M['C'], [set_row(day, None, 30, seconds=45)])]
        for block, (movement_id, sets) in enumerate(plan, 1):
            info = CATALOG[movement_id]
            group = {'movementId': movement_id, 'name': info['name'], 'block': block, 'volumeLb': 1000 + block,
                     'reps': sum(s['reps'] or 0 for s in sets), 'avgWeightLb': 40,
                     'topWeightLb': max(s['weightLb'] for s in sets if not s['warmUp']), 'offMachine': False,
                     'sets': sets}
            if self.mode == 'v2':
                for item in sets:
                    sides = [item['reps'] // 2, item['reps'] - item['reps'] // 2] if info['twoSided'] else None
                    item['units'] = self.units(movement_id, item['weightLb'], sides)
                group['units'] = {'weightBasis': 'per-motor', 'accessory': info['accessory'],
                                  'twoSided': info['twoSided'], 'topPerMotorLb': None, 'topDisplayedLb': None,
                                  'volumeLb': group['volumeLb']}
            groups.append(group)
        out = dict(row, calories=321, heartRate=None, movements=groups)
        if self.mode == 'v2':
            out.update(source='home', heartRateSummary=None,
                       provenance={'dataSource': 'native-saved-local-recording', 'frozen': False, 'estimated': False})
        return out

    def movement_detail(self, profile, movement_id, limit):
        sessions = []
        for i in range(min(limit, 3)):
            day = today_utc() - dt.timedelta(days=3 + 7 * i)
            sets = [set_row(day, 10, 40 - i), set_row(day, 10, 45 - i), set_row(day, 10, 15, warm=True)]
            if self.mode == 'v2':
                for item in sets:
                    item['units'] = self.units(movement_id, item['weightLb'])
            session = {'date': stamp(day), 'topWeightLb': 45 - i, 'reps': 30, 'volumeLb': 1100 - i, 'sets': sets}
            if self.mode == 'v2':
                session.update(source='home', units={'weightBasis': 'per-motor', 'topPerMotorLb': 45 - i,
                                                      'topDisplayedLb': 45 - i, 'volumeLb': 1100 - i})
            sessions.append(session)
        movement = self.catalog_entry(movement_id) if movement_id in CATALOG else None
        out = {'stat': self.stat_entry(profile, movement_id), 'movement': movement, 'sessions': sessions}
        if self.mode == 'v2':
            out['provenance'] = {'stat': {}, 'sessions': {}}
        return out

    def plan_id(self, profile, date, plan):
        digest = hashlib.sha256(json.dumps(plan, sort_keys=True).encode('utf-8')).hexdigest()
        return sid('daily-%s-%s-%s' % (profile, date, digest))

    def plan_summary(self, plan):
        working = sum(b.get('rounds', 1) * len(b['items']) for b in plan['blocks'])
        return {'workingSets': working, 'totalSets': working, 'movements': 1, 'estimatedDurationSec': 600,
                'estimatedMin': 10}

    # ------------------------------------------------------------------------------------ routing
    def route(self, method, path, query, body, auth=None, headers=None):
        if self.token is not None and auth != 'Bearer ' + self.token:
            return 401, {'error': 'A valid token is required'}
        for prefix, answer in self.fail.items():
            if path.startswith(prefix):
                return answer(method, path) if callable(answer) else answer
        if method == 'GET' and path == '/v1/health':
            out = {'ok': True, 'version': 1, 'backend': True}
            if self.mode == 'v2':
                out['apiVersion'] = 2
            return 200, out
        if method == 'GET' and path == '/v1/me':
            out = {'user': {'name': USER_NAME, 'profile': self.owner}, 'version': 1,
                   'profiles': [{'key': p, 'name': PROFILE_LABELS.get(p, p), 'nativeUserId': sid('native-' + p),
                                 'color': '#123456', 'canWrite': p in self.writable} for p in self.profiles]}
            if self.mode == 'v2':
                out['apiVersion'] = 2
            if self.coach_name:
                out['coach'] = {'name': self.coach_name, 'path': '/coach'}
            return 200, out
        if method == 'GET' and path == '/v1/status' and self.mode == 'v2':
            companion = {'version': '2.0.0', 'identityModes': ['token'], 'you': {'name': USER_NAME, 'via': 'token'}}
            if self.features is not None:
                companion.update(version='2.2.0', dailyLiftFeatures=list(self.features))
            return 200, {'ok': True, 'apiVersion': 2,
                         'companion': companion,
                         'backend': {'reachable': True, 'status': 204, 'dailyLiftRoutes': True},
                         'calendar': {'date': today_utc().isoformat(), 'timeZone': self.time_zone,
                                      'source': 'backend'},
                         'profiles': [self.status_entry(p) for p in self.profiles],
                         'tookMs': 1.0}
        if method == 'GET' and path == '/v1/movements':
            out = {'items': sorted((self.catalog_entry(m) for m in CATALOG), key=lambda m: m['name'])}
            if self.mode == 'v2':
                out['provenance'] = {}
            return 200, out
        m = re.fullmatch(r'/v1/profiles/([A-Za-z0-9_-]{1,128})(/.*)?', path)
        if not m:
            return 404, {'error': 'Unknown path'}
        key, rest = m.group(1), m.group(2) or ''
        if key not in self.profiles:
            return 404, {'error': 'No such profile'}
        dry_run = method == 'POST' and re.fullmatch(r'/daily-lift/[0-9-]{10}/validate', rest) and self.mode == 'v2'
        if method in ('POST', 'PUT', 'DELETE') and not dry_run and key not in self.writable:
            return 403, {'error': 'You cannot change this profile'}
        if method == 'GET' and rest == '/summary':
            out = {'dashboard': {}, 'streak': {'currentWeeks': 3, 'maxWeeks': 9},
                   'totals': {'volumeLb': 123456, 'workouts': 150, 'durationSec': 360000, 'avgWorkoutsPerWeek': 2.5,
                              'movements': 40}}
            if self.mode == 'v2':
                out['provenance'] = {'totals': {}, 'streak': {'dataSource': 'local-streak', 'frozen': False,
                                                              'estimated': False}}
            return 200, out
        if method == 'GET' and rest == '/activities':
            limit = int(query.get('limit', ['30'])[0])
            offset = int(query.get('offset', ['0'])[0])
            if not 1 <= limit <= 100:
                return 400, {'error': 'limit must be 1..100'}
            rows = self.activities[key]
            items = [dict(r) for r in rows[offset:offset + limit]]
            if self.mode == 'v2':
                for item in items:
                    item['source'] = 'home'
            return 200, {'total': len(rows), 'offset': offset, 'limit': limit, 'items': items}
        mm = re.fullmatch(r'/activities/([A-Za-z0-9_-]{1,128})', rest)
        if method == 'GET' and mm:
            row = next((r for r in self.activities[key] if r['id'] == mm.group(1)), None)
            if row is None:
                return 404, {'error': 'Backend: no such workout'}
            return 200, self.activity_detail(key, row)
        if method == 'GET' and rest == '/movements':
            return 200, {'items': [self.stat_entry(key, mid) for mid in STATS.get(key, {})]}
        mm = re.fullmatch(r'/movements/([A-Za-z0-9_-]{1,128})', rest)
        if method == 'GET' and mm:
            if mm.group(1) not in STATS.get(key, {}):
                return 404, {'error': 'Backend: no statistics for this movement'}
            return 200, self.movement_detail(key, mm.group(1), int(query.get('limit', ['30'])[0]))
        if self.mode != 'v2':
            return 404, {'error': 'Unknown path'}
        if method == 'GET' and rest == '/readiness':
            return 200, {'muscles': [{'muscle': 'Group A', 'readiness': 62}, {'muscle': 'Group B', 'readiness': 88},
                                     {'muscle': 'Group C', 'readiness': 100}, {'muscle': 'Group D', 'readiness': 45}],
                         'scale': '0-100, 100 = fully recovered', 'basis': 'estimated', 'workoutsInWindow': 4,
                         'window': {'hours': 96.0, 'source': 'backend'}, 'frozenAt': None,
                         'provenance': {'dataSource': 'local-readiness-estimated-from-workouts',
                                        'readinessWorkouts': '4', 'frozen': False, 'estimated': True}}
        if method == 'GET' and rest == '/preferences':
            return 200, {'level': 'Level B', 'primaryGoal': {'goalId': 'g1', 'name': 'Goal A'},
                         'goals': [{'goalId': 'g1', 'name': 'Goal A', 'tier': 1},
                                   {'goalId': 'g2', 'name': 'Goal B', 'tier': 2}],
                         'workoutsPerWeek': 4, 'durationMinSec': 1800, 'durationMaxSec': 3600, 'provenance': {}}
        if method == 'POST' and rest == '/custom-workouts':
            made = sid('custom-%d' % len(self.workouts))
            self.workouts[made] = {'profile': key, 'plan': body}
            return 201, {'workoutId': made, 'title': body['title'], 'durationSec': body.get('durationSec'), 'sets': 9}
        mm = re.fullmatch(r'/custom-workouts/([A-Za-z0-9_-]{1,128})', rest)
        if method == 'GET' and mm:
            entry = self.workouts.get(mm.group(1))
            if entry is None or entry['profile'] != key:
                return 404, {'error': 'Not a custom workout'}
            plan = entry['plan']
            blocks = [{'number': n, 'rounds': b.get('rounds', 1),
                       'items': [dict(movementId=i['movementId'], name=CATALOG[i['movementId']]['name'],
                                      reps=i.get('reps'), seconds=i.get('seconds'), restSec=i.get('restSec', 30),
                                      # companion 2.2: a flag is on when any set has it; warmUpSet / lastSet say where
                                      warmUp=i.get('warmUpSet') is True, eccentric=i.get('eccentric') is True,
                                      chains=i.get('chains') is True, burnout=i.get('lastSet') == 'burnout',
                                      spotter=i.get('spotter') is True, dropSet=i.get('lastSet') == 'dropSet',
                                      warmUpSet=i.get('warmUpSet') is True,
                                      lastSet=i.get('lastSet') if i.get('lastSet') in ('burnout', 'dropSet') else None)
                                 for i in b['items']]}
                      for n, b in enumerate(plan['blocks'], 1)]
            return 200, {'workoutId': mm.group(1), 'title': plan['title'], 'description': plan.get('description'),
                         'durationSec': 600, 'targetArea': 'Area A', 'blocks': blocks, 'madeHere': True}
        if method == 'GET' and rest == '/daily-lift/settings' and self.settings is not None:
            answer = json.loads(json.dumps(self.settings[key]))
            if query.get('date'):
                answer['effective']['date'] = query['date'][0]
            return 200, answer
        if method == 'GET' and rest == '/daily-lift':
            start, end = query.get('from', [''])[0], query.get('to', [''])[0]
            items = [dict(v) for (p, d), v in sorted(self.assigned.items()) if p == key and start <= d <= end]
            return 200, {'from': start, 'to': end, 'today': today_utc().isoformat(), 'timeZone': self.time_zone,
                         'calendarSource': 'backend', 'items': items, 'provenance': {'dataSource': 'local-daily-lift'}}
        mm = re.fullmatch(r'/daily-lift/([0-9]{4}-[0-9]{2}-[0-9]{2})(/validate)?', rest)
        if mm and mm.group(2) and method == 'POST':
            plan = {k: v for k, v in (body or {}).items() if k != 'provenance'}
            errors = list(self.server_errors) + self.setup_errors(key, plan)
            return 200, {'ok': not errors, 'errors': errors, 'summary': None if errors else self.plan_summary(plan),
                         'workoutId': self.plan_id(key, mm.group(1), plan), 'revision': 1, 'sameAsEarlier': False,
                         'today': today_utc().isoformat(), 'calendarSource': 'backend', 'dailyLiftRoutes': True}
        if mm and not mm.group(2) and method in ('POST', 'PUT', 'DELETE'):
            date = mm.group(1)
            if method == 'POST' and (headers or {}).get('If-None-Match') == '*':
                current = self.assigned.get((key, date))
                plan = {k: v for k, v in (body or {}).items() if k != 'provenance'}
                if current and current['workoutId'] != self.plan_id(key, date, plan):
                    return 412, {'error': 'That date already has a Daily Lift; nothing was changed (clear it first)'}
            used = self.budget.get((key, today_utc()), 0)
            if used >= self.budget_limit:
                return 429, {'error': 'Write limit reached for this profile today (%d)' % self.budget_limit}
            self.budget[(key, today_utc())] = used + 1
            status, payload = self.daily_write(method, key, date, body)
            if 400 <= status < 500:                       # refused: nothing changed, so it costs nothing
                self.budget[(key, today_utc())] -= 1
            return status, payload
        return 404, {'error': 'Unknown path'}

    def status_entry(self, key):
        known = isinstance(self.open_workout.get(key), bool)
        used = self.budget.get((key, today_utc()), 0)
        return {'key': key, 'openWorkout': self.open_workout[key] if known else None,
                'openWorkoutSource': 'backend' if known else 'unavailable', 'dailyLift': None,
                'writeBudget': {'date': today_utc().isoformat(), 'limit': self.budget_limit, 'used': used,
                                'remaining': max(0, self.budget_limit - used)}}

    def daily_write(self, method, key, date, body):
        if self.open_workout.get(key):
            return 409, {'error': 'Backend: a workout of that day is in progress'}
        if method == 'DELETE':
            if self.assigned.pop((key, date), None) is None:
                return 404, {'error': 'Backend: nothing assigned'}
            return 204, None
        if method == 'PUT':                           # assign an existing workout of this profile
            wid = (body or {}).get('workoutId')
            known = self.workouts.get(wid)
            if not known or known.get('profile') != key:
                return 404, {'error': 'Backend: no such workout'}
            self.assigned[(key, date)] = {'date': date, 'workoutId': wid, 'assignedAt': stamp(today_utc()),
                                          'requestedBy': USER_NAME, 'title': known['plan']['title'], 'durationSec': 600,
                                          'live': True, 'modelMade': True, 'provenance': body.get('provenance'),
                                          'status': 'planned', 'activityId': None}
            return 201, {'date': date, 'workoutId': wid, 'result': 'assigned'}
        plan = {k: v for k, v in (body or {}).items() if k != 'provenance'}
        errors = list(self.server_errors) + self.setup_errors(key, plan)
        if errors:
            return 400, {'error': 'The plan is not allowed: ' + errors[0], 'errors': errors}
        wid = self.plan_id(key, date, plan)
        current = self.assigned.get((key, date))
        if current and current['workoutId'] == wid:
            return 200, {'date': date, 'workoutId': wid, 'revision': 1, 'title': plan['title'],
                         'durationSec': 600, 'sets': 4, 'workingSets': 4, 'result': 'unchanged'}
        self.workouts[wid] = {'profile': key, 'plan': plan}
        self.assigned[(key, date)] = {'date': date, 'workoutId': wid, 'assignedAt': stamp(today_utc()),
                                      'requestedBy': USER_NAME, 'title': plan['title'], 'durationSec': 600,
                                      'live': True, 'modelMade': True, 'provenance': body.get('provenance'),
                                      'status': 'planned', 'activityId': None}
        return 201, {'date': date, 'workoutId': wid, 'revision': 1, 'title': plan['title'], 'durationSec': 600,
                     'sets': 4, 'workingSets': 4, 'result': 'created'}

    def _handler(self):
        fake = self

        class Handler(BaseHTTPRequestHandler):
            protocol_version = 'HTTP/1.1'

            def log_message(self, *args):
                pass

            def answer(self, method):
                parts = urlsplit(self.path)
                length = int(self.headers.get('Content-Length') or 0)
                raw = self.rfile.read(length) if length else b''
                try:
                    body = json.loads(raw) if raw else None
                except ValueError:
                    body = None
                with fake.lock:
                    fake.requests.append({'method': method, 'path': parts.path, 'query': parts.query,
                                          'authorization': self.headers.get('Authorization') is not None,
                                          'origin': self.headers.get('Origin') is not None,
                                          'if_none_match': self.headers.get('If-None-Match'),
                                          'user_agent': self.headers.get('User-Agent'), 'body': body})
                if fake.delay and parts.path.startswith(fake.delay_prefix):
                    time.sleep(fake.delay)
                status, payload = fake.route(method, parts.path, parse_qs(parts.query), body,
                                             self.headers.get('Authorization'), headers=dict(self.headers.items()))
                if isinstance(payload, bytes):
                    data, kind = payload, 'text/plain'
                elif payload is None:
                    data, kind = b'', None
                else:
                    data, kind = json.dumps(payload).encode('utf-8'), 'application/json'
                self.send_response(status)
                if status in (301, 302, 307, 308):
                    self.send_header('Location', '/v1/elsewhere')
                if kind:
                    self.send_header('Content-Type', kind)
                self.send_header('Content-Length', str(len(data)))
                self.send_header('Connection', 'close')
                self.end_headers()
                if data:
                    self.wfile.write(data)

            def do_GET(self):
                self.answer('GET')

            def do_POST(self):
                self.answer('POST')

            def do_PUT(self):
                self.answer('PUT')

            def do_DELETE(self):
                self.answer('DELETE')

        return Handler


_SCRATCH = []


def scratch_dir(prefix):
    """A new folder inside one temporary folder per test process; that folder is removed when the process exits
    (tempfile's own finalizer), so test runs leave nothing behind in the system temp folder."""
    if not _SCRATCH:
        _SCRATCH.append(tempfile.TemporaryDirectory(prefix='workout-mcp-tests-'))
    return tempfile.mkdtemp(prefix=prefix, dir=_SCRATCH[0].name)


def base_env(extra=None):
    """Environment for a server subprocess: no user config, no proxies, no byte-code files."""
    home = scratch_dir('home-')
    env = {k: v for k, v in os.environ.items() if not k.startswith('WORKOUT_MCP_') and 'proxy' not in k.lower()}
    env.update({'HOME': home, 'XDG_CONFIG_HOME': os.path.join(home, '.config'), 'PYTHONDONTWRITEBYTECODE': '1',
                'PYTHONIOENCODING': 'utf-8', 'WORKOUT_MCP_TIME_ZONE': 'UTC'})
    env.update(extra or {})
    return env


def make_config(url, **settings):
    """A Config for in-process tests (no files, no environment)."""
    from workout_mcp.config import load_config
    environ = {'WORKOUT_MCP_URL': url, 'WORKOUT_MCP_TIME_ZONE': settings.pop('time_zone', 'UTC'),
               'XDG_CONFIG_HOME': scratch_dir('cfg-')}
    if settings.pop('token', None):
        environ['WORKOUT_MCP_TOKEN'] = SYNTHETIC_TOKEN
    config = load_config(environ=environ)
    for key, value in settings.items():
        setattr(config, key, value)
    return config
