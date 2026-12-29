"""The runner's plan rules with Daily Lift settings (companion 2.1): goal profiles, the day's candidates, setup groups,
the per-setup schema, the brief and the checks. Synthetic data only."""
import datetime as dt
import json
import os
import tempfile
import unittest

from workout_mcp import daily_policy as rules
from workout_mcp.daily_config import GOAL_DEFAULTS, GOALS, POLICY_SPEC, Section, defaults, load_settings
from workout_mcp import daily_config
from workout_mcp.schema import validate

TODAY = dt.date(2030, 6, 12)
PUSH = {'type': 'push', 'label': 'Push', 'muscleGroups': ['Chest', 'Shoulders', 'Triceps'],
        'reason': 'push was last done on 2030-06-09, longer ago than pull (2030-06-11) and legs (2030-06-10)'}


def policy(**changes):
    return Section(dict(defaults(POLICY_SPEC), **changes))


def goals():
    return {goal: Section(json.loads(json.dumps(GOAL_DEFAULTS[goal]))) for goal in GOALS}


def effective(goal='muscle', minutes=(45, 60), block_setup='same', day=None):
    return {'date': TODAY.isoformat(), 'goal': goal, 'goalSource': 'tonal', 'tonalGoal': 'Goal Words',
            'minMinutes': minutes[0], 'maxMinutes': minutes[1], 'lengthSource': 'tonal', 'blockSetup': block_setup,
            'nextDay': day}


def plan_rules(goal='muscle', block_setup='same', day=None, minutes=(45, 60), **changes):
    return rules.PlanRules.from_settings(policy(**changes), goals(), effective(goal, minutes, block_setup, day))


def row(ident, groups, accessory, height, angle, days_ago=2):
    return {'movementId': ident, 'name': 'Move ' + ident, 'muscleGroups': groups, 'onMachine': True,
            'countReps': True, 'canPlan': True, 'totalSets': 12, 'latest1RMLb': 60,
            'lastDone': (TODAY - dt.timedelta(days=days_ago)).isoformat(), 'accessory': accessory,
            'armHeight': height, 'armAngle': angle}


FOUND = [row('press', ['Chest', 'Triceps', 'Shoulders'], 'Handles', 'middle', 'middle'),
         row('fly', ['Chest', 'Shoulders'], 'Handles', 'middle', 'middle'),
         row('raise', ['Shoulders'], 'Handles', 'middle', 'middle'),
         row('pushdown', ['Triceps'], 'Rope', 'high', 'high'),
         row('overhead', ['Triceps'], 'Rope', 'high', 'high'),
         row('bench', ['Chest', 'Triceps'], 'StraightBar', 'low', 'low'),
         row('odd', ['Chest'], 'Handles', None, None),
         row('row', ['Back', 'Biceps'], 'Handles', 'low', 'low'),
         row('squat', ['Quads', 'Glutes'], 'StraightBar', 'low', 'low'),
         row('crunch', ['Abs', 'Obliques'], 'Rope', 'high', 'high'),
         row('twist', ['Obliques', 'Abs'], 'Handles', 'middle', 'middle')]


def candidates(r):
    chosen, _ = rules.select_candidates(FOUND, r, TODAY)
    return chosen


def worked(ident, group, days_ago, accessory='Handles'):
    """A plannable movement with one primary group, done `days_ago` days before TODAY."""
    return row(ident, [group], accessory, 'middle', 'middle', days_ago)


# Yesterday was a back day; chest, legs and core were done earlier in the week.
WEEK = ([worked('lat', 'Back', 1), worked('row2', 'Back', 6), worked('curl', 'Biceps', 1), worked('core', 'Abs', 1)]
        + [worked('chest%d' % n, 'Chest', 3) for n in range(4)] + [worked('legs%d' % n, 'Quads', 4) for n in range(4)])

def block(ids, rounds=3, reps=10, rest=60):
    return {'rounds': rounds, 'restSec': rest, 'items': [{'movementId': m, 'reps': reps, 'restSec': rest} for m in ids]}


def plan(*blocks, title='Upper focus'):
    return {'title': title, 'description': 'Plain words.', 'blocks': list(blocks)}


def problems(p, r, found=None):
    chosen = found or candidates(r)
    return rules.policy_problems(p, chosen, r, rules.plan_schema(chosen, r))


