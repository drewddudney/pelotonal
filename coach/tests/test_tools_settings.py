"""Companion 2.1 features through the tools: arm positions, the Daily Lift settings and the block setup rule."""
import unittest

from tests import support  # noqa: F401  (puts the package on sys.path)
from tests.fakes import M, SYNTHETIC_TOKEN, FakeCompanion
from tests.support import Harness
from workout_mcp import setups


def block(*ids, rounds=2):
    return {'rounds': rounds, 'items': [{'movementId': m, 'reps': 10} for m in ids]}


def plan(*blocks):
    return {'title': 'Setup plan', 'blocks': list(blocks)}


MIXED = plan(block(M['A'], M['G']))                         # Accessory 1 (middle) with Accessory Bar (low)
SPLIT = plan(block(M['A'], M['B']), block(M['G']))          # one setup per block


class Base(unittest.TestCase):
    block_setup = 'same'

    def setUp(self):
        self.fake = FakeCompanion('v2', token=SYNTHETIC_TOKEN).use_settings(self.block_setup).start()
        self.fake.open_workout['alpha'] = False
        self.h = Harness(self.fake, token=True, default_profile='alpha')

    def tearDown(self):
        self.fake.close()


class ArmFields(Base):
    def test_find_movements(self):
        found = {m['movementId']: m for m in self.h.call('find_movements', {'doneByProfile': True})['movements']}
        self.assertEqual((found[M['A']]['armHeight'], found[M['A']]['armAngle']), ('middle', 'middle'))
        self.assertEqual((found[M['G']]['armHeight'], found[M['G']]['armAngle']), ('low', 'low'))
        self.assertEqual((found[M['D']]['armHeight'], found[M['D']]['armAngle']), (None, None))   # off the machine
        catalog = self.h.call('find_movements', {'query': 'Movement'})['movements']
        self.assertTrue(all('armHeight' in m and 'armAngle' in m for m in catalog))

    def test_history_and_workout(self):
        history = self.h.call('get_movement_history', {'movementId': M['A']})
        self.assertEqual((history['armHeight'], history['armAngle']), ('middle', 'middle'))
        listed = self.h.call('list_workouts', {'days': 30})['workouts'][0]['activityId']
        workout = self.h.call('get_workout', {'activityId': listed})
        moves = {m['movementId']: m for m in workout['movements']}
        self.assertEqual((moves[M['G']]['armHeight'], moves[M['G']]['armAngle']), ('low', 'low'))

    def test_older_companion_has_no_arm_fields(self):
        self.fake.arms = {}
        self.h = Harness(self.fake, token=True, default_profile='alpha')
        found = self.h.call('find_movements', {'doneByProfile': True})['movements']
        self.assertFalse(any('armHeight' in m for m in found))
        self.assertNotIn('armHeight', self.h.call('get_movement_history', {'movementId': M['A']}))


class SettingsTool(Base):
    def test_passthrough(self):
        out = self.h.call('get_daily_lift_settings')
        self.assertEqual(out['profile'], 'alpha')
        self.assertEqual(out['effective']['blockSetup'], 'same')
        self.assertEqual(out['effective']['goal'], 'muscle')
        self.assertEqual(out['settings']['length'], {'source': 'custom', 'minMinutes': 30, 'maxMinutes': 45})
        self.assertIsNone(out['updatedAt'])
        dated = self.h.call('get_daily_lift_settings', {'profile': 'beta', 'date': out['effective']['date']})
        self.assertEqual(dated['profile'], 'beta')
        paths = [r['path'] for r in self.fake.requests if r['path'].endswith('/daily-lift/settings')]
        self.assertEqual(paths, ['/v1/profiles/alpha/daily-lift/settings', '/v1/profiles/beta/daily-lift/settings'])

    def test_cached_for_a_minute(self):
        self.h.call('get_daily_lift_settings')
        self.h.call('get_daily_lift_settings')
        self.assertEqual(self.fake.count('/v1/profiles/alpha/daily-lift/settings'), 1)

    def test_older_companion_says_not_available(self):
        self.fake.settings = None
        message = self.h.call('get_daily_lift_settings', {}, expect_error=True)
        self.assertIn('not available on this server', message)

    def test_tool_is_read_only(self):
        tools = {name: tool.definition() for name, tool in self.h.core.by_name.items()}
        self.assertTrue(tools['get_daily_lift_settings']['annotations']['readOnlyHint'])
        self.assertFalse([name for name in tools if 'settings' in name and name != 'get_daily_lift_settings'])


