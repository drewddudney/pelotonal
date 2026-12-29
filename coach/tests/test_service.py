"""The coach service (docs/COACH_API.md) end to end: the real HTTP server on loopback, the in-process MCP core against
the synthetic companion, the synthetic model and a synthetic Oura. Synthetic data only; no network."""
import datetime as dt
import json
import os
import re
import sys
import threading
import unittest
import urllib.error
import urllib.parse
import urllib.request

from tests import support  # noqa: F401  (puts the package on sys.path)
from tests import fake_model as fm
from tests.fakes import PROFILE_LABELS
from tests.test_daily import DailyBase
from tests.test_modes import GOOD, plan_with_modes
from tests.test_tiers import FakeOura, private
from workout_mcp import service as coach_service, voice, oura, tiers
from workout_mcp import planner_notes as notes_store
from workout_mcp.daily_config import load_settings
from workout_mcp.log import Logger

LOGIN = 'someone@example.org'
BRIEF = json.dumps({'headline': 'Upper body, full plan today.', 'line': 'Fresh and rested, so go **full** today.',
                    'tips': ['take the warm-up set easy.']})
BRIEF_TEXT = 'Upper body, full plan today\n\nFresh and rested, so go full today.\n- Take the warm-up set easy'
REPORT = json.dumps({'headline': 'A solid session', 'line': 'The first block was the strongest part.',
                     'next': 'Next time: keep the rests short.'})
REPORT_TEXT = 'A solid session\n\nThe first block was the strongest part.\n\nNext time: Keep the rests short.'
KNEES = 'Knees sore after lunges; keep knee-heavy work light'
NO_FEEDBACK = {'note': '', 'avoid': [], 'prefer': [], 'days': 0, 'forget': []}


def answer_for(body):
    """The synthetic model: a brief, a report or a chat answer, by what the request asks."""
    asked = (body.get('messages') or [{}])[-1].get('content') or ''
    if 'morning brief' in asked:
        return fm.text(BRIEF)(body)
    if 'how this workout went' in asked:
        return fm.text(REPORT)(body)
    if 'lighter' in asked.lower():
        return fm.text(json.dumps({'reply': 'Sure, the lighter version fits today.', 'suggest': 'lower'}))(body)
    if 'lunges' in asked.lower():                   # feedback: a note for the planner
        return fm.text(json.dumps({'reply': 'Noted. I will keep your knees in mind this week.', 'suggest': 'none',
                                   'feedback': {'note': KNEES, 'avoid': ['lunges', 'Movement B'], 'prefer': [],
                                                'days': 7, 'forget': []}}))(body)
    if 'next time' in asked.lower():                # a note for the next workout only
        return fm.text(json.dumps({'reply': 'Got it, for next time.', 'suggest': 'none',
                                   'feedback': dict(NO_FEEDBACK, note='Go a bit easier next time', days=1)}))(body)
    if 'forget' in asked.lower():                   # take back the first note the facts list
        facts = (body.get('messages') or [{}, {}])[1].get('content') or ''
        ids = re.findall(r'n_[0-9a-f]{8}', facts)[:1]
        return fm.text(json.dumps({'reply': 'Done, that note is gone.', 'suggest': 'none',
                                   'feedback': dict(NO_FEEDBACK, forget=ids)}))(body)
    return fm.text(json.dumps({'reply': 'You are on the full plan today.', 'suggest': 'none',
                               'feedback': NO_FEEDBACK}))(body)


