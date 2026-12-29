"""Every tool against a fake companion (v2 and v1), with output-schema checks on every success."""
import datetime as dt
import json
import unittest

from tests import support  # noqa: F401  (puts the package on sys.path)
from tests.fakes import CATALOG, M, PLACEHOLDER, PROFILE_LABELS, SYNTHETIC_TOKEN, USER_NAME, FakeCompanion, sid
from tests.support import Harness, request


def plan(*items, rounds=3, title='Plan One'):
    return {'title': title, 'blocks': [{'rounds': rounds, 'items': [dict(i) for i in items]}]}


GOOD = plan({'movementId': M['A'], 'reps': 10}, {'movementId': M['G'], 'reps': 8})
OTHER = plan({'movementId': M['B'], 'reps': 12}, title='Plan Two')


def today():
    return dt.datetime.now(dt.timezone.utc).date()


class ToolsV2(unittest.TestCase):
    def setUp(self):
        self.fake = FakeCompanion('v2', token=SYNTHETIC_TOKEN).start()
        self.fake.open_workout['alpha'] = False          # the companion says: no workout in progress
        self.h = Harness(self.fake, token=True, default_profile='alpha')

    def tearDown(self):
        self.fake.close()

    def posts(self, suffix=''):
        return [r for r in self.fake.requests if r['method'] == 'POST' and '/daily-lift/' in r['path']
                and r['path'].endswith(suffix) and not r['path'].endswith('/validate')]

    def test_list_profiles_whitelisted(self):
        out = self.h.call('list_profiles')
        self.assertEqual([p['key'] for p in out['profiles']], ['alpha', 'beta'])
        self.assertEqual([p['canWrite'] for p in out['profiles']], [True, False])
        self.assertEqual(out['defaultProfile'], 'alpha')
        self.assertEqual(out['companionApiVersion'], 2)
        text = json.dumps(out)
        for private in (USER_NAME, PROFILE_LABELS['alpha'], sid('native-alpha'), '#123456'):
            self.assertNotIn(private, text)

    def test_profile_labels_only_when_allowed(self):
        h = Harness(self.fake, token=True, expose_profile_labels=True)
        out = h.call('list_profiles')
        self.assertEqual(out['profiles'][0]['label'], PROFILE_LABELS['alpha'])
        self.assertIsNone(out['defaultProfile'])

    def test_profile_must_be_named_when_several(self):
        h = Harness(self.fake, token=True)
        message = h.call('get_training_overview', {}, expect_error=True)
        self.assertIn('Several profiles are readable', message)
        message = h.call('get_training_overview', {'profile': 'gamma'}, expect_error=True)
        self.assertIn('Unknown profile "gamma"', message)

    def test_training_overview(self):
        out = self.h.call('get_training_overview', {'days': 28})
        self.assertEqual(out['profile'], 'alpha')
        self.assertEqual(out['today'], today().isoformat())
        self.assertEqual(out['totals']['workouts'], 12)
        self.assertEqual(out['totals']['volumeLb'], sum(5000 + 100 * i for i in range(12)))
        self.assertEqual(out['totals']['minutes'], round(sum(1800 + 60 * i for i in range(12)) / 60.0))
        self.assertEqual(out['daysSinceLastWorkout'], 1)
        self.assertEqual(len(out['recentWorkouts']), 5)
        self.assertEqual(sum(w['workouts'] for w in out['weeks']), 12)
        self.assertEqual(out['streak']['currentWeeks'], 3)
        self.assertEqual(out['streak']['provenance']['dataSource'], 'local-streak')
        self.assertEqual(out['allTime']['hours'], 100.0)
        self.assertEqual(out['readiness']['lowest'][0], {'muscle': 'Group D', 'readiness': 45})
        self.assertTrue(out['readiness']['provenance']['estimated'])
        self.assertEqual(out['preferences']['goals'], ['Goal A', 'Goal B'])
        self.assertEqual((out['preferences']['shortestMinutes'], out['preferences']['longestMinutes']), (30, 60))
        self.assertIs(out['openWorkout'], False)
        self.assertEqual(out['writesLeftToday'], 5)
        recent = [m['movementId'] for m in out['recentMovements']]
        self.assertIn(M['A'], recent)
        self.assertNotIn(M['F'], recent)          # last done 40 days ago

    def test_overview_window(self):
        out = self.h.call('get_training_overview', {'days': 7})
        self.assertEqual(out['totals']['workouts'], 3)

    def test_list_workouts(self):
        out = self.h.call('list_workouts', {'days': 14})
        self.assertEqual(out['count'], 7)
        self.assertFalse(out['truncated'])
        dates = [w['date'] for w in out['workouts']]
        self.assertEqual(dates, sorted(dates, reverse=True))
        first = out['workouts'][0]
        self.assertEqual((first['time'], first['durationMin'], first['source']), ('12:00', 30, 'home'))
        out = self.h.call('list_workouts', {'days': 14, 'limit': 2})
        self.assertEqual((out['count'], out['truncated']), (2, True))

    def test_local_time_zone(self):
        h = Harness(self.fake, token=True, default_profile='alpha', time_zone='Pacific/Honolulu')
        out = h.call('list_workouts', {'days': 30, 'limit': 1})
        self.assertEqual(out['workouts'][0]['time'], '02:00')

    def test_get_workout(self):
        activity = self.fake.activities['alpha'][0]['id']
        out = self.h.call('get_workout', {'activityId': activity})
        self.assertEqual(out['weightBasis'], 'displayed')
        self.assertEqual((out['calories'], out['source']), (321, 'home'))
        moves = {m['movementId']: m for m in out['movements']}
        first = moves[M['A']]
        self.assertTrue(first['sets'][0]['warmUp'])
        self.assertEqual((first['topWeightLb'], first['workingSets'], first['totalReps']), (55, 2, 28))
        self.assertEqual(moves[M['G']]['topWeightLb'], 120)          # a bar shows both motors
        one_sided = moves[M['B']]
        self.assertTrue(one_sided['twoSided'])
        self.assertEqual(one_sided['sets'][0]['repsPerSide'], [6, 6])
        self.assertEqual(one_sided['sets'][1]['modes'], ['dropSet'])
        timed = moves[M['C']]['sets'][0]
        self.assertEqual((timed['reps'], timed['seconds']), (None, 45))

    def test_get_workout_unknown(self):
        message = self.h.call('get_workout', {'activityId': sid('missing')}, expect_error=True)
        self.assertIn('No workout with activityId', message)

    def test_movement_history(self):
        out = self.h.call('get_movement_history', {'movementId': M['A'], 'limit': 2})
        self.assertEqual(len(out['sessions']), 2)
        self.assertEqual((out['sessions'][0]['topWeightLb'], out['sessions'][0]['sets']), (45, 2))
        self.assertEqual((out['stats']['totalSets'], out['stats']['latest1RMLb'], out['stats']['best1RMLb']),
                         (30, 100, 110))
        self.assertEqual((out['name'], out['countReps'], out['weightBasis']), ('Movement A', True, 'displayed'))
        message = self.h.call('get_movement_history', {'movementId': M['E']}, expect_error=True)
        self.assertIn('No history for movementId', message)

    def test_find_movements(self):
        out = self.h.call('find_movements', {'query': 'movement', 'limit': 50})
        ids = [m['movementId'] for m in out['movements']]
        self.assertEqual(len(ids), 7)
        self.assertNotIn(PLACEHOLDER, ids)
        self.assertNotIn('canPlan', out['movements'][0])
        out = self.h.call('find_movements', {'muscleGroup': 'group d'})
        self.assertEqual(sorted(m['name'] for m in out['movements']), ['Movement C', 'Movement G'])
        out = self.h.call('find_movements', {'doneByProfile': True})
        found = {m['movementId']: m['canPlan'] for m in out['movements']}
        self.assertEqual(found, {M['A']: True, M['B']: True, M['G']: True, M['C']: False, M['D']: False,
                                 M['F']: False})
        self.assertEqual(out['movements'][0]['movementId'], M['A'])     # most recent first

    def test_get_readiness(self):
        out = self.h.call('get_readiness')
        self.assertEqual([m['readiness'] for m in out['muscles']], [45, 62, 88, 100])
        self.assertEqual(len(out['lowest']), 3)
        self.assertEqual((out['provenance']['basis'], out['provenance']['windowHours']), ('estimated', 96.0))

    def test_validate_plan(self):
        out = self.h.call('validate_daily_lift_plan', {'plan': GOOD})
        self.assertTrue(out['ok'], out['errors'])
        self.assertTrue(out['serverChecked'])
        self.assertEqual((out['estimatedMin'], out['workingSets'], out['blockCount']), (10, 6, 1))
        self.assertEqual(out['plan']['blocks'][0]['items'][0], {'movementId': M['A'], 'reps': 10, 'restSec': 30})
        self.assertTrue(all(m['familiar'] for m in out['movements']))
        self.assertEqual(self.posts(), [])

    def test_validate_reports_plan_problems(self):
        bad = plan({'movementId': M['A'], 'reps': 10, 'weightLb': 50}, {'movementId': M['E'], 'reps': 50})
        out = self.h.call('validate_daily_lift_plan', {'plan': bad})
        self.assertFalse(out['ok'])
        joined = ' | '.join(out['errors'])
        self.assertIn('never set weights', joined)
        self.assertIn('no recorded weight', joined)
        self.assertIn('reps must be a whole number from 1 to 30', joined)
        self.assertNotIn('plan', out)
        self.assertEqual(self.fake.count('/v1/profiles/alpha/daily-lift/', 'POST'), 0)

    def test_validate_merges_companion_problems(self):
        self.fake.server_errors = ['blocks[0]: synthetic refusal']
        out = self.h.call('validate_daily_lift_plan', {'plan': GOOD})
        self.assertFalse(out['ok'])
        self.assertIn('companion: blocks[0]: synthetic refusal', out['errors'])

    def test_validate_date_window(self):
        later = (today() + dt.timedelta(days=20)).isoformat()
        out = self.h.call('validate_daily_lift_plan', {'plan': GOOD, 'date': later})
        self.assertFalse(out['ok'])
        self.assertIn('date must be from', out['errors'][0])

    def test_daily_lift_round_trip(self):
        self.assertEqual(self.h.call('get_daily_lift')['status'], 'none')
        out = self.h.call('create_daily_lift', {'plan': GOOD})
        # 3 rounds x (20 + 10 x 4 s, then 20 + 8 x 4 s) plus five 30 s rests = 486 s, about 8 minutes
        self.assertEqual((out['result'], out['estimatedMin'], out['workingSets']), ('created', 8, 6))
        posted = self.posts()
        self.assertEqual(len(posted), 1)
        body = posted[0]['body']
        self.assertEqual(body['provenance'], {'source': 'workout-mcp'})
        self.assertNotIn('weight', json.dumps(body).lower())
        got = self.h.call('get_daily_lift')
        self.assertEqual((got['status'], got['workout']['workoutId']), ('planned', out['workoutId']))
        self.assertEqual(got['workout']['blocks'][0]['items'][0]['name'], 'Movement A')
        again = self.h.call('create_daily_lift', {'plan': GOOD})
        self.assertEqual(again['result'], 'unchanged')
        self.assertEqual(len(self.posts()), 1)                  # no second write
        message = self.h.call('create_daily_lift', {'plan': OTHER}, expect_error=True)
        self.assertIn('already has a Daily Lift', message)
        self.assertIn('clear_daily_lift', message)
        self.assertEqual(len(self.posts()), 1)
        cleared = self.h.call('clear_daily_lift')
        self.assertEqual(cleared['result'], 'cleared')
        self.assertEqual(self.fake.count('/v1/profiles/alpha/daily-lift/', 'DELETE'), 1)
        self.assertEqual(self.h.call('clear_daily_lift')['result'], 'nothing_to_clear')
        self.assertEqual(self.fake.count('/v1/profiles/alpha/daily-lift/', 'DELETE'), 1)
        self.assertEqual(self.h.call('get_daily_lift')['status'], 'none')

    def test_write_needs_grant(self):
        message = self.h.call('create_daily_lift', {'profile': 'beta', 'plan': GOOD}, expect_error=True)
        self.assertIn('may not change profile "beta"', message)
        self.assertEqual(self.posts(), [])

    def test_create_refuses_bad_plan(self):
        message = self.h.call('create_daily_lift', {'plan': plan({'movementId': M['D'], 'reps': 5})},
                              expect_error=True)
        self.assertIn('The plan was not saved', message)
        self.assertIn('on-machine movements with rep counting', message)
        self.assertEqual(self.posts(), [])

    def test_create_refuses_while_workout_open(self):
        self.fake.open_workout['alpha'] = True
        message = self.h.call('create_daily_lift', {'plan': GOOD}, expect_error=True)
        self.assertIn('in progress', message)
        self.assertEqual(self.posts(), [])

    def test_unknown_workout_state_blocks_today_only(self):
        del self.fake.open_workout['alpha']                  # the companion reports openWorkout null
        out = self.h.call('get_training_overview')
        self.assertIsNone(out['openWorkout'])
        self.assertTrue(any('unknown' in n for n in out['notes']))
        message = self.h.call('create_daily_lift', {'plan': GOOD}, expect_error=True)
        self.assertIn('cannot tell whether a workout is in progress', message)
        self.assertIn('require_known_idle', message)
        self.assertEqual(self.posts(), [])
        tomorrow = (today() + dt.timedelta(days=1)).isoformat()
        self.assertEqual(self.h.call('create_daily_lift', {'plan': GOOD, 'date': tomorrow})['result'], 'created')
        self.assertEqual(self.h.call('clear_daily_lift', {'date': tomorrow})['result'], 'cleared')
        self.fake.assigned[('alpha', today().isoformat())] = {'date': today().isoformat(), 'workoutId': sid('w'),
                                                             'status': 'planned'}
        message = self.h.call('clear_daily_lift', {}, expect_error=True)
        self.assertIn('cannot tell whether a workout is in progress', message)
        self.assertEqual(self.fake.count('/v1/profiles/alpha/daily-lift/' + today().isoformat(), 'DELETE'), 0)

    def test_unknown_state_allowed_when_switched_off(self):
        del self.fake.open_workout['alpha']
        h = Harness(self.fake, token=True, default_profile='alpha', require_known_idle=False)
        self.assertEqual(h.call('create_daily_lift', {'plan': GOOD})['result'], 'created')

    def test_unreachable_status_counts_as_unknown(self):
        self.fake.fail['/v1/status'] = (502, {'error': 'The trainer backend is not answering'})
        message = self.h.call('create_daily_lift', {'plan': GOOD}, expect_error=True)
        self.assertIn('cannot tell whether a workout is in progress', message)
        self.assertEqual(self.posts(), [])

    def test_in_progress_check_reads_status_fresh(self):
        self.h.call('get_training_overview')                 # caches /v1/status (20 s) while idle
        self.fake.open_workout['alpha'] = True               # a workout starts
        before = self.fake.count('/v1/status')
        message = self.h.call('create_daily_lift', {'plan': GOOD}, expect_error=True)
        self.assertIn('in progress', message)
        self.assertEqual(self.posts(), [])
        self.assertGreater(self.fake.count('/v1/status'), before)

    def test_create_sends_if_none_match_and_maps_412(self):
        self.h.call('create_daily_lift', {'plan': GOOD})
        self.assertEqual(self.posts()[0]['if_none_match'], '*')
        day = (today() + dt.timedelta(days=2)).isoformat()
        self.fake.fail['/v1/profiles/alpha/daily-lift/' + day] = (412, {'error': 'That date already has a Daily '
                                                                         'Lift; nothing was changed'})
        before = self.h.call('get_training_overview')['writesLeftToday']
        message = self.h.call('create_daily_lift', {'plan': GOOD, 'date': day}, expect_error=True)
        self.assertIn('already has a Daily Lift', message)
        self.assertEqual(self.h.call('get_training_overview')['writesLeftToday'], before)   # nothing was spent

    def test_definite_refusals_give_the_unit_back(self):
        h = Harness(self.fake, token=True, default_profile='alpha', max_writes_per_profile_per_day=1)
        self.fake.server_errors = ['blocks[0].items[0]: synthetic rule']
        self.assertIn('synthetic rule', h.call('create_daily_lift', {'plan': GOOD}, expect_error=True))
        self.fake.server_errors = []
        self.assertEqual(h.call('create_daily_lift', {'plan': GOOD})['result'], 'created')
        self.assertEqual(h.call('get_training_overview')['writesLeftToday'], 0)

    def test_writes_left_follow_the_companion(self):
        self.fake.budget_limit = 2
        self.assertEqual(self.h.call('get_training_overview')['writesLeftToday'], 2)
        self.h.call('create_daily_lift', {'plan': GOOD})
        self.assertEqual(self.h.call('get_training_overview')['writesLeftToday'], 1)   # status re-read after a write

    def test_backend_outage_is_named(self):
        self.fake.fail['/v1/profiles/alpha/activities'] = (502, {'error': 'Trainer backend: HTTP 503'})
        message = self.h.call('get_training_overview', expect_error=True)
        self.assertIn('trainer backend behind the companion API is not available', message)

    def test_create_date_window(self):
        later = (today() + dt.timedelta(days=15)).isoformat()
        message = self.h.call('create_daily_lift', {'plan': GOOD, 'date': later}, expect_error=True)
        self.assertIn('Date must be from', message)
        self.assertEqual(self.posts(), [])

    def test_create_conflict(self):
        self.fake.fail['/v1/profiles/alpha/daily-lift/' + today().isoformat()] = (409, {'error': 'Backend: busy'})
        message = self.h.call('create_daily_lift', {'plan': GOOD}, expect_error=True)
        self.assertIn('cannot be changed now', message)

    def test_companion_refuses_plan(self):
        self.fake.server_errors = ['blocks[0].items[0]: synthetic rule']
        message = self.h.call('create_daily_lift', {'plan': GOOD}, expect_error=True)
        self.assertIn('blocks[0].items[0]: synthetic rule', message)
        self.assertIn('Nothing was saved', message)

    def test_write_budgets(self):
        h = Harness(self.fake, token=True, default_profile='alpha', max_writes_per_profile_per_day=1)
        h.call('create_daily_lift', {'plan': GOOD})
        message = h.call('clear_daily_lift', {}, expect_error=True)
        self.assertIn('that is the limit', message)
        self.fake.budget_limit = 1
        message = self.h.call('create_daily_lift', {'plan': OTHER, 'date': (today() + dt.timedelta(days=1))
                                                    .isoformat()}, expect_error=True)
        self.assertIn('only a few Daily Lift changes', message)

    def test_write_timeout_is_reported_as_unknown(self):
        h = Harness(self.fake, token=True, default_profile='alpha', write_timeout_s=0.5)
        self.fake.delay, self.fake.delay_prefix = 1.5, '/v1/profiles/alpha/daily-lift/'
        message = h.call('create_daily_lift', {'plan': GOOD}, expect_error=True)
        self.assertIn('may or may not have been saved', message)

    def test_read_only_mode_hides_writes(self):
        h = Harness(self.fake, token=True, default_profile='alpha', read_only=True)
        listed = h.core.handle(request('tools/list'), h.session)['result']['tools']
        names = [t['name'] for t in listed]
        self.assertNotIn('create_daily_lift', names)
        self.assertNotIn('clear_daily_lift', names)
        response = h.raw('create_daily_lift', {'plan': GOOD})
        self.assertEqual(response['error']['code'], -32602)
        self.assertEqual(self.posts(), [])

    def test_requests_carry_token_never_origin(self):
        self.h.call('list_profiles')
        self.h.call('get_training_overview')
        self.assertTrue(self.fake.requests)
        for item in self.fake.requests:
            self.assertTrue(item['authorization'])
            self.assertFalse(item['origin'])
            self.assertTrue(item['user_agent'].startswith('workout-mcp/'))

    def test_wrong_token_is_explained(self):
        self.fake.token = 'another-synthetic-token-value'
        message = self.h.call('list_profiles', expect_error=True)
        self.assertIn('refused', message)
        self.assertIn('401', message)

    def test_no_private_values_in_any_read(self):
        activity = self.fake.activities['alpha'][0]['id']
        outputs = [self.h.call('list_profiles'), self.h.call('get_training_overview'),
                   self.h.call('list_workouts'), self.h.call('get_workout', {'activityId': activity}),
                   self.h.call('get_movement_history', {'movementId': M['A']}),
                   self.h.call('find_movements', {'doneByProfile': True}), self.h.call('get_readiness'),
                   self.h.call('get_daily_lift')]
        text = json.dumps(outputs)
        for private in (USER_NAME, PROFILE_LABELS['alpha'], sid('native-alpha'), '#123456', SYNTHETIC_TOKEN):
            self.assertNotIn(private, text)
        self.assertNotIn(SYNTHETIC_TOKEN, self.h.logs())

    def test_arguments_are_coerced_then_checked(self):
        out = self.h.call('list_workouts', {'days': '7', 'limit': 3.0})
        self.assertEqual(out['count'], 3)
        message = self.h.call('list_workouts', {'days': 500}, expect_error=True)
        self.assertIn('days must be from 1 to 90', message)
        self.assertIn('Allowed arguments: days, limit, profile', message)
        message = self.h.call('list_workouts', {'colour': 'red'}, expect_error=True)
        self.assertIn('colour is not an allowed field', message)
        out = self.h.call('validate_daily_lift_plan', {'plan': json.dumps(GOOD)})   # plan sent as JSON text
        self.assertTrue(out['ok'])