class Rules(unittest.TestCase):
    def test_goal_profiles(self):
        strength = plan_rules('strength')
        self.assertEqual((strength.reps, strength.rest_s, strength.min_rounds, strength.max_rounds), ([3, 6],
                                                                                                    [120, 180], 3, 5))
        self.assertEqual((strength.min_items_per_block, strength.max_items_per_block, strength.movements,
                          strength.max_sets), (1, 2, [3, 6], 30))
        self.assertTrue(strength.compounds_first)
        muscle = plan_rules('muscle')
        self.assertEqual((muscle.reps, muscle.typical_reps, muscle.rest_s), ([6, 15], [8, 12], [45, 90]))
        endurance = plan_rules('endurance', minutes=(30, 45))
        self.assertEqual((endurance.reps, endurance.rest_s, endurance.max_items_per_block, endurance.max_sets),
                         ([12, 20], [0, 45], 6, 60))
        self.assertEqual(endurance.duration_min, [30, 45])
        self.assertEqual(endurance.candidate_days, 90)                 # read from the policy

    def test_policy_alone_is_unchanged(self):
        base = policy(max_sets=30)
        alone = rules.PlanRules.from_policy(base)
        self.assertEqual((alone.reps, alone.max_sets, alone.duration_min, alone.settings), ([3, 20], 30, [20, 60],
                                                                                           None))
        found = candidates(alone)
        self.assertEqual(rules.plan_schema(found, alone), rules.plan_schema(found, base))
        self.assertEqual(rules.decoding_schema(found, alone), rules.plan_schema(found, base))
        self.assertEqual(rules.system_plan(alone), rules.system_plan(base))
        self.assertEqual(alone.log_view()['source'], 'policy')

    def test_set_budget(self):
        self.assertEqual(plan_rules('muscle').set_budget(), (128, 22, 28))
        self.assertEqual(plan_rules('strength').set_budget(), (188, 16, 19))
        self.assertEqual(plan_rules('endurance', minutes=(30, 45)).set_budget(), (106, 18, 25))

    def test_finisher_only_on_split_days_of_some_goals(self):
        self.assertTrue(plan_rules('muscle', day=PUSH).finisher)
        self.assertTrue(plan_rules('endurance', day=PUSH).finisher)
        self.assertFalse(plan_rules('strength', day=PUSH).finisher)
        self.assertFalse(plan_rules('muscle').finisher)
        core = dict(PUSH, type='core', label='Core', muscleGroups=['Abs', 'Obliques'])
        self.assertFalse(plan_rules('muscle', day=core).finisher)

    def test_read_settings(self):
        good, why = rules.read_settings({'effective': effective(day=PUSH)})
        self.assertIsNone(why)
        self.assertEqual(good['nextDay']['muscleGroups'], PUSH['muscleGroups'])
        for broken, words in ((dict(effective(), goal='speed'), 'unknown goal'),
                              (dict(effective(), minMinutes=50, maxMinutes=40), 'length'),
                              (dict(effective(), minMinutes=True), 'length'),
                              (dict(effective(), blockSetup='mixed'), 'block setup'),
                              (dict(effective(), nextDay={'type': 'push'}), 'next day')):
            self.assertIsNone(rules.read_settings({'effective': broken})[0])
            self.assertIn(words, rules.read_settings({'effective': broken})[1])
        self.assertIsNone(rules.read_settings(None)[0])

    def test_config_goal_overrides(self):
        with tempfile.TemporaryDirectory() as folder:
            key = os.path.join(folder, 'key')
            fd = os.open(key, os.O_WRONLY | os.O_CREAT, 0o600)
            os.write(fd, b'synthetic-key-0123')
            os.close(fd)
            base = {'model': {'base_url': 'http://127.0.0.1:1/v1', 'model': 'm', 'api_key_file': key},
                    'state_dir': folder}

            def load(extra):
                path = os.path.join(folder, 'daily.json')
                with open(path, 'w') as handle:
                    json.dump(dict(base, **extra), handle)
                return load_settings(path)
            loaded = load({'goals': {'strength': {'reps': [4, 6], 'typical_reps': [4, 6]}}})
            self.assertEqual(loaded.problems, [])
            self.assertEqual(loaded.goals['strength'].reps, [4, 6])
            self.assertEqual(loaded.goals['strength'].rest_s, [120, 180])
            self.assertEqual(loaded.goals['muscle'].reps, [6, 15])
            for bad, words in (({'goals': {'speed': {}}}, 'unknown goal'),
                               ({'goals': {'muscle': {'reps': [1, 40]}}}, 'goals.muscle.reps'),
                               ({'goals': {'muscle': {'typical_reps': [3, 4]}}}, 'typical_reps must lie inside'),
                               ({'goals': {'muscle': {'weight': 90}}}, 'never carry weights'),
                               ({'goals': []}, 'goals must be an object')):
                self.assertTrue(any(words in p for p in load(bad).problems), (bad, load(bad).problems))


