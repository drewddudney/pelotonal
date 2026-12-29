"""The Daily Lift runner end to end: a synthetic OpenAI-compatible model server (tests/fake_model.py), a synthetic
companion API (tests/fakes.py) and the real MCP server, which the runner starts as a child process over stdio.

Every failure path must keep what the trainer shows: no Daily Lift write reaches the companion, and the exit code and
the run log say why. Nothing here is real: ids, names, keys and tokens are made up.
"""
import io
import json
import os
import plistlib
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

from tests import fake_model as fm
from tests.fakes import SYNTHETIC_TOKEN, FakeCompanion, M, base_env, sid, today_utc
from tests.support import PACKAGE_ROOT
from tests.test_py39 import PY39
from workout_mcp import daily, daily_state
from workout_mcp.daily_config import load_settings
from workout_mcp.daily_policy import MODEL_TOOLS, WRITE_TOOLS
from workout_mcp.log import Logger

CANDIDATES = {M['A'], M['B'], M['G']}   # profile alpha's on-machine, rep-counted movements with a recorded weight
WRITE_PATH = re.compile(r'^/v1/profiles/[^/]+/daily-lift/[0-9]{4}-[0-9]{2}-[0-9]{2}$')


def private_file(folder, name, text):
    path = os.path.join(folder, name)
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, 'w') as handle:
        handle.write(text)
    return path


def merge(base, changes):
    for key, value in changes.items():
        if isinstance(value, dict) and isinstance(base.get(key), dict):
            merge(base[key], value)
        else:
            base[key] = value
    return base


def add_to_first_item(**fields):
    def change(plan, ids):
        plan['blocks'][0]['items'][0].update(fields)
        return plan
    return change


class Run:
    def __init__(self, code, out, err):
        self.code, self.out, self.err = code, out, err

    def json(self):
        return json.loads(self.out)


class SlowWrites(FakeCompanion):
    """A companion whose Daily Lift writes answer late (the write itself happens after the delay), or are refused
    with a fixed answer (refuse_writes)."""
    write_delay = 0.0
    refuse_writes = None

    def route(self, method, path, query, body, auth=None, headers=None):
        if self.refuse_writes and method == 'POST' and WRITE_PATH.match(path):
            return self.refuse_writes
        if self.write_delay and method == 'POST' and WRITE_PATH.match(path):
            time.sleep(self.write_delay)
        return super().route(method, path, query, body, auth, headers)


class DailyBase(unittest.TestCase):
    mode = 'v2'

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='workout-mcp-daily-test-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.companion = SlowWrites(self.mode, token=SYNTHETIC_TOKEN).start()
        self.companion.open_workout['alpha'] = False          # the companion says: no workout in progress
        self.addCleanup(self.companion.close)
        self.model = fm.FakeModel().start()
        self.addCleanup(self.model.close)
        self.key_file = private_file(self.tmp, 'model-key', fm.SYNTHETIC_KEY + '\n')
        self.token_file = private_file(self.tmp, 'token', SYNTHETIC_TOKEN + '\n')
        self.env = base_env()
        self.addCleanup(shutil.rmtree, self.env['HOME'], True)
        patcher = mock.patch.dict(os.environ, self.env, clear=True)
        patcher.start()
        self.addCleanup(patcher.stop)
        self.state = os.path.join(self.tmp, 'state')
        self.today = today_utc().isoformat()

    # ------------------------------------------------------------------------------------ running
    def settings_data(self, **changes):
        data = {
            'model': {'base_url': self.model.url + '/v1', 'model': fm.MODEL_ID, 'api_key_file': self.key_file,
                      'health_url': self.model.url + '/health', 'load_endpoint': True, 'wait_minutes': 0,
                      'request_timeout_s': 30, 'chat_retries': 0},
            'mcp': {'env': {'WORKOUT_MCP_URL': self.companion.url, 'WORKOUT_MCP_TOKEN_FILE': self.token_file}},
            'profiles': ['alpha'], 'time_zone': 'UTC', 'state_dir': self.state}
        return merge(data, changes)

    def write_settings(self, data=None, name='daily.json'):
        return private_file(self.tmp, name, json.dumps(self.settings_data() if data is None else data))

    def run_daily(self, *argv, data=None, tweak=None):
        path = self.write_settings(data)
        settings = load_settings(path)
        self.assertEqual(settings.problems, [])
        if tweak:
            tweak(settings)
        args = daily.build_parser().parse_args(['--config', path] + list(argv))
        out, err = io.StringIO(), io.StringIO()
        log = Logger('debug', err, name=daily.PROGRAM)
        log.add_secret(settings.api_key)
        code = daily.Runner(settings, args, log, out).run()
        return Run(code, out.getvalue(), err.getvalue())

    # ------------------------------------------------------------------------------------ what the fakes saw
    def writes(self):
        with self.companion.lock:
            return [r for r in self.companion.requests
                    if r['method'] in ('POST', 'PUT', 'DELETE') and WRITE_PATH.match(r['path'])]

    def companion_requests(self):
        with self.companion.lock:
            return len(self.companion.requests)

    def model_requests(self, path=None):
        with self.model.lock:
            return [r for r in self.model.requests if path is None or r['path'] == path]

    def ledger(self, key='alpha'):
        return daily_state.Ledger(os.path.join(self.state, 'ledger'), key).get(self.today)

    def runs(self):
        path = os.path.join(self.state, 'runs.jsonl')
        if not os.path.exists(path):
            return []
        with open(path, encoding='utf-8') as handle:
            return [json.loads(line) for line in handle]

    def assertKeepsTrainer(self, run, code, outcome):
        """Nothing was written to the companion, and the run ended with this outcome and exit code."""
        self.assertEqual(self.writes(), [])
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (code, outcome), run.err)

    def assign_elsewhere(self):
        self.companion.assigned[('alpha', self.today)] = {
            'date': self.today, 'workoutId': sid('made-elsewhere'), 'assignedAt': None, 'title': 'Made elsewhere',
            'durationSec': 900, 'live': True, 'modelMade': False, 'status': 'planned', 'activityId': None}


