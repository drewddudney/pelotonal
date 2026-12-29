"""Away (a vacation, a trip): from the day a person leaves until the day they come back, the runner prepares a phone gym workout
instead of a trainer assignment, and the coach service sends no morning notice for those days. Python 3 stdlib only.

One owner-only JSON file per profile, <state_dir>/away/<profile ref>.json, written by the coach service (the phone
app's plane button) and read by the runner:

  {"v": 1, "from": "2032-12-11", "back": "2032-12-18", "at": "2032-12-11T15:02:00Z"}

Away covers `from` <= date < `back`: the runner plans again on the morning of `back`. A Daily Lift made before the
person left is kept. A record whose `back` has come counts for nothing and goes at the next write.
"""
import datetime as dt
import json
import os
import re
import time

from .daily_state import ensure_dir, ref_of, write_private

VERSION = 1
MAX_DAYS = 90               # the longest time away, from leaving to coming back
DATE_RE = re.compile(r'^\d{4}-\d{2}-\d{2}$')


class AwayError(ValueError):
    """A time away that can't be saved; the message is for the person."""


def path_of(state_dir, key):
    return os.path.join(state_dir, 'away', '%s.json' % ref_of(key))


def _date(value):
    if not isinstance(value, str) or not DATE_RE.match(value):
        return None
    try:
        return dt.date.fromisoformat(value)
    except ValueError:
        return None


def load(state_dir, key):
    """The saved record, or None (no file, or one that can't be read: never away by mistake)."""
    try:
        with open(path_of(state_dir, key), encoding='utf-8') as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return None
    if not isinstance(data, dict) or _date(data.get('from')) is None or _date(data.get('back')) is None:
        return None
    return data


def covers(record, day):
    """Whether the person is away on `day` (an ISO date)."""
    start, back, when = _date((record or {}).get('from')), _date((record or {}).get('back')), _date(day)
    return bool(start and back and when) and start <= when < back


def view(record, today):
    """The record as the app shows it on `today`: {"from", "back", "away", "days"}, or None when it is over. `away`
    = away today; `days` = days until they are back."""
    start, back, now = _date((record or {}).get('from')), _date((record or {}).get('back')), _date(today)
    if not (start and back and now) or back <= now:
        return None
    return {'from': record['from'], 'back': record['back'], 'away': start <= now, 'days': (back - now).days}


def save(state_dir, key, back, today, start=None, clock=time.time):
    """Save a time away from `start` (default today) until `back`; returns its view. Raises AwayError."""
    back_day, now = _date(back), _date(today)
    start_day = _date(start) if start is not None else now
    if back_day is None or start_day is None or now is None:
        raise AwayError('Send {"back": "YYYY-MM-DD"} (and "from" when leaving later)')
    if start_day < now:
        raise AwayError('The day you leave can\'t be in the past')
    if back_day <= start_day:
        raise AwayError('The day you\'re back must be after the day you leave')
    if (back_day - start_day).days > MAX_DAYS:
        raise AwayError('A time away can be at most %d days' % MAX_DAYS)
    record = {'v': VERSION, 'from': start_day.isoformat(), 'back': back_day.isoformat(),
              'at': dt.datetime.fromtimestamp(clock(), dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')}
    path = path_of(state_dir, key)
    ensure_dir(os.path.dirname(path))
    write_private(path, (json.dumps(record, indent=2) + '\n').encode('utf-8'))
    return view(record, today)


def clear(state_dir, key):
    """Back early (or never left): the record goes. Returns whether there was one."""
    try:
        os.remove(path_of(state_dir, key))
        return True
    except FileNotFoundError:
        return False
