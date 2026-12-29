"""Movements and workouts: the starter list with its programs, and what people make themselves."""
import json
import uuid

from . import starter, wire
from .checks import FREE_LIFTS, REST, BadRequest, Conflict, Missing, NotAllowed, dump, now, same, stamp
from .store import LIBRARY, Store, pack, unpack

HOLDING = frozenset(('Abs', 'Obliques', 'Forearms'))    # they work in nearly every movement and say little about it
MOST_SUGGESTIONS = 4
STARTER_PROGRAMS = 'Starter Programs'
OWN_SHELF = '2f9f1d5e-6f0a-4a0b-8d43-9a5f0f6a7c11'


def _together(starters, own):
    """{id: movement}. A movement this home brought itself comes before the starter movement of the same name."""
    names = {row['name'].casefold() for row in own}
    rows = {row['id']: dict(row, hiddenInMovePicker=True) if row['name'].casefold() in names else row for row in starters}
    return {**rows, **{row['id']: row for row in own}}


def _shelf_id(title):
    return str(uuid.uuid5(uuid.UUID(OWN_SHELF), title))


def _rows(shelves, done):
    """{(id, title): workouts} as the app reads the rows of a page. `done` = {workout id: when it was last finished}."""
    return [{'id': ident, 'title': title, 'type': 'WORKOUTS', 'tiles': [wire.tile(body, done.get(body['id'])) for body in bodies],
             'total': len(bodies), 'filterItemId': None, 'filterItemIds': [], 'sortOrder': place, 'tileSize': 'Small'}
            for place, ((ident, title), bodies) in enumerate(shelves.items(), 1) if bodies]