class Success(DailyBase):
    def test_good_plan_is_saved_once_and_the_next_run_does_nothing(self):
        run = self.run_daily()
        self.assertEqual(run.code, 0, run.err)
        self.assertEqual(len(self.writes()), 1)
        self.assertIn(('alpha', self.today), self.companion.assigned)
        entry = self.ledger()
        self.assertEqual((entry['status'], entry['attempts']), ('created', 1))
        self.assertIn(': created', run.out)
        record = self.runs()[-1]
        self.assertEqual(record['outcome'], 'created')
        self.assertEqual(record['model']['requests'], 2)
        self.assertGreater(record['model']['promptTokens'], 0)
        self.assertGreater(record['model']['completionTokens'], 0)
        self.assertEqual(record['candidates'], 3)
        self.assertTrue(record['serverChecked'])

        tools_request, plan_request = self.model.chats()
        offered = {t['function']['name'] for t in tools_request['tools']}
        self.assertTrue(offered and offered <= set(MODEL_TOOLS), offered)
        self.assertFalse(offered & set(WRITE_TOOLS))
        for tool in tools_request['tools']:
            self.assertNotIn('profile', tool['function']['parameters'].get('properties', {}))
        self.assertNotIn('tools', plan_request)
        self.assertEqual(plan_request['response_format']['type'], 'json_schema')
        self.assertEqual(set(fm.candidate_ids(plan_request)), CANDIDATES)
        self.assertEqual(plan_request['model'], fm.MODEL_ID)
        self.assertIs(plan_request['stream'], False)

        health = self.model_requests('/health')
        self.assertTrue(health)
        self.assertFalse(any(r['auth'] for r in health))
        self.assertTrue(all(r['auth_ok'] for r in self.model_requests('/v1/chat/completions')))
        self.assertTrue(self.model_requests('/v1/models/%s/load' % fm.MODEL_ID))

        companion_before, model_before = self.companion_requests(), len(self.model_requests())
        again = self.run_daily()
        self.assertEqual(again.code, 0, again.err)
        self.assertEqual(self.runs()[-1]['outcome'], 'already_done')
        self.assertEqual(self.companion_requests(), companion_before)    # the MCP server was not even started
        self.assertEqual(len(self.model_requests()), model_before)
        self.assertEqual(len(self.writes()), 1)

    def test_lost_ledger_finds_the_saved_plan(self):
        self.assertEqual(self.run_daily().code, 0)
        shutil.rmtree(os.path.join(self.state, 'ledger'))
        chats = len(self.model.chats())
        run = self.run_daily()
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (0, 'exists'), run.err)
        self.assertEqual(len(self.model.chats()), chats)
        self.assertEqual(len(self.writes()), 1)
        self.assertEqual(self.ledger()['status'], 'exists')

    def test_existing_daily_lift_is_kept(self):
        self.assign_elsewhere()
        run = self.run_daily()
        self.assertKeepsTrainer(run, 0, 'exists')
        self.assertEqual(self.model_requests(), [])
        self.assertEqual(self.companion.assigned[('alpha', self.today)]['title'], 'Made elsewhere')

    def test_a_repair_round_fixes_the_plan(self):
        self.model.script = [fm.text('A short note.'),
                             fm.plan_with(lambda plan, ids: dict(plan, blocks=plan['blocks'] * 4)),
                             fm.good_plan()]
        run = self.run_daily()
        self.assertEqual(run.code, 0, run.err)
        record = self.runs()[-1]
        self.assertEqual(record['model']['repairRounds'], 1)
        self.assertIn('schema', record['problems'])
        repair = self.model.chats()[2]
        self.assertEqual(repair['messages'][-2]['role'], 'assistant')
        self.assertIn('was not accepted', repair['messages'][-1]['content'])
        self.assertEqual(len(self.writes()), 1)

    def test_the_model_can_open_a_listed_workout(self):
        listed = sid('alpha-activity-0')
        self.model.script = [fm.tool_calls([('get_workout', {'activityId': listed})]), fm.text('A short note.')]
        run = self.run_daily()
        self.assertEqual(run.code, 0, run.err)
        tools_request, follow_up, plan_request = self.model.chats()
        self.assertIn('activityId %s' % listed, tools_request['messages'][1]['content'])
        answer = [m for m in follow_up['messages'] if m['role'] == 'tool'][0]['content']
        self.assertIn('"movements"', answer)                    # the workout itself, not an error
        self.assertEqual(self.runs()[-1]['model']['toolCalls'], 1)
        self.assertIn('get_workout(', plan_request['messages'][1]['content'])
        self.assertIn('A short note.', plan_request['messages'][1]['content'])

    def test_no_tool_step_when_tool_calls_are_off(self):
        run = self.run_daily(data=self.settings_data(model={'max_tool_calls': 0}))
        self.assertEqual(run.code, 0, run.err)
        chats = self.model.chats()
        self.assertEqual(len(chats), 1)
        self.assertNotIn('tools', chats[0])

    def test_json_object_mode_puts_the_schema_in_the_prompt(self):
        run = self.run_daily(data=self.settings_data(model={'structured_output': 'json_object'}))
        self.assertEqual(run.code, 0, run.err)
        plan_request = self.model.chats()[-1]
        self.assertEqual(plan_request['response_format'], {'type': 'json_object'})
        self.assertIn('must match this JSON schema', plan_request['messages'][-1]['content'])

    def test_extra_body_is_sent(self):
        run = self.run_daily(data=self.settings_data(model={'extra_body': {'chat_template_kwargs': {'flag': False}}}))
        self.assertEqual(run.code, 0, run.err)
        self.assertTrue(all(c['chat_template_kwargs'] == {'flag': False} for c in self.model.chats()))


