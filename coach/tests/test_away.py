"""Away (away.py): the per-profile record, the runner making a phone plan while a person is away, and the coach
service's routes, today field and morning notice. Synthetic data only; no network beyond the local fakes."""
import datetime as dt
import os
import tempfile
import unittest

from tests import support  # noqa: F401  (puts the package on sys.path)
from tests.test_service import ServiceBase, NoticeBase
from tests.test_daily import DailyBase
from workout_mcp import away, gym_day


def day(base, offset):
    return (dt.date.fromisoformat(base) + dt.timedelta(days=offset)).isoformat()


class Record(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()
        self.today = '2032-12-11'

    def test_save_view_covers_clear(self):
        self.assertIsNone(away.load(self.tmp, 'alpha'))
        saved = away.save(self.tmp, 'alpha', '2032-12-18', self.today, clock=lambda: 0)
        self.assertEqual(saved, {'from': '2032-12-11', 'back': '2032-12-18', 'away': True, 'days': 7})
        path = away.path_of(self.tmp, 'alpha')
        self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
        self.assertNotIn('alpha', path)
        record = away.load(self.tmp, 'alpha')
        self.assertTrue(away.covers(record, '2032-12-11'))
        self.assertTrue(away.covers(record, '2032-12-17'))
        self.assertFalse(away.covers(record, '2032-12-18'), 'the day back gets a plan')
        self.assertFalse(away.covers(record, '2032-12-10'))
        self.assertIsNone(away.load(self.tmp, 'beta'), 'each person has their own')
        self.assertIsNone(away.view(record, '2032-12-18'), 'over on the day back')
        self.assertTrue(away.clear(self.tmp, 'alpha'))
        self.assertFalse(away.clear(self.tmp, 'alpha'))
        self.assertIsNone(away.load(self.tmp, 'alpha'))

    def test_leaving_later(self):
        saved = away.save(self.tmp, 'alpha', '2032-12-20', self.today, start='2032-12-14')
        self.assertEqual(saved, {'from': '2032-12-14', 'back': '2032-12-20', 'away': False, 'days': 9})
        self.assertFalse(away.covers(away.load(self.tmp, 'alpha'), self.today))

    def test_refused(self):
        for back, start in (('2032-12-11', None), ('2032-12-10', None), ('soon', None), (None, None),
                            ('2032-12-15', '2032-12-10'), ('2033-06-01', None), ('2032-12-13', '2032-12-13')):
            with self.assertRaises(away.AwayError, msg=(back, start)):
                away.save(self.tmp, 'alpha', back, self.today, start=start)
        self.assertIsNone(away.load(self.tmp, 'alpha'))

    def test_a_bad_file_is_not_away(self):
        os.makedirs(os.path.join(self.tmp, 'away'))
        with open(away.path_of(self.tmp, 'alpha'), 'w') as handle:
            handle.write('{"from": "2032-12-11"')
        self.assertIsNone(away.load(self.tmp, 'alpha'))
        self.assertFalse(away.covers(None, self.today))


class RunnerAway(DailyBase):
    def test_no_daily_lift_while_away(self):
        away.save(self.state, 'alpha', day(self.today, 3), self.today)
        run = self.run_daily()
        self.assertEqual(run.code, 0, run.err)
        self.assertIn(': away - away until %s' % day(self.today, 3), run.out)
        self.assertEqual(self.writes(), [])
        self.assertEqual(self.model_requests('/v1/chat/completions'), [])
        self.assertEqual(self.companion_requests(), 0, 'nothing is read either')
        # the day back is planned as usual (a dry run here: it saves nothing)
        run = self.run_daily('--dry-run', '--date', day(self.today, 3))
        self.assertNotIn('away', run.out)

    def test_back_early(self):
        away.save(self.state, 'alpha', day(self.today, 3), self.today)
        away.clear(self.state, 'alpha')
        run = self.run_daily('--dry-run')
        self.assertEqual(run.code, 0, run.err)
        self.assertNotIn('away until', run.out + run.err)


class AwayTests(ServiceBase):
    people = [{'key': 'alpha', 'name': 'Alex'}, {'key': 'beta', 'name': 'Sam'}]

    def test_routes_and_today(self):
        self.assertEqual(self.http('GET', '/v1/profiles/alpha/away')[1], {'away': None})
        self.assertIsNone(self.http('GET', '/v1/profiles/alpha/today')[1]['away'])
        back = day(self.today, 5)
        status, body, _ = self.http('PUT', '/v1/profiles/alpha/away', {'back': back})
        self.assertEqual(status, 200, body)
        self.assertEqual(body, {'away': {'from': self.today, 'back': back, 'away': True, 'days': 5}})
        self.assertEqual(self.http('GET', '/v1/profiles/alpha/away')[1], body)
        self.assertEqual(self.http('GET', '/v1/profiles/alpha/today')[1]['away'], body['away'])
        self.assertEqual(self.http('GET', '/v1/profiles/beta/away')[1], {'away': None})
        status, body, _ = self.http('PUT', '/v1/profiles/alpha/away', {'back': self.today})
        self.assertEqual(status, 400)
        self.assertIn('after the day you leave', body['error'])
        self.assertEqual(self.http('PUT', '/v1/profiles/nobody/away', {'back': back})[0], 404)
        self.assertEqual(self.http('PUT', '/v1/profiles/alpha/away', {'back': back}, login='other@example.org')[0],
                         403)
        self.assertEqual(self.http('DELETE', '/v1/profiles/alpha/away')[0], 204)
        self.assertEqual(self.http('GET', '/v1/profiles/alpha/away')[1], {'away': None})
        self.assertEqual(self.http('DELETE', '/v1/profiles/alpha/away')[0], 204, 'back twice is fine')

    def test_day_edits_do_not_change_other_profiles_or_trainer(self):
        before = self.http('GET', '/v1/profiles/alpha/today')[1]['plan']
        writes = list(self.writes())
        for key in ('alpha', 'beta'):
            self.http('PUT', '/v1/profiles/' + key + '/away', {'back': day(self.today, 3)})
        path = '/v1/profiles/alpha/'
        self.http('POST', path+'chat', {'text': 'Alex wants a dumbbell workout today bc that’s the only thing in the gym.'})
        self.http('POST', path+'chat', {'text': 'Make it 20 minutes'})
        view = self.http('GET', path+'today')[1]
        self.assertIsNone(view['tier'])
        self.assertEqual(view['plan']['minutes'], 20)
        self.assertGreaterEqual(len(view['plan']['blocks']), 2)
        for block in view['plan']['blocks']:
            self.assertIn('dumbbell', block['items'][0]['name'].lower())
        self.assertNotIn('workoutId', view['plan'])
        self.assertEqual(self.http('GET', '/v1/profiles/beta/today')[1]['plan']['equipment'], 'Gym')
        self.http('POST', path+'chat', {'text': 'Sam wants a legs workout'})
        self.assertEqual(view['plan'], self.http('GET', path+'today')[1]['plan'])
        self.assertEqual(self.writes(), writes)
        self.http('DELETE', path+'away')
        self.assertEqual(before, self.http('GET', path+'today')[1]['plan'])

    def test_day_boundary_and_rest(self):
        self.http('PUT', '/v1/profiles/alpha/away', {'back': day(self.today, 3)})
        self.http('POST', '/v1/profiles/alpha/chat', {'text': 'rest day'})
        self.assertEqual(self.http('GET','/v1/profiles/alpha/today')[1]['plan']['status'], 'rest')
        trip = away.load(self.state, 'alpha')
        tomorrow = gym_day.today(self.state, 'alpha', day(self.today,1), trip)
        self.assertEqual(tomorrow['gear'], 'gym')
        self.assertTrue(gym_day.plan(tomorrow)['blocks'])
        self.assertEqual(gym_day.focus_in('Chest & Triceps Circuit Burn'), 'push')

    def test_the_chat_knows(self):
        self.http('PUT', '/v1/profiles/alpha/away', {'back': day(self.today, 5)})
        status, body, _ = self.http('POST', '/v1/profiles/alpha/chat', {'text': 'When is my next workout?'})
        self.assertEqual(status, 200, body)
        self.assertIn('"back":"%s"' % day(self.today, 5), self.model.chats()[-1]['messages'][1]['content'])


class AwayNotice(NoticeBase):
    def test_no_morning_notice_while_away(self):
        away.save(self.service.s.state_dir, 'alpha', day(self.today, 2), self.today)
        self.assertEqual(self.notices(), {'alpha': 'away'})
        self.assertEqual(self.sent(), [])
        away.clear(self.service.s.state_dir, 'alpha')
        self.assertIn(self.notices()['alpha'], ('brief being written', 'morning sent'))


if __name__ == '__main__':
    unittest.main()