class Library:
    def __init__(self, path):
        self.store = Store(path, LIBRARY)
        with self.store.read() as db:
            own = [json.loads(row[0]) for row in db.execute('SELECT body FROM movements ORDER BY rowid')]
            programs = [(row['shelf'], unpack(row['body'])) for row in db.execute('SELECT shelf,body FROM programs ORDER BY rowid')]
        self._movements = _together(starter.movements(), own)
        self.programs, self.days, self.shelves, self._shared = {}, {}, {}, {}
        for shelf, program in programs:
            self._program(program, shelf)
        for program, bodies in starter.programs(self._movements):    # their workouts belong to nobody
            self._program(program, STARTER_PROGRAMS)
            self._shared.update((body['id'], body) for body in bodies)

    def _program(self, body, shelf):
        for day in self.programs.get(body['id'], {}).get('programWorkouts', ()):
            self.days.pop(day['id'], None)
        self.programs[body['id']], self.shelves[body['id']] = body, shelf
        self.days.update((day['id'], day) for day in body['programWorkouts'])

    # ------------------------------------------------------------ movements
    def catalog(self):
        """{id: movement}"""
        return self._movements

    def add_movement(self, body):
        """Keeps a movement this home brings (bring.py has checked it). False when it is here already."""
        with self.store.write() as db:
            held = db.execute('SELECT body FROM movements WHERE id=?', (body['id'],)).fetchone()
            if held and held[0] == dump(body):
                return False
            db.execute('INSERT INTO movements VALUES(?,?) ON CONFLICT(id) DO UPDATE SET body=excluded.body', (body['id'], dump(body)))
        self._movements[body['id']] = body
        return True

    def goals(self):
        """What somebody can train for. Only a home that brought its own list has any."""
        with self.store.read() as db:
            return [json.loads(row[0]) for row in db.execute('SELECT body FROM goals ORDER BY rowid')]

    def add_goal(self, body):
        with self.store.write() as db:
            held = db.execute('SELECT body FROM goals WHERE id=?', (body['id'],)).fetchone()
            if held and held[0] == dump(body):
                return False
            db.execute('INSERT INTO goals VALUES(?,?) ON CONFLICT(id) DO UPDATE SET body=excluded.body', (body['id'], dump(body)))
        return True

    def share(self, body, shelf):
        """Keeps a workout for everybody that this home brings, on a shelf of that name or on none. False when it is here already."""
        with self.store.write() as db:
            return self._share(db, body, lambda _held: shelf)

    def _share(self, db, body, shelf):
        wire.check_workout(body, ident=body['id'], uid=None, known=self.known, kind='Linear')
        if body['id'] in self._shared or db.execute('SELECT 1 FROM workouts WHERE id=?', (body['id'],)).fetchone():
            raise Conflict('This id is already used')
        held = db.execute('SELECT shelf,body FROM shared WHERE id=?', (body['id'],)).fetchone()
        shelf = shelf(held and held['shelf'])
        if held and held['shelf'] == shelf and same(unpack(held['body']), body):
            return False
        db.execute('INSERT INTO shared VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET shelf=excluded.shelf, body=excluded.body',
                   (body['id'], shelf, pack(body)))
        return True

    def add_program(self, body, workouts, shelf):
        """Keeps a program this home brings, with its workouts. False when it is here already, just like this."""
        if self.shelves.get(body['id']) == STARTER_PROGRAMS or shelf == STARTER_PROGRAMS:
            raise Conflict('The starter programs stay as they are')
        if any(self.days.get(day['id'], day)['programId'] != body['id'] for day in body['programWorkouts']):
            raise Conflict('A day belongs to another program')
        with self.store.write() as db:
            changed = [self._share(db, workout, lambda held: held) for workout in workouts]      # one on a shelf stays there
            if not any(changed) and self.shelves.get(body['id'], body) == shelf and same(self.programs[body['id']], body):
                return False
            db.execute('INSERT INTO programs VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET shelf=excluded.shelf, body=excluded.body',
                       (body['id'], shelf, pack(body)))
        self._program(body, shelf)
        return True

    def movement(self, _uid, ident):
        """Always an answer: a workout that was lifted stays readable when its movement has left the list."""
        return self.catalog().get(ident) or {'id': ident, 'name': 'Movement', 'onMachine': False, 'onMachineInfo': None,
                                             'countReps': True, 'isTwoSided': False, 'isAlternating': False,
                                             'isGeneric': False, 'muscleGroups': [], 'family': None}

    def replacements(self, ident):
        """What can stand in for a movement: the same muscles first, then the same handle and direction."""
        rows, source = self.catalog(), self.catalog().get(ident)
        muscles = lambda row: frozenset(row.get('muscleGroups') or ())
        main = lambda row: muscles(row) - HOLDING or muscles(row)
        share = lambda a, b: len(a & b) / len(a | b) if a and b else 0
        handle = lambda row: (row.get('onMachineInfo') or {}).get('accessory') if row.get('onMachine') else None
        found = []
        for row in rows.values() if source and muscles(source) else ():
            common = share(muscles(source), muscles(row))
            if (row is source or not common or row.get('publishState') != 'published' or row.get('customMovement')
                    or row.get('isGeneric') or row.get('hiddenInMovePicker') or row.get('family') == 'Rest'
                    or row.get('family') == starter.WARM_UP != source.get('family')):
                continue
            close = 3 if main(source) == main(row) and common >= .5 else 2 if share(main(source), main(row)) >= .5 else 1
            found.append(((-close, handle(source) != handle(row), source.get('pushPull') != row.get('pushPull'),
                           not row.get('onMachine'), -common, source.get('family') != row.get('family'),
                           row.get('sortOrder') or 0, row['name'], row['id']), row))
        best = [row for _, row in sorted(found, key=lambda each: each[0])][:MOST_SUGGESTIONS]
        return {'suggestions': [{'movementId': row['id'], 'reasons': ['Best Matches'], 'rank': round(1 - .1 * place, 1)}
                                for place, row in enumerate(best)],
                'reasons': ['Best Matches', 'All Movements'] if best else ['All Movements']}

    # ------------------------------------------------------------ workouts
    def _own(self, db, uid, ident):
        row = db.execute('SELECT * FROM workouts WHERE id=?', (ident,)).fetchone()
        if row is not None and row['uid'] != uid:
            raise NotAllowed()
        return row

    def workout(self, uid, ident):
        """One workout this person can open."""
        if ident in FREE_LIFTS:
            return wire.free_lift(ident)
        with self.store.read() as db:
            row = self._own(db, uid, ident)
            if row is not None:
                if row['body'] is None:
                    raise Missing('This workout was deleted')
                return json.loads(row['body'])
            brought = db.execute('SELECT body FROM shared WHERE id=?', (ident,)).fetchone()
        if ident in self._shared:
            return self._shared[ident]
        if brought is None:
            raise Missing('No such workout')
        return unpack(brought['body'])

    def versions(self, uid, ident):
        """Every state an own workout had, the newest first."""
        with self.store.read() as db:
            if self._own(db, uid, ident) is None:
                return []
            rows = db.execute('SELECT body FROM versions WHERE workout_id=? ORDER BY seq DESC', (ident,)).fetchall()
        return [json.loads(row['body']) for row in rows]

    def shelf(self, uid, *, daily=False):
        """The own workouts of a person, the newest first."""
        with self.store.read() as db:
            rows = db.execute("SELECT body FROM workouts WHERE uid=? AND body IS NOT NULL AND (origin='daily')=? "
                              'ORDER BY created_at DESC, id', (uid, daily)).fetchall()
        return [json.loads(row['body']) for row in rows]

    def rails(self, uid, done):
        """The rows of the workout page. `done` = {workout id: when it was last finished}."""
        with self.store.read() as db:
            brought = db.execute('SELECT shelf,body FROM shared WHERE shelf IS NOT NULL ORDER BY rowid').fetchall()
        shelves = {(OWN_SHELF, 'Custom Workouts'): self.shelf(uid)}
        for row in brought:
            shelves.setdefault((_shelf_id(row['shelf']), row['shelf']), []).append(unpack(row['body']))
        return _rows(shelves, done)

    def explore(self, uid, done):
        """The rows of the page Explore: shelves this home brought, for everybody or for this person. A workout can be on several."""
        with self.store.read() as db:
            shelves = [(row['title'], json.loads(row['workouts'])) for row in
                       db.execute("SELECT title,workouts FROM shelves WHERE uid IN ('',?) ORDER BY seq", (uid,))]
            bodies, wanted = {}, sorted({ident for _, idents in shelves for ident in idents})
            for few in (wanted[start:start + 500] for start in range(0, len(wanted), 500)):
                marks = ','.join('?' * len(few))
                bodies.update((row['id'], unpack(row['body'])) for row in db.execute('SELECT id,body FROM shared WHERE id IN (%s)' % marks, few))
                bodies.update((row['id'], json.loads(row['body'])) for row in db.execute(
                    'SELECT id,body FROM workouts WHERE uid=? AND body IS NOT NULL AND id IN (%s)' % marks, (uid, *few)))
        return _rows({(_shelf_id(title), title): [bodies[ident] for ident in idents if ident in bodies] for title, idents in shelves}, done)

    def add_shelf(self, uid, title, idents):
        """Keeps a row of the page Explore; uid None = for everybody. False when it is here already."""
        with self.store.write() as db:
            held = db.execute('SELECT workouts FROM shelves WHERE uid=? AND title=?', (uid or '', title)).fetchone()
            if held and json.loads(held[0]) == idents:
                return False
            for ident in idents:
                if (not db.execute('SELECT 1 FROM shared WHERE id=?', (ident,)).fetchone()
                        and not db.execute('SELECT 1 FROM workouts WHERE id=? AND uid=?', (ident, uid)).fetchone()):
                    raise Missing('No such workout: ' + ident)
            db.execute('INSERT INTO shelves(uid,title,workouts) VALUES(?,?,?) ON CONFLICT(uid,title) DO UPDATE SET workouts=excluded.workouts',
                       (uid or '', title, dump(idents)))
        return True

    def favorites(self, uid):
        with self.store.read() as db:
            return [{'userId': uid, 'contentId': row['id'], 'type': row['kind']} for row in
                    db.execute('SELECT kind,id FROM favorites WHERE uid=? ORDER BY rowid', (uid,))]

    def add_favorite(self, uid, kind, ident):
        with self.store.write() as db:
            return bool(db.execute('INSERT OR IGNORE INTO favorites VALUES(?,?,?)', (uid, kind, ident)).rowcount)

    def training_types(self):
        """What kinds of workouts there are. Only a home that brought its own list has any."""
        with self.store.read() as db:
            return [dict(row) for row in db.execute('SELECT id,name FROM training_types ORDER BY rowid')]

    def add_training_type(self, body):
        with self.store.write() as db:
            held = db.execute('SELECT name FROM training_types WHERE id=?', (body['id'],)).fetchone()
            if held and held[0] == body['name']:
                return False
            db.execute('INSERT INTO training_types VALUES(?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name', (body['id'], body['name']))
        return True

    def known(self, ident):
        return ident == REST or ident in self.catalog()

    def checked_edit(self, uid, ident, sent):
        """A version of an own workout that this server never saw, if its owner could have saved it."""
        with self.store.read() as db:
            row = self._own(db, uid, ident)
        if row is None or row['body'] is None:
            raise BadRequest('The workout differs from the library')
        return wire.check_workout(sent, ident=ident, uid=uid, known=self.known)

    @staticmethod
    def _keep(db, ident, body):
        db.execute('INSERT INTO versions(workout_id,at,body) VALUES(?,?,?)', (ident, stamp(now()), body))

    def _insert(self, db, uid, body, origin, made):
        text = dump(dict(body, createdAt=made))
        db.execute('INSERT INTO workouts VALUES(?,?,?,?,?,?)', (body['id'], uid, origin, made, text, dump(body)))
        self._keep(db, body['id'], text)
        return json.loads(text)

    def create(self, uid, body, origin='app', db=None, made=None):
        """(workout, whether it is new). The same request may come twice. `made`: when, if not now."""
        wire.check_workout(body, ident=body.get('id') if isinstance(body, dict) else None, uid=uid, known=self.known)
        if db is None:
            with self.store.write() as db:
                return self.create(uid, body, origin, db, made)
        row = db.execute('SELECT * FROM workouts WHERE id=?', (body['id'],)).fetchone()
        if row is None:
            if db.execute('SELECT 1 FROM shared WHERE id=?', (body['id'],)).fetchone():
                raise Conflict('This id is already used')
            return self._insert(db, uid, body, origin, made or stamp(now())), True
        if row['uid'] != uid or row['body'] is None or row['first_body'] != dump(body):
            raise Conflict('This id is already used')
        return json.loads(row['body']), False

    def change(self, uid, ident, body):
        wire.check_workout(body, ident=ident, uid=uid, known=self.known)
        with self.store.write() as db:
            row = self._own(db, uid, ident)
            if row is None or row['body'] is None:
                raise Missing('No such workout')
            body = dict(body, createdAt=row['created_at'])
            if not same(json.loads(row['body']), body):
                db.execute('UPDATE workouts SET body=? WHERE id=?', (dump(body), ident))
                self._keep(db, ident, dump(body))
        return body

    def delete(self, uid, ident):
        with self.store.write() as db:
            row = self._own(db, uid, ident)
            if row is None:
                raise Missing('No such workout')
            db.execute('UPDATE workouts SET body=NULL WHERE id=?', (ident,))

    # ------------------------------------------------------------ what a person begins with
    def settle(self, uid):
        """Offers the starter workouts. Each only once: deleted is deleted."""
        with self.store.read() as db:
            seen = {row[0] for row in db.execute('SELECT workout_key FROM starter_offers WHERE uid=?', (uid,))}
        offers = [(key, body) for key, body in starter.workouts(uid, self.catalog()) if key not in seen]
        if not offers:
            return
        with self.store.write() as db:
            for place, (key, body) in enumerate(offers):
                if db.execute('INSERT OR IGNORE INTO starter_offers VALUES(?,?)', (uid, key)).rowcount:
                    self._insert(db, uid, body, 'starter', '2000-01-01T00:00:%02d.000Z' % (59 - place))

