"""Notes for the Daily Lift planner (planner_notes): the per-profile store, term matching, leaving movements out of
the candidates, the brief lines and the runner using them. Synthetic data only; no network."""
import datetime as dt
import os
import stat
import tempfile
import unittest

from tests import support  # noqa: F401  (puts the package on sys.path)
from tests import fake_model as fm
from tests.test_daily import DailyBase
from tests.test_modes import GOOD
from workout_mcp import daily_policy as rules
from workout_mcp import planner_notes as pn

TODAY = dt.datetime.now(dt.timezone.utc).date().isoformat()       # the test settings plan in UTC


def note(text, avoid=(), prefer=(), first=None, days=7, at=None):
    made = pn.new_note(text, list(avoid), list(prefer), first or TODAY, days)
    if at:
        made['at'] = at
    return made


class Store(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp()

    def test_add_load_remove_and_expiry(self):
        self.assertEqual(pn.load(self.tmp, 'alpha'), [])
        knees = pn.add(self.tmp, 'alpha', note('Knees sore after lunges', avoid=['lunges'], at='2032-01-02T10:00:00Z'),
                       TODAY)
        arms = pn.add(self.tmp, 'alpha', note('More arm work', prefer=['biceps curl'], days=1,
                                              at='2032-01-03T10:00:00Z'), TODAY)
        loaded = pn.load(self.tmp, 'alpha')
        self.assertEqual([n['id'] for n in loaded], [arms['id'], knees['id']])           # newest first
        self.assertEqual(pn.view(loaded[0])['until'], TODAY)                               # days=1: only the next one
        path = pn.path_of(self.tmp, 'alpha')
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)
        self.assertNotIn('alpha', path)                                                    # a reference, not the key
        self.assertEqual(pn.load(self.tmp, 'beta'), [])                                    # another person's file
        # the same text again replaces the old note
        again = pn.add(self.tmp, 'alpha', note('knees sore after lunges', avoid=['lunges'], days=14), TODAY)
        self.assertEqual(len(pn.load(self.tmp, 'alpha')), 2)
        self.assertIn(again['id'], [n['id'] for n in pn.load(self.tmp, 'alpha')])
        gone = pn.remove(self.tmp, 'alpha', [arms['id'], 'n_00000000'], TODAY)
        self.assertEqual([n['id'] for n in gone], [arms['id']])
        # expired notes are not current, and the next write drops them
        tomorrow = (dt.date.fromisoformat(TODAY) + dt.timedelta(days=30)).isoformat()
        self.assertEqual(pn.current(pn.load(self.tmp, 'alpha'), tomorrow), [])
        pn.add(self.tmp, 'alpha', note('Short on time this week', first=tomorrow), tomorrow)
        self.assertEqual([n['text'] for n in pn.load(self.tmp, 'alpha')], ['Short on time this week'])

    def test_bad_files_and_limits(self):
        path = pn.path_of(self.tmp, 'alpha')
        os.makedirs(os.path.dirname(path))
        with open(path, 'w') as handle:
            handle.write('{"v": 1, "notes": [{"id": "x"}, 5]}')
        self.assertEqual(pn.load(self.tmp, 'alpha'), [])
        with open(path, 'w') as handle:
            handle.write('not json')
        self.assertEqual(pn.load(self.tmp, 'alpha'), [])
        for i in range(pn.MAX_KEPT + 5):
            pn.add(self.tmp, 'alpha', note('note %d' % i, at='2032-01-01T00:00:%02dZ' % (i % 60)), TODAY)
        self.assertEqual(len(pn.load(self.tmp, 'alpha')), pn.MAX_KEPT)
        self.assertEqual(len(pn.for_date(pn.load(self.tmp, 'alpha'), TODAY)), pn.MAX_USED)

    def test_new_note(self):
        self.assertIsNone(pn.new_note('  ', [], [], TODAY, 7))
        made = pn.new_note('', ['Lunges', 'lunges', ' '], ['Biceps Curl'], TODAY, 0)
        self.assertEqual(made['avoid'], ['Lunges'])
        self.assertEqual(made['text'], 'Leave out lunges; more biceps curl')
        self.assertEqual(made['until'], (dt.date.fromisoformat(TODAY) + dt.timedelta(days=pn.DEFAULT_DAYS - 1)).isoformat())
        long = pn.new_note('word ' * 100, [], [], TODAY, 99)
        self.assertLessEqual(len(long['text']), pn.TEXT_MAX)
        self.assertTrue(long['text'].endswith('…'))
        self.assertEqual(long['until'], (dt.date.fromisoformat(TODAY) + dt.timedelta(days=pn.DEFAULT_DAYS - 1)).isoformat())
        self.assertTrue(pn.ID_RE.match(made['id']))
        tomorrow = (dt.date.fromisoformat(TODAY) + dt.timedelta(days=1)).isoformat()
        once = pn.new_note('Easier next time', [], [], TODAY, 1, last_day_at_least=tomorrow)
        self.assertEqual((once['from'], once['until']), (TODAY, tomorrow))
        week = pn.new_note('Easier this week', [], [], TODAY, 7, last_day_at_least=tomorrow)
        self.assertEqual(week['until'], (dt.date.fromisoformat(TODAY) + dt.timedelta(days=6)).isoformat())

    def test_matching(self):
        self.assertTrue(pn.matches('lunges', 'Racked Reverse Lunge'))
        self.assertTrue(pn.matches('Bench Press', 'Incline Bench Press'))
        self.assertTrue(pn.matches('presses', 'Overhead Press'))
        self.assertTrue(pn.matches('crunches', 'Bicycle Crunch'))
        self.assertTrue(pn.matches('biceps curls', 'Biceps Curl'))
        self.assertFalse(pn.matches('row', 'Arrow Raise'))
        self.assertFalse(pn.matches('front squat', 'Goblet Squat'))
        self.assertFalse(pn.matches('', 'Goblet Squat'))


