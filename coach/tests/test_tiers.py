"""Oura numbers and the two versions of a Daily Lift (policy.tiers): the Oura client (sign-in, refresh, numbers), the
tier rule, the lighter version cut from a checked plan, switching the trainer between versions, and the runner saving
both. Synthetic data only; no network."""
import datetime as dt
import json
import os
import stat
import tempfile
import unittest
import urllib.parse
from unittest import mock

from tests import support  # noqa: F401  (puts the package on sys.path)
from tests import fake_model as fm
from tests.test_daily import DailyBase
from tests.test_daily_settings_parts import FOUND, TODAY, block
from tests.test_modes import GOOD, mode_rules, moded, plan_with_modes
from workout_mcp import daily_policy as rules
from workout_mcp import oura, tiers
from workout_mcp.daily_config import POLICY_SPEC


def private(folder, name, data):
    path = os.path.join(folder, name)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    os.write(fd, (data if isinstance(data, str) else json.dumps(data)).encode())
    os.close(fd)
    return path


class FakeOura:
    """Stands in for oura.http_call: the token endpoint and the usercollection routes."""

    def __init__(self, day='2030-06-12', readiness=90, sleep=80, hrv=60.4, rhr=59.6, level='solid', missing=(),
                 no_scope=()):
        self.day, self.calls, self.refreshes = day, [], 0
        self.values = {'readiness': readiness, 'sleep': sleep, 'hrv': hrv, 'rhr': rhr, 'level': level}
        self.missing = set(missing)
        self.no_scope = set(no_scope)           # routes Oura refuses with 401 "... not authorized access <x> scope."
        self.expired_once = False
        self.refresh_fails = False

    def __call__(self, method, url, form=None, bearer=None, timeout=None):
        self.calls.append((method, url.split('?')[0], dict(form or {}), bearer))
        if url == oura.TOKEN_URL:
            if form.get('grant_type') == 'refresh_token':
                if self.refresh_fails:
                    return 400, {'error': 'invalid_grant'}
                self.refreshes += 1
                return 200, {'access_token': 'access-%d' % (self.refreshes + 1),
                             'refresh_token': 'refresh-%d' % (self.refreshes + 1), 'expires_in': 86400}
            return 200, {'access_token': 'access-1', 'refresh_token': 'refresh-1', 'expires_in': 86400,
                         'token_type': 'bearer'}
        if self.expired_once:
            self.expired_once = False
            return 401, {'detail': 'expired'}
        route = urllib.parse.urlsplit(url).path.rsplit('/', 1)[-1]
        if self.day is None:                    # the middle of the asked window (day - 1 .. day + 1)
            start = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query))['start_date']
            asked = (dt.date.fromisoformat(start) + dt.timedelta(days=1)).isoformat()
        else:
            asked = self.day
        if route in self.missing:
            return 403, None
        if route in self.no_scope:
            return 401, {'detail': 'Token is not authorized access stress scope.'}
        v = self.values
        docs = {
            'daily_readiness': [{'day': '2030-06-11', 'score': 50},
                                {'day': asked, 'score': v['readiness'], 'temperature_deviation': -0.12,
                                 'contributors': {'hrv_balance': 80, 'resting_heart_rate': 90, 'odd': 'x'}}],
            'daily_sleep': [{'day': asked, 'score': v['sleep']}],
            'sleep': [{'day': asked, 'type': 'rest', 'average_hrv': 99, 'total_sleep_duration': 900},
                      {'day': asked, 'type': 'long_sleep', 'average_hrv': v['hrv'], 'lowest_heart_rate': v['rhr'],
                       'total_sleep_duration': 7 * 3600 + 1800}],
            'daily_resilience': [{'day': asked, 'level': v['level']}],
        }
        if v['readiness'] is None:
            docs['daily_readiness'] = []
        if v['sleep'] is None:
            docs['daily_sleep'] = []
        return 200, {'data': docs.get(route, []), 'next_token': None}


