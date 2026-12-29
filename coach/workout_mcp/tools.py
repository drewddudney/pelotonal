"""The tools: definitions (strict input schemas, output schemas, annotations) and their handlers.

Handlers return plain dicts (the structuredContent). They raise ToolError for anything the model can act on; the
protocol layer turns that into an isError result. Outputs are compact and unit-labelled: pounds (Lb), seconds (Sec),
minutes (Min), local calendar days as YYYY-MM-DD and local clock times as HH:MM.

Model-visible data is whitelisted: profile keys (labels only when the configuration allows), training numbers,
workout and movement names from the trainer's own data. Never names, e-mail addresses, birth dates, locations or
device ids.
"""
import collections
import datetime as dt
import re
import threading

from . import dates, plans, setups, units
from .companion import CompanionError
from .units import lb, minutes, number, whole

DAY_PATTERN = '^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
PROFILE_KEY = re.compile(r'^[A-Za-z0-9_-]{1,64}$')
DATE_PAST_DAYS = 1
DATE_FUTURE_DAYS = 14
MAX_ACTIVITY_PAGES = 6
PAGE_SIZE = 100
PROVENANCE_SOURCE = 'workout-mcp'
_UUID = re.compile(r'[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}')
_GENERIC_REPLIES = ('unknown path', 'unknown route', 'http 404', 'http 405', 'http 501')


class ToolError(Exception):
    """A problem the model (or the person) can act on. The message is shown as the tool result."""

    def __init__(self, message):
        super().__init__(message)
        self.message = message


class Cancelled(Exception):
    """The client cancelled the request; nothing more is sent for it."""


# ------------------------------------------------------------------------------------------------ schema helpers
TEXT = {'type': 'string'}
TEXT_OR_NULL = {'type': ['string', 'null']}
INT = {'type': 'integer'}
INT_OR_NULL = {'type': ['integer', 'null']}
NUM = {'type': 'number'}
NUM_OR_NULL = {'type': ['number', 'null']}
BOOL = {'type': 'boolean'}
BOOL_OR_NULL = {'type': ['boolean', 'null']}
DAY = {'type': 'string', 'pattern': DAY_PATTERN}
DAY_OR_NULL = {'type': ['string', 'null'], 'pattern': DAY_PATTERN}
NOTES = {'type': 'array', 'items': TEXT}
PROVENANCE = {'type': 'object', 'additionalProperties': {'type': ['string', 'number', 'boolean', 'null']}}


def obj(props, required=None):
    return {'type': 'object', 'properties': props, 'additionalProperties': False,
            'required': sorted(props) if required is None else list(required)}


def array(items):
    return {'type': 'array', 'items': items}


def nullable(schema):
    out = dict(schema)
    out['type'] = [schema['type'], 'null']
    return out


def every_but(props, *optional):
    return sorted(k for k in props if k not in optional)


def arg_profile():
    return {'type': 'string', 'pattern': PROFILE_KEY.pattern,
            'description': 'Profile key from list_profiles. Optional when only one profile is readable or a '
                           'default profile is configured.'}


def arg_date(what):
    return {'type': 'string', 'pattern': DAY_PATTERN,
            'description': "%s, written YYYY-MM-DD in the trainer's local calendar. Default: today." % what}


def arg_int(low, high, default, description):
    return {'type': 'integer', 'minimum': low, 'maximum': high, 'default': default,
            'description': '%s (%d-%d, default %d).' % (description, low, high, default)}


def arg_id(description):
    return {'type': 'string', 'pattern': '^[A-Za-z0-9_-]{1,128}$', 'description': description}


def inputs(props, required=()):
    return {'type': 'object', 'properties': props, 'required': list(required), 'additionalProperties': False}


READ_ONLY = {'readOnlyHint': True, 'destructiveHint': False, 'idempotentHint': True, 'openWorldHint': False}

# ------------------------------------------------------------------------------------------------ output schemas
ACTIVITY_PROPS = {'activityId': TEXT_OR_NULL, 'date': DAY_OR_NULL, 'time': TEXT_OR_NULL, 'title': TEXT_OR_NULL,
                  'type': TEXT_OR_NULL, 'targetArea': TEXT_OR_NULL, 'durationMin': INT_OR_NULL,
                  'volumeLb': NUM_OR_NULL, 'reps': INT_OR_NULL, 'source': TEXT}
ACTIVITY = obj(ACTIVITY_PROPS, every_but(ACTIVITY_PROPS, 'source'))
MUSCLE = obj({'muscle': TEXT, 'readiness': INT})
PREFERENCES = obj({'level': TEXT_OR_NULL, 'goals': array(TEXT), 'workoutsPerWeek': NUM_OR_NULL,
                   'shortestMinutes': INT_OR_NULL, 'longestMinutes': INT_OR_NULL})

LIST_PROFILES_OUT = obj({
    'profiles': array(obj({'key': TEXT, 'canWrite': BOOL, 'isDefault': BOOL, 'label': TEXT},
                          ['key', 'canWrite', 'isDefault'])),
    'defaultProfile': TEXT_OR_NULL, 'companionApiVersion': INT_OR_NULL, 'readOnlyMode': BOOL})

OVERVIEW_OUT = obj({
    'profile': TEXT, 'today': DAY, 'from': DAY, 'days': INT,
    'totals': obj({'workouts': INT, 'activeDays': INT, 'minutes': INT, 'volumeLb': NUM, 'avgWorkoutsPerWeek': NUM}),
    'weeks': array(obj({'weekStart': DAY, 'workouts': INT, 'minutes': INT, 'volumeLb': NUM})),
    'byTargetArea': array(obj({'targetArea': TEXT, 'workouts': INT})),
    'byType': array(obj({'type': TEXT, 'workouts': INT})),
    'daysSinceLastWorkout': INT_OR_NULL,
    'recentWorkouts': array(ACTIVITY),
    'recentMovements': array(obj({'movementId': TEXT, 'name': TEXT_OR_NULL, 'lastDone': DAY_OR_NULL,
                                  'totalSetsAllTime': INT_OR_NULL, 'latest1RMLb': NUM_OR_NULL})),
    'streak': nullable(obj({'currentWeeks': INT_OR_NULL, 'maxWeeks': INT_OR_NULL, 'provenance': PROVENANCE})),
    'allTime': nullable(obj({'workouts': INT_OR_NULL, 'hours': NUM_OR_NULL, 'volumeLb': NUM_OR_NULL,
                             'avgWorkoutsPerWeek': NUM_OR_NULL})),
    'readiness': nullable(obj({'lowest': array(MUSCLE), 'asOf': TEXT_OR_NULL, 'provenance': PROVENANCE})),
    'preferences': nullable(PREFERENCES),
    'openWorkout': BOOL_OR_NULL,
    'writesLeftToday': INT,
    'truncated': BOOL,
    'notes': NOTES})

LIST_WORKOUTS_OUT = obj({'profile': TEXT, 'from': DAY, 'to': DAY, 'count': INT, 'truncated': BOOL,
                         'workouts': array(ACTIVITY), 'notes': NOTES})

SET_PROPS = {'reps': INT_OR_NULL, 'weightLb': NUM_OR_NULL, 'seconds': INT, 'repsPerSide': array(INT),
             'warmUp': BOOL, 'modes': array(TEXT)}
MOVEMENT_PROPS = {'movementId': TEXT_OR_NULL, 'name': TEXT_OR_NULL, 'block': INT_OR_NULL, 'accessory': TEXT,
                  'armHeight': TEXT_OR_NULL, 'armAngle': TEXT_OR_NULL,
                  'twoSided': BOOL, 'offMachine': BOOL, 'sets': array(obj(SET_PROPS, ['reps', 'weightLb'])),
                  'workingSets': INT, 'totalReps': INT_OR_NULL, 'topWeightLb': NUM_OR_NULL, 'volumeLb': NUM_OR_NULL}
ARM_FIELDS = ('armHeight', 'armAngle')      # companion 2.1 or newer: "high", "middle", "low" or null
WORKOUT_PROPS = {'profile': TEXT, 'activityId': TEXT, 'date': DAY_OR_NULL, 'time': TEXT_OR_NULL,
                 'title': TEXT_OR_NULL, 'type': TEXT_OR_NULL, 'targetArea': TEXT_OR_NULL, 'durationMin': INT_OR_NULL,
                 'volumeLb': NUM_OR_NULL, 'reps': INT_OR_NULL, 'calories': INT_OR_NULL, 'source': TEXT,
                 'weightBasis': TEXT,
                 'movements': array(obj(MOVEMENT_PROPS, every_but(MOVEMENT_PROPS, 'accessory', 'twoSided',
                                                                  'offMachine', *ARM_FIELDS))),
                 'notes': NOTES}
GET_WORKOUT_OUT = obj(WORKOUT_PROPS, every_but(WORKOUT_PROPS, 'source'))

HISTORY_PROPS = {
    'profile': TEXT, 'movementId': TEXT, 'name': TEXT_OR_NULL, 'accessory': TEXT_OR_NULL,
    'armHeight': TEXT_OR_NULL, 'armAngle': TEXT_OR_NULL,
    'twoSided': BOOL_OR_NULL, 'countReps': BOOL_OR_NULL, 'onMachine': BOOL_OR_NULL,
    'stats': obj({'totalSets': INT_OR_NULL, 'lastDone': DAY_OR_NULL, 'best1RMLb': NUM_OR_NULL,
                  'best1RMDate': DAY_OR_NULL, 'latest1RMLb': NUM_OR_NULL}),
    'weightBasis': TEXT,
    'sessions': array(obj({'date': DAY_OR_NULL, 'topWeightLb': NUM_OR_NULL, 'sets': INT, 'reps': INT_OR_NULL,
                           'volumeLb': NUM_OR_NULL})),
    'notes': NOTES}
