"""Training modes and a planned length in Daily Lift plans (companion API 2.2 on trainer backend v125): the MCP
server's plan check and tools, and the runner's schema, prompt, checks and the plan it sends. Synthetic data only."""
import json
import unittest

from tests import support  # noqa: F401  (puts the package on sys.path)
from tests import fake_model as fm
from tests.fakes import CATALOG, M, PLACEHOLDER, STATS, SYNTHETIC_TOKEN, FakeCompanion
from tests.support import Harness
from tests.test_daily import DailyBase
from tests.test_daily_settings_parts import FOUND, PUSH, TODAY, block, plan, plan_rules, row
from workout_mcp import daily_policy as rules
from workout_mcp import plans
from workout_mcp.daily_config import POLICY_SPEC

CAT = {mid: dict(info, id=mid, generic=mid == PLACEHOLDER) for mid, info in CATALOG.items()}
HISTORY = {mid: {'movementId': mid, 'totalSets': s, 'latest1RMLb': latest, 'best1RMLb': best}
           for mid, (s, latest, best, _) in STATS['alpha'].items()}
NONE = {'warmUpSet': False, 'lastSet': 'none', 'eccentric': False, 'chains': False, 'spotter': False}


def two_items(first=None, second=None, rounds=4):
    """One block: A (10 reps, 30 s rest) then G (8 reps, no rest), `rounds` rounds."""
    return {'title': 'Plan', 'blocks': [{'rounds': rounds, 'restSec': 0, 'items': [
        dict({'movementId': M['A'], 'reps': 10, 'restSec': 30}, **(first or {})),
        dict({'movementId': M['G'], 'reps': 8, 'restSec': 0}, **(second or {}))]}]}


def check(raw, features=(), catalog=CAT):
    return plans.check_plan(raw, catalog, HISTORY, True, features)


