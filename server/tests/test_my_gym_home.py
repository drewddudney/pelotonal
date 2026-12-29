"""My Gym on a real home: what phones, the page, machines in the home network and the trainer get over HTTP."""
import base64
import contextlib
import hashlib
import http.client
import json
import sqlite3
import ssl
import tempfile
import time
import unittest

import made_up_pictures as pictures
from companion.household import local_household
from my_gym.tables import keep_note
from test_household import Home, free_port

HOUR = 3_600_000


def ride(ident, person, ago=1, **more):
    return {'id': ident, 'person': person, 'endedAtMs': int(time.time() * 1000) - ago * HOUR, 'durationMs': 1_800_000, 'title': 'Hills',
            'metrics': {'distanceMeters': 9000, 'workJoules': 300_000}, **more}


class Base(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.h = Home(temp.name)
        self.h.setup()

    def keys(self):
        return [row['key'] for row in json.loads(self.h.admin('status', '--json'))['people']]

    def ask(self, path, token, status=200, **more):
        found, value = self.h.get(path, token, **more)
        self.assertEqual(status, found, value)
        return value


class Phones(Base):
    def test_my_gym_for_phones(self):
        h = self.h
        river, kai, toni = self.keys()
        whole = h.admin('phone', 'River', '--write', 'Kai', '--whole-home')
        guest = h.admin('phone', 'Kai')
        with h.running():
            me = self.ask('/v1/me', whole)
            self.assertEqual((True, True, True, 'Europe/London'), (me['owner'], me['gym'], me['rideFeed'], me['timeZone']))
            self.assertNotIn('owner', self.ask('/v1/me', guest))
            state = self.ask('/v1/gym', whole)
            self.assertEqual([river, kai], [row['key'] for row in state['people']])
            self.assertTrue(state['canChange'])
            self.assertEqual(['tonal'], [row['kind'] for row in state['machines']])
            # A machine shows everybody, so somebody with a right to one person only cannot add one.
            self.assertFalse(self.ask('/v1/gym', guest)['canChange'])
            refused = self.ask('/v1/gym', guest, 403, method='POST', body={'action': 'add', 'kind': 'peloton-bike'})
            self.assertEqual('write', refused['right'])
            added = self.ask('/v1/gym', whole, 201, method='POST', body={'action': 'add', 'kind': 'peloton-bike', 'name': 'Attic'})
            self.assertRegex(added['code'], '^[0-9]{8}$')
            self.assertNotIn('code', self.ask('/v1/gym', whole))
            bike = self.ask('/v1/machine/pair', None, 201, method='POST', body={'code': added['code'], 'app': '1.2', 'kind': 'peloton-bike'})
            self.assertEqual([river, kai, toni], [row['key'] for row in bike['people']])
            token = bike['token']
            self.ask('/v1/machine/sessions', token, method='PUT', body={'items': [ride('one', river), ride('two', kai, 2)]})
            chart = {'trace': base64.b64encode(b'made up').decode()}
            self.ask('/v1/machine/trace/one', token, method='PUT', body=chart)
            self.assertEqual(['one', 'two'], [row['id'] for row in self.ask('/v1/machine/sessions?after=0&limit=5', token)['items']])
            self.ask('/v1/machine/sessions?limit=101', token, 400)
            self.assertEqual(['one', 'two'], [row['id'] for row in self.ask('/v1/rides', whole)['items']])
            self.assertEqual(['two'], [row['id'] for row in self.ask('/v1/rides', guest)['items']])
            self.assertEqual(chart, self.ask('/v1/rides/one/trace', whole))
            self.ask('/v1/rides/one/trace', guest, 404)
            self.assertEqual({kai}, set(self.ask('/v1/week', guest)['people']))
            self.assertEqual(30, self.ask('/v1/week', whole)['people'][river]['total']['minutes'])
            for path in ('/v1/me', '/v1/gym', '/v1/rides'):
                self.ask(path, token, 401)
            for path in ('/v1/machine', '/v1/machine/sessions'):
                self.ask(path, whole, 401)

    def test_looks_and_the_move_ring(self):
        h = self.h
        river, kai, _ = self.keys()
        own, seen = h.admin('phone', 'River', '--read', 'Kai'), {}
        with h.running():
            jpeg = pictures.jpeg(256, pictures.ANA)
            body = {'jpeg': base64.b64encode(jpeg).decode()}
            row = self.ask(f'/v1/profiles/{river}/photo', own, method='PUT', body=body)
            self.assertEqual(hashlib.sha256(jpeg).hexdigest(), row['photo']['etag'])
            self.assertEqual('look', self.ask(f'/v1/profiles/{kai}/photo', own, 403, method='PUT', body=body)['right'])
            self.assertEqual('#FF4D49', self.ask(f'/v1/profiles/{river}/look', own, method='PUT', body={'color': '#ff4d49'})['color'])
            line = http.client.HTTPConnection('127.0.0.1', h.mobile, timeout=8)
            with contextlib.closing(line):
                line.request('GET', f'/v1/profiles/{river}/photo', headers={'Authorization': 'Bearer ' + own})
                answer = line.getresponse()
                self.assertEqual(('image/jpeg', jpeg), (answer.headers['Content-Type'], answer.read()))
            # The trainer shows the same face, without a sign-in: only this computer can ask.
            faces = h.get('/local/gym/people', trainer=True)[1]['people']
            self.assertEqual(('#FF4D49', row['photo']['etag']), (faces[0]['color'], faces[0]['photo']['etag']))
            month = time.strftime('%Y-%m', time.gmtime())
            ring = {'month': month, 'calories': 700, 'at': int(time.time() * 1000)}
            self.ask(f'/v1/profiles/{river}/move', own, 409, method='PUT', body=ring)
            h.admin('race', 'move', '--rider', 'River', '--rider', 'Kai')
            self.assertEqual({'kept': True}, self.ask(f'/v1/profiles/{river}/move', own, method='PUT', body=ring))
            self.ask(f'/v1/profiles/{kai}/move', own, 403, method='PUT', body=ring)

    def test_a_home_with_names_from_before_tells_them(self):
        """Apps that kept people under another id find them again, and nobody is there twice."""
        river, *_ = self.keys()
        phone = self.h.admin('phone', 'River', '--read', 'Kai')
        with local_household(self.h.data).connect(write=True) as db:
            keep_note(db, 'older ids', {river: 'river-1'})
        with self.h.running():
            told = [row.get('icloud') for row in self.ask('/v1/me', phone)['profiles']]
        self.assertEqual(['river-1', None], told)

    def test_the_trainer_shows_the_whole_week(self):
        h = self.h
        code = h.admin('bike', 'Attic', '--all').split()[0]
        with h.running():
            bike = self.ask('/v1/machine/pair', None, 201, method='POST', body={'code': code})
            river = bike['people'][0]['key']
            self.ask('/v1/machine/sessions', bike['token'], method='PUT', body={'items': [ride('one', river, 0)]})
            person = h.get('/local/profiles', trainer=True)[1]['profiles'][0]
            session = h.get('/local/profiles/select', trainer=True, method='POST', body={'profileId': person['id'], 'device': 'FICTIONAL_33'})[1]
            person = person['nativeUserId']
            status, week = h.get(f'/local/gym/{person}/week', session['access_token'], trainer=True, headers={'Request-Tag': person})
            self.assertEqual(200, status, week)
            self.assertEqual(['peloton-bike'], [row['kind'] for row in week['recent']])
            self.assertEqual(['lb lifted', 'min ridden', 'active day'], [row['word'] for row in week['figures']])


class Door(Base):
    def test_a_bike_without_the_address_of_the_phones(self):
        """The door is made for the home network. Its server is asked here on this computer, with its own certificate."""
        from my_gym import door
        for wrong in ('127.0.0.1', '8.8.8.8', 'home.example.org'):
            self.h.admin('door', wrong, ok=False)
        said = self.h.admin('door', '192.168.1.20')
        self.assertIn('https://192.168.1.20:8752', said)
        out = self.h.admin('bike', 'Attic', '--all').split('\n')
        check = json.loads(self.h.admin('status', '--json'))['pairing']['check']
        self.assertRegex(check, '^[0-9]{5} [0-9]{4} [0-9]{4}$')
        self.assertIn(check, said)
        folder = self.h.data / 'private' / 'companion' / 'door'
        cert, key = folder / 'door.pem', folder / 'door.key'
        self.assertEqual(0o600, key.stat().st_mode & 0o777)

        from companion.household import local_household
        home = local_household(self.h.data)
        server = door.Server(home.gym, '127.0.0.1', free_port(), cert, key)
        import threading
        threading.Thread(target=server.serve_forever, args=(.01,), daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        trust = ssl.create_default_context(cafile=cert)
        trust.check_hostname = False
        said = []

        def tell(method, path, body=None, status=200, **headers):
            line = http.client.HTTPSConnection('127.0.0.1', server.server_port, timeout=8, context=trust)
            with contextlib.closing(line):
                line.connect()
                said.append(door.check_number(line.sock.getpeercert(True)))
                line.request(method, path, body and json.dumps(body), headers)
                answer = line.getresponse()
                raw = answer.read()
                self.assertEqual(status, answer.status, raw)
                return json.loads(raw)
        bike = tell('POST', '/v1/machine/pair', {'code': out[0]}, 201)
        self.assertEqual({check}, set(said))
        own = {'Authorization': 'Bearer ' + bike['token']}
        self.assertEqual(3, len(tell('GET', '/v1/machine', **own)['people']))
        tell('PUT', '/v1/machine/sessions', {'items': [ride('one', bike['people'][0]['key'])]}, **own)
        self.assertEqual('one', tell('GET', '/v1/machine/sessions?after=0', **own)['items'][0]['id'])
        for path in ('/v1/me', '/v1/gym', '/gym/', '/v1/rides', '/local/gym/people', '/v1/bike'):
            tell('GET', path, status=404, **own)
        tell('GET', '/v1/machine', status=401)
        tell('GET', '/v1/machine', status=403, Origin='https://example.org', **own)
        self.h.admin('door', 'off')
        self.assertNotIn('check', json.dumps(json.loads(self.h.admin('status', '--json'))['pairing']))

    def test_the_door_opens_with_the_server_and_closes_with_it(self):
        self.h.admin('door', '10.255.255.254')                      # not the address of this computer: the server runs without it
        with self.h.running():
            time.sleep(.3)
            self.assertEqual(401, self.h.get('/v1/me')[0])
        self.assertIn('the door for machines stays closed', self.h.log.read_text())


class Upgrade(Base):
    def test_a_home_from_before_my_gym_keeps_its_bike_and_its_rides(self):
        river, kai, _ = self.keys()
        path = self.h.data / 'private' / 'companion' / 'home.sqlite3'
        token = 'hgc_' + 'a' * 43
        old = {'durationMs': 600000, 'measuredMs': 600000, 'workJoules': 80000, 'title': 'Winter miles', 'zoneMs': [1, 2, 3, 4, 5]}
        with contextlib.closing(sqlite3.connect(path)) as db, db:
            for (name,) in db.execute("SELECT name FROM sqlite_master WHERE type='table'").fetchall():
                if name not in ('home', 'access', 'watch_slots'):
                    db.execute('DROP TABLE ' + name)
            db.executescript('''
                ALTER TABLE access DROP COLUMN owner;
                CREATE TABLE bikes(access_id TEXT PRIMARY KEY, device TEXT NOT NULL);
                CREATE TABLE rides(id TEXT PRIMARY KEY, rider TEXT, device TEXT, revision INTEGER, completed INTEGER, summary TEXT);
                CREATE TABLE preferences(rider TEXT PRIMARY KEY, settings TEXT);
                CREATE TABLE competition(singleton INTEGER PRIMARY KEY CHECK(singleton=1), dollars INTEGER NOT NULL, first_month TEXT);
                CREATE TABLE pairing(singleton INTEGER PRIMARY KEY);
                PRAGMA user_version=0''')
            db.execute('INSERT INTO access VALUES(?,?,?,?,?,?,?,?,?,?)', (
                'b1', 'bike', 'Garage', None, json.dumps([river, kai]), '[]', hashlib.sha256(token.encode()).hexdigest(), None, 1_760_000_000, None))
            db.execute("INSERT INTO bikes VALUES('b1','d1')")
            for n, person in enumerate((river, kai, river)):
                db.execute('INSERT INTO rides VALUES(?,?,?,?,?,?)', (
                    f'r{n}', person, 'd1', 1, 1_760_000_000_000 + n * 86_400_000,
                    json.dumps(dict(old, id=f'r{n}', rider=person, completedAt='x')) if n < 2 else None))
            db.execute('INSERT INTO preferences VALUES(?,?)', (river, json.dumps({'goalMinutes': 90, 'fundName': 'Skis'})))
            db.execute("INSERT INTO competition VALUES(1,20,'2025-10')")
        phone = self.h.admin('phone', 'River', '--read', 'Kai')
        self.assertTrue(path.with_name('home-before-my-gym.sqlite3').is_file())
        with self.h.running():
            feed = self.ask('/v1/rides', phone)
            self.assertEqual(['r1', 'r0'], [row['id'] for row in feed['items']])
            self.assertEqual(('Winter miles', [1, 2, 3, 4, 5]), (feed['items'][0]['title'], feed['items'][0]['zoneMs']))
            self.assertEqual({river: 90}, feed['settings']['goalMinutes'])
            race = feed['settings']['race']
            self.assertEqual(('points', True, '2025-10', 20), tuple(race['months'][0][key] for key in ('counts', 'challenges', 'from', 'dollars')))
            self.assertEqual({river: {'name': 'Skis', 'target': 0}}, feed['settings']['funds'])
            bike = self.ask('/v1/machine', token)
            self.assertEqual(([river, kai], 'Garage'), ([row['key'] for row in bike['people']], bike['machine']['name']))
            self.assertEqual([True], [row['deleted'] for row in self.ask('/v1/machine/sessions', token)['items'] if row['id'] == 'r2'])
            self.assertEqual(200, self.h.get('/v1/bike', token)[0])


if __name__ == '__main__':
    unittest.main()