HISTORY_OUT = obj(HISTORY_PROPS, every_but(HISTORY_PROPS, *ARM_FIELDS))

FOUND_PROPS = {'movementId': TEXT, 'name': TEXT_OR_NULL, 'muscleGroups': array(TEXT), 'bodyRegion': TEXT_OR_NULL,
               'accessory': TEXT_OR_NULL, 'armHeight': TEXT_OR_NULL, 'armAngle': TEXT_OR_NULL,
               'onMachine': BOOL_OR_NULL, 'countReps': BOOL_OR_NULL,
               'twoSided': BOOL_OR_NULL, 'lastDone': DAY_OR_NULL, 'totalSets': INT_OR_NULL,
               'latest1RMLb': NUM_OR_NULL, 'canPlan': BOOL, 'disabledModes': array(TEXT)}
FIND_OUT = obj({'profile': TEXT_OR_NULL, 'count': INT, 'truncated': BOOL,
                'movements': array(obj(FOUND_PROPS, every_but(FOUND_PROPS, 'lastDone', 'totalSets', 'latest1RMLb',
                                                              'canPlan', 'disabledModes', *ARM_FIELDS)))})

READINESS_OUT = obj({'profile': TEXT, 'asOf': TEXT_OR_NULL, 'muscles': array(MUSCLE), 'lowest': array(MUSCLE),
                     'provenance': PROVENANCE, 'notes': NOTES})

BLOCK_ITEM_PROPS = {'movementId': TEXT_OR_NULL, 'name': TEXT_OR_NULL, 'reps': INT, 'seconds': INT, 'restSec': INT,
                    'modes': array(TEXT)}
DAILY_BLOCK = obj({'rounds': INT_OR_NULL, 'items': array(obj(BLOCK_ITEM_PROPS, ['movementId', 'name']))})
DAILY_WORKOUT = obj({'workoutId': TEXT_OR_NULL, 'title': TEXT_OR_NULL, 'durationMin': INT_OR_NULL,
                     'assignedAt': TEXT_OR_NULL, 'activityId': TEXT_OR_NULL,
                     'blocks': {'type': ['array', 'null'], 'items': DAILY_BLOCK}})
GET_DAILY_OUT = obj({'profile': TEXT, 'date': DAY,
                     'status': {'type': 'string', 'enum': ['none', 'planned', 'in_progress', 'completed']},
                     'workout': nullable(DAILY_WORKOUT), 'provenance': PROVENANCE, 'notes': NOTES})

SETUP_CHANGES = obj({'workingSets': INT, 'gearSwaps': INT, 'armMoves': INT, 'blocksMixingGear': INT,
                     'blocksMixingArms': INT, 'blockChanges': INT})
VALIDATE_PROPS = {'profile': TEXT, 'date': DAY, 'ok': BOOL, 'errors': array(TEXT), 'warnings': array(TEXT),
                  'estimatedMin': INT_OR_NULL, 'workingSets': INT, 'blockCount': INT, 'familiarMovementsOnly': BOOL,
                  'serverChecked': BOOL,
                  'movements': array(obj({'movementId': TEXT, 'name': TEXT, 'familiar': BOOL_OR_NULL})),
                  'blockSetup': {'type': ['string', 'null'], 'enum': list(setups.RULES) + [None]},
                  'blockSetups': array(obj({'block': INT, 'accessory': TEXT_OR_NULL, 'armHeight': TEXT_OR_NULL,
                                            'armAngle': TEXT_OR_NULL, 'mixed': BOOL})),
                  'setupChanges': SETUP_CHANGES,
                  'plan': plans.PLAN_SCHEMA, 'notes': NOTES, 'planFeatures': array(TEXT), 'warmUpSets': INT}
VALIDATE_OUT = obj(VALIDATE_PROPS, every_but(VALIDATE_PROPS, 'plan', 'blockSetup', 'blockSetups', 'setupChanges'))

SETTINGS_OUT = obj({'profile': TEXT, 'settings': {'type': 'object'}, 'effective': {'type': 'object'},
                    'options': {'type': 'object'}, 'updatedAt': TEXT_OR_NULL, 'notes': NOTES,
                    'planFeatures': array(TEXT)})

CREATE_OUT = obj({'profile': TEXT, 'date': DAY, 'result': {'type': 'string', 'enum': ['created', 'unchanged']},
                  'workoutId': TEXT_OR_NULL, 'title': TEXT, 'estimatedMin': INT, 'durationMin': INT_OR_NULL,
                  'workingSets': INT, 'message': TEXT})

CLEAR_OUT = obj({'profile': TEXT, 'date': DAY, 'result': {'type': 'string', 'enum': ['cleared', 'nothing_to_clear']},
                 'message': TEXT})


# ------------------------------------------------------------------------------------------------ the context
# Companion errors after which a write may or may not have happened (no answer, a server error, an unreadable reply).
# Every other refusal is definite: nothing changed, so the write gives its budget unit back.
UNKNOWN_OUTCOME = ('unreachable', 'server', 'bad_reply')


class WriteBudget:
    """Per-process cap on Daily Lift writes per profile per day (the companion enforces its own cap too)."""

    def __init__(self, limit):
        self.limit = limit
        self.counts = collections.Counter()
        self.lock = threading.Lock()

    def take(self, key, day):
        with self.lock:
            if self.counts[(key, day)] >= self.limit:
                raise ToolError('This server already made %d Daily Lift changes for profile "%s" today; that is the '
                                'limit. Nothing was changed.' % (self.limit, key))
            self.counts[(key, day)] += 1

    def refund(self, key, day):
        with self.lock:
            if self.counts[(key, day)] > 0:
                self.counts[(key, day)] -= 1

    def remaining(self, key, day):
        with self.lock:
            return max(0, self.limit - self.counts[(key, day)])


class Context:
    def __init__(self, config, client, log, budget, write_lock, cancel=None):
        self.config = config
        self.client = client
        self.log = log
        self.budget = budget
        self.write_lock = write_lock
        self.cancel = cancel

    def check_cancelled(self):
        if self.cancel is not None and self.cancel.is_set():
            raise Cancelled()

    # ---- profiles
    def profiles(self):
        me = self.client.me()
        found = []
        for entry in (me.get('profiles') if isinstance(me, dict) else None) or []:
            if isinstance(entry, dict) and isinstance(entry.get('key'), str) and PROFILE_KEY.match(entry['key']):
                found.append(entry)
        return found

    def default_key(self, profiles):
        keys = [p['key'] for p in profiles]
        if self.config.default_profile and self.config.default_profile in keys:
            return self.config.default_profile
        return keys[0] if len(keys) == 1 else None

    def resolve(self, requested=None, write=False):
        """(profile key, can write) for the requested or default profile; ToolError when that is not possible."""
        profiles = self.profiles()
        keys = [p['key'] for p in profiles]
        if not keys:
            raise ToolError('This server cannot read any profile with its current token.')
        key = requested or self.default_key(profiles)
        if key is None:
            raise ToolError('Several profiles are readable (%s); pass profile.' % ', '.join(keys))
        if key not in keys:
            raise ToolError('Unknown profile "%s". Readable profiles: %s.' % (key, ', '.join(keys)))
        can_write = profiles[keys.index(key)].get('canWrite') is True
        if write and not can_write:
            raise ToolError('The token this server uses may not change profile "%s" (read-only grant). Nothing was '
                            'changed.' % key)
        return key, can_write

    # ---- calendar
    def status(self, fresh=False):
        """GET /v1/status (None when unavailable). fresh=True skips the 20-second cache (the write tools use it)."""
        try:
            return self.client.status(fresh=fresh)
        except CompanionError:
            return None

    def zone(self):
        named = dates.zone_named(self.config.time_zone)
        if named is not None:
            return named
        _, zone_name = calendar_of(self.status())
        return dates.zone_named(zone_name) or dates.system_zone()

    def today(self):
        day, _ = calendar_of(self.status())
        return day or dates.today_in(self.zone())

    def day_arg(self, text):
        if text is None:
            return self.today()
        try:
            return dates.parse_day(text)
        except ValueError as error:
            raise ToolError('date: %s' % error)

    def window_problem(self, day):
        today = self.today()
        first, last = today - dt.timedelta(days=DATE_PAST_DAYS), today + dt.timedelta(days=DATE_FUTURE_DAYS)
        if not first <= day <= last:
            return 'date must be from %s to %s (today is %s)' % (first, last, today)
        return None


def calendar_of(status):
    """(today as a date, zone name) from GET /v1/status, or (None, None)."""
    if not isinstance(status, dict):
        return None, None
    calendar = status.get('calendar') if isinstance(status.get('calendar'), dict) else status
    day_text = calendar.get('date') or calendar.get('today')
    zone_name = calendar.get('timeZone') or calendar.get('zone')
    day = None
    if isinstance(day_text, str):
        try:
            day = dates.parse_day(day_text)
        except ValueError:
            day = None
    return day, zone_name if isinstance(zone_name, str) else None


