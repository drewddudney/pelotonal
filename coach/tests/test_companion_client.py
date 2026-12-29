"""The companion HTTP client: error mapping, caches, limits, timeouts and what it never sends."""
import os
import socket
import unittest
from unittest import mock

from tests import support  # noqa: F401
from tests.fakes import SYNTHETIC_TOKEN, FakeCompanion, make_config
from workout_mcp import companion
from workout_mcp.companion import CompanionClient, CompanionError
from workout_mcp.log import Logger


class Client(unittest.TestCase):
    def setUp(self):
        self.fake = FakeCompanion('v2').start()
        self.client = CompanionClient(make_config(self.fake.url), Logger('quiet'))

    def tearDown(self):
        self.fake.close()

    def kind(self, status, body):
        self.fake.fail['/v1/health'] = (status, body)
        with self.assertRaises(CompanionError) as caught:
            self.client.health()
        return caught.exception

    def test_error_mapping(self):
        cases = [(401, {'error': 'x'}, 'auth'), (403, {'error': 'x'}, 'forbidden'),
                 (404, {'error': 'Unknown path'}, 'not_available'), (404, {'error': 'Backend: gone'}, 'not_found'),
                 (404, {'error': 'Daily Lift routes are turned off'}, 'not_available'),
                 (405, None, 'not_available'), (501, {'error': 'not yet'}, 'not_available'),
                 (409, {'error': 'busy'}, 'conflict'), (429, {'error': 'slow down'}, 'rate_limited'),
                 (412, {'error': 'taken'}, 'precondition_failed'), (421, {'error': 'host name'}, 'forbidden'),
                 (400, {'error': 'bad'}, 'bad_request'), (500, {'error': 'boom'}, 'server'),
                 (502, None, 'server'), (302, None, 'bad_reply'), (200, b'not json', 'bad_reply')]
        for status, body, expected in cases:
            self.assertEqual(self.kind(status, body).kind, expected, (status, body))
        error = self.kind(400, {'error': 'The plan is not allowed', 'errors': ['first', 'second']})
        self.assertEqual((error.message, error.details), ('The plan is not allowed', ['first', 'second']))

    def test_redirects_are_not_followed(self):
        self.kind(302, None)
        self.assertEqual(self.fake.count('/v1/'), 1)
        self.assertEqual(self.fake.count('/v1/elsewhere'), 0)

    def test_reply_size_limit(self):
        with mock.patch.object(companion, 'MAX_REPLY_BYTES', 100):
            with self.assertRaises(CompanionError) as caught:
                self.client.catalog()
        self.assertEqual(caught.exception.kind, 'bad_reply')

    def test_caches(self):
        self.client.catalog()
        self.client.catalog()
        self.client.me()
        self.client.me()
        self.client.status()
        self.client.status()
        self.client.profile_movements('alpha')
        self.client.profile_movements('alpha')
        for route in ('/v1/movements', '/v1/me', '/v1/status', '/v1/profiles/alpha/movements'):
            self.assertEqual(self.fake.count(route), 1, route)
        self.client.status(fresh=True)                       # the write tools: never the cached answer
        self.assertEqual(self.fake.count('/v1/status'), 2)
        self.client.status()
        self.assertEqual(self.fake.count('/v1/status'), 2)    # and the fresh answer is cached again

    def test_deep_reply_is_unreadable_not_a_crash(self):
        self.fake.fail['/v1/health'] = (200, b'[' * 100000 + b']' * 100000)
        with self.assertRaises(CompanionError) as caught:
            self.client.health()
        self.assertEqual(caught.exception.kind, 'bad_reply')

    def test_extra_headers_never_replace_the_token_host_or_origin(self):
        fake = FakeCompanion('v2', token=SYNTHETIC_TOKEN).start()
        self.addCleanup(fake.close)
        client = CompanionClient(make_config(fake.url, token=True), Logger('quiet'))
        client.request('GET', '/v1/health', headers={'Authorization': 'Bearer other', 'Origin': 'https://x.invalid',
                                                     'If-None-Match': '*'})
        last = fake.requests[-1]
        self.assertEqual((last['authorization'], last['origin'], last['if_none_match']), (True, False, '*'))

    def test_status_absent_on_v1(self):
        with FakeCompanion('v1') as old:
            client = CompanionClient(make_config(old.url), Logger('quiet'))
            self.assertIsNone(client.status())
            self.assertIsNone(client.status())
            self.assertEqual(old.count('/v1/status'), 1)

    def test_timeout_and_refused(self):
        self.fake.delay = 1.0
        slow = CompanionClient(make_config(self.fake.url, timeout_s=0.3), Logger('quiet'))
        with self.assertRaises(CompanionError) as caught:
            slow.health()
        self.assertEqual(caught.exception.kind, 'unreachable')
        sock = socket.socket()
        sock.bind(('127.0.0.1', 0))
        port = sock.getsockname()[1]
        sock.close()
        closed = CompanionClient(make_config('http://127.0.0.1:%d' % port), Logger('quiet'))
        with self.assertRaises(CompanionError) as caught:
            closed.health()
        self.assertEqual(caught.exception.kind, 'unreachable')

    def test_headers(self):
        self.client.health()
        with_token = CompanionClient(make_config(self.fake.url, token=True), Logger('quiet'))
        with_token.health()
        first, second = self.fake.requests
        self.assertFalse(first['authorization'])
        self.assertTrue(second['authorization'])
        self.assertFalse(first['origin'] or second['origin'])
        self.assertTrue(first['user_agent'].startswith('workout-mcp/'))
        self.assertEqual(with_token.token, SYNTHETIC_TOKEN)

    def test_proxy_settings_are_ignored(self):
        with mock.patch.dict(os.environ, {'HTTP_PROXY': 'http://127.0.0.1:9', 'http_proxy': 'http://127.0.0.1:9'}):
            self.assertTrue(self.client.health()['ok'])


if __name__ == '__main__':
    unittest.main()
