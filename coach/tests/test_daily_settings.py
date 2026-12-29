"""The Daily Lift runner with Daily Lift settings (companion 2.1) end to end: synthetic model, synthetic companion,
the real MCP server as a child process."""
import json

from tests import fake_model as fm
from tests.fakes import M
from tests.test_daily import DailyBase

PRIMARY_A = {'type': 'push', 'label': 'Push', 'muscleGroups': ['Group A'],
             'reason': 'push has no workout in the last 14 days'}
# Profile alpha's candidates: A and B share Accessory 1 at middle/middle; G is the bar at low/low.
GOOD = [([M['A'], M['B']], 3, 10, 60), ([M['G']], 3, 10, 60)]                 # 9 sets, about 17 minutes


class Settings(DailyBase):
    def setUp(self):
        super().setUp()
        self.companion.use_settings('same', goal='muscle', minutes=(10, 20))

    def plan_request(self):
        return [c for c in self.model.chats() if 'response_format' in c][-1]

    def test_settings_shape_the_plan(self):
        self.model.script = [fm.text('A short note.'), fm.plan_from(GOOD)]
        run = self.run_daily()
        self.assertEqual(run.code, 0, run.err)
        record = self.runs()[-1]
        self.assertEqual(record['outcome'], 'created')
        self.assertEqual(record['settings'], {'source': 'settings', 'goal': 'muscle', 'goalSource': 'settings',
                                              'day': None, 'minMinutes': 10, 'maxMinutes': 20,
                                              'lengthSource': 'settings', 'blockSetup': 'same',
                                              'coreFinisher': False})
        self.assertEqual((record['setup']['gearSwaps'], record['setup']['armMoves']), (0, 0))
        request = self.plan_request()
        system = request['messages'][0]['content']
        self.assertIn('Goal: build muscle', system)
        self.assertIn('must take 10 to 20 minutes', system)
        self.assertIn('ONE setup group', system)
        brief = request['messages'][1]['content']
        self.assertIn('Plan settings for this date (they decide the plan):', brief)
        self.assertIn('Setup group 1: Accessory 1, arm height middle, arm angle middle', brief)
        self.assertIn('Setup group 2: Accessory Bar, arm height low, arm angle low', brief)
        self.assertEqual([(set(ids), low, high) for ids, low, high in fm.block_shapes(request)],
                         [({M['A'], M['B']}, 2, 2), ({M['G']}, 1, 1)])
        saved = [r['body'] for r in self.writes()][0]
        self.assertEqual([[i['movementId'] for i in b['items']] for b in saved['blocks']],
                         [[M['A'], M['B']], [M['G']]])

    def test_a_mixed_block_is_repaired(self):
        mixed = [([M['A'], M['G']], 3, 10, 60), ([M['B']], 3, 10, 60)]
        self.model.script = [fm.text('A short note.'), fm.plan_from(mixed), fm.plan_from(GOOD)]
        run = self.run_daily()
        self.assertEqual(run.code, 0, run.err)
        record = self.runs()[-1]
        self.assertEqual(record['model']['repairRounds'], 1)
        self.assertIn('setup', record['problems'])
        repair = self.model.chats()[2]['messages'][-1]['content']
        self.assertIn('blocks[0]: block setup "same" means one gear and arm position per block, but this block mixes '
                      'Movement A (Accessory 1, arm height middle, arm angle middle); Movement G (Accessory Bar, arm '
                      'height low, arm angle low)', repair)
        self.assertEqual(len(self.writes()), 1)

    def test_only_the_length_off_changes_rounds(self):
        self.companion.use_settings('same', goal='muscle', minutes=(20, 25))
        self.model.script = [fm.text('A short note.'), fm.plan_from(GOOD)]               # 17 minutes at 3 rounds
        run = self.run_daily()
        self.assertEqual(run.code, 0, run.err)
        record = self.runs()[-1]
        self.assertEqual((record['model']['repairRounds'], record['model']['lengthFits']), (0, 1))
        self.assertIn('duration', record['problems'])
        self.assertTrue(any('block rounds were changed' in note for note in record['notes']))
        saved = self.writes()[0]['body']
        self.assertEqual([b['rounds'] for b in saved['blocks']], [4, 3])              # 21 minutes
        self.assertTrue(20 <= record['plan']['estimatedMin'] <= 25)

    def test_goal_and_length_are_checked(self):
        too_short = [([M['A'], M['B']], 3, 10, 60)]               # 6 sets, about 11 minutes; 4 rounds: 15
        heavy = [([M['A'], M['B']], 3, 25, 60), ([M['G']], 3, 10, 60)]        # reps above the muscle range
        self.model.script = [fm.text('A short note.'), fm.plan_from(heavy), fm.plan_from(too_short)]
        self.companion.use_settings('same', goal='muscle', minutes=(15, 20))
        run = self.run_daily(data=self.settings_data(policy={'variety': False}))     # on, the code completes the plan
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (65, 'invalid_plan'), run.err)
        problems = self.runs()[-1]['problems']
        self.assertIn('schema', problems)
        self.assertIn('duration', problems)
        repairs = [c['messages'][-1]['content'] for c in self.model.chats()[2:]]
        self.assertIn('reps must be from 6 to 15 (got 25)', repairs[0])
        self.assertIn('add about', repairs[1])
        self.assertEqual(self.writes(), [])

    def test_the_day_filters_candidates_and_names_the_title(self):
        self.companion.use_settings('same', goal='muscle', minutes=(10, 20), next_day=PRIMARY_A)
        day_plan = [([M['A']], 4, 10, 60), ([M['G']], 4, 10, 60)]                # 8 sets, about 15 minutes
        self.model.script = [fm.text('A short note.'), fm.plan_from(day_plan, title='Upper focus')]
        run = self.run_daily(data=self.settings_data(policy={'min_candidates': 2}))
        self.assertEqual(run.code, 0, run.err)
        record = self.runs()[-1]
        self.assertEqual((record['candidates'], record['settings']['day']), (2, 'push'))
        request = self.plan_request()
        self.assertEqual(set(fm.candidate_ids(request)), {M['A'], M['G']})     # B's primary group is another one
        self.assertIn('this is a Push day (Group A)', request['messages'][0]['content'])
        self.assertIn('- day: Push (Group A): push has no workout in the last 14 days', request['messages'][1]['content'])
        saved = self.writes()[0]['body']
        self.assertEqual(saved['title'], 'Daily Lift: Push \u2014 Upper focus')      # policy.title_prefix default

    def test_too_few_movements_for_the_day(self):
        self.companion.use_settings('same', next_day=PRIMARY_A)
        run = self.run_daily()
        self.assertKeepsTrainer(run, 65, 'no_candidates')
        self.assertIn('movements of a Push day (Group A) can be planned', self.runs()[-1]['reason'])
        self.assertEqual(self.model.chats(), [])

    def test_settings_that_cannot_be_read_stop_the_run(self):
        self.companion.fail['/v1/profiles/alpha/daily-lift/settings'] = (503, {'error': 'Backend: unavailable'})
        run = self.run_daily()
        self.assertKeepsTrainer(run, 75, 'backend_unavailable')
        self.assertEqual(self.model.chats(), [])

    def test_follow_settings_off(self):
        # The runner plans by its policy; the companion (and the MCP server's check) still apply the profile's block
        # setup rule, here "any".
        self.companion.use_settings('any', goal='muscle', minutes=(10, 20))
        run = self.run_daily(data=self.settings_data(policy={'follow_settings': False}))
        self.assertEqual(run.code, 0, run.err)
        self.assertEqual(self.runs()[-1]['settings']['source'], 'policy')
        self.assertNotIn('Plan settings', self.plan_request()['messages'][1]['content'])

    def test_dry_run_shows_settings_and_setups(self):
        self.model.script = [fm.text('A short note.'), fm.plan_from(GOOD)]
        run = self.run_daily('--dry-run')
        self.assertEqual(run.code, 0, run.err)
        document = run.json()
        self.assertEqual(document['settings']['goal'], 'muscle')
        self.assertEqual(document['movementSetups'][M['G']], {'accessory': 'Accessory Bar', 'armHeight': 'low',
                                                               'armAngle': 'low', 'primaryGroup': 'Group A',
                                                               'coreFinisher': False})
        self.assertEqual(document['setupChanges']['blockChanges'], 1)
        self.assertEqual(self.writes(), [])


class OlderCompanion(DailyBase):
    def test_policy_decides_without_settings(self):
        run = self.run_daily()
        self.assertEqual(run.code, 0, run.err)
        record = self.runs()[-1]
        self.assertEqual(record['settings']['source'], 'policy')
        self.assertIsNone(record['setup'])                    # no arm positions from this companion
        self.assertTrue(any('older than 2.1' in note for note in record['notes']))
        request = [c for c in self.model.chats() if 'response_format' in c][-1]
        self.assertNotIn('Plan settings', json.dumps(request))
        self.assertNotIn('anyOf', json.dumps(request['response_format']))


if __name__ == '__main__':
    import unittest
    unittest.main()