def write_budget_left(status, key):
    """The companion's remaining Daily Lift write budget for `key` today, when /v1/status reports one."""
    profiles = status.get('profiles') if isinstance(status, dict) else None
    for entry in profiles if isinstance(profiles, list) else []:
        if isinstance(entry, dict) and entry.get('key') == key and isinstance(entry.get('writeBudget'), dict):
            value = entry['writeBudget'].get('remaining')
            if isinstance(value, int) and not isinstance(value, bool) and value >= 0:
                return value
    return None


def open_workout(status, key):
    """True/False when the companion says whether `key` has a workout open on the trainer; None when unknown."""
    if not isinstance(status, dict):
        return None
    value = None
    profiles = status.get('profiles')
    if isinstance(profiles, list):
        for entry in profiles:
            if isinstance(entry, dict) and entry.get('key') == key:
                value = entry.get('openWorkout', entry.get('inProgress'))
    elif isinstance(profiles, dict):
        entry = profiles.get(key)
        value = entry.get('openWorkout', entry.get('inProgress')) if isinstance(entry, dict) else entry
    return value if isinstance(value, bool) else None


# ------------------------------------------------------------------------------------------------ shaping helpers
def text(value, limit=80):
    if not isinstance(value, str):
        return None
    value = ' '.join(value.split())
    return value[:limit] if value else None


def ident(value):
    return value if isinstance(value, str) and 0 < len(value) <= 128 else None


def provenance_of(data):
    """Simple scalar facts about where an answer came from (frozen, estimated, data source ...)."""
    out = {}
    source = data.get('provenance') if isinstance(data, dict) else None
    if isinstance(source, dict):
        for key, value in list(source.items())[:12]:
            if not isinstance(key, str) or len(key) > 40:
                continue
            if isinstance(value, str):
                out[key] = _UUID.sub(':id', value)[:80]
            elif value is None or isinstance(value, (bool, int, float)):
                out[key] = value
    return out


def detail(error):
    """' (the companion's reason)' unless it is a generic route-missing reply."""
    message = (error.message or '').strip()
    if not message or any(word in message.lower() for word in _GENERIC_REPLIES):
        return ''
    return ' (%s)' % message


def explain(error, what=None):
    """CompanionError -> a sentence for the model."""
    kind, message = error.kind, error.message
    if kind == 'unreachable':
        return 'The companion API is not reachable right now (%s). Try again later.' % message
    if kind == 'auth':
        return ("The companion API refused this server's token (HTTP 401). Check WORKOUT_MCP_TOKEN or the token "
                'file.')
    if kind == 'forbidden':
        return 'The companion API refused this request: %s' % message
    if kind == 'not_found':
        return '%s was not found (%s).' % (what or 'That item', message)
    if kind == 'not_available':
        return '%s is not available on this server%s.' % (what or 'This feature', detail(error))
    if kind == 'conflict':
        return 'The companion API reported a conflict: %s' % message
    if kind == 'precondition_failed':
        return 'The companion API did not change anything: %s' % message
    if kind == 'rate_limited':
        return 'The companion API is limiting requests right now; try again later.'
    if kind == 'bad_request':
        return 'The companion API rejected the request: %s' % '; '.join(error.details or [message])
    if kind == 'bad_reply':
        return 'The companion API sent an unexpected reply (%s).' % message
    if error.status in (502, 503, 504) and 'backend' in (message or '').lower():
        return ('The trainer backend behind the companion API is not available right now (%s). Try again later.'
                % message)
    return 'The companion API or the trainer backend failed (%s).' % message


def activity_pages(ctx, key, since, zone, max_rows):
    """Newest-first (row, start, day) for activities on or after `since` (a local day). Returns (rows, truncated)."""
    rows, offset, truncated, done = [], 0, False, False
    for _ in range(MAX_ACTIVITY_PAGES):
        ctx.check_cancelled()
        data = ctx.client.get('/v1/profiles/%s/activities' % key, query={'limit': PAGE_SIZE, 'offset': offset},
                              route='/v1/profiles/{p}/activities')
        items = data.get('items') if isinstance(data, dict) else None
        if not isinstance(items, list) or not items:
            done = True
            break
        for row in items:
            if not isinstance(row, dict):
                continue
            start = dates.parse_instant(row.get('start'))
            if start is None:
                continue
            day = dates.local_day(start, zone)
            if day < since:
                done = True
                break
            if len(rows) >= max_rows:
                truncated = done = True
                break
            rows.append((row, start, day))
        offset += len(items)
        total = data.get('total')
        if done or len(items) < PAGE_SIZE or (isinstance(total, int) and offset >= total):
            done = True
            break
    if not done:
        truncated = True
    return rows, truncated


def activity_brief(row, start, day, zone):
    out = {'activityId': ident(row.get('id')), 'date': dates.iso_day(day),
           'time': dates.clock(start, zone) if start else None, 'title': text(row.get('title')),
           'type': text(row.get('workoutType'), 40), 'targetArea': text(row.get('targetArea'), 40),
           'durationMin': minutes(row.get('durationSec')), 'volumeLb': lb(row.get('volumeLb')),
           'reps': whole(row.get('reps'))}
    source = text(row.get('source'), 20)
    if source:
        out['source'] = source
    return out


def shape_readiness(data):
    """[{muscle, readiness 0..100}] lowest first, from a list of entries, a map, or a flat map of muscle: value."""
    if not isinstance(data, dict):
        return []
    container = None
    for name in ('muscles', 'items', 'readiness', 'values'):
        if isinstance(data.get(name), (list, dict)):
            container = data[name]
            break
    if container is None:
        container = {k: v for k, v in data.items() if number(v) is not None}
    pairs = []
    if isinstance(container, dict):
        for name, value in container.items():
            if isinstance(value, dict):
                value = next((value.get(f) for f in ('readiness', 'value', 'score') if number(value.get(f)) is not None),
                             None)
            if isinstance(name, str) and number(value) is not None:
                pairs.append((name, value))
    else:
        for entry in container:
            if not isinstance(entry, dict):
                continue
            name = entry.get('muscle') or entry.get('muscleGroup') or entry.get('name')
            value = next((entry.get(f) for f in ('readiness', 'value', 'score', 'percent')
                          if number(entry.get(f)) is not None), None)
            if isinstance(name, str) and value is not None:
                pairs.append((name, value))
    if pairs and all(0 <= v <= 1 for _, v in pairs) and any(not float(v).is_integer() for _, v in pairs):
        pairs = [(n, v * 100) for n, v in pairs]        # a 0..1 scale
    muscles = [{'muscle': text(n, 40) or 'unknown', 'readiness': int(round(max(0, min(100, v))))}
               for n, v in pairs[:40]]
    muscles.sort(key=lambda m: (m['readiness'], m['muscle']))
    return muscles


def readiness_facts(data):
    """(provenance facts, asOf) of a readiness answer: how it was made (estimated, frozen, default) and its window."""
    facts = provenance_of(data)
    if isinstance(data, dict):
        for key in ('basis', 'workoutsInWindow', 'frozenAt', 'estimated', 'frozen'):
            value = data.get(key)
            if isinstance(value, (bool, int, float)) or (isinstance(value, str) and len(value) <= 80):
                facts.setdefault(key, _UUID.sub(':id', value) if isinstance(value, str) else value)
        window = data.get('window')
        if isinstance(window, dict) and number(window.get('hours')) is not None:
            facts.setdefault('windowHours', number(window.get('hours')))
    as_of = data.get('asOf') if isinstance(data, dict) else None
    return facts, (as_of[:40] if isinstance(as_of, str) else None)


def shape_preferences(data):
    """Whitelisted training preferences only (level, goals, workouts per week, preferred workout length)."""
    if not isinstance(data, dict):
        return None
    source = data.get('preferences') if isinstance(data.get('preferences'), dict) else data
    goals = []
    listed = source.get('goals') if isinstance(source.get('goals'), list) else []
    for goal in [source.get('primaryGoal')] + listed:
        name = text(goal.get('name') if isinstance(goal, dict) else goal, 40)
        if name and name not in goals:
            goals.append(name)

    def length(seconds_key, minutes_key):
        seconds = number(source.get(seconds_key))
        if seconds is not None:
            return int(round(seconds / 60.0))
        value = number(source.get(minutes_key))
        return int(round(value)) if value is not None else None
    return {'level': text(source.get('level'), 40), 'goals': goals[:6],
            'workoutsPerWeek': number(source.get('workoutsPerWeek')),
            'shortestMinutes': length('durationMinSec', 'shortestMinutes'),
            'longestMinutes': length('durationMaxSec', 'longestMinutes')}


def shape_sets(raw_sets):
    """Companion set rows -> compact sets + their weight bases."""
    out, bases = [], []
    for item in raw_sets or []:
        if not isinstance(item, dict):
            continue
        weight, basis = units.set_weight(item)
        entry = {'reps': whole(item.get('reps')), 'weightLb': weight}
        if not entry['reps'] and whole(item.get('durationSec')):
            entry['seconds'] = whole(item.get('durationSec'))
        sides = units.reps_per_side(item)
        if sides:
            entry['repsPerSide'] = sides
        if item.get('warmUp') is True:
            entry['warmUp'] = True
        modes = units.set_modes(item)
        if modes:
            entry['modes'] = modes
        if weight is not None:
            bases.append(basis)
        out.append(entry)
    return out, bases


