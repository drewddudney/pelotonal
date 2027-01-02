"""The page of a home, opened with the one-time link on its own computer: who gets in, and what can be changed."""
import contextlib
from datetime import datetime
import http.client
import json
import re
import sqlite3
import subprocess
import tempfile
import unittest
from urllib.parse import urlsplit
from zoneinfo import ZoneInfo

from test_household import Home


class DashboardTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.h = Home(directory.name)

    def launch(self, *command):
        self.process = subprocess.Popen(self.h.command(*command), stdout=subprocess.PIPE, text=True,
                                        stderr=subprocess.STDOUT)
        self.addCleanup(self.stop)
        link = next((line for line in self.process.stdout if line.startswith('http://127.0.0.1:') and '/#' in line), '')
        address = urlsplit(link.strip())
        self.assertEqual('127.0.0.1', address.hostname)
        self.address = address
        self.origin = 'http://' + address.netloc
        self.key = address.fragment
        self.assertTrue(bool(re.fullmatch('[-_A-Za-z0-9]{43}', self.key)))

    def stop(self):
        if self.process.poll() is None:
            self.process.terminate()
            self.process.wait(timeout=5)
        self.process.stdout.close()

    def ask(self, path, body=None, *, expected=200, method=None, headers=None):
        """One call of the page. Nothing here ever sees the key it was asked with."""
        conn = http.client.HTTPConnection('127.0.0.1', self.address.port, timeout=8)
        try:
            auth = {'Origin': self.origin, 'Authorization': 'Bearer ' + self.key, 'Content-Type': 'application/json', **(headers or {})}
            conn.request(method or ('GET' if body is None else 'POST'), path, None if body is None else json.dumps(body), auth)
            res = conn.getresponse()
            raw = res.read()
            self.assertEqual(expected, res.status, raw)
            self.assertIsNone(res.getheader('Access-Control-Allow-Origin'))
            self.assertFalse(self.key.encode() in raw)
            self.headers = res.headers
            return json.loads(raw) if res.headers.get_content_type() == 'application/json' else raw
        finally:
            conn.close()

    def change(self, action, expected=200, **body):
        return self.ask('/v1/home', dict(body, action=action), expected=expected)

    def open(self):
        self.key = self.ask('/v1/session', {'action': 'open'})['session']

    def test_the_link_opens_one_session(self):
        self.h.setup()
        self.launch('manage_gym.py', 'dashboard')
        for path in ('/', '/gym/', '/gym/gym.css', '/gym/gym.js', '/gym/owner.js'):
            page = self.ask(path, headers={'Authorization': ''})
            self.assertFalse(b'River' in page)
            self.assertIn("frame-ancestors 'none'", self.headers['Content-Security-Policy'])
        for path in ('/manage', '/../household.json', '/gym/../../household.py', '/v1/me', '/v1/rides'):
            self.ask(path, expected=404)
        self.ask('/v1/home', expected=401)
        opening = {'action': 'open'}
        self.ask('/v1/session', opening, headers={'Host': 'gym.example.org'}, expected=403)
        self.ask('/v1/session', opening, headers={'Origin': 'http://127.0.0.1'}, expected=403)
        self.ask('/v1/session', opening, headers={'Authorization': 'Bearer wrong'}, expected=401)
        session = self.ask('/v1/session', opening)['session']
        self.ask('/v1/home', expected=401)                          # the link is spent
        self.ask('/v1/session', opening, expected=401)
        self.key = session
        self.assertEqual(['River', 'Kai', 'Toni'], [row['name'] for row in self.ask('/v1/home')['people']])
        self.assertTrue(self.ask('/v1/gym')['canChange'])
        self.ask('/v1/session', {'action': 'lock'})
        self.assertEqual(0, self.process.wait(timeout=5))
        for path in self.h.data.rglob('*'):
            if path.is_file():
                raw = path.read_bytes()
                self.assertFalse(any(value.encode() in raw for value in (self.key, self.address.fragment)), path)

    def test_everything_an_owner_changes(self):
        self.h.setup()
        self.launch('manage_gym.py', 'dashboard')
        self.open()
        sky = self.change('add', name='Sky')['person']
        self.change('add', name='Sky', expected=400)
        people = {row['name']: row for row in self.ask('/v1/home')['people']}
        river, kai = people['River']['key'], people['Kai']['key']
        state = self.change('slots', bike=[sky, river], tonal=[kai, None])['state']
        self.assertEqual({'Sky': (0, None), 'River': (1, None), 'Kai': (None, 0), 'Toni': (None, None)},
                         {row['name']: (row['bikeSlot'], row['tonalSlot']) for row in state['people']})
        self.assertEqual('Skye', self.change('edit', person=sky, name='Skye')['state']['people'][-1]['name'])
        self.assertIsNone(state['race'])
        self.change('race', counts='luck', expected=400)
        race = self.change('race', counts='distance', challenges=True, dollars=20, percent={river: 90}, riders=[river, kai])['state']['race']
        self.assertEqual(('distance', True, 20, {river: 90}), (race['counts'], race['challenges'], race['months'][0]['dollars'], race['months'][0]['percent']))
        self.assertIsNone(self.change('race', counts=None)['state']['race'])
        self.assertEqual('Corner gym', self.change('club', name='Corner gym', url='https://gym.example.org')['state']['club']['name'])
        self.change('club', name='Corner gym', url='http://gym.example.org', expected=400)

        reply = self.change('phone', owner=sky, label='Sky phone', read=[river])
        token, (grant,) = reply['token'], reply['state']['access']
        self.assertNotIn('digest', grant)
        self.assertIsNone(reply['scan'])                            # no address yet: nothing to scan
        self.assertFalse(token in json.dumps(reply['state']))
        self.assertTrue(self.change('permissions', id=grant['id'], read=[sky], write=[sky], wholeHome=True)['state']['access'][0]['owner'])
        with self.h.running():
            self.assertTrue(self.h.get('/v1/me', token)[1]['owner'])
            self.assertEqual(200, self.h.get('/v1/home', token)[0])
            self.assertEqual(401, self.h.get('/v1/me', self.key)[0])
            self.ask('/v1/home', headers={'Authorization': 'Bearer ' + token}, expected=401)
            self.change('permissions', id=grant['id'], read=[sky], write=[sky], wholeHome=False)
            self.assertEqual((403, 'owner'), (self.h.get('/v1/home', token)[0], self.h.get('/v1/home', token)[1]['right']))
            self.change('revoke', id=grant['id'])
            self.assertEqual(401, self.h.get('/v1/me', token)[0])

        added = self.ask('/v1/gym', {'action': 'add', 'kind': 'peloton-bike', 'name': 'Garage'}, expected=201)
        garage = added['addedMachine']
        home = self.ask('/v1/home')
        self.assertFalse(added['code'] in json.dumps(home))
        self.assertEqual(garage, home['pairing']['machine'])
        self.assertEqual([sky], self.change('who', machine=garage, people=[sky])['state']['machines'][-1]['people'])
        self.change('who', machine=garage, people=[], expected=400)
        self.assertIsNone(self.change('who', machine=garage, people=None)['state']['machines'][-1]['people'])
        self.ask('/v1/gym', {'action': 'cancel'})
        self.assertIsNone(self.ask('/v1/home')['pairing'])
        for wrong in ({'action': 'bike'}, {'action': 5}, {}, [], {'action': 'add'}, {'action': 'phone', 'owner': sky, 'readOnly': 'yes'}):
            self.ask('/v1/home', wrong, expected=400, method='POST')

    def test_who_races_and_from_which_month(self):
        self.h.setup()
        self.launch('manage_gym.py', 'dashboard')
        self.open()
        home = self.ask('/v1/home')
        self.assertEqual((None, [], None, []), (home['race'], home['riders'], home['racers'], home['raceMonths']))
        self.ask('/v1/gym', {'action': 'add', 'kind': 'peloton-bike', 'name': 'Garage'}, expected=201)
        with contextlib.closing(sqlite3.connect(self.h.data / 'private/companion/home.sqlite3')) as db, db:       # as if it had come with its code
            db.execute("UPDATE machines SET digest='0' WHERE link='code'")
        river, kai, toni = (row['key'] for row in home['people'])
        at_home = datetime.now(ZoneInfo(home['timeZone']))
        now, last, following = (f'{month // 12}-{month % 12 + 1:02}' for month in (at_home.year * 12 + at_home.month - 1 + by for by in (0, -1, 1)))

        state = self.change('race', counts='rides', riders=[river, kai], start=following)['state']
        self.assertIsNone(state['race'])
        self.assertEqual([(following, 'rides')], [(rule['from'], rule['counts']) for rule in state['raceMonths']])
        self.assertEqual(([river, kai, toni], [river, kai]), (state['riders'], state['racers']))                # Toni may come back in
        state = self.change('race', counts='distance', start=last)['state']
        self.assertEqual(([river, kai, toni], None), (state['race']['riders'], state['racers']))
        self.assertIn('are over', self.change('race', counts='time', start=last, expected=400)['error'])
        self.assertIn('are over', self.change('race', counts=None, start=last, expected=400)['error'])
        state = self.change('race', counts=None)['state']
        self.assertEqual((None, [(last, 'distance'), (now, 'none')]),
                         (state['race'], [(rule['from'], rule['counts']) for rule in state['raceMonths']]))

    def test_a_home_without_phones(self):
        h = self.h
        h.cli('setup_server.py', '--time-zone', 'UTC', '--person', 'Lee', '--trainer-only', '--port', str(h.trainer))
        self.launch('manage_gym.py', 'dashboard')
        self.open()
        self.change('add', name='Sid')
        self.assertIn('--upgrade', self.ask('/v1/gym', {'action': 'add', 'kind': 'peloton-bike'}, expected=409)['error'])

    def test_single_command_setup_lock_keeps_both_services_running(self):
        h = self.h
        self.launch('setup_server.py', '--person', 'Lee', '--time-zone', 'UTC', '--port', str(h.trainer),
                    '--companion-port', str(h.mobile), '--dashboard')
        self.open()
        sid = self.change('add', name='Sid')['person']
        token = self.change('phone', owner=sid)['token']
        self.ask('/v1/session', {'action': 'lock'})
        self.assertEqual(204, h.get('/generate_204', trainer=True)[0])
        self.assertEqual(['Sid'], [row['name'] for row in h.get('/v1/me', token)[1]['profiles']])
        self.assertEqual(200, h.get('/v1/status', token)[0])
        self.process.terminate()
        self.assertEqual(0, self.process.wait(timeout=8))