class ServiceBase(DailyBase):
    oura_numbers = None              # FakeOura settings for the person, or None (Oura not set up)
    people = [{'key': 'alpha', 'name': 'Alex'}]
    extra = {}

    def setUp(self):
        super().setUp()
        self.companion.features = ['modes', 'durationSec']
        self.companion.use_settings('same', goal='muscle', minutes=(15, 30))
        data = self.settings_data(policy={'modes': True, 'send_duration': True, 'tiers': True})
        self.oura = None
        if self.oura_numbers is not None:
            self.oura = FakeOura(day=None, **self.oura_numbers)
            private(self.tmp, 'oura-secret', 'synthetic-secret')
            data['oura_app'] = private(self.tmp, 'oura-app.json', {
                'client_id': 'c', 'client_secret_file': os.path.join(self.tmp, 'oura-secret'),
                'redirect_uri': 'https://host.example.org/coach/v1/oura/callback',
                'token_dir': os.path.join(self.tmp, 'oura')})
        self.data = data
        # the morning run: a full plan with a warm-up, a drop set and eccentric (so a lighter version exists)
        warm = [(ids, 4, reps, rest) for ids, _, reps, rest in GOOD]
        self.model.script = [fm.text('A short note.'),
                             plan_with_modes(warm, {(0, 0): {'warmUpSet': True}, (0, 1): {'lastSet': 'dropSet'},
                                                    (1, 0): {'warmUpSet': True, 'eccentric': True}})]
        run = self.run_daily(data=data)
        self.assertEqual(run.code, 0, run.err)
        self.model.default = answer_for
        self.daily_path = self.write_settings(data)
        cfg_path = private(self.tmp, 'coach.json', self.settings_file())
        self.cfg = coach_service.load_service_settings(cfg_path)
        self.assertEqual(self.cfg.problems, [])
        self.cfg.listen = '127.0.0.1:0'
        settings = load_settings(self.daily_path)
        self.assertEqual(settings.problems, [])
        self.service = coach_service.Service(self.cfg, settings, Logger('debug', open(os.devnull, 'w'), name='coach-test'),
                                     oura_transport=self.oura)
        self.server = coach_service.serve(self.service)
        self.base = 'http://127.0.0.1:%d' % self.server.server_address[1]
        thread = threading.Thread(target=self.server.serve_forever, kwargs={'poll_interval': 0.05}, daemon=True)
        thread.start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        self.addCleanup(self.service.stop.set)

    def settings_file(self):
        return dict({'daily_config': self.daily_path, 'profiles': self.people, 'allowed_logins': [LOGIN],
                     'public_url': 'https://host.example.org/coach'}, **self.extra)

    def http(self, method, path, body=None, login=LOGIN, prefix='/coach'):
        data = json.dumps(body).encode() if body is not None else None
        request = urllib.request.Request(self.base + prefix + path, data=data, method=method)
        if login:
            request.add_header('Tailscale-User-Login', login)
        if data is not None:
            request.add_header('Content-Type', 'application/json')
        opener = urllib.request.build_opener(NoRedirect())
        try:
            with opener.open(request, timeout=30) as reply:
                raw = reply.read()
                status, headers = reply.status, reply.headers
        except urllib.error.HTTPError as error:
            raw, status, headers = error.read(), error.code, error.headers
        kind = headers.get('Content-Type') or ''
        if 'json' in kind:
            return status, json.loads(raw), headers
        return status, raw.decode('utf-8'), headers

    def today_settled(self):
        status, today, _ = self.http('GET', '/v1/profiles/alpha/today')
        self.assertEqual(status, 200, today)
        self.assertTrue(self.service.wait_for_jobs(30))
        status, today, _ = self.http('GET', '/v1/profiles/alpha/today')
        self.assertEqual(status, 200, today)
        return today


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):
        return None


class HomeServerTests(ServiceBase):
    """As it runs beside a home server: the server's key lets it in, its people are the server's, its name is anything."""
    people = []
    extra = {'name': 'Robin'}

    def setUp(self):
        self.key = 'k' * 40
        super().setUp()

    def settings_file(self):
        return dict(super().settings_file(), allowed_logins=[], server_key_file=private(self.tmp, 'server-key', self.key))

    def ask(self, path, key=None):
        request = urllib.request.Request(self.base + path, headers={'Authorization': 'Bearer ' + (key or self.key)})
        try:
            with urllib.request.urlopen(request, timeout=30) as reply:
                return reply.status, json.loads(reply.read())
        except urllib.error.HTTPError as error:
            return error.code, json.loads(error.read())

    def test_the_server_and_nobody_else(self):
        self.assertEqual(self.ask('/v1/status')[0], 200)
        self.assertEqual(self.ask('/v1/status', 'x' * 40)[0], 403)
        self.assertEqual(self.http('GET', '/v1/status', login=None)[0], 403)
        self.assertEqual(self.http('GET', '/v1/status')[0], 403)                       # a tailnet login nobody listed

    def test_people_and_name(self):
        status, body = self.ask('/v1/status')
        self.assertEqual((status, body['name']), (200, 'Robin'))
        self.assertIn({'key': 'alpha', 'name': PROFILE_LABELS.get('alpha', 'alpha')}, body['profiles'])
        self.assertEqual(self.ask('/v1/profiles/alpha/today')[0], 200)
        self.assertTrue(self.service.wait_for_jobs(30))
        said = [m['content'] for r in self.model.requests if r['path'].endswith('/chat/completions')
                for m in r['body']['messages'] if m.get('role') == 'system']
        self.assertTrue(any('You are Robin, the coach' in text for text in said), said[-1:])


class NamedByTheHomeServerTests(HomeServerTests):
    extra = {}

    def setUp(self):
        super().setUp()
        self.companion.coach_name = 'Robin'

    def test_a_home_server_that_says_nothing(self):
        self.companion.coach_name = None
        self.assertEqual(self.ask('/v1/status')[1]['name'], 'Coach')