class BadPlans(DailyBase):
    def test_malformed_answers_end_without_saving(self):
        self.model.script = [fm.text('A short note.'), fm.text('{"title": "Cut', finish='length'),
                             fm.text('not json at all'), fm.text('[1, 2, 3]')]
        run = self.run_daily()
        self.assertKeepsTrainer(run, 65, 'invalid_plan')
        record = self.runs()[-1]
        self.assertEqual((record['model']['requests'], record['model']['repairRounds']), (4, 2))
        self.assertIn('cut_off', record['problems'])
        self.assertIn('json', record['problems'])
        self.assertEqual((self.ledger()['status'], self.ledger()['attempts']), ('invalid_plan', 1))
        self.assertIn('invalid_plan', run.out)

    def test_unsafe_plans_are_refused_locally(self):
        cases = {
            'weight field': add_to_first_item(weightLb=50),
            'weight percentage': add_to_first_item(weightPercentage=90),
            'training mode': add_to_first_item(eccentric=True),
            'top-level load': lambda plan, ids: dict(plan, load='heavy'),
            'unknown movement': add_to_first_item(movementId=M['E']),
            'seconds instead of reps': add_to_first_item(seconds=30),
            'too long': lambda plan, ids: dict(plan, blocks=[dict(b, rounds=5, items=[
                dict(i, reps=20, restSec=180) for i in b['items']]) for b in plan['blocks']]),
            'too short': lambda plan, ids: dict(plan, blocks=[{'rounds': 1, 'restSec': 0, 'items': [
                {'movementId': m, 'reps': 3, 'restSec': 0} for m in ids]}]),
            'one movement only': lambda plan, ids: dict(plan, blocks=[dict(b, items=[
                dict(i, movementId=ids[0]) for i in b['items']]) for b in plan['blocks']]),
            'link': lambda plan, ids: dict(plan, description='More at www.example.org today.'),
            'two-line title': lambda plan, ids: dict(plan, title='Line one\nLine two'),
        }
        for number, (name, change) in enumerate(sorted(cases.items())):
            with self.subTest(name):
                self.state = os.path.join(self.tmp, 'state-%d' % number)
                self.model.script = [fm.text('A short note.')] + [fm.plan_with(change)] * 3
                run = self.run_daily()
                self.assertKeepsTrainer(run, 65, 'invalid_plan')
                self.assertEqual(self.companion.count('/v1/profiles/alpha/daily-lift', 'POST'), 0)
                self.assertEqual(self.runs()[-1]['model']['repairRounds'], 2)

    def test_the_server_check_refuses_every_plan(self):
        self.companion.server_errors = ['synthetic refusal']
        run = self.run_daily()
        self.assertKeepsTrainer(run, 65, 'invalid_plan')
        self.assertEqual(self.companion.count('/v1/profiles/alpha/daily-lift/', 'POST'), 3)   # three dry runs
        self.assertEqual(self.runs()[-1]['problems'], ['server'] * 3)

    def test_runaway_tool_calls_are_capped_and_write_tools_refused(self):
        self.model.runaway = [('list_workouts', {'days': 7, 'profile': 'beta'}),
                              ('create_daily_lift', {'date': self.today, 'plan': {'title': 'x', 'blocks': []}}),
                              ('clear_daily_lift', {'date': self.today}), ('no_such_tool', {})]
        run = self.run_daily('--dry-run')
        self.assertEqual(run.code, 0, run.err)
        self.assertEqual(self.writes(), [])
        record = self.runs()[-1]
        self.assertEqual(record['model']['toolCalls'], 6)
        self.assertEqual(record['model']['toolCallsRefused'], 18)
        tool_chats = [c for c in self.model.chats() if c.get('tools')]
        self.assertEqual(len(tool_chats), 6)
        with self.companion.lock:
            self.assertFalse([r for r in self.companion.requests if r['path'].startswith('/v1/profiles/beta')])
        answers = [m['content'] for m in tool_chats[-1]['messages'] if m['role'] == 'tool']
        self.assertTrue(any(a.startswith('Not allowed') for a in answers))
        self.assertTrue(run.json()['plan'])

    def test_attempts_per_day_are_capped(self):
        for number in (1, 2):
            self.model.script = [fm.text('A short note.')] + [fm.text('not json')] * 3
            run = self.run_daily()
            self.assertKeepsTrainer(run, 65, 'invalid_plan')
            self.assertEqual(self.ledger()['attempts'], number)
        chats = len(self.model.chats())
        run = self.run_daily()
        self.assertKeepsTrainer(run, 65, 'attempts_exhausted')
        self.assertEqual(len(self.model.chats()), chats)
        self.assign_elsewhere()                    # a plan made elsewhere later that day is still recognised
        run = self.run_daily()
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (0, 'exists'), run.err)


