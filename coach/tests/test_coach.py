"""Reading chat requests for a workout and holding the design to them (coach.py)."""
import json
import unittest

from workout_mcp import coach


class Quiet:
    def info(self, *_):
        pass


class Model:
    """A service whose model gives `answer` (a dict), or is offline when answer is None."""
    def __init__(self, answer=None):
        self.answer, self.log, self.asked = answer, Quiet(), []

    def ask(self, messages, max_tokens, schema=None):
        self.asked.append(messages)
        if self.answer is None:
            raise RuntimeError('offline')
        return json.dumps(self.answer)


def said(intent, areas, remove=(), add=(), drop=()):
    return {'intent': intent, 'areas': [{'area': a, 'amount': n} for a, n in areas], 'remove_areas': list(remove),
            'add_moves': list(add), 'remove_moves': list(drop)}


LEGS = {'title': 'Leg day', 'areas': [['legs', 'main']], 'exercises': ['Squat', 'RDL']}
LEGS_CORE = dict(LEGS, areas=[['legs', 'main'], ['core', 'some']])


class Reading(unittest.TestCase):
    def test_areas_in_the_text(self):
        self.assertEqual(coach.mentioned('Give me a custom workout of leg day with some core work inside of it too.'),
                         (['legs', 'core'], []))
        self.assertEqual(coach.mentioned('I want ab work too'), (['core'], []))
        self.assertEqual(coach.mentioned('no legs, just abs'), (['core'], ['legs']))
        self.assertEqual(coach.mentioned('put back the lunges')[0], [])
        self.assertEqual(coach.mentioned('add pull ups and push-ups')[0], [])

    def test_his_requests_without_the_model(self):
        got = coach.understand(Model(), 'Give me a custom workout for tonal with leg day and core work')
        self.assertEqual((got['intent'], got['areas']), ('new', [['legs', 'main'], ['core', 'some']]))
        got = coach.understand(Model(), 'I want some abs in there too', LEGS)
        self.assertEqual((got['intent'], got['areas']), ('change', [['legs', 'main'], ['core', 'some']]))
        got = coach.understand(Model(), 'I want ab work too', LEGS_CORE)
        self.assertEqual((got['intent'], got['more']), ('change', ['core']))
        got = coach.understand(Model(), 'I want legs and core', LEGS)
        self.assertEqual(got['areas'], [['legs', 'main'], ['core', 'some']])

    def test_the_text_wins_over_the_model(self):
        # the model forgot the core
        got = coach.understand(Model(said('new', [('legs', 'main')])), 'leg day with some core work')
        self.assertEqual(got['areas'], [['legs', 'main'], ['core', 'some']])
        # ... took a request for a remark
        got = coach.understand(Model(said('other', [])), 'I want legs and core', LEGS)
        self.assertEqual(got['intent'], 'new')
        # ... or added areas nobody named
        got = coach.understand(Model(said('change', [('push', 'main'), ('pull', 'some'), ('legs', 'some'),
                                                     ('biceps', 'some')])), 'with some abs and biceps and calves too',
                               dict(LEGS, areas=[['push', 'main']]))
        self.assertEqual(sorted(a for a, _ in got['areas']), ['biceps', 'calves', 'core', 'push'])

    def test_changes_keep_the_workout(self):
        got = coach.understand(Model(said('change', [('core', 'some')])), 'abs too', LEGS)
        self.assertEqual(got['areas'], [['legs', 'main'], ['core', 'some']])
        got = coach.understand(Model(said('new', [('calves', 'main')])), 'and calves', LEGS)
        self.assertEqual((got['intent'], got['areas']), ('change', [['legs', 'main'], ['calves', 'some']]))
        got = coach.understand(Model(said('change', [('legs', 'main')])), 'less core', LEGS_CORE)
        self.assertEqual((got['less'], [a for a, _ in got['areas']]), (['core'], ['legs', 'core']))
        got = coach.understand(Model(said('change', [], drop=['lunges'])), 'put back the lunges',
                               dict(LEGS, avoid=['lunges']))
        self.assertEqual((got['add_moves'], got['remove_moves']), (['lunges'], []))

    def test_saving_and_lists(self):
        got = coach.understand(Model(said('other', [])), 'can you save it for later?', LEGS)
        self.assertEqual(got['intent'], 'save')
        got = coach.understand(Model(said('save', [])), 'did you save it?', LEGS)
        self.assertEqual(got['intent'], 'other')
        got = coach.understand(Model(said('new', [('glutes', 'main')], add=['squats', 'hip thrusts', 'crunches'])),
                               'Custom workout: squats, hip thrusts and crunches')
        self.assertTrue(got['only'])
        self.assertEqual(got['areas'], [])
        self.assertEqual(coach.understand(Model(), 'a custom workout with 3 leg exercises and 2 core exercises')['counts'],
                         {'legs': 3, 'core': 2})
        self.assertFalse(coach.movement_words('core work'))
        self.assertFalse(coach.movement_words('calves too'))
        self.assertTrue(coach.movement_words('lateral raises'))

    def test_areas(self):
        self.assertEqual(coach.tidy([['push', 'main'], ['chest', 'main'], ['core', 'main']]),
                         [['push', 'main'], ['chest', 'some'], ['core', 'some']])
        self.assertEqual(coach.title([['legs', 'main'], ['core', 'some']]), 'Legs + core')
        self.assertEqual(coach.quotas([['legs', 'main'], ['core', 'some']], 8), {'legs': 6, 'core': 2})
        self.assertEqual(coach.quotas([['legs', 'main'], ['core', 'some']], 8, {'core': 1}), {'legs': 5, 'core': 3})
        self.assertEqual(coach.quotas([['legs', 'main'], ['core', 'some']], 6, None, {'legs': 3, 'core': 3}),
                         {'legs': 3, 'core': 3})


