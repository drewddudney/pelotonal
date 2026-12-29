"""Finished workouts of every machine but the trainer, whose lifts stay with its own server. A machine may send the same ones
again and again: the newest revision counts, and what was deleted stays deleted.
"""
import base64
import datetime as dt
import json
import re

from . import week
from .checks import Refused, dump, need, person_of, whole
from .machines import KINDS, allowed, require_current

CHANGES = 100                   # in one request
PER_MACHINE = 10000             # distinct ids, including deletion records
PER_DAY = 50                    # finished workouts of one kind for one person on one local day
DAY_MS = 86_400_000
LATE = 300_000                  # a machine's clock may be so many milliseconds ahead
FIELDS = {'id', 'person', 'revision', 'endedAtMs', 'durationMs', 'title', 'mode', 'metrics'}
LIMITS = {'averageCadence': 500, 'maxWatts': 2500, 'calories': 20000, 'climbMeters': 10000, 'strokes': 200000,
          'volumeLb': 1000000, 'sets': 1000, 'reps': 50000}
PAGE = 100
CHART = 180_000                 # bytes of a ride's chart
HEARTS = {'averageHeart': 30, 'maxHeart': 30, 'zoneMax': 120}


def _of(row, people):
    """(id, person). A machine must not lose its link over somebody who moved out, so this is a 400 and not a 403."""
    ident = row.get('id')
    need(isinstance(ident, str) and re.fullmatch(r'[A-Za-z0-9_-]{1,128}', ident), 'Invalid workout id')
    return ident, person_of(row.get('person'), people)


def _text(value, what, longest):
    need(isinstance(value, str), 'Invalid ' + what)
    return ' '.join(''.join(c if c.isprintable() else ' ' for c in value).split())[:longest]


def clean(row, people, now):
    """One finished workout, checked: (id, person, revision, ended, the rest as JSON). now in ms."""
    need(isinstance(row, dict) and not row.keys() - FIELDS, 'Unexpected fields')
    ident, person = _of(row, people)
    revision = whole(row.get('revision', 1), 'revision', 1, 2 ** 53 - 1)
    ended = whole(row.get('endedAtMs'), 'end', 1, 2 ** 53 - 1)
    duration = whole(row.get('durationMs'), 'duration', 1000, DAY_MS)
    metrics = row.get('metrics', {})
    need(isinstance(metrics, dict) and len(metrics) <= 40, 'Invalid metrics')
    longest = duration + 2000
    measured = whole(metrics.get('measuredMs', duration), 'measuredMs', 0, longest)
    top = {**LIMITS, 'measuredMs': longest, 'workJoules': measured * 2.5,       # 2500 W and 35.6 m/s, as on the bike
           'distanceMeters': measured * 35.6 / 1000 + 1}
    for key, value in metrics.items():
        if key == 'zoneMs':
            need(isinstance(value, list) and len(value) == 5 and
                 sum(whole(part, 'zone', 0, longest) for part in value) <= longest, 'Invalid zones')
        elif key in HEARTS:
            whole(value, key, HEARTS[key], 230)
        else:                                       # one we do not know is kept, but neither added up nor shown
            need(re.fullmatch(r'[a-z][A-Za-z0-9]{0,39}', key) and type(value) in (int, float) and 0 <= value <= top.get(key, 1e12),
                 'Invalid ' + (key if key in top else 'metric'))
    need(metrics.get('averageHeart', 0) <= metrics.get('maxHeart', 230), 'The average heart rate is above the highest')
    need(ended <= now + LATE, 'This workout is ahead of the home clock. Try again later', 503)
    return ident, person, revision, ended, dump({
        'durationMs': duration, 'title': _text(row.get('title') or '', 'title', 256),
        'mode': _text(row.get('mode') or '', 'mode', 40), 'metrics': metrics})


def keep(db, machine, now, reserve, ident, person, revision=0, ended=0, summary=None):
    """Accept a retry, or a replacement machine after removal. Return False for an obsolete upload."""
    old = db.execute('SELECT s.*,m.removed FROM workouts s JOIN machines m ON m.id=s.machine WHERE s.id=?', (ident,)).fetchone()
    new_owner = not old or old['machine'] != machine['id']
    if old:
        need((old['kind'], old['person']) == (machine['kind'], person) and (not new_owner or old['removed'] is not None),
             'This workout belongs to another person or machine', 409)
        if old['summary'] is None:
            return summary is None
        if summary is not None:
            need(old['revision'] != revision or (old['ended'], old['summary']) == (ended, summary),
                 'A changed workout needs a later revision', 409)
            if old['revision'] > revision:
                return False
            if old['revision'] == revision and not new_owner:
                return True
    reserve(new_owner, person, ended if summary and (not old or ended != old['ended']) else None)
    db.execute('INSERT OR REPLACE INTO workouts VALUES(?,(SELECT COALESCE(MAX(seq),0)+1 FROM workouts),?,?,?,?,?,?,?)',
               (ident, machine['id'], machine['kind'], person, revision, ended, summary, now))
    if summary is None:
        db.execute('DELETE FROM charts WHERE workout=?', (ident,))
    return True


