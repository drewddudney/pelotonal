"""The household's AI coach behind the home server: a made-up coach on this computer, and the real server in front."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import http.client
import json
import tempfile
import threading
import unittest

from companion.coach import coach_address
from test_household import Home, free_port


class MadeUpCoach(BaseHTTPRequestHandler):
    def log_message(self, *_):
        pass

    def any(self):
        size = int(self.headers.get('Content-Length') or 0)
        path, _, query = self.path.partition('?')
        self.server.seen.append((self.command, path, query, self.rfile.read(size).decode(), dict(self.headers)))
        status, kind, body, headers = 200, 'application/json', b'{"messages":[]}', {}
        if self.headers.get('Authorization') != 'Bearer ' + (self.server.key or ''):
            status, body = 403, b'{"error":"Not allowed"}'
        elif path == '/coach/v1/status':
            body = json.dumps({'ok': True, 'name': 'Another name', 'model': {'reachable': self.server.model},
                               'profiles': [{'key': k, 'name': 'x'} for k in self.server.people]}).encode()
        elif path == '/coach/v1/oura/callback':
            kind, body = 'text/html; charset=utf-8', b'<h1>Connected</h1>'
        elif path.endswith('/today'):
            status, body, headers = 503, b'{"error":"The model is offline","retryAfter":30}', {'Retry-After': '30'}
        elif self.command == 'DELETE':
            status, kind, body = 204, None, b''
        self.send_response(status)
        if kind:
            self.send_header('Content-Type', kind)
        for name, value in headers.items():
            self.send_header(name, value)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_GET = do_POST = do_PUT = do_DELETE = any


class CoachTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        h = self.h = Home(folder.name)
        h.setup()
        self.enterContext(h.running())
        self.river = h.admin('phone', 'River', '--read', 'Kai')
        self.kai = h.admin('phone', 'Kai', '--write', 'River')
        self.r, self.k, self.t = (p['key'] for p in json.loads(h.admin('status', '--json'))['people'])
        coach = self.coach = ThreadingHTTPServer(('127.0.0.1', 0), MadeUpCoach)
        coach.seen, coach.model, coach.key, coach.people = [], True, None, [self.r, self.k, self.t]
        threading.Thread(target=coach.serve_forever, daemon=True).start()
        self.addCleanup(coach.server_close)
        self.addCleanup(coach.shutdown)
        self.url = 'http://127.0.0.1:%d/coach' % coach.server_port

    def connect(self, *more):
        self.coach.key = self.h.admin('coach', self.url, '--name', 'Robin', *more).splitlines()[-1]

    def ask(self, method, path, token, body=None, expected=200):
        link = http.client.HTTPConnection('127.0.0.1', self.h.mobile, timeout=10)
        headers = {'Host': f'127.0.0.1:{self.h.mobile}'}
        if token:
            headers['Authorization'] = 'Bearer ' + token
        if body is not None:
            headers['Content-Type'] = 'application/json'
        try:
            link.request(method, path, body, headers)
            reply = link.getresponse()
            raw = reply.read()
            self.assertEqual(expected, reply.status, raw)
            self.reply = reply
            return json.loads(raw) if (reply.getheader('Content-Type') or '').startswith('application/json') else raw
        finally:
            link.close()

    def test_a_home_without_a_coach_has_none(self):
        self.assertNotIn('coach', self.ask('GET', '/v1/me', self.river))
        self.ask('GET', '/coach/v1/status', self.river, expected=404)
        self.ask('GET', '/coach/v1/oura/callback?state=x', None, expected=404)
        self.assertEqual('No AI coach is connected.', self.h.admin('coach'))

    def test_the_phone_reaches_the_coach_through_the_server(self):
        self.connect()
        self.assertEqual({'name': 'Robin', 'path': '/coach'}, self.ask('GET', '/v1/me', self.river)['coach'])
        status = self.ask('GET', '/coach/v1/status', self.river)
        self.assertEqual(('Robin', [self.r, self.k]), (status['name'], [p['key'] for p in status['profiles']]))
        chat = f'/coach/v1/profiles/{self.r}/chat'
        self.assertEqual({'messages': []}, self.ask('GET', chat + '?limit=50', self.river))
        self.assertEqual('no-store', self.reply.getheader('Cache-Control'))
        self.ask('POST', chat, self.river, '{"text": "Hello"}')
        method, path, query, body, headers = self.coach.seen[-1]
        self.assertEqual(('POST', chat, '', {'text': 'Hello'}), (method, path, query, json.loads(body)))
        self.assertNotIn(self.river, json.dumps(headers))              # the coach never sees what the phone signs in with
        self.ask('DELETE', chat, self.river, expected=204)
        self.ask('POST', f'/coach/v1/profiles/{self.r}/oura/disconnect', self.river)      # nothing to say, so no body
        said = self.ask('GET', f'/coach/v1/profiles/{self.r}/today', self.river, expected=503)
        self.assertEqual(('The model is offline', '30'), (said['error'], self.reply.getheader('Retry-After')))
        writes = (self.h.data / 'private' / 'companion' / 'writes.jsonl').read_text()
        self.assertIn('"action": "coach"', writes)
        self.assertNotIn('Hello', writes)

    def test_only_who_may_act_as_a_person_reaches_their_coach(self):
        self.connect()
        before = len(self.coach.seen)
        self.ask('GET', f'/coach/v1/profiles/{self.k}/chat', self.river, expected=403)       # may look at Kai, not be Kai
        self.ask('GET', f'/coach/v1/profiles/{self.t}/chat', self.river, expected=403)
        self.ask('GET', f'/coach/v1/profiles/{self.r}/chat', None, expected=401)
        for odd in ('/coach/v1/profiles', '/coach/v1/profiles/%s' % self.r, '/coach/v1/oura/connect?profile=' + self.t,
                    f'/coach/v1/profiles/{self.r}/../{self.t}/chat', f'/coach/v1/profiles/{self.r}/%2e%2e/{self.t}/chat',
                    '/coach/v1/admin'):
            self.ask('GET', odd, self.river, expected=404)
        self.assertEqual(before, len(self.coach.seen))
        self.ask('GET', f'/coach/v1/profiles/{self.r}/chat', self.kai)                       # Kai may act as River

    def test_the_browser_comes_back_from_the_ring_without_a_sign_in(self):
        self.connect()
        self.assertEqual(b'<h1>Connected</h1>', self.ask('GET', '/coach/v1/oura/callback?state=abc&code=1', None))
        self.assertEqual('nosniff', self.reply.getheader('X-Content-Type-Options'))
        self.assertEqual(('/coach/v1/oura/callback', 'state=abc&code=1'), self.coach.seen[-1][1:3])
        self.ask('POST', '/coach/v1/oura/callback', None, '{}', expected=401)

    def test_a_coach_that_is_away_or_was_given_another_key(self):
        self.connect()
        self.assertEqual('The coach is ready.', self.h.admin('coach'))
        self.coach.model = False
        self.assertIn('cannot reach its model', self.h.admin('coach'))
        self.coach.key = 'another'
        self.assertIn('does not accept this home’s key', self.h.admin('coach'))
        self.ask('GET', f'/coach/v1/profiles/{self.r}/chat', self.river, expected=502)       # not 401: the phone is fine
        old = self.coach.key = self.h.admin('coach', '--new-key').splitlines()[-1]
        self.ask('GET', f'/coach/v1/profiles/{self.r}/chat', self.river)
        self.h.admin('coach', '--name', 'Sage')                                              # a new name keeps the key
        self.ask('GET', f'/coach/v1/profiles/{self.r}/chat', self.river)
        self.assertEqual('Sage', self.ask('GET', '/v1/me', self.river)['coach']['name'])
        self.assertNotEqual(old, self.h.admin('coach', 'http://127.0.0.1:%d/coach' % free_port()).splitlines()[-1])
        said = self.ask('GET', f'/coach/v1/profiles/{self.r}/chat', self.river, expected=503)
        self.assertEqual(('Sage is not answering right now', 30), (said['error'], said['retryAfter']))
        self.h.admin('coach', 'off')
        self.assertNotIn('coach', self.ask('GET', '/v1/me', self.river))
        self.assertNotIn(old, self.h.admin('status', '--json'))

    def test_the_coach_signs_in_with_the_same_key(self):
        self.connect()
        me = self.ask('GET', '/v1/me', self.coach.key)
        self.assertEqual({self.r: True, self.k: True, self.t: True}, {p['key']: p['canWrite'] for p in me['profiles']})
        self.assertEqual('Robin', me['coach']['name'])
        new = self.h.admin('add', 'Sky')
        self.assertIn(new, [p['key'] for p in self.ask('GET', '/v1/me', self.coach.key)['profiles']])
        self.ask('GET', f'/v1/profiles/{self.r}/daily-lift', self.coach.key)
        self.ask('GET', f'/v1/profiles/{self.r}/friends', self.coach.key, expected=403)
        self.ask('GET', f'/coach/v1/profiles/{self.r}/chat', self.coach.key, expected=403)
        self.ask('GET', '/v1/bike', self.coach.key, expected=401)
        self.ask('GET', '/v1/machine', self.coach.key, expected=401)
        old = self.coach.key
        self.h.admin('coach', '--new-key')
        self.ask('GET', '/v1/me', old, expected=401)
        self.h.admin('coach', 'off')
        self.assertEqual([], [a for a in json.loads(self.h.admin('status', '--json'))['access'] if a['kind'] == 'coach'])

    def test_addresses(self):
        for good in ('http://127.0.0.1:8748/coach', 'http://localhost:8748', 'http://100.101.102.103:8748/coach/',
                     'https://coach.example.org/coach'):
            self.assertEqual(good.rstrip('/'), coach_address(good))
        for bad in ('', 'coach', 'ftp://127.0.0.1', 'http://192.168.1.4:8748/coach', 'http://coach.example.org', 'https://a@b.example.org',
                    'https://coach.example.org/a?b=c', 'https://coach.example.org/../x', 'http://127.0.0.1:0/coach',
                    'http://127.0.0.1:99999/coach'):
            with self.assertRaises(ValueError, msg=bad):
                coach_address(bad)


if __name__ == '__main__':
    unittest.main()