def shape_blocks(blocks):
    out = []
    for block in blocks or []:
        if not isinstance(block, dict):
            continue
        items = []
        for item in block.get('items') or []:
            if not isinstance(item, dict):
                continue
            entry = {'movementId': ident(item.get('movementId')), 'name': text(item.get('name'))}
            for field in ('reps', 'seconds', 'restSec'):
                value = whole(item.get(field))
                if value is not None:
                    entry[field] = value
            modes = [flag for flag in ('warmUp',) + units.MODE_FLAGS if item.get(flag) is True]
            if modes:
                entry['modes'] = modes
            items.append(entry)
        out.append({'rounds': whole(block.get('rounds')), 'items': items})
    return out


def flag_of(*sources, name):
    for source in sources:
        if isinstance(source, dict) and isinstance(source.get(name), bool):
            return source[name]
    return None


# ------------------------------------------------------------------------------------------------ read handlers
def arm_fields(info):
    """armHeight and armAngle of a catalog entry, when the companion reports them (2.1 or newer); else nothing, so
    answers from older companions stay as they were."""
    if not isinstance(info, dict) or 'armHeight' not in info:
        return {}
    return {'armHeight': setups.arm_value(info.get('armHeight')), 'armAngle': setups.arm_value(info.get('armAngle'))}


def list_profiles(ctx, args):
    profiles = ctx.profiles()
    default = ctx.default_key(profiles)
    out = []
    for entry in profiles:
        row = {'key': entry['key'], 'canWrite': entry.get('canWrite') is True, 'isDefault': entry['key'] == default}
        label = text(entry.get('name'), 40)
        if ctx.config.expose_profile_labels and label:
            row['label'] = label
        out.append(row)
    me = ctx.client.me()
    version = None
    for field in ('apiVersion', 'version'):
        value = me.get(field) if isinstance(me, dict) else None
        if isinstance(value, int) and not isinstance(value, bool):
            version = value
            break
    return {'profiles': out, 'defaultProfile': default, 'companionApiVersion': version,
            'readOnlyMode': bool(ctx.config.read_only)}


def training_overview(ctx, args):
    key, _ = ctx.resolve(args.get('profile'))
    days = args.get('days', 28)
    zone, today = ctx.zone(), ctx.today()
    since = today - dt.timedelta(days=days - 1)
    notes = []
    rows, truncated = activity_pages(ctx, key, since, zone, max_rows=PAGE_SIZE * MAX_ACTIVITY_PAGES)

    weeks = collections.OrderedDict()
    week = dates.week_start(since)
    while week <= today:
        weeks[week] = {'weekStart': week.isoformat(), 'workouts': 0, 'seconds': 0, 'volume': 0.0}
        week += dt.timedelta(days=7)
    areas, kinds, active = collections.Counter(), collections.Counter(), set()
    total_seconds, total_volume = 0, 0.0
    for row, _start, day in rows:
        bucket = weeks.get(dates.week_start(day))
        seconds = number(row.get('durationSec')) or 0
        volume = number(row.get('volumeLb')) or 0
        if bucket is not None:
            bucket['workouts'] += 1
            bucket['seconds'] += seconds
            bucket['volume'] += volume
        total_seconds += seconds
        total_volume += volume
        active.add(day)
        if text(row.get('targetArea'), 40):
            areas[text(row.get('targetArea'), 40)] += 1
        if text(row.get('workoutType'), 40):
            kinds[text(row.get('workoutType'), 40)] += 1
    week_rows = [{'weekStart': w['weekStart'], 'workouts': w['workouts'], 'minutes': minutes(w['seconds']) or 0,
                  'volumeLb': lb(w['volume']) or 0} for w in weeks.values()]
    recent = [activity_brief(row, start, day, zone) for row, start, day in rows[:5]]
    since_last = (today - rows[0][2]).days if rows else None

    streak = all_time = None
    try:
        summary = ctx.client.get('/v1/profiles/%s/summary' % key, route='/v1/profiles/{p}/summary')
    except CompanionError as error:
        summary = None
        notes.append('streak and all-time totals unavailable (%s)' % error.kind)
    if isinstance(summary, dict):
        raw = summary.get('streak') if isinstance(summary.get('streak'), dict) else {}
        labels = summary.get('provenance') if isinstance(summary.get('provenance'), dict) else {}
        streak = {'currentWeeks': whole(raw.get('currentWeeks')), 'maxWeeks': whole(raw.get('maxWeeks')),
                  'provenance': provenance_of({'provenance': labels.get('streak')})}
        totals = summary.get('totals') if isinstance(summary.get('totals'), dict) else {}
        hours = number(totals.get('durationSec'))
        all_time = {'workouts': whole(totals.get('workouts')),
                    'hours': round(hours / 3600.0, 1) if hours is not None else None,
                    'volumeLb': lb(totals.get('volumeLb')),
                    'avgWorkoutsPerWeek': lb(totals.get('avgWorkoutsPerWeek'))}

    ctx.check_cancelled()
    moves = []
    try:
        stats = ctx.client.profile_movements(key)
    except CompanionError as error:
        stats = {}
        notes.append('movement statistics unavailable (%s)' % error.kind)
    for movement_id, stat in stats.items():
        last = dates.day_of(stat.get('lastPerformed'), zone)
        if last is not None and last >= since:
            moves.append({'movementId': movement_id, 'name': text(stat.get('name')), 'lastDone': last.isoformat(),
                          'totalSetsAllTime': whole(stat.get('totalSets')), 'latest1RMLb': lb(stat.get('latest1RMLb'))})
    moves.sort(key=lambda m: (m['lastDone'], m['totalSetsAllTime'] or 0), reverse=True)

    readiness = None
    try:
        data = ctx.client.get('/v1/profiles/%s/readiness' % key, route='/v1/profiles/{p}/readiness')
        provenance, as_of = readiness_facts(data)
        readiness = {'lowest': shape_readiness(data)[:4], 'asOf': as_of, 'provenance': provenance}
    except CompanionError as error:
        notes.append('muscle readiness: %s' % ('not available on this server' if error.kind == 'not_available'
                                               else 'unavailable (%s)' % error.kind))
    preferences = None
    try:
        preferences = shape_preferences(ctx.client.get('/v1/profiles/%s/preferences' % key,
                                                       route='/v1/profiles/{p}/preferences'))
    except CompanionError:
        preferences = None
    notes.append(units.NOTE_VOLUME)
    if truncated:
        notes.append('only the newest %d workouts were read' % len(rows))
    status = ctx.status()
    state = open_workout(status, key)
    if state is None:
        notes.append('the companion does not say whether a workout is in progress (openWorkout is null: unknown)')
    left = 0 if ctx.config.read_only else ctx.budget.remaining(key, today)
    companion_left = write_budget_left(status, key)
    if companion_left is not None:
        left = min(left, companion_left)
    return {
        'profile': key, 'today': today.isoformat(), 'from': since.isoformat(), 'days': days,
        'totals': {'workouts': len(rows), 'activeDays': len(active), 'minutes': minutes(total_seconds) or 0,
                   'volumeLb': lb(total_volume) or 0, 'avgWorkoutsPerWeek': round(len(rows) * 7.0 / days, 1)},
        'weeks': week_rows,
        'byTargetArea': [{'targetArea': a, 'workouts': n} for a, n in areas.most_common(8)],
        'byType': [{'type': k, 'workouts': n} for k, n in kinds.most_common(8)],
        'daysSinceLastWorkout': since_last,
        'recentWorkouts': recent,
        'recentMovements': moves[:12],
        'streak': streak, 'allTime': all_time, 'readiness': readiness, 'preferences': preferences,
        'openWorkout': state, 'writesLeftToday': left,
        'truncated': truncated, 'notes': notes}


def list_workouts(ctx, args):
    key, _ = ctx.resolve(args.get('profile'))
    days, limit = args.get('days', 14), args.get('limit', 20)
    zone, today = ctx.zone(), ctx.today()
    since = today - dt.timedelta(days=days - 1)
    rows, truncated = activity_pages(ctx, key, since, zone, max_rows=limit)
    return {'profile': key, 'from': since.isoformat(), 'to': today.isoformat(), 'count': len(rows),
            'truncated': truncated, 'workouts': [activity_brief(r, s, d, zone) for r, s, d in rows],
            'notes': [units.NOTE_VOLUME]}