class ToolsV1(unittest.TestCase):
    """A first-version companion: no status, readiness, preferences, Daily Lift or normalised units."""

    def setUp(self):
        self.fake = FakeCompanion('v1').start()
        self.h = Harness(self.fake, default_profile='alpha')

    def tearDown(self):
        self.fake.close()

    def test_profiles_and_overview(self):
        self.assertEqual(self.h.call('list_profiles')['companionApiVersion'], 1)
        out = self.h.call('get_training_overview')
        self.assertIsNone(out['readiness'])
        self.assertIsNone(out['preferences'])
        self.assertIsNone(out['openWorkout'])
        self.assertIn('muscle readiness: not available on this server', out['notes'])
        self.assertEqual(out['streak']['provenance'], {})

    def test_weights_are_labelled_as_recorded(self):
        activity = self.fake.activities['alpha'][0]['id']
        out = self.h.call('get_workout', {'activityId': activity})
        self.assertEqual(out['weightBasis'], 'as-recorded')
        moves = {m['movementId']: m for m in out['movements']}
        self.assertEqual(moves[M['G']]['topWeightLb'], 60)                 # the raw number, never doubled
        self.assertNotIn('repsPerSide', moves[M['B']]['sets'][0])
        self.assertTrue(any('as recorded' in n for n in out['notes']))
        self.assertTrue(any('both sides together' in n for n in out['notes']))
        history = self.h.call('get_movement_history', {'movementId': M['A']})
        self.assertEqual(history['weightBasis'], 'as-recorded')

    def test_missing_routes_say_not_available(self):
        self.assertIn('not available on this server', self.h.call('get_readiness', expect_error=True))
        self.assertIn('not available on this server', self.h.call('get_daily_lift', expect_error=True))
        out = self.h.call('validate_daily_lift_plan', {'plan': GOOD})
        self.assertTrue(out['ok'])
        self.assertFalse(out['serverChecked'])
        self.assertTrue(any('checked here only' in n for n in out['notes']))
        message = self.h.call('create_daily_lift', {'plan': GOOD}, expect_error=True)
        self.assertIn('Saving a Daily Lift is not available on this server', message)
        message = self.h.call('clear_daily_lift', expect_error=True)
        self.assertIn('Clearing a Daily Lift is not available on this server', message)
        writes = [r for r in self.fake.requests if r['method'] in ('POST', 'DELETE')
                  and not r['path'].endswith('/validate')]
        self.assertEqual(writes, [])

    def test_find_movements_without_generic_flag(self):
        out = self.h.call('find_movements', {'doneByProfile': True})
        self.assertNotIn(PLACEHOLDER, [m['movementId'] for m in out['movements']])
        self.assertIn(M['A'], [m['movementId'] for m in out['movements'] if m['canPlan']])
        self.assertEqual(len(CATALOG), 8)


if __name__ == '__main__':
    unittest.main()