class PlanCheck(unittest.TestCase):
    """plans.check_plan: the MCP server's own rules."""

    def test_refused_unless_the_companion_takes_them(self):
        report = check(dict(two_items({'warmUpSet': True}), durationSec=1200))
        joined = ' | '.join(report['errors'])
        self.assertIn('block 1 item 1: "warmUpSet" needs a companion API that takes it', joined)
        self.assertIn('the plan: "durationSec" needs a companion API that takes it', joined)
        self.assertIsNone(report['plan'])
        # only the feature that is listed opens its fields
        self.assertIn('"durationSec" needs', ' '.join(check(dict(two_items(), durationSec=1200), ('modes',))['errors']))
        self.assertIn('"spotter" needs', ' '.join(check(two_items({'spotter': True}), ('durationSec',))['errors']))
        self.assertEqual(plans.FEATURES, ('modes', 'durationSec'))

    def test_modes_are_kept_when_set(self):
        report = check(two_items({'warmUpSet': True, 'spotter': True, 'lastSet': 'none', 'chains': False},
                                 {'lastSet': 'burnout', 'eccentric': True}), ('modes',))
        self.assertTrue(report['ok'], report['errors'])
        self.assertEqual(report['plan']['blocks'][0]['items'], [
            {'movementId': M['A'], 'reps': 10, 'restSec': 30, 'warmUpSet': True, 'spotter': True},
            {'movementId': M['G'], 'reps': 8, 'restSec': 0, 'lastSet': 'burnout', 'eccentric': True}])
        self.assertEqual((report['warmUpSets'], report['workingSets']), (1, 8))
        # a plan without modes keeps its old clean form
        plain = check(two_items(), ('modes', 'durationSec'))
        self.assertEqual(plain['plan']['blocks'][0]['items'][0], {'movementId': M['A'], 'reps': 10, 'restSec': 30})
        self.assertNotIn('durationSec', plain['plan'])

    def test_mode_rules(self):
        cases = [(two_items({'warmUpSet': True}, rounds=1), 'a warm-up set needs at least 2 rounds'),
                 (two_items({'eccentric': True, 'chains': True}), 'eccentric and chains cannot both be on one'),
                 (two_items({'lastSet': 'failure'}), 'lastSet must be "burnout", "dropSet" or null'),
                 (two_items({'warmUpSet': 'yes'}), 'warmUpSet must be true or false'),
                 (two_items({'spotter': 1}), 'spotter must be true or false')]
        for raw, expected in cases:
            with self.subTest(expected):
                report = check(raw, ('modes',))
                self.assertFalse(report['ok'])
                self.assertIn(expected, ' | '.join(report['errors']))

    def test_modes_the_movement_turns_off(self):
        catalog = dict(CAT)
        catalog[M['G']] = dict(CAT[M['G']], disabledModes=['eccentric', 'dropSets'])
        joined = ' | '.join(check(two_items(second={'eccentric': True, 'lastSet': 'dropSet'}), ('modes',),
                                  catalog)['errors'])
        self.assertIn('block 1 item 2: Movement G has no eccentric on the trainer', joined)
        self.assertIn('block 1 item 2: Movement G has no drop set on the trainer', joined)
        self.assertTrue(check(two_items(second={'lastSet': 'burnout', 'chains': True}), ('modes',), catalog)['ok'])
        # companion 2.2's planModes: everything it leaves out is off as well (a missing catalog key, say)
        catalog[M['G']] = dict(CAT[M['G']], disabledModes=[], planModes=['eccentric', 'burnout'])
        self.assertTrue(check(two_items(second={'eccentric': True, 'lastSet': 'burnout'}), ('modes',), catalog)['ok'])
        joined = ' | '.join(check(two_items(second={'spotter': True, 'lastSet': 'dropSet'}), ('modes',),
                                  catalog)['errors'])
        self.assertIn('Movement G has no spotter on the trainer', joined)
        self.assertIn('Movement G has no drop set on the trainer', joined)
        self.assertEqual(plans.plan_disabled({'planModes': []}),
                         {'eccentric', 'chains', 'spotter', 'burnout', 'dropSets'})
        self.assertEqual(plans.plan_disabled({'disabledModes': ['isometric', 'chains']}), {'chains'})
        self.assertEqual(plans.plan_disabled(None), set())

    def test_planned_length(self):
        # builder: 4 x ((20 + 40) + 30 + (20 + 32)) = 568 s -> 540; at 240 s per set: 4 x (280 + 30 + 272) = 2328 -> 2340
        raw = two_items()
        self.assertEqual(check(raw)['estimatedSec'], 568)
        good = check(dict(raw, durationSec=1510), ('durationSec',))
        self.assertTrue(good['ok'], good['errors'])
        self.assertEqual(good['plan']['durationSec'], 1500)                 # stored rounded to the minute
        for value in (479, 2401, True, 1500.5, '1500'):
            with self.subTest(value):
                report = check(dict(raw, durationSec=value), ('durationSec',))
                self.assertIn('durationSec must be a whole number of seconds from 480 to 2400 for this plan',
                              ' | '.join(report['errors']))
        self.assertTrue(check(dict(raw, durationSec=480), ('durationSec',))['ok'])
        self.assertTrue(check(dict(raw, durationSec=2400), ('durationSec',))['ok'])


