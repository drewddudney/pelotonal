"""Real HTTP routes, fake companion. Reuse the runner's planned workout for replacement tests."""

import contextlib

from tests.test_away import day
from unittest.mock import patch
from tests import fakes
from tests.test_service import ServiceBase
from workout_mcp import workout_cards as cards


class CardTests(ServiceBase):
    people = [{'key': 'alpha', 'name': 'Alex'}, {'key': 'beta', 'name': 'Sam'}]
    root = '/v1/profiles/alpha/'

    def post(self, text):
        status, answer, _ = self.http('POST', self.root + 'chat', {'cards': '1', 'text': text})
        self.assertEqual(status, 200, answer)
        return answer['reply']['workout']

    def add(self, card, status=200, key='alpha'):
        result, body, _ = self.http('POST', '/v1/profiles/' + key + '/today/add', {'id': card['id']})
        self.assertEqual(result, status, body)
        return body

    def test_review_edit_add(self):
        before = self.today_settled()['plan']
        count = len(self.writes())
        first = self.post('Make me a gym leg workout with a bench and dumbbells up to 25 pounds')
        self.assertEqual(self.today_settled()['plan'], before)
        second = self.post('Actually there are no dumbbells here')
        self.assertNotIn('dumbbell', str(second['plan']).lower())
        self.assertEqual(second['plan']['title'], 'Leg day')
        self.add(first, 409)
        self.add(second, 409, 'beta')
        self.assertEqual(self.add(second)['plan']['cardId'], second['id'])
        self.assertEqual(self.today_settled()['plan']['kind'], 'gym')
        self.assertEqual(len(self.writes()), count)

    def test_tonal_replacement_and_retry(self):
        with (
            patch.dict(fakes.CATALOG[fakes.M['A']], muscleGroups=['Quads']),
            patch.dict(fakes.CATALOG[fakes.M['B']], muscleGroups=['Hamstrings']),
        ):
            count = len(self.writes())
            card = self.post('Can you create my leg day today?')
            self.assertEqual(card['plan']['equipment'], 'Tonal')
            self.assertEqual(len(self.writes()), count)
            self.assertEqual(self.add(card)['plan']['title'], 'Leg day')
            self.add(card)
            self.assertEqual(len(self.writes()), count + 1)

    def customs(self):
        return [r for r in self.companion.requests if r['method'] == 'POST' and r['path'].endswith('/custom-workouts')]

    def say(self, text, version='2'):
        status, answer, _ = self.http('POST', self.root + 'chat', {'cards': version, 'text': text})
        self.assertEqual(status, 200, answer)
        return answer['reply']

    def test_custom_workout_leaves_today_alone(self):
        with patch.dict(fakes.CATALOG[fakes.M['A']], muscleGroups=['Quads']):
            before = self.today_settled()['plan']
            writes = len(self.writes())
            reply = self.say('Create a custom leg workout called Garage Legs')
            self.assertIn('workout', reply, reply['text'])
            card = reply['workout']
            self.assertTrue(card['custom'])
            self.assertEqual((card['plan']['title'], card['plan']['equipment']), ('Garage Legs', 'Tonal'))
            self.add(card, 409)                                     # never by way of Add to Today
            self.assertEqual(self.customs(), [])
            path = self.root + 'custom/add'
            status, done, _ = self.http('POST', path, {'id': card['id']})
            self.assertEqual((status, done['title']), (200, 'Garage Legs'))
            self.assertEqual(self.http('POST', path, {'id': card['id']})[1]['workoutId'], done['workoutId'])
            self.assertEqual(len(self.customs()), 1)                # a second tap saves nothing more
            self.assertEqual(self.http('POST', path, {'id': 'm_other'})[0], 409)
            self.assertEqual(len(self.writes()), writes)
            self.assertEqual(self.today_settled()['plan'], before)
            thread = self.http('GET', self.root + 'chat')[1]['messages']
            self.assertIn(done['workoutId'], [(m.get('workout') or {}).get('savedWorkoutId') for m in thread])

    def test_custom_by_words_for_the_older_app(self):
        with patch.dict(fakes.CATALOG[fakes.M['A']], muscleGroups=['Quads']):
            reply = self.say('Make me a leg workout that is not my daily', version='1')
            self.assertNotIn('workout', reply)
            self.assertIn('save it', reply['text'])
            self.assertIn('Saved', self.say('Save it', version='1')['text'])
            self.assertEqual(len(self.customs()), 1)
            self.assertIn('which workout', self.say('save it')['text'])
            self.assertNotIn('custom', self.say('Make me a leg day for today')['workout'])

    def test_custom_words(self):
        for words in ('Create a custom push workout', 'build me an extra workout for arms', 'make a pull workout for later',
                      "create a leg workout, don't change my daily lift"):
            self.assertTrue(cards.interpret(words, None, False).get('custom'), words)
            self.assertTrue(cards.interpret(words, None, True).get('custom'), words)
        today = {'focus': 'legs', 'gym': False, 'minutes': 60, 'avoid': []}
        self.assertNotIn('custom', cards.interpret('Make today a push day', today, False))
        self.assertNotIn('custom', cards.interpret('Make me a custom hotel gym workout', None, False))
        made = cards.interpret('Create a custom push workout tomorrow', today, False)
        self.assertEqual((made['focus'], made['custom']), ('push', True))
        self.assertTrue(cards.interpret('make it shorter', dict(made, minutes=60), False)['custom'])
        self.assertNotIn('custom', cards.interpret('make it my workout for today', dict(made, minutes=60), False))

    def test_legs_with_core_and_abs_too(self):
        # Said in a chat: "leg day with some core work" lost the core and "abs in there too" lost the legs.
        moves = {'A': (['Quads'], 'LOWER BODY'), 'B': (['Abs'], 'CORE'), 'C': (['Abs'], 'CORE'), 'D': (['Hamstrings'], 'LOWER BODY'),
                 'E': (['Glutes'], 'LOWER BODY'), 'F': (['Obliques'], 'CORE'), 'G': (['Chest'], 'UPPER BODY')}
        with contextlib.ExitStack() as stack:
            for letter, (groups, region) in moves.items():
                stack.enter_context(patch.dict(fakes.CATALOG[fakes.M[letter]], muscleGroups=groups, bodyRegion=region))

            def names(reply):
                return [i['name'] for b in reply['workout']['plan']['blocks'] for i in b['items']]
            first = self.say('Give me a custom workout of leg day with some core work inside of it too.')
            self.assertTrue(first['workout']['custom'])
            self.assertEqual(first['workout']['plan']['title'], 'Legs + core')
            self.assertTrue({'Movement B', 'Movement F'} & set(names(first)), names(first))
            self.assertTrue({'Movement A', 'Movement D', 'Movement E'} & set(names(first)), names(first))
            self.assertNotIn('Movement G', names(first))
            legs = [n for n in names(first) if n in ('Movement A', 'Movement D', 'Movement E')]
            more = self.say('I want some abs in there too')
            self.assertNotIn('matches the last workout', more['text'])
            if 'workout' in more:
                self.assertEqual(more['workout']['plan']['title'], 'Legs + core')
                self.assertTrue(set(legs[:1]) <= set(names(more)), (legs, names(more)))
            else:       # the fake history has one core movement, and it is in already
                self.assertEqual(more['text'], 'There are no other core moves you’ve done on Tonal to add, so the '
                                               'workout stays as it is.')
            other = self.say('make it a push workout instead')
            self.assertNotIn('Movement A', names(other) if 'workout' in other else [])
            self.assertIn('push', (other.get('workout') or {}).get('plan', {}).get('title', other['text']).lower())

    def test_a_second_custom_request_starts_over(self):
        with patch.dict(fakes.CATALOG[fakes.M['A']], muscleGroups=['Quads']), patch.dict(
                fakes.CATALOG[fakes.M['B']], muscleGroups=['Biceps']):
            first = self.say('Create a custom leg workout called Garage Pull')['workout']
            self.assertEqual([i['name'] for b in first['plan']['blocks'] for i in b['items']], ['Movement A'])
            second = self.say('Create a custom biceps workout')['workout']
            self.assertEqual(second['plan']['title'], 'Biceps')
            self.assertEqual([i['name'] for b in second['plan']['blocks'] for i in b['items']], ['Movement B'])

    def test_custom_with_named_movements(self):
        self.assertEqual(cards.named_movements('build a custom workout with bench press, rows and 3 sets'),
                         ['bench press', 'rows'])
        made = cards.interpret('Build a custom workout with bench press and rows', None, False)
        self.assertEqual((made['gym'], made['custom'], made['asked']), (False, True, ['bench press', 'rows']))
        with patch.dict(fakes.CATALOG[fakes.M['A']], muscleGroups=['Quads']):
            reply = self.say('Build a custom workout with movement b')
            names = [i['name'] for b in reply['workout']['plan']['blocks'] for i in b['items']]
            self.assertEqual(names[0], 'Movement B')

    def test_away_transition_invalidates_draft(self):
        card = self.post('Make me a bodyweight leg workout')
        self.http('PUT', self.root + 'away', {'back': day(self.today, 1)})
        self.add(card, 409)

    def test_equipment_and_cap(self):
        spec = cards.interpret(
            "We're at a gym with dumbbells up to 12 kg and a bench, no machines", None, False
        )
        self.assertEqual(spec['items'], ['bench', 'dumbbells'])
        self.assertEqual(cards.dose(spec, 'each', 120), 'Try 12 kg per hand')
        self.assertEqual(cards.dose(spec, 'one', None), 'Start unloaded')
        self.assertIsNone(cards.interpret('How did my last workout go?', spec, False))

    def test_no_assignment_then_create(self):
        self.companion.assigned.clear()
        with patch.dict(fakes.CATALOG[fakes.M['A']], muscleGroups=['Quads']):
            count = len(self.writes())
            card = self.post('Create the leg day I just told you to do it')
            self.assertEqual(len(self.writes()), count)
            self.add(card)
            self.assertEqual(len(self.writes()), count + 1)
            self.assertEqual(self.today_settled()['plan']['cardId'], card['id'])

    def test_changed_assignment_refused(self):
        with patch.dict(fakes.CATALOG[fakes.M['A']], muscleGroups=['Quads']):
            card = self.post('Switch it to leg day')
            count = len(self.writes())
            self.companion.assigned[('alpha', self.today)]['status'] = 'completed'
            self.add(card, 409)
            self.assertEqual(len(self.writes()), count)

    def test_cap_and_omissions_persist_across_changes(self):
        spec = cards.interpret('Leg day in the gym with dumbbells up to 15 lbs, no bench', None, False)
        self.assertEqual(spec['items'], ['dumbbells'])
        edit = cards.interpret('Make it 3 x 12 and no lunges', spec, False)
        self.assertEqual((edit['rounds'], edit['reps'], edit['cap']), (3, 12, 15))
        plan, payload = cards.build(self.service, 'alpha', self.today, edit)
        self.assertIsNone(payload)
        self.assertNotIn('bench', str(plan).lower())
        self.assertNotIn('lunge', str(plan).lower())
        self.assertEqual(cards.dose(edit, 'each', 90), 'Try 15 lb per hand')
        self.assertIsNone(cards.interpret('That workout felt too hard.', edit, False))

    def test_duration_change_path(self):
        # Sufficient familiar movements for a full length workout. The synthetic
        # companion's validation summary is always 10 min. Verify the actual POST.
        ids = [fakes.sid('lower-' + str(i)) for i in range(8)]
        catalog = {
            mid: dict(
                fakes.CATALOG[fakes.M['A']],
                name='Lower ' + str(i),
                bodyRegion='LOWER BODY',
                muscleGroups=['Quads', 'Glutes'],
            )
            for i, mid in enumerate(ids)
        }
        policy = self.service.s.policy_for('alpha')
        policy.set_seconds, policy.rep_seconds = 45, 4.6
        self.companion.use_settings(minutes=(60, 70))
        with (
            patch.dict(fakes.CATALOG, catalog),
            patch.dict(fakes.STATS['alpha'], {mid: (18, 65, 75, 1) for mid in ids}),
        ):
            count = len(self.writes())
            first = self.post('Create a leg day today')
            self.assertTrue(60 <= first['plan']['minutes'] <= 70)
            long = self.post('I need more than that. It’s not long enough')
            self.assertGreater(long['plan']['sets'], first['plan']['sets'])
            self.assertGreater(long['plan']['minutes'], first['plan']['minutes'])
            target = self.post('You only gave me a 35 minute workout. I want a 60 to 70.')
            self.assertTrue(60 <= target['plan']['minutes'] <= 70)
            status, data, _ = self.http('POST', self.root + 'chat', {'text': '60-70 minutes', 'cards': '1'})
            self.assertEqual(status, 200)
            self.assertNotIn('workout', data['reply'])
            self.assertEqual(len(self.writes()), count)
            self.add(target)
            sent = self.writes()[-1]['body']
            self.assertEqual(sent['durationSec'], target['plan']['minutes'] * 60)
            self.assertEqual(
                [b['rounds'] for b in sent['blocks']], [b['rounds'] for b in target['plan']['blocks']]
            )

    def test_duration_phrasing(self):
        for phrase, expected in [
            ('I need more than that that’s not long enough', 45),
            ('I need more than that. It’s not long', 45),
            ('Well, you only gave me a 35 minute workout. I want a 60 to 70.', 65),
            ('try 60–70 mins', 65),
            ('make it an hour', 60),
            ('add 15 minutes', 50),
            ('make it 10 minutes shorter', 25),
            ('45 min instead of 35 minutes', 45),
            ('I want 60', 60),
            ('make it longer, 60 minutes', 60),
        ]:
            with self.subTest(phrase=phrase):
                spec = cards.interpret(phrase, {'minutes': 35, 'focus': 'legs', 'gym': False}, False)
                self.assertEqual(spec['minutes'], expected)
                self.assertEqual(spec['focus'], 'legs')
        for phrase in (
            '10 to 12 reps',
            '15-25 lb',
            '60 to 70 seconds rest',
            '3 sets of 12',
            '1 min between sets',
        ):
            self.assertIsNone(cards.duration_request(phrase, {'minutes': 35}))

    def test_impossible_explicit_duration_does_not_supersede_card(self):
        first = self.post('Make a 20-minute gym workout with dumbbells')
        status, body, _ = self.http(
            'POST', self.root + 'chat', {'text': '90 minutes, 1 set per exercise', 'cards': '1'}
        )
        self.assertEqual(status, 200)
        self.assertNotIn('workout', body['reply'])
        self.assertEqual(self.add(first)['plan']['cardId'], first['id'])
