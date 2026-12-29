"""The week of one person over all machines."""
import datetime as dt
import unittest

import gym_lab
from gym_lab import DAY, HOUR, MINUTE, at, ms
from gym import home
from gym.history import Entry, Past
from my_gym import week
from my_gym.machines import KINDS

BOTH = ['tonal', 'peloton-bike']


def done(ended, minutes=45, kind='peloton-bike', ident='r', **metrics):
    return {'id': ident, 'kind': kind, 'title': 'Coast Road', 'ended': ms(ended), 'durationMs': round(minutes * 60000), 'metrics': metrics}


def lifts(*rows, now=gym_lab.NOW):
    """The trainer's own answer about made-up lifts of (when, title, minutes, pounds)."""
    return home.lifts(Past([Entry({'id': 'lift%d' % n, 'UTCTimestamp': when.astimezone(dt.UTC).isoformat(), 'name': title, 'movementSets': [],
                                   'duration': minutes * 60, 'totalVolume': pounds}, [])
                            for n, (when, title, minutes, pounds) in enumerate(rows)]), gym_lab.ZONE, now)


def of(kept=(), found=None, here=BOTH, goals=None, now=gym_lab.NOW, ended=None):
    return week.week(list(kept), [row['ended'] for row in kept] if ended is None else ended, found, KINDS, here, goals or {}, now)


def figures(found):
    return [(row['text'], row['word']) for row in found['figures']]