class Tools(unittest.TestCase):
    """The MCP tools with a companion that lists dailyLiftFeatures (2.2) and one that does not."""

    def setUp(self):
        self.fake = FakeCompanion('v2', token=SYNTHETIC_TOKEN).start()
        self.fake.open_workout['alpha'] = False
        self.h = Harness(self.fake, token=True, default_profile='alpha')

    def tearDown(self):
        self.fake.close()

    def test_features_open_the_fields(self):
        self.fake.features = ['modes', 'durationSec', 'something-later']
        out = self.h.call('validate_daily_lift_plan', {'plan': dict(two_items({'warmUpSet': True}), durationSec=900)})
        self.assertTrue(out['ok'], out['errors'])
        self.assertEqual((out['planFeatures'], out['warmUpSets']), (['durationSec', 'modes'], 1))
        self.assertEqual(out['plan']['blocks'][0]['items'][0]['warmUpSet'], True)
        self.assertEqual(out['plan']['durationSec'], 900)

    def test_without_features(self):
        out = self.h.call('validate_daily_lift_plan', {'plan': two_items({'lastSet': 'burnout'})})
        self.assertFalse(out['ok'])
        self.assertEqual((out['planFeatures'], out['warmUpSets']), ([], 0))
        self.assertIn('"lastSet" needs a companion API', ' | '.join(out['errors']))

    def test_create_sends_the_modes(self):
        self.fake.features = ['modes', 'durationSec']
        out = self.h.call('create_daily_lift', {'plan': dict(two_items({'warmUpSet': True}, {'lastSet': 'burnout'}),
                                                             durationSec=1200)})
        self.assertEqual(out['result'], 'created')
        saved = [r['body'] for r in self.fake.requests if r['method'] == 'POST' and r['path'].endswith(
            '/daily-lift/' + out['date'])][0]
        self.assertEqual(saved['durationSec'], 1200)
        self.assertEqual([{k: i.get(k) for k in ('warmUpSet', 'lastSet')} for i in saved['blocks'][0]['items']],
                         [{'warmUpSet': True, 'lastSet': None}, {'warmUpSet': None, 'lastSet': 'burnout'}])

    def test_movements_say_which_modes_are_off(self):
        self.fake.disabled_modes[M['G']] = ['eccentric', 'dropSets', 'isometric']
        out = self.h.call('find_movements', {'query': 'Movement G'})
        entry = [m for m in out['movements'] if m['movementId'] == M['G']][0]
        self.assertEqual(entry['disabledModes'], ['dropSets', 'eccentric'])     # only modes a plan can set

    def test_settings_list_the_features(self):
        self.fake.use_settings('same')
        self.fake.features = ['durationSec']
        self.assertEqual(self.h.call('get_daily_lift_settings')['planFeatures'], ['durationSec'])

    def test_settings_without_features(self):
        self.fake.use_settings('same')
        self.assertEqual(self.h.call('get_daily_lift_settings')['planFeatures'], [])


def daily_policy_only():
    from tests.test_daily_settings_parts import policy
    return policy(modes=True)


def mode_rules(**changes):
    out = plan_rules('muscle', day=PUSH, modes=True, **changes)
    out.use_features(['modes', 'durationSec'])
    return out


def found_with(disabled):
    return [dict(r, disabledModes=disabled.get(r['movementId'], [])) for r in FOUND]


def moded(*blocks):
    """plan() with every item given the mode fields (all off)."""
    out = plan(*blocks)
    for b in out['blocks']:
        b['items'] = [dict(NONE, **i) for i in b['items']]
    return out