class ServiceTests(ServiceBase):
    def test_status_and_identity(self):
        status, body, _ = self.http('GET', '/v1/status')
        self.assertEqual(status, 200)
        self.assertEqual((body['ok'], body['model']['reachable'], body['oura']['configured']), (True, True, False))
        self.assertEqual(body['profiles'], [{'key': 'alpha', 'name': 'Alex'}])
        self.assertEqual(self.http('GET', '/v1/status', prefix='')[0], 200)            # with and without the prefix
        self.assertEqual(self.http('GET', '/v1/status', login=None)[0], 403)
        self.assertEqual(self.http('GET', '/v1/status', login='other@example.org')[0], 403)
        self.assertEqual(self.http('GET', '/v1/profiles/beta/today')[0], 404)          # not one of the coach's people
        self.assertEqual(self.http('GET', '/v1/nothing')[0], 404)
        self.assertEqual(self.http('DELETE', '/v1/status')[0], 405)

    def test_today_brief_and_report(self):
        status, first, _ = self.http('GET', '/v1/profiles/alpha/today')
        self.assertEqual(status, 200, first)
        self.assertTrue(first['briefPending'])
        self.assertIsNone(first['brief'])
        plan = first['plan']
        self.assertEqual(plan['status'], 'planned')
        self.assertTrue(plan['title'].startswith('Daily Lift'), plan['title'])
        self.assertEqual(plan['blocks'][0]['items'][0]['modes'], ['Warm-up'])
        tier = first['tier']
        self.assertEqual((tier['current'], tier['recommended'], tier['canSwitch']), ('higher', None, True))
        self.assertEqual(tier['alternate']['tier'], 'lower')
        self.assertEqual(tier['reason'], 'Oura is not set up, so the full plan')
        self.assertEqual(first['oura'], {'connected': False})
        today = self.today_settled()
        self.assertFalse(today['briefPending'])
        brief = today['brief']
        self.assertEqual(brief['text'], BRIEF_TEXT)
        self.assertEqual((brief['headline'], brief['line'], brief['tips']),
                         ('Upper body, full plan today', 'Fresh and rested, so go full today.',
                          ['Take the warm-up set easy']))
        last = today['lastWorkout']
        self.assertEqual((last['report']['text'], last['reportPending']), (REPORT_TEXT, False))
        self.assertEqual((last['report']['headline'], last['report']['next']), ('A solid session', 'Keep the rests short.'))
        self.assertIsInstance(last['sets'], int)
        self.assertEqual(last['stats']['sets'], last['sets'])
        self.assertIsInstance(last['standouts'], list)
        self.assertIn('compare', last)
        brief_asks = [c for c in self.model.chats() if 'morning brief' in c['messages'][-1]['content']]
        self.assertEqual(len(brief_asks), 1)                        # written once, then read from the file
        facts = brief_asks[0]['messages'][-1]['content']
        self.assertIn('the full plan', facts)
        self.assertIn('Alex', brief_asks[0]['messages'][0]['content'])
        self.assertEqual(brief_asks[0]['response_format']['json_schema']['schema'], voice.BRIEF_SCHEMA)

    def test_an_old_long_report_is_written_again_short(self):
        today = self.today_settled()
        activity = today['lastWorkout']['activityId']
        old = 'A long paragraph about the whole session, ' * 8
        self.service.store.update('alpha', 'reports.json', {}, lambda data: {activity: {'text': old, 'at': 'x'}})
        status, again, _ = self.http('GET', '/v1/profiles/alpha/today')
        self.assertEqual((again['lastWorkout']['report']['text'], again['lastWorkout']['reportPending']), (old, True))
        self.assertTrue(self.service.wait_for_jobs(30))
        status, again, _ = self.http('GET', '/v1/profiles/alpha/today')
        self.assertEqual((again['lastWorkout']['report']['text'], again['lastWorkout']['reportPending']),
                         (REPORT_TEXT, False))
        saved = self.service.store.read('alpha', 'reports.json', {})[activity]
        self.assertEqual(saved['format'], voice.REPORT_FORMAT)

    def test_a_brief_written_before_the_morning_check_is_written_again(self):
        today = self.today_settled()
        record = tiers.load(self.state, 'alpha', self.today)
        tiers.save(self.state, 'alpha', self.today, dict(record, recommended='higher', reason='Checked again'))
        self.service.forget('daily')
        status, again, _ = self.http('GET', '/v1/profiles/alpha/today')
        self.assertTrue(again['briefPending'])
        self.assertTrue(self.service.wait_for_jobs(30))
        asks = [c for c in self.model.chats() if 'morning brief' in c['messages'][-1]['content']]
        self.assertEqual(len(asks), 2)
        self.assertIn('Checked again', asks[-1]['messages'][-1]['content'])

    def test_switching_versions(self):
        before = self.today_settled()
        first_id = before['plan']['workoutId']
        status, down, _ = self.http('POST', '/v1/profiles/alpha/today/tier', {'tier': 'lower'})
        self.assertEqual(status, 200, down)
        self.assertEqual(down['tier']['current'], 'lower')
        self.assertTrue(down['plan']['title'].endswith('(lighter)'), down['plan']['title'])
        self.assertLess(down['plan']['sets'], before['plan']['sets'])
        self.assertNotEqual(down['plan']['workoutId'], first_id)
        self.assertEqual(down['tier']['alternate']['tier'], 'higher')
        status, up, _ = self.http('POST', '/v1/profiles/alpha/today/tier', {'tier': 'higher'})
        self.assertEqual(status, 200, up)
        self.assertEqual((up['tier']['current'], up['plan']['workoutId']), ('higher', first_id))
        methods = [r['method'] for r in self.writes()]
        self.assertEqual(methods, ['POST', 'POST', 'PUT'])                     # morning, lighter (new), full again
        self.assertEqual(self.http('POST', '/v1/profiles/alpha/today/tier', {'tier': 'middle'})[0], 400)
        # never once the workout started
        self.companion.assigned[('alpha', self.today)]['status'] = 'in_progress'
        self.service.forget('daily')
        status, body, _ = self.http('POST', '/v1/profiles/alpha/today/tier', {'tier': 'lower'})
        self.assertEqual(status, 409, body)
        self.assertEqual(len(self.writes()), 3)

    def test_chat(self):
        self.today_settled()
        status, body, _ = self.http('POST', '/v1/profiles/alpha/chat', {'text': 'Can I do the lighter one today?'})
        self.assertEqual(status, 200, body)
        reply = body['reply']
        self.assertEqual((reply['role'], reply['text']), ('coach', 'Sure, the lighter version fits today.'))
        self.assertEqual(reply['action'], {'type': 'switch_tier', 'tier': 'lower',
                                           'label': 'Switch to the lighter version'})
        self.assertEqual([m['role'] for m in body['messages']], ['user', 'coach'])
        status, body, _ = self.http('POST', '/v1/profiles/alpha/chat', {'text': 'And the full plan is how long?'})
        self.assertIsNone(body['reply']['action'])
        asked = self.model.chats()[-1]
        self.assertEqual(asked['response_format']['type'], 'json_schema')
        self.assertIn('Can I do the lighter one today?', json.dumps(asked['messages']))    # the thread goes along
        self.assertIn('todaysDailyLift', asked['messages'][1]['content'])
        status, body, _ = self.http('GET', '/v1/profiles/alpha/chat?limit=3')
        self.assertEqual(len(body['messages']), 3)
        self.assertEqual(self.http('POST', '/v1/profiles/alpha/chat', {'text': ''})[0], 400)
        self.assertEqual(self.http('POST', '/v1/profiles/alpha/chat', {'text': 'x' * 1001})[0], 400)
        self.assertEqual(self.http('DELETE', '/v1/profiles/alpha/chat')[0], 204)
        self.assertEqual(self.http('GET', '/v1/profiles/alpha/chat')[1]['messages'], [])
        path = self.service.store.path('alpha', 'chat.json')
        self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
        self.assertNotIn('alpha', path)

    def test_model_offline(self):
        self.model.health_status = 'loading'
        self.service.model_seen = (0.0, None)
        status, today, _ = self.http('GET', '/v1/profiles/alpha/today')
        self.assertEqual(status, 200)
        self.assertEqual((today['brief'], today['briefPending']), (None, False))
        status, body, headers = self.http('POST', '/v1/profiles/alpha/chat', {'text': 'Hello'})
        self.assertEqual(status, 503)
        self.assertEqual(body['retryAfter'], coach_service.RETRY_AFTER_S)


