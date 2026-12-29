"""Configuration: environment and file precedence, owner-only secrets, URL and value checks."""
import json
import os
import shutil
import tempfile
import unittest

from tests import support  # noqa: F401
from tests.fakes import SYNTHETIC_TOKEN
from workout_mcp.config import load_config, normalize_url

POSIX = os.name != 'nt'


class Config(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix='workout-mcp-config-test-')
        self.addCleanup(shutil.rmtree, self.dir, True)
        self.env = {'XDG_CONFIG_HOME': os.path.join(self.dir, 'xdg')}

    def write(self, name, data, mode=0o600):
        path = os.path.join(self.dir, name)
        with open(path, 'w', encoding='utf-8') as handle:
            handle.write(data if isinstance(data, str) else json.dumps(data))
        os.chmod(path, mode)
        return path

    def load(self, path=None, **env):
        merged = dict(self.env)
        merged.update(env)
        return load_config(path, merged)

    def test_environment_only(self):
        cfg = self.load(WORKOUT_MCP_URL='http://127.0.0.1:8801/', WORKOUT_MCP_TOKEN=SYNTHETIC_TOKEN)
        self.assertEqual(cfg.problems, [])
        self.assertEqual(cfg.companion_url, 'http://127.0.0.1:8801')
        self.assertEqual((cfg.token, cfg.token_source), (SYNTHETIC_TOKEN, 'environment'))
        self.assertNotIn(SYNTHETIC_TOKEN, json.dumps(cfg.describe()))

    def test_url_rules(self):
        ok = {'http://localhost:8801': 'http://localhost:8801', 'http://[::1]:8801/v1/': 'http://[::1]:8801',
              'https://trainer.example.org/api/v1': 'https://trainer.example.org/api'}
        for given, expected in ok.items():
            self.assertEqual(normalize_url(given), expected)
        for bad in ('http://192.0.2.10:8801', 'ftp://127.0.0.1', 'http://user:pw@127.0.0.1', 'http://127.0.0.1/?a=1',
                    'https:///nohost', '', 'http://127.0.0.1:99999'):
            with self.assertRaises(ValueError):
                normalize_url(bad)
        self.assertEqual(normalize_url('http://192.0.2.10:8801', allow_insecure_http=True), 'http://192.0.2.10:8801')
        cfg = self.load(WORKOUT_MCP_URL='http://192.0.2.10:8801')
        self.assertTrue(any('plain http' in p for p in cfg.problems))
        self.assertIsNone(cfg.companion_url)

    def test_missing_url(self):
        self.assertTrue(any('no companion URL' in p for p in self.load().problems))

    @unittest.skipUnless(POSIX, 'file modes are POSIX')
    def test_config_file_with_token_must_be_private(self):
        path = self.write('config.json', {'companion_url': 'http://127.0.0.1:8801', 'token': SYNTHETIC_TOKEN}, 0o644)
        cfg = self.load(path)
        self.assertIsNone(cfg.token)
        self.assertTrue(any('chmod 600' in p for p in cfg.problems))
        os.chmod(path, 0o600)
        cfg = self.load(path)
        self.assertEqual((cfg.problems, cfg.token_source), ([], 'config file'))

    @unittest.skipUnless(POSIX, 'file modes are POSIX')
    def test_token_file_rules(self):
        good = self.write('token', SYNTHETIC_TOKEN + '\n')
        cfg = self.load(WORKOUT_MCP_URL='http://127.0.0.1:1', WORKOUT_MCP_TOKEN_FILE=good)
        self.assertEqual((cfg.problems, cfg.token, cfg.token_source), ([], SYNTHETIC_TOKEN, 'token file'))
        loose = self.write('loose-token', SYNTHETIC_TOKEN, 0o640)
        cases = {loose: 'other users', os.path.join(self.dir, 'missing'): 'does not exist',
                 self.write('spaced', 'two words here'): 'does not hold a token',
                 self.write('short', 'abc'): 'does not hold a token'}
        for path, expected in cases.items():
            cfg = self.load(WORKOUT_MCP_URL='http://127.0.0.1:1', WORKOUT_MCP_TOKEN_FILE=path)
            self.assertIsNone(cfg.token)
            self.assertTrue(any(expected in p for p in cfg.problems), (path, cfg.problems))
        cfg = self.load(self.write('cfg.json', {'companion_url': 'http://127.0.0.1:1', 'token_file': good}))
        self.assertEqual(cfg.token, SYNTHETIC_TOKEN)

    def test_precedence(self):
        path = self.write('config.json', {'companion_url': 'http://127.0.0.1:1', 'default_profile': 'alpha',
                                          'read_only': True})
        cfg = self.load(path, WORKOUT_MCP_URL='http://127.0.0.1:2', WORKOUT_MCP_PROFILE='beta',
                        WORKOUT_MCP_READ_ONLY='no')
        self.assertEqual((cfg.companion_url, cfg.default_profile, cfg.read_only), ('http://127.0.0.1:2', 'beta', False))
        token_file = self.write('token', 'file-token-value-123')
        cfg = self.load(path, WORKOUT_MCP_TOKEN=SYNTHETIC_TOKEN, WORKOUT_MCP_TOKEN_FILE=token_file)
        self.assertEqual(cfg.token, SYNTHETIC_TOKEN)

    def test_default_path_is_used_when_present(self):
        folder = os.path.join(self.dir, 'xdg', 'workout-mcp')
        os.makedirs(folder)
        with open(os.path.join(folder, 'config.json'), 'w', encoding='utf-8') as handle:
            json.dump({'companion_url': 'http://127.0.0.1:3', 'timeout_s': 5}, handle)
        cfg = self.load()
        self.assertEqual((cfg.companion_url, cfg.timeout_s, cfg.problems), ('http://127.0.0.1:3', 5.0, []))

    def test_bad_settings(self):
        path = self.write('config.json', {'companion_url': 'http://127.0.0.1:1', 'colour': 'red', 'timeout_s': 0,
                                          'read_only': 'yes', 'max_calls_per_minute': 2.5, 'time_zone': 'Mars/Base',
                                          'default_profile': 'no spaces allowed', 'log_level': 'loud'})
        problems = ' | '.join(self.load(path).problems)
        for expected in ('unknown settings: colour', 'timeout_s must be a number from 1 to 120',
                         'read_only must be true or false', 'max_calls_per_minute must be a whole number',
                         'not a known IANA zone', 'default profile must be', 'log level must be'):
            self.assertIn(expected, problems)
        self.assertNotIn(self.dir, problems)                     # files are named by base name only

    def test_unreadable_files(self):
        self.assertTrue(any('not valid JSON' in p for p in self.load(self.write('a.json', '{oops')).problems))
        self.assertTrue(any('one JSON object' in p for p in self.load(self.write('b.json', '[1, 2]')).problems))
        self.assertTrue(any('does not exist' in p for p in self.load(os.path.join(self.dir, 'none.json')).problems))

    def test_environment_values(self):
        cfg = self.load(WORKOUT_MCP_URL='http://127.0.0.1:1', WORKOUT_MCP_READ_ONLY='maybe',
                        WORKOUT_MCP_TIME_ZONE='Asia/Tokyo', WORKOUT_MCP_LOG='DEBUG')
        self.assertTrue(any('WORKOUT_MCP_READ_ONLY' in p for p in cfg.problems))
        self.assertEqual((cfg.time_zone, cfg.log_level), ('Asia/Tokyo', 'debug'))
        cfg = self.load(WORKOUT_MCP_URL='http://127.0.0.1:1', WORKOUT_MCP_TOKEN='has space')
        self.assertIsNone(cfg.token)
        self.assertTrue(any('does not look like a token' in p for p in cfg.problems))


if __name__ == '__main__':
    unittest.main()
