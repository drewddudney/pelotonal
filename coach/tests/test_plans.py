"""Daily Lift plan rules: no loads or modes, ranges, familiar movements, normalisation and the duration estimate."""
import unittest

from tests import support  # noqa: F401
from tests.fakes import CATALOG, M, PLACEHOLDER, STATS
from workout_mcp import plans

CAT = {mid: dict(info, id=mid, generic=mid == PLACEHOLDER) for mid, info in CATALOG.items()}
HISTORY = {mid: {'movementId': mid, 'totalSets': s, 'latest1RMLb': latest, 'best1RMLb': best}
           for mid, (s, latest, best, _) in STATS['alpha'].items()}


def item(letter='A', **fields):
    out = {'movementId': M[letter] if len(letter) == 1 else letter}
    out.update(fields or {'reps': 10})
    return out


def plan(*items, **block):
    return {'title': 'Plan', 'blocks': [dict(block, items=list(items) or [item()])]}


def check(raw, familiar_only=True, history=HISTORY):
    return plans.check_plan(raw, CAT, history, familiar_only)


class Plans(unittest.TestCase):
    def errors(self, raw, **kw):
        report = check(raw, **kw)
        self.assertFalse(report['ok'])
        self.assertIsNone(report['plan'])
        return ' | '.join(report['errors'])

    def test_normalised_plan_and_estimate(self):
        raw = {'title': '  Upper day  ', 'description': 'Line one\r\nLine two', 'blocks': [
            {'items': [item('A', reps=10), item('G', reps=8, restSec=60)]},
            {'rounds': 2, 'restSec': 0, 'items': [item('B', seconds=40)]}]}
        report = check(raw)
        self.assertTrue(report['ok'], report['errors'])
        self.assertEqual(report['plan'], {'title': 'Upper day', 'description': 'Line one\nLine two', 'blocks': [
            {'rounds': 1, 'restSec': 30, 'items': [{'movementId': M['A'], 'reps': 10, 'restSec': 30},
                                                   {'movementId': M['G'], 'reps': 8, 'restSec': 60}]},
            {'rounds': 2, 'restSec': 0, 'items': [{'movementId': M['B'], 'seconds': 40, 'restSec': 0}]}]})
        # (20 + 40) + 30 + (20 + 32) + 60 + 2 x (20 + 40) = 322 s; no rest after the very last movement
        self.assertEqual(report["estimatedSec"], 322)
        self.assertEqual((report['workingSets'], report['blockCount']), (4, 2))
        self.assertEqual([m['familiar'] for m in report['movements']], [True, True, True])

    def test_no_loads_or_modes_anywhere(self):
        raw = {'title': 'T', 'weightPercentage': 80, 'blocks': [
            {'items': [item('A', reps=10, weightLb=50, eccentric=True)], 'mode': 'chains', 'progressive': True}]}
        text = self.errors(raw)
        for key in ('weightPercentage', 'weightLb', 'mode', 'progressive'):
            self.assertIn('"%s" is not allowed; plans never set weights' % key, text)
        # a mode field of companion 2.2: refused here (no features), and named as such
        self.assertIn('"eccentric" needs a companion API that takes it in Daily Lift plans', text)
        self.assertIn('"Eccentric" is not allowed', self.errors(plan(item('A', reps=10, Eccentric=True))))
        self.assertIn('unknown field "note"', self.errors(plan(item('A', reps=5, note='x'))))

    def test_ranges(self):
        cases = [(plan(item('A', reps=0)), 'reps must be a whole number from 1 to 30'),
                 (plan(item('A', reps=31)), 'reps must be a whole number from 1 to 30'),
                 (plan(item('A', seconds=9)), 'seconds must be a whole number from 10 to 120'),
                 (plan(item('A', reps=5, seconds=30)), 'exactly one of reps'),
                 (plan(item('A', restSec=20)), 'exactly one of reps'),
                 (plan(item('A', reps=5, restSec=181)), 'restSec must be a whole number from 0 to 180'),
                 (plan(item('A', reps=True)), 'reps must be a whole number'),
                 (plan(item(), rounds=6), 'rounds must be a whole number from 1 to 5'),
                 (plan(item(), rounds=0), 'rounds must be a whole number from 1 to 5'),
                 ({'title': 'T', 'blocks': []}, 'blocks must be a list of 1 to 8 blocks'),
                 ({'title': 'T', 'blocks': [{'items': [item()]}] * 9}, 'blocks must be a list of 1 to 8'),
                 ({'title': 'T', 'blocks': [{'items': []}]}, 'needs a list of 1 to 12 items'),
                 ({'title': 'T', 'blocks': [{'items': [item()] * 13}]}, 'needs a list of 1 to 12 items'),
                 ({'title': 'T', 'blocks': [{'rounds': 5, 'items': [item()] * 12}] * 2}, '120 working sets'),
                 ('not a plan', 'the plan must be an object')]
        for raw, expected in cases:
            self.assertIn(expected, self.errors(raw), raw)
        self.assertTrue(check(plan(item('A', reps=10.0)))['ok'])
        self.assertEqual(check({'title': 'T', 'blocks': [{'rounds': 5, 'items': [item()] * 12}]})['workingSets'], 60)

    def test_text_rules(self):
        cases = [({'blocks': plan()['blocks']}, 'title is required'),
                 (dict(plan(), title='x' * 61), 'title has 61 characters'),
                 (dict(plan(), title='two\nlines'), 'one line of plain text'),
                 (dict(plan(), title='see https://example.org'), 'must not contain links'),
                 (dict(plan(), title='visit example.com today'), 'must not contain links'),
                 (dict(plan(), description='d' * 301), 'description has 301 characters'),
                 (dict(plan(), description='go to www.example.org'), 'description must not contain links'),
                 (dict(plan(), description='bell\x07'), 'description must be plain text'),
                 (dict(plan(), title='zero​width'), 'one line of plain text'),
                 (dict(plan(), title='line\u2028separator'), 'one line of plain text'),
                 (dict(plan(), description='paragraph\u2029separator'), 'description must be plain text'),
                 (dict(plan(), title='open javascript:alert(1)'), 'must not contain links'),
                 (dict(plan(), title='data:text/html,x'), 'must not contain links'),
                 (dict(plan(), description='write mailto:someone'), 'must not contain links'),
                 (dict(plan(), description='call tel:+15550100'), 'must not contain links')]
        for raw, expected in cases:
            self.assertIn(expected, self.errors(raw), raw)
        for fine in ('Training data: three sessions', 'Pace 3:30 per round', 'Push:Pull'):
            self.assertTrue(check(dict(plan(), title=fine, description=fine))['ok'], fine)

    def test_movement_rules(self):
        self.assertIn('placeholder', self.errors(plan(item(PLACEHOLDER, reps=5))))
        self.assertIn('not in the movement catalog', self.errors(plan(item('not-a-movement', reps=5))))
        self.assertIn('needs a movementId', self.errors(plan({'reps': 5})))
        self.assertIn('Movement E has no recorded weight', self.errors(plan(item('E'))))
        self.assertIn('Movement F has no recorded weight', self.errors(plan(item('F'))))
        self.assertIn('Movement D cannot be planned', self.errors(plan(item('D'))))
        self.assertIn('Movement C cannot be planned', self.errors(plan(item('C', seconds=30))))
        self.assertIn('history could not be read', self.errors(plan(item()), history=None))

    def test_without_familiar_policy(self):
        """familiar_only=False drops only the recorded-weight rule; on the machine with rep counting stays."""
        self.assertTrue(check(plan(item('E'), item('F', seconds=30)), familiar_only=False)['ok'])
        self.assertIn('Movement D cannot be planned', self.errors(plan(item('D')), familiar_only=False))
        self.assertIn('Movement C cannot be planned', self.errors(plan(item('C', seconds=30)), familiar_only=False))
        self.assertIn('Movement C cannot be planned', self.errors(plan(item('C', reps=8)), familiar_only=False))
        self.assertIn('placeholder', self.errors(plan(item(PLACEHOLDER, reps=5)), familiar_only=False))
        report = check(plan(item('A')), familiar_only=False, history=None)
        self.assertTrue(report['ok'])
        self.assertIsNone(report['movements'][0]['familiar'])

    def test_long_plan_warning_and_error_cap(self):
        long_plan = {'title': 'Long', 'blocks': [{'rounds': 5, 'restSec': 180,
                                                  'items': [item('A', reps=30)] * 12}]}
        report = check(long_plan)
        self.assertTrue(report['ok'])
        self.assertIn('minutes', report['warnings'][0])
        many = {'title': 'T', 'blocks': [{'items': [item('A', reps=99)] * 12}] * 3}
        errors = check(many)['errors']
        self.assertEqual(len(errors), plans.MAX_ERRORS + 1)
        self.assertEqual(errors[-1], '(more problems not shown)')


if __name__ == '__main__':
    unittest.main()
