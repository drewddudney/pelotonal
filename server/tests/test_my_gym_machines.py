"""Machines, their codes and tokens, and the line that says how each one is."""
import datetime as dt
from concurrent.futures import ThreadPoolExecutor
import unittest
from unittest.mock import patch

import gym_lab
from gym_lab import DAY, HOUR, MINUTE
from my_gym import machines
from my_gym.checks import Refused


class Machines(gym_lab.Lab):

    def refused(self, status, run, *args, **more):
        with self.assertRaises(Refused) as caught:
            run(*args, **more)
        self.assertEqual(caught.exception.status, status, caught.exception)

    def rows(self):
        with self.home.connect() as db:
            return self.machines.here(db)

    def waiting(self):
        with self.home.connect() as db:
            return self.machines.waiting(db)

    def bike(self):
        """(its id, its first code)."""
        issued = self.machines.add('peloton-bike')
        return issued.machine, issued.code

    # ---- codes
    def test_a_code_works_once(self):
        ident, code = self.bike()
        self.assertRegex(code, '^[0-9]{8}$')
        self.assertEqual(self.waiting()['machine'], ident)
        token = self.machines.pair(code, '0.40.0')
        self.assertRegex(token, '^hgc_[A-Za-z0-9_-]{43}$')
        self.assertIsNone(self.waiting())
        self.refused(401, self.machines.pair, code, '0.40.0')
        row = self.machines.of(token)
        self.assertEqual((row['id'], row['app']), (ident, '0.40.0'))

    def test_codes_and_tokens_are_not_in_the_file(self):
        ident, code = self.bike()
        token = self.machines.pair(code, '')
        code = self.machines.code(ident).code
        files = b''.join(path.read_bytes() for path in self.home.folder.iterdir())
        self.assertNotIn(token.encode(), files)
        self.assertNotIn(code.encode(), files)

    def wrong(self, code):
        return '%08d' % ((int(code) + 1) % 10 ** 8)

    def test_five_wrong_ones_end_it(self):
        ident, code = self.bike()
        for _ in range(4):
            self.refused(401, self.machines.pair, self.wrong(code), '')
        self.assertTrue(self.machines.pair(code, ''))
        code = self.machines.code(ident).code
        for _ in range(5):
            self.refused(401, self.machines.pair, self.wrong(code), '')
        self.assertIsNone(self.waiting())
        self.refused(401, self.machines.pair, code, '')
        self.assertTrue(self.machines.pair(self.machines.code(ident).code, ''))

    def test_wrong_ones_at_once_do_not_get_more_tries(self):
        _, code = self.bike()
        with ThreadPoolExecutor(8) as pool:
            answers = [pool.submit(self.machines.pair, self.wrong(code), '') for _ in range(8)]
        self.assertEqual({answer.exception().status for answer in answers}, {401})
        self.refused(401, self.machines.pair, code, '')

    def test_what_is_no_code_costs_no_try(self):
        _, code = self.bike()
        for odd in ('1234567', '123456789', '1234 5678', '١٢٣٤٥٦٧٨', '', None, 12345678, [code]):
            self.refused(400, self.machines.pair, odd, '')
        self.assertTrue(self.machines.pair(code, ''))

    def test_too_late(self):
        ident, code = self.bike()
        self.clock.now += dt.timedelta(seconds=599)
        self.assertTrue(self.waiting())
        self.clock.now += dt.timedelta(seconds=1)
        self.assertIsNone(self.waiting())
        self.refused(401, self.machines.pair, code, '')
        self.assertTrue(self.machines.pair(self.machines.code(ident).code, ''))

    def test_a_clock_correction_cannot_extend_a_code(self):
        with patch.object(machines.time, 'monotonic', return_value=1000) as seconds:
            ident, code = self.bike()
            self.clock.now += 2 * MINUTE
            seconds.return_value += machines.CODE_LIFE
            self.assertIsNone(self.waiting())
            self.refused(401, self.machines.pair, code, '')
            code = self.machines.code(ident).code
            self.clock.now -= HOUR
            self.assertIsNone(self.waiting())
            self.refused(401, self.machines.pair, code, '')
            self.clock.now += HOUR
            self.assertIsNone(self.waiting())

    def test_one_code_at_a_time(self):
        first, code = self.bike()
        self.machines.add('rower')
        self.refused(401, self.machines.pair, code, '')
        self.assertNotEqual(self.waiting()['machine'], first)

    def test_a_new_code_keeps_the_machine_and_its_token_until_it_is_used(self):
        ident, code = self.bike()
        old = self.machines.pair(code, '')
        code = self.machines.code(ident).code
        self.assertEqual(self.machines.of(old)['id'], ident)
        new = self.machines.pair(code, '')
        self.assertIsNone(self.machines.of(old))
        self.assertEqual(self.machines.of(new)['id'], ident)
        self.assertEqual(len(self.rows()), 1)

    def test_cancel(self):
        _, code = self.bike()
        self.machines.cancel()
        self.assertIsNone(self.waiting())
        self.refused(401, self.machines.pair, code, '')
        self.machines.cancel()

    def test_a_code_that_another_process_made(self):
        """The page and the commands run beside the server."""
        ident, _ = self.bike()
        settings = machines.Machines(self.home, self.clock)
        code = settings.code(ident).code
        self.assertEqual(self.waiting()['machine'], ident)
        with patch.object(machines.time, 'monotonic', return_value=machines.time.monotonic() + machines.CODE_LIFE + 1):
            self.assertIsNone(self.waiting())
        self.assertTrue(self.machines.pair(code, ''))
        self.assertIsNone(settings.waiting(self.enterContext(self.home.connect())))

    # ---- machines
    def test_removing_ends_the_token(self):
        ident, code = self.bike()
        token = self.machines.pair(code, '')
        code = self.machines.code(ident).code
        self.machines.remove(ident)
        self.assertEqual(self.rows(), [])
        self.assertIsNone(self.machines.of(token))
        with self.home.connect() as db:
            self.assertEqual([tuple(row) for row in db.execute('SELECT id,digest FROM machines')], [(ident, None)])
        self.refused(401, self.machines.pair, code, '')
        for run in (self.machines.remove, self.machines.edit, self.machines.code):
            self.refused(404, run, ident)
        self.refused(404, self.machines.remove, None)
        self.refused(404, self.machines.remove, {'id': ident})

    def test_the_trainer_comes_by_itself_once(self):
        with ThreadPoolExecutor(8) as pool:
            list(pool.map(lambda _: self.machines.trainer(), range(8)))
        row, = self.rows()
        self.assertEqual((row['kind'], row['name'], row['link']), ('tonal', 'Tonal', 'backend'))
        self.refused(409, self.machines.remove, row['id'])
        self.refused(409, self.machines.code, row['id'])
        self.refused(409, self.machines.add, 'tonal')
        self.machines.edit(row['id'], 'The wall', 'Garage')
        self.machines.trainer()
        self.assertEqual([(row['name'], row['room']) for row in self.rows()], [('The wall', 'Garage')])

    def test_names_and_rooms(self):
        self.machines.add('rower', '  Blue rower ', None)
        self.machines.add('walking-pad', None, ' Office')
        self.assertEqual([(row['name'], row['room']) for row in self.rows()], [('Blue rower', ''), ('Walking pad', 'Office')])
        ident = self.rows()[0]['id']
        self.machines.edit(ident, 'x' * 40, '')
        self.machines.edit(ident, room='Attic')
        self.assertEqual(self.rows()[0]['name'], 'x' * 40)
        for name in ('', '   ', 'x' * 41, 'two\nlines', 'half \ud83d', 5, ['x']):
            self.refused(400, self.machines.edit, ident, name)
            self.refused(400, self.machines.add, 'rower', name)
        for room in ('x' * 41, 'a\tb', 7):
            self.refused(400, self.machines.edit, ident, 'Rower', room)
        self.assertEqual((len(self.rows()), self.rows()[0]['room']), (2, 'Attic'))

    def test_only_kinds_from_the_list(self):
        for kind in ('sauna', '', None, 5, ['rower']):
            self.refused(400, self.machines.add, kind)

    def test_a_machine_by_hand_has_no_code(self):
        self.assertIsNone(self.machines.add('walking-pad').code)
        self.assertIsNone(self.waiting())
        self.refused(409, self.machines.code, self.rows()[0]['id'])
        self.assertIsNone(self.machines.add('other').code)
        ident = self.rows()[1]['id']
        self.machines.pair(self.machines.code(ident).code, '')           # "something else" may have a program of its own
        self.assertEqual(self.rows()[1]['link'], 'code')

    def test_not_more_than_fit(self):
        for _ in range(machines.MOST):
            self.machines.add('other')
        self.refused(409, self.machines.add, 'other')

    # ---- when it was there, and how it is
    def test_seen(self):
        ident, code = self.bike()
        token = self.machines.pair(code, '0.40.0')
        first = self.rows()[0]['seen']
        self.clock.now += dt.timedelta(seconds=59)
        self.machines.of(token)
        self.assertEqual(self.rows()[0]['seen'], first)
        self.clock.now += dt.timedelta(seconds=1)
        self.machines.of(token)
        self.assertEqual(self.rows()[0]['seen'], first + 60)
        self.machines.of(token, '0.41.0')
        self.assertEqual(self.rows()[0]['app'], '0.41.0')
        self.machines.of(token, 'nonsense in here')
        self.machines.of(token)
        self.assertEqual(self.rows()[0]['app'], '0.41.0')
        self.assertIsNone(self.machines.of('hgc_' + 'x' * 43))

    def line(self, waiting=False, there=True, last='', at=-1):
        def day(seconds):
            return dt.datetime.fromtimestamp(seconds, gym_lab.ZONE).date()
        return machines.describe(self.rows()[at], self.clock(), day, waiting, there, last)

    def test_lines(self):
        ident, code = self.bike()
        self.assertEqual(self.line(waiting=True), ('new', 'Waiting for its code'))
        self.assertEqual(self.line(), ('new', 'Not connected yet'))
        self.machines.pair(code, '')
        self.assertEqual(self.line(), ('on', 'On now'))
        self.assertEqual(self.line(last='Ben rode today'), ('on', 'On now · Ben rode today'))
        self.clock.now += 10 * MINUTE
        self.assertEqual(self.line(last='Ben rode today'), ('ready', 'Ready · Ben rode today'))
        self.clock.now += 14 * DAY - 10 * MINUTE
        self.assertEqual(self.line(waiting=True), ('ready', 'Ready'))
        self.clock.now += HOUR
        self.assertEqual(self.line(last='Ben rode on Dec 31'), ('away', 'Last seen on Dec 31'))
        self.clock.now += 365 * DAY
        self.assertEqual(self.line(), ('away', 'Last seen on Dec 31, 2026'))
        self.machines.add('walking-pad')
        self.assertEqual(self.line(), ('hand', 'No workouts yet'))
        self.assertEqual(self.line(last='Ana walked yesterday'), ('hand', 'Ana walked yesterday'))
        self.machines.trainer()
        self.assertEqual(self.line(last='Ana lifted today'), ('ready', 'Ready · Ana lifted today'))
        self.assertEqual(self.line(there=False, last='Ana lifted today'), ('away', 'Does not answer'))


if __name__ == '__main__':
    unittest.main()