class Candidates(unittest.TestCase):
    def test_day_filter_by_primary_group_and_finishers(self):
        found = candidates(plan_rules('muscle', day=PUSH))
        main = [c.movement_id for c in found if not c.finisher]
        self.assertEqual(sorted(main), ['bench', 'fly', 'odd', 'overhead', 'press', 'pushdown', 'raise'])
        self.assertEqual(sorted(c.movement_id for c in found if c.finisher), ['crunch', 'twist'])
        self.assertEqual([c.finisher for c in found], [False] * 7 + [True] * 2)       # finishers last
        self.assertEqual(sorted(c.movement_id for c in candidates(plan_rules('strength', day=PUSH))), main and sorted(
            main))
        self.assertEqual(len(candidates(plan_rules('muscle'))), len(FOUND))             # no split: every movement

    def test_setup_groups(self):
        found = candidates(plan_rules('muscle', day=PUSH))
        groups = rules.setup_groups(found, 'same')
        self.assertEqual([(label, [c.movement_id for c in members]) for label, members in groups], [
            ('Handles, arm height middle, arm angle middle', ['fly', 'press', 'raise']),
            ('Rope, arm height high, arm angle high', ['overhead', 'pushdown']),
            ('StraightBar, arm height low, arm angle low', ['bench']),
            ('Handles, arm height unknown, arm angle unknown', ['odd']),
            ('Handles, arm height middle, arm angle middle', ['twist']),
            ('Rope, arm height high, arm angle high', ['crunch'])])
        gear = rules.setup_groups(found, 'same_gear')
        self.assertEqual([[c.movement_id for c in m] for _, m in gear][:3],
                         [['fly', 'odd', 'press', 'raise'], ['overhead', 'pushdown'], ['bench']])

    def test_decoding_schema_has_one_shape_per_group(self):
        r = plan_rules('muscle', day=PUSH)
        schema = rules.decoding_schema(candidates(r), r)
        shapes = schema['properties']['blocks']['items']['anyOf']
        summary = [(s['properties']['items']['items']['properties']['movementId']['enum'],
                    s['properties']['items']['minItems'], s['properties']['items']['maxItems'],
                    s['properties']['rounds']['minimum'], s['properties']['rounds']['maximum']) for s in shapes]
        self.assertEqual(summary, [(['fly', 'press', 'raise'], 2, 3, 3, 4), (['overhead', 'pushdown'], 2, 2, 3, 4),
                                   (['bench'], 1, 1, 3, 4), (['odd'], 1, 1, 3, 4), (['twist'], 1, 1, 1, 3),
                                   (['crunch'], 1, 1, 1, 3)])
        self.assertNotIn('anyOf', json.dumps(rules.decoding_schema(candidates(plan_rules(block_setup='any')),
                                                                   plan_rules(block_setup='any'))))
        good = plan(block(['press', 'fly']), block(['pushdown', 'overhead']), block(['crunch'], rounds=2))
        self.assertEqual(validate(good, schema), [])
        self.assertTrue(validate(plan(block(['press', 'pushdown'])), schema))


