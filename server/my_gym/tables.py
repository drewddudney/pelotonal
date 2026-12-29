"""What My Gym keeps in the home's database (home.sqlite3), and how an older one is brought here.

Times are in seconds, except workouts.ended, photos.updated_at and move.at, which are in milliseconds. `person` is always the
key of a person. A workout without a summary was deleted, for good.
"""
import json
import os
import re
import sqlite3
import time
import uuid

VERSION = 1
TABLES = (
    '''CREATE TABLE machines(
        id TEXT PRIMARY KEY, kind TEXT NOT NULL, name TEXT NOT NULL, room TEXT NOT NULL,
        link TEXT NOT NULL CHECK(link IN ('backend','code','hand')), digest TEXT UNIQUE, app TEXT NOT NULL DEFAULT '',
        people TEXT, added INTEGER NOT NULL, seen INTEGER, removed INTEGER)''',
    '''CREATE TABLE machine_code(
        singleton INTEGER PRIMARY KEY CHECK(singleton=1), id TEXT NOT NULL, machine TEXT NOT NULL REFERENCES machines(id),
        digest TEXT NOT NULL, expires INTEGER NOT NULL, attempts INTEGER NOT NULL)''',
    '''CREATE TABLE workouts(
        id TEXT PRIMARY KEY, seq INTEGER NOT NULL UNIQUE, machine TEXT NOT NULL REFERENCES machines(id), kind TEXT NOT NULL,
        person TEXT NOT NULL, revision INTEGER NOT NULL, ended INTEGER NOT NULL, summary TEXT, received INTEGER NOT NULL)''',
    'CREATE INDEX person_workouts ON workouts(person, ended DESC, id) WHERE summary IS NOT NULL',
    'CREATE INDEX kind_workouts ON workouts(kind, ended DESC, id) WHERE summary IS NOT NULL',
    'CREATE INDEX machine_workouts ON workouts(machine)',
    'CREATE TABLE charts(workout TEXT PRIMARY KEY REFERENCES workouts(id), data BLOB NOT NULL)',
    'CREATE TABLE goals(person TEXT NOT NULL, kind TEXT NOT NULL, minutes INTEGER NOT NULL, PRIMARY KEY(person, kind))',
    'CREATE TABLE photos(person TEXT PRIMARY KEY, jpeg BLOB, etag TEXT, updated_at INTEGER NOT NULL, changed_by TEXT NOT NULL)',
    '''CREATE TABLE race_rules(
        month TEXT PRIMARY KEY, counts TEXT NOT NULL, challenges INTEGER NOT NULL, dollars INTEGER NOT NULL, percent TEXT NOT NULL)''',
    '''CREATE TABLE move(
        person TEXT NOT NULL, month TEXT NOT NULL, calories INTEGER NOT NULL, at INTEGER NOT NULL, PRIMARY KEY(person, month))''',
    'CREATE TABLE funds(person TEXT PRIMARY KEY, name TEXT NOT NULL, target INTEGER NOT NULL)',
    'CREATE TABLE notes(name TEXT PRIMARY KEY, value TEXT NOT NULL)',
    'ALTER TABLE access ADD COLUMN owner INTEGER NOT NULL DEFAULT 0',
)