def get_workout(ctx, args):
    key, _ = ctx.resolve(args.get('profile'))
    activity_id = args['activityId']
    try:
        data = ctx.client.get('/v1/profiles/%s/activities/%s' % (key, activity_id),
                              route='/v1/profiles/{p}/activities/{id}')
    except CompanionError as error:
        if error.kind == 'not_found':
            raise ToolError('No workout with activityId %s for profile "%s" (list_workouts gives ids).'
                            % (activity_id, key))
        raise
    if not isinstance(data, dict):
        raise ToolError('The companion API sent a workout this server cannot read.')
    zone = ctx.zone()
    try:
        catalog = ctx.client.catalog()
    except CompanionError:
        catalog = {}
    start = dates.parse_instant(data.get('start'))
    movements, bases = [], []
    two_sided_without_split = False
    for group in data.get('movements') or []:
        if not isinstance(group, dict):
            continue
        movement_id = ident(group.get('movementId'))
        info = catalog.get(movement_id) or {}
        group_units = group.get('units') if isinstance(group.get('units'), dict) else {}
        sets, set_bases = shape_sets(group.get('sets'))
        bases.extend(set_bases)
        reps = whole(group.get('reps'))
        item = {'movementId': movement_id, 'name': text(group.get('name') or info.get('name')),
                'block': whole(group.get('block')), 'sets': sets,
                'workingSets': sum(1 for s in sets if not s.get('warmUp')),
                'totalReps': reps if reps is not None else sum(s['reps'] or 0 for s in sets),
                'topWeightLb': units.top_weight(sets, group.get('topWeightLb')),
                'volumeLb': lb(group.get('volumeLb'))}
        accessory = text(group_units.get('accessory') or info.get('accessory') or group.get('accessory'), 40)
        if accessory:
            item['accessory'] = accessory
        item.update(arm_fields(info))
        if flag_of(group_units, group, info, name='twoSided') is True:
            item['twoSided'] = True
            if not any('repsPerSide' in s for s in sets):
                two_sided_without_split = True
        if group.get('offMachine') is True:
            item['offMachine'] = True
        movements.append(item)
    basis = units.basis_of(bases) or units.AS_RECORDED
    notes = units.notes_for(basis)
    if two_sided_without_split:
        notes.append('for two-sided movements without repsPerSide, reps count both sides together')
    notes.append(units.NOTE_VOLUME)
    out = {'profile': key, 'activityId': activity_id,
           'date': dates.iso_day(dates.local_day(start, zone)) if start else None,
           'time': dates.clock(start, zone) if start else None, 'title': text(data.get('title')),
           'type': text(data.get('workoutType'), 40), 'targetArea': text(data.get('targetArea'), 40),
           'durationMin': minutes(data.get('durationSec')), 'volumeLb': lb(data.get('volumeLb')),
           'reps': whole(data.get('reps')), 'calories': whole(data.get('calories')),
           'weightBasis': basis, 'movements': movements, 'notes': notes}
    source = text(data.get('source'), 20)
    if source:
        out['source'] = source
    return out


def movement_history(ctx, args):
    key, _ = ctx.resolve(args.get('profile'))
    movement_id, limit = args['movementId'], args.get('limit', 8)
    try:
        data = ctx.client.get('/v1/profiles/%s/movements/%s' % (key, movement_id), query={'limit': limit},
                              route='/v1/profiles/{p}/movements/{id}')
    except CompanionError as error:
        if error.kind == 'not_found':
            raise ToolError('No history for movementId %s for profile "%s" (find_movements with doneByProfile=true '
                            'lists the movements this profile has done).' % (movement_id, key))
        raise
    if not isinstance(data, dict):
        raise ToolError('The companion API sent a movement history this server cannot read.')
    zone = ctx.zone()
    stat = data.get('stat') if isinstance(data.get('stat'), dict) else {}
    info = data.get('movement') if isinstance(data.get('movement'), dict) else {}
    if not info:
        try:
            info = ctx.client.catalog().get(movement_id) or {}
        except CompanionError:
            info = {}
    sessions, bases = [], []
    for entry in data.get('sessions') or []:
        if not isinstance(entry, dict):
            continue
        sets, set_bases = shape_sets(entry.get('sets'))
        bases.extend(set_bases)
        sessions.append({'date': dates.iso_day(dates.day_of(entry.get('date'), zone)),
                         'topWeightLb': units.top_weight(sets, entry.get('topWeightLb')),
                         'sets': sum(1 for s in sets if not s.get('warmUp')), 'reps': whole(entry.get('reps')),
                         'volumeLb': lb(entry.get('volumeLb'))})
    sessions = sessions[:limit]
    basis = units.basis_of(bases) or units.AS_RECORDED
    notes = units.notes_for(basis)
    notes.append("one-rep-max values are the trainer's own estimates, as reported")
    out = {'profile': key, 'movementId': movement_id, 'name': text(info.get('name') or stat.get('name')),
           'accessory': text(info.get('accessory'), 40)}
    out.update(arm_fields(info))
    out.update({'twoSided': flag_of(info, name='twoSided'),
                'countReps': flag_of(info, name='countReps'), 'onMachine': flag_of(info, name='onMachine'),
                'stats': {'totalSets': whole(stat.get('totalSets')),
                          'lastDone': dates.iso_day(dates.day_of(stat.get('lastPerformed'), zone)),
                          'best1RMLb': lb(stat.get('best1RMLb')),
                          'best1RMDate': dates.iso_day(dates.day_of(stat.get('best1RMDate'), zone)),
                          'latest1RMLb': lb(stat.get('latest1RMLb'))},
                'weightBasis': basis, 'sessions': sessions, 'notes': notes})
    return out


def find_movements(ctx, args):
    words = (args.get('query') or '').lower().split()
    muscle = (args.get('muscleGroup') or '').strip().lower()
    region = (args.get('bodyRegion') or '').strip().lower()
    accessory = (args.get('accessory') or '').strip().lower()
    on_machine = args.get('onMachine')
    done_only = args.get('doneByProfile') is True
    limit = args.get('limit', 20)
    catalog = ctx.client.catalog()
    key = stats = None
    if done_only or args.get('profile'):
        key, _ = ctx.resolve(args.get('profile'))
        stats = ctx.client.profile_movements(key)
    zone = ctx.zone() if stats is not None else None
    found = []
    for movement_id, info in catalog.items():
        if plans.is_generic(movement_id, info):
            continue
        haystack = ' '.join(v for v in (info.get('name'), info.get('shortName'), info.get('family'))
                            if isinstance(v, str)).lower()
        if words and not all(w in haystack for w in words):
            continue
        groups = [g for g in info.get('muscleGroups') or [] if isinstance(g, str)]
        if muscle and not any(muscle in g.lower() for g in groups):
            continue
        if region and region not in (info.get('bodyRegion') or '').lower():
            continue
        if accessory and accessory not in (info.get('accessory') or '').lower():
            continue
        if on_machine is not None and bool(info.get('onMachine')) != on_machine:
            continue
        stat = stats.get(movement_id) if stats is not None else None
        if done_only and not (stat and (number(stat.get('totalSets')) or 0) >= 1):
            continue
        entry = {'movementId': movement_id, 'name': text(info.get('name')), 'muscleGroups': [g[:40] for g in groups],
                 'bodyRegion': text(info.get('bodyRegion'), 40), 'accessory': text(info.get('accessory'), 40)}
        entry.update(arm_fields(info))
        entry.update({'onMachine': flag_of(info, name='onMachine'), 'countReps': flag_of(info, name='countReps'),
                      'twoSided': flag_of(info, name='twoSided')})
        if isinstance(info.get('disabledModes'), list) or isinstance(info.get('planModes'), list):
            # what a plan may not set (companion 2.2's planModes counts too: the trainer's own rule)
            entry['disabledModes'] = sorted(plans.plan_disabled(info))
        if stats is not None:
            entry['lastDone'] = dates.iso_day(dates.day_of((stat or {}).get('lastPerformed'), zone))
            entry['totalSets'] = whole((stat or {}).get('totalSets'))
            entry['latest1RMLb'] = lb((stat or {}).get('latest1RMLb'))
            entry['canPlan'] = plans.movement_problem(movement_id, info, stat,
                                                      ctx.config.familiar_movements_only) is None
        found.append(entry)
    if done_only:
        found.sort(key=lambda m: (m.get('lastDone') or '', m['name'] or ''), reverse=True)
    else:
        found.sort(key=lambda m: (m['name'] or '').lower())
    return {'profile': key, 'count': len(found), 'truncated': len(found) > limit, 'movements': found[:limit]}


def get_readiness(ctx, args):
    key, _ = ctx.resolve(args.get('profile'))
    try:
        data = ctx.client.get('/v1/profiles/%s/readiness' % key, route='/v1/profiles/{p}/readiness')
    except CompanionError as error:
        if error.kind == 'not_available':
            raise ToolError('Muscle readiness is not available on this server%s.' % detail(error))
        raise
    muscles = shape_readiness(data)
    if not muscles:
        raise ToolError('The companion API sent no muscle readiness values for profile "%s".' % key)
    provenance, as_of = readiness_facts(data)
    return {'profile': key, 'asOf': as_of, 'muscles': muscles, 'lowest': muscles[:3], 'provenance': provenance,
            'notes': ['readiness runs 0-100 as reported; 100 means fully recovered']}


# ------------------------------------------------------------------------------------------------ Daily Lift
def assignment(ctx, key, day, unavailable):
    """(the companion's Daily Lift entry for `day` or None, the whole answer). ToolError(unavailable) when this
    companion has no Daily Lift routes."""
    try:
        data = ctx.client.get('/v1/profiles/%s/daily-lift' % key, query={'from': day, 'to': day},
                              route='/v1/profiles/{p}/daily-lift')
    except CompanionError as error:
        if error.kind == 'not_available':
            raise ToolError(unavailable + detail(error) + '.')
        raise
    items = data.get('items') if isinstance(data, dict) else data
    entry = next((e for e in items or [] if isinstance(e, dict) and e.get('date') == day), None)
    return entry, data


def entry_status(entry):
    status = entry.get('status')
    if status in ('planned', 'in_progress', 'completed'):
        return status
    return 'completed' if entry.get('completed') is True or ident(entry.get('activityId')) else 'planned'