class Checks(unittest.TestCase):
    def test_good_push_plan(self):
        r = plan_rules('muscle', day=PUSH)
        good = plan(block(['press', 'fly', 'raise'], rounds=4), block(['pushdown', 'overhead'], rounds=4),
                    block(['bench'], rounds=4), block(['crunch'], rounds=2), title='Push: chest and arms')
        self.assertEqual(problems(good, r), [])

    def test_setup_and_block_messages(self):
        r = plan_rules('muscle', day=PUSH)
        found = problems(plan(block(['press', 'pushdown'], rounds=4), block(['fly'], rounds=4),
                              block(['bench', 'bench'], rounds=4), block(['raise', 'overhead'], rounds=4)), r)
        codes = [code for code, _ in found]
        self.assertIn('setup', codes)
        message = next(m for c, m in found if c == 'setup')
        self.assertEqual(message, 'blocks[0]: block setup "same" means one gear and arm position per block, but this '
                                  'block mixes Move press (Handles, arm height middle, arm angle middle); Move pushdown '
                                  '(Rope, arm height high, arm angle high); split it into blocks of one setup each')
        self.assertIn(('per_block', 'blocks[2] lists Move bench more than once; use each movement once per block'),
                      found)
        self.assertTrue(any(c == 'per_block' and m.startswith('blocks[1] has 1 movement; a build muscle plan puts 2 '
                                                              'to 3 movements of one setup group in each block')
                            for c, m in found))

    def test_finisher_rules(self):
        r = plan_rules('muscle', day=PUSH)
        early = problems(plan(block(['crunch'], rounds=2), block(['press', 'fly'], rounds=4),
                              block(['pushdown', 'overhead'], rounds=4)), r)
        self.assertTrue(any(c == 'finisher' and 'may only be in the last block' in m for c, m in early))
        long = problems(plan(block(['press', 'fly', 'raise'], rounds=4), block(['pushdown', 'overhead'], rounds=4),
                             block(['crunch', 'twist'], rounds=4)), r)
        self.assertTrue(any(c == 'finisher' and '8 sets' in m for c, m in long), long)
        any_rule = plan_rules('muscle', day=PUSH, block_setup='any')
        mixed = problems(plan(block(['press', 'fly'], rounds=4), block(['pushdown', 'crunch'], rounds=3)), any_rule)
        self.assertTrue(any(c == 'finisher' and 'mixes core finisher movements' in m for c, m in mixed), mixed)

    def test_goal_ranges_and_rounds(self):
        r = plan_rules('strength', day=PUSH)
        wrong = problems(plan(block(['bench'], reps=10, rest=150, rounds=4)), r)
        self.assertEqual(wrong[0][0], 'schema')
        self.assertIn('reps must be from 3 to 6 (got 10)', wrong[0][1])
        short_rest = problems(plan(block(['bench'], reps=5, rest=60, rounds=4)), r)
        self.assertIn('restSec must be from 120 to 180 (got 60)', short_rest[0][1])
        few = problems(plan(block(['press', 'fly'], rounds=2), block(['crunch'], rounds=2)),
                       plan_rules('muscle', day=PUSH))
        self.assertTrue(any(c == 'rounds' and m == 'blocks[0].rounds is 2; a build muscle plan uses 3 to 4 rounds '
                                                   'per block' for c, m in few), few)

    def test_compounds_first(self):
        r = plan_rules('strength', day=PUSH)
        found = problems(plan(block(['pushdown'], reps=5, rest=150, rounds=4), block(['bench'], reps=5, rest=150,
                                                                                    rounds=4)), r)
        self.assertTrue(any(c == 'compounds_first' for c, _ in found), found)
        fine = problems(plan(block(['bench'], reps=5, rest=150, rounds=4), block(['pushdown'], reps=5, rest=150,
                                                                                rounds=4)), r)
        self.assertFalse(any(c == 'compounds_first' for c, _ in fine), fine)

    def test_duration_says_how_many_sets(self):
        r = plan_rules('muscle', day=PUSH)
        short = problems(plan(block(['press', 'fly'], rounds=3), block(['pushdown', 'overhead'], rounds=3)), r)
        message = dict(short)['duration']
        self.assertTrue(message.startswith('the plan takes about 23 minutes; it must take 45 to 60 minutes'), message)
        self.assertIn('add about 15 working sets (at about 115 s per set in this plan) to land near 52 minutes',
                      message)


    def test_duration_says_when_rounds_cannot_fix_it(self):
        r = plan_rules('muscle', day=PUSH)
        short = plan(block(['press', 'fly'], rounds=3), block(['pushdown', 'overhead'], rounds=3))
        at_most = plan(block(['press', 'fly'], rounds=4), block(['pushdown', 'overhead'], rounds=4))
        message = dict(problems(short, r))['duration']
        self.assertIn('; even with 4 rounds in every block it would take only about %d minutes, so more rounds cannot '
                      'fix it: add a block of 2 to 3 movements that share one setup (gear and arm position) from the '
                      'candidate list, or add movements to blocks that have fewer than 3'
                      % rules.estimate_minutes(at_most), message)

    def test_no_hint_when_rounds_can_fix_it(self):
        r = plan_rules('muscle', day=PUSH)
        short = plan(block(['press', 'fly', 'raise']), block(['pushdown', 'overhead']), block(['bench']))
        message = dict(problems(short, r))['duration']
        self.assertNotIn('cannot fix it', message)
        self.assertIsNotNone(rules.fit_length(short, candidates(r), r))

    def test_duration_says_when_fewer_rounds_cannot_fix_it(self):
        r = plan_rules('muscle', day=PUSH, minutes=(20, 25), block_setup='any')
        long = plan(block(['press', 'fly', 'raise']), block(['pushdown', 'overhead']), block(['bench']))
        message = dict(problems(long, r))['duration']
        self.assertIn('; even with 3 rounds in every block it would take about %d minutes, so fewer rounds cannot fix '
                      'it: remove a block or some movements' % rules.estimate_minutes(long), message)
        r = plan_rules('strength', block_setup='same_gear')
        self.assertIn(' that use the same gear', rules._length_hint(short_plan(), candidates(r), r, 5))