class OuraClient(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='oura-test-')
        self.secret = private(self.tmp, 'secret', 'synthetic-secret\n')
        self.app_file = private(self.tmp, 'oura-app.json', {
            'client_id': 'synthetic-client', 'client_secret_file': self.secret,
            'redirect_uri': 'https://host.example.org/coach/v1/oura/callback',
            'token_dir': os.path.join(self.tmp, 'oura')})
        self.app = oura.OuraApp.load(self.app_file)

    def connect(self, fake, profile='alpha', now=1000.0):
        url, pending = oura.start_sign_in(self.app, profile, now=now)
        return oura.finish_sign_in(self.app, pending, 'code-123', transport=fake, now=now)

    def test_app_file_rules(self):
        self.assertNotIn('synthetic-secret', repr(self.app))
        os.chmod(self.app_file, 0o644)
        with self.assertRaises(oura.OuraError) as caught:
            oura.OuraApp.load(self.app_file)
        self.assertIn('chmod 600', caught.exception.message)
        bad = private(self.tmp, 'bad.json', {'client_id': 'x', 'client_secret': 'y', 'redirect_uri': 'http://x/cb'})
        with self.assertRaises(oura.OuraError) as caught:
            oura.OuraApp.load(bad)
        self.assertIn('redirect_uri (an https:// URL)', caught.exception.message)

    def test_sign_in_uses_pkce_and_saves_owner_only_tokens(self):
        url, pending = oura.start_sign_in(self.app, 'alpha')
        query = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query))
        self.assertTrue(url.startswith(oura.AUTHORIZE_URL + '?'))
        self.assertEqual((query['response_type'], query['client_id'], query['scope'], query['state']),
                         ('code', 'synthetic-client', 'daily', pending['state']))
        self.assertEqual(query['code_challenge_method'], 'S256')
        self.assertNotIn(pending['verifier'], url)
        fake = FakeOura()
        self.assertEqual(oura.finish_sign_in(self.app, pending, 'code-123', transport=fake), 'alpha')
        sent = fake.calls[-1][2]
        self.assertEqual((sent['grant_type'], sent['code'], sent['code_verifier'], sent['client_secret']),
                         ('authorization_code', 'code-123', pending['verifier'], 'synthetic-secret'))
        path = os.path.join(self.tmp, 'oura', 'alpha.json')
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)
        self.assertEqual(json.load(open(path))['refresh_token'], 'refresh-1')
        # an old sign-in is refused
        _, old = oura.start_sign_in(self.app, 'alpha', now=0)
        with self.assertRaises(oura.OuraError):
            oura.finish_sign_in(self.app, old, 'code', transport=fake, now=oura.PENDING_TTL_S + 1)

    def test_numbers_for_the_day(self):
        fake = FakeOura()
        self.connect(fake)
        conn = oura.Connection(self.app, 'alpha', transport=fake, clock=lambda: 1000.0)
        numbers = oura.day_numbers(conn, '2030-06-12')
        self.assertEqual({k: numbers[k] for k in ('day', 'readiness', 'sleep', 'hrv', 'restingHr', 'sleepMinutes',
                                                  'resilience', 'temperature')},
                         {'day': '2030-06-12', 'readiness': 90, 'sleep': 80, 'hrv': 60, 'restingHr': 60,
                          'sleepMinutes': 450, 'resilience': 'solid', 'temperature': -0.12})
        self.assertEqual(numbers['contributors'], {'hrv_balance': 80, 'resting_heart_rate': 90})
        window = [c for c in fake.calls if 'usercollection' in c[1]]
        self.assertTrue(all(c[3] == 'access-1' for c in window))
        # nothing yet for the day (the ring has not synced): day is None
        empty = FakeOura(readiness=None, sleep=None)
        self.connect(empty, profile='beta')
        self.assertIsNone(oura.day_numbers(oura.Connection(self.app, 'beta', transport=empty, clock=lambda: 1000.0),
                                           '2030-06-12')['day'])
        # a route outside the grant reads as missing numbers
        partial = FakeOura(missing=('sleep', 'daily_resilience'))
        self.connect(partial, profile='gamma')
        got = oura.day_numbers(oura.Connection(self.app, 'gamma', transport=partial, clock=lambda: 1000.0),
                               '2030-06-12')
        self.assertEqual((got['readiness'], got['hrv'], got['resilience']), (90, None, None))
        # Oura's real answer for a route outside the granted scopes is a 401 naming the scope: still just missing
        # numbers, with no refresh (refresh tokens are one-use) and no "connect again"
        narrow = FakeOura(no_scope=('daily_resilience',))
        self.connect(narrow, profile='delta')
        got = oura.day_numbers(oura.Connection(self.app, 'delta', transport=narrow, clock=lambda: 1000.0),
                               '2030-06-12')
        self.assertEqual((got['readiness'], got['sleep'], got['hrv'], got['resilience']), (90, 80, 60, None))
        self.assertEqual(narrow.refreshes, 0)

    def test_refresh_when_due_and_after_a_401(self):
        fake = FakeOura()
        self.connect(fake, now=1000.0)
        later = oura.Connection(self.app, 'alpha', transport=fake, clock=lambda: 1000.0 + 86400)
        oura.day_numbers(later, '2030-06-12')
        self.assertEqual(fake.refreshes, 1)
        saved = json.load(open(os.path.join(self.tmp, 'oura', 'alpha.json')))
        self.assertEqual((saved['access_token'], saved['refresh_token']), ('access-2', 'refresh-2'))
        self.assertEqual(saved['connected_at'], 1000)
        fake.expired_once = True
        oura.day_numbers(oura.Connection(self.app, 'alpha', transport=fake, clock=lambda: 1000.0 + 86400),
                         '2030-06-12')
        self.assertEqual(fake.refreshes, 2)
        fake.refresh_fails, fake.expired_once = True, True
        with self.assertRaises(oura.OuraError) as caught:
            oura.day_numbers(oura.Connection(self.app, 'alpha', transport=fake, clock=lambda: 1000.0 + 86400),
                             '2030-06-12')
        self.assertEqual(caught.exception.kind, 'reconnect')

    def test_a_person_with_their_own_application(self):
        # beta keeps an Oura application of their own (an earlier connection), with tokens carried over from it
        own_secret = private(self.tmp, 'beta-secret', 'beta-synthetic-secret\n')
        data = json.load(open(self.app_file))
        data['profiles'] = {'beta': {'client_id': 'beta-client', 'client_secret_file': own_secret}}
        app = oura.OuraApp.load(private(self.tmp, 'oura-app-2.json', data))
        self.assertNotIn('beta-synthetic-secret', repr(app))
        self.assertEqual(app.for_profile('alpha').client_id, 'synthetic-client')
        mine = app.for_profile('beta')
        self.assertEqual((mine.client_id, mine.redirect_uri, mine.token_dir),
                         ('beta-client', app.redirect_uri, app.token_dir))
        oura.TokenStore(app.token_dir).save('beta', {'access_token': 'old-access', 'refresh_token': 'old-refresh',
                                                     'expires_at': 1})
        fake = FakeOura()
        numbers = oura.day_numbers(oura.Connection(app, 'beta', transport=fake, clock=lambda: 1000.0), '2030-06-12')
        self.assertEqual(numbers['readiness'], 90)
        refresh = [c for c in fake.calls if c[1] == oura.TOKEN_URL][0][2]
        self.assertEqual((refresh['client_id'], refresh['client_secret'], refresh['refresh_token']),
                         ('beta-client', 'beta-synthetic-secret', 'old-refresh'))
        saved = json.load(open(os.path.join(self.tmp, 'oura', 'beta.json')))
        self.assertEqual(saved['refresh_token'], 'refresh-2')               # the new single-use token is kept
        # a new sign-in for beta uses beta's application too; alpha's still uses the shared one
        url, pending = oura.start_sign_in(app, 'beta')
        self.assertEqual(dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(url).query))['client_id'], 'beta-client')
        oura.finish_sign_in(app, pending, 'code-9', transport=fake)
        self.assertEqual(fake.calls[-1][2]['client_id'], 'beta-client')
        url, _ = oura.start_sign_in(app, 'alpha')
        self.assertIn('client_id=synthetic-client', url)
        # bad entries are named
        for profiles, expected in (({'beta': {'client_id': 'x'}}, 'profiles.beta.client_secret'),
                                   ({'Bad Key': {'client_id': 'x', 'client_secret': 'y'}}, 'profiles.Bad Key'),
                                   ({'beta': {'client_id': 'x', 'client_secret': 'y', 'redirect_uri': 'http://l/cb'}},
                                    'profiles.beta.redirect_uri'),
                                   (['beta'], 'profiles (an object')):
            bad = dict(data, profiles=profiles)
            with self.assertRaises(oura.OuraError) as caught:
                oura.OuraApp.load(private(self.tmp, 'bad-%d.json' % len(expected), bad))
            self.assertIn(expected, caught.exception.message)

    def test_not_connected_and_other_hosts(self):
        conn = oura.Connection(self.app, 'nobody', transport=FakeOura())
        self.assertFalse(conn.connected())
        with self.assertRaises(oura.OuraError) as caught:
            oura.day_numbers(conn, '2030-06-12')
        self.assertEqual(caught.exception.kind, 'not_connected')
        with self.assertRaises(oura.OuraError):
            oura.http_call('GET', 'https://example.org/v2/usercollection/sleep')
        with self.assertRaises(oura.OuraError):
            oura.Connection(self.app, '../escape')

    def test_tier_rule(self):
        self.assertEqual(oura.choose_tier({'day': 'd', 'readiness': 90, 'sleep': 80}),
                         ('higher', 'Readiness 90 and sleep 80, so the full plan'))
        self.assertEqual(oura.choose_tier({'day': 'd', 'readiness': 62, 'sleep': 80}),
                         ('lower', 'Readiness 62 is under 70, so the lighter version'))
        tier, why = oura.choose_tier({'day': 'd', 'readiness': 75, 'sleep': 55, 'resilience': 'limited'})
        self.assertEqual(tier, 'lower')
        self.assertIn('Sleep 55 is under 60 and resilience is limited', why)
        self.assertEqual(oura.choose_tier({'day': 'd', 'readiness': 72}, {'readiness_min': 75})[0], 'lower')
        self.assertEqual(oura.choose_tier({'day': None}), (None, 'No Oura numbers for today yet'))