def get_daily_lift(ctx, args):
    key, _ = ctx.resolve(args.get('profile'))
    day = ctx.day_arg(args.get('date')).isoformat()
    entry, data = assignment(ctx, key, day, 'Daily Lift assignments are not available on this server')
    provenance = provenance_of(data)
    if entry is None:
        return {'profile': key, 'date': day, 'status': 'none', 'workout': None, 'provenance': provenance,
                'notes': ['nothing is assigned for this date; the trainer shows its usual Daily Lift']}
    workout = {'workoutId': ident(entry.get('workoutId')), 'title': text(entry.get('title')),
               'durationMin': minutes(entry.get('durationSec')), 'assignedAt': text(entry.get('assignedAt'), 40),
               'activityId': ident(entry.get('activityId')), 'blocks': None}
    notes = []
    if workout['workoutId']:
        try:
            more = ctx.client.get('/v1/profiles/%s/custom-workouts/%s' % (key, workout['workoutId']),
                                  route='/v1/profiles/{p}/custom-workouts/{id}')
            if isinstance(more, dict):
                workout['blocks'] = shape_blocks(more.get('blocks'))
                workout['title'] = workout['title'] or text(more.get('title'))
                if workout['durationMin'] is None:
                    workout['durationMin'] = minutes(more.get('durationSec'))
        except CompanionError as error:
            notes.append('the plan details could not be read (%s)' % error.kind)
    return {'profile': key, 'date': day, 'status': entry_status(entry), 'workout': workout,
            'provenance': provenance, 'notes': notes}


def features_of(status):
    """The Daily Lift plan features the companion API takes: its /v1/status dailyLiftFeatures (companion 2.2 or
    newer; at the top, under companion or under backend), limited to plans.FEATURES. Empty when it lists none."""
    found = set()
    if isinstance(status, dict):
        for source in (status, status.get('companion'), status.get('backend')):
            listed = source.get('dailyLiftFeatures') if isinstance(source, dict) else None
            if isinstance(listed, list):
                found.update(f for f in listed if isinstance(f, str))
    return frozenset(f for f in found if f in plans.FEATURES)


def plan_features(ctx):
    return features_of(ctx.status())


def get_daily_lift_settings(ctx, args):
    key, _ = ctx.resolve(args.get('profile'))
    day = ctx.day_arg(args.get('date')).isoformat() if args.get('date') is not None else None
    try:
        data = ctx.client.daily_lift_settings(key, day)
    except CompanionError as error:
        if error.kind in ('not_available', 'not_found'):
            raise ToolError('Daily Lift settings are not available on this server%s.' % detail(error))
        if error.kind == 'bad_request':
            raise ToolError('date: %s' % error.message)
        raise
    if not isinstance(data, dict) or not all(isinstance(data.get(k), dict) for k in ('settings', 'effective',
                                                                                    'options')):
        raise ToolError('The companion API sent Daily Lift settings this server cannot read.')
    updated = data.get('updatedAt')
    return {'profile': key, 'settings': data['settings'], 'effective': data['effective'], 'options': data['options'],
            'updatedAt': updated if isinstance(updated, str) else None,
            'notes': ['the settings are changed in the phone app (PUT on the companion API); this server only reads '
                      'them'], 'planFeatures': sorted(plan_features(ctx))}


def block_setup_rule(ctx, key, day):
    """The profile's blockSetup rule ("same", "same_gear" or "any") from the companion's Daily Lift settings, or None
    when this companion has no settings (older than 2.1) or they cannot be read now (the companion checks a plan with
    its own rule anyway)."""
    try:
        data = ctx.client.daily_lift_settings(key, day)
    except CompanionError:
        return None
    rule = ((data if isinstance(data, dict) else {}).get('effective') or {}).get('blockSetup')
    return rule if rule in setups.RULES else None


def setup_report(ctx, key, day, raw, catalog):
    """(problems, extra output fields) for the block setup rule; nothing when the catalog has no arm positions."""
    if not setups.catalog_has_arms(catalog) or not isinstance(raw, dict):
        return [], {}
    rule = block_setup_rule(ctx, key, day)
    extra = {'blockSetup': rule, 'blockSetups': setups.block_setups(raw, catalog),
             'setupChanges': setups.changes(raw, catalog)}
    return setups.setup_problems(raw, catalog, rule), extra


def plan_inputs(ctx, key):
    catalog = ctx.client.catalog()
    try:
        history = ctx.client.profile_movements(key)
    except CompanionError as error:
        if ctx.config.familiar_movements_only:
            raise ToolError('The movement history of profile "%s" could not be read, so the plan cannot be checked '
                            '(%s).' % (key, explain(error)))
        history = None
    return catalog, history


def companion_check(ctx, key, day, plan):
    """The companion's own dry run of a plan: (checked, errors, its answer). Changes nothing."""
    try:
        reply = ctx.client.request('POST', '/v1/profiles/%s/daily-lift/%s/validate' % (key, day), body=plan,
                                   route='/v1/profiles/{p}/daily-lift/{date}/validate')
    except CompanionError as error:
        if error.kind == 'bad_request':
            return True, ['companion: %s' % e for e in (error.details or [error.message])], {}
        if error.kind in ('not_available', 'forbidden'):
            return False, [], None
        raise
    data = reply.data if isinstance(reply.data, dict) else {}
    found = [e for e in data.get('errors') or [] if isinstance(e, str)]
    errors = ['companion: %s' % ' '.join(e.split())[:200] for e in found[:20]]
    if data.get('ok') is False and not errors:
        errors.append('companion: the plan was refused')
    return True, errors, data


def validate_plan(ctx, args):
    key, _ = ctx.resolve(args.get('profile'))
    day = ctx.day_arg(args.get('date'))
    catalog, history = plan_inputs(ctx, key)
    features = plan_features(ctx)
    report = plans.check_plan(args.get('plan'), catalog, history, ctx.config.familiar_movements_only, features)
    errors, notes = list(report['errors']), []
    problem = ctx.window_problem(day) if args.get('date') is not None else None
    if problem:
        errors.insert(0, problem)
    found_setup, setup_fields = setup_report(ctx, key, day.isoformat(), report['plan'] or args.get('plan'), catalog)
    errors.extend(found_setup)
    estimated, checked = minutes(report['estimatedSec']), False
    if not errors and report['plan'] is not None:
        try:
            checked, found, data = companion_check(ctx, key, day.isoformat(), report['plan'])
        except CompanionError as error:
            checked, found, data = False, [], None
            notes.append('the companion API could not check the plan (%s); it was checked here only' % error.kind)
        errors.extend(found)
        if checked and isinstance(data, dict):
            summary = data.get('summary') if isinstance(data.get('summary'), dict) else {}
            if whole(summary.get('estimatedMin')) is not None:
                estimated = whole(summary.get('estimatedMin'))
            if data.get('dailyLiftRoutes') is False:
                notes.append('this server cannot save Daily Lift plans yet (its trainer backend has no Daily Lift '
                              'slot)')
        elif not checked and not notes:
            notes.append('checked here only; this companion API has no plan check of its own')
    out = {'profile': key, 'date': day.isoformat(), 'ok': not errors, 'errors': errors,
           'warnings': report['warnings'], 'estimatedMin': estimated, 'workingSets': report['workingSets'],
           'blockCount': report['blockCount'], 'familiarMovementsOnly': bool(ctx.config.familiar_movements_only),
           'serverChecked': checked, 'movements': report['movements'], 'notes': notes,
           'planFeatures': sorted(features), 'warmUpSets': report['warmUpSets']}
    out.update(setup_fields)
    if not errors and report['plan'] is not None:
        out['plan'] = report['plan']
    return out


def guard_write(ctx, args):
    if ctx.config.read_only:
        raise ToolError('This server runs read-only; nothing was changed.')
    key, _ = ctx.resolve(args.get('profile'), write=True)
    day = ctx.day_arg(args.get('date'))
    problem = ctx.window_problem(day)
    if problem:
        raise ToolError(problem[0].upper() + problem[1:] + '. Nothing was changed.')
    return key, day.isoformat()


def guard_idle(ctx, key, day):
    """Never during a workout. Runs right before a write, with /v1/status read fresh (not from the cache): a workout
    in progress refuses every date; an unknown state (the companion does not say, or cannot be asked) refuses
    today's Daily Lift unless require_known_idle is turned off."""
    state = open_workout(ctx.status(fresh=True), key)
    if state is True:
        raise ToolError('A workout is in progress for profile "%s" on the trainer; try again after it ends. '
                        'Nothing was changed.' % key)
    if state is None and ctx.config.require_known_idle and day == ctx.today().isoformat():
        raise ToolError('The companion API cannot tell whether a workout is in progress for profile "%s" on the '
                        'trainer, so today\'s Daily Lift is not changed (require_known_idle). Nothing was changed. '
                        'Other dates can still be planned.' % key)


