"""One home shows what somebody did; another home takes it in and shows the same."""
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
import gzip
import json
from pathlib import Path
import tempfile
import unittest
import uuid

from gym.bring import Bring
from gym.serve import Gym
from test_household import Home
from trainer_client import Person, record

OWN, CLASS = str(uuid.UUID(int=77)), str(uuid.UUID(int=78))
PROGRAM, DAYS = str(uuid.UUID(int=79)), ['old-day-%d' % number for number in range(1, 5)]
MINE = '/v6/api/users/{me}/program-subscriptions'
PAGES = ('/v6/api/users/{me}/statistics', '/v6/api/users/{me}/statistics/movements', '/v6/users/{me}/streaks/current',
         '/local/home/dashboard/{me}', '/v6/users/{me}/muscle-readiness/current')
SUMMARY, RECORDING = '/v6/api/formatted/users/{me}/workout-summaries/', '/v6/users/{me}/workout-activities/'


def of_person(value, person):
    """The same for everybody: without the person's id, the second it was asked and the word that it came from elsewhere."""
    value = json.loads(json.dumps(value).replace(person.id, 'me').replace(', "source": "imported"', ''))
    if isinstance(value, dict):
        value.pop('updatedAt', None)
    return value


@contextmanager
def at_trainer(home):
    with home.running('--service', 'trainer'):
        yield Person(home, 'River')


class BringTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        """A home where River has done two workouts, and everything it shows of them."""
        with tempfile.TemporaryDirectory() as folder:
            home = Home(folder)
            home.setup()
            with at_trainer(home) as river:
                catalog = {row['id']: row for row in river.call('/v6/api/movements')}
                cls.workout = workout = river.workout(sorted(river.custom())[0])
                for days, pounds in ((9, 20), (2, 25)):
                    record([river], workout, catalog, pounds, datetime.now(timezone.utc) - timedelta(days=days))
                cls.pages = {page: of_person(river.call(page), river) for page in PAGES}
                cls.weights, cls.somebody = river.weights(workout), river
                ids = [row['id'] for row in river.call(SUMMARY[:-1])]
                moved = next(row['movementId'] for row in workout['sets'] if catalog[row['movementId']]['onMachine'])
                body = dict(workout, id=OWN, title='From before', createdAt='2020-02-01T10:00:00.000Z', userId='somebody',
                            sets=[dict(row, workoutId=OWN) for row in workout['sets']])
                cls.text = json.dumps([
                    *({'kind': 'workout', 'person': 'River', 'summary': river.call(SUMMARY + ident),
                       'recording': river.call(RECORDING + ident)} for ident in ids),
                    {'kind': 'movement', 'movement': dict(catalog[moved], id='own-press', name='Own press')},
                    {'kind': 'own', 'person': 'River', 'workout': body},
                    {'kind': 'shared', 'shelf': 'Classes', 'workout': dict(
                        {key: value for key, value in body.items() if key != 'createdAt'}, id=CLASS, title='Long class', type='Linear',
                        userId=None, sets=[dict(row, workoutId=CLASS) for row in workout['sets']])},
                    {'kind': 'profile', 'person': 'River', 'profile': {'heightInches': 70, 'level': 'ADVANCED'}}])

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder, self.home, self.lines = Path(folder.name), Home(folder.name), json.loads(self.text)
        self.home.setup()

    def file(self, lines, name='brought.jsonl'):
        path = self.folder / name
        path.write_bytes((gzip.compress if name.endswith('.gz') else bytes)('\n'.join(map(json.dumps, lines)).encode()))
        return path

    def bring(self, lines):
        return dict(Bring(Gym(self.home.data)).file(self.file(lines)))

    def test_another_home_shows_the_same(self):
        said = self.home.admin('bring', str(self.file(self.lines)))
        self.assertIn('2 workout, 1 movement, 1 own, 1 shared, 1 profile. Here already: 0.', said)
        self.assertIn('nothing. Here already: 6.', self.home.admin('bring', str(self.file(self.lines, 'again.jsonl.gz'))))
        with at_trainer(self.home) as here:
            for page in PAGES:
                self.assertEqual(self.pages[page], of_person(here.call(page), here), page)
            for line in self.lines[:2]:
                for path, what in ((SUMMARY, 'summary'), (RECORDING, 'recording')):
                    self.assertEqual(of_person(line[what], self.somebody), of_person(here.call(path + line[what]['id']), here))
            self.assertEqual(self.weights, here.weights(self.workout))
            self.assertTrue(any(self.weights.values()))
            self.assertIn('own-press', {row['id'] for row in here.call('/v6/api/movements')})
            self.assertEqual('2020-02-01T10:00:00.000Z', here.workout('From before')['createdAt'])
            self.assertEqual(70, here.call('/v6/api/users/userinfo')['heightInches'])

    def test_a_brought_workout_says_where_it_was_recorded(self):
        first, second = (dict(line, summary=dict(line['summary'])) for line in self.lines[:2])
        second['summary']['source'] = 'home'
        with self.assertRaisesRegex(ValueError, 'source'):
            self.bring([dict(first, summary=dict(first['summary'], source='somewhere'))])
        self.bring([first, second])
        with at_trainer(self.home) as here:
            said = {row['id']: row['source'] for row in here.call(SUMMARY.rsplit('/', 1)[0])}
        self.assertEqual({first['summary']['id']: 'imported', second['summary']['id']: 'home'}, said)

    def test_the_next_workout_comes_after_the_earlier_ones(self):
        self.bring(self.lines)
        with at_trainer(self.home) as here:
            catalog = {row['id']: row for row in here.call('/v6/api/movements')}
            workout = here.workout(self.workout['title'])
            before = here.weights(workout)
            record([here], workout, catalog, 60, datetime.now(timezone.utc) - timedelta(hours=3))
            self.assertEqual(3, here.call(PAGES[0])['workouts']['total'])
            self.assertGreater(max(filter(None, here.weights(workout).values())), max(filter(None, before.values())))

    def test_everybody_does_a_brought_workout(self):
        self.bring(self.lines)
        with self.home.running('--service', 'trainer'):
            for name in ('River', 'Kai'):
                here = Person(self.home, name)
                shelves = {shelf['title']: shelf for shelf in here.call('/v6/api/explore/custom-workouts')}
                self.assertEqual({'Custom Workouts', 'Classes'}, set(shelves))
                tile, = shelves['Classes']['tiles']
                self.assertEqual(('WORKOUT', False), (tile['type'], tile['completed']))
                workout = here.call('/v6/api/workouts/' + tile['workoutId'])
                record([here], workout, {row['id']: row for row in here.call('/v6/api/movements')}, 30,
                       datetime.now(timezone.utc) - timedelta(hours=3))
                tile, = next(shelf for shelf in here.call('/v6/api/explore/custom-workouts') if shelf['title'] == 'Classes')['tiles']
                self.assertTrue(tile['completed'])
                for body, method in ((dict(workout, userId=here.id, type='Custom'), 'PUT'), (None, 'DELETE')):      # nobody's to change
                    here.call('/v6/user-workouts/' + CLASS, body, method, 404)

    def test_shelves_and_what_somebody_saved(self):
        more = [{'kind': 'type', 'trainingType': {'id': 'type-1', 'name': 'Mobility'}},
                {'kind': 'shelf', 'person': 'River', 'title': 'Short ones', 'workouts': [CLASS, OWN]},
                {'kind': 'shelf', 'person': None, 'title': 'Newest', 'workouts': [CLASS]},
                {'kind': 'favorite', 'person': 'River', 'type': 'workout', 'id': CLASS},
                {'kind': 'favorite', 'person': 'River', 'type': 'program', 'id': PROGRAM}]
        shared = next(row for row in self.lines if row['kind'] == 'shared')
        shared['workout'] = dict(shared['workout'], trainingTypeIds=['type-1'])
        self.bring(self.lines + more)
        self.assertNotIn('shelf', self.bring(more))
        for wrong, word in ((dict(more[2], workouts=[OWN]), 'No such workout'), (dict(more[1], workouts=[CLASS, CLASS]), 'each once'),
                            (dict(more[3], type='coach'), 'workout or program')):
            with self.assertRaisesRegex(ValueError, word):
                self.bring([wrong])
        with self.home.running('--service', 'trainer'):
            river, kai = Person(self.home, 'River'), Person(self.home, 'Kai')
            rows = river.call('/v6/api/explore/workouts')
            self.assertEqual([('Short ones', [CLASS, OWN]), ('Newest', [CLASS])],
                             [(row['title'], [tile['workoutId'] for tile in row['tiles']]) for row in rows])
            self.assertEqual((['type-1'], ['WORKOUT', 'CUSTOM_WORKOUT']),
                             (rows[0]['tiles'][0]['trainingTypeIds'], [tile['type'] for tile in rows[0]['tiles']]))
            self.assertEqual(['Newest'], [row['title'] for row in kai.call('/v6/api/explore/workouts')])
            self.assertEqual([{'id': 'type-1', 'name': 'Mobility'}], river.call('/v6/api/training-types'))
            self.assertEqual([(CLASS, 'workout'), (PROGRAM, 'program')],
                             [(row['contentId'], row['type']) for row in river.call('/v6/api/users/{me}/favorites')])
            self.assertEqual([], kai.call('/v6/api/users/{me}/favorites'))

    def program(self, shelf='Strength', **more):
        """Two weeks of two days, made of the shared workout."""
        shared = next(line['workout'] for line in self.lines if line['kind'] == 'shared')
        body = lambda number: dict(shared, id=str(uuid.UUID(int=200 + number)), title='Day %d' % number,
                                   sets=[dict(row, workoutId=str(uuid.UUID(int=200 + number))) for row in shared['sets']])
        return {'kind': 'program', 'shelf': shelf, 'program': {
            'id': PROGRAM, 'name': 'Old Faithful', 'description': 'Four days.', 'level': 'ADVANCED', 'weeks': 2, 'workoutsPerWeek': 2,
            'coachName': 'Robin', 'goalIds': ['get-stronger'], **more}, 'days': [
                {'id': DAYS[place], 'week': 1 + place // 2, 'day': 1 + place % 2 * 2, 'workout': body(place + 1)} for place in range(4)]}

    def test_goals_have_their_names(self):
        goal = {'id': 'get-stronger', 'name': 'Get Stronger', 'description': ''}
        self.assertEqual({'goal': 1, 'profile': 1}, self.bring([{'kind': 'goal', 'goal': goal}, {
            'kind': 'profile', 'person': 'River', 'profile': {'goalId': 'get-stronger', 'goals': [{'goalID': 'get-stronger', 'tier': 1}]}}]))
        with at_trainer(self.home) as here:
            self.assertEqual([goal], here.call('/v6/api/goals'))
            self.assertEqual('get-stronger', here.call('/v6/api/users/userinfo')['goalId'])
        with self.assertRaisesRegex(ValueError, 'A goal has'):
            self.bring([{'kind': 'goal', 'goal': {'id': 'x'}}])

    def enrollment(self, **more):
        return {'kind': 'enrollment', 'person': 'River', 'enrollment': {
            'id': 'enrolled-1', 'programId': PROGRAM, 'startedAt': '2026-02-01T10:00:00Z', 'endedAt': None, 'done': DAYS[1:2],
            'passed': DAYS[:1], **more}}

    def test_a_program_goes_on_where_somebody_was(self):
        movement = next(line for line in self.lines if line['kind'] == 'movement')
        lines = [movement, self.program(), self.enrollment(), self.enrollment(
            id='enrolled-0', startedAt='2025-01-01T10:00:00Z', endedAt='2025-02-01T10:00:00Z', done=DAYS, passed=[])]
        self.assertEqual({'movement': 1, 'program': 1, 'enrollment': 2}, self.bring(lines))
        self.assertEqual({None: 4}, self.bring(lines))
        with at_trainer(self.home) as here:
            shelves = here.call('/v6/api/explore/programs')
            self.assertEqual(['Strength', 'Starter Programs'], [shelf['title'] for shelf in shelves])
            tile, = shelves[0]['tiles']
            self.assertEqual(('Old Faithful', 'Robin', True), (tile['title'], tile['coachName'], tile['completed']))
            whole = here.call('/v6/programs/' + PROGRAM)
            self.assertEqual([(1, 1), (1, 3), (2, 1), (2, 3)], [(day['programWeek'], day['programDay']) for day in whole['programWorkouts']])
            held = here.call(MINE + '/current')
            self.assertEqual(('enrolled-1', 3, [2]), (held['id'], held['nextWorkoutNumber'],
                                                      [day['workoutNumber'] for day in held['completedWorkouts']]))
            catalog = {row['id']: row for row in here.call('/v6/api/movements')}
            for number, left in ((3, 1), (4, 0)):
                held = here.call(MINE + '/current')
                workout = here.call('/v6/api/program-workouts/%s/workout' % held['nextProgramWorkoutId'])
                self.assertEqual('Day %d' % number, workout['title'])
                record([here], workout, catalog, 30, datetime.now(timezone.utc) - timedelta(hours=9 - number), places=[
                    {'programId': PROGRAM, 'programEnrollmentId': held['id'], 'programWorkoutId': held['nextProgramWorkoutId']}])
            here.call(MINE + '/current', expected=204)
            self.assertEqual(['COMPLETED', 'COMPLETED'], [row['status'] for row in here.call(MINE)])

    def test_a_workout_of_a_program_stays_on_its_shelf_and_a_program_can_change(self):
        shared = next(line for line in self.lines if line['kind'] == 'shared')
        first = self.program(shelf=None)
        first['days'][0]['workout'] = shared['workout']
        self.bring([shared, first])
        self.assertEqual({'program': 1}, self.bring([self.program(name='Newer')]))
        gym = Gym(self.home.data)
        self.assertEqual(('Newer', 'Strength'), (gym.library.programs[PROGRAM]['name'], gym.library.shelves[PROGRAM]))
        self.assertIn('Classes', [row['title'] for row in gym.library.rails(self.somebody.id, {})])

    def test_what_cannot_be_a_program(self):
        good, same_day = self.program(), self.program(id='another')
        backwards, long, nameless = self.program(), self.program(weeks=1), self.program()
        backwards['days'].reverse()
        del nameless['days'][0]['workout']['title']
        for wrong, words in ((same_day, 'belongs to another'), (backwards, 'one after another'), (long, 'week and day'), (nameless, 'title'),
                             (self.program(level='HARD'), 'level'), (self.program(extra=1), 'A program has'), (dict(good, days=[]), 'days'),
                             (self.program(shelf='Starter Programs'), 'stay as they are'), (self.enrollment(programId='x'), 'No such program'),
                             (self.enrollment(done=['x']), 'days done'), (self.enrollment(passed=DAYS[1:3]), 'days done'),
                             (self.enrollment(endedAt='2026-01-01T10:00:00Z'), 'after it began')):
            with self.subTest(words), self.assertRaisesRegex(ValueError, 'Line 2.*' + words):
                self.bring([good, wrong])

    def test_skipped_sets_and_empty_workouts(self):
        first, second = self.lines[:2]
        for group in first['summary']['movementSets']:
            for done in group['sets']:
                for key in ('beginTime', 'endTime', 'weight'):
                    done.pop(key, None)
        del second['summary']['movementSets'], second['recording']['workoutSetActivity']
        self.bring([first, second])
        with at_trainer(self.home) as here:
            found = here.call(PAGES[0])
            self.assertEqual((2, 0), (found['workouts']['total'], found['movements']['total']))
            self.assertEqual([], here.call(RECORDING + second['summary']['id'])['workoutSetActivity'])

    def test_a_movement_of_the_home_stands_for_the_starter_movement_of_its_name(self):
        starter = next(line['movement'] for line in self.lines if line['kind'] == 'movement')
        with at_trainer(self.home) as here:
            name = next(row['name'] for row in here.call('/v6/api/movements') if row['onMachine'] and not row['isGeneric'])
        self.bring([{'kind': 'movement', 'movement': dict(starter, name=name)}])
        with at_trainer(self.home) as here:
            rows = {row['id']: row['hiddenInMovePicker'] for row in here.call('/v6/api/movements') if row['name'] == name}
        self.assertEqual([False, True], sorted(rows.values()))
        self.assertFalse(rows['own-press'])

    def test_a_mistake_stops_with_its_line(self):
        first = self.lines[0]
        later, other = json.loads(json.dumps(first)), json.loads(json.dumps(first))
        later['summary']['endTime'] = '2990-01-01T00:00:00Z'
        other['summary']['totalVolume'] += 1
        for wrong, words in ((later, 'not over'), (dict(first, person='Kim'), 'Nobody here'), ({'kind': 'song'}, 'takes in'),
                             ({'kind': 'movement', 'movement': {'id': 'x', 'name': 'X'}}, 'onMachine'), ([], 'takes in'),
                             (dict(first, recording={}), 'another workout'), (other, 'something else')):
            with self.subTest(words), self.assertRaisesRegex(ValueError, 'Line 2.*' + words):
                self.bring([first, wrong])


if __name__ == '__main__':
    unittest.main()
