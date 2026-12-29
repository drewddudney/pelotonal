"""Variety of planned workouts (variety.py)."""
import datetime as dt
import unittest

from workout_mcp import daily, gym_day, variety
from workout_mcp import daily_policy as rules

from tests.test_daily_settings_parts import TODAY, plan_rules, row

PUSH = {'type': 'push', 'label': 'Push', 'muscleGroups': ['Chest', 'Shoulders', 'Triceps'], 'reason': ''}
HANDLES, BAR, ROPE = ('Handles', 'low', 'low'), ('StraightBar', 'low', 'low'), ('Rope', 'high', 'high')


def move(name, group, setup, days_ago, sets=60):
    return dict(row(name.lower().replace(' ', '-'), [group], *setup, days_ago=days_ago), name=name, totalSets=sets)


LAST = [move('Bench Press', 'Chest', HANDLES, 6, 300), move('Seated Overhead Press', 'Shoulders', HANDLES, 6, 140),
        move('Lateral Raise', 'Shoulders', HANDLES, 6, 100), move('Triceps Extension', 'Triceps', ROPE, 6, 170),
        move('Overhead Triceps Extension', 'Triceps', ROPE, 6, 80)]
OTHERS = [move('Alternating Bench Press', 'Chest', HANDLES, 25), move('Barbell Bench Press', 'Chest', BAR, 20, 300),
          move('Wide Grip Barbell Bench Press', 'Chest', BAR, 100), move('Incline Chest Fly', 'Chest', HANDLES, 120),
          move('Standing Incline Press', 'Shoulders', HANDLES, 30), move('Bench Chest Fly', 'Chest', HANDLES, 40),
          move('Standing Overhead Press', 'Shoulders', HANDLES, 110), move('Skull Crusher', 'Triceps', HANDLES, 20),
          move('Barbell Front Raise', 'Shoulders', BAR, 25), move('Barbell Skull Crusher', 'Triceps', BAR, 30),
          move('Shoulder Shrug', 'Shoulders', HANDLES, 60), move('Triceps Kickback', 'Triceps', HANDLES, 50),
          move('Single-Arm Triceps Extension', 'Triceps', ROPE, 70)]


def push(**changes):
    return plan_rules('muscle', 'same', PUSH, (45, 60), **changes)


def offer(found, r, prefer=()):
    pool, _ = rules.select_candidates(found, r, TODAY)
    return variety.shortlist(pool, r, prefer)


def block(*names, rounds=3):
    return {'rounds': rounds, 'restSec': 60, 'items': [
        {'movementId': n.lower().replace(' ', '-'), 'reps': 10, 'restSec': 60} for n in names]}


class Shortlist(unittest.TestCase):
    def test_the_last_workout_rests(self):
        chosen, notes, lines = offer(LAST + OTHERS, push())
        names = {c.name for c in chosen}
        self.assertFalse(names & {m['name'] for m in LAST} - {'Lateral Raise'})
        self.assertIn('Incline Chest Fly', names)                                # older than the former 90 days
        self.assertTrue(any('rest (' in n for n in notes))
        self.assertIn('upper chest 30', lines[1])

    def test_a_small_pool_still_gives_a_workout(self):
        chosen, notes, _ = offer(LAST, push())
        self.assertEqual({c.name for c in chosen}, {m['name'] for m in LAST})
        self.assertTrue(any('too few others' in n for n in notes))

    def test_what_the_person_asked_for_is_offered(self):
        chosen, _, _ = offer(LAST + OTHERS, push(), prefer=['seated overhead press'])
        self.assertIn('Seated Overhead Press', {c.name for c in chosen})

    def test_off_leaves_the_former_choice(self):
        r = push(variety=False)
        self.assertFalse(variety.on(r))
        chosen, _ = rules.select_candidates(LAST + OTHERS, r, TODAY)
        self.assertEqual(chosen[0].name, 'Bench Press')

    def test_parts(self):
        for name, group, part in (('Standing Incline Press', 'Shoulders', 'upper chest'),
                                  ('Decline Chest Fly', 'Chest', 'lower chest'),
                                  ('Barbell Straight Arm Pulldown', 'Back', 'lats, straight arm'),
                                  ('Standing Face Pull', 'Back', 'rear shoulders and upper back'),
                                  ('Hammer Curl', 'Biceps', 'biceps and forearms, hammer or reverse curl'),
                                  ('Standing Single-Leg Hamstring Curl', 'Hamstrings', 'hamstrings, curl'),
                                  ('Goblet Squat', 'Glutes', 'quads and glutes, squat'),
                                  ('Pull Through', 'Hamstrings', 'hamstrings, hinge')):
            self.assertEqual(variety.area(name, group)[1], part, name)


class Plans(unittest.TestCase):
    def setUp(self):
        self.r = push()
        self.chosen, _, _ = offer(LAST + OTHERS, self.r)
        self.schema = rules.plan_schema(self.chosen, self.r)

    def messages(self, *blocks):
        return ' '.join(m for _, m in variety.problems({'blocks': list(blocks)}, self.chosen, self.r))

    def test_problems(self):
        self.assertIn('in more than one block', self.messages(block('Skull Crusher', 'Shoulder Shrug'),
                                                              block('Skull Crusher', 'Bench Chest Fly')))
        self.assertIn('nothing for the triceps', self.messages(block('Shoulder Shrug', 'Bench Chest Fly')))

    def test_a_thin_plan_is_completed(self):
        plan = {'title': 'Press', 'description': '', 'blocks': [block('Skull Crusher', 'Incline Chest Fly'),
                                                                block('Skull Crusher', 'Shoulder Shrug')]}
        done = daily.Runner.mend(plan, self.chosen, self.r, self.schema)
        self.assertIsNotNone(done)
        self.assertEqual(rules.policy_problems(done, self.chosen, self.r, self.schema), [])
        ids = [i['movementId'] for b in done['blocks'] for i in b['items']]
        self.assertEqual(len(ids), len(set(ids)))
        self.assertLessEqual({'skull-crusher', 'incline-chest-fly', 'shoulder-shrug'}, set(ids))


class ChatAndGym(unittest.TestCase):
    def test_chat_options_put_recent_movements_last(self):
        stats = {'a': {'totalSets': 300, 'lastPerformed': (TODAY - dt.timedelta(days=3)).isoformat()},
                 'b': {'totalSets': 40, 'lastPerformed': (TODAY - dt.timedelta(days=50)).isoformat()}}
        out = variety.rotation([('A', 'a', 'tonal'), ('B', 'b', 'tonal')], lambda x: stats.get(x[1]), TODAY.isoformat())
        self.assertEqual([x[0] for x in out], ['B', 'A'])

    def test_gym_days_take_turns_and_saved_ones_stay(self):
        spec = {'focus': 'push', 'gear': 'dumbbells', 'avoid': [], 'prefer': []}
        self.assertEqual(gym_day.exercises(spec), gym_day.exercises(dict(spec, turn=0)))
        self.assertNotEqual(gym_day.exercises(spec)[:3], gym_day.exercises(dict(spec, turn=1))[:3])


if __name__ == '__main__':
    unittest.main()
