"""The Daily Lift runner's parts on their own: plan policy and prompts, state files, and the model client.
Synthetic data only."""
import datetime as dt
import io
import json
import os
import shutil
import stat
import tempfile
import unittest
from unittest import mock

from tests import fake_model as fm
from workout_mcp import daily_policy as rules
from workout_mcp import daily_state
from workout_mcp.daily_config import MODEL_SPEC, POLICY_SPEC, Section, defaults, load_settings
from workout_mcp.log import Logger
from workout_mcp.model_client import ModelClient, ModelError

TODAY = dt.date(2030, 6, 12)
IDS = ['id-%s' % letter for letter in 'abcdefgh']


def policy(**changes):
    return Section(dict(defaults(POLICY_SPEC), **changes))


def row(movement_id, days_ago=1, **changes):
    out = {'movementId': movement_id, 'name': 'Name ' + movement_id, 'muscleGroups': ['Group 1'],
           'onMachine': True, 'countReps': True, 'canPlan': True, 'totalSets': 10, 'latest1RMLb': 50,
           'lastDone': (TODAY - dt.timedelta(days=days_ago)).isoformat(), 'accessory': 'Accessory 1'}
    out.update(changes)
    return out


def plan(ids=IDS[:3], rounds=3, reps=10, rest=45):
    return {'title': 'A plan', 'description': 'Plain words.',
            'blocks': [{'rounds': rounds, 'restSec': rest,
                        'items': [{'movementId': m, 'reps': reps, 'restSec': rest} for m in pair]}
                       for pair in ((ids[0], ids[1]), (ids[2], ids[0]), (ids[1], ids[2]))]}


class Candidates(unittest.TestCase):
    def test_only_plannable_movements(self):
        found = [row(IDS[0]), row(IDS[1], canPlan=False), row(IDS[2], onMachine=None), row(IDS[3], countReps=False),
                 row(IDS[4], latest1RMLb=0), row(IDS[5], totalSets=0), row('bad id with spaces'), row(IDS[6], 3),
                 row(IDS[7], 2, latest1RMLb=None), 'not a row']
        chosen, notes = rules.select_candidates(found, policy(min_candidates=1, rest_worked_days=0), TODAY)
        self.assertEqual([c.movement_id for c in chosen], [IDS[0], IDS[6]])
        self.assertEqual(notes, [])

    def test_older_movements_only_when_needed_and_a_cap(self):
        found = [row(IDS[0], 2), row(IDS[1], 200), row(IDS[2], 300)]
        chosen, notes = rules.select_candidates(found, policy(candidate_days=90, min_candidates=3), TODAY)
        self.assertEqual([c.movement_id for c in chosen], IDS[:3])
        self.assertIn('older ones are candidates too', notes[0])
        chosen, _ = rules.select_candidates(found, policy(candidate_days=90, min_candidates=1), TODAY)
        self.assertEqual([c.movement_id for c in chosen], [IDS[0]])
        many = [row('m%02d' % n, n) for n in range(50)]
        chosen, notes = rules.select_candidates(many, policy(max_candidates=40), TODAY)
        self.assertEqual(len(chosen), 40)
        self.assertEqual(chosen[0].movement_id, 'm00')
        self.assertTrue(any('most recently done' in n for n in notes))


class Schema(unittest.TestCase):
    def walk(self, node):
        yield node
        for key in ('properties', 'items'):
            child = node.get(key)
            if isinstance(child, dict) and key == 'properties':
                for value in child.values():
                    yield from self.walk(value)
            elif isinstance(child, dict):
                yield from self.walk(child)

    def test_strict_shape_and_no_load_fields(self):
        candidates, _ = rules.select_candidates([row(m) for m in IDS[:4]], policy(), TODAY)
        schema = rules.plan_schema(candidates, policy())
        objects = [n for n in self.walk(schema) if n.get('type') == 'object']
        self.assertEqual(len(objects), 3)
        for node in objects:
            self.assertIs(node['additionalProperties'], False)
            self.assertEqual(sorted(node['required']), sorted(node['properties']))
            for key in node['properties']:
                self.assertFalse(rules.plans.is_load_key(key), key)
        item = schema['properties']['blocks']['items']['properties']['items']['items']
        self.assertEqual(item['properties']['movementId']['enum'], IDS[:4])
        self.assertEqual(rules.response_format(schema, 'json_schema')['json_schema']['strict'], True)
        self.assertEqual(rules.response_format(schema, 'json_object'), {'type': 'json_object'})
        self.assertIsNone(rules.response_format(schema, 'none'))

    def test_system_prompt_states_the_policy(self):
        text = rules.system_plan(policy(duration_min=[25, 40], max_sets=30))
        self.assertIn('25 to 40 minutes', text)
        self.assertIn('At most 30 working sets', text)
        self.assertNotRegex(text, r'\{[a-z_]+\}')