class LighterVersion(unittest.TestCase):
    def setUp(self):
        self.paced = mode_rules(set_seconds=150, rep_seconds=2, minutes=(60, 70))
        self.chosen, _ = rules.select_candidates(FOUND, self.paced, TODAY)
        self.lower = rules.tier_rules(self.paced, 0.7)

    def full(self):
        p = moded(block(['press', 'fly', 'raise'], rounds=4, rest=45), block(['pushdown', 'overhead'], rounds=3,
                                                                       rest=45), block(['bench', 'odd'], rounds=3, rest=45))
        p['blocks'][0]['items'][0].update(warmUpSet=True, spotter=True)
        p['blocks'][0]['items'][1].update(eccentric=True)
        p['blocks'][0]['items'][2].update(lastSet='burnout')
        p['blocks'][1]['items'][1].update(lastSet='dropSet', chains=True)
        p['blocks'][2]['items'][1].update(lastSet='burnout')
        return p

    def test_policy_and_ranges(self):
        self.assertEqual(POLICY_SPEC['tiers'], ('bool', False, None, None))
        self.assertEqual(POLICY_SPEC['default_tier'], ('choice', 'higher', None, ('higher', 'lower')))
        self.assertEqual(self.lower.duration_min, [39, 49])                     # no full plan: share of the range
        self.assertTrue(self.lower.derived)
        self.assertFalse(getattr(self.paced, 'derived', False))
        self.assertEqual(rules.tier_rules(mode_rules(minutes=(20, 30)), 0.7).duration_min, [15, 21])
        # around share x the full plan, and always shorter than it
        self.assertEqual(rules.tier_rules(self.paced, 0.7, 65).duration_min, [42, 50])
        self.assertEqual(rules.tier_rules(mode_rules(minutes=(30, 45)), 0.7, 31).duration_min, [18, 26])
        self.assertEqual(rules.tier_rules(mode_rules(minutes=(15, 30)), 0.7, 20).duration_min, [15, 17])
        too_short = rules.tier_rules(mode_rules(minutes=(10, 20)), 0.7, 16)
        self.assertGreater(too_short.duration_min[0], too_short.duration_min[1])
        self.assertIsNone(rules.lower_tier(self.full(), self.chosen, self.paced, too_short))

    def test_modes_get_lighter(self):
        light = rules.lighten_modes(self.full())
        items = [i for b in light['blocks'] for i in b['items']]
        self.assertFalse(any(i['eccentric'] or i['chains'] for i in items))
        self.assertEqual([i['lastSet'] for i in items], ['none', 'none', 'none', 'none', 'none', 'none', 'burnout'])
        self.assertTrue(items[0]['warmUpSet'] and items[0]['spotter'])

    def test_lower_tier_is_the_same_plan_shorter(self):
        full = self.full()
        self.assertGreater(rules.estimate_minutes(full, self.paced), 60)

        def passes(trial):
            return not rules.policy_problems(trial, self.chosen, self.lower, rules.plan_schema(self.chosen, self.lower))
        light = rules.lower_tier(full, self.chosen, self.paced, self.lower, check=passes)
        self.assertIsNotNone(light)
        self.assertTrue(39 <= rules.estimate_minutes(light, self.paced) <= 49, rules.estimate_minutes(light, self.paced))
        ids = [[i['movementId'] for i in b['items']] for b in light['blocks']]
        self.assertEqual(ids[0], ['press', 'fly', 'raise'])                         # the lead block stays whole
        self.assertGreaterEqual(light['blocks'][0]['rounds'], 4)                   # its warm-up + 3 working sets
        flat = [m for b in ids for m in b]
        self.assertEqual(flat, [m for b in self.full()['blocks'] for i in b['items'] for m in [i['movementId']]
                                if m in flat])                                     # same order, nothing new
        self.assertEqual(rules.policy_problems(light, self.chosen, self.lower,
                                               rules.plan_schema(self.chosen, self.lower)), [])
        self.assertEqual(len(full['blocks']), 3)                                    # the original is unchanged

    def test_titles(self):
        self.assertEqual(rules.title_lower({'title': 'Daily Lift: Push'})['title'], 'Daily Lift: Push (lighter)')
        long = {'title': 'x' * 55}
        self.assertEqual(rules.title_lower(long)['title'], 'x' * 55)
        self.assertEqual(rules.title_lower(rules.title_lower({'title': 'A'}))['title'], 'A (lighter)')