class Length(unittest.TestCase):
    def test_rounds_change_to_fit(self):
        r = plan_rules('muscle', day=PUSH)
        found = candidates(r)
        short = plan(block(['press', 'fly', 'raise']), block(['pushdown', 'overhead']), block(['bench']))
        self.assertEqual(rules.estimate_minutes(short), 35)
        fitted = rules.fit_length(short, found, r)
        self.assertEqual([b['rounds'] for b in fitted['blocks']], [4, 4, 3])
        self.assertEqual(rules.estimate_minutes(fitted), 45)
        self.assertEqual(problems(fitted, r), [])
        self.assertEqual([b['rounds'] for b in short['blocks']], [3, 3, 3])          # the original is unchanged
        self.assertEqual([[i['movementId'] for i in b['items']] for b in fitted['blocks']],
                         [[i['movementId'] for i in b['items']] for b in short['blocks']])

    def test_too_long_and_impossible(self):
        r = plan_rules('muscle', day=PUSH, minutes=(30, 40))
        found = candidates(r)
        long = plan(block(['press', 'fly', 'raise'], rounds=4), block(['pushdown', 'overhead'], rounds=4),
                    block(['bench'], rounds=4), block(['crunch'], rounds=3))
        fitted = rules.fit_length(long, found, r)
        self.assertLessEqual(rules.estimate_minutes(fitted), 40)
        self.assertTrue(all(b['rounds'] >= 3 for b in fitted['blocks'][:3]))
        self.assertIsNone(rules.fit_length(plan(block(['press', 'fly'])), found, plan_rules('muscle', day=PUSH)))
        self.assertIsNone(rules.fit_length(short_plan(), found, rules.PlanRules.from_policy(policy())))

    def test_finisher_keeps_its_limits(self):
        r = plan_rules('muscle', day=PUSH)
        found = candidates(r)
        short = plan(block(['press', 'fly', 'raise'], rounds=4), block(['pushdown', 'overhead'], rounds=4),
                     block(['crunch'], rounds=1))
        fitted = rules.fit_length(short, found, r)
        if fitted is not None:
            self.assertLessEqual(fitted['blocks'][2]['rounds'], 3)


def short_plan():
    return plan(block(['press', 'fly']))


class Text(unittest.TestCase):
    def test_title_names_the_day(self):
        r = plan_rules('muscle', day=PUSH)
        self.assertEqual(rules.name_the_day({'title': 'Chest and arms'}, r)['title'], 'Push: Chest and arms')
        self.assertEqual(rules.name_the_day({'title': 'Heavy push day'}, r)['title'], 'Heavy push day')
        long = rules.name_the_day({'title': 'x' * 30 + ' ' + 'y' * 29}, r)['title']
        self.assertLessEqual(len(long), 60)
        self.assertTrue(long.startswith('Push: '))
        self.assertEqual(rules.name_the_day({'title': 'Any'}, plan_rules('muscle'))['title'], 'Any')

    def test_system_prompt_states_goal_day_and_setup(self):
        text = rules.system_plan(plan_rules('muscle', day=PUSH))
        for words in ('Goal: build muscle (moderate reps with moderate rests): reps 6 to 15, mostly 8 to 12; rest 45 '
                      'to 90 seconds', '2 to 3 movements per block; 3 to 4 rounds per block; 4 to 8 different',
                      'this is a Push day (Chest, Shoulders, Triceps)', 'core finisher', 'ONE setup group',
                      'must take 45 to 60 minutes: at about 128 seconds per set that is roughly 22 to 28 working '
                      'sets', '(start it with "Push")'):
            self.assertIn(words, text)
        self.assertIn('Start with compound movements', rules.system_plan(plan_rules('strength')))
        self.assertNotIn('Setup:', rules.system_plan(plan_rules('muscle', block_setup='any')))
        self.assertNotIn('Day:', rules.system_plan(plan_rules('muscle')))

    def test_brief_groups_candidates(self):
        r = plan_rules('strength', day=PUSH)
        found = candidates(r)
        overview = {'days': 28, 'totals': {}, 'today': TODAY.isoformat()}
        text = rules.build_brief(TODAY.isoformat(), TODAY.isoformat(), overview, {}, FOUND, found, None, 14, (),
                                 rules=r)
        self.assertIn('Plan settings for this date (they decide the plan):\n- goal: strength (from the trainer goal '
                      '"Goal Words")\n- length: 45 to 60 minutes (the trainer\'s preferred length)\n- block setup: same '
                      'gear and arm position in every block\n- day: Push (Chest, Shoulders, Triceps): push was last '
                      'done', text)
        self.assertIn('Setup group 1: Handles, arm height middle, arm angle middle\n- fly: Move fly | Chest, '
                      'Shoulders | last done 2 days ago | 12 sets done before | compound\n- press: Move press | '
                      'Chest, Triceps, Shoulders | last done 2 days ago | 12 sets done before | compound', text)
        self.assertNotIn('Core finisher', text)                       # strength: no finisher
        old = rules.build_brief(TODAY.isoformat(), TODAY.isoformat(), overview, {}, FOUND, found, None, 14, ())
        self.assertEqual(old, rules.build_brief(TODAY.isoformat(), TODAY.isoformat(), overview, {}, FOUND, found,
                                                None, 14, (), rules=rules.PlanRules.from_policy(policy())))
        self.assertNotIn('Setup group', old)

    def test_log_view(self):
        view = plan_rules('endurance', day=PUSH, minutes=(30, 45)).log_view()
        self.assertEqual(view, {'source': 'settings', 'goal': 'endurance', 'goalSource': 'tonal', 'day': 'push',
                                'minMinutes': 30, 'maxMinutes': 45, 'lengthSource': 'tonal', 'blockSetup': 'same',
                                'coreFinisher': True})