def upload(home, machine, body, people, now, zone=dt.timezone.utc):
    """All changes of one request or none. `now` is in seconds."""
    need(isinstance(body, dict) and not body.keys() - {'items', 'deleted', 'goals', 'funds'}, 'Unexpected fields')
    items, deleted, goals, funds = lists = [body.get(name, []) for name in ('items', 'deleted', 'goals', 'funds')]
    need(all(isinstance(rows, list) for rows in lists), 'Send lists')
    need(sum(map(len, lists)) <= CHANGES, 'Send at most %d changes at once' % CHANGES)
    items = [clean(row, people, int(now * 1000)) for row in items]
    for row in [*deleted, *goals, *funds]:
        need(isinstance(row, dict), 'Send lists of objects')
    deleted = [_of(row, people) for row in deleted]
    goals = [(person_of(row.get('person'), people), whole(row.get('minutes'), 'goal', 0, 10080)) for row in goals]
    funds = [(person_of(row.get('person'), people), _text(row.get('name') or '', 'name', 60),
              whole(row.get('target', 0), 'target', 0, 1_000_000)) for row in funds]
    ignored, days, added = [], set(), False

    def reserve(new_owner, person, ended):
        nonlocal added
        added |= new_owner
        if ended is not None:
            days.add((person, dt.datetime.fromtimestamp(ended / 1000, zone).date()))

    with home.connect(write=True) as db:
        machine = require_current(db, machine)
        may = allowed(machine, people)
        for person in {row[1] for row in [*items, *deleted]} | {row[0] for row in [*goals, *funds]}:
            need(person in may, 'This person does not use this machine')
        for row in [*items, *deleted]:
            if not keep(db, machine, int(now), reserve, *row):
                ignored.append(row[0])
        # Check the final batch, so moving or deleting an existing workout can free a place on that day.
        if added:
            need(not db.execute('SELECT 1 FROM workouts WHERE machine=? LIMIT 1 OFFSET ?',
                                (machine['id'], PER_MACHINE)).fetchone(),
                 'This machine has reached the limit of %d workout ids' % PER_MACHINE, 409)
        for person, day in days:
            start = dt.datetime.combine(day, dt.time(), zone)
            span = (int(start.timestamp() * 1000), int((start + week.DAY).timestamp() * 1000))
            need(not db.execute('SELECT 1 FROM workouts WHERE person=? AND kind=? AND summary IS NOT NULL '
                                'AND ended>=? AND ended<? LIMIT 1 OFFSET ?', (person, machine['kind'], *span, PER_DAY)).fetchone(),
                 'At most %d workouts of one kind per person each day' % PER_DAY, 409)
        for person, minutes in goals:
            db.execute('DELETE FROM goals WHERE person=? AND kind=?', (person, machine['kind']))
            if minutes:
                db.execute('INSERT INTO goals VALUES(?,?,?)', (person, machine['kind'], minutes))
        for person, name, target in funds:
            db.execute('DELETE FROM funds WHERE person=?', (person,))
            if name or target:
                db.execute('INSERT INTO funds VALUES(?,?,?)', (person, name, target))
    return {'accepted': len(items) + len(deleted), 'goals': len(goals), 'funds': len(funds), **({'ignored': ignored} if ignored else {})}


def news(db, machine, people, after, limit):
    """What this home learned about workouts on this kind of machine, in that order. A new machine begins at 0 and gets them all."""
    rows = db.execute('SELECT w.*, c.workout IS NOT NULL AS chart FROM workouts w LEFT JOIN charts c ON c.workout=w.id '
                      'WHERE w.kind=? AND w.seq>? ORDER BY w.seq LIMIT ?', (machine['kind'], after, limit + 1)).fetchall()
    may, items = allowed(machine, people), []
    for row in rows[:limit]:
        if row['person'] not in may:
            continue
        head = {'seq': row['seq'], 'id': row['id'], 'person': row['person']}
        if row['summary'] is None:
            items.append({**head, 'deleted': True})
        else:
            items.append({**head, 'revision': row['revision'], 'endedAtMs': row['ended'], **json.loads(row['summary']),
                          **({'trace': True} if row['chart'] else {})})
    return {'items': items, 'next': rows[:limit][-1]['seq'] if rows else after, 'more': len(rows) > limit}