class NotNow(DailyBase):
    def test_model_timeout(self):
        self.model.script = [fm.text('A short note.'), fm.slow(3)]

        def tweak(settings):
            settings.model.request_timeout_s = 1
        run = self.run_daily(tweak=tweak)
        self.assertKeepsTrainer(run, 75, 'model_unavailable')
        self.assertEqual((self.ledger()['status'], self.ledger()['attempts']), ('model_unavailable', 1))

    def test_model_server_down_uses_no_attempt(self):
        self.model.close()
        run = self.run_daily()
        self.assertKeepsTrainer(run, 75, 'model_unavailable')
        self.assertIsNone(self.ledger())

    def test_model_server_not_ready(self):
        self.model.health_status = 'loading'
        run = self.run_daily()
        self.assertKeepsTrainer(run, 75, 'model_unavailable')
        self.assertEqual(self.model.chats(), [])

    def test_server_without_tool_calling(self):
        self.model.script = [fm.status(400)]
        run = self.run_daily()
        self.assertKeepsTrainer(run, 78, 'config_error')
        self.assertIn('max_tool_calls', self.runs()[-1]['reason'])

    def test_model_answers_server_errors(self):
        self.model.script = [fm.status(503)]
        run = self.run_daily()
        self.assertKeepsTrainer(run, 75, 'model_unavailable')

    def test_companion_down_never_asks_the_model(self):
        self.companion.close()
        run = self.run_daily()
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (75, 'companion_unavailable'), run.err)
        self.assertEqual(self.model_requests(), [])

    def test_backend_down_never_asks_the_model(self):
        self.companion.fail['/v1/profiles/alpha/activities'] = (502, {'error': 'Backend unavailable'})
        run = self.run_daily()
        self.assertEqual(self.writes(), [])
        self.assertEqual(run.code, 75, run.err)
        self.assertEqual(self.runs()[-1]['outcome'], 'backend_unavailable')
        self.assertEqual(self.model_requests(), [])

    def test_backend_down_on_the_daily_lift_read_is_named(self):
        self.companion.fail['/v1/profiles/alpha/daily-lift'] = (502, {'error': 'Trainer backend: HTTP 503'})
        run = self.run_daily()
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (75, 'backend_unavailable'), run.err)
        self.assertEqual(self.model_requests(), [])

    def test_backend_down_at_the_first_call_is_named(self):
        """With the backend stopped, the companion's /v1/me already fails (the lab e2e named this
        companion_unavailable before the review fix)."""
        self.companion.fail['/v1/me'] = (502, {'error': 'The trainer backend is not answering'})
        run = self.run_daily()
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (75, 'backend_unavailable'), run.err)
        self.assertEqual(self.model_requests(), [])
        self.assertEqual(self.writes(), [])

    def test_open_workout_waits(self):
        self.companion.open_workout['alpha'] = True
        run = self.run_daily()
        self.assertKeepsTrainer(run, 75, 'busy')
        self.assertEqual(self.model_requests(), [])

    def test_unknown_workout_state_waits_unless_allowed(self):
        self.companion.fail['/v1/status'] = (404, {'error': 'Unknown path'})
        run = self.run_daily()
        self.assertKeepsTrainer(run, 75, 'busy')
        self.assertIn('require_known_idle', self.runs()[-1]['reason'])
        run = self.run_daily(data=self.settings_data(policy={'require_known_idle': False}))
        self.assertEqual(run.code, 0, run.err)
        self.assertEqual(len(self.writes()), 1)

    def test_null_open_state_from_the_companion_waits(self):
        del self.companion.open_workout['alpha']              # status answers, with openWorkout null
        run = self.run_daily()
        self.assertKeepsTrainer(run, 75, 'busy')
        self.assertEqual(self.model_requests(), [])

    def test_the_mcp_server_follows_the_runner_policy(self):
        """With policy.require_known_idle off, the MCP child is started with the same switch, so the save of
        today's plan is not refused there (and on, it would refuse it too)."""
        del self.companion.open_workout['alpha']
        run = self.run_daily(data=self.settings_data(policy={'require_known_idle': False}))
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (0, 'created'), run.err)
        data = self.settings_data()
        data['mcp']['env']['WORKOUT_MCP_REQUIRE_KNOWN_IDLE'] = '0'
        settings = load_settings(self.write_settings(data, name='bad.json'))
        self.assertTrue(any('WORKOUT_MCP_REQUIRE_KNOWN_IDLE' in p for p in settings.problems), settings.problems)

    def test_lock_held_by_another_run(self):
        lock = daily_state.Lock(os.path.join(self.state, 'locks', daily_state.ref_of('alpha') + '.lock'))
        self.assertTrue(lock.acquire())
        self.addCleanup(lock.release)
        run = self.run_daily()
        self.assertKeepsTrainer(run, 75, 'locked')
        self.assertEqual(self.companion_requests(), 0)
        self.assertEqual(self.model_requests(), [])

    def test_deadline(self):
        def tweak(settings):
            settings.deadline_minutes = 0.0001
        run = self.run_daily(tweak=tweak)
        self.assertKeepsTrainer(run, 75, 'deadline')

    def test_unknown_write_result_is_checked_on_the_next_run(self):
        self.companion.write_delay = 2.5

        def tweak(settings):
            settings.mcp.call_timeout_s = 1.0
        run = self.run_daily(tweak=tweak)
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (75, 'write_unknown'), run.err)
        self.assertEqual(self.ledger()['status'], 'write_unknown')
        waited = time.monotonic() + 15
        while ('alpha', self.today) not in self.companion.assigned and time.monotonic() < waited:
            time.sleep(0.05)
        self.companion.write_delay = 0
        chats = len(self.model.chats())
        run = self.run_daily()
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (0, 'exists'), run.err)
        self.assertEqual(len(self.model.chats()), chats)
        self.assertEqual(len(self.writes()), 1)

    def test_write_budget_used_up(self):
        self.companion.budget_limit = 0
        run = self.run_daily()
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (75, 'write_limited'), run.err)
        self.assertNotIn(('alpha', self.today), self.companion.assigned)
        self.assertEqual(self.model_requests(), [])           # checked before the model is asked
        self.assertIsNone(self.ledger())                      # so no attempt is used

    def test_budget_taken_meanwhile_gives_the_attempt_back(self):
        self.companion.refuse_writes = (429, {'error': 'Write limit reached for this profile today (5)'})
        run = self.run_daily()
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (75, 'write_limited'), run.err)
        self.assertEqual((self.ledger()['status'], self.ledger()['attempts']), ('write_limited', 0))
        self.assertNotIn(('alpha', self.today), self.companion.assigned)