class RunnerRules(unittest.TestCase):
    """The runner's plan rules with policy.modes (only when the server lists the feature)."""

    def test_policy_defaults(self):
        self.assertEqual(POLICY_SPEC['modes'], ('bool', False, None, None))
        self.assertEqual(POLICY_SPEC['send_duration'], ('bool', False, None, None))
        self.assertEqual(POLICY_SPEC['max_drop_sets'], ('int', 1, 0, 6))
        off = plan_rules('muscle', day=PUSH)
        self.assertEqual((off.modes, off.send_duration), (False, False))

    def test_features_decide(self):
        on = plan_rules('muscle', day=PUSH, modes=True, send_duration=True)
        self.assertEqual(on.use_features(['modes', 'durationSec']), [])
        self.assertEqual((on.modes, on.send_duration), (True, True))
        old = plan_rules('muscle', day=PUSH, modes=True, send_duration=True)
        notes = old.use_features([])
        self.assertEqual((old.modes, old.send_duration), (False, False))
        self.assertIn('policy.modes is on, but the companion API does not take it', notes[0])
        self.assertIn('policy.send_duration is on, but the companion API does not take it', notes[1])
        unknown = plan_rules('muscle', day=PUSH, modes=True)
        self.assertIn('what the companion API takes is unknown', unknown.use_features(None)[0])
        self.assertFalse(unknown.modes)

    def test_schema_asks_for_every_mode_field(self):
        r = mode_rules()
        chosen, _ = rules.select_candidates(FOUND, r, TODAY)
        for schema in (rules.plan_schema(chosen, r), rules.decoding_schema(chosen, r)):
            blocks = schema['properties']['blocks']['items']
            for shape in blocks.get('anyOf') or [blocks]:
                item = shape['properties']['items']['items']
                self.assertEqual(item['required'], ['movementId', 'reps', 'restSec', 'warmUpSet', 'lastSet',
                                                    'eccentric', 'chains', 'spotter'])
                self.assertEqual(item['properties']['lastSet']['enum'], ['none', 'burnout', 'dropSet'])
        off = plan_rules('muscle', day=PUSH)
        item = rules.plan_schema(chosen, off)['properties']['blocks']['items']
        item = (item.get('anyOf') or [item])[0]['properties']['items']['items']
        self.assertEqual(item['required'], ['movementId', 'reps', 'restSec'])

    def test_prompt_and_candidates(self):
        r = mode_rules()
        prompt = rules.system_plan(r)
        self.assertIn('warmUpSet true makes that movement\'s first round a lighter warm-up set', prompt)
        self.assertIn('at most one in the workout', prompt)
        self.assertNotIn('Never include weights, loads, percentages or training modes', prompt)
        self.assertIn('Never include weights, loads, percentages or training modes',
                      rules.system_plan(plan_rules('muscle', day=PUSH)))
        self.assertIn('"dropSet" is not used', rules.system_plan(mode_rules(max_drop_sets=0)))
        chosen, _ = rules.select_candidates(found_with({'fly': ['eccentric', 'dropSets', 'isometric']}), r, TODAY)
        lines = '\n'.join(rules.candidate_lines(chosen, r))
        self.assertIn('- fly: Move fly', lines)
        self.assertIn('| no eccentric, drop set', lines)
        self.assertNotIn('| no ', '\n'.join(rules.candidate_lines(chosen, plan_rules('muscle', day=PUSH))))

    def problems(self, p, r, disabled=None):
        chosen, _ = rules.select_candidates(found_with(disabled or {}), r, TODAY)
        return [(code, text) for code, text in rules.policy_problems(p, chosen, r, rules.plan_schema(chosen, r))
                if code == 'modes' or code == 'load_field' or code == 'schema']

    def test_mode_checks(self):
        r = mode_rules()
        warm = moded(block(['press', 'fly'], rounds=4), block(['pushdown', 'overhead'], rounds=4))
        warm['blocks'][0]['items'][0]['warmUpSet'] = True
        warm['blocks'][0]['items'][1]['lastSet'] = 'burnout'
        self.assertEqual(self.problems(warm, r), [])
        none = moded(block(['press', 'fly'], rounds=4), block(['pushdown', 'overhead'], rounds=4))
        self.assertIn("uses none of the trainer's modes", self.problems(none, r)[0][1])
        # (the goal's rounds keep a 1-round block out of the schema; mode_problems itself still checks it)
        bad = moded(block(['press', 'fly'], rounds=1), block(['pushdown', 'overhead'], rounds=4))
        bad['blocks'][0]['items'][0].update(warmUpSet=True)
        bad['blocks'][0]['items'][1].update(eccentric=True, chains=True, lastSet='dropSet')
        bad['blocks'][1]['items'][0].update(lastSet='dropSet')
        chosen, _ = rules.select_candidates(found_with({'fly': ['dropSets']}), r, TODAY)
        found = ' | '.join(text for _, text in rules.mode_problems(bad, chosen, r))
        self.assertIn('blocks[0].items[0]: with a warm-up set this movement needs 3 working sets after it, so its '
                      'block needs at least 4 rounds', found)
        self.assertIn('blocks[0].items[1]: eccentric and chains cannot both be on one movement', found)
        self.assertIn('blocks[0].items[1]: Move fly has no drop set on the trainer', found)
        self.assertIn('the plan has 2 drop sets; at most 1', found)

    def test_warm_up_keeps_the_working_sets(self):
        # muscle: 3 to 4 rounds, so a warm-up block has 4 (1 warm-up + 3 working); endurance 2 to 4: 3; policy only: 2
        self.assertEqual(rules.warm_up_rounds(mode_rules()), 4)
        self.assertEqual(rules.warm_up_rounds(plan_rules('endurance', day=PUSH)), 3)
        self.assertEqual(rules.warm_up_rounds(rules.PlanRules.from_policy(daily_policy_only())), 2)
        self.assertIn('at least 4 rounds (1 warm-up + 3 working sets)', rules.system_plan(mode_rules()))
        r = mode_rules()
        three = moded(block(['press', 'fly'], rounds=3), block(['pushdown', 'overhead'], rounds=4))
        three['blocks'][0]['items'][0]['warmUpSet'] = True
        three['blocks'][1]['items'][0]['lastSet'] = 'burnout'
        self.assertIn('needs 3 working sets after it', ' '.join(t for _, t in self.problems(three, r)))

    def test_length_fit_keeps_warm_ups_and_drops_end_blocks(self):
        from workout_mcp.daily_policy import estimate_minutes
        paced = mode_rules(set_seconds=150, rep_seconds=2)
        chosen, _ = rules.select_candidates(FOUND, paced, TODAY)
        # 4 x (2 + 2 + 1) sets + a core finisher: far over 60 minutes at 170 s a set, even at the fewest rounds
        long = moded(block(['press', 'fly'], rounds=4, rest=0), block(['pushdown', 'overhead'], rounds=4, rest=0),
                     block(['bench'], rounds=4, rest=0), block(['raise', 'odd'], rounds=4, rest=0),
                     block(['crunch', 'twist'], rounds=2, rest=0))
        for b in long['blocks'][:2]:
            b['items'][0]['warmUpSet'] = True
        long['blocks'][0]['items'][1]['lastSet'] = 'burnout'
        self.assertGreater(estimate_minutes(long, paced), 60)
        fitted = rules.fit_length(long, chosen, paced)
        self.assertIsNotNone(fitted)
        self.assertTrue(45 <= estimate_minutes(fitted, paced) <= 60, estimate_minutes(fitted, paced))
        kept = [[i['movementId'] for i in b['items']] for b in fitted['blocks']]
        self.assertEqual(kept[0], ['press', 'fly'])                                  # the first block stays
        self.assertLess(sum(len(k) for k in kept), 9)
        for b in fitted['blocks']:
            if any(i.get('warmUpSet') for i in b['items']):
                self.assertGreaterEqual(b['rounds'], 4)                              # 1 warm-up + 3 working
        self.assertEqual(len(long['blocks']), 5)                                     # the original is unchanged
        # optional core finisher movements go before main ones when that is enough
        # 3 warm-up blocks held at 4 rounds (20 sets) + a finisher of 2: 22 sets even at its 1 round, 62 minutes
        over = moded(block(['press', 'fly'], rounds=4, rest=0), block(['pushdown', 'overhead'], rounds=4, rest=0),
                     block(['bench'], rounds=4, rest=0), block(['crunch', 'twist'], rounds=2, rest=0))
        for b in over['blocks'][:3]:
            b['items'][0]['warmUpSet'] = True
        self.assertGreater(estimate_minutes(over, paced), 60)
        trimmed = rules.fit_length(over, chosen, paced)
        left = [i['movementId'] for b in trimmed['blocks'] for i in b['items']]
        self.assertEqual(left[:5], ['press', 'fly', 'pushdown', 'overhead', 'bench'])
        self.assertLess(len(left), 7)
        self.assertTrue(45 <= estimate_minutes(trimmed, paced) <= 60, estimate_minutes(trimmed, paced))
        # a check that refuses every trimmed plan leaves nothing to use
        self.assertIsNone(rules.fit_length(over, chosen, paced, check=lambda p: False))
        # rounds alone can do it: no block is dropped, and the gap is measured at the person's pace
        close = moded(block(['press', 'fly'], rounds=4, rest=0), block(['pushdown', 'overhead'], rounds=4, rest=0),
                      block(['bench'], rounds=4, rest=0))
        close['blocks'][0]['items'][0]['warmUpSet'] = True
        refit = rules.fit_length(close, chosen, paced)
        self.assertEqual(len(refit['blocks']), 3)
        self.assertTrue(45 <= estimate_minutes(refit, paced) <= 60, estimate_minutes(refit, paced))
        self.assertEqual(refit['blocks'][0]['rounds'], 4)

    def test_trimming_keeps_leads_and_warm_ups(self):
        p = moded(block(['press', 'fly', 'raise'], rounds=4), block(['pushdown', 'overhead'], rounds=4))
        p['blocks'][0]['items'][1]['warmUpSet'] = True
        shapes = [[[i['movementId'] for i in b['items']] for b in t['blocks']] for t in rules._removals(p)]
        self.assertEqual(shapes, [[['press', 'fly', 'raise'], ['pushdown']],          # overhead out
                                  [['press', 'fly', 'raise']],                         # the second block out
                                  [['press', 'fly'], ['pushdown', 'overhead']]])        # raise out; never press, fly

    def test_mode_fields_without_modes_are_refused(self):
        r = plan_rules('muscle', day=PUSH)
        p = plan(block(['press', 'fly'], rounds=4))
        p['blocks'][0]['items'][0]['warmUpSet'] = True
        codes = [code for code, _ in self.problems(p, r)]
        self.assertIn('load_field', codes)

    def test_sent_plan(self):
        p = moded(block(['press', 'fly'], rounds=4, rest=0), block(['raise'], rounds=3, rest=0))
        p['blocks'][0]['items'][0].update(warmUpSet=True, spotter=True)
        p['blocks'][1]['items'][0].update(lastSet='burnout')
        r = mode_rules()
        sent = rules.server_plan(p, r)
        self.assertEqual(sent['blocks'][0]['items'], [
            {'movementId': 'press', 'reps': 10, 'restSec': 0, 'warmUpSet': True, 'spotter': True},
            {'movementId': 'fly', 'reps': 10, 'restSec': 0}])
        self.assertEqual(sent['blocks'][1]['items'][0]['lastSet'], 'burnout')
        self.assertNotIn('durationSec', sent)
        plain = rules.server_plan(p, plan_rules('muscle', day=PUSH))
        self.assertEqual(plain['blocks'][0]['items'][0], {'movementId': 'press', 'reps': 10, 'restSec': 0})
        self.assertEqual(rules.server_plan(p), plain)
        # send_duration: the runner's pace (11 sets of 150 + 2 x 10 s = 1870 s -> 1860), inside the server's range
        paced = mode_rules(send_duration=True, set_seconds=150, rep_seconds=2)
        self.assertEqual(rules.server_plan(p, paced)['durationSec'], 1860)
        slow = mode_rules(send_duration=True, set_seconds=300, rep_seconds=10)       # clamped to 240 s + 4 s/rep
        self.assertEqual(rules.server_plan(p, slow)['durationSec'], int(round(11 * 280 / 60.0)) * 60)
        shape = rules.plan_shape(p, r)
        self.assertEqual({k: shape[k] for k in ('warmUpSets', 'burnouts', 'dropSets', 'modeMovements')},
                         {'warmUpSets': 1, 'burnouts': 1, 'dropSets': 0, 'modeMovements': 1})


