"""What the phones, the page and the machines are told, and what they may change. Nothing here knows about HTTP."""
import datetime as dt
import hashlib
import time
from zoneinfo import ZoneInfo

from gym import VERSION

from . import looks, race, tables, week, workouts
from .asking import Lifts
from .checks import Refused, need, person_of
from .looks import PALETTE
from .machines import KINDS, Machines, allowed, describe, kinds, require_current

TITLE = 'Pelotonal'
LOOK = ('name', 'initials', 'color', 'photo')
WAIT = 4                        # seconds for the trainer's server


class MyGym:
    """`home` is the household with its database. `paint(uid, color)` keeps a color where the names are kept."""

    def __init__(self, home, clock=time.time):
        tables.prepare(home)
        self.home, self.clock, self.zone = home, clock, ZoneInfo(home.home['timeZone'])
        self.machines = Machines(home, clock)
        if home.home['trainerSerial'] is not None:
            self.machines.trainer()
        self.lifts, self.paint, self.address = Lifts(lambda _ident: None), None, lambda: {}

    def _at(self, seconds):
        return dt.datetime.fromtimestamp(seconds, self.zone)

    def _day(self, seconds):
        return self._at(seconds).date()

    def month(self):
        return self._at(self.clock()).strftime('%Y-%m')

    # ---- the parts of several answers. The trainer's server is asked before the database is opened, so nothing there has to wait
    def _lifts(self, people):
        return self.lifts.read({row['key']: row['id'] for row in people}, time.monotonic() + WAIT)

    def people(self, db):
        """Everybody at home as each device draws them, in the order of the home."""
        photos = looks.photos(db)
        rows = [{'id': row['id'], 'key': key, 'native': row['nativeUserId'], 'name': row['displayName'], 'color': row['color']}
                for key, row in self.home.people().items()]
        return [{**row, 'initials': looks.initials(row['name']), 'photo': photos.get(row['key'])} for row in looks.colored(rows)]

    def _weeks(self, db, people, lifts):
        now, here = self._at(self.clock()), list(dict.fromkeys(row['kind'] for row in self.machines.here(db)))
        out = {}
        for row in people:
            kept, ended, goals = workouts.of(db, row['key'], now)
            out[row['key']] = week.week(kept, ended, lifts[row['key']], KINDS, here, goals, now)
        return out

    def _machines(self, db, people, lifts, there):
        now, waiting, rows = self.clock(), self.machines.waiting(db), self.machines.here(db)
        for row in rows:
            alone = [other['kind'] for other in rows].count(row['kind']) == 1
            state, line = describe(row, now, self._day, waiting is not None and waiting['machine'] == row['id'], there,
                                   self._last(db, row, alone, people, lifts))
            yield {'id': row['id'], 'kind': row['kind'], 'name': row['name'], 'room': row['room'], 'state': state, 'line': line,
                   'app': row['app'], 'canRemove': row['link'] != 'backend'}

    def _last(self, db, row, alone, people, lifts):
        """'Sam rode yesterday', '' without a workout. Several machines of a kind are told apart by their own workouts only,
        the only one of its kind also has those of the ones before it. Only of people whoever asks may see."""
        names = {person['key']: person['name'] for person in people}
        if row['link'] == 'backend':
            done = max(((week.moment(lift, self.zone), names[key]) for key in names
                        for lift in (lifts[key] or {'recent': []})['recent']), default=None)
        else:
            done = next(((self._at(found['ended'] / 1000), names[found['person']]) for found in db.execute(
                'SELECT person,ended FROM workouts WHERE kind=? AND summary IS NOT NULL AND ended<=? AND (? OR machine=?) '
                'ORDER BY ended DESC', (row['kind'], int(self.clock() * 1000), alone, row['id'])) if found['person'] in names), None)
        past = KINDS.get(row['kind'], KINDS['other'])['past']
        return '%s %s %s' % (done[1], past, week.when(done[0].date(), self._day(self.clock()))) if done else ''

    # ---- for phones and the page. sees: the keys of the people this login may see
    def weeks(self, sees):
        with self.home.connect() as db:
            people = [row for row in self.people(db) if row['key'] in sees]
        lifts, _ = self._lifts(people)
        with self.home.connect() as db:
            return {'version': 1, 'people': self._weeks(db, people, lifts)}

    def state(self, sees, may_look=(), may_change=False, issued=None, **more):
        """My Gym: the people, the machines and what can be added."""
        with self.home.connect() as db:
            people = [row for row in self.people(db) if row['key'] in sees]
        (lifts, there), friends = self._lifts(people), self.lifts.friends(time.monotonic() + WAIT)
        with self.home.connect() as db:
            weeks, machines = self._weeks(db, people, lifts), list(self._machines(db, people, lifts, there))
            waiting = self.machines.waiting(db)
            phones = db.execute("SELECT count(*) FROM access WHERE revoked IS NULL AND kind IN ('phone','tailscale')").fetchone()[0]
        if waiting:
            more['pairing'] = {'id': waiting['id'], 'machine': waiting['machine'],
                               'expiresAt': self._at(waiting['expires']).isoformat(), **self.address()}
            # Collecting the new state can wait on the trainer's server. Never attach our digits to a later code.
            if issued and issued.pairing == waiting['id']:
                more['code'] = issued.code
        rows = [{'key': 'software', 'name': 'Software', 'line': 'Server ' + VERSION}]
        if friends is not None:
            rows.insert(0, {'key': 'friends', 'name': 'Friends', 'line': '1 friend' if friends == 1 else '%d friends' % friends})
        if phones:
            rows.insert(0, {'key': 'phones', 'name': 'Phones', 'line': '%d connected' % phones})
        return {'version': 1, 'canChange': may_change, 'home': TITLE,
                'people': [{'key': row['key'], **{name: row[name] for name in LOOK}, 'canEditLook': row['key'] in may_look,
                            'week': weeks[row['key']]} for row in people],
                'palette': PALETTE, 'machines': machines, 'kinds': kinds(), 'gym': rows, **more}

    def change(self, body, sees, may_look, may_change=True):
        """One action of My Gym, answered with the new state. A new code is in this one answer and nowhere else."""
        need(isinstance(body, dict), 'Send one action')
        action, ident, issued, more = body.get('action'), body.get('machine'), None, {}
        if action == 'add':
            issued = self.machines.add(body.get('kind'), body.get('name'), body.get('room'))
            more['addedMachine'] = issued.machine
        elif action == 'edit':
            self.machines.edit(ident, body.get('name'), body.get('room'))
        elif action == 'code':
            issued = self.machines.code(ident)
        elif action == 'cancel':
            need('pairingId' not in body or isinstance(body['pairingId'], str), 'Invalid pairing id')
            self.machines.cancel(body.get('pairingId'))
        elif action == 'remove':
            self.machines.remove(ident)
        elif action == 'look':
            self.recolor(body.get('person'), body.get('color'))
        else:
            raise Refused(400, 'This gym does not know that action')
        return self.state(sees, may_look, may_change, issued, **more)

    def recolor(self, key, color):
        need(isinstance(color, str) and looks.COLOR.fullmatch(color), 'Choose a color such as #50A5FF')
        self.paint(self.home.people()[person_of(key, self.home.people())]['nativeUserId'], color.upper())

    def person(self, key):
        with self.home.connect() as db:
            found = next((row for row in self.people(db) if row['key'] == key), None)
        need(found, 'Nobody in this home by that key', 404)
        return found

    def photo(self, key):
        with self.home.connect() as db:
            return looks.photo(db, key)

    def change_photo(self, key, body, by):
        """The row of the person, or 409 with the newer one."""
        now = int(self.clock() * 1000)
        jpeg, at = looks.checked(body, now)
        person_of(key, self.home.people())
        with self.home.connect(write=True) as db:
            newest = looks.keep(db, key, jpeg, at, by, now)
        person = self.person(key)
        if not newest:
            raise Refused(409, 'There is a newer picture', person=person)
        return person

    def feed(self, sees, limit, offset):
        """Everybody's rides, the newest first."""
        with self.home.connect() as db:
            total, items = workouts.rides(db, sees, limit, offset)
            return {'total': total, 'offset': offset, 'items': items, **({'settings': self.settings(db, sees)} if not offset else {})}

    def settings(self, db, sees):
        return race.settings(db, list(self.home.people()), sees, self.month())

    def chart(self, ident, sees):
        with self.home.connect() as db:
            return workouts.chart(db, ident, sees)

    def move(self, key, body):
        with self.home.connect(write=True) as db:
            return race.move(db, key, body, self.clock(), self.zone)

    # ---- for machines
    def machine(self, own):
        """All that a machine shows, in one answer."""
        with self.home.connect() as db:
            own = require_current(db, own)
            people = self._those(db, own)
        lifts, there = self._lifts(people)
        with self.home.connect() as db:
            own = require_current(db, own)
            weeks, machines = self._weeks(db, people, lifts), list(self._machines(db, people, lifts, there))
            settings, old = self.settings(db, [row['key'] for row in people]), tables.note(db, 'older ids') or {}
        slots = {key: row['bikeSlot'] for key, row in self.home.assigned('bike').items() if 'bikeSlot' in row and own['kind'] in workouts.RODE}
        return {'version': 1, 'home': str(self.home.namespace), 'timeZone': self.home.home['timeZone'],
                'machine': {name: own[name] for name in ('id', 'kind', 'name')},
                'people': [{'key': row['key'], **{name: row[name] for name in LOOK},
                            **({'slot': slots[row['key']]} if row['key'] in slots else {}),
                            **({'icloud': old[row['key']]} if row['key'] in old else {})} for row in people],
                'palette': PALETTE, 'kinds': {key: {'name': kind['name'], 'mark': kind['mark']} for key, kind in KINDS.items()},
                'machines': [{name: row[name] for name in ('kind', 'name', 'line')} for row in machines],
                'weeks': weeks, 'settings': settings}

    def _those(self, db, own):
        people = self.people(db)
        may = allowed(own, [row['key'] for row in people])
        people = [row for row in people if row['key'] in may]
        need(people, 'Your home server knows nobody for this machine yet', 503)
        return people

    def pair(self, body):
        """The token of a machine, and what it shows."""
        need(isinstance(body, dict), 'Type the eight digits of the code')
        need(self.home.people(), 'Your home server does not know its people yet', 503)
        token = self.machines.pair(body.get('code'), body.get('app'), body.get('kind'))
        return {'token': token, **self.machine(self.machines.of(token))}

    def upload(self, own, body):
        return workouts.upload(self.home, own, body, self.home.people(), self.clock(), self.zone)

    def news(self, own, after, limit):
        with self.home.connect() as db:
            return workouts.news(db, require_current(db, own), self.home.people(), after, limit)

    def machine_photo(self, own, key):
        with self.home.connect() as db:
            self._mine(db, own, key)
            return looks.photo(db, key)

    def change_machine_photo(self, own, key, body):
        need(isinstance(body, dict) and body.get('updatedAt') is not None, 'Say when this picture was chosen')
        with self.home.connect() as db:
            self._mine(db, own, key)
        try:
            return {'photo': self.change_photo(key, body, 'machine')['photo']}
        except Refused as refused:
            if 'person' in refused.extra:
                refused.extra['photo'] = refused.extra.pop('person')['photo']
            raise

    def _mine(self, db, own, key):
        need(key in allowed(require_current(db, own), self.home.people()), 'Nobody on this machine by that key', 404)

    def machine_chart(self, own, ident):
        with self.home.connect() as db:
            return workouts.chart(db, ident, allowed(require_current(db, own), self.home.people()))

    def keep_machine_chart(self, own, ident, body):
        with self.home.connect(write=True) as db:
            return workouts.keep_chart(db, require_current(db, own), ident, body)

    # ---- for the settings on this computer
    def limit(self, ident, people):
        self.machines.limit(ident, None if people is None else [self.home.resolve(key) for key in people])

    def race(self, counts, challenges=False, dollars=0, percent=None, riders=None, start=None, began=None):
        with self.home.connect(write=True) as db:
            race.change(db, self.home.people(), start or self.month(), counts, challenges, dollars, percent, riders, began)

    def club(self, name, url):
        """The class plan of a gym nearby, for the phones. No name: none."""
        with self.home.connect(write=True) as db:
            tables.keep_note(db, 'club', {'name': name, 'url': url} if name else None)

    def owner_view(self, db):
        people = list(self.home.people())
        waiting = self.machines.waiting(db)
        return {'race': race.current(db, people, self.month()), 'riders': race.riders(db, people), 'club': tables.note(db, 'club'),
                'machines': [{'id': row['id'], 'kind': row['kind'], 'name': row['name'], 'room': row['room'],
                              'connected': row['digest'] is not None, 'code': 'code' in KINDS.get(row['kind'], {}).get('connect', ()),
                              'people': allowed(row, people) if row['people'] is not None else None}
                             for row in self.machines.here(db)],
                'pairing': waiting and {**waiting, **self.address()}}


def etag(data):
    return hashlib.sha256(data).hexdigest()[:32]
