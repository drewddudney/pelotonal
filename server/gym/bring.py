"""Takes in what people did and made before this home had this server: a text file with one JSON object per line.

  {"kind": "movement", "movement": {…}}                        a movement of this home, as GET /v6/api/movements shows one
  {"kind": "workout", "person": "Alex", "summary": {…}, "recording": {…}}     a finished workout with everything about it.
                                                               "source": "home" in the summary if a trainer of this home
                                                               recorded it; without it the phone leaves it out of Apple Health
  {"kind": "own", "person": "Alex", "workout": {…}}            a workout this person made
  {"kind": "shared", "workout": {…}, "shelf": "Classes"}       a workout for everybody. shelf null: only to do it again
  {"kind": "shelf", "person": "Alex", "title": "Short ones", "workouts": [ids]}      a row of the page Explore, in the order of the
                                                               file. person null: for everybody. The workouts come before it
  {"kind": "favorite", "person": "Alex", "type": "workout", "id": …}      what this person saved: a workout or a program
  {"kind": "type", "trainingType": {"id": …, "name": "Mobility"}}         what the trainingTypeIds of workouts mean
  {"kind": "goal", "goal": {"id": …, "name": "Get stronger", "description": …}}      something to train for, for the profiles
  {"kind": "program", "program": {…}, "days": […], "shelf": "Strength"}       a program. shelf null: only in the whole list
  {"kind": "enrollment", "person": "Alex", "enrollment": {…}}  where this person is, or was, in one of them
  {"kind": "profile", "person": "Alex", "profile": {…}}        height, weight, goals and so on

A program has id, name, description, level, weeks, workoutsPerWeek, coachName and goalIds, each of its days id, week, day and the whole workout
(shared, like above). An enrollment has id, programId, startedAt, endedAt (null while it runs), and in done and passed the ids of the
days: whatever is in neither is still to come.

Everything is checked like something the app sends. What is here already is left alone, so a file can be brought again
after a mistake in it was put right.
"""
from collections import Counter
import gzip

from . import starter, weights
from .checks import (Conflict, Refused, dump, line, need, now, number, parse, same, stamp, text, valid_id, when)
from .history import Entry
from .people import spoken

HOME, IMPORTED = 'home', 'imported'                 # where a workout was recorded
KINDS = {'movement': {'movement'}, 'workout': {'person', 'summary', 'recording'}, 'own': {'person', 'workout'},
         'shared': {'workout', 'shelf'}, 'shelf': {'person', 'title', 'workouts'}, 'favorite': {'person', 'type', 'id'},
         'type': {'trainingType'}, 'goal': {'goal'}, 'program': {'program', 'days', 'shelf'}, 'enrollment': {'person', 'enrollment'},
         'profile': {'person', 'profile'}}
PROGRAM = {'id', 'name', 'description', 'level', 'weeks', 'workoutsPerWeek', 'coachName', 'goalIds'}
ENROLLMENT = {'id', 'programId', 'startedAt', 'endedAt', 'done', 'passed'}
MOST = 16 * 1024 * 1024                  # bytes of one line


def _times(row, *keys):
    for key in keys:
        when(row.get(key))


def movement(row):
    """A movement the app can show and the trainer can load."""
    need(isinstance(row, dict), 'A movement')
    valid_id(row.get('id'))
    line(row.get('name'), 200)
    need(all(type(row.get(key)) is bool for key in ('onMachine', 'countReps', 'isTwoSided')), 'onMachine, countReps and isTwoSided')
    need(isinstance(row.get('muscleGroups'), list) and all(isinstance(name, str) for name in row['muscleGroups']), 'muscleGroups')
    machine = row.get('onMachineInfo')
    need(isinstance(machine, dict) and isinstance(machine.get('resistanceType'), str) if row['onMachine'] else machine is None,
         'onMachineInfo belongs to a movement with the trainer')
    return row


def goal(row):
    need(isinstance(row, dict) and row.keys() == {'id', 'name', 'description'}, 'A goal has id, name and description')
    valid_id(row['id'])
    line(row['name'], 60)
    text(row['description'], 500)
    return row


