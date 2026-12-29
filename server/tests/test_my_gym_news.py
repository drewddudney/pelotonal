"""What a machine gets back from its home: the rides of the others, the charts, and everybody as they look."""
import base64
import unittest

import gym_lab
from gym_lab import DAY, at, ms, ride
from my_gym import looks, workouts
from my_gym.checks import Refused


def packed(data):
    return {'trace': base64.b64encode(data).decode()}


class News(gym_lab.Lab):
    def setUp(self):
        super().setUp()
        self.ana, self.ben = self.keys['Ana'], self.keys['Ben']
        self.bike = self.connect()

    def refused(self, status, run, *args):
        with self.assertRaises(Refused) as caught:
            run(*args)
        self.assertEqual(caught.exception.status, status, caught.exception)

    def test_a_new_bike_gets_everything_there_was(self):
        self.gym.upload(self.bike, {'items': [ride('r%d' % n, self.ana if n % 2 else self.ben, at(1) + n * DAY / 8) for n in range(100)]})
        self.gym.upload(self.bike, {'items': [ride('last', self.ana, at(30))]})
        self.machines.remove(self.bike['id'])
        bike, after, found = self.connect(), 0, []
        while True:
            page = self.gym.news(bike, after, 40)
            found += page['items']
            after = page['next']
            if not page['more']:
                break
        self.assertEqual([row['id'] for row in found], ['r%d' % n for n in range(100)] + ['last'])
        self.assertEqual({name: value for name, value in found[-1].items() if name != 'seq'}, {
            key: value for key, value in ride('last', self.ana, at(30)).items()})
        self.assertEqual(self.gym.news(bike, after, 40), {'items': [], 'next': after, 'more': False})

    def test_a_change_and_a_deletion_come_again(self):
        self.gym.upload(self.bike, {'items': [ride('one', self.ana, at(30)), ride('two', self.ben, at(30))]})
        after = self.gym.news(self.bike, 0, 100)['next']
        self.gym.upload(self.bike, {'items': [ride('one', self.ana, at(30))]})                      # nothing new in that
        self.assertEqual(self.gym.news(self.bike, after, 100)['items'], [])
        self.gym.upload(self.bike, {'items': [ride('one', self.ana, at(30), title='Hills', revision=2)], 'deleted': [{'id': 'two', 'person': self.ben}]})
        first, second = self.gym.news(self.bike, after, 100)['items']
        self.assertEqual((first['id'], first['title'], first['revision']), ('one', 'Hills', 2))
        self.assertEqual({name: value for name, value in second.items() if name != 'seq'}, {'id': 'two', 'person': self.ben, 'deleted': True})
        self.assertEqual(len(self.gym.news(self.bike, 0, 100)['items']), 2)                         # each only as it is now

    def test_only_its_own_kind_and_its_own_people(self):
        rower = self.connect('rower')
        self.gym.upload(rower, {'items': [ride('row', self.ana, at(30))]})
        self.gym.upload(self.bike, {'items': [ride('one', self.ana, at(30)), ride('two', self.ben, at(29))]})
        self.assertEqual([row['id'] for row in self.gym.news(self.bike, 0, 100)['items']], ['one', 'two'])
        self.machines.limit(self.bike['id'], [self.ben])
        page = self.gym.news(self.bike, 0, 1)
        self.assertEqual((page['items'], page['more']), ([], True))                 # the page is not empty by accident
        self.assertEqual([row['id'] for row in self.gym.news(self.bike, page['next'], 1)['items']], ['two'])
        self.assertEqual([row['key'] for row in self.gym.machine(self.bike)['people']], [self.ben])
        self.refused(400, self.gym.upload, self.bike, {'items': [ride('three', self.ana, at(28))]})

    def test_the_chart_of_a_ride(self):
        self.gym.upload(self.bike, {'items': [ride('one', self.ana, at(30))]})
        self.refused(404, self.gym.keep_machine_chart, self.bike, 'two', packed(b'chart'))
        for wrong in (None, {}, {'trace': 5}, {'trace': 'no base64!'}):
            self.refused(400, self.gym.keep_machine_chart, self.bike, 'one', wrong)
        self.refused(413, self.gym.keep_machine_chart, self.bike, 'one', packed(bytes(workouts.CHART + 1)))
        self.assertEqual(self.gym.keep_machine_chart(self.bike, 'one', packed(b'chart')), {'kept': True})
        self.assertEqual(self.gym.machine_chart(self.bike, 'one'), packed(b'chart'))
        self.assertTrue(self.gym.news(self.bike, 0, 100)['items'][0]['trace'])
        self.assertTrue(self.gym.feed([self.ana], 100, 0)['items'][0]['trace'])
        self.assertEqual(self.gym.chart('one', [self.ana]), packed(b'chart'))
        self.refused(404, self.gym.chart, 'one', [self.ben])
        self.refused(404, self.gym.keep_machine_chart, self.connect(), 'one', packed(b'another bike'))
        self.gym.upload(self.bike, {'deleted': [{'id': 'one', 'person': self.ana}]})
        self.refused(404, self.gym.chart, 'one', [self.ana])

    def test_what_a_machine_shows(self):
        self.home.set_slots(bike=['Ben', None])
        self.gym.upload(self.bike, {'items': [ride('one', self.ana, at(30))]})
        found = self.gym.machine(self.bike)
        self.assertEqual((found['timeZone'], found['home'], found['machine']['name']), ('America/Menominee', str(self.home.namespace), 'Peloton Bike+'))
        ana, ben = found['people']
        self.assertEqual(ana, {'key': self.ana, 'name': 'Ana', 'initials': 'A', 'color': looks.PALETTE[2]['color'], 'photo': None})
        self.assertEqual(ben['slot'], 0)
        self.assertEqual(found['weeks'][self.ana]['total']['minutes'], 45)
        self.assertEqual(found['machines'], [{'kind': 'peloton-bike', 'name': 'Peloton Bike+', 'line': 'On now · Ana rode yesterday'}])
        self.assertNotIn('slot', self.gym.machine(self.connect('rower'))['people'][1])

    def test_after_a_restart(self):
        token = self.machines.pair(self.machines.add('peloton-bike').code, '')
        code = self.machines.code(self.bike['id']).code
        self.gym.upload(self.bike, {'items': [ride('one', self.ana, at(30))]})
        self.open()
        self.assertEqual(self.gym.news(self.machines.of(token), 0, 100)['items'][0]['id'], 'one')
        self.assertTrue(self.machines.pair(code, ''))

    def test_a_token_of_a_removed_bike(self):
        self.machines.remove(self.bike['id'])
        for run in ((self.gym.machine, self.bike), (self.gym.news, self.bike, 0, 100), (self.gym.upload, self.bike, {}),
                    (self.gym.machine_chart, self.bike, 'one')):
            self.refused(401, *run)

    def test_the_week_of_the_phones(self):
        self.gym.upload(self.bike, {'items': [ride('one', self.ana, at(30)), {**ride('two', self.ana, at(31)), 'endedAtMs': ms(at(31, 19))}]})
        weeks = self.gym.weeks([self.ana])['people']
        self.assertEqual(list(weeks), [self.ana])
        self.assertEqual(weeks[self.ana]['figures'][0], {'value': 90, 'text': '90', 'word': 'min ridden', 'kind': 'peloton-bike'})


if __name__ == '__main__':
    unittest.main()
