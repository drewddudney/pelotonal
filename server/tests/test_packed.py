"""Long lists go out packed to whoever can unpack them, with the same words in them. Nothing with a code or a key ever does."""
import gzip
import http.client
import json
import tempfile
import unittest

from companion.packed import LEAST
from test_household import Home
from trainer_client import DEVICE, Person


class PackedTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.h = Home(temp.name)
        self.h.setup('--url', 'https://gym.example.org')

    def ask(self, conn, path, token, accepts=None, body=None):
        """(status, headers, what went over the line)"""
        conn.putrequest('GET' if body is None else 'POST', path, skip_accept_encoding=True)
        raw = None if body is None else json.dumps(body).encode()
        for name, value in (('Authorization', 'Bearer ' + token), ('Accept-Encoding', accepts),
                            *((('Content-Type', 'application/json'), ('Content-Length', str(len(raw)))) if raw else ())):
            if value is not None:
                conn.putheader(name, value)
        conn.endheaders(raw)
        answer = conn.getresponse()
        return answer.status, dict(answer.headers), answer.read()

    def check(self, port, token, long, never):
        """The answers of `never`."""
        answers = {}
        conn = http.client.HTTPConnection('127.0.0.1', port, timeout=8)
        self.addCleanup(conn.close)
        for path in long:
            status, plain, whole = self.ask(conn, path, token)
            self.assertEqual((200, None, 'Accept-Encoding'), (status, plain.get('Content-Encoding'), plain.get('Vary')), path)
            self.assertGreater(len(whole), LEAST, path)
            for accepts in ('gzip', 'GZIP;q=0.5, identity', 'br, deflate, gzip'):
                status, packed, sent = self.ask(conn, path, token, accepts)
                self.assertEqual((200, 'gzip', 'Accept-Encoding'), (status, packed['Content-Encoding'], packed['Vary']), path)
                self.assertEqual((str(len(sent)), json.loads(whole)), (packed['Content-Length'], json.loads(gzip.decompress(sent))), path)
                self.assertLess(3 * len(sent), len(whole), path)
                given = ('Content-Length', 'Content-Encoding', 'Date')
                self.assertEqual(*({key: value for key, value in each.items() if key not in given} for each in (plain, packed)), path)
            for accepts in ('identity', 'gzip;q=0', 'gzip; q=0.0, br', 'x-gzip'):
                status, headers, again = self.ask(conn, path, token, accepts)
                self.assertEqual((200, None, whole), (status, headers.get('Content-Encoding'), again), (path, accepts))
        for path, body in never:
            status, headers, sent = self.ask(conn, path, token, 'gzip', body)
            self.assertNotIn('Content-Encoding', headers, path)
            self.assertNotIn('Vary', headers, path)
            answers[path, body is not None] = json.loads(sent)
        return answers

    def test_the_trainer_and_the_phone_get_long_lists_packed(self):
        h = self.h
        phone = h.admin('phone', 'River', '--write', 'Kai', '--write', 'Toni')
        with h.running():
            river = Person(h, 'River')
            workout = river.custom()['Strong Middle']['workoutId']
            self.check(h.trainer, river.token,
                       ('/v6/api/movements', '/local/homegym/v3/v6/api/movements', '/v6/api/workouts/' + workout,
                        '/v6/api/explore/custom-workouts'),
                       (('/local/profiles/select', dict(profileId=river.profile, device=DEVICE)), ('/local/friends/' + river.id, None),
                        ('/local/gym/people', None), ('/local/profiles', None), ('/v6/api/users/userinfo', None),
                        ('/v6/api/workouts/nobody', None), ('/v6/api/goals', None)))
            key = h.get('/v1/me', phone)[1]['profiles'][0]['key']
            said = self.check(h.mobile, phone, ('/v1/movements',),
                              (('/v1/me', None), ('/v1/gym', dict(action='add', kind='peloton-bike', name='Garage')), ('/v1/gym', None), ('/v1/home', None),
                               ('/v1/profiles/%s/friends' % key, None), ('/v1/profiles/%s/activities/nobody' % key, None)))
            self.assertIn('code', said['/v1/gym', True])


if __name__ == '__main__':
    unittest.main()