class NotesTests(ServiceBase):
    """What a person tells the coach becomes a note for their own next Daily Lifts (planner_notes)."""
    people = [{'key': 'alpha', 'name': 'Alex'}, {'key': 'beta', 'name': 'Sam'}]

    def tell(self, text, key='alpha'):
        status, body, _ = self.http('POST', '/v1/profiles/%s/chat' % key, {'text': text})
        self.assertEqual(status, 200, body)
        return body['reply']

    def test_feedback_becomes_a_note_for_that_person_only(self):
        today = self.today_settled()
        self.assertEqual(today['notes'], [])
        day = dt.date.fromisoformat(today['date'])
        reply = self.tell('My knees were sore after the lunges, go easy on them this week')
        noted = reply['noted']
        self.assertEqual((noted['text'], noted['avoid'], noted['prefer']), (KNEES, ['lunges', 'Movement B'], []))
        # today's Daily Lift is already made, so the note counts from tomorrow's, for 7 days
        self.assertEqual(noted['from'], (day + dt.timedelta(days=1)).isoformat())
        self.assertEqual(noted['until'], (day + dt.timedelta(days=7)).isoformat())
        self.assertEqual(reply['forgot'], [])
        self.assertEqual(self.http('GET', '/v1/profiles/alpha/today')[1]['notes'], [noted])
        self.assertEqual(self.http('GET', '/v1/profiles/alpha/notes')[1], {'notes': [noted]})
        self.assertEqual(self.http('GET', '/v1/profiles/alpha/chat')[1]['messages'][-1]['noted'], noted)
        # the other person: their own conversation and no notes
        self.assertEqual(self.http('GET', '/v1/profiles/beta/notes')[1], {'notes': []})
        self.assertEqual(self.http('GET', '/v1/profiles/beta/chat')[1]['messages'], [])
        self.assertFalse(os.path.exists(notes_store.path_of(self.service.s.state_dir, 'beta')))
        path = notes_store.path_of(self.service.s.state_dir, 'alpha')
        self.assertEqual(os.stat(path).st_mode & 0o777, 0o600)
        self.assertNotIn('alpha', path)
        # a plain question leaves no note
        self.assertIsNone(self.tell('How long is the plan?')['noted'])
        self.assertIn(noted['id'], self.model.chats()[-1]['messages'][1]['content'])   # the model sees the note
        # taking it back removes it
        reply = self.tell('Please forget the knee note')
        self.assertEqual(reply['forgot'], [{'id': noted['id'], 'text': KNEES}])
        self.assertIsNone(reply['noted'])
        self.assertEqual(self.http('GET', '/v1/profiles/alpha/notes')[1], {'notes': []})

    def test_a_note_always_reaches_tomorrows_plan(self):
        # beta has no Daily Lift today: the note counts from today, and a next-time-only note still reaches tomorrow
        day = dt.date.fromisoformat(self.service.today_date('beta'))
        self.assertIsNone(self.http('GET', '/v1/profiles/beta/today')[1]['plan'])
        noted = self.tell('Go a bit easier next time please', key='beta')['noted']
        self.assertEqual((noted['from'], noted['until']),
                         (day.isoformat(), (day + dt.timedelta(days=1)).isoformat()))
        # alpha has one: from tomorrow, and 1 day is tomorrow only
        noted = self.tell('Go a bit easier next time please')['noted']
        self.assertEqual((noted['from'], noted['until']), ((day + dt.timedelta(days=1)).isoformat(),) * 2)
        self.assertEqual(len(self.http('GET', '/v1/profiles/beta/notes')[1]['notes']), 1)   # still separate
        self.assertEqual(len(self.http('GET', '/v1/profiles/alpha/notes')[1]['notes']), 1)

    def test_the_next_plan_reads_the_note(self):
        self.today_settled()
        noted = self.tell('My knees were sore after the lunges, go easy on them this week')['noted']
        warm = [(ids, 4, reps, rest) for ids, _, reps, rest in GOOD]
        self.model.script = [fm.text('A short note.'), plan_with_modes(warm, {(0, 0): {'warmUpSet': True}})]
        before = len(self.model.chats())
        run = self.run_daily('--dry-run', '--date', noted['from'], data=self.data)
        self.assertEqual(run.code, 0, run.err)
        asked = '\n'.join(m['content'] for c in self.model.chats()[before:] for m in c['messages']
                          if isinstance(m.get('content'), str))
        self.assertIn('What the person told their coach', asked)
        self.assertIn(KNEES + '.', asked)
        # Movement B is one of only three candidates, so it stays (too few would remain) and the brief says so
        self.assertIn('Not left out (too few movements would remain): Movement B', asked)
        # the same run for the other person has no notes
        self.model.script = [fm.text('A short note.'), plan_with_modes(warm, {(0, 0): {'warmUpSet': True}})]
        before = len(self.model.chats())
        self.run_daily('--dry-run', '--date', noted['from'], '--profile', 'beta',
                       data=dict(self.data, profiles=['alpha', 'beta']))
        asked = '\n'.join(m['content'] for c in self.model.chats()[before:] for m in c['messages']
                          if isinstance(m.get('content'), str))
        self.assertNotIn(KNEES, asked)

    def test_delete(self):
        day = self.service.local_now().date().isoformat()
        made = notes_store.add(self.service.s.state_dir, 'alpha',
                               notes_store.new_note('More arm work', [], ['curl'], day, 7), day)
        self.assertEqual(self.http('DELETE', '/v1/profiles/beta/notes/%s' % made['id'])[0], 404)   # not hers
        self.assertEqual(self.http('DELETE', '/v1/profiles/alpha/notes/%s' % made['id'])[0], 204)
        self.assertEqual(self.http('DELETE', '/v1/profiles/alpha/notes/%s' % made['id'])[0], 404)
        self.assertEqual(self.http('DELETE', '/v1/profiles/alpha/notes/nonsense')[0], 404)
        self.assertEqual(self.http('DELETE', '/v1/profiles/gamma/notes/%s' % made['id'])[0], 404)
        self.assertEqual(self.http('GET', '/v1/profiles/alpha/notes')[1], {'notes': []})

    def test_the_brief_mentions_notes_the_plan_was_made_with(self):
        day = self.service.today_date('alpha')
        made = notes_store.new_note('Short on time this week', [], [], day, 7)
        made['at'] = '2000-01-01T00:00:00Z'              # long before today's plan
        notes_store.add(self.service.s.state_dir, 'alpha', made, day)
        later = notes_store.new_note('Wants more arm work', [], [], day, 7)
        later['at'] = '2999-01-01T00:00:00Z'             # after the plan: not something the planner had
        notes_store.add(self.service.s.state_dir, 'alpha', later, day)
        today = self.today_settled()
        self.assertEqual(len(today['notes']), 2)
        asks = [c for c in self.model.chats() if 'morning brief' in c['messages'][-1]['content']]
        self.assertEqual(len(asks), 1)
        facts = asks[0]['messages'][-1]['content']
        self.assertIn('whatTheyToldYouBeforeThisPlan', facts)
        self.assertIn('Short on time this week', facts)
        self.assertNotIn('Wants more arm work', facts)


