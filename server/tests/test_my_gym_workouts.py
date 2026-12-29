"""Workouts that machines send."""
import unittest
from unittest.mock import patch

import gym_lab
from gym_lab import DAY, MINUTE, at, ms, ride
from my_gym import workouts
from my_gym.checks import Refused, parse

PEOPLE = ('pana', 'pben')


class Workouts(gym_lab.Lab):
    def setUp(self):
        super().setUp()
        self.bike = self.machine('peloton-bike')

    def machine(self, kind):
        return self.connect(kind)

    def send(self, *items, machine=None, **more):
        return workouts.upload(self.home, machine or self.bike, {'items': list(items), **more}, PEOPLE, self.clock(), gym_lab.ZONE)

    def refused(self, status, *items, **more):
        before = self.dump()
        with self.assertRaises(Refused) as caught:
            self.send(*items, **more)
        self.assertEqual(caught.exception.status, status, caught.exception)
        self.assertEqual(self.dump(), before)
        return str(caught.exception)

    def dump(self):
        with self.home.connect() as db:
            return [tuple(row) for table in ('workouts', 'goals') for row in db.execute('SELECT * FROM %s ORDER BY 1,2' % table)]

    def kept(self, person='ana'):
        with self.home.connect() as db:
            rows, ended, goals = workouts.of(db, 'p' + person, self.clock.now)
            return list(rows), list(ended), goals

    def ids(self, person='ana'):
        return [row['id'] for row in self.kept(person)[0]]

    def test_the_same_again(self):
        row = ride('r1', 'pana', at(30))
        self.assertEqual(self.send(row, row), {'accepted': 2, 'goals': 0, 'funds': 0})
        self.assertEqual(self.send(row), {'accepted': 1, 'goals': 0, 'funds': 0})
        found, = self.kept()[0]
        self.assertEqual((found['kind'], found['ended'], found['durationMs'], found['title']),
                         ('peloton-bike', ms(at(30)), 2700000, 'Coast Road'))

    def test_a_change_needs_a_later_revision(self):
        self.send(ride('r1', 'pana', at(30), 45))
        self.refused(409, ride('r1', 'pana', at(30), 46))
        self.send(ride('r1', 'pana', at(30), 46, revision=3))
        self.send(ride('r1', 'pana', at(30), 44, revision=2))                 # an old one that comes late
        self.assertEqual(self.kept()[0][0]['durationMs'], 46 * 60000)

    def test_same_revision_cannot_move_one_workout_to_another_day(self):
        self.send(ride('r1', 'pana', at(29)))
        self.refused(409, ride('r2', 'pana', at(30)), ride('r1', 'pana', at(30)))
        self.assertEqual(self.kept()[1], [ms(at(29))])
        self.send(ride('r1', 'pana', at(30), revision=2))
        self.assertEqual(self.kept()[1], [ms(at(30))])

    def test_deleted_is_for_good(self):
        self.send(ride('r1', 'pana', at(30)), ride('r2', 'pana', at(29)))
        self.assertEqual(self.send(deleted=[{'person': 'pana', 'id': 'r1'}]), {'accepted': 1, 'goals': 0, 'funds': 0})
        self.assertEqual(self.ids(), ['r2'])
        self.send(ride('r1', 'pana', at(30), revision=99))
        self.assertEqual(self.ids(), ['r2'])
        self.send(deleted=[{'person': 'pana', 'id': 'r1'}])

    def test_deleted_before_it_ever_came(self):
        self.send(deleted=[{'person': 'pana', 'id': 'r1'}])
        self.assertEqual(self.send(ride('r1', 'pana', at(30))), {'accepted': 1, 'goals': 0, 'funds': 0, 'ignored': ['r1']})
        self.assertEqual(self.ids(), [])

    def test_deleted_in_the_same_request(self):
        self.assertEqual(self.send(ride('r1', 'pana', at(30)), deleted=[{'person': 'pana', 'id': 'r1'}]), {'accepted': 2, 'goals': 0, 'funds': 0})
        self.assertEqual(self.ids(), [])

    def test_somebody_who_does_not_live_here(self):
        """400 and not 403: a bike takes 401 and 403 as the end of its link, and leaves a single row out on 400 and 409."""
        for who in ('pcleo', 'profile-ana', None, 5, ['pana']):
            self.refused(400, ride('r1', who, at(30)))
            self.refused(400, deleted=[{'person': who, 'id': 'r1'}])
            self.refused(400, goals=[{'person': who, 'minutes': 90}])

    def test_a_workout_stays_with_its_person_and_its_kind_of_machine(self):
        self.send(ride('r1', 'pana', at(30)))
        self.refused(409, ride('r1', 'pben', at(30), revision=2))
        self.refused(409, deleted=[{'person': 'pben', 'id': 'r1'}])
        self.refused(409, ride('r1', 'pana', at(30), revision=2), machine=self.machine('rower'))

    def test_a_bike_that_was_removed_and_added_again(self):
        self.send(ride('r1', 'pana', at(30), 45))
        self.machines.remove(self.bike['id'])
        self.assertEqual(self.ids(), ['r1'])
        with self.assertRaises(Refused) as caught:
            self.send(ride('r2', 'pana', at(30)))
        self.assertEqual(caught.exception.status, 401)
        self.bike = self.machine('peloton-bike')
        self.send(ride('r1', 'pana', at(30), 45), ride('r1', 'pana', at(30), 50, revision=2))
        self.assertEqual([row['durationMs'] for row in self.kept()[0]], [50 * 60000])

    def test_two_live_bikes_cannot_overwrite_or_delete_one_anothers_rides(self):
        row = ride('mine', 'pana', at(30))
        self.send(row)
        second = self.machine('peloton-bike')
        gone = [{'person': 'pana', 'id': 'mine'}]
        self.refused(409, {**row, 'revision': 2}, machine=second)
        self.refused(409, ride('other', 'pana', at(28)), deleted=gone, machine=second)
        self.machines.remove(self.bike['id'])
        self.send(row, machine=second)  # even a replay reassigns it to the replacement
        self.refused(409, deleted=gone, machine=self.machine('peloton-bike'))
        self.send(deleted=gone, machine=second)
        self.assertEqual(self.ids(), [])

    @patch.object(workouts, 'PER_MACHINE', 2)
    def test_limit_counts_tombstones_but_never_blocks_retries_or_deletion(self):
        row = ride('r1', 'pana', at(30))
        self.send(row, deleted=[{'person': 'pana', 'id': 'gone'}])
        self.send(row)
        self.send({**row, 'revision': 2, 'title': 'Corrected'})
        self.refused(409, ride('r2', 'pben', at(29)), goals=[{'person': 'pana', 'minutes': 45}])
        self.refused(409, deleted=[{'person': 'pana', 'id': 'another'}])
        self.send(deleted=[{'person': 'pana', 'id': 'r1'}])
        self.assertEqual(self.ids(), [])
        self.send(ride('new', 'pana', at(30)), machine=self.machine('rower'))
        self.assertEqual(self.ids(), ['new'])

    @patch.object(workouts, 'PER_DAY', 1)
    def test_local_date_limit_includes_both_ends_of_a_short_or_long_day(self):
        other = self.machine('peloton-bike')
        for day in (at(8, 0, 0, 3), at(1, 0, 0, 11)):
            first = ride('first' + str(day.month), 'pana', day)
            last = ride('last' + str(day.month), 'pana', day + DAY - MINUTE)
            self.send(first)
            self.refused(409, last, machine=other)
            self.send({**last, 'id': 'ben' + str(day.month), 'person': 'pben'})
            self.send({**last, 'id': 'row' + str(day.month)}, machine=self.machine('rower'))
            following = ride('next' + str(day.month), 'pana', day + DAY)
            self.send(following)
            self.refused(409, {**following, 'revision': 2, 'endedAtMs': last['endedAtMs']})
            self.send(last, deleted=[{'person': 'pana', 'id': first['id']}])

    def test_a_late_clock_requests_a_retry_of_the_whole_batch(self):
        later = {**ride('later', 'pana', at(30)), 'endedAtMs': ms(self.clock.now) + 300001}
        rows = [ride('now', 'pana', at(30)), later]
        self.refused(503, *rows)
        self.clock.now += MINUTE
        self.send(*rows)
        self.assertEqual(self.ids(), ['now'])
        self.clock.now += 5 * MINUTE
        self.assertEqual(self.ids(), ['later', 'now'])

    def test_what_cannot_be(self):
        def with_metrics(**metrics):
            row = ride('r1', 'pana', at(30))
            return {**row, 'metrics': {**row['metrics'], **metrics}}
        good = ride('r1', 'pana', at(30))
        self.send({**good, 'id': 'edge', 'endedAtMs': ms(self.clock.now) + 300000, 'metrics': {
            'measuredMs': 2702000, 'workJoules': 2702 * 2500, 'distanceMeters': 2702 * 35.6 + 1, 'zoneMs': [2702000, 0, 0, 0, 0],
            'averageHeart': 230, 'maxHeart': 230, 'zoneMax': 230, 'maxWatts': 2500}})
        for wrong in ({'endedAtMs': 2 ** 53}, {'endedAtMs': 0}, {'endedAtMs': None}, {'endedAtMs': 1.5e12},
                      {'durationMs': 999}, {'durationMs': 86400001}, {'durationMs': True}, {'durationMs': '2700000'},
                      {'revision': 0}, {'revision': 2 ** 53}, {'revision': None}, {'id': ''}, {'id': 'a b'}, {'id': 'x' * 129}, {'id': 5},
                      {'title': 5}, {'mode': ['x']}, {'metrics': []}, {'metrics': None}, {'kind': 'rower'}, {'race': 12}):
            self.refused(400, {**good, **wrong})
        for wrong in ({'workJoules': 2700 * 2500 + 1}, {'distanceMeters': 2700 * 35.6 + 2}, {'measuredMs': 2702001}, {'measuredMs': -1},
                      {'averageHeart': 29}, {'maxHeart': 231}, {'averageHeart': 141.5}, {'averageHeart': 170}, {'zoneMax': 119},
                      {'maxWatts': 2501}, {'averageCadence': -1}, {'averageCadence': True}, {'averageCadence': '84'},
                      {'averageCadence': None}, {'calories': 20001}, {'averageCadence': float('nan')}, {'pace': float('inf')},
                      {'zoneMs': [1, 2, 3, 4]}, {'zoneMs': [2700000, 2001, 0, 0, 0]}, {'zoneMs': [1, 2, 3, 4, -5]}, {'zoneMs': 5},
                      {'No Name': 1}, {'pace': 'fast'}, {'pace': {'a': 1}}, {'pace': 1e13}, {'n%d' % n: 1 for n in range(40)}):
            self.refused(400, with_metrics(**wrong))
        for wrong in (5, None, 'r1', []):
            self.refused(400, wrong)
        self.assertEqual(self.ids(), [])                       # uploaded, five minutes ahead of this clock
        self.clock.now += 5 * MINUTE
        self.assertEqual(self.ids(), ['edge'])

    def test_nan_does_not_even_get_that_far(self):
        for text in (b'{"items": [{"durationMs": NaN}]}', b'[Infinity]', b'-Infinity', b'1e999', b'', b'{', b'\xff', b'"\\ud83d"', b'[' * 100000):
            with self.assertRaises(Refused) as caught:
                parse(text)
            self.assertEqual(caught.exception.status, 400)

    def test_numbers_nobody_knows_yet_are_kept(self):
        self.send(ride('r1', 'pana', at(30), metrics={'averageSplit': 125.5, 'strokes': 900}))
        self.assertEqual(self.kept()[0][0]['metrics'], {'averageSplit': 125.5, 'strokes': 900})

    def test_titles(self):
        self.send(ride('r1', 'pana', at(30), title='  Coast\n\tRoad \u202e 🌊 ' + 'x' * 300, mode=None), ride('r2', 'pana', at(29), title=None))
        long, none = self.kept()[0]
        self.assertEqual((long['title'][:14], len(long['title']), long['mode'], none['title']), ('Coast Road 🌊 x', 256, '', ''))

    def test_all_or_nothing(self):
        self.refused(400, ride('r1', 'pana', at(30)), {**ride('r2', 'pana', at(29)), 'durationMs': 5})
        self.send(ride('r3', 'pana', at(30)))
        self.refused(409, ride('r1', 'pana', at(30)), ride('r3', 'pana', at(30), 50), goals=[{'person': 'pana', 'minutes': 60}])
        self.assertEqual(self.ids(), ['r3'])

    def test_a_hundred_at_most(self):
        rows = [ride('r%d' % n, 'pana', at(1) + n * DAY / 10) for n in range(98)]
        gone, goal = [{'person': 'pana', 'id': 'r0'}], [{'person': 'pana', 'minutes': 120}]
        self.assertEqual(self.send(*rows, deleted=gone, goals=goal), {'accepted': 99, 'goals': 1, 'funds': 0})
        self.assertIn('100', self.refused(400, *rows, deleted=gone, goals=goal * 2))
        self.refused(400, *rows, *rows)
        self.assertEqual(self.send(), {'accepted': 0, 'goals': 0, 'funds': 0})
        self.assertEqual(workouts.upload(self.home, self.bike, {}, PEOPLE, self.clock()), {'accepted': 0, 'goals': 0, 'funds': 0})
        for body in (None, [], {'items': None}, {'items': {}}, {'rides': []}, {'deleted': ['r1']}, {'goals': [5]}):
            with self.assertRaises(Refused):
                workouts.upload(self.home, self.bike, body, PEOPLE, self.clock())

    def test_goals(self):
        def goals(person='ana'):
            return self.kept(person)[2]
        self.assertEqual(self.send(goals=[{'person': 'pana', 'minutes': 120}, {'person': 'pben', 'minutes': 90}]), {'accepted': 0, 'goals': 2, 'funds': 0})
        self.send(goals=[{'person': 'pana', 'minutes': 150}], machine=self.machine('rower'))
        self.assertEqual((goals(), goals('ben')), ({'peloton-bike': 120, 'rower': 150}, {'peloton-bike': 90}))
        self.send(goals=[{'person': 'pana', 'minutes': 0}])
        self.assertEqual(goals(), {'rower': 150})
        for minutes in (-1, 10081, 30.5, True, '90', None):
            self.refused(400, goals=[{'person': 'pana', 'minutes': minutes}])

    def test_an_older_tie_does_not_load_every_old_session(self):
        self.send(*[ride('same%02d' % n, 'pana', at(1, month=10)) for n in range(20)])
        self.send(ride('new', 'pana', at(30)))
        self.assertEqual(self.ids(), ['new', *['same%02d' % n for n in range(9)]])
        self.assertEqual(len(self.kept()[1]), 21)

    def test_what_a_week_gets(self):
        """All of the last four weeks and at least the ten newest, but the end of every workout ever."""
        for n, found in enumerate([(5, 5), (10, 10), (10, 15)]):
            self.send(*[ride('old%d-%d' % (n, k), 'pana', at(1, month=10) - (30 * n + k) * DAY) for k in range(5)])
            rows, ended, _ = self.kept()
            self.assertEqual((len(rows), len(ended)), found)
        self.send(*[ride('new%d' % n, 'pana', at(7, 0, 0) + n * DAY) for n in range(24)])
        rows, ended, _ = self.kept()
        self.assertEqual((len(rows), len(ended)), (24, 39))
        self.assertEqual(ended, sorted(ended, reverse=True))
        self.assertEqual(self.kept('ben'), ([], [], {}))


if __name__ == '__main__':
    unittest.main()