def program(head, days):
    """(the program as the app reads it, its workouts)"""
    need(isinstance(head, dict) and head.keys() == PROGRAM, 'A program has ' + ', '.join(sorted(PROGRAM)))
    valid_id(head['id'])
    line(head['name'], 200)
    text(head['description'], 4000)
    text(head['coachName'], 200)
    need(isinstance(head['goalIds'], list) and all(isinstance(ident, str) for ident in head['goalIds']), 'goalIds')
    need(head['level'] in ('BEGINNER', 'INTERMEDIATE', 'ADVANCED', ''), 'level')
    need(all(type(head[key]) is int and 1 <= head[key] <= most for key, most in (('weeks', 104), ('workoutsPerWeek', 14))),
         'weeks and workoutsPerWeek')
    need(isinstance(days, list) and days and all(isinstance(day, dict) and day.keys() == {'id', 'week', 'day', 'workout'}
                                                 and isinstance(day['workout'], dict) for day in days), 'The days')
    for day in days:
        valid_id(day['id'])
        valid_id(day['workout'].get('id'))
        need(isinstance(day['workout'].get('title'), str) and type(day['workout'].get('duration')) is int, 'title and duration of a workout')
        need(type(day['week']) is type(day['day']) is int and 1 <= day['week'] <= head['weeks'] and 1 <= day['day'] <= 14, 'week and day')
    places = [(day['week'], day['day']) for day in days]
    need(places == sorted(set(places)) and len({day['id'] for day in days}) == len(days), 'The days come one after another')
    workouts = {day['workout']['id']: day['workout'] for day in days}
    need(all(same(day['workout'], workouts[day['workout']['id']]) for day in days), 'Two workouts have the same id')
    rows = [(day['id'], day['week'], day['day'], day['workout']) for day in days]
    return starter.program({key: head[key] for key in head if key not in ('coachName', 'goalIds')}, rows,
                           coachName=head['coachName'], goalIds=head['goalIds']), list(workouts.values())


def _groups(rows):
    need(isinstance(rows, list) and all(isinstance(group, dict) and isinstance(group.get('sets'), list) for group in rows),
         'movementSets')
    for group in rows:
        valid_id(group.get('movementId'))
        text(group.get('movementName'), 200)
        for done in group['sets']:
            need(isinstance(done, dict), 'A set')
            if done.get('beginTime') is not None:        # one without a time was skipped
                _times(done, 'beginTime', 'endTime')
    return rows


def workout(uid, summary, recording):
    """(summary, heart rates, recording, lifts for the starting weights) of one finished workout, for one person."""
    need(isinstance(summary, dict) and isinstance(recording, dict), 'A summary and a recording')
    need(valid_id(summary.get('id')) == recording.get('id'), 'The recording belongs to another workout')
    valid_id(summary.get('workoutId'))
    text(summary.get('name'), 200)
    _times(summary, 'UTCTimestamp', 'endTime')
    need(when(summary['UTCTimestamp']) <= when(summary['endTime']) <= now(), 'The workout is not over')
    need(all(number(summary.get(key)) and summary[key] >= 0 for key in ('duration', 'totalReps', 'totalVolume')),
         'duration, totalReps and totalVolume')
    sets = recording.get('workoutSetActivity') or []
    need(isinstance(sets, list) and all(isinstance(done, dict) for done in sets), 'workoutSetActivity')
    for done in sets:
        valid_id(done.get('id'))
        valid_id(done.get('movementId'))
    need(summary.get('source', IMPORTED) in (HOME, IMPORTED), 'source')
    heart = summary.get('workoutHeartRate')
    need(heart is None or isinstance(heart, dict), 'workoutHeartRate')
    summary = {key: value for key, value in summary.items() if key != 'workoutHeartRate'}
    summary.update(userId=uid, movementSets=_groups(summary.get('movementSets') or []))
    summary.setdefault('source', IMPORTED)
    recording = dict(recording, userId=uid, workoutSetActivity=[dict(done, userId=uid) for done in sets])
    lifts = weights.lifts({}, {done['id']: done for done in sets})
    for row in lifts:
        when(row['end'])
    Entry(summary, lifts)                                # whatever is wrong with it shows here and not on a page later
    return summary, heart, recording, lifts