class OuraTests(ServiceBase):
    oura_numbers = {'readiness': 58, 'sleep': 74}

    def connect(self):
        status, body, _ = self.http('GET', '/v1/profiles/alpha/oura')
        self.assertEqual((status, body['configured'], body['connected']), (200, True, False))
        self.assertEqual(body['connectURL'], 'https://host.example.org/coach/v1/oura/connect?profile=alpha')
        status, link, _ = self.http('POST', '/v1/profiles/alpha/oura/connect')         # for an app that opens it itself
        self.assertEqual((status, link['url'].startswith('https://cloud.ouraring.com/')), (200, True), link)
        status, _, headers = self.http('GET', '/v1/oura/connect?profile=alpha')
        self.assertEqual(status, 302)
        location = headers['Location']
        self.assertTrue(location.startswith(oura.AUTHORIZE_URL + '?'))
        state = dict(urllib.parse.parse_qsl(urllib.parse.urlsplit(location).query))['state']
        status, page, _ = self.http('GET', '/v1/oura/callback?' + urllib.parse.urlencode({'code': 'c1', 'state': state}))
        self.assertEqual(status, 200)
        self.assertIn('Oura is connected for Alex', page)
        status, page, _ = self.http('GET', '/v1/oura/callback?' + urllib.parse.urlencode({'code': 'c1', 'state': state}))
        self.assertEqual(status, 400)                                   # a state works once

    def test_connect_and_scores(self):
        self.connect()
        status, body, _ = self.http('GET', '/v1/profiles/alpha/oura')
        self.assertTrue(body['connected'])
        self.assertEqual((body['latest']['readiness'], body['latest']['sleep'], body['latest']['day']),
                         (58, 74, self.today))
        status, today, _ = self.http('GET', '/v1/profiles/alpha/today')
        self.assertEqual(today['oura']['readiness'], 58)
        self.assertEqual(self.http('POST', '/v1/profiles/alpha/oura/disconnect')[0], 204)
        self.assertFalse(self.http('GET', '/v1/profiles/alpha/oura')[1]['connected'])

    def test_morning_check_switches_once(self):
        self.connect()
        done = self.service.tier_check(force=True)
        self.assertEqual(done, {'alpha': 'switched to lower'})
        record = tiers.load(self.state, 'alpha', self.today)
        self.assertEqual((record['current'], record['recommended'], record['decidedBy']), ('lower', 'lower', 'oura'))
        self.assertIn('Readiness 58 is under 70', record['reason'])
        status, today, _ = self.http('GET', '/v1/profiles/alpha/today')
        self.assertEqual(today['tier']['current'], 'lower')
        self.assertEqual(self.service.tier_check(force=True), {'alpha': 'already decided'})
        # a person's choice is never undone by the check
        status, up, _ = self.http('POST', '/v1/profiles/alpha/today/tier', {'tier': 'higher'})
        self.assertEqual(up['tier']['current'], 'higher')
        self.assertEqual(self.service.tier_check(force=True), {'alpha': 'already decided'})
        self.assertEqual(tiers.load(self.state, 'alpha', self.today)['decidedBy'], 'person')


