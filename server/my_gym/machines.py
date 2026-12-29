"""The machines of a home. What a rower is stands in kinds.json; the one in this home is a row here.

A machine signs in once with a code of eight digits and has its own token from then on. Codes and tokens are kept as hashes only.
Removing a machine ends its token and keeps its workouts.
"""
from dataclasses import dataclass, field
import hashlib
import hmac
import json
from pathlib import Path
import re
import secrets
import time
import uuid

from . import week
from .checks import Refused, label, need

KINDS = {kind['key']: kind for kind in json.loads(Path(__file__).with_name('kinds.json').read_bytes())}
SHOWN = ('key', 'name', 'maker', 'category', 'mark', 'glow', 'art', 'connect', 'steps')
CODE_LIFE, TRIES = 600, 5
ON, AWAY = 600, 14 * 86400      # seconds since a machine was seen: it is on, it is not there any more
SEEN = 60                       # how exactly that is written down
MOST = 32


@dataclass(frozen=True)
class Issued:
    """The result of this particular add or renewal, even if another screen asks for a code next."""
    machine: str
    pairing: str | None = None
    code: str | None = field(default=None, repr=False)


def digest(secret):
    return hashlib.sha256(secret.encode()).hexdigest()


def require_current(db, machine):
    """Authorize the token in the same snapshot as the private data or the write."""
    current = machine and db.execute('SELECT * FROM machines WHERE id=? AND digest=? AND removed IS NULL',
                                    (machine['id'], machine['digest'])).fetchone()
    need(current, 'Connect this machine again', 401)
    return current


def can_add(kind):
    return kind['connect'] != ['backend']


def kinds():
    return [{**{name: kind[name] for name in SHOWN}, 'canAdd': can_add(kind)} for kind in KINDS.values()]


def describe(row, now, day, waiting, there, last):
    """(state, the line under its name). day: the date of a time at home. waiting: a code is open for it. there: the
    trainer’s server answers. last: what was done on it most recently, 'Sam rode yesterday', or ''."""
    state = {'backend': 'ready' if there else 'away', 'hand': 'hand'}.get(row['link'])
    if state is None:
        gone = now - (row['seen'] or 0)
        state = 'new' if row['digest'] is None else 'on' if gone < ON else 'away' if gone > AWAY else 'ready'
    if state == 'new':
        return state, 'Waiting for its code' if waiting else 'Not connected yet'
    if state == 'away':
        return state, 'Does not answer' if row['link'] == 'backend' else 'Last seen ' + week.when(day(row['seen']), day(now))
    words = {'ready': 'Ready', 'on': 'On now', 'hand': '' if last else 'No workouts yet'}[state]
    return state, ' · '.join(filter(None, (words, last)))