class Settings(DailyBase):
    def test_read_only_grant(self):
        self.companion.writable = set()
        run = self.run_daily()
        self.assertKeepsTrainer(run, 78, 'config_error')
        self.assertEqual(self.model_requests(), [])

    def test_read_only_server(self):
        run = self.run_daily(data=self.settings_data(mcp={'env': {'WORKOUT_MCP_READ_ONLY': '1'}}))
        self.assertKeepsTrainer(run, 78, 'config_error')
        self.assertIn('read-only', self.runs()[-1]['reason'])

    def test_model_not_listed(self):
        self.model.models = ['another-model']
        run = self.run_daily()
        self.assertKeepsTrainer(run, 78, 'config_error')
        self.assertEqual(self.model.chats(), [])

    def test_wrong_api_key_is_never_shown(self):
        wrong = 'wrong-synthetic-key-' + 'z' * 16
        key_file = private_file(self.tmp, 'wrong-key', wrong)
        run = self.run_daily(data=self.settings_data(model={'api_key_file': key_file}))
        self.assertKeepsTrainer(run, 78, 'config_error')
        with open(os.path.join(self.state, 'runs.jsonl'), encoding='utf-8') as handle:
            self.assertNotIn(wrong, handle.read())
        self.assertNotIn(wrong, run.err + run.out)

    def test_profile_without_enough_movements(self):
        run = self.run_daily('--profile', 'beta', '--dry-run')
        self.assertEqual((run.code, self.runs()[-1]['outcome']), (65, 'no_candidates'), run.err)
        self.assertEqual(self.model_requests(), [])

    def test_a_coach_key_plans_for_everybody_it_may_change(self):
        data = self.settings_data()
        data.pop('profiles', None)
        self.companion.owner = None
        self.companion.writable = {'alpha', 'beta'}
        run = self.run_daily('--dry-run', data=data)
        self.assertEqual(len(self.runs()), 2, run.err)
        self.assertEqual({r['outcome'] for r in self.runs()}, {'dry_run', 'no_candidates'})
        self.companion.writable = set()
        self.assertKeepsTrainer(self.run_daily(data=data), 78, 'config_error')

    def test_settings_problems_exit_78(self):
        cases = {
            'unknown setting': {'model': {'colour': 'blue'}},
            'weights cannot be switched on': {'policy': {'weightPercentage': 90}},
            'reserved request field': {'model': {'extra_body': {'messages': []}}},
            'token in the settings file': {'mcp': {'env': {'WORKOUT_MCP_TOKEN': 'x' * 20}}},
            'plain http to another computer': {'model': {'base_url': 'http://model.example.org:8000/v1'}},
            'policy outside the plan rules': {'policy': {'max_sets': 500}},
        }
        for name, change in sorted(cases.items()):
            with self.subTest(name):
                path = self.write_settings(self.settings_data(**change))
                err = io.StringIO()
                with mock.patch('sys.stderr', err):
                    code = daily.main(['--config', path], out=io.StringIO())
                self.assertEqual(code, 78, name)
                self.assertIn('settings:', err.getvalue())
        os.chmod(self.key_file, 0o644)
        err = io.StringIO()
        with mock.patch('sys.stderr', err):
            self.assertEqual(daily.main(['--config', self.write_settings()], out=io.StringIO()), 78)
        self.assertIn('chmod 600', err.getvalue())
        self.assertEqual(self.companion_requests(), 0)
        self.assertEqual(self.model_requests(), [])


