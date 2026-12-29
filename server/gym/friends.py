"""Friends in other homes: who shares, whom somebody follows, and the posts of both.

Off for everybody until they turn it on for themselves, and then their own workouts stay here until they turn that on too.
Posts go over public Nostr relays, so everybody on the internet can read them. The trainer and the phones never talk to a
relay: this computer does, and only while somebody of the household uses it.
"""
from concurrent.futures import ThreadPoolExecutor
from datetime import timedelta
import json
import os
from pathlib import Path
import sqlite3
import sys
import threading
import time
import traceback
import uuid

from . import nostr, posts, qr, relays
from .checks import BadRequest, Conflict, Missing, need, now, parse, stamp, when
from .household import write_private
from .store import Store

# Taken out for now: no page, no row on the phone and no word to a relay. What was shared before is kept. The tests turn it on.
ON = os.environ.get('PELOTONAL_FRIENDS') == 'on'
FILE = 'friends.json'                    # only when the owner wants other relays than these
RELAYS = ('wss://nos.lol', 'wss://relay.damus.io', 'wss://relay.snort.social', 'wss://relay.primal.net')
MOST_RELAYS, MOST_FRIENDS, MOST_SHOWN = 8, 200, 60
DAY = 86400
WINDOW, OVERLAP = 60 * DAY, 3 * DAY      # how old a post may be, and how much of the last look is asked for again
EVERY, SOON = 15 * 60, 45                # seconds between two looks: by itself, and while the page is open
FIRST_WAIT, LONGEST_WAIT = 60, 6 * 3600
GIVE_UP, GIVE_UP_GONE = 3 * DAY, 30 * DAY
AHEAD = 600                              # a clock may be this wrong
AT_ONCE = 20
ALONE = 'The internet does not answer. Is the computer with the server online?'

FRIENDS = '''
CREATE TABLE IF NOT EXISTS members(uid TEXT PRIMARY KEY, secret BLOB NOT NULL, pubkey TEXT UNIQUE NOT NULL,
    nickname TEXT NOT NULL, is_on INTEGER NOT NULL, workouts_since TEXT, rides_since TEXT, seen_at INTEGER NOT NULL DEFAULT 0);
CREATE TABLE IF NOT EXISTS follows(uid TEXT NOT NULL, pubkey TEXT NOT NULL, name TEXT NOT NULL, at TEXT NOT NULL,
    PRIMARY KEY(uid, pubkey));
CREATE TABLE IF NOT EXISTS posts(id TEXT PRIMARY KEY, pubkey TEXT NOT NULL, kind INTEGER NOT NULL, place TEXT NOT NULL,
    at INTEGER NOT NULL, event TEXT NOT NULL, source TEXT);
CREATE INDEX IF NOT EXISTS posts_person ON posts(pubkey, kind, at);
CREATE INDEX IF NOT EXISTS posts_place ON posts(kind, place);
CREATE UNIQUE INDEX IF NOT EXISTS posts_source ON posts(pubkey, source) WHERE source IS NOT NULL;
CREATE TABLE IF NOT EXISTS gone(pubkey TEXT NOT NULL, what TEXT NOT NULL, at INTEGER NOT NULL, PRIMARY KEY(pubkey, what));
CREATE TABLE IF NOT EXISTS sending(id TEXT NOT NULL, relay TEXT NOT NULL, event TEXT NOT NULL, until INTEGER NOT NULL,
    tries INTEGER NOT NULL DEFAULT 0, next INTEGER NOT NULL DEFAULT 0, PRIMARY KEY(id, relay));
CREATE TABLE IF NOT EXISTS looked(pubkey TEXT PRIMARY KEY, at INTEGER NOT NULL);
'''


def relays_of(data):
    """The relays of this household. A file that cannot be read means none: a private choice never becomes a public one."""
    try:
        found = json.loads((Path(data) / FILE).read_bytes())['relays']
        rows = [relays.address(url) for url in found]
        if rows and all(rows) and len(rows) <= MOST_RELAYS:
            return list(dict.fromkeys(rows))
    except FileNotFoundError:
        return list(RELAYS)
    except (OSError, ValueError, KeyError, TypeError):
        pass
    print('%s cannot be read: friends are not looked for' % FILE, file=sys.stderr, flush=True)
    return []