class Switching(unittest.TestCase):
    def record(self):
        return tiers.new_record('alpha', '2030-06-12', 'higher', None, 'No Oura numbers for today yet, so the full plan',
                                None, {'higher': {'sent': {'title': 'Full'}, 'minutes': 66, 'sets': 23},
                                       'lower': {'sent': {'title': 'Light'}, 'minutes': 44, 'sets': 15}}, 'w-full')

    def replacer(self, fail=None):
        calls = []

        def replace(expected, plan, workout_id):
            calls.append((expected, plan, workout_id))
            if fail:
                raise tiers.SwitchError(*fail)
            return workout_id or 'w-' + plan['title'].lower()
        return replace, calls

    def test_switch_and_back_reuses_each_workout(self):
        replace, calls = self.replacer()
        record = self.record()
        self.assertEqual(record['plans']['higher']['workoutId'], 'w-full')
        down = tiers.switch(record, 'lower', replace)
        self.assertEqual(calls[-1], ('w-full', {'title': 'Light'}, None))           # a new workout (POST)
        self.assertEqual((down['current'], down['workoutId'], down['plans']['lower']['workoutId']),
                         ('lower', 'w-light', 'w-light'))
        self.assertEqual(tiers.alternate(down), {'tier': 'higher', 'minutes': 66, 'sets': 23})
        up = tiers.switch(down, 'higher', replace)
        self.assertEqual(calls[-1], ('w-light', {'title': 'Full'}, 'w-full'))       # assigned again (PUT)
        self.assertEqual((up['current'], up['workoutId']), ('higher', 'w-full'))
        self.assertEqual([h['tier'] for h in up['history']], ['higher', 'lower', 'higher'])
        self.assertEqual(record['current'], 'higher')                               # the input is not changed

    def test_switch_refuses(self):
        with self.assertRaises(tiers.SwitchError) as caught:
            tiers.switch(self.record(), 'higher', self.replacer()[0])
        self.assertEqual(caught.exception.kind, 'same')
        empty = self.record()
        empty['plans']['lower'] = None
        with self.assertRaises(tiers.SwitchError) as caught:
            tiers.switch(empty, 'lower', self.replacer()[0])
        self.assertEqual(caught.exception.kind, 'missing')
        replace, calls = self.replacer(fail=('conflict', 'the day changed'))
        with self.assertRaises(tiers.SwitchError) as caught:
            tiers.switch(self.record(), 'lower', replace)
        self.assertEqual(caught.exception.kind, 'conflict')

    def test_files(self):
        tmp = tempfile.mkdtemp(prefix='tiers-test-')
        tiers.save(tmp, 'alpha', '2030-06-12', self.record())
        path = tiers.path_of(tmp, 'alpha', '2030-06-12')
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)
        self.assertNotIn('alpha', path)                                            # file names use the profile ref
        self.assertEqual(tiers.load(tmp, 'alpha', '2030-06-12')['current'], 'higher')
        self.assertIsNone(tiers.load(tmp, 'alpha', '2030-06-13'))