class SameRule(Base):
    def test_validate_reports_mixed_blocks(self):
        out = self.h.call('validate_daily_lift_plan', {'plan': MIXED})
        self.assertFalse(out['ok'])
        self.assertEqual(len(out['errors']), 1)
        self.assertTrue(out['errors'][0].startswith('blocks[0]: block setup "same" means one gear and arm position '
                                                    'per block, but this block mixes Movement A (Accessory 1, arm '
                                                    'height middle, arm angle middle); Movement G (Accessory Bar, '
                                                    'arm height low, arm angle low)'))
        self.assertFalse(out['serverChecked'])            # found here, so the companion was not asked
        self.assertEqual(out['blockSetup'], 'same')
        self.assertEqual(out['blockSetups'], [{'accessory': 'Accessory 1', 'armHeight': 'middle', 'armAngle': 'middle',
                                               'block': 0, 'mixed': True}])
        self.assertEqual((out['setupChanges']['gearSwaps'], out['setupChanges']['armMoves']), (3, 3))

    def test_validate_passes_one_setup_per_block(self):
        out = self.h.call('validate_daily_lift_plan', {'plan': SPLIT})
        self.assertTrue(out['ok'], out['errors'])
        self.assertTrue(out['serverChecked'])
        self.assertEqual([b['mixed'] for b in out['blockSetups']], [False, False])
        self.assertEqual(out['setupChanges'], {'workingSets': 6, 'gearSwaps': 0, 'armMoves': 0, 'blocksMixingGear': 0,
                                               'blocksMixingArms': 0, 'blockChanges': 1})

    def test_create_refuses_mixed_blocks_before_writing(self):
        message = self.h.call('create_daily_lift', {'plan': MIXED}, expect_error=True)
        self.assertIn('Fix these problems', message)
        self.assertIn('block setup "same"', message)
        self.assertEqual([r for r in self.fake.requests if r['method'] == 'POST'
                          and not r['path'].endswith('/validate')], [])
        self.assertEqual(self.h.call('create_daily_lift', {'plan': SPLIT})['result'], 'created')

    def test_unknown_arm_position_must_be_alone(self):
        self.fake.arms[M['B']] = (None, None)
        self.h = Harness(self.fake, token=True, default_profile='alpha')
        out = self.h.call('validate_daily_lift_plan', {'plan': SPLIT})
        self.assertIn('Movement B has no arm position in the catalog, so it must be alone in a block', out['errors'][0])

    def test_settings_unreadable_leaves_the_rule_to_the_companion(self):
        self.fake.fail['/v1/profiles/alpha/daily-lift/settings'] = (503, {'error': 'Backend: unavailable'})
        out = self.h.call('validate_daily_lift_plan', {'plan': MIXED})
        self.assertIsNone(out['blockSetup'])
        self.assertFalse(out['ok'])                        # the companion's own check still refuses it
        self.assertTrue(out['serverChecked'])
        self.assertTrue(out['errors'][0].startswith('companion: blocks[0]: block setup "same"'))


class SameGearRule(Base):
    block_setup = 'same_gear'

    def test_arm_moves_allowed_gear_swaps_not(self):
        self.fake.arms[M['B']] = ('High', 'High')
        self.h = Harness(self.fake, token=True, default_profile='alpha')
        self.assertTrue(self.h.call('validate_daily_lift_plan', {'plan': plan(block(M['A'], M['B']))})['ok'])
        out = self.h.call('validate_daily_lift_plan', {'plan': MIXED})
        self.assertEqual(out['errors'], ['blocks[0]: block setup "same_gear" means one gear per block, but this block '
                                         'mixes Movement A (Accessory 1); Movement G (Accessory Bar); split it into '
                                         'blocks of one setup each'])


class AnyRule(Base):
    block_setup = 'any'

    def test_no_rule(self):
        out = self.h.call('validate_daily_lift_plan', {'plan': MIXED})
        self.assertTrue(out['ok'], out['errors'])
        self.assertEqual(out['blockSetup'], 'any')
        self.assertTrue(out['blockSetups'][0]['mixed'])


class SetupModule(unittest.TestCase):
    CATALOG = {'a': {'name': 'A', 'accessory': 'Handles', 'armHeight': 'middle', 'armAngle': 'middle'},
               'b': {'name': 'B', 'accessory': 'Handles', 'armHeight': 'low', 'armAngle': 'low'},
               'c': {'name': 'C', 'accessory': 'Rope', 'armHeight': 'low', 'armAngle': 'low'}}

    def test_changes_follow_the_set_order(self):
        both = {'blocks': [{'rounds': 3, 'items': [{'movementId': 'a'}, {'movementId': 'c'}]},
                           {'rounds': 2, 'items': [{'movementId': 'b'}]}]}
        self.assertEqual(setups.changes(both, self.CATALOG), {
            'workingSets': 8, 'gearSwaps': 5, 'armMoves': 5, 'blocksMixingGear': 1, 'blocksMixingArms': 1,
            'blockChanges': 1})
        self.assertEqual(setups.changes({'blocks': []}, self.CATALOG)['workingSets'], 0)

    def test_values(self):
        self.assertEqual(setups.arm_value(' High '), 'high')
        self.assertIsNone(setups.arm_value('Floor'))
        self.assertFalse(setups.catalog_has_arms({'x': {'accessory': 'Rope'}}))
        self.assertTrue(setups.catalog_has_arms(self.CATALOG))


if __name__ == '__main__':
    unittest.main()