NOTIFY_SCRIPT = """import json, os, sys
notice = json.load(sys.stdin)
if os.path.exists(sys.argv[1] + '.fail'):
    sys.stderr.write('the phone service did not answer\\n')
    sys.exit(3)
with open(sys.argv[1], 'a') as handle:
    handle.write(json.dumps(notice) + '\\n')
"""


class NoticeBase(ServiceBase):
    def setUp(self):
        super().setUp()
        self.sent_file = os.path.join(self.tmp, 'notices.jsonl')
        script = os.path.join(self.tmp, 'notify.py')
        with open(script, 'w') as handle:
            handle.write(NOTIFY_SCRIPT)
        self.cfg.notify_command = [sys.executable, script, self.sent_file]
        self.at(7)

    def at(self, hour):
        day = dt.date.fromisoformat(self.today)
        self.service.local_now = lambda: dt.datetime(day.year, day.month, day.day, hour, 5)

    def sent(self):
        if not os.path.exists(self.sent_file):
            return []
        with open(self.sent_file) as handle:
            return [json.loads(line) for line in handle if line.strip()]

    def notices(self):
        done = self.service.morning_notices()
        self.assertTrue(self.service.wait_for_jobs(30))
        return done


class NoticesTests(NoticeBase):
    def test_one_morning_notice_with_the_brief(self):
        self.at(5)
        self.assertEqual(self.notices(), {})                       # before notify_from_hour
        self.at(7)
        self.assertEqual(self.notices(), {'alpha': 'brief being written'})
        sent = self.sent()                                          # the brief's job sent it when it was done
        self.assertEqual(len(sent), 1)
        notice = sent[0]
        self.assertEqual((notice['id'], notice['kind'], notice['profile'], notice['name'], notice['date']),
                         ('alpha-%s-morning' % self.today, 'morning', 'alpha', 'Alex', self.today))
        self.assertEqual(notice['title'], 'Upper body, full plan today')
        self.assertTrue(notice['body'].startswith('Fresh and rested, so go full today.\n'), notice['body'])
        self.assertIn('sets · full plan', notice['body'])
        self.assertEqual(self.notices(), {'alpha': 'already sent'})
        self.assertEqual(len(self.sent()), 1)
        self.at(12)
        self.assertEqual(self.notices(), {})                       # after the morning
        status, body, _ = self.http('GET', '/v1/status')
        self.assertTrue(body['notices']['configured'])

    def test_a_failed_send_is_tried_again(self):
        open(self.sent_file + '.fail', 'w').close()
        self.today_settled()
        self.assertEqual(self.notices(), {'alpha': 'not delivered'})
        os.remove(self.sent_file + '.fail')
        self.assertEqual(self.notices(), {'alpha': 'morning sent'})
        self.assertEqual(len(self.sent()), 1)

    def test_no_notice_once_the_workout_started_and_none_without_a_command(self):
        self.companion.assigned[('alpha', self.today)]['status'] = 'in_progress'
        self.service.forget('daily')
        self.assertEqual(self.notices(), {'alpha': 'started or done'})
        self.cfg.notify_command = []
        self.assertEqual(self.notices(), {})
        self.assertEqual(self.sent(), [])

    def test_without_the_model_the_notice_has_the_plan(self):
        self.model.health_status = 'loading'
        self.service.model_seen = (0.0, None)
        self.assertEqual(self.notices(), {'alpha': 'morning sent'})
        notice = self.sent()[0]
        self.assertEqual(notice['title'], 'Synthetic plan, full plan')
        self.assertIn('sets · full plan', notice['body'])