class RunnerTiers(DailyBase):
    """The runner with policy.tiers: both versions checked, the right one saved, the tier file written."""

    def setUp(self):
        super().setUp()
        self.companion.features = ['modes', 'durationSec']
        self.companion.use_settings('same', goal='muscle', minutes=(15, 30))

    def script(self):
        # 2 blocks x 4 rounds: a warm-up + 3 working sets each, 12 sets, about 23 minutes at the default pace
        warm = [(ids, 4, reps, rest) for ids, _, reps, rest in GOOD]
        self.model.script = [fm.text('A short note.'),
                             plan_with_modes(warm, {(0, 0): {'warmUpSet': True}, (0, 1): {'lastSet': 'dropSet'},
                                                    (1, 0): {'warmUpSet': True, 'eccentric': True}})]

    def oura_files(self, fake):
        app = os.path.join(self.tmp, 'oura-app.json')
        private(self.tmp, 'oura-secret', 'synthetic-secret')
        private(self.tmp, 'oura-app.json', {'client_id': 'c', 'client_secret_file': os.path.join(self.tmp, 'oura-secret'),
                                            'redirect_uri': 'https://host.example.org/cb',
                                            'token_dir': os.path.join(self.tmp, 'oura')})
        url, pending = oura.start_sign_in(oura.OuraApp.load(app), 'alpha')
        oura.finish_sign_in(oura.OuraApp.load(app), pending, 'code', transport=fake)
        return app

    def tier_record(self):
        folder = os.path.join(self.state, 'tiers')
        files = [os.path.join(d, f) for d, _, fs in os.walk(folder) for f in fs if f.endswith('.json')]
        self.assertEqual(len(files), 1, files)
        return json.load(open(files[0]))

    def test_without_oura_the_full_version_is_saved_with_a_lighter_one_kept(self):
        self.script()
        run = self.run_daily(data=self.settings_data(policy={'modes': True, 'send_duration': True, 'tiers': True}))
        self.assertEqual(run.code, 0, run.err)
        log = self.runs()[-1]
        self.assertEqual(log['outcome'], 'created')
        self.assertEqual(log['tiers'], {'chosen': 'higher', 'recommended': None, 'lower': True, 'oura': 'not_set_up'})
        saved = [r['body'] for r in self.writes()]
        self.assertEqual(len(saved), 1)
        record = self.tier_record()
        self.assertEqual((record['current'], record['reason']), ('higher', 'Oura is not set up, so the full plan'))
        # the MCP tool adds its provenance to what reaches the companion
        self.assertEqual(record['plans']['higher']['sent'], {k: v for k, v in saved[0].items() if k != 'provenance'})
        light = record['plans']['lower']
        self.assertTrue(light['sent']['title'].endswith('(lighter)'))
        self.assertLess(light['sets'], record['plans']['higher']['sets'])
        items = [i for b in light['sent']['blocks'] for i in b['items']]
        self.assertFalse(any(i.get('lastSet') == 'dropSet' or i.get('eccentric') for i in items))

    def test_low_readiness_saves_the_lighter_version(self):
        fake = FakeOura(day=None, readiness=58)
        app = self.oura_files(fake)
        self.script()
        with mock.patch('workout_mcp.oura.http_call', fake):
            run = self.run_daily(data=self.settings_data(
                oura_app=app, policy={'modes': True, 'send_duration': True, 'tiers': True}))
        self.assertEqual(run.code, 0, run.err)
        log = self.runs()[-1]
        self.assertEqual(log['tiers'], {'chosen': 'lower', 'recommended': 'lower', 'lower': True, 'oura': 'scores'})
        saved = [r['body'] for r in self.writes()][0]
        self.assertTrue(saved['title'].endswith('(lighter)'))
        record = self.tier_record()
        self.assertEqual(record['current'], 'lower')
        self.assertEqual(record['oura']['readiness'], 58)
        self.assertIn('Readiness 58 is under 70', record['reason'])

    def test_dry_run_prints_both_versions(self):
        self.script()
        run = self.run_daily('--dry-run', data=self.settings_data(policy={'modes': True, 'send_duration': True,
                                                                          'tiers': True}))
        self.assertEqual(run.code, 0, run.err)
        document = json.loads(run.out[run.out.index('{'):])
        self.assertEqual(document['tiers']['chosen'], 'higher')
        self.assertEqual(set(document['tiers']['versions']), {'higher', 'lower'})
        self.assertEqual(self.writes(), [])