GOOD = [([M['A'], M['B']], 3, 10, 60), ([M['G']], 3, 10, 60)]                 # 9 sets, about 17 minutes


def plan_with_modes(blocks, modes):
    """A scripted plan: blocks = [(ids, rounds, reps, rest)]; modes = {(block, item): fields}, the rest all off."""
    def step(body):
        out = {'title': 'Synthetic plan', 'description': 'A balanced synthetic session.', 'blocks': []}
        for b, (ids, rounds, reps, rest) in enumerate(blocks):
            out['blocks'].append({'rounds': rounds, 'restSec': rest, 'items': [
                dict(NONE, movementId=m, reps=reps, restSec=rest, **modes.get((b, i), {})) for i, m in enumerate(ids)]})
        return 200, fm.completion({'role': 'assistant', 'content': json.dumps(out)}, 'stop', body), {}, 0
    return step


class RunnerEndToEnd(DailyBase):
    """The runner, the real MCP server as a child process, a synthetic model and a synthetic companion."""

    def setUp(self):
        super().setUp()
        self.companion.use_settings('same', goal='muscle', minutes=(10, 20))

    def plan_request(self):
        return [c for c in self.model.chats() if 'response_format' in c][-1]

    def test_modes_reach_the_trainer(self):
        self.companion.features = ['modes', 'durationSec']
        self.companion.use_settings('same', goal='muscle', minutes=(15, 30))
        warm = [(ids, 4, reps, rest) for ids, _, reps, rest in GOOD]    # a warm-up + 3 working sets: 12 sets, 23 min
        self.model.script = [fm.text('A short note.'),
                             plan_with_modes(warm, {(0, 0): {'warmUpSet': True}, (0, 1): {'lastSet': 'burnout'},
                                                    (1, 0): {'warmUpSet': True, 'spotter': True}})]
        run = self.run_daily(data=self.settings_data(policy={'modes': True, 'send_duration': True}))
        self.assertEqual(run.code, 0, run.err)
        record = self.runs()[-1]
        self.assertEqual(record['outcome'], 'created')
        self.assertEqual((record['plan']['warmUpSets'], record['plan']['burnouts']), (2, 1))
        request = self.plan_request()
        self.assertIn('warmUpSet true makes', request['messages'][0]['content'])
        item = request['response_format']['json_schema']['schema']['properties']['blocks']['items']
        item = (item.get('anyOf') or [item])[0]['properties']['items']['items']
        self.assertIn('lastSet', item['required'])
        saved = [r['body'] for r in self.writes()][0]
        self.assertEqual(saved['blocks'][0]['items'][0].get('warmUpSet'), True)
        self.assertEqual(saved['blocks'][0]['items'][1].get('lastSet'), 'burnout')
        self.assertNotIn('lastSet', saved['blocks'][0]['items'][0])
        self.assertEqual(saved['blocks'][1]['items'][0].get('spotter'), True)
        self.assertEqual(saved['durationSec'] % 60, 0)

    def test_an_older_companion_plans_without_modes(self):
        self.model.script = [fm.text('A short note.'), fm.plan_from(GOOD)]
        run = self.run_daily(data=self.settings_data(policy={'modes': True}))
        self.assertEqual(run.code, 0, run.err)
        record = self.runs()[-1]
        self.assertEqual(record['outcome'], 'created')
        self.assertTrue(any('planned without modes' in n for n in record['notes']), record['notes'])
        item = self.plan_request()['response_format']['json_schema']['schema']['properties']['blocks']['items']
        item = (item.get('anyOf') or [item])[0]['properties']['items']['items']
        self.assertEqual(item['required'], ['movementId', 'reps', 'restSec'])
        saved = [r['body'] for r in self.writes()][0]
        self.assertFalse(any(k in i for b in saved['blocks'] for i in b['items'] for k in plans.MODE_KEYS))
        self.assertNotIn('durationSec', saved)


if __name__ == '__main__':
    unittest.main()