class NoticesWithOura(NoticeBase):
    oura_numbers = {'readiness': None, 'sleep': None}

    def test_waits_for_the_scores_then_the_wait_hour(self):
        OuraTests.connect(self)
        self.assertEqual(self.notices(), {'alpha': 'waiting for Oura'})
        self.at(8)                                                  # notify_wait_hour: goes out without them
        self.assertIn(self.notices()['alpha'], ('brief being written', 'morning sent'))
        self.assertEqual(len(self.sent()), 1)

    def test_one_update_when_the_version_changes_later(self):
        OuraTests.connect(self)
        self.at(8)
        self.notices()
        self.assertEqual([n['kind'] for n in self.sent()], ['morning'])
        self.oura.values.update(readiness=55, sleep=60)            # the ring syncs: the lighter version
        self.service.forget('oura')
        self.assertEqual(self.service.tier_check(force=True), {'alpha': 'switched to lower'})
        self.assertEqual(self.notices(), {'alpha': 'update sent'})
        update = self.sent()[-1]
        self.assertEqual((update['kind'], update['title']), ('update', 'Now the lighter version'))
        self.assertIn('Readiness 55', update['body'])
        self.assertEqual(self.notices(), {'alpha': 'already sent'})

    def test_no_update_after_they_switch_it_themselves(self):
        OuraTests.connect(self)
        self.at(8)
        self.notices()
        status, body, _ = self.http('POST', '/v1/profiles/alpha/today/tier', {'tier': 'lower'})
        self.assertEqual(status, 200, body)
        self.assertEqual(self.notices(), {'alpha': 'they switched it themselves'})
        self.assertEqual(self.notices(), {'alpha': 'already sent'})
        self.assertEqual([n['kind'] for n in self.sent()], ['morning'])