if __name__ == '__main__':
    unittest.main()


class ReplaceOnTheTrainer(unittest.TestCase):
    """tools.replace_daily_lift against the synthetic companion: one write, every guard of the write tools."""

    def setUp(self):
        from tests.fakes import SYNTHETIC_TOKEN as TOKEN, FakeCompanion, M as MOVES
        from tests.support import Harness
        self.fake = FakeCompanion('v2', token=TOKEN).start()
        self.fake.open_workout['alpha'] = False
        self.h = Harness(self.fake, token=True, default_profile='alpha')
        self.full = {'title': 'Full', 'blocks': [{'rounds': 3, 'items': [{'movementId': MOVES['A'], 'reps': 10},
                                                                          {'movementId': MOVES['G'], 'reps': 8}]}]}
        self.light = {'title': 'Light', 'blocks': [{'rounds': 2, 'items': [{'movementId': MOVES['A'], 'reps': 10}]}]}

    def tearDown(self):
        self.fake.close()

    def replace(self, expected, plan=None, workout_id=None):
        from workout_mcp import tools
        core = self.h.core
        ctx = tools.Context(core.config, core.client, core.log, core.budget, core.write_lock)
        return tools.replace_daily_lift(ctx, 'alpha', self.day, expected, plan=plan, workout_id=workout_id)

    def writes(self):
        return [(r['method'], r.get('if_none_match')) for r in self.fake.requests
                if r['method'] in ('POST', 'PUT', 'DELETE') and '/daily-lift/' in r['path']
                and not r['path'].endswith('/validate')]

    def test_down_and_back_up(self):
        made = self.h.call('create_daily_lift', {'plan': self.full})
        self.day = self.h.call('get_daily_lift')['date']
        first = made['workoutId']
        down = self.replace(first, plan=self.light)
        self.assertNotEqual(down['workoutId'], first)
        self.assertEqual(self.h.call('get_daily_lift')['workout']['workoutId'], down['workoutId'])
        up = self.replace(down['workoutId'], workout_id=first)
        self.assertEqual(up['workoutId'], first)
        self.assertEqual(self.h.call('get_daily_lift')['workout']['workoutId'], first)
        self.assertEqual(self.writes(), [('POST', '*'), ('POST', None), ('PUT', None)])

    def test_guards(self):
        from workout_mcp.tools import ToolError
        made = self.h.call('create_daily_lift', {'plan': self.full})
        self.day = self.h.call('get_daily_lift')['date']
        with self.assertRaises(ToolError) as caught:
            self.replace('00000000-0000-4000-8000-000000000000', plan=self.light)
        self.assertIn('changed somewhere else', caught.exception.message)
        self.fake.open_workout['alpha'] = True
        with self.assertRaises(ToolError) as caught:
            self.replace(made['workoutId'], plan=self.light)
        self.assertIn('workout is in progress', caught.exception.message)
        self.fake.open_workout['alpha'] = False
        self.fake.assigned[('alpha', self.day)]['status'] = 'completed'
        with self.assertRaises(ToolError) as caught:
            self.replace(made['workoutId'], plan=self.light)
        self.assertIn('already started or done', caught.exception.message)
        self.assertEqual(self.writes(), [('POST', '*')])


