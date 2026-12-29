"""The two versions of a day's Daily Lift, as the Daily Lift runner saved them, and switching the trainer between
them.

- "higher" is the plan as made and checked; "lower" is the lighter version cut from it (daily_policy.lower_tier) and
  checked by the server too. Either may be what the trainer shows; `current` says which.
- Files: <state_dir>/tiers/<profile ref>/<date>.json, owner-only. They hold the plans as sent to the companion
  (titles, movement ids), the day's Oura numbers and why a version was picked; never tokens.
- switch() changes the trainer with one companion write (tools.replace_daily_lift, the guards of the MCP write
  tools): never during a workout, never a day whose workout started or was done, and never a Daily Lift that someone
  else put there in the meantime. Each version keeps its own workout, so switching back assigns it again.
"""
import datetime as dt
import json
import os

from .daily_state import ensure_dir, ref_of, write_private

TIERS = ('higher', 'lower')
VERSION = 1
MAX_HISTORY = 20


class SwitchError(Exception):
    """kind: same (already that version), missing (no saved version), conflict (the day changed, was done, or a
    workout is open), unavailable (the trainer or companion could not be reached or refused)."""

    def __init__(self, kind, message):
        super().__init__(message)
        self.kind = kind
        self.message = message


def path_of(state_dir, key, day):
    return os.path.join(state_dir, 'tiers', ref_of(key), '%s.json' % day)


def load(state_dir, key, day):
    try:
        with open(path_of(state_dir, key, day), encoding='utf-8') as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) and data.get('v') == VERSION else None


def save(state_dir, key, day, record):
    folder = ensure_dir(os.path.join(state_dir, 'tiers', ref_of(key)))
    write_private(os.path.join(folder, '%s.json' % day), json.dumps(record, ensure_ascii=False).encode('utf-8'))


def now_iso():
    return dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat().replace('+00:00', 'Z')


def new_record(key, day, current, recommended, reason, numbers, plans_by_tier, workout_id=None, by='runner'):
    """plans_by_tier: {tier: {"sent": plan, "minutes": n, "trainerMinutes": n, "sets": n} or None}; the current
    version gets the saved workout's id."""
    versions = {t: (dict(plans_by_tier[t]) if plans_by_tier.get(t) else None) for t in TIERS}
    if versions.get(current) is not None:
        versions[current]['workoutId'] = workout_id
    return {'v': VERSION, 'profile': key, 'date': day, 'current': current, 'recommended': recommended, 'reason': reason,
            'oura': numbers, 'plans': versions, 'workoutId': workout_id,
            'decidedBy': by, 'history': [{'at': now_iso(), 'tier': current, 'workoutId': workout_id, 'by': by}]}


def other(tier):
    return 'lower' if tier == 'higher' else 'higher'


def alternate(record):
    """{"tier", "minutes", "sets"} of the version the trainer does not show, or None."""
    if not record or record.get('current') not in TIERS:
        return None
    tier = other(record['current'])
    version = (record.get('plans') or {}).get(tier)
    if not version:
        return None
    return {'tier': tier, 'minutes': version.get('minutes'), 'sets': version.get('sets')}


def switch(record, tier, replace, by='person'):
    """Put `tier`'s saved version on the trainer in place of the current one. replace(expected, plan, workout_id)
    -> new workout id makes the one companion write (tools.replace_daily_lift: it refuses when the day's Daily Lift is
    not `expected` any more, was started or done, or a workout is open) and raises SwitchError when it cannot. A
    version that was on the trainer before keeps its workout and is assigned again. Returns the new record (the
    caller saves it)."""
    if tier not in TIERS:
        raise SwitchError('missing', 'unknown version')
    if record.get('current') == tier:
        raise SwitchError('same', 'the trainer already shows that version')
    version = (record.get('plans') or {}).get(tier)
    if not version or not version.get('sent'):
        raise SwitchError('missing', 'there is no saved %s version for this day' % ('lighter' if tier == 'lower'
                                                                                     else 'full'))
    out = json.loads(json.dumps(record))
    current = (out.get('plans') or {}).get(out.get('current'))
    if current is not None and not current.get('workoutId'):
        current['workoutId'] = out.get('workoutId')
    new_id = replace(out.get('workoutId'), version['sent'], version.get('workoutId'))
    out['plans'][tier]['workoutId'] = new_id
    out['current'] = tier
    out['workoutId'] = new_id
    out['decidedBy'] = by
    out['history'] = (out.get('history') or [])[-(MAX_HISTORY - 1):] + [
        {'at': now_iso(), 'tier': tier, 'workoutId': new_id, 'by': by}]
    return out
