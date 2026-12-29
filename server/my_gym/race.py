"""A race between the riders of a home, month by month. There is none until somebody turns it on.

The rules of a month stay with it: another rule begins with a month of its own, and what was won before stays as it was. The bike
and the phones work out the scores themselves; here is only what they go by. For `move` each rider's own phone also sends the one
number of the red Move ring for the month.
"""
import datetime as dt
import json

from .checks import need, person_of, whole
from .machines import KINDS
from .tables import MONTH, keep_note, note
from .workouts import RODE

COUNTS = ('distance', 'calories', 'time', 'rides', 'points', 'move')
NONE = 'none'
LATE = 300_000


def month_of(value):
    need(isinstance(value, str) and MONTH.fullmatch(value), 'A month looks like 2027-01')
    return value


def rules(db):
    return [{'from': row['month'], 'counts': row['counts'], 'challenges': bool(row['challenges']), 'dollars': row['dollars'],
             'percent': json.loads(row['percent'])} for row in db.execute('SELECT * FROM race_rules ORDER BY month')]


def at(rows, month):
    """The rule of a month, None when nobody raced in it."""
    found = [row for row in rows if row['from'] <= month]
    return found[-1] if found and found[-1]['counts'] != NONE else None


def monday(value):
    try:
        found = dt.date.fromisoformat(value)
    except (TypeError, ValueError):
        found = None
    need(found and found.weekday() == 0 and found.isoformat() == value, 'Weekly challenges begin on a Monday, like 2030-02-11')
    return value


def change(db, people, month, counts, challenges=False, dollars=0, percent=None, riders=None, began=None):
    """The rule from this month on. counts None: no race any more. riders None: everybody who rides here. began: the Monday of the
    first weekly challenges, for a home whose first ones came in the middle of a month."""
    month_of(month)
    need(counts is None or counts in COUNTS, 'A race counts one of: ' + ', '.join(COUNTS))
    need(type(challenges) is bool, 'Weekly challenges are on or off')
    whole(dollars, 'prize', 0, 100_000)
    need(percent is None or isinstance(percent, dict), 'Invalid percentages')
    percent = {person_of(key, people): whole(value, 'percentage', 1, 100) for key, value in (percent or {}).items()}
    if riders is not None:
        need(isinstance(riders, list) and len(set(riders)) == len(riders) > 1, 'A race needs two riders')
        riders = [person_of(key, people) for key in riders]
    if began is not None:
        keep_note(db, 'challengesFrom', monday(began))
    db.execute('DELETE FROM race_rules WHERE month>=?', (month,))
    if counts:
        db.execute('INSERT INTO race_rules VALUES(?,?,?,?,?)', (
            month, counts, challenges, dollars, json.dumps({key: value for key, value in percent.items() if value != 100})))
        keep_note(db, 'racers', riders)
    elif db.execute('SELECT 1 FROM race_rules WHERE counts!=?', (NONE,)).fetchone():
        db.execute('INSERT INTO race_rules VALUES(?,?,0,0,?)', (month, NONE, '{}'))


def riders(db, people):
    """Who may ride on a bike of this home. Without a connected bike: who ever rode, so that removing one ends no race."""
    found = set()
    for row in db.execute("SELECT kind,people FROM machines WHERE removed IS NULL AND link='code' AND digest IS NOT NULL"):
        if KINDS.get(row['kind'], {}).get('mark') == 'ride':
            found |= set(people) if row['people'] is None else set(json.loads(row['people']))
    found = found or {row[0] for row in db.execute(
        'SELECT DISTINCT person FROM workouts WHERE summary IS NOT NULL AND kind IN (%s)' % ','.join('?' * len(RODE)), RODE)}
    chosen = note(db, 'racers')
    return [key for key in people if key in found and (chosen is None or key in chosen)]


def current(db, people, month):
    """The race as the settings show it, or None."""
    rows = rules(db)
    now = at(rows, month)
    began = note(db, 'challengesFrom')
    return now and {'counts': now['counts'], 'challenges': now['challenges'], 'riders': riders(db, people), 'months': rows,
                    **({'challengesFrom': began} if began else {})}


def settings(db, people, sees, month):
    """What the devices get. Each works out the race from the rides it may see; one that may not see every rider would show another
    winner, so it gets no race and does not learn that there are more people."""
    out = {}
    race = current(db, people, month)
    if race and len(race['riders']) > 1 and set(race['riders']) <= set(sees):
        out['race'] = race
        if any(row['counts'] == 'move' for row in race['months']):
            out['move'] = [{'rider': row['person'], 'month': row['month'], 'calories': row['calories'], 'at': row['at']}
                           for row in db.execute('SELECT * FROM move ORDER BY month,person') if row['person'] in race['riders']]
        if any(row['dollars'] for row in race['months']):
            out['funds'] = {row['person']: {'name': row['name'], 'target': row['target']}
                            for row in db.execute('SELECT * FROM funds') if row['person'] in race['riders']}
    goals = {row['person']: row['minutes'] for row in db.execute(
        'SELECT person,minutes FROM goals WHERE kind IN (%s)' % ','.join('?' * len(RODE)), RODE) if row['person'] in sees}
    if goals:
        out['goalMinutes'] = goals
    club = note(db, 'club')
    if club:
        out['club'] = club
    return out


def move(db, person, body, now, zone):
    """A month of the red Move ring, as this person's own phone read it. Only while the race goes by it."""
    need(isinstance(body, dict) and body.keys() == {'month', 'calories', 'at'}, 'Send month, calories and at')
    month, limit = month_of(body['month']), int(now * 1000)
    calories, read = whole(body['calories'], 'calories', 1, 1_000_000), min(whole(body['at'], 'time', 1, 2 ** 53 - 1), limit)
    need(month <= dt.datetime.fromtimestamp(now + LATE / 1000, zone).strftime('%Y-%m'), 'This month has not begun')
    rule = at(rules(db), month)
    need(rule and rule['counts'] == 'move', 'The race does not go by the Move ring in this month', 409)
    return {'kept': bool(db.execute('''INSERT INTO move VALUES(?,?,?,?) ON CONFLICT(person,month) DO UPDATE
        SET calories=excluded.calories, at=excluded.at WHERE excluded.at>=move.at''', (person, month, calories, read)).rowcount)}