class Answers(unittest.TestCase):
    def test_extract(self):
        good = json.dumps(plan())
        for text in (good, '```json\n%s\n```' % good, '<think>hmm {"x": 1}</think>\n' + good,
                     'Here is the plan:\n%s\nThanks.' % good):
            found, why = rules.extract_plan(text)
            self.assertIsNone(why, text[:40])
            self.assertEqual(found, plan())
        for text, words in (('', 'empty'), ('[1, 2]', 'one JSON object'), ('{"title": NaN}', 'not valid JSON'),
                            ('{"title": "cut', 'not valid JSON'), ('x' * 70000, 'too long')):
            found, why = rules.extract_plan(text)
            self.assertIsNone(found)
            self.assertIn(words, why)

    def check(self, answer, **policy_changes):
        candidates, _ = rules.select_candidates([row(m) for m in IDS[:4]], policy(), TODAY)
        rules_now = policy(**policy_changes)
        return rules.policy_problems(answer, candidates, rules_now, rules.plan_schema(candidates, rules_now))

    def test_policy(self):
        self.assertEqual(self.check(plan()), [])
        nested = plan()
        nested['blocks'][1]['items'][0]['weightLb'] = 40
        nested['mode'] = 'x'
        codes = [code for code, _ in self.check(nested)]
        self.assertEqual(codes[0], 'load_field')
        self.assertIn('blocks[1].items[0].weightLb', self.check(nested)[0][1])
        unknown = plan(ids=['id-zzz'] + IDS[1:3])
        message = [m for c, m in self.check(unknown) if c == 'schema'][0]
        self.assertIn('candidate list', message)
        self.assertNotIn('id-a', message)
        self.assertEqual([c for c, _ in self.check(plan(rounds=1, reps=3, rest=0))], ['duration'])
        self.assertIn('per_movement', [c for c, _ in self.check(plan(rounds=5))])
        self.assertIn('sets', [c for c, _ in self.check(plan(), max_sets=10, max_sets_per_movement=5)])
        self.assertEqual([c for c, _ in self.check(dict(plan(), description='see https://example.org'))], ['text'])
        self.assertEqual([c for c, _ in self.check(dict(plan(), title='Tab\x07bell'))], ['text'])
        two = plan(ids=[IDS[0], IDS[1], IDS[0]])
        self.assertIn('movements', [c for c, _ in self.check(two)])

    def test_server_plan_and_shape(self):
        whole = plan()
        whole['blocks'][0]['rounds'] = 3.0
        whole['description'] = '  '
        sent = rules.server_plan(whole)
        self.assertNotIn('description', sent)
        self.assertIs(type(sent['blocks'][0]['rounds']), int)
        shape = rules.plan_shape(plan())
        self.assertEqual(shape, {'blocks': 3, 'items': 6, 'workingSets': 18, 'movements': 3, 'estimatedMin': 31,
                                 'builderMin': 31, 'warmUpSets': 0, 'burnouts': 0, 'dropSets': 0,
                                 'modeMovements': 0})
        self.assertEqual(rules.plan_digest(plan()), rules.plan_digest(json.loads(json.dumps(plan()))))


