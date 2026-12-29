"""The race between the riders of a home, and what the devices learn of it."""
import unittest

import gym_lab
from gym_lab import DAY, HOUR, at, ms, ride
from my_gym.checks import Refused


class Race(gym_lab.Lab):
    PEOPLE = ('Ana', 'Ben', 'Cleo')

    def setUp(self):
        super().setUp()
        self.ana, self.ben, self.cleo = (self.keys[name] for name in self.PEOPLE)
        self.bike = self.connect(people=[self.ana, self.ben])

    def settings(self, *sees):
        with self.home.connect() as db:
            return self.gym.settings(db, sees or (self.ana, self.ben, self.cleo))

    def refused(self, status, run, *args, **more):
        with self.assertRaises(Refused) as caught:
            run(*args, **more)
        self.assertEqual(caught.exception.status, status, caught.exception)

    def test_off_until_somebody_turns_it_on(self):
        self.assertEqual(self.settings(), {})
        self.assertNotIn('race', self.gym.machine(self.bike)['settings'])
        self.gym.race(None)
        self.assertEqual(self.settings(), {})
        self.gym.race('distance', True)
        race = {'counts': 'distance', 'challenges': True, 'riders': [self.ana, self.ben],
                'months': [{'from': '2026-12', 'counts': 'distance', 'challenges': True, 'dollars': 0, 'percent': {}}]}
        self.assertEqual(self.settings(), {'race': race})
        self.assertEqual(self.gym.machine(self.bike)['settings'], {'race': race})

    def test_a_month_keeps_the_rule_it_was_raced_by(self):
        self.gym.race('points', True, start='2026-10')
        self.gym.race('move', False, 100, {self.ana: 90, self.ben: 100}, start='2026-12')
        self.assertEqual([(row['from'], row['counts'], row['dollars'], row['percent']) for row in self.settings()['race']['months']],
                         [('2026-10', 'points', 0, {}), ('2026-12', 'move', 100, {self.ana: 90})])
        self.clock.now += 5 * DAY                                                   # January
        self.gym.race('time')
        self.assertEqual([row['counts'] for row in self.settings()['race']['months']], ['points', 'move', 'time'])
        self.gym.race('rides')                                                      # a second thought in the same month
        self.assertEqual([row['counts'] for row in self.settings()['race']['months']], ['points', 'move', 'rides'])
        self.gym.race(None)
        self.assertEqual(self.settings(), {})
        self.clock.now += 40 * DAY
        self.gym.race('distance')
        self.assertEqual([(row['from'], row['counts']) for row in self.settings()['race']['months']],
                         [('2026-10', 'points'), ('2026-12', 'move'), ('2027-01', 'none'), ('2027-02', 'distance')])

    def test_the_first_weekly_challenges_came_on_a_monday_of_their_own(self):
        self.gym.race('points', True, start='2026-10', began='2030-02-11')
        self.gym.race('distance', True)                                             # nothing said about it: it stays
        self.assertEqual(self.settings()['race']['challengesFrom'], '2030-02-11')
        for began in ('2030-02-12', '2030-W07-1', '20300211', 'soon', 5):
            self.refused(400, self.gym.race, 'distance', True, began=began)
        self.assertEqual(self.settings()['race']['challengesFrom'], '2030-02-11')

    def test_what_cannot_be_a_rule(self):
        for run in (dict(counts='luck'), dict(counts='time', challenges='yes'), dict(counts='time', dollars=-1), dict(counts='time', dollars=1.5),
                    dict(counts='time', percent=[90]), dict(counts='time', percent={self.ana: 0}), dict(counts='time', percent={self.ana: 101}),
                    dict(counts='time', percent={'nobody': 90}), dict(counts='time', riders=[self.ana]), dict(counts='time', riders=[self.ana, 'x']),
                    dict(counts='time', riders=[self.ana, self.ana]), dict(counts='time', start='2026-13'), dict(counts='time', start='soon')):
            self.refused(400, self.gym.race, **run)
        self.assertEqual(self.settings(), {})

    def test_who_races(self):
        self.machines.limit(self.bike['id'], None)
        self.gym.race('distance')
        self.assertEqual(self.settings()['race']['riders'], [self.ana, self.ben, self.cleo])
        self.gym.race('distance', riders=[self.cleo, self.ana])
        self.assertEqual(self.settings()['race']['riders'], [self.ana, self.cleo])
        self.assertIn('race', self.settings(self.ana, self.cleo))
        self.assertEqual(self.settings(self.ana, self.ben), {})                     # would show another winner, or name somebody
        self.gym.race('distance')
        self.home.identities.remove(self.home.people()[self.cleo]['nativeUserId'])
        self.assertEqual(self.settings()['race']['riders'], [self.ana, self.ben])
        self.home.identities.remove(self.home.people()[self.ben]['nativeUserId'])
        self.assertEqual(self.settings(), {})

    def test_removing_the_bike_ends_no_race(self):
        self.gym.race('distance')
        self.gym.upload(self.bike, {'items': [ride('one', self.ana, at(30)), ride('two', self.ben, at(30))]})
        self.machines.remove(self.bike['id'])
        self.assertEqual(self.settings()['race']['riders'], [self.ana, self.ben])

    def test_the_move_ring(self):
        body = {'month': '2026-12', 'calories': 12500, 'at': ms(self.clock.now)}
        self.refused(409, self.gym.move, self.ana, body)
        self.gym.race('move')
        self.assertEqual(self.gym.move(self.ana, body), {'kept': True})
        self.assertEqual(self.gym.move(self.ana, {**body, 'calories': 9000, 'at': body['at'] - 1}), {'kept': False})    # an older reading
        self.assertEqual(self.gym.move(self.ana, {**body, 'calories': 12000, 'at': body['at'] + 10 ** 9}), {'kept': True})
        self.assertEqual(self.settings()['move'], [{'rider': self.ana, 'month': '2026-12', 'calories': 12000, 'at': body['at']}])
        self.refused(409, self.gym.move, self.ana, {**body, 'month': '2026-11'})
        self.refused(400, self.gym.move, self.ana, {**body, 'month': '2027-01'})
        for wrong in ({'calories': 0}, {'calories': 1.5}, {'calories': None}, {'month': 'December'}, {'at': 0}, {'more': 1}):
            self.refused(400, self.gym.move, self.ana, {**body, **wrong})
        self.gym.race('distance')
        self.assertNotIn('move', self.settings())

    def test_the_evening_the_month_begins(self):
        """A phone may be a few minutes ahead."""
        self.gym.race('move')
        self.clock.now = at(31, 23, 56)
        self.assertEqual(self.gym.move(self.ana, {'month': '2027-01', 'calories': 5, 'at': ms(self.clock.now)}), {'kept': True})
        self.clock.now -= HOUR
        self.refused(400, self.gym.move, self.ana, {'month': '2027-01', 'calories': 5, 'at': ms(self.clock.now)})

    def test_what_the_winner_saves_for(self):
        wish = {'funds': [{'person': self.ana, 'name': ' New  shoes ', 'target': 150}]}
        self.gym.upload(self.bike, wish)
        self.gym.race('distance')
        self.assertNotIn('funds', self.settings())                                  # nobody races for money
        self.gym.race('distance', dollars=100)
        self.assertEqual(self.settings()['funds'], {self.ana: {'name': 'New shoes', 'target': 150}})
        self.gym.upload(self.bike, {'funds': [{'person': self.ana}]})
        self.assertEqual(self.settings()['funds'], {})
        self.refused(400, self.gym.upload, self.bike, {'funds': [{'person': self.cleo, 'name': 'x'}]})

    def test_goals_and_the_club(self):
        self.gym.upload(self.bike, {'goals': [{'person': self.ana, 'minutes': 90}, {'person': self.ben, 'minutes': 60}]})
        self.gym.club('Corner gym', 'https://gym.example.org/classes')
        self.assertEqual(self.settings(self.ana), {'goalMinutes': {self.ana: 90},
                                                   'club': {'name': 'Corner gym', 'url': 'https://gym.example.org/classes'}})
        self.gym.club(None, None)
        self.assertNotIn('club', self.settings())


if __name__ == '__main__':
    unittest.main()