if __name__ == '__main__':
    unittest.main()


class RestWorkedGroups(unittest.TestCase):
    """No split day: the primary groups that led a workout since yesterday rest (rest_worked_days, default 1)."""

    def ids(self, chosen):
        return sorted(c.movement_id for c in chosen)

    def test_yesterdays_groups_rest_and_core_never_does(self):
        chosen, notes = rules.select_candidates(WEEK, policy(), TODAY)
        self.assertEqual(self.ids(chosen), sorted(['core'] + ['chest%d' % n for n in range(4)]
                                                  + ['legs%d' % n for n in range(4)]))
        self.assertIn('no split: Back, Biceps movements are left out (they led a workout since yesterday)', notes)

    def test_a_group_rests_even_when_its_other_movements_are_older(self):
        chosen, _ = rules.select_candidates(WEEK, policy(), TODAY)
        self.assertNotIn('row2', self.ids(chosen))

    def test_too_few_left_keeps_everything_and_says_so(self):
        few = WEEK[:4] + [worked('chest0', 'Chest', 3), worked('legs0', 'Quads', 4)]
        chosen, notes = rules.select_candidates(few, policy(), TODAY)
        self.assertEqual(self.ids(chosen), self.ids([rules.Candidate(r['movementId'], '', [], 0, 0, None) for r in few]))
        self.assertTrue(any('fewer than 6 other movements would be left, so they stay candidates' in n for n in notes))

    def test_the_fewest_movements_of_the_goal_set_the_floor(self):
        # Muscle plans use at least 4 movements, so 8 must be left: 9 are, so the rule holds.
        chosen, _ = rules.select_candidates(WEEK, plan_rules('muscle'), TODAY)
        self.assertNotIn('lat', self.ids(chosen))
        # Endurance plans use at least 5, so 10 must be left: only 9 are, so everything stays.
        chosen, notes = rules.select_candidates(WEEK, plan_rules('endurance'), TODAY)
        self.assertIn('lat', self.ids(chosen))
        self.assertTrue(any('so they stay candidates' in n for n in notes))

    def test_more_rest_days_and_off(self):
        # Three days back chest rests too (done 3 days ago): only core and legs (5) would be left, under 6, so all stay.
        chosen, notes = rules.select_candidates(WEEK, policy(rest_worked_days=3), TODAY)
        self.assertEqual(len(chosen), len(WEEK))
        self.assertTrue(any(n.startswith('no split: Back, Biceps, Chest led a workout in the last 3 days, but fewer')
                            for n in notes))
        # Four days back with more chest and legs left over: back, biceps, chest and quads all rest.
        more = WEEK + [worked('glute%d' % n, 'Glutes', 5) for n in range(6)]
        chosen, notes = rules.select_candidates(more, policy(rest_worked_days=4), TODAY)
        self.assertEqual(self.ids(chosen), sorted(['core'] + ['glute%d' % n for n in range(6)]))
        self.assertIn('no split: Back, Biceps, Chest, Quads movements are left out (they led a workout in the last '
                      '4 days)', notes)
        chosen, notes = rules.select_candidates(WEEK, policy(rest_worked_days=0), TODAY)
        self.assertEqual(len(chosen), len(WEEK))
        self.assertFalse(any(n.startswith('no split') for n in notes))

    def test_a_split_day_is_left_to_the_rotation(self):
        week = WEEK + [worked('press%d' % n, 'Chest', 1) for n in range(2)]
        chosen, notes = rules.select_candidates(week, plan_rules(day=PUSH), TODAY)
        self.assertIn('press0', self.ids(chosen))
        self.assertFalse(any(n.startswith('no split') for n in notes))

    def test_policy_setting_bounds(self):
        self.assertEqual(POLICY_SPEC['rest_worked_days'], ('int', 1, 0, 7))


def rested(ids, rests, rounds=4, reps=10):
    """One block whose items rest `rests` seconds (one number per item)."""
    return {'rounds': rounds, 'restSec': 0,
            'items': [{'movementId': m, 'reps': reps, 'restSec': r} for m, r in zip(ids, rests)]}