class ServiceSettingsFile(unittest.TestCase):
    def test_rules(self):
        import tempfile
        tmp = tempfile.mkdtemp(prefix='coach-settings-')
        bad = private(tmp, 'bad.json', {'listen': '0.0.0.0:8748', 'path_prefix': 'x/', 'public_url': 'http://x',
                                         'profiles': [{'key': 'Bad Key', 'name': 'X'}], 'surprise': 1})
        problems = ' | '.join(coach_service.load_service_settings(bad).problems)
        for expected in ('unknown setting "surprise"', 'listen must be a loopback', 'path_prefix must start',
                         'public_url must be an https', 'no server_key_file and no allowed_logins', '"profiles" has a value'):
            self.assertIn(expected, problems)
        hours = private(tmp, 'hours.json', {'allowed_logins': ['a@example.org'], 'profiles': [{'key': 'a', 'name': 'A'}],
                                            'notify_command': ['/bin/true'], 'notify_from_hour': 24,
                                            'notify_wait_hour': 8})
        self.assertEqual(coach_service.load_service_settings(hours).problems, ['setting "notify_from_hour" has a value of the wrong kind'])
        self.assertIn('does not exist', coach_service.load_service_settings(os.path.join(tmp, 'none.json')).problems[0])

    def test_brain_parsing(self):
        self.assertEqual(voice.parse_chat('{"reply": "Hi **there**", "suggest": "lower"}'), ('Hi there', 'lower'))
        self.assertEqual(voice.parse_chat('```json\n{"reply": "Ok", "suggest": "none"}\n```'), ('Ok', None))
        self.assertEqual(voice.parse_chat('<think>hmm</think>Just text'), ('Just text', None))
        full = voice.parse_chat_full(json.dumps({'reply': 'Ok', 'suggest': 'none', 'feedback': {
            'note': '  Knees   sore ', 'avoid': ['Lunges', 'lunges', 7], 'prefer': [], 'days': True,
            'forget': ['n_1234abcd', 'm_x']}}))
        self.assertEqual(full, ('Ok', None, {'note': 'Knees sore', 'avoid': ['Lunges'], 'prefer': [], 'days': 0,
                                             'forget': ['n_1234abcd']}))
        empty = json.dumps({'reply': 'Ok', 'suggest': 'none', 'feedback': NO_FEEDBACK})
        self.assertIsNone(voice.parse_chat_full(empty)[2])
        self.assertIsNone(voice.parse_chat_full('{"reply": "Ok", "feedback": "nope"}')[2])
        self.assertIn('feedback', voice.CHAT_SCHEMA['required'])
        self.assertEqual(voice.clean_text('# Title\n* one\n\n\n\nend'), 'Title\n- one\n\nend')
        long_reply = json.dumps({'reply': 'First sentence here. ' * 40, 'suggest': 'none'})
        reply = voice.parse_chat(long_reply)[0]
        self.assertLessEqual(len(reply), voice.REPLY_MAX)
        self.assertTrue(reply.endswith('here.'), reply[-30:])

    def test_short_pieces(self):
        plan = {'title': 'Daily Lift: Legs — Squat & Hinge (lighter)', 'minutes': 44, 'sets': 15}
        tier = {'current': 'lower', 'reason': 'Readiness 62 is under 70, so the lighter version'}
        words = voice.parse_brief(json.dumps({
            'headline': 'Legs today, the lighter version of the plan because of how you slept', 'line': 'x ' * 200,
            'tips': ['one', 'two', 'three']}), plan, tier)
        self.assertLessEqual(len(words['headline']), voice.HEADLINE_MAX)
        self.assertLessEqual(len(words['line']), voice.LINE_MAX)
        self.assertEqual(words['tips'], ['One', 'Two'])
        plain = voice.parse_brief('Good morning, Alex! Legs today, lighter. More words follow here.', plan, tier)
        self.assertEqual((plain['headline'], plain['line'], plain['tips']), ('Legs, lighter version',
                                                                            'Legs today, lighter.', []))
        title, body = voice.notice_words(plan, tier, update_from='higher')
        self.assertEqual(title, 'Now the lighter version')
        self.assertEqual(body, 'Readiness 62 is under 70, so the lighter version\n44 min · 15 sets · lighter version')
        title, body = voice.notice_words(plan, {'current': 'higher'})
        self.assertEqual((title, body), ('Legs, full plan', 'Daily Lift: Legs — Squat & Hinge (lighter)\n44 min · 15 sets · full plan'))
        report = voice.parse_report('<think>x</think>It went well. More.\n- a\nNext time: go heavier.')
        self.assertEqual((report['headline'], report['line'], report['next']), ('How it went', 'It went well.', 'Go heavier.'))

    def test_a_list_comes_as_points(self):
        text = json.dumps({'reply': "Here's what's in it:", 'points': ['- Goblet squat and deadlift', 'Split squat', '',
                                                                      'Lunges', 'One too many'], 'suggest': 'none'})
        self.assertEqual(voice.parse_chat(text)[0],
                         "Here's what's in it:\n- Goblet squat and deadlift\n- Split squat\n- Lunges")
        self.assertEqual(voice.parse_chat(json.dumps({'reply': 'Just this.', 'suggest': 'none'}))[0], 'Just this.')
        self.assertEqual(voice.split_points('Two things:\n- one\n- two'), {'reply': 'Two things:', 'points': ['one', 'two']})
        messages = voice.chat_messages('Alex', {}, [{'role': 'coach', 'text': 'Two things:\n- one\n- two'}], 'And?')
        self.assertEqual(json.loads(messages[3]['content'])['points'], ['one', 'two'])
        self.assertIn('points', voice.CHAT_SCHEMA['required'])

    def test_only_a_workout_of_the_same_kind_is_compared(self):
        def workout(*ids):
            return {'movements': [{'movementId': i} for i in ids]}
        push = workout('bench', 'press', 'fly', 'triceps', 'dips')
        self.assertTrue(voice.alike(push, workout('bench', 'press', 'fly', 'pushup')))
        self.assertFalse(voice.alike(push, workout('row', 'curl', 'pulldown', 'bench')), 'one shared movement')
        self.assertTrue(voice.alike(push, workout('bench', 'press', 'a', 'b', 'c', 'd', 'e', 'f')),
                        'two of the smaller one\'s five: 40%')
        self.assertFalse(voice.alike(push, None))

    def test_standouts(self):
        def move(ident, name, weights, top=None, modes=None, warm=0):
            sets = [{'reps': 10, 'weightLb': w, 'warmUp': i < warm, 'modes': (modes or {}).get(i, [])}
                    for i, w in enumerate(weights)]
            return {'movementId': ident, 'name': name, 'sets': sets, 'workingSets': len(weights) - warm,
                    'topWeightLb': top if top is not None else max(weights)}
        now = {'durationMin': 50, 'volumeLb': 9000, 'reps': 200, 'movements': [
            move('a', 'Bench Press', [54, 54, 54]),                           # held
            move('b', 'Overhead Press', [29, 25, 25]),                        # faded
            move('c', 'Fly', [30, 30, 20], modes={2: ['dropSet']}),          # a drop set falls on purpose: held
            move('d', 'Row', [20, 60, 60, 60], warm=1),                       # heavier than last time
            move('e', 'Curl', [20, 20]),                                      # lighter than last time
        ]}
        before = {'durationMin': 40, 'volumeLb': 8000, 'movements': [
            {'movementId': 'd', 'topWeightLb': 55}, {'movementId': 'e', 'topWeightLb': 25}]}
        found = voice.standouts(now, before, limit=10)
        self.assertEqual([(s['name'], s['kind']) for s in found],
                         [('Row', 'up'), ('Overhead Press', 'faded'), ('Curl', 'down'), ('Bench Press', 'held')])
        self.assertEqual(found[0]['text'], '60 lb, up from 55')
        self.assertEqual(found[1]['text'], '29 to 25 lb across the sets')
        self.assertEqual(found[3]['text'], '54 lb for all 3 sets')
        self.assertEqual(len(voice.standouts(now, before)), voice.STANDOUTS_MAX)
        self.assertEqual(voice.workout_stats(now)['sets'], 14)
        self.assertEqual(voice.compare_view(before)['minutes'], 40)
        self.assertIsNone(voice.compare_view(None))


if __name__ == '__main__':
    unittest.main()