def choose_relays(data, urls):
    """For the owner. Without urls the usual ones again."""
    rows = [relays.address(url) for url in urls]
    if not all(rows) or len(rows) > MOST_RELAYS:
        raise ValueError('Write up to %d relays like wss://relay.example.org' % MOST_RELAYS)
    if rows:
        write_private(Path(data) / FILE, {'relays': rows})
    else:
        (Path(data) / FILE).unlink(missing_ok=True)


class Nobody:
    """In place of Friends while it is taken out: every request says that it isn't there, and nothing goes to a relay."""

    def start(self):
        pass

    stop = wake = count = start

    def __getattr__(self, name):
        raise Missing('Friends is not in this version')


class Friends:
    """`rides(profile_id, since)` gives the rides a person finished after a time (in milliseconds) and the ids of deleted ones."""

    def __init__(self, data, people, library, recordings, history, rides=None, clock=time.time):
        self.data, self.people, self.library = Path(data), people, library
        self.recordings, self.history, self.rides, self.clock = recordings, history, rides, clock
        self.store = Store(self.data / 'private' / 'friends.sqlite3', FRIENDS)
        self._wish, self._over, self._busy = threading.Event(), False, threading.Lock()
        self._tried, self._problem = 0, ''

    # ------------------------------------------------------------ what a person wants
    def _member(self, db, uid):
        row = db.execute('SELECT * FROM members WHERE uid=?', (uid,)).fetchone()
        if row is None or not row['is_on']:
            raise Missing('Turn on Friends first')
        return row

    def settings(self, uid, wanted):
        """{'on', 'nickname', 'workouts', 'rides'}: what is not in it stays as it is."""
        need(isinstance(wanted, dict) and wanted and not set(wanted) - {'on', 'nickname', 'workouts', 'rides'}
             and all(type(wanted[key]) is bool for key in ('on', 'workouts', 'rides') if key in wanted), 'Settings of Friends')
        nickname = posts.plain(wanted['nickname'], posts.MOST_NAME) if 'nickname' in wanted else None
        need(nickname != '', 'Choose a nickname')
        with self.store.write() as db:
            row = db.execute('SELECT * FROM members WHERE uid=?', (uid,)).fetchone()
            if row is None:
                need(wanted.get('on') and nickname, 'Choose a nickname')
                secret = nostr.new_key()
                db.execute('INSERT INTO members(uid,secret,pubkey,nickname,is_on) VALUES(?,?,?,?,1)',
                           (uid, secret, nostr.public_key(secret), nickname))
                row = db.execute('SELECT * FROM members WHERE uid=?', (uid,)).fetchone()
            on = wanted.get('on', bool(row['is_on']))
            since = {key: (row[key + '_since'] or stamp(now())) if on and wanted.get(key, bool(row[key + '_since'])) else None
                     for key in ('workouts', 'rides')}
            db.execute('UPDATE members SET is_on=?, nickname=?, workouts_since=?, rides_since=? WHERE uid=?',
                       (on, nickname or row['nickname'], since['workouts'], since['rides'], uid))
            for key, source in (('workouts', 'workout:%'), ('rides', 'ride:%')):
                if since[key] is None:
                    self._stop_sending(db, row, source)
            if not on:
                self._stop_sending(db, row, '%')
        self._wish.set()

    def follow(self, uid, code, name=None):
        public = nostr.read_code(code)
        need(public, 'This is not a friend code. It begins with npub1')
        name = posts.plain(name, posts.MOST_NAME)
        with self.store.write() as db:
            member = self._member(db, uid)
            need(public != member['pubkey'], 'This is your own code')
            count = db.execute('SELECT COUNT(*) FROM follows WHERE uid=? AND pubkey<>?', (uid, public)).fetchone()[0]
            if count >= MOST_FRIENDS:
                raise Conflict('That is the most friends the server can follow')
            db.execute('INSERT INTO follows VALUES(?,?,?,?) ON CONFLICT(uid,pubkey) DO UPDATE SET name=excluded.name',
                       (uid, public, name, stamp(now())))
        self._wish.set()

    def unfollow(self, uid, code):
        public = nostr.read_code(code)
        with self.store.write() as db:
            self._member(db, uid)
            db.execute('DELETE FROM follows WHERE uid=? AND pubkey=?', (uid, public))
            self._tidy(db)

    @staticmethod
    def _tidy(db):
        """Forgets posts of people nobody here follows any more."""
        kept = 'pubkey NOT IN (SELECT pubkey FROM follows) AND pubkey NOT IN (SELECT pubkey FROM members)'
        db.execute('DELETE FROM posts WHERE ' + kept)
        db.execute('DELETE FROM looked WHERE ' + kept)
        db.execute('DELETE FROM gone WHERE ' + kept)

    # ------------------------------------------------------------ own posts
    def _send(self, db, event, seconds):
        """To every relay, as soon as the thread comes to it. After so many seconds it is given up."""
        for relay in relays_of(self.data):
            db.execute('INSERT OR IGNORE INTO sending(id,relay,event,until) VALUES(?,?,?,?)',
                       (event['id'], relay, json.dumps(event, ensure_ascii=False), int(self.clock()) + seconds))

    def _is_out(self, db, ident):
        """Whether a post may have left this home. It counts from the moment the thread takes it along."""
        count, tries = db.execute('SELECT COUNT(*), COALESCE(SUM(tries),0) FROM sending WHERE id=?', (ident,)).fetchone()
        return tries > 0 or count < len(relays_of(self.data))

    def _stop_sending(self, db, member, source):
        """Sharing was turned off: what still waits stays here."""
        waiting = [(row['id'], json.loads(row['event'])) for row in db.execute(
            'SELECT id,event FROM posts WHERE pubkey=? AND source LIKE ? AND id IN (SELECT id FROM sending)', (member['pubkey'], source))]
        self._withdraw(db, member, [event for ident, event in waiting if not self._is_out(db, ident)])
        db.executemany('DELETE FROM sending WHERE id=?', [(ident,) for ident, _ in waiting])

    @staticmethod
    def _keep(db, event, source=None):
        """A post that is genuine. One with the same place takes the place of the older one."""
        place = posts.place(event)
        if event['kind'] in (posts.WORKOUT, posts.PLAN):
            newer = db.execute('SELECT 1 FROM posts WHERE pubkey=? AND kind=? AND place=? AND (at>? OR at=? AND id<=?)', (
                event['pubkey'], event['kind'], place, event['created_at'], event['created_at'], event['id'])).fetchone()
            if newer:
                return
            old = db.execute('SELECT source FROM posts WHERE pubkey=? AND kind=? AND place=?',
                             (event['pubkey'], event['kind'], place)).fetchone()
            source = source or old and old['source']
            db.execute('DELETE FROM posts WHERE pubkey=? AND kind=? AND place=?', (event['pubkey'], event['kind'], place))
        db.execute('INSERT OR IGNORE INTO posts VALUES(?,?,?,?,?,?,?)', (
            event['id'], event['pubkey'], event['kind'], place, event['created_at'], json.dumps(event, ensure_ascii=False), source))

    def share(self, uid, workout_id):
        """One of the own workouts, for friends to try. Again: they get the newer version."""
        body = self.library.workout(uid, workout_id)
        need(body['sets'], 'There is nothing in this workout to share')
        catalog = self.library.catalog()
        need(all(row['movementId'] in catalog for row in body['sets']), 'A movement of this workout has left the list')
        with self.store.write() as db:
            member = self._member(db, uid)
            event = posts.plan(member['secret'], member['nickname'], body, catalog, self.clock())
            self._keep(db, event, 'plan:' + workout_id)
            self._send(db, event, GIVE_UP)
        self._wish.set()

    def react(self, uid, ident, emoji, wanted):
        need(emoji in posts.EMOJI and type(wanted) is bool, 'Unknown reaction')
        with self.store.write() as db:
            member = self._member(db, uid)
            target = self._visible(db, uid, member, ident)
            mine = [row for row in self._events(db, 'pubkey=? AND kind=? AND place=?', (member['pubkey'], posts.REACTION, ident))
                    if posts.emoji_of(row) == emoji]
            if wanted and not mine:
                event = posts.reaction(member['secret'], target, emoji, self.clock())
                self._keep(db, event)
                self._send(db, event, GIVE_UP)
            elif mine and not wanted:
                self._withdraw(db, member, mine)
        self._wish.set()

    def take_back(self, uid, ident=None):
        """One own post, or all of them. The workout itself stays in the history."""
        with self.store.write() as db:
            member = db.execute('SELECT * FROM members WHERE uid=?', (uid,)).fetchone()
            if member is None:
                raise Missing('Nothing was shared')
            own = self._events(db, 'pubkey=? AND (id=? OR ? IS NULL)', (member['pubkey'], ident, ident))
            if ident and not own:
                raise Missing('This post is gone already')
            self._withdraw(db, member, own)
        self._wish.set()

    def _withdraw(self, db, member, own):
        for at in range(0, len(own), 50):
            some = own[at:at + 50]
            event = posts.take_back(member['secret'], some, self.clock())
            sent = any([self._is_out(db, row['id']) for row in some])
            db.executemany('DELETE FROM sending WHERE id=?', [(row['id'],) for row in some])
            self._forget(db, event)
            if sent:                             # one that never left this home needs no request
                self._send(db, event, GIVE_UP_GONE)

    @staticmethod
    def _forget(db, event):
        """What a request to take something back wants, of its own person only."""
        ids, places = posts.taken_back(event)
        whose, at = event['pubkey'], event['created_at']
        for ident in ids:
            db.execute('INSERT OR IGNORE INTO gone VALUES(?,?,?)', (whose, ident, at))
            db.execute('DELETE FROM posts WHERE id=? AND pubkey=?', (ident, whose))
        for kind, place in places:
            db.execute('INSERT INTO gone VALUES(?,?,?) ON CONFLICT(pubkey,what) DO UPDATE SET at=MAX(at,excluded.at)',
                       (whose, '%d:%s' % (kind, place), at))
            db.execute('DELETE FROM posts WHERE pubkey=? AND kind=? AND place=? AND at<=?', (whose, kind, place, at))

    @staticmethod
    def _is_gone(db, event):
        return db.execute('SELECT 1 FROM gone WHERE pubkey=? AND (what=? OR what=? AND at>=?)', (
            event['pubkey'], event['id'], '%d:%s' % (event['kind'], posts.place(event)), event['created_at'])).fetchone() is not None

    # ------------------------------------------------------------ the page
    @staticmethod
    def _events(db, where, values):
        return [json.loads(row['event']) for row in db.execute('SELECT event FROM posts WHERE %s ORDER BY at DESC, id' % where, values)]

    @staticmethod
    def _names(db, uid, member):
        """{public key: the name shown} of this person and everybody they follow."""
        found = {member['pubkey']: member['nickname']}
        for row in db.execute('SELECT pubkey,name FROM follows WHERE uid=? ORDER BY at', (uid,)).fetchall():
            name = row['name']
            if not name:
                last = db.execute('SELECT event FROM posts WHERE pubkey=? AND kind IN (?,?) ORDER BY at DESC LIMIT 1',
                                  (row['pubkey'], posts.WORKOUT, posts.PLAN)).fetchone()
                home = db.execute('SELECT nickname FROM members WHERE pubkey=?', (row['pubkey'],)).fetchone()
                name = home['nickname'] if home else last and posts.author_of(json.loads(last['event']))
            found[row['pubkey']] = name or 'Friend ' + nostr.code(row['pubkey'])[-4:]
        return found

    def _visible(self, db, uid, member, ident):
        found = self._events(db, 'id=? AND kind IN (?,?)', (ident, posts.WORKOUT, posts.PLAN))
        if not found or found[0]['pubkey'] not in self._names(db, uid, member):
            raise Missing('This post is gone')
        return found[0]

    def count(self):
        """How many friends the people here have; one of both counts once. None while nobody has turned this on."""
        with self.store.read() as db:
            if not db.execute('SELECT 1 FROM members WHERE is_on').fetchone():
                return None
            return db.execute('SELECT COUNT(DISTINCT f.pubkey) FROM follows f JOIN members m ON m.uid=f.uid WHERE m.is_on').fetchone()[0]

    def page(self, uid, looking=False):
        """Everything the page shows. `looking`: somebody has it open, so look again when the last time is a while ago."""
        with self.store.read() as db:
            member = db.execute('SELECT * FROM members WHERE uid=?', (uid,)).fetchone()
            if member is None or not member['is_on']:
                shared = member is not None and db.execute('SELECT 1 FROM posts WHERE pubkey=? LIMIT 1', (member['pubkey'],)).fetchone()
                return {'on': False, 'nickname': member['nickname'] if member else '', 'canRide': self.rides is not None,
                        'leftovers': bool(shared)}
            names = self._names(db, uid, member)
            marks = ','.join('?' * len(names))
            shown = self._events(db, 'pubkey IN (%s) AND kind IN (?,?) AND at>? AND at<?' % marks, (
                *names, posts.WORKOUT, posts.PLAN, self.clock() - WINDOW, self.clock() + AHEAD))[:MOST_SHOWN * 2]
            signs = {}
            for event in self._events(db, 'pubkey IN (%s) AND kind=?' % marks, (*names, posts.REACTION)):
                if emoji := posts.emoji_of(event):
                    signs.setdefault(posts.place(event), {}).setdefault(emoji, {})[event['pubkey']] = names[event['pubkey']]
            waiting = {row[0] for row in db.execute('SELECT id FROM sending GROUP BY id HAVING COUNT(*)>=?',
                                                    (max(len(relays_of(self.data)), 1),))}
            last = dict(db.execute('SELECT pubkey,MAX(at) FROM posts WHERE kind IN (?,?) GROUP BY pubkey', (posts.WORKOUT, posts.PLAN)))
            home = {row['uid']: row for row in db.execute('SELECT uid,pubkey,nickname FROM members WHERE is_on AND uid<>?', (uid,))}
        here = {row['nativeUserId'] for row in self.people.directory()}
        if looking and self.clock() - self._tried > SOON:
            self._wish.set()
        rows = []
        for event in shown:
            row = posts.read(event)
            if row is None:
                continue
            mine = event['pubkey'] == member['pubkey']
            given = signs.get(event['id'], {})
            rows.append({
                'id': event['id'], 'name': names[event['pubkey']], 'mine': mine,
                'waiting': mine and event['id'] in waiting, **row,
                'reactions': [{'emoji': emoji, 'count': len(given.get(emoji, ())), 'mine': member['pubkey'] in given.get(emoji, ()),
                               'names': [name for whose, name in given.get(emoji, {}).items() if whose != member['pubkey']]}
                              for emoji in posts.EMOJI]})
        rows.sort(key=lambda row: row['at'], reverse=True)
        code = nostr.code(member['pubkey'])
        return {
            'on': True, 'nickname': member['nickname'], 'workouts': member['workouts_since'] is not None,
            'rides': member['rides_since'] is not None, 'canRide': self.rides is not None, 'code': code, 'qr': qr.rows(code),
            'friends': [{'code': nostr.code(whose), 'name': name, 'lastAt': _iso(last[whose]) if whose in last else None}
                        for whose, name in names.items() if whose != member['pubkey']],
            'nearby': [{'code': nostr.code(row['pubkey']), 'name': row['nickname']} for who, row in home.items()
                       if who in here and row['pubkey'] not in names],
            'posts': rows[:MOST_SHOWN], 'unseen': sum(not row['mine'] and when(row['at']).timestamp() > member['seen_at'] for row in rows),
            'checking': self._wish.is_set() or self._busy.locked(), 'problem': self._problem}

    def seen(self, uid):
        with self.store.write() as db:
            db.execute('UPDATE members SET seen_at=? WHERE uid=?', (int(self.clock()), uid))

    def adopt(self, uid, ident):
        """A shared workout becomes an own one. A second time it is the same one again."""
        with self.store.read() as db:
            member = self._member(db, uid)
            event = self._visible(db, uid, member, ident)
            name = self._names(db, uid, member)[event['pubkey']]
        need(event['kind'] == posts.PLAN, 'There is no workout to save in this post')
        made = str(uuid.uuid5(uuid.UUID(uid), 'friends:' + ident))
        try:
            body = posts.adopt(event, name, self.library.catalog(), uid, made)
        except ValueError as error:
            raise BadRequest(str(error)) from None
        try:
            saved, _ = self.library.create(uid, body)
        except Conflict:
            made = str(uuid.uuid4())             # the first one was deleted, or the friend has another name now
            saved, _ = self.library.create(uid, posts.adopt(event, name, self.library.catalog(), uid, made))
        return {'workoutId': saved['id'], 'title': saved['title']}

    # ------------------------------------------------------------ new posts
    def _finished(self, db, member, profile):
        """Posts what this person finished since sharing was turned on."""
        done = {row[0] for row in db.execute('SELECT source FROM posts WHERE pubkey=? AND source IS NOT NULL', (member['pubkey'],))}
        done |= {row[0][5:] for row in db.execute("SELECT what FROM gone WHERE pubkey=? AND what LIKE 'done:%'", (member['pubkey'],))}
        made = []
        if member['workouts_since']:
            since = when(member['workouts_since'])
            for entry in self.history.past(member['uid']).entries:
                if entry.at < since - timedelta(days=1):
                    break
                if 'workout:' + entry.id in done:
                    continue
                whole = self.recordings.summary(member['uid'], entry.id)
                if whole and when(whole['endTime']) >= since and whole['movementSets'] and whole['duration'] >= 60:
                    made.append(('workout:' + entry.id, posts.workout(member['secret'], member['nickname'], whole, self.clock())))
        if self.rides and (member['rides_since'] or any(source.startswith('ride:') for source in done)):
            try:
                rides, deleted = self.rides(profile, int(when(member['rides_since']).timestamp() * 1000) if member['rides_since'] else None)
            except (OSError, sqlite3.Error) as error:
                print('Rides are not looked at for friends: %s' % error, file=sys.stderr, flush=True)
                rides, deleted = [], []
            made += [('ride:' + ride['id'], posts.ride(member['secret'], member['nickname'], ride, self.clock()))
                     for ride in rides if 'ride:' + ride['id'] not in done and ride['durationMs'] >= 60000]
            left = [event for ident in deleted if 'ride:' + ident in done
                    for event in self._events(db, 'pubkey=? AND source=?', (member['pubkey'], 'ride:' + ident))]
            self._withdraw(db, member, left)
        for source, event in made:
            # Remembered for good: a post that was taken back is not written again.
            db.execute('INSERT OR IGNORE INTO gone VALUES(?,?,?)', (member['pubkey'], 'done:' + source, int(self.clock())))
            self._keep(db, event, source)
            self._send(db, event, GIVE_UP)

    # ------------------------------------------------------------ the relays
    def _due(self, db, relay):
        at = int(self.clock())
        db.execute('DELETE FROM sending WHERE relay=? AND until<?', (relay, at))
        rows = db.execute('SELECT id,event,tries FROM sending WHERE relay=? AND next<=? ORDER BY rowid LIMIT ?',
                          (relay, at, AT_ONCE)).fetchall()
        for row in rows:                         # the next time, should nobody answer
            db.execute('UPDATE sending SET tries=tries+1, next=? WHERE id=? AND relay=?', (
                at + min(FIRST_WAIT << min(row['tries'], 12), LONGEST_WAIT), row['id'], relay))
        return [json.loads(row['event']) for row in rows]

    def _filters(self, db, whose):
        looked = dict(db.execute('SELECT pubkey,at FROM looked').fetchall())
        at = int(self.clock())
        since = max(at - WINDOW, min((looked.get(each, 0) for each in whose), default=0) - OVERLAP)
        base = {'authors': whose, 'since': since}
        return [{**base, 'kinds': [posts.WORKOUT, posts.PLAN], 'limit': 300},
                {**base, 'kinds': [posts.REACTION], '#k': [str(posts.WORKOUT), str(posts.PLAN)], 'limit': 500},
                {**base, 'kinds': [posts.GONE], 'limit': 300}]

    def look(self):
        """Sends what waits and asks for what is new, at every relay at the same time."""
        with self._busy:
            self._tried = self.clock()
            profiles = {row['nativeUserId']: row['id'] for row in self.people.directory()}
            with self.store.write() as db:
                members = [row for row in db.execute('SELECT * FROM members WHERE is_on').fetchall() if row['uid'] in profiles]
                for member in members:
                    self._finished(db, member, profiles[member['uid']])
                keys = {member['pubkey'] for member in members}
                for member in members:
                    keys |= {row[0] for row in db.execute('SELECT pubkey FROM follows WHERE uid=?', (member['uid'],))}
                whose = sorted(keys)
                filters = self._filters(db, whose) if whose else []
                rows = relays_of(self.data)
                waiting = {relay: self._due(db, relay) for relay in rows}
            if not rows or not (whose or any(waiting.values())):
                self._problem = '' if rows else 'The list of relays cannot be read.'
                return
            with ThreadPoolExecutor(len(rows)) as pool:
                answers = list(pool.map(lambda relay: self._visit(relay, waiting[relay], filters), rows))
            found, heard = {}, False
            with self.store.write() as db:
                for relay, (told, brought) in zip(rows, answers):
                    db.executemany('DELETE FROM sending WHERE id=? AND relay=?', [(ident, relay) for ident, why in told.items() if not why])
                    if brought is not None:
                        heard = True
                        found.update({event['id']: event for event in brought})
            self._take(found.values(), set(whose), heard)
            self._problem = '' if heard or not filters else ALONE

    @staticmethod
    def _visit(relay, waiting, filters):
        """(answers to our posts, what it brought or None). A relay that does not answer costs only itself."""
        told, brought = {}, None
        try:
            if waiting:
                told = relays.tell(relay, waiting)
            if filters:
                brought = relays.ask(relay, filters)
        except relays.NoAnswer:
            pass
        return told, brought

    def _take(self, events, whose, heard):
        """Keeps what is new and genuine. The signatures are checked before the file is locked."""
        kinds = (posts.WORKOUT, posts.PLAN, posts.REACTION, posts.GONE)
        events = [event for event in events if event['pubkey'] in whose and event['kind'] in kinds
                  and event['created_at'] <= self.clock() + AHEAD]
        with self.store.read() as db:
            known = {row[0] for row in db.execute('SELECT id FROM posts')}
        fresh = [event for event in events if event['id'] not in known and nostr.genuine(event)]
        with self.store.write() as db:
            for event in fresh:
                if event['kind'] == posts.GONE:
                    self._forget(db, event)
            for event in fresh:
                if event['kind'] != posts.GONE and not self._is_gone(db, event) and (
                        posts.emoji_of(event) if event['kind'] == posts.REACTION else posts.read(event)):
                    self._keep(db, event)
            if heard:
                db.executemany('INSERT OR REPLACE INTO looked VALUES(?,?)', [(each, int(self.clock())) for each in whose])
            old = int(self.clock()) - WINDOW - 7 * DAY
            db.execute('DELETE FROM posts WHERE at<? AND source IS NULL', (old,))
            self._tidy(db)

    # ------------------------------------------------------------ in the server
    def wake(self):
        """Something was finished."""
        self._wish.set()

    def start(self):
        threading.Thread(target=self._run, name='home-gym-friends', daemon=True).start()

    def stop(self):
        self._over = True
        self._wish.set()

    def _used(self):
        with self.store.read() as db:
            return db.execute('SELECT EXISTS(SELECT 1 FROM members WHERE is_on) OR EXISTS(SELECT 1 FROM sending)').fetchone()[0]

    def _run(self):
        while not self._over:
            self._wish.wait(EVERY)
            if self._over:
                return
            self._wish.clear()
            try:
                if self._used():
                    self.look()
            except Exception:                    # whatever it is, the household's server goes on
                print(traceback.format_exc(), file=sys.stderr, flush=True)
                self._problem = 'The server could not look. Its log says why.'


def _iso(seconds):
    return time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(seconds))