def create_daily_lift(ctx, args):
    key, day = guard_write(ctx, args)
    catalog, history = plan_inputs(ctx, key)
    report = plans.check_plan(args.get('plan'), catalog, history, ctx.config.familiar_movements_only,
                              plan_features(ctx))
    problems = list(report['errors'])
    if report['ok']:
        problems.extend(setup_report(ctx, key, day, report['plan'], catalog)[0])
    if problems:
        listed = '; '.join('%d) %s' % (i, e) for i, e in enumerate(problems, 1))
        raise ToolError('The plan was not saved. Fix these problems and try again: %s' % listed)
    plan = report['plan']
    entry, _ = assignment(ctx, key, day, 'Saving a Daily Lift is not available on this server')
    if entry is not None:
        checked, problems, data = companion_check(ctx, key, day, plan)
        if problems:
            raise ToolError('The plan was not saved: %s' % '; '.join(problems))
        same = checked and isinstance(data, dict) and data.get('workoutId') == entry.get('workoutId')
        if not same:
            raise ToolError('%s already has a Daily Lift ("%s", %s). Nothing was changed. To replace it, call '
                            'clear_daily_lift for %s first (the old workout stays in the library), then '
                            'create_daily_lift again.' % (day, text(entry.get('title')) or 'untitled',
                                                         entry_status(entry), day))
        return {'profile': key, 'date': day, 'result': 'unchanged', 'workoutId': ident(entry.get('workoutId')),
                'title': plan['title'], 'estimatedMin': minutes(report['estimatedSec']),
                'durationMin': minutes(entry.get('durationSec')), 'workingSets': report['workingSets'],
                'message': 'This exact plan is already the Daily Lift for %s; nothing changed.' % day}
    ctx.check_cancelled()
    body = dict(plan, provenance={'source': PROVENANCE_SOURCE})
    with ctx.write_lock:
        guard_idle(ctx, key, day)
        budget_day = ctx.today()
        ctx.budget.take(key, budget_day)
        try:
            # If-None-Match: * = only if the date is still empty (or holds this same plan): another client's Daily
            # Lift saved since the check above is never replaced.
            reply = ctx.client.request('POST', '/v1/profiles/%s/daily-lift/%s' % (key, day), body=body,
                                       route='/v1/profiles/{p}/daily-lift/{date}', write=True,
                                       headers={'If-None-Match': '*'})
        except CompanionError as error:
            ctx.client.forget('status')                  # the companion's write budget may have changed
            if error.kind not in UNKNOWN_OUTCOME:
                ctx.budget.refund(key, budget_day)
            if error.kind == 'precondition_failed':
                raise ToolError('%s already has a Daily Lift (it was saved by someone else just now). Nothing was '
                                'changed. Call get_daily_lift for %s to see it.' % (day, day))
            if error.kind == 'not_available':
                raise ToolError('Saving a Daily Lift is not available on this server%s. Nothing was saved.'
                                % detail(error))
            if error.kind == 'conflict':
                raise ToolError('The Daily Lift for %s cannot be changed now (%s); a workout may be in progress. '
                                'Nothing was saved.' % (day, error.message))
            if error.kind == 'unreachable':
                raise ToolError('The companion API did not answer (%s). The plan may or may not have been saved; '
                                'call get_daily_lift for %s before trying again.' % (error.message, day))
            if error.kind == 'rate_limited':
                raise ToolError('The companion API allows only a few Daily Lift changes per profile per day; '
                                'nothing was saved.')
            if error.kind in ('bad_request', 'forbidden'):
                raise ToolError('The companion API refused the plan: %s. Nothing was saved.'
                                % '; '.join(error.details or [error.message]))
            raise
    ctx.client.forget('status')
    data = reply.data if isinstance(reply.data, dict) else {}
    result = data.get('result')
    if result not in ('created', 'unchanged'):
        result = 'unchanged' if reply.status == 200 else 'created'
    message = ('Saved as the Daily Lift for %s. The trainer picks the weights.' if result == 'created'
               else 'This exact plan was already saved for %s; nothing changed.') % day
    return {'profile': key, 'date': day, 'result': result, 'workoutId': ident(data.get('workoutId')),
            'title': text(data.get('title'), plans.TITLE_MAX) or plan['title'],
            'estimatedMin': minutes(report['estimatedSec']), 'durationMin': minutes(data.get('durationSec')),
            'workingSets': report['workingSets'], 'message': message}


def replace_daily_lift(ctx, profile, day, expected, plan=None, workout_id=None):
    """Not an MCP tool (the model never gets it): put another version of a date's Daily Lift on the trainer in place
    of the one with id `expected` - the tier switch of the coach service. With `workout_id` an existing workout is
    assigned (PUT); else `plan` is checked like create_daily_lift and saved as a new workout that replaces the date's
    Daily Lift (POST without If-None-Match). One companion write either way. Refused (ToolError) when the date's Daily
    Lift is not `expected` any more, its workout started or was done, or a workout is open on the trainer.
    Returns {"workoutId", "result"}."""
    key, day = guard_write(ctx, {'profile': profile, 'date': day})
    entry, _ = assignment(ctx, key, day, 'Changing a Daily Lift is not available on this server')
    if entry is None or ident(entry.get('workoutId')) != expected:
        raise ToolError('The Daily Lift for %s was changed somewhere else, so it is kept. Nothing was changed.' % day)
    if entry_status(entry) != 'planned':
        raise ToolError('The Daily Lift for %s was already started or done. Nothing was changed.' % day)
    if workout_id is not None:
        body, method = {'workoutId': workout_id, 'provenance': {'source': PROVENANCE_SOURCE}}, 'PUT'
    else:
        catalog, history = plan_inputs(ctx, key)
        report = plans.check_plan(plan, catalog, history, ctx.config.familiar_movements_only, plan_features(ctx))
        problems = list(report['errors'])
        if report['ok']:
            problems.extend(setup_report(ctx, key, day, report['plan'], catalog)[0])
        if problems:
            raise ToolError('The plan was not saved: %s' % '; '.join(problems))
        body, method = dict(report['plan'], provenance={'source': PROVENANCE_SOURCE}), 'POST'
    ctx.check_cancelled()
    with ctx.write_lock:
        guard_idle(ctx, key, day)
        budget_day = ctx.today()
        ctx.budget.take(key, budget_day)
        try:
            reply = ctx.client.request(method, '/v1/profiles/%s/daily-lift/%s' % (key, day), body=body,
                                       route='/v1/profiles/{p}/daily-lift/{date}', write=True)
        except CompanionError as error:
            ctx.client.forget('status')
            if error.kind not in UNKNOWN_OUTCOME:
                ctx.budget.refund(key, budget_day)
            if error.kind == 'conflict':
                raise ToolError('The Daily Lift for %s cannot be changed now (%s); a workout may be in progress. '
                                'Nothing was changed.' % (day, error.message))
            if error.kind == 'rate_limited':
                raise ToolError('No Daily Lift change is left for %s today. Nothing was changed.' % key)
            if error.kind in ('bad_request', 'forbidden'):
                raise ToolError('The companion API refused the change: %s. Nothing was changed.'
                                % '; '.join(error.details or [error.message]))
            raise
    ctx.client.forget('status')
    data = reply.data if isinstance(reply.data, dict) else {}
    return {'workoutId': ident(data.get('workoutId')) or workout_id, 'result': data.get('result') or 'created'}


def create_custom_workout(ctx, profile, plan):
    """Not an MCP tool: the coach service saves a preview the person accepted to their Custom workouts. The plan is
    checked like a Daily Lift; no date's Daily Lift is touched. Returns {"workoutId", "title"}."""
    key, day = guard_write(ctx, {'profile': profile})
    catalog, history = plan_inputs(ctx, key)
    report = plans.check_plan(plan, catalog, history, ctx.config.familiar_movements_only, plan_features(ctx))
    if report['errors']:
        raise ToolError('The workout was not saved: %s' % '; '.join(report['errors']))
    with ctx.write_lock:
        if open_workout(ctx.status(fresh=True), key) is True:
            raise ToolError('A workout is in progress on the trainer. Save this one after it ends.')
        budget_day = ctx.today()
        ctx.budget.take(key, budget_day)
        try:
            reply = ctx.client.request('POST', '/v1/profiles/%s/custom-workouts' % key, body=report['plan'],
                                       route='/v1/profiles/{p}/custom-workouts', write=True)
        except CompanionError as error:
            ctx.client.forget('status')
            if error.kind not in UNKNOWN_OUTCOME:
                ctx.budget.refund(key, budget_day)
            if error.kind == 'rate_limited':
                raise ToolError('The trainer takes only a few new workouts a day, and today\'s are used up.')
            if error.kind in ('bad_request', 'forbidden'):
                raise ToolError('The trainer refused the workout: %s.' % '; '.join(error.details or [error.message]))
            raise
    ctx.client.forget('status')
    data = reply.data if isinstance(reply.data, dict) else {}
    if not ident(data.get('workoutId')):
        raise ToolError('The trainer did not say which workout it saved. Check Custom Workouts before trying again.')
    return {'workoutId': ident(data['workoutId']), 'title': text(data.get('title'), plans.TITLE_MAX)
            or report['plan']['title']}