class DryRun(DailyBase):
    def test_dry_run_prints_the_plan_and_saves_nothing(self):
        run = self.run_daily('--dry-run')
        self.assertEqual(run.code, 0, run.err)
        document = run.json()
        self.assertEqual((document['dryRun'], document['outcome'], document['date']), (True, 'dry_run', self.today))
        used = {i['movementId'] for b in document['plan']['blocks'] for i in b['items']}
        self.assertTrue(used <= CANDIDATES)
        self.assertEqual(set(document['movementNames']), used)
        self.assertTrue(document['serverChecked'])
        self.assertEqual(self.writes(), [])
        ledger = os.path.join(self.state, 'ledger')
        self.assertFalse(os.path.isdir(ledger) and os.listdir(ledger))
        self.assertTrue(self.runs()[-1]['dryRun'])
        again = self.run_daily('--dry-run')         # a dry run ignores the ledger and plans again
        self.assertEqual(again.code, 0, again.err)
        self.assertEqual(len(self.model.chats()), 4)

    def test_dry_run_with_an_existing_daily_lift_still_plans(self):
        self.assign_elsewhere()
        run = self.run_daily('--dry-run')
        self.assertEqual(run.code, 0, run.err)
        self.assertTrue(any('already has a Daily Lift' in note for note in run.json()['notes']))
        self.assertEqual(self.writes(), [])

    def test_failed_dry_run_prints_the_outcome(self):
        self.model.close()
        run = self.run_daily('--dry-run')
        self.assertEqual(run.code, 75)
        self.assertEqual(run.json()['outcome'], 'model_unavailable')

    def test_debug_file_and_run_log_privacy(self):
        run = self.run_daily('--debug')
        self.assertEqual(run.code, 0, run.err)
        folder = os.path.join(self.state, 'debug')
        names = os.listdir(folder)
        self.assertEqual(len(names), 1)
        debug_path = os.path.join(folder, names[0])
        self.assertEqual(stat.S_IMODE(os.stat(debug_path).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(self.state).st_mode), 0o700)
        log_path = os.path.join(self.state, 'runs.jsonl')
        self.assertEqual(stat.S_IMODE(os.stat(log_path).st_mode), 0o600)
        with open(debug_path, encoding='utf-8') as handle:
            debug_text = handle.read()
        with open(log_path, encoding='utf-8') as handle:
            log_text = handle.read()
        self.assertIn('Candidate movements', debug_text)          # --debug keeps the prompts, by design
        for secret in (fm.SYNTHETIC_KEY, SYNTHETIC_TOKEN):
            for text in (debug_text, log_text, run.err, run.out):
                self.assertNotIn(secret, text)
        for private in ['alpha', 'Synthetic plan', 'Movement A', 'Candidate movements'] + list(M.values()):
            self.assertNotIn(private, log_text)

    def test_no_debug_file_without_debug(self):
        self.assertEqual(self.run_daily().code, 0)
        self.assertFalse(os.path.exists(os.path.join(self.state, 'debug')))


