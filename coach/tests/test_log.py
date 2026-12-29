"""Logs: stderr only, one line per entry, secrets and contact details masked."""
import io
import unittest

from tests import support  # noqa: F401
from tests.fakes import SYNTHETIC_TOKEN, sid
from workout_mcp.log import Logger, mask


class Log(unittest.TestCase):
    def test_mask(self):
        jwt_like = 'eyJ' + 'a' * 12 + '.' + 'b' * 12 + '.' + 'c' * 6
        mail = 'someone' + '@' + 'example.org'
        line = 'Authorization: Bearer %s jwt=%s mail %s id %s serial 12345678 token=abcdefgh' % (
            SYNTHETIC_TOKEN, jwt_like, mail, sid('x'))
        masked = mask(line)
        for secret in (SYNTHETIC_TOKEN, jwt_like, mail, sid('x'), '12345678', 'abcdefgh'):
            self.assertNotIn(secret, masked)
        self.assertIn(':id', masked)
        self.assertIn(':serial', masked)

    def test_logger(self):
        stream = io.StringIO()
        log = Logger('info', stream)
        log.add_secret('plain-secret-value')
        log.info('line one\nline two plain-secret-value')
        log.debug('not shown at info level')
        log.warn('warned')
        text = stream.getvalue()
        self.assertEqual(len(text.splitlines()), 2)
        self.assertNotIn('plain-secret-value', text)
        self.assertNotIn('not shown', text)
        quiet = io.StringIO()
        Logger('quiet', quiet).info('hidden')
        Logger('quiet', quiet).error('shown')
        self.assertEqual(len(quiet.getvalue().splitlines()), 1)


if __name__ == '__main__':
    unittest.main()