class Brief(unittest.TestCase):
    def test_deterministic_and_complete(self):
        found = [row(IDS[0], 1, muscleGroups=['Group 1']), row(IDS[1], 4, muscleGroups=['Group 2'])]
        candidates, notes = rules.select_candidates(found, policy(min_candidates=1), TODAY)
        overview = {'days': 28, 'totals': {'workouts': 3, 'activeDays': 3, 'minutes': 90},
                    'daysSinceLastWorkout': 1, 'weeks': [], 'byTargetArea': [], 'preferences': None}
        workouts = {'workouts': [{'date': (TODAY - dt.timedelta(days=1)).isoformat(), 'title': 'Workout\x00 One',
                                  'targetArea': 'Area 1', 'type': 'Type 1', 'durationMin': 30}]}
        args = (TODAY.isoformat(), TODAY.isoformat(), overview, workouts, found, candidates, None, 14, notes)
        text = rules.build_brief(*args)
        self.assertEqual(text, rules.build_brief(*args))
        self.assertIn('Muscle readiness: not available.', text)
        self.assertIn('Group 1 1, Group 2 4', text)
        self.assertIn('- %s: Name %s' % (IDS[0], IDS[0]), text)
        self.assertIn('Workout One', text)
        self.assertNotIn('\x00', text)

    def test_tool_digest_is_bounded(self):
        entries = [('list_workouts', {'profile': 'secret-key', 'days': 7}, 'x' * 5000)] * 5
        text = rules.tool_digest(entries, 3000)
        self.assertLessEqual(len(text), 3100)
        self.assertNotIn('secret-key', text)


class State(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='workout-mcp-state-test-')
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def test_ledger(self):
        folder = os.path.join(self.tmp, 'ledger')
        ledger = daily_state.Ledger(folder, 'profile-x')
        self.assertIsNone(ledger.get('2030-06-12'))
        ledger.put('2030-06-12', status='running', attempts=1)
        ledger.put('2030-06-12', status='created', workoutId='w1')
        entry = daily_state.Ledger(folder, 'profile-x').get('2030-06-12')
        self.assertEqual((entry['status'], entry['attempts'], entry['workoutId']), ('created', 1, 'w1'))
        self.assertEqual(stat.S_IMODE(os.stat(ledger.path).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(folder).st_mode), 0o700)
        self.assertNotIn('profile-x', os.path.basename(ledger.path))
        old = (dt.date.today() - dt.timedelta(days=400)).isoformat()
        ledger.put(old, status='created')
        ledger.put('2030-06-13', status='created')
        with open(ledger.path, encoding='utf-8') as handle:
            self.assertNotIn(old, json.load(handle)['dates'])
        with open(ledger.path, 'w') as handle:
            handle.write('{broken')
        again = daily_state.Ledger(folder, 'profile-x')
        self.assertIsNone(again.get('2030-06-12'))
        self.assertTrue(again.notes)
        self.assertTrue([n for n in os.listdir(folder) if '.unreadable-' in n])

    def test_lock(self):
        path = os.path.join(self.tmp, 'locks', 'a.lock')
        first, second = daily_state.Lock(path), daily_state.Lock(path)
        self.assertTrue(first.acquire())
        self.assertFalse(second.acquire())
        first.release()
        self.assertTrue(second.acquire())
        second.release()

    def test_run_log_masks_and_rotates(self):
        log = daily_state.RunLog(self.tmp)
        log.append({'reason': 'token=abc123secret and 12345678-1234-1234-1234-123456789abc', 'n': 1234567})
        with open(log.path, encoding='utf-8') as handle:
            text = handle.read()
        self.assertNotIn('abc123secret', text)
        self.assertNotIn('12345678-1234', text)
        self.assertIn('1234567', text)                   # numbers that are not text stay numbers
        self.assertEqual(stat.S_IMODE(os.stat(log.path).st_mode), 0o600)
        with open(log.path, 'a') as handle:
            handle.write('x' * (daily_state.RUN_LOG_MAX_BYTES + 1))
        log.append({'n': 2})
        self.assertTrue(os.path.exists(log.path + '.1'))
        with open(log.path, encoding='utf-8') as handle:
            self.assertEqual(json.loads(handle.read()), {'n': 2})

    def test_debug_files(self):
        folder = os.path.join(self.tmp, 'debug')
        for number in range(daily_state.KEEP_DEBUG_FILES + 3):
            path = daily_state.write_debug(folder, 'f%02d.json' % number, {'key': 'the-secret-value'},
                                           secrets=['the-secret-value'])
            os.utime(path, (number, number))
        self.assertEqual(len(os.listdir(folder)), daily_state.KEEP_DEBUG_FILES)
        with open(path, encoding='utf-8') as handle:
            self.assertNotIn('the-secret-value', handle.read())


