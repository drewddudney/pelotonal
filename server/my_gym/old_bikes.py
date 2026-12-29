"""Bike apps from before My Gym ask `/v1/bike...` and say things a little differently. They keep working on the same data."""

from . import race, workouts
from .calls import signed_in
from .checks import need
from .machines import allowed, require_current

PREFIX = '/v1/bike'
PLAIN = {'id': 'id', 'rider': 'person', 'revision': 'revision', 'completedAtMs': 'endedAtMs', 'durationMs': 'durationMs',
         'title': 'title', 'mode': 'mode'}
METRICS = {'measuredMs', 'workJoules', 'distanceMeters', 'averageCadence', 'maxWatts', 'averageHeart', 'maxHeart', 'zoneMs', 'zoneMax'}


def answers(path):
    return path == PREFIX or path.startswith(PREFIX + '/')


def answer(gym, method, path, headers, body):
    if (method, path) == ('POST', '/v1/bike/pair'):
        need(isinstance(body, dict), 'Enter the eight digits shown on the server')
        token = gym.machines.pair(body.get('code'), '', 'peloton-bike')
        return 201, {**_directory(gym, gym.machines.of(token)), 'token': token}
    own = signed_in(gym, headers)
    if (method, path) == ('GET', PREFIX):
        return 200, _directory(gym, own)
    if (method, path) == ('PUT', '/v1/bike/rides'):
        return 200, _upload(gym, own, body)
    need(False, 'Unknown path', 404)


def _directory(gym, own):
    home = gym.home
    with home.connect() as db:
        mine = allowed(require_current(db, own), home.people())
        found = race.settings(db, list(home.people()), mine, gym.month())
    settings = {'monthlyDollars': 0}            # the first apps refuse an answer without it
    if found.get('race') and found['race']['counts'] != 'move':
        settings['race'] = {name: found['race'][name] for name in ('counts', 'challenges', 'riders')}
    if found.get('goalMinutes'):
        settings['goalMinutes'] = found['goalMinutes']
    return {'version': 1, 'householdId': str(home.namespace), 'timeZone': home.home['timeZone'], 'settings': settings,
            'profiles': [{'key': key, 'name': row['displayName'], 'color': row['color'],
                          **({'bikeSlot': row['bikeSlot']} if 'bikeSlot' in row else {})}
                         for key, row in home.assigned('bike').items() if key in mine]}


def _ride(row):
    need(isinstance(row, dict) and not row.keys() - PLAIN.keys() - METRICS, 'Unexpected fields in request')
    return {**{new: row[old] for old, new in PLAIN.items() if old in row}, 'metrics': {key: row[key] for key in METRICS if key in row}}


def _upload(gym, own, body):
    need(isinstance(body, dict) and not body.keys() - {'items', 'deleted', 'preferences'}, 'Unexpected fields in request')
    items, deleted, wishes = (body.get(name, []) for name in ('items', 'deleted', 'preferences'))
    need(all(isinstance(rows, list) for rows in (items, deleted, wishes)) and all(isinstance(row, dict) for row in [*items, *deleted, *wishes]),
         'Use lists of rides, deletions and preferences')
    need(items or deleted or wishes, 'Send up to 100 ride changes or profile settings')
    with gym.home.connect() as db:
        mine = allowed(require_current(db, own), gym.home.people())
    for row in [*items, *deleted, *wishes]:
        need(isinstance(row.get('rider'), str), 'Expected a rider key')
        need(row['rider'] in mine, 'That rider is not assigned to this bike', 403)
    done = workouts.upload(gym.home, own, {
        'items': [_ride(row) for row in items], 'deleted': [{'id': row.get('id'), 'person': row['rider']} for row in deleted],
        'goals': [{'person': row['rider'], 'minutes': row.get('goalMinutes', 0)} for row in wishes]},
        gym.home.people(), gym.clock(), gym.zone)
    return {'accepted': done['accepted'], 'preferences': done['goals']}