def item(name):
    return (name, name.lower(), 'tonal')


LEG_MOVES = [item(n) for n in ('Back Squat', 'RDL', 'Hip Thrust', 'Split Squat', 'Lateral Lunge', 'Leg Extension',
                               'Hamstring Curl', 'Calf Raise', 'Step Up')]
CORE_MOVES = [item(n) for n in ('Dead Bug', 'Pallof Press', 'Cable Crunch', 'Rotational Chop')]


class Designing(unittest.TestCase):
    areas = [['legs', 'main'], ['core', 'some']]
    menu = {'legs': LEG_MOVES, 'core': CORE_MOVES}

    def test_every_area_even_when_the_model_skips_one(self):
        model = Model({'order': list(range(8))})            # legs only
        chosen = coach.pick(model, self.areas, self.menu, 8, 'leg day with core')
        self.assertEqual(sum(i in CORE_MOVES for i in chosen), 2)
        self.assertEqual(len(chosen), 8)
        self.assertEqual(chosen[-2:], [i for i in chosen if i in CORE_MOVES])      # core last
        self.assertEqual(coach.missing(self.areas, chosen, self.menu), [])

    def test_a_change_keeps_the_rest(self):
        keep = LEG_MOVES[:6]
        chosen = coach.pick(Model(), self.areas, self.menu, 6, 'abs too', keep=keep)
        self.assertEqual([i for i in chosen if i in LEG_MOVES], keep[:4])
        self.assertEqual(len([i for i in chosen if i in CORE_MOVES]), 2)

    def test_a_new_one_is_not_the_last_one(self):
        shown = {i[0] for i in LEG_MOVES[:5]}
        chosen = coach.pick(Model(), [['legs', 'main']], {'legs': LEG_MOVES}, 4, 'legs', shown=shown)
        self.assertFalse(shown & {i[0] for i in chosen})

    def test_named_exercises_stay(self):
        chosen = coach.pick(Model(), self.areas, self.menu, 4, 'with step ups', must=[LEG_MOVES[-1]])
        self.assertIn(LEG_MOVES[-1], chosen)
        self.assertTrue(any(i in CORE_MOVES for i in chosen))

    def test_saying_what_changed(self):
        self.assertEqual(coach.say(self.areas, ['A', 'B'], ['A', 'C'], True), 'Added C. Took out B.')
        self.assertEqual(coach.say(self.areas, [], ['A'], False), 'Built a new workout with legs and core.')


if __name__ == '__main__':
    unittest.main()