def clear_daily_lift(ctx, args):
    key, day = guard_write(ctx, args)
    entry, _ = assignment(ctx, key, day, 'Clearing a Daily Lift is not available on this server')
    if entry is None:
        return {'profile': key, 'date': day, 'result': 'nothing_to_clear',
                'message': 'Nothing was assigned for %s; nothing changed.' % day}
    ctx.check_cancelled()
    with ctx.write_lock:
        guard_idle(ctx, key, day)
        budget_day = ctx.today()
        ctx.budget.take(key, budget_day)
        try:
            ctx.client.request('DELETE', '/v1/profiles/%s/daily-lift/%s' % (key, day),
                               route='/v1/profiles/{p}/daily-lift/{date}', write=True)
        except CompanionError as error:
            ctx.client.forget('status')
            if error.kind not in UNKNOWN_OUTCOME:
                ctx.budget.refund(key, budget_day)
            if error.kind == 'not_found':
                return {'profile': key, 'date': day, 'result': 'nothing_to_clear',
                        'message': 'Nothing was assigned for %s; nothing changed.' % day}
            if error.kind == 'not_available':
                raise ToolError('Clearing a Daily Lift is not available on this server%s. Nothing was changed.'
                                % detail(error))
            if error.kind == 'conflict':
                raise ToolError('The Daily Lift for %s cannot be cleared now (%s); a workout may be in progress. '
                                'Nothing was changed.' % (day, error.message))
            if error.kind == 'unreachable':
                raise ToolError('The companion API did not answer (%s). The assignment may or may not have been '
                                'cleared; call get_daily_lift for %s to check.' % (error.message, day))
            if error.kind == 'rate_limited':
                raise ToolError('The companion API allows only a few Daily Lift changes per profile per day; '
                                'nothing was changed.')
            raise
    ctx.client.forget('status')
    return {'profile': key, 'date': day, 'result': 'cleared',
            'message': 'The Daily Lift assignment for %s was removed; the workout itself stays in the library.' % day}


# ------------------------------------------------------------------------------------------------ the registry
class Tool:
    def __init__(self, name, title, description, input_schema, output_schema, annotations, handler, write=False,
                 deep_args=()):
        self.name = name
        self.title = title
        self.description = description
        self.input_schema = input_schema
        self.output_schema = output_schema
        self.annotations = annotations
        self.handler = handler
        self.write = write
        self.deep_args = tuple(deep_args)

    def definition(self):
        annotations = {'title': self.title}
        annotations.update(self.annotations)
        return {'name': self.name, 'title': self.title, 'description': self.description,
                'inputSchema': self.input_schema, 'outputSchema': self.output_schema, 'annotations': annotations}


INSTRUCTIONS = (
    'Training data from a home strength trainer, read through its companion API. Start with get_training_overview '
    '(or list_profiles when several profiles exist). Weights are pounds; weightBasis says what a weight means; '
    'volume counts every motor in use. To plan a Daily Lift: pick movements with canPlan=true from find_movements '
    '(doneByProfile=true), check the plan with validate_daily_lift_plan, then save it with create_daily_lift. Plans '
    'never contain weights or training modes; the trainer picks loads itself. get_daily_lift_settings gives the '
    'profile\'s split, goal, length and block setup rule (blockSetup "same": every movement of a block uses the same '
    'accessory, arm height and arm angle, as find_movements reports them).')


def build_tools(read_only=False):
    plan_arg = dict(plans.PLAN_SCHEMA)
    tools = [
        Tool('list_profiles', 'List profiles',
             'List the training profiles this server can read and whether each one may be changed. Call it when you '
             'do not know which profile to use.',
             inputs({}), LIST_PROFILES_OUT, READ_ONLY, list_profiles),
        Tool('get_training_overview', 'Training overview',
             'Summary of recent training for one profile: workouts, minutes and volume per week (pounds), recent '
             'workouts and movements, streak, preferences and muscle readiness when the server has them, whether a '
             'workout is in progress (null = unknown) and how many Daily Lift changes are left today. Start here '
             'before planning.',
             inputs({'profile': arg_profile(), 'days': arg_int(7, 90, 28, 'How many days back to summarise')}),
             OVERVIEW_OUT, READ_ONLY, training_overview),
        Tool('list_workouts', 'List workouts',
             'Completed workouts for one profile, newest first: date, title, type, target area, minutes, volume '
             '(pounds). Use get_workout for sets and weights.',
             inputs({'profile': arg_profile(), 'days': arg_int(1, 90, 14, 'How many days back to list'),
                     'limit': arg_int(1, 50, 20, 'Most workouts to return')}),
             LIST_WORKOUTS_OUT, READ_ONLY, list_workouts),
        Tool('get_workout', 'Get one workout',
             'One completed workout with every movement and set: reps and weight in pounds (weightBasis says what '
             'the weight means), top weight and volume per movement.',
             inputs({'profile': arg_profile(), 'activityId': arg_id('An activityId from list_workouts.')},
                    ['activityId']),
             GET_WORKOUT_OUT, READ_ONLY, get_workout),
        Tool('get_movement_history', 'Movement history',
             'Recent sessions of one movement for a profile (date, top weight in pounds, sets, reps, volume) plus '
             'best and latest estimated one-rep max in pounds.',
             inputs({'profile': arg_profile(), 'movementId': arg_id('A movementId from find_movements.'),
                     'limit': arg_int(1, 20, 8, 'Most sessions to return')}, ['movementId']),
             HISTORY_OUT, READ_ONLY, movement_history),
        Tool('find_movements', 'Find movements',
             'Search the movement catalog by words in the name, muscle group, body region or accessory. With '
             'doneByProfile=true only movements the profile has done are listed, newest first, and canPlan says '
             'which ones a Daily Lift plan may use.',
             inputs({'query': {'type': 'string', 'maxLength': 60,
                               'description': 'Words that must all appear in the movement name.'},
                     'muscleGroup': {'type': 'string', 'maxLength': 40,
                                     'description': 'Part of a muscle group name, as shown in results.'},
                     'bodyRegion': {'type': 'string', 'maxLength': 40,
                                    'description': 'Part of a body region name, as shown in results.'},
                     'accessory': {'type': 'string', 'maxLength': 40,
                                   'description': 'Part of an accessory name, as shown in results.'},
                     'onMachine': {'type': 'boolean',
                                   'description': 'Only movements that use (or do not use) the machine.'},
                     'doneByProfile': {'type': 'boolean', 'default': False,
                                       'description': 'Only movements the profile has done before.'},
                     'profile': arg_profile(),
                     'limit': arg_int(1, 50, 20, 'Most movements to return')}),
             FIND_OUT, READ_ONLY, find_movements),
        Tool('get_readiness', 'Muscle readiness',
             'Estimated muscle readiness (0-100, 100 = fully recovered) for a profile, with how it was estimated. '
             'Not every server has it.',
             inputs({'profile': arg_profile()}), READINESS_OUT, READ_ONLY, get_readiness),
        Tool('get_daily_lift', 'Get the Daily Lift',
             'The Daily Lift assigned to a profile for a date (default today): none, planned or completed, with '
             'its blocks.',
             inputs({'profile': arg_profile(), 'date': arg_date('The day to look at')}),
             GET_DAILY_OUT, READ_ONLY, get_daily_lift),
        Tool('get_daily_lift_settings', 'Daily Lift settings',
             'The Daily Lift settings of a profile and what they mean for a date (default today): split and the '
             'next day of its rotation, goal (strength, muscle or endurance), workout length in minutes and the block '
             'setup rule. Read-only; the settings are changed in the phone app. Needs companion API 2.1 or newer.',
             inputs({'profile': arg_profile(), 'date': arg_date('The day the settings are for')}),
             SETTINGS_OUT, READ_ONLY, get_daily_lift_settings),
        Tool('validate_daily_lift_plan', 'Check a Daily Lift plan',
             'Check a Daily Lift plan without saving anything. Returns ok, the problems to fix, estimated minutes, '
             'working sets and, with companion API 2.1 or newer, the block setup rule and each block\'s gear and arm '
             'position. Plans never contain weights; training modes only as the warmUpSet, lastSet, eccentric, chains and '
             'spotter fields, and only when the companion API takes them (planFeatures). The trainer picks loads '
             'itself.',
             inputs({'profile': arg_profile(), 'date': arg_date('The day the plan is for'), 'plan': plan_arg},
                    ['plan']),
             VALIDATE_OUT, READ_ONLY, validate_plan, deep_args=('plan',)),
        Tool('create_daily_lift', 'Save a Daily Lift',
             'Save a plan as the Daily Lift of a profile for a date (default today). This creates a new custom '
             'workout on the trainer and assigns it to that date; it never sets weights (modes only as the plan\'s mode '
             'fields, with a companion API that takes them). If the date '
             'already has a different Daily Lift nothing is changed; call clear_daily_lift first to replace it. '
             'Needs write permission for the profile.',
             inputs({'profile': arg_profile(), 'date': arg_date('The day to plan'), 'plan': plan_arg}, ['plan']),
             CREATE_OUT,
             {'readOnlyHint': False, 'destructiveHint': False, 'idempotentHint': True, 'openWorldHint': False},
             create_daily_lift, write=True, deep_args=('plan',)),
        Tool('clear_daily_lift', 'Clear a Daily Lift',
             'Remove the Daily Lift assignment of a profile for a date (default today). The workout itself stays '
             'in the library, and the trainer goes back to its usual Daily Lift for that day. Needs write '
             'permission for the profile.',
             inputs({'profile': arg_profile(), 'date': arg_date('The day to clear')}),
             CLEAR_OUT,
             {'readOnlyHint': False, 'destructiveHint': True, 'idempotentHint': True, 'openWorldHint': False},
             clear_daily_lift, write=True),
    ]
    return [t for t in tools if not (read_only and t.write)]