class Week(unittest.TestCase):
    maxDiff = None

    def test_all_of_it(self):
        """The example of the design: two lifts, two rides."""
        rides = [done(at(30), 45, ident='ride-1', workJoules=468060, measuredMs=2690000, distanceMeters=24300, averageCadence=84),
                 done(at(28), 51, ident='ride-2', workJoules=500000, distanceMeters=25000)]
        rows = lifts((at(29, 6), 'Upper Body', 44, 8640), (at(31, 6), 'Leg Day', 49, 9200), (at(23, 6), 'Pull', 52, 10240), (at(17, 6), 'Core', 28, 4380))
        found = of(rides, rows, goals={'peloton-bike': 120})
        self.assertEqual(found['version'], 1)
        self.assertEqual(found['total'], {'sessions': 4, 'minutes': 189, 'activeDays': 4, 'streakWeeks': 3})
        self.assertEqual(found['figures'], [{'value': 17840, 'text': '17.8K', 'word': 'lb lifted', 'kind': 'tonal'},
                                            {'value': 96, 'text': '96', 'word': 'min ridden', 'kind': 'peloton-bike'},
                                            {'value': 4, 'text': '4', 'word': 'active days'}])
        self.assertEqual(found['kinds'], [
            {'kind': 'tonal', 'sessions': 2, 'minutes': 93, 'metrics': {'volumeLb': 17840}},
            {'kind': 'peloton-bike', 'sessions': 2, 'minutes': 96, 'metrics': {'distanceMeters': 49300, 'workJoules': 968060}, 'goalMinutes': 120}])
        self.assertEqual(found['marks'], {'tonal': 'lift', 'peloton-bike': 'ride'})
        self.assertEqual([(row['date'], row['kinds'], row['minutes']) for row in found['days']], [
            ('2026-12-28', ['peloton-bike'], 51), ('2026-12-29', ['tonal'], 44), ('2026-12-30', ['peloton-bike'], 45),
            ('2026-12-31', ['tonal'], 49), ('2027-01-01', [], 0), ('2027-01-02', [], 0), ('2027-01-03', [], 0)])
        self.assertEqual([(row['kind'], row['title'], row['at'], row['minutes'], row['facts']) for row in found['recent'][:2]], [
            ('tonal', 'Leg Day', '2026-12-31T06:00:00-06:00', 49, ['49 min', '9,200 lb']),
            ('peloton-bike', 'Coast Road', '2026-12-30T18:00:00-06:00', 45, ['45 min', '15.1 mi', '174 W'])])
        self.assertEqual([row['id'] for row in found['recent'] if row['kind'] == 'peloton-bike'], ['ride-1', 'ride-2'])

    def test_empty(self):
        found = of(here=[])
        self.assertEqual(found['total'], {'sessions': 0, 'minutes': 0, 'activeDays': 0, 'streakWeeks': 0})
        self.assertEqual((figures(found), found['kinds'], found['recent'], found['marks']), ([('0', 'active days')], [], [], {}))
        self.assertEqual(len(found['days']), 7)
        self.assertEqual(figures(of(found=lifts())), [('0', 'lb lifted'), ('0', 'min ridden'), ('0', 'active days')])

    def test_monday_morning(self):
        now = at(28, 0, 1)
        found = of([done(at(27, 23, 59))], lifts((at(25, 6), 'Leg Day', 49, 9200), now=now), now=now)
        self.assertEqual(figures(found), [('0', 'lb lifted'), ('0', 'min ridden'), ('0', 'active days')])
        self.assertEqual(found['days'][0], {'date': '2026-12-28', 'kinds': [], 'minutes': 0})
        self.assertEqual(found['total']['streakWeeks'], 1)              # the new week can still get its first workout
        self.assertEqual(len(found['recent']), 2)
        self.assertEqual(of([done(at(28, 0, 0))], now=now)['days'][0]['kinds'], ['peloton-bike'])

    def test_the_clock_changes(self):
        """Sunday, November 1, 2026 has 25 hours in Menominee, Sunday, March 14, 2027 has 23."""
        for now, last in ((at(1, 23, 45, 11), 25), (at(14, 23, 45, 3, 2027), 23)):
            sunday = now.replace(hour=0, minute=0)
            self.assertEqual((dt.datetime.fromtimestamp(now.timestamp(), dt.UTC) - dt.datetime.fromtimestamp(sunday.timestamp(), dt.UTC)),
                             last * HOUR - 15 * MINUTE)
            found = of([done(now, 10, ident='late'), done(sunday, 10, ident='early'), done(sunday - DAY, 10, ident='before')], now=now)
            self.assertEqual([row['minutes'] for row in found['days']], [0, 0, 0, 0, 0, 10, 20])
            self.assertEqual(found['days'][6]['date'], now.date().isoformat())
            self.assertEqual(found['recent'][0]['at'], now.isoformat())
            monday = dt.datetime.combine(now.date() + DAY, dt.time(), gym_lab.ZONE)
            self.assertEqual([row['minutes'] for row in of([done(monday - MINUTE, 10)], now=monday)['days']], [0] * 7)

    def test_the_trainer_has_never_answered(self):
        found = of([done(at(30), 45)], None)
        self.assertEqual(figures(found), [('—', 'lb lifted'), ('45', 'min ridden'), ('1', 'active day')])
        self.assertEqual(found['figures'][0]['value'], 0)
        self.assertEqual(found['total']['sessions'], 1)

    def test_only_a_bike(self):
        found = of([done(at(30), 45), done(at(30, 20), 20)], None, ['peloton-bike'])
        self.assertEqual(figures(found), [('65', 'min ridden'), ('1', 'active day')])
        self.assertEqual(found['marks'], {'peloton-bike': 'ride'})

    def test_a_third_machine(self):
        """The two that were used most in the last four weeks, in the order they came into the house."""
        here = [*BOTH, 'walking-pad']
        walks = [done(at(day), 50, 'walking-pad', 'w%d' % day, distanceMeters=3000) for day in (8, 9, 10, 11, 29)]
        rows = lifts((at(28, 6), 'Leg Day', 49, 9200))
        found = of([*walks, done(at(29, 19), 30)], rows, here)
        self.assertEqual(figures(found), [('9,200', 'lb lifted'), ('50', 'min walked'), ('2', 'active days')])
        self.assertEqual([row['kind'] for row in found['kinds']], here)
        self.assertEqual(found['days'][1]['kinds'], ['peloton-bike', 'walking-pad'])
        self.assertEqual(found['marks']['walking-pad'], 'walk')
        self.assertEqual(found['recent'][0]['facts'], ['30 min'])
        self.assertEqual(found['recent'][1]['facts'], ['50 min', '1.9 mi'])
        before = [dict(row, ended=ms(at(6, 23, 59)) - n) for n, row in enumerate(walks)]     # the Sunday before those four weeks
        self.assertEqual(figures(of([*before, done(at(29), 30)], rows, here))[:2], [('9,200', 'lb lifted'), ('30', 'min ridden')])
        first = [dict(row, ended=ms(at(7, 0, 0)) + n) for n, row in enumerate(walks)]        # the Monday they begin
        self.assertEqual(figures(of([*first, done(at(29), 30)], rows, here))[:2], [('9,200', 'lb lifted'), ('0', 'min walked')])

    def test_nothing_used_yet(self):
        self.assertEqual(figures(of(found=lifts(), here=['tonal', 'rower', 'peloton-bike']))[:2], [('0', 'lb lifted'), ('0', 'min rowed')])

    def test_a_lift_and_a_ride_on_one_day(self):
        found = of([done(at(29, 19), 30)], lifts((at(29, 6), 'Upper Body', 44, 8640)))
        self.assertEqual(found['days'][1], {'date': '2026-12-29', 'kinds': ['tonal', 'peloton-bike'], 'minutes': 74})
        self.assertEqual(found['total'], {'sessions': 2, 'minutes': 74, 'activeDays': 1, 'streakWeeks': 1})
        self.assertEqual([row['kind'] for row in found['recent']], ['peloton-bike', 'tonal'])

    def test_rounding(self):
        """Milliseconds are added first, then rounded, half up, as on the bike and the phone."""
        found = of([done(at(28), 29.5), done(at(29), 29.5, ident='b')], here=['peloton-bike'])
        self.assertEqual((found['total']['minutes'], figures(found)[0][0]), (59, '59'))
        self.assertEqual([row['minutes'] for row in found['days'][:2]], [30, 30])
        self.assertEqual([week.mins(ms_) for ms_ in (0, 29999, 30000, 89999, 90000, 150000)], [0, 0, 1, 1, 2, 3])
        self.assertEqual([week.short(n) for n in (0, 999, 1000, 9999, 10000, 17840, 17850, 18000, 123456, 999960)],
                         ['0', '999', '1,000', '9,999', '10K', '17.8K', '17.9K', '18K', '123.5K', '1M'])
        self.assertEqual([week.short(n) for n in (1000000, 1500000, 121200000, 10200000000)],
                         ['1M', '1.5M', '121.2M', '10.2B'])

    def test_total_rounds_once_across_machines(self):
        for minutes, expected in ((29.5, 59), (29.4, 59), (29.25, 59)):
            found = of([done(at(28), minutes), done(at(28, 7), minutes, 'rower', 'row')])
            self.assertEqual((found['total']['minutes'], found['days'][0]['minutes']), (expected, expected))

    def test_more_lifts_than_the_home_page_lists(self):
        rows = [(at(30, hour), 'Lifting', 35, 9000) for hour in range(6, 12)]
        result = of([done(at(29), 60, ident='ride-1'), done(at(31), 60, ident='ride-2')], lifts(*rows))
        self.assertEqual((8, 330), (result['total']['sessions'], result['total']['minutes']))
        self.assertEqual(['ride-2', 'lift5', 'lift4', 'lift3', 'lift2', 'lift1', 'lift0', 'ride-1'], [row['id'] for row in result['recent']])

    def test_long_ago_lifts_and_a_ride_make_one_streak(self):
        weeks = [(gym_lab.NOW - 7 * DAY * n, 'Lifting', 35, 9000) for n in range(70)]
        self.assertEqual(70, of(found=lifts(*weeks))['total']['streakWeeks'])
        bridge, *_ = weeks.pop(58)
        self.assertEqual(58, of(found=lifts(*weeks))['total']['streakWeeks'])
        self.assertEqual(70, of([done(bridge)], lifts(*weeks))['total']['streakWeeks'])

    def test_the_newest_ten_by_time(self):
        elsewhere = dt.timezone(dt.timedelta(hours=9))
        rows = lifts((at(30, 18).astimezone(elsewhere), 'Away from home', 30, 5000), (at(29, 6), 'Pull', 52, 10240))
        found = of([done(at(30, 17), ident='before'), done(at(30, 19), ident='after'), *(done(at(n), ident='r%d' % n) for n in range(1, 13))], rows)
        self.assertEqual([row['id'] or row['title'] for row in found['recent']][:4],
                         ['after', rows['recent'][0]['id'], 'before', rows['recent'][1]['id']])
        self.assertEqual(found['recent'][1]['at'], '2026-12-30T18:00:00-06:00')
        self.assertEqual(len(found['recent']), 10)

    def test_a_machine_that_is_gone(self):
        """Its workouts stay in the week, its goal does not."""
        found = of([done(at(30), 45, 'rower', distanceMeters=9000, averageCadence=24.4)], lifts(), BOTH, {'rower': 60})
        self.assertEqual(figures(found), [('0', 'lb lifted'), ('45', 'min rowed'), ('1', 'active day')])
        self.assertEqual(found['kinds'], [{'kind': 'rower', 'sessions': 1, 'minutes': 45, 'metrics': {'distanceMeters': 9000}}])
        self.assertEqual((found['marks']['rower'], found['recent'][0]['facts']), ('row', ['45 min', '9,000 m', '24 spm']))

    def test_a_kind_nobody_knows(self):
        found = of([done(at(30), 45, 'trampoline')], None, ['trampoline'])
        self.assertEqual((figures(found)[0], found['marks']), (('45', 'min trained'), {'trampoline': 'other'}))

    def test_weeks_in_a_row(self):
        def streak(*days, rows=None):
            return of(found=rows, ended=[ms(day) for day in days])['total']['streakWeeks']
        self.assertEqual(streak(), 0)
        self.assertEqual(streak(at(28)), 1)
        self.assertEqual(streak(at(21)), 1)
        self.assertEqual(streak(at(20)), 0)
        self.assertEqual(streak(at(28), at(27), at(14), at(13)), 4)
        self.assertEqual(streak(at(28), at(27), at(13)), 2)
        self.assertEqual(streak(at(28), at(14), rows=lifts((at(24), 'Pull', 52, 10240))), 3)
        self.assertEqual(streak(*(gym_lab.NOW - 7 * n * DAY for n in range(60))), 60)

    def test_a_goal_without_a_ride(self):
        found = of(found=lifts(), goals={'peloton-bike': 120})
        self.assertEqual(found['kinds'], [{'kind': 'peloton-bike', 'sessions': 0, 'minutes': 0, 'metrics': {}, 'goalMinutes': 120}])

    def test_when(self):
        today = gym_lab.NOW.date()
        self.assertEqual([week.when(today - n * DAY, today) for n in (-1, 0, 1, 2, 6, 7, 300, 365)], [
            'today', 'today', 'yesterday', 'on Tuesday', 'on Friday', 'on Dec 24', 'on Mar 6', 'on Dec 31, 2025'])

    def test_every_fact_has_words(self):
        metrics = {'volumeLb': 9200, 'distanceMeters': 16093.44, 'workJoules': 468060, 'measuredMs': 2690000, 'averageCadence': 84,
                   'climbMeters': 100}
        self.assertEqual({name: say(45, metrics) for name, say in week.SHOW.items()}, {
            'minutes': '45 min', 'pounds': '9,200 lb', 'miles': '10.0 mi', 'meters': '16,093 m', 'watts': '174 W', 'strokes': '84 spm',
            'climb': '328 ft'})
        self.assertEqual([say(45, {}) for say in week.SHOW.values()], ['45 min'] + [''] * 6)


if __name__ == '__main__':
    unittest.main()
