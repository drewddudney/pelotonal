"""What the trainer shows of the other machines. Read only, in the trainer's own server. `db` is None in a home without them."""
import hashlib

from gym.checks import Missing

from . import looks, week, workouts
from .checks import ApiError, dump
from .machines import KINDS


def _faces(directory, db, key_for):
    photos = looks.photos(db) if db else {}
    return [{'id': row['id'], 'nativeUserId': row['nativeUserId'], 'name': row['name'], 'initials': looks.initials(row['name']),
             'color': row['color'], 'photo': photos.get(key_for(row['id']))}
            for row in looks.colored([dict(row, name=row['displayName']) for row in directory])]


def people(directory, db, key_for):
    rows = _faces(directory, db, key_for)
    rev = hashlib.sha256(dump([looks.PALETTE, rows]).encode()).hexdigest()[:32]
    return {'version': 1, 'rev': rev, 'palette': looks.PALETTE, 'people': rows}


def photo(directory, db, key_for, uid):
    """(etag, JPEG)"""
    profile = next((row['id'] for row in directory if row['nativeUserId'] == uid), None)
    try:
        if db and profile:
            etag, _, jpeg = looks.photo(db, key_for(profile))
            return etag, jpeg
    except ApiError:
        pass
    raise Missing('There is no picture')


def week_of(db, key, lifts, now, has_trainer):
    """The week of one person. `now` in the time zone of the home."""
    here = ['tonal'] if has_trainer else []
    if db is None:
        return week.week((), (), lifts, KINDS, here, {}, now)
    here = [row[0] for row in db.execute('SELECT kind FROM machines WHERE removed IS NULL ORDER BY added,rowid')] or here
    kept, ended, goals = workouts.of(db, key, now)
    return week.week(kept, ended, lifts, KINDS, list(dict.fromkeys(here)), goals, now)