class RestLimits(unittest.TestCase):
    """policy.rest_max_s / policy.rests_per_block: short rests on only a few movements per block, so a plan reaches
    its length with more work instead of long rests."""

    def limited(self, **changes):
        return plan_rules('muscle', day=PUSH, rest_max_s=30, rests_per_block=2, **changes)

    def test_defaults_limit_nothing(self):
        r = plan_rules('muscle', day=PUSH)
        self.assertEqual((r.rest_s, r.rest_limited, rules.rest_rule(r)), ([45, 90], False, ''))
        self.assertEqual(POLICY_SPEC['rest_max_s'], ('int', 180, 0, 180))
        self.assertEqual(POLICY_SPEC['rests_per_block'], ('int', 12, 0, 12))
        alone = rules.PlanRules.from_policy(policy())
        self.assertFalse(alone.rest_limited)
        self.assertEqual(rules.rest_problems(plan(block(['press', 'fly', 'raise'])), r), [])

    def test_cap_and_count(self):
        r = self.limited()
        self.assertEqual((r.rest_s, r.rest_limited, r.rests_per_block), ([0, 30], True, 2))
        prompt = rules.system_plan(r)
        self.assertIn('rest 0 to 30 seconds after each set', prompt)
        self.assertIn('- Rest: at most 2 movements in each block may have a rest after them (restSec 1 to 30); every '
                      'other movement gets restSec 0, so its set follows straight away. Make the time with more sets, '
                      'rounds or blocks, never with longer rests.', prompt)
        # The budget assumes 30 s after 2 of a middling block's 2.5 movements (24 s a set): more sets than before.
        self.assertEqual(r.set_budget(), (84, 33, 40))
        self.assertIn('roughly 33 to 40 working sets', prompt)
        self.assertEqual(plan_rules('muscle', day=PUSH).set_budget(), (128, 22, 28))    # unlimited: 67.5 s rests

    def test_checks(self):
        r = self.limited(block_setup='any')
        three = plan(rested(['press', 'fly', 'raise'], [30, 30, 30]))
        self.assertIn(('rest', 'blocks[0] has a rest after 3 movements; at most 2 may have one, so set restSec 0 on the '
                               'others (their sets follow straight away)'), problems(three, r))
        two = plan(rested(['press', 'fly', 'raise'], [0, 30, 30]))
        self.assertFalse(any(code == 'rest' for code, _ in problems(two, r)))
        too_long = plan(rested(['press', 'fly'], [45, 0]))
        self.assertTrue(any(code == 'schema' and 'restSec' in message for code, message in problems(too_long, r)))

    def test_short_plans_are_told_to_add_work(self):
        r = self.limited(block_setup='any')
        short = plan(rested(['press', 'fly'], [30, 30]), rested(['pushdown', 'overhead'], [0, 30]))
        message = dict(problems(short, r))['duration']
        self.assertIn('; rests may not grow (at most 30 seconds, after at most 2 movements per block), so add sets, '
                      'rounds or blocks', message)

    def test_cap_alone_and_no_rest(self):
        r = plan_rules('strength', rest_max_s=60)
        self.assertEqual((r.rest_s, r.rest_limited), ([0, 60], True))
        self.assertIn('- Rest: at most 60 seconds after any set.', rules.system_plan(r))
        r = plan_rules('muscle', rests_per_block=0)
        self.assertIn('- Rest: none: every restSec is 0', rules.system_plan(r))
        self.assertEqual(rules.rest_problems(plan(rested(['press', 'fly'], [0, 10])), r)[0][0], 'rest')
        one = plan_rules('muscle', rests_per_block=1)
        self.assertIn('at most 1 movement in each block may have a rest after it', rules.system_plan(one))

    def test_runner_policy_without_settings(self):
        alone = rules.PlanRules.from_policy(policy(rest_max_s=30, rests_per_block=2))
        self.assertEqual((alone.rest_s, alone.rest_limited), ([0, 30], True))
        self.assertIn('- Rest: at most 2 movements in each block', rules.system_plan(alone))