def cand(letter, name):
    return rules.Candidate('id-' + letter, name, ['Group A'], 3, 10, None)


class Planner(unittest.TestCase):
    def setUp(self):
        self.pool = [cand('a', 'Goblet Squat'), cand('b', 'Racked Reverse Lunge'), cand('c', 'Alternating Lunge'),
                     cand('d', 'Romanian Deadlift'), cand('e', 'Calf Raise')]

    def test_leave_out_with_a_floor(self):
        said = [note('Knees sore', avoid=['lunges']), note('No squats', avoid=['squat'])]
        kept, left, skipped = rules.leave_out(self.pool, said, need=3)
        self.assertEqual(sorted(left), ['Alternating Lunge', 'Racked Reverse Lunge'])
        self.assertEqual(skipped, ['squat'])                    # 2 would be left: below the floor of 3, so kept
        self.assertEqual([c.name for c in kept], ['Goblet Squat', 'Romanian Deadlift', 'Calf Raise'])
        same, none_left, none_kept = rules.leave_out(self.pool, [note('Shoulders fine', avoid=['shoulder press'])], 3)
        self.assertEqual((len(same), none_left, none_kept), (5, [], []))

    def test_brief_lines(self):
        said = [note('Knees sore after lunges; keep knee-heavy work light', avoid=['lunges'],
                     at='2032-12-10T23:05:00Z'),
                note('More calves', prefer=['calf raise', 'tibialis'], at='2032-12-09T08:00:00Z')]
        lines = rules.person_note_lines(said, self.pool, left=['Racked Reverse Lunge'], kept=['squat'])
        text = '\n'.join(lines)
        self.assertIn('What the person told their coach', text)
        self.assertIn('- 2032-12-10: Knees sore after lunges; keep knee-heavy work light.', text)
        self.assertIn('More calves. Wants more of: Calf Raise.', text)
        self.assertIn('Left out of the candidates because of these notes: Racked Reverse Lunge.', text)
        self.assertIn('Not left out (too few movements would remain): squat', text)
        self.assertEqual(rules.person_note_lines([], self.pool), [])
        # dated in the household's zone: 02:24 UTC on the 11th is the evening of the 10th six hours west
        late = note('Lower back tight', at='2032-12-11T02:24:17Z')
        west = dt.timezone(dt.timedelta(hours=-6))
        self.assertIn('- 2032-12-10: Lower back tight.', rules.person_note_lines([late], self.pool, zone=west))
        self.assertIn('- 2032-12-11: Lower back tight.', rules.person_note_lines([late], self.pool))


class RunnerUsesNotes(DailyBase):
    """The runner reads the notes of the profile it plans, for the date it plans."""

    def plan_once(self, **policy):
        self.companion.use_settings('same', goal='muscle', minutes=(10, 20))
        self.model.script = [fm.text('A short note.'), fm.plan_from(GOOD)]
        data = self.settings_data(policy=policy) if policy else self.settings_data()
        run = self.run_daily('--dry-run', data=data)
        self.assertEqual(run.code, 0, run.err)
        brief = '\n'.join(m['content'] for c in self.model.chats() for m in c['messages']
                          if isinstance(m.get('content'), str))
        return run, brief

    def test_notes_reach_only_their_profile_and_date(self):
        state = self.settings_data()['state_dir']
        pn.add(state, 'alpha', note('Knees sore after lunges', avoid=['movement a']), TODAY)
        pn.add(state, 'alpha', note('Old note', first='2020-01-01', days=3), TODAY)       # expired: not used
        pn.add(state, 'beta', note('Someone else entirely'), TODAY)                        # another person
        run, brief = self.plan_once()
        self.assertIn('Knees sore after lunges.', brief)
        self.assertNotIn('Old note', brief)
        self.assertNotIn('Someone else entirely', brief)
        # only 3 candidates: leaving Movement A out would leave too few, so it stays (and the brief says so)
        self.assertIn('Not left out (too few movements would remain): movement a', brief)
        self.assertIn('1 note from the person for the planner', run.out + run.err)

    def test_switched_off(self):
        state = self.settings_data()['state_dir']
        pn.add(state, 'alpha', note('Knees sore after lunges'), TODAY)
        _, brief = self.plan_once(planner_notes=False)
        self.assertNotIn('Knees sore', brief)


if __name__ == '__main__':
    unittest.main()