class Bring:
    def __init__(self, gym):
        self.gym, self.count = gym, Counter()
        self._names = {}
        for row in gym.people.directory():
            self._names.update({row['id']: row['nativeUserId'], spoken(row['displayName']): row['nativeUserId']})

    def _person(self, name):
        found = self._names.get(name) or self._names.get(spoken(name)) if isinstance(name, str) else None
        need(found, 'Nobody here is called %s' % name)
        return found

    def _one(self, row):
        need(isinstance(row, dict) and set(row) - {'kind'} == KINDS.get(row.get('kind')), 'Not something this server takes in')
        if row['kind'] == 'movement':
            return self.gym.library.add_movement(movement(row['movement']))
        if row['kind'] == 'shared':
            need(isinstance(row['workout'], dict), 'A workout')
            valid_id(row['workout'].get('id'))
            return self.gym.library.share(row['workout'], None if row['shelf'] is None else line(row['shelf'], 60))
        if row['kind'] == 'goal':
            return self.gym.library.add_goal(goal(row['goal']))
        if row['kind'] == 'type':
            need(isinstance(row['trainingType'], dict) and row['trainingType'].keys() == {'id', 'name'}, 'A type has id and name')
            return self.gym.library.add_training_type({'id': valid_id(row['trainingType']['id']), 'name': line(row['trainingType']['name'], 60)})
        if row['kind'] == 'shelf':
            idents = row['workouts']
            need(isinstance(idents, list) and 0 < len(idents) <= 200 and len(set(map(str, idents))) == len(idents), 'Up to 200 workouts, each once')
            return self.gym.library.add_shelf(None if row['person'] is None else self._person(row['person']), line(row['title'], 60),
                                              [valid_id(ident) for ident in idents])
        if row['kind'] == 'program':
            return self.gym.library.add_program(*program(row['program'], row['days']),
                                                None if row['shelf'] is None else line(row['shelf'], 60))
        uid = self._person(row['person'])
        if row['kind'] == 'favorite':
            need(row['type'] in ('workout', 'program'), 'type is workout or program')
            return self.gym.library.add_favorite(uid, row['type'], valid_id(row['id']))
        if row['kind'] == 'enrollment':
            return self._enrollment(uid, row['enrollment'])
        if row['kind'] == 'workout':
            return self.gym.recordings.bring(uid, *workout(uid, row['summary'], row['recording']))
        if row['kind'] == 'own':
            need(isinstance(row['workout'], dict), 'A workout')
            made = stamp(when(row['workout'].get('createdAt')))
            body = {key: value for key, value in row['workout'].items() if key != 'createdAt'}
            return self.gym.library.create(uid, dict(body, userId=uid), made=made)[1]
        need(isinstance(row['profile'], dict), 'A profile')
        before, changes = self.gym.accounts.profile(uid), dict(row['profile'])
        goals = changes.pop('goals', None)
        if goals is not None:
            self.gym.accounts.set_goals(uid, goals)
        if changes:
            self.gym.accounts.change(uid, changes)
        return not same(before, self.gym.accounts.profile(uid))

    def _enrollment(self, uid, row):
        need(isinstance(row, dict) and row.keys() == ENROLLMENT, 'An enrollment has ' + ', '.join(sorted(ENROLLMENT)))
        days = {day['id'] for day in self.gym.programs.days(row['programId'])}
        done, passed = row['done'], row['passed']
        need(isinstance(done, list) and isinstance(passed, list) and all(isinstance(day, str) for day in done + passed)
             and len(set(done + passed)) == len(done + passed) and days.issuperset(done + passed), 'The days done and passed')
        began, ended = when(row['startedAt']), None if row['endedAt'] is None else when(row['endedAt'])
        need(began <= (ended or now()) <= now(), 'It ends after it began')
        return self.gym.programs.bring(uid, valid_id(row['id']), row['programId'], stamp(began), ended and stamp(ended), done, passed)

    def file(self, path):
        """{kind: how many are new}, and how many were here already under None. Stops at the first line that is not right."""
        with (gzip.open if str(path).endswith('.gz') else open)(path, 'rb') as rows:
            for place in range(1, 1 << 40):
                raw = rows.readline(MOST + 1)
                if not raw:
                    return self.count
                if not raw.strip():
                    continue
                try:
                    need(len(raw) <= MOST, 'Longer than anything this server takes in')
                    row = parse(raw)
                    self.count[row['kind'] if self._one(row) else None] += 1
                except Refused as error:
                    raise ValueError('Line %d: %s. The lines before it are in.' % (place, error.words)) from error
                except (AttributeError, KeyError, TypeError) as error:
                    raise ValueError('Line %d has another form: %r. The lines before it are in.' % (place, error)) from error