class Titles(unittest.TestCase):
    """policy.title_prefix: every Daily Lift title starts with the prefix, then the model's title."""

    def title(self, text, r):
        return rules.title_the_plan(plan(block(['press', 'fly']), title=text), r)['title']

    def test_prefix_then_day_then_title(self):
        r = plan_rules('muscle', day=PUSH)
        self.assertEqual(self.title('Push \u2014 Chest, Shoulders & Triceps', r),
                         'Daily Lift: Push \u2014 Chest, Shoulders & Triceps')
        self.assertEqual(self.title('Upper focus', r), 'Daily Lift: Push \u2014 Upper focus')
        self.assertEqual(self.title('Daily Lift: Push day', r), 'Daily Lift: Push day')
        self.assertEqual(self.title('Upper focus', plan_rules('muscle')), 'Daily Lift: Upper focus')
        long = self.title('Push \u2014 ' + 'shoulders ' * 12, r)
        self.assertLessEqual(len(long), 60)
        self.assertTrue(long.startswith('Daily Lift: Push \u2014 shoulders') and long.endswith('shoulders'), long)

    def test_no_prefix_keeps_the_day_naming(self):
        r = plan_rules('muscle', day=PUSH, title_prefix='')
        self.assertEqual(self.title('Upper focus', r), 'Push: Upper focus')
        self.assertEqual(rules.title_room(r), 60)

    def test_the_model_gets_a_shorter_title(self):
        r = plan_rules('muscle', day=PUSH)
        self.assertEqual(rules.title_room(r), 41)                    # 60 - "Daily Lift: " - "Push \u2014 "
        self.assertEqual(rules.title_room(plan_rules('muscle')), 48)
        self.assertEqual(rules.plan_schema(candidates(r), r)['properties']['title']['maxLength'], 41)
        self.assertEqual(rules.decoding_schema(candidates(r), r)['properties']['title']['maxLength'], 41)
        self.assertIn('at most 41 characters', rules.system_plan(r))

    def test_the_setting(self):
        spec = POLICY_SPEC['title_prefix']
        self.assertEqual(spec, ('label', 'Daily Lift', None, 30))
        for given, cleaned in (('', ''), ('  Daily   Lift ', 'Daily Lift'), ('My Plan', 'My Plan')):
            problems_found = []
            self.assertEqual(daily_config._check_value('policy.title_prefix', given, spec, problems_found),
                             (True, cleaned))
        for bad in ('x' * 31, 'two\nlines', 7, None):
            problems_found = []
            daily_config._check_value('policy.title_prefix', bad, spec, problems_found)
            self.assertTrue(problems_found, bad)


class Pace(unittest.TestCase):
    """policy.set_seconds / policy.rep_seconds: a person's recorded pace (for example about 150 s per set besides its
    reps and 2 s per rep) instead of the builder's 20 s + 4 s per rep, which made a "45 minute" plan run over an hour."""

    def test_defaults_are_the_builder_formula(self):
        r = plan_rules('muscle', day=PUSH)
        self.assertEqual((r.set_seconds, r.rep_seconds), (20, 4))
        p = plan(block(['press', 'fly'], rounds=3, reps=10, rest=0))
        self.assertEqual(rules.estimate_minutes(p, r), rules.builder_minutes(p))
        self.assertIn('every set takes 20 seconds besides its reps', rules.system_plan(r))

    def test_a_measured_pace_times_the_plan(self):
        r = plan_rules('muscle', day=PUSH, set_seconds=150, rep_seconds=2.0, rest_max_s=30, rests_per_block=2)
        p = plan(block(['press', 'fly'], rounds=3, reps=10, rest=0), block(['pushdown', 'overhead'], rounds=3, reps=10, rest=0))
        # 12 sets x (150 + 2 x 10) = 2040 s, less nothing (no rests): 34 min; the builder's formula says 12 min.
        self.assertEqual((rules.estimate_minutes(p, r), rules.builder_minutes(p)), (34, 12))
        self.assertEqual(rules.plan_shape(p, r)['estimatedMin'], 34)
        self.assertEqual(rules.plan_shape(p, r)['builderMin'], 12)
        prompt = rules.system_plan(r)
        self.assertIn('every set takes 150 seconds besides its reps', prompt)
        self.assertIn('plus 2 seconds per rep', prompt)
        per_set, low, high = r.set_budget()
        self.assertEqual(per_set, 194)          # 150 + 2 x 10 + 30 s x 2/2.5 (2 rests in a middling 2.5-movement block)
        self.assertEqual((low, high), (15, 18))
        message = dict(problems(p, r))['duration']
        self.assertIn('each set takes 150 s besides its reps plus 2 s per rep', message)

    def test_fit_length_uses_the_pace(self):
        r = plan_rules('muscle', day=PUSH, block_setup='any', set_seconds=150, rep_seconds=2.0)
        p = plan(block(['press', 'fly'], rounds=3, reps=10, rest=0), block(['pushdown', 'overhead'], rounds=3, reps=10, rest=0),
                 block(['raise', 'press'], rounds=3, reps=10, rest=0))
        fitted = rules.fit_length(p, candidates(r), r)
        self.assertIsNotNone(fitted)
        self.assertTrue(r.duration_min[0] <= rules.estimate_minutes(fitted, r) <= r.duration_min[1])

    def test_settings(self):
        self.assertEqual(POLICY_SPEC['set_seconds'], ('int', 20, 5, 300))
        self.assertEqual(POLICY_SPEC['rep_seconds'], ('num', 4, 0.5, 10))