def prepare(home):
    """Makes the tables, once. A home that already had a bike keeps it, its rides and everybody's goals."""
    with home.connect() as db:
        version = db.execute('PRAGMA user_version').fetchone()[0]
        older = {row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    if version > VERSION:
        raise RuntimeError('home.sqlite3 was written by a newer version of this server')
    if version == VERSION:
        return
    if 'rides' in older:
        _copy(home.path, home.path.with_name('home-before-my-gym.sqlite3'))
    with home.connect(write=True) as db:
        if db.execute('PRAGMA user_version').fetchone()[0] == VERSION:
            return                                  # another process was faster
        for statement in TABLES:
            db.execute(statement)
        if 'rides' in older:
            _bikes(db)
        db.execute('PRAGMA user_version=%d' % VERSION)


def _copy(path, to):
    if to.exists():
        return
    os.close(os.open(to, os.O_CREAT | os.O_WRONLY, 0o600))
    source, target = sqlite3.connect(path), sqlite3.connect(to)
    try:
        source.backup(target)
    finally:
        source.close()
        target.close()


def _bikes(db):
    """Before My Gym a bike had tables of its own. Its key stays good, so nobody has to connect it again."""
    now, machines = int(time.time()), {}
    older = {row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    for row in db.execute('''SELECT device,name,reads,digest,created,revoked FROM bikes JOIN access ON access_id=id
                             ORDER BY revoked IS NULL, created''').fetchall():
        machines[row['device']] = _machine(db, row['name'], row['created'], row['digest'], row['reads'], row['revoked'])
    for row in db.execute('SELECT * FROM rides ORDER BY completed,id').fetchall():
        if row['device'] not in machines:
            machines[row['device']] = _machine(db, 'Bike', now, None, None, now)
        summary = row['summary'] and _summary(json.loads(row['summary']))
        db.execute('INSERT INTO workouts VALUES(?,(SELECT COALESCE(MAX(seq),0)+1 FROM workouts),?,?,?,?,?,?,?)',
                   (row['id'], machines[row['device']], 'peloton-bike', row['rider'], row['revision'], row['completed'], summary, now))
    for row in db.execute('SELECT * FROM preferences').fetchall():
        chosen = json.loads(row['settings'])
        if chosen.get('goalMinutes'):
            db.execute('INSERT INTO goals VALUES(?,?,?)', (row['rider'], 'peloton-bike', chosen['goalMinutes']))
        if chosen.get('fundName') or chosen.get('fundTarget'):
            db.execute('INSERT INTO funds VALUES(?,?,?)', (row['rider'], chosen.get('fundName') or '', chosen.get('fundTarget') or 0))
    for row in db.execute('SELECT * FROM competition').fetchall() if 'competition' in older else ():
        # Zone points and the weekly challenges decided that prize. Without a prize the race is off until somebody turns it on.
        if row['dollars'] and row['first_month']:
            db.execute('INSERT INTO race_rules VALUES(?,?,1,?,?)', (row['first_month'], 'points', min(row['dollars'], 100_000), '{}'))
    for table in ('rides', 'bikes', 'preferences', 'competition', 'pairing'):
        db.execute('DROP TABLE IF EXISTS ' + table)
    db.execute("DELETE FROM access WHERE kind='bike'")


def _machine(db, name, added, digest, people, removed):
    ident = 'm' + uuid.uuid4().hex
    db.execute('INSERT INTO machines VALUES(?,?,?,?,?,?,?,?,?,?,?)', (
        ident, 'peloton-bike', name[:40], '', 'code', None if removed else digest, '', people, added, added, removed))
    return ident


def _summary(ride):
    plain = ('id', 'rider', 'completedAt', 'durationMs', 'title', 'mode')
    return json.dumps({'durationMs': ride['durationMs'], 'title': ride.get('title', ''), 'mode': ride.get('mode', ''),
                       'metrics': {key: value for key, value in ride.items() if key not in plain}},
                      ensure_ascii=False, sort_keys=True, separators=(',', ':'))


def note(db, name):
    row = db.execute('SELECT value FROM notes WHERE name=?', (name,)).fetchone()
    return json.loads(row[0]) if row else None


def keep_note(db, name, value):
    if value is None:
        db.execute('DELETE FROM notes WHERE name=?', (name,))
    else:
        db.execute('INSERT OR REPLACE INTO notes VALUES(?,?)', (name, json.dumps(value, ensure_ascii=False)))


MONTH = re.compile(r'20[0-9]{2}-(?:0[1-9]|1[0-2])')