class ProfilePolicy(DailyBase):
    """profile_policy: one person's pace (or other policy settings) on top of the shared policy."""

    def load(self, **changes):
        from workout_mcp.daily_config import load_settings as load
        return load(self.write_settings(self.settings_data(**changes)))

    def test_merge_and_rules(self):
        settings = self.load(profiles=['alpha', 'beta'], policy={'set_seconds': 150, 'rep_seconds': 2},
                             profile_policy={'beta': {'set_seconds': 70}})
        self.assertEqual(settings.problems, [])
        self.assertEqual((settings.policy_for('alpha').set_seconds, settings.policy_for('alpha').rep_seconds), (150, 2))
        self.assertEqual((settings.policy_for('beta').set_seconds, settings.policy_for('beta').rep_seconds), (70, 2))
        self.assertIs(settings.policy_for('alpha'), settings.policy)
        bad = self.load(profiles=['alpha'], profile_policy={'zeta': {'set_seconds': 70},
                                                            'alpha': {'require_known_idle': False}})
        joined = ' | '.join(bad.problems)
        self.assertIn('profile_policy.zeta: that profile is not in profiles', joined)
        self.assertIn('profile_policy.alpha may not set require_known_idle', joined)
        worse = self.load(profile_policy={'alpha': {'set_seconds': 'fast', 'surprise': 1}})
        self.assertTrue(any('profile_policy.alpha.set_seconds' in p for p in worse.problems), worse.problems)
        self.assertTrue(any('surprise' in p for p in worse.problems), worse.problems)

    def test_the_run_uses_the_profile_pace(self):
        self.companion.use_settings('same', goal='muscle', minutes=(10, 20))
        self.model.script = [fm.text('A short note.'), fm.plan_from(GOOD)]
        run = self.run_daily('--dry-run', data=self.settings_data(
            policy={'set_seconds': 150, 'rep_seconds': 2}, profile_policy={'alpha': {'set_seconds': 40}}))
        self.assertEqual(run.code, 0, run.err)
        document = json.loads(run.out[run.out.index('{'):][:run.out.rindex('}') + 1 - run.out.index('{')])
        # 9 sets of 10 reps at 40 s + 2 s per rep, plus the rests: well under the shared pace's 26 minutes
        self.assertLessEqual(document['estimatedMin'], 20)