def keep_chart(db, machine, ident, body):
    """The chart of a ride, as the bike packed it. Nobody here opens it."""
    need(isinstance(body, dict) and isinstance(body.get('trace'), str), 'Send {"trace": "<base64>"}')
    try:
        data = base64.b64decode(body['trace'], validate=True)
    except ValueError:
        raise Refused(400, 'Send the chart as base64') from None
    need(0 < len(data) <= CHART, 'This chart is too large', 413)
    row = db.execute('SELECT machine,summary FROM workouts WHERE id=?', (ident,)).fetchone()
    need(row and row['summary'] is not None and row['machine'] == machine['id'], 'This machine has no such workout', 404)
    db.execute('INSERT OR REPLACE INTO charts VALUES(?,?)', (ident, data))
    return {'kept': True}


def chart(db, ident, people):
    row = db.execute('SELECT c.data FROM charts c JOIN workouts w ON w.id=c.workout '
                     'WHERE w.id=? AND w.summary IS NOT NULL AND w.person IN (%s)' % _marks(people), (ident, *people)).fetchone()
    need(row, 'There is no chart', 404)
    return {'trace': base64.b64encode(row['data']).decode()}


# ---------------------------------------------------------------- the rides, for phones
def _marks(values):
    return ','.join('?' * len(values))


RODE = sorted(key for key, kind in KINDS.items() if kind['mark'] == 'ride')
_RIDES = (' FROM workouts w LEFT JOIN charts c ON c.workout=w.id WHERE w.summary IS NOT NULL AND w.kind IN (%s) AND w.person IN '
          % _marks(RODE))


def ride(row):
    kept = json.loads(row['summary'])
    ended = dt.datetime.fromtimestamp(row['ended'] / 1000, dt.timezone.utc).isoformat(timespec='milliseconds').replace('+00:00', 'Z')
    return {'id': row['id'], 'rider': row['person'], 'completedAt': ended, 'durationMs': kept['durationMs'],
            **kept['metrics'], **{name: kept[name] for name in ('title', 'mode') if kept.get(name)},
            **({'trace': True} if row['chart'] else {})}


def rides(db, people, limit, offset):
    """(how many there are, this page of them), the newest first."""
    where, values = _RIDES + '(%s)' % _marks(people), [*RODE, *people]
    total = db.execute('SELECT count(*)' + where, values).fetchone()[0]
    rows = db.execute('SELECT w.*, c.workout IS NOT NULL AS chart' + where + ' ORDER BY w.ended DESC, w.id LIMIT ? OFFSET ?',
                      [*values, limit, offset])
    return total, [ride(row) for row in rows]


def rode_since(db, person, since):
    """For the posts to friends: the rides finished after `since` (milliseconds, None for none), and the ids of the deleted ones."""
    gone = [row[0] for row in db.execute('SELECT id FROM workouts WHERE person=? AND summary IS NULL AND kind IN (%s)' % _marks(RODE),
                                         (person, *RODE))]
    rows = () if since is None else db.execute('SELECT w.*, c.workout IS NOT NULL AS chart' + _RIDES
                                               + '(?) AND w.ended>=? ORDER BY w.ended', (*RODE, person, since))
    return [ride(row) for row in rows], gone


def of(db, person, now):
    """Read both iterators in the caller's snapshot. Even a large pre-limit database fits in memory."""
    since = dt.datetime.combine(week.first(now), dt.time(), now.tzinfo).timestamp() * 1000
    # Accept a machine's clock skew on upload, but never mark tomorrow as an active day.
    through = int(now.timestamp() * 1000)
    ended = db.execute('SELECT ended FROM workouts WHERE person=? AND summary IS NOT NULL AND ended<=? ORDER BY ended DESC',
                       (person, through))

    def workouts():
        query = 'SELECT id,kind,ended,summary FROM workouts WHERE person=? AND summary IS NOT NULL AND ended<=? '
        order = 'ORDER BY ended DESC,id'
        count = 0
        for row in db.execute(query + 'AND ended>=? ' + order, (person, through, since)):
            count += 1
            yield unpack(row)
        # Limit in SQL, including when many older recordings have the very same end time.
        if count < week.NEWEST:
            for row in db.execute(query + 'AND ended<? ' + order + ' LIMIT ?', (person, through, since, week.NEWEST - count)):
                yield unpack(row)

    def unpack(row):
        return {'id': row['id'], 'kind': row['kind'], 'ended': row['ended'], **json.loads(row['summary'])}

    goals = db.execute('SELECT kind,minutes FROM goals WHERE person=?', (person,)).fetchall()
    return workouts(), (row[0] for row in ended), {row['kind']: row['minutes'] for row in goals}