class Machines:
    def __init__(self, home, clock=time.time):
        self.home, self.clock, self._deadline = home, clock, (None, 0)

    def _expiry(self, ident, expires):
        # A clock correction must not renew an open code. Recover only the remaining lifetime after a restart.
        left = expires - self.clock()
        return ident, time.monotonic() + (left if 0 < left <= CODE_LIFE else 0)

    def here(self, db):
        return db.execute('SELECT * FROM machines WHERE removed IS NULL ORDER BY added,rowid').fetchall()

    def _insert(self, db, kind, name, room, link):
        ident = 'm' + uuid.uuid4().hex
        db.execute('INSERT INTO machines(id,kind,name,room,link,added) VALUES(?,?,?,?,?,?)',
                   (ident, kind, name, room, link, int(self.clock())))
        return ident

    def _row(self, db, ident):
        row = db.execute('SELECT * FROM machines WHERE id=? AND removed IS NULL', (ident,)).fetchone() if isinstance(ident, str) else None
        need(row, 'This machine is not here any more', 404)
        return row

    def trainer(self):
        """The trainer this server is for. Nobody has to add it."""
        with self.home.connect(write=True) as db:
            if not any(row['link'] == 'backend' for row in self.here(db)):
                self._insert(db, 'tonal', KINDS['tonal']['name'], '', 'backend')

    def add(self, kind, name=None, room=None):
        """The new machine and, when it connects on its own, its first code."""
        found = KINDS.get(kind) if isinstance(kind, str) else None
        need(found, 'Choose a machine from the list')
        need(can_add(found), '%s shows up here by itself' % found['name'], 409)
        name = found['name'] if name is None else label(name, 'A name', 40)
        room = '' if room is None else label(room, 'A room', 40, 0)
        with self.home.connect(write=True) as db:
            need(len(self.here(db)) < MOST, 'More machines than that do not fit in one gym', 409)
            ident = self._insert(db, kind, name, room, found['connect'][0])
            return self._code(db, ident) if found['connect'][0] == 'code' else Issued(ident)

    def edit(self, ident, name=None, room=None):
        with self.home.connect(write=True) as db:
            row = self._row(db, ident)
            db.execute('UPDATE machines SET name=?,room=? WHERE id=?', (
                row['name'] if name is None else label(name, 'A name', 40),
                row['room'] if room is None else label(room, 'A room', 40, 0), ident))

    def limit(self, ident, people):
        """Only these people on this machine; None: everybody of this home, whoever moves in later too."""
        need(people is None or people, 'Choose at least one person')
        with self.home.connect(write=True) as db:
            need('code' in KINDS.get(self._row(db, ident)['kind'], {}).get('connect', ()), 'This machine has no list of people', 409)
            db.execute('UPDATE machines SET people=? WHERE id=?', (people and json.dumps(people), ident))

    def _code(self, db, ident):
        issued = Issued(ident, uuid.uuid4().hex, '%08d' % secrets.randbelow(10 ** 8))
        expires = int(self.clock()) + CODE_LIFE
        db.execute('INSERT OR REPLACE INTO machine_code(singleton,machine,digest,expires,attempts,id) VALUES(1,?,?,?,?,?)',
                   (ident, digest(issued.code), expires, TRIES, issued.pairing))
        self._deadline = self._expiry(issued.pairing, expires)
        return issued

    def code(self, ident):
        """A new code, the only one that counts. The machine keeps its token until the code is used."""
        with self.home.connect(write=True) as db:
            need('code' in KINDS.get(self._row(db, ident)['kind'], {}).get('connect', ()), 'This machine does not sign in with a code', 409)
            return self._code(db, ident)

    def cancel(self, pairing_id=None):
        with self.home.connect(write=True) as db:
            if pairing_id is None:
                db.execute('DELETE FROM machine_code')
            else:
                db.execute('DELETE FROM machine_code WHERE id=?', (pairing_id,))

    def _pending(self, db, now):
        row = db.execute('SELECT * FROM machine_code WHERE attempts>0 AND expires>? AND expires<=?',
                         (now, now + CODE_LIFE)).fetchone()
        if row and row['id'] != self._deadline[0]:
            self._deadline = self._expiry(row['id'], row['expires'])        # made by the settings, in a process of their own
        if row and time.monotonic() < self._deadline[1]:
            return row

    def waiting(self, db):
        """Public details of the current code, or None."""
        row = self._pending(db, int(self.clock()))
        return {key: row[key] for key in ('id', 'machine', 'expires')} if row else None

    def remove(self, ident):
        with self.home.connect(write=True) as db:
            need(self._row(db, ident)['link'] != 'backend', 'The trainer belongs to this server', 409)
            db.execute('UPDATE machines SET removed=?,digest=NULL WHERE id=?', (int(self.clock()), ident))
            db.execute('DELETE FROM machine_code WHERE machine=?', (ident,))

    def pair(self, code, app, kind=None):
        """The token of the machine this code belongs to. A wrong code costs one of the tries."""
        need(isinstance(code, str) and re.fullmatch('[0-9]{8}', code), 'Type the eight digits of the code')
        token = 'hgc_' + secrets.token_urlsafe(32)
        with self.home.connect(write=True) as db:
            now = int(self.clock())
            row = self._pending(db, now)
            right = row is not None and hmac.compare_digest(row['digest'], digest(code))
            if right:
                need(kind is None or kind == self._row(db, row['machine'])['kind'], 'This code is for another machine', 409)
                db.execute('DELETE FROM machine_code')
                db.execute("UPDATE machines SET link='code',digest=?,app=?,seen=? WHERE id=?",
                           (digest(token), _version(app), now, row['machine']))
            elif row:
                db.execute('UPDATE machine_code SET attempts=attempts-1')
            else:
                db.execute('DELETE FROM machine_code')
        if not right:                   # said after the lost try is written down
            raise Refused(401, 'That code is wrong or has expired')
        return token

    def of(self, token, app=None):
        """The machine with this token, None when there is none any more. It was seen just now."""
        now, app = int(self.clock()), _version(app)
        with self.home.connect() as db:
            row = db.execute('SELECT * FROM machines WHERE digest=? AND removed IS NULL', (digest(token),)).fetchone()
        if row is not None and (not 0 <= now - row['seen'] < SEEN or app and app != row['app']):
            with self.home.connect(write=True) as db:
                db.execute('UPDATE machines SET seen=?,app=? WHERE digest=?', (now, app or row['app'], digest(token)))
        return row


def allowed(machine, people):
    """The keys of everybody who may use this machine, in the order of `people`."""
    if machine['people'] is None:
        return list(people)
    chosen = json.loads(machine['people'])
    return [key for key in people if key in chosen]


def _version(app):
    return app if isinstance(app, str) and re.fullmatch(r'[0-9A-Za-z.+_-]{1,32}', app) else ''