class OldCompanion(DailyBase):
    mode = 'v1'

    def test_saving_needs_daily_lift_routes(self):
        run = self.run_daily()
        self.assertKeepsTrainer(run, 69, 'unsupported')
        self.assertEqual(self.model_requests(), [])

    def test_dry_run_still_works(self):
        run = self.run_daily('--dry-run')
        self.assertEqual(run.code, 0, run.err)
        document = run.json()
        self.assertFalse(document['serverChecked'])
        self.assertTrue(any('no Daily Lift routes' in note for note in document['notes']))
        self.assertIn('Muscle readiness: not available.', self.model.chats()[-1]['messages'][1]['content'])


class CommandLine(DailyBase):
    def command(self, *argv, python=None):
        return subprocess.run([python or sys.executable, '-B', '-m', 'workout_mcp.daily'] + list(argv),
                              cwd=PACKAGE_ROOT, env=self.env, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                              timeout=180)

    def test_dry_run_from_the_command_line(self):
        done = self.command('--config', self.write_settings(), '--dry-run')
        self.assertEqual(done.returncode, 0, done.stderr.decode('utf-8', 'replace'))
        self.assertEqual(json.loads(done.stdout)['outcome'], 'dry_run')
        self.assertNotIn(fm.SYNTHETIC_KEY.encode(), done.stderr + done.stdout)

    @unittest.skipUnless(PY39, 'no Python 3.9 interpreter found')
    def test_dry_run_on_python39(self):
        done = self.command('--config', self.write_settings(), '--dry-run', python=PY39)
        self.assertEqual(done.returncode, 0, done.stderr.decode('utf-8', 'replace'))
        self.assertEqual(json.loads(done.stdout)['outcome'], 'dry_run')

    def test_check(self):
        out = io.StringIO()
        with mock.patch('sys.stderr', io.StringIO()):
            code = daily.main(['--config', self.write_settings(), '--check'], out=out)
        self.assertEqual(code, 0, out.getvalue())
        text = out.getvalue()
        self.assertIn('the configured model is listed', text)
        self.assertIn('readable and writable', text)
        self.assertIn('write tools offered', text)
        self.assertNotIn(fm.SYNTHETIC_KEY, text)
        self.assertEqual(self.model.chats(), [])
        self.assertEqual(self.writes(), [])

    def test_version_example_and_bad_arguments(self):
        out = io.StringIO()
        self.assertEqual(daily.main(['--version'], out=out), 0)
        self.assertIn(daily.PROGRAM, out.getvalue())
        out = io.StringIO()
        self.assertEqual(daily.main(['--example-config'], out=out), 0)
        example = json.loads(out.getvalue())
        path = private_file(self.tmp, 'example.json', json.dumps(example))
        problems = load_settings(path).problems
        self.assertFalse([p for p in problems if 'unknown setting' in p or 'must be' in p], problems)
        with mock.patch('sys.stderr', io.StringIO()):
            for argv in (['--date', 'yesterday'], ['--profile', 'not a key'], ['--check', '--version']):
                with self.assertRaises(SystemExit) as caught:
                    daily.main(argv, out=io.StringIO())
                self.assertEqual(caught.exception.code, 2)

    def test_date_outside_the_window(self):
        run = self.run_daily('--date', '2000-01-01', data=self.settings_data())
        self.assertKeepsTrainer(run, 64, 'date_outside_window')
        self.assertEqual(self.model_requests(), [])