class ModelClientTests(unittest.TestCase):
    def setUp(self):
        self.model = fm.FakeModel().start()
        self.addCleanup(self.model.close)
        values = dict(defaults(MODEL_SPEC), base_url=self.model.url + '/v1', model=fm.MODEL_ID,
                      health_url=self.model.url + '/health', request_timeout_s=10)
        self.cfg = Section(values)
        self.log = Logger('debug', io.StringIO())
        self.client = ModelClient(self.cfg, fm.SYNTHETIC_KEY, self.log)

    def test_proxies_are_ignored(self):
        dead = 'http://127.0.0.1:9'
        with mock.patch.dict(os.environ, {'HTTP_PROXY': dead, 'http_proxy': dead, 'ALL_PROXY': dead,
                                          'all_proxy': dead, 'NO_PROXY': '', 'no_proxy': ''}):
            client = ModelClient(self.cfg, fm.SYNTHETIC_KEY, self.log)
            self.assertEqual(client.list_models(), [fm.MODEL_ID])

    def test_redirects_are_refused(self):
        self.model.redirect_chat = True
        with self.assertRaises(ModelError) as caught:
            self.client.chat({'messages': [{'role': 'user', 'content': 'hi'}]})
        self.assertEqual((caught.exception.kind, caught.exception.status), ('bad_reply', 307))
        self.assertFalse([r for r in self.model.requests if r['path'].startswith('/elsewhere')])

    def test_key_goes_only_to_the_api(self):
        self.client.health()
        self.client.list_models()
        with self.model.lock:
            seen = {r['path']: r for r in self.model.requests}
        self.assertFalse(seen['/health']['auth'])
        self.assertTrue(seen['/v1/models']['auth_ok'])

    def test_plain_text_health_page(self):
        self.model.health_text = 'Server is running'
        self.assertIsNone(self.client.health())

    def test_errors_and_load(self):
        self.assertTrue(self.client.load())
        self.model.load_route = False
        self.assertFalse(self.client.load())
        bad = ModelClient(self.cfg, 'wrong-key-value', self.log)
        with self.assertRaises(ModelError) as caught:
            bad.list_models()
        self.assertEqual(caught.exception.kind, 'auth')
        self.model.script = [fm.status(503)]
        with self.assertRaises(ModelError) as caught:
            self.client.chat({'messages': []})
        self.assertEqual(caught.exception.kind, 'busy')
        self.model.health_status = 'loading'
        with self.assertRaises(ModelError) as caught:
            self.client.health()
        self.assertEqual(caught.exception.kind, 'busy')
        self.model.script = [fm.slow(2)]
        with self.assertRaises(ModelError) as caught:
            self.client.chat({'messages': []}, timeout=0.5)
        self.assertEqual(caught.exception.kind, 'timeout')

    def test_reply_parsing(self):
        def step(body):
            message = {'role': 'assistant', 'content': [{'type': 'text', 'text': 'part one '},
                                                        {'type': 'text', 'text': 'part two'}],
                       'reasoning_content': 'thinking',
                       'tool_calls': [{'id': '', 'type': 'function',
                                       'function': {'name': 'list_workouts', 'arguments': {'days': 3}}}]}
            return 200, fm.completion(message, 'tool_calls', body), {'Warning': '199 - "grammar not applied"'}, 0
        self.model.script = [step]
        reply = self.client.chat({'messages': [{'role': 'user', 'content': 'hi'}]})
        self.assertEqual(reply.content, 'part one part two')
        self.assertEqual(reply.tool_calls, [{'id': 'call_0', 'name': 'list_workouts', 'arguments': '{"days": 3}'}])
        self.assertEqual(reply.finish_reason, 'tool_calls')
        self.assertTrue(reply.warning)
        self.assertEqual(reply.reasoning_chars, len('thinking'))
        self.assertGreater(reply.prompt_tokens, 0)

    def test_settings_refuse_unsafe_model_urls(self):
        tmp = tempfile.mkdtemp(prefix='workout-mcp-settings-test-')
        self.addCleanup(shutil.rmtree, tmp, True)
        path = os.path.join(tmp, 'daily.json')
        for url, words in (('http://model.example.org/v1', 'plain http'), ('ftp://127.0.0.1/v1', 'http://'),
                           ('http://user:pw@127.0.0.1/v1', 'user name'), ('http://127.0.0.1/v1?x=1', 'query')):
            with open(path, 'w') as handle:
                json.dump({'model': {'base_url': url, 'model': 'm'}}, handle)
            problems = load_settings(path, environ={}).problems
            self.assertTrue(any(words in p for p in problems), (url, problems))


if __name__ == '__main__':
    unittest.main()