class LaunchdTemplate(unittest.TestCase):
    def test_template(self):
        path = os.path.join(PACKAGE_ROOT, 'examples', 'launchd', 'workout-mcp-daily.plist')
        with open(path, 'rb') as handle:
            data = plistlib.load(handle)
        self.assertEqual(data['ProgramArguments'][1:4], ['-B', '-m', 'workout_mcp.daily'])
        self.assertIs(data['RunAtLoad'], False)
        self.assertNotIn('KeepAlive', data)
        self.assertTrue(all(set(t) == {'Hour', 'Minute'} for t in data['StartCalendarInterval']))
        with open(path, encoding='utf-8') as handle:
            text = handle.read()
        for placeholder in ('@LABEL@', '@PYTHON@', '@PACKAGE_DIR@', '@CONFIG@', '@LOG_DIR@'):
            self.assertIn(placeholder, text)

    def test_service_template(self):
        with open(os.path.join(PACKAGE_ROOT, 'examples', 'launchd', 'workout-mcp-coach.plist'), 'rb') as handle:
            data = plistlib.load(handle)
        self.assertEqual(data['ProgramArguments'][1:4], ['-B', '-m', 'workout_mcp.service'])
        self.assertEqual(data['KeepAlive'], {'SuccessfulExit': False})


if __name__ == '__main__':
    unittest.main()
