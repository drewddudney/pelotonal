#!/usr/bin/env python3
"""A stand-in for the household's AI coach (COACH_API.md v1), so Home
Gym's coach sheet and Daily Lift's Oura row can be tested on the simulator without the model, the trainer or Oura.
Synthetic data only; listens on loopback only; checks no Tailscale identity (as the real service does with
allow_unauthenticated_loopback, which is for one machine only).

Every route answers with and without the /coach prefix:

  GET    /v1/status
  GET    /v1/profiles/{p}/today
  POST   /v1/profiles/{p}/today/tier          {"tier": "higher" | "lower"} -> today (after --switch-delay s)
  GET    /v1/profiles/{p}/chat[?limit=50]
  POST   /v1/profiles/{p}/chat                {"text": "..."} -> {"reply", "messages"} (after --chat-delay s)
  DELETE /v1/profiles/{p}/chat                204
  POST   /v1/profiles/{p}/custom/add          {"id"} of a preview card -> {"id", "workoutId", "title"}
  GET    /v1/profiles/{p}/oura
  POST   /v1/profiles/{p}/oura/connect        {"url"}: the sign-in page below
  POST   /v1/profiles/{p}/oura/disconnect     204
  GET    /v1/profiles/{p}/notes               {"notes": [...]}: the planning notes that still count, newest first
  DELETE /v1/profiles/{p}/notes/{id}          204; 404 for an id it doesn't know
  GET    /v1/profiles/{p}/away                {"away": null | {"from", "back", "away", "days"}}
  PUT    /v1/profiles/{p}/away                {"back": "YYYY-MM-DD"} -> {"away": {...}}; 400 for a day it won't take
  DELETE /v1/profiles/{p}/away                204 (back)
  GET    /v1/oura/connect?profile={p}         a browser page: the stub marks Oura connected (no real Oura)

Planning notes: a chat message that sounds like feedback (hurt, sore, too, more, less, don't, no; not a
question) gets an answer with "noted", a note the next Daily Lifts use (leaving out or favouring movements it names);
one that says forget or remove gets "forgot", the notes it took out. today carries "notes" too.

  python3 -B phone/tools/coach_stub.py --port 8794
  curl -s -X POST http://127.0.0.1:8794/_stub/mode -d '{"day": "light"}'
  curl -s -X POST http://127.0.0.1:8794/_stub/mode -d '{"brief": "pending", "pendingFor": 12}'
  curl -s -X POST http://127.0.0.1:8794/_stub/mode -d '{"chatDelay": 20}'   # answers take 20 s until a reset
  curl -s -X POST http://127.0.0.1:8794/_stub/reset          # default modes, the canned threads, Oura connected
  curl -s http://127.0.0.1:8794/_stub/state                  # modes, each profile's version and Oura, the requests

Modes (POST /_stub/mode, any subset; setting one resets what it covers):
  day      full (default: readiness 84, the full version on the trainer and recommended) | light (readiness 62: the
           lighter version on the trainer and recommended)
  plan     planned (default) | in_progress | completed (both: canSwitch false) | none (no Daily Lift today) |
           untiered (a plan without versions: tier null)
  brief    ready (default) | pending (null and pending for `pendingFor` s, default 10, then written) | none
  report   ready (default) | pending (as brief) | none | noworkout (lastWorkout null)
  oura     connected (default) | syncing (connected, today's scores not in) | off (not connected) |
           unconfigured (no Oura app on the service: configured false, connectURL null)
  model    up (default) | down (status says unreachable; brief and report null, not pending; POST chat 503)
  chat     thread (default: two exchanges, the last answer with a switch_tier action) | empty
  notes    seeded (default: two notes for Alex, one for Sam, and an expired one that isn't listed) | empty |
           absent (a service older than notes: no "notes" in today, no "noted" or "forgot", the notes routes 404)
  words    short (default: brief and report in pieces, with the report's figures and standouts, as the coach writes them
           by default) | long (text only, as before: the app folds it)
  switch   ok (default) | 409 | 503 (POST .../today/tier answers that)
  login    ok (default) | forbidden (every /v1 route answers 403, as a login not in allowed_logins)
"""
import argparse
import datetime
import json
import re
import secrets
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, quote, urlsplit

PREFIX = '/coach'
PROFILES = {'one': 'Alex', 'two': 'Sam'}     # --person KEY=NAME (repeatable) names others
MODES = {
    'day': ('full', 'light'),
    'plan': ('planned', 'in_progress', 'completed', 'none', 'untiered'),
    'brief': ('ready', 'pending', 'none'),
    'report': ('ready', 'pending', 'none', 'noworkout'),
    'oura': ('connected', 'syncing', 'off', 'unconfigured'),
    'model': ('up', 'down'),
    'chat': ('thread', 'empty'),
    'notes': ('seeded', 'empty', 'absent'),
    'words': ('short', 'long'),
    'switch': ('ok', '409', '503'),
    'login': ('ok', 'forbidden'),
}
ARGS = None


def item(name, reps, modes=()):
    return {'name': name, 'reps': reps, 'modes': list(modes)}


# Today's synthetic Daily Lift in its two versions (sets = rounds x movements, summed).
PLANS = {
    'higher': {'minutes': 66, 'trainerMinutes': 58, 'sets': 23, 'blocks': [
        {'rounds': 4, 'items': [item('Goblet Squat', 10, ['Warm-up', 'Chains', 'Spotter']),
                                item('Romanian Deadlift', 10, ['Eccentric', 'Spotter'])]},
        {'rounds': 3, 'items': [item('Split Squat', 8, ['Spotter']), item('Romanian Deadlift', 10, ['Eccentric'])]},
        {'rounds': 3, 'items': [item('Lateral Lunge', 10), item('Glute Bridge', 12),
                                item('Standing Calf Raise', 15, ['Burnout'])]},
    ]},
    'lower': {'minutes': 44, 'trainerMinutes': 39, 'sets': 15, 'blocks': [
        {'rounds': 3, 'items': [item('Goblet Squat', 10, ['Warm-up', 'Spotter']), item('Romanian Deadlift', 8, ['Spotter'])]},
        {'rounds': 3, 'items': [item('Split Squat', 8), item('Romanian Deadlift', 8)]},
        {'rounds': 1, 'items': [item('Lateral Lunge', 10), item('Glute Bridge', 12), item('Standing Calf Raise', 12)]},
    ]},
}
TITLE = 'Daily Lift: Legs — Squat & Hinge'
SCORES = {
    'full': {'readiness': 84, 'sleep': 77, 'hrv': 52, 'restingHr': 51, 'resilience': 'solid', 'temperature': -0.1},
    'light': {'readiness': 62, 'sleep': 58, 'hrv': 38, 'restingHr': 56, 'resilience': 'limited', 'temperature': 0.3},
}
REASONS = {
    'full': 'Readiness 84 and sleep 77, so the full plan.',
    'light': 'Readiness 62 and HRV 38 are below your usual, so the lighter version.',
    None: 'No Oura numbers for today, so the plan as made.',
}
BRIEFS = {
    'full': ("Legs today, the full version. Readiness 84 and sleep 77 say yesterday's push day is behind you.\n"
             "- Ease into the goblet squats: the warm-up set is there for your knees.\n"
             "- Lower the deadlifts slowly, about 3 seconds down.\n"
             "- Keep the rests short; the plan is sized at your own pace."),
    'light': ("A lighter legs day. Readiness 62 and HRV 38 after a short night, so the 44-minute version is on the "
              "trainer.\n"
              "- The same movements, fewer rounds: 15 sets instead of 23.\n"
              "- Skip the last round if your form slips.\n"
              "- Feeling better than the numbers say? The full version is still there."),
    None: ("Legs today, the full version. Without Oura numbers I go by your workouts: yesterday was push, so your legs "
           "are rested.\n"
           "- Ease into the goblet squats: the warm-up set is there for your knees.\n"
           "- Lower the deadlifts slowly, about 3 seconds down."),
}
# The short form: headline, line, tips; `text` joins them for older apps.
SHORT_BRIEFS = {
    'full': {'headline': 'Legs, full plan today', 'line': "Readiness 84: yesterday's push day is behind you.",
             'tips': ['Ease into the goblet squats', 'Lower the deadlifts slowly']},
    'light': {'headline': 'A lighter legs day', 'line': 'Readiness 62 after a short night, so 44 minutes instead of 66.',
              'tips': ['Skip the last round if form slips']},
    None: {'headline': 'Legs, full plan today', 'line': 'Yesterday was push, so your legs are rested.',
           'tips': ['Ease into the goblet squats']},
}
SHORT_REPORT = {'headline': 'Strong push day', 'line': 'Your most volume since November, and the bench went up.',
                'next': 'Keep the overhead press where it is.'}
REPORT_FIGURES = {
    'stats': {'minutes': 60, 'volumeLb': 18450, 'sets': 21, 'reps': 214},
    'compare': {'minutes': 55, 'volumeLb': 17100, 'sets': 21, 'reps': 205, 'title': 'Daily Lift: Push — Chest & Back'},
    'standouts': [{'name': 'Bench Press', 'kind': 'up', 'text': '54 lb, up from 52'},
                  {'name': 'Overhead Press', 'kind': 'faded', 'text': '29 to 25 lb across the sets'},
                  {'name': 'Triceps Extension', 'kind': 'held', 'text': '22 lb for all 3 sets'}],
}


def joined(words):
    parts = [words['headline'], words['line']]
    if words.get('tips'):
        parts.append('\n'.join('- ' + tip for tip in words['tips']))
    if words.get('next'):
        parts.append('Next time: ' + words['next'])
    return '\n\n'.join(parts)


REPORT = ("A strong push day: 18,450 lb in 60 minutes, your most since November.\n"
          "- Bench press went up 2 lb and every rep held its pace.\n"
          "- Your triceps faded in the last round, so the overhead press stays where it is next time.\n"
          "- Legs today, so nothing from yesterday gets in the way.")


def now():
    return datetime.datetime.now(datetime.timezone.utc)


def iso(moment):
    return moment.astimezone(datetime.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def trainer_day(offset=0):
    """The trainer's calendar day: this computer's local day."""
    return (datetime.datetime.now().date() + datetime.timedelta(days=offset)).isoformat()


def local_time(day_offset, hour, minute):
    day = datetime.datetime.now().date() + datetime.timedelta(days=day_offset)
    return datetime.datetime(day.year, day.month, day.day, hour, minute).astimezone()


class Refused(Exception):
    def __init__(self, status, message, retry_after=None):
        super().__init__(message)
        self.status, self.message, self.retry_after = status, message, retry_after


class State:
    def __init__(self):
        self.lock = threading.RLock()
        self.log = []
        self.away = {}             # profile -> {"from", "back"}: the time away (vacation), as the service keeps it
        self.reset()

    def reset(self):
        self.modes = {key: values[0] for key, values in MODES.items()}
        self.pending_until = {'brief': None, 'report': None}
        self.current = {p: 'higher' for p in PROFILES}
        self.oura = {p: 'connected' for p in PROFILES}
        self.threads = {p: canned_thread() for p in PROFILES}
        self.notes = {p: seeded_notes(p) for p in PROFILES}
        self.counter = 10
        self.chat_delay = None

    def next_id(self):
        self.counter += 1
        return 'm_%02d' % self.counter


def message(mid, role, text, at, action=None, noted=None, forgot=None):
    out = {'id': mid, 'role': role, 'text': text, 'at': iso(at), 'action': action}
    # Left out when there's none, as an older service would.
    if noted:
        out['noted'] = noted
    if forgot:
        out['forgot'] = forgot
    return out


def note(nid, text, avoid=(), prefer=(), first=1, last=7, at=None):
    return {'id': nid, 'text': text, 'avoid': list(avoid), 'prefer': list(prefer), 'from': trainer_day(first),
            'until': trainer_day(last), 'at': iso(at or now())}


def seeded_notes(profile):
    """Newest first. Alex's last one has run out, so it isn't listed."""
    if profile == 'alex':
        return [note('n_5d21e0', 'Knees sore after lunges; keep knee-heavy work light.', avoid=['lunges'],
                     first=0, last=6, at=local_time(-1, 19, 40)),
                note('n_2b7f94', 'Wants more pulling work this week.', prefer=['rows', 'pull-ups'],
                     first=-2, last=4, at=local_time(-3, 18, 15)),
                note('n_0a11c3', 'Skip the bar this week; a collar is loose.', avoid=['barbell'],
                     first=-9, last=-3, at=local_time(-10, 7, 30))]
    return [note('n_7c3e52', 'Shoulder tight; no overhead pressing for now.', avoid=['overhead press'],
                 first=0, last=5, at=local_time(-1, 20, 5))]


def active_notes(profile):
    return [n for n in STATE.notes[profile] if n['until'] >= trainer_day()]


def canned_thread():
    start = now() - datetime.timedelta(minutes=26)
    minute = datetime.timedelta(minutes=1)
    return [
        message('m_01', 'user', 'How did yesterday go?', start),
        message('m_02', 'coach', "Well: your most volume since November, and the bench went up 2 lb.",
                start + datetime.timedelta(seconds=7)),
        message('m_03', 'user', 'Is today too much after yesterday?', start + 4 * minute),
        message('m_04', 'coach', "No: your legs are rested and readiness is 84. If your knees feel stiff in the "
                "warm-up, take the lighter version.", start + 4 * minute + datetime.timedelta(seconds=9),
                {'type': 'switch_tier', 'tier': 'lower', 'label': 'Switch to the lighter version'}),
    ]


STATE = State()


def away_view(profile):
    saved = STATE.away.get(profile)
    if not saved:
        return None
    today_day = datetime.date.fromisoformat(trainer_day())
    back = datetime.date.fromisoformat(saved['back'])
    if back <= today_day:
        return None
    return {'from': saved['from'], 'back': saved['back'], 'away': True, 'days': (back - today_day).days}


# MARK: answers

def oura_today(profile):
    state, modes = STATE.oura[profile], STATE.modes
    if modes['oura'] == 'unconfigured' or state == 'off':
        return {'connected': False}
    if state == 'syncing':
        return {'connected': True, 'day': None, 'readiness': None, 'sleep': None, 'hrv': None, 'restingHr': None,
                'resilience': None, 'temperature': None}
    return dict({'connected': True, 'day': trainer_day()}, **SCORES[modes['day']])


def current_tier(profile):
    return STATE.current[profile]


def has_scores(profile):
    return oura_today(profile).get('readiness') is not None


def writing(kind):
    """'ready' with its time, 'pending', or None (not written: the model is down or the mode says none)."""
    modes = STATE.modes
    if modes['model'] == 'down' or modes[kind] == 'none':
        return None, None
    if modes[kind] == 'pending':
        until = STATE.pending_until[kind]
        if until and now() < until:
            return 'pending', None
        return 'ready', until or now()
    return 'ready', (local_time(0, 5, 5) if kind == 'brief' else local_time(-1, 15, 50))


def today(profile):
    modes = STATE.modes
    plan_mode, current = modes['plan'], STATE.current[profile]
    plan = None
    if plan_mode != 'none':
        source = PLANS[current]
        plan = {'status': 'planned' if plan_mode == 'untiered' else plan_mode,
                'workoutId': 'stub-daily-lift-%s-%s' % (profile, current), 'title': TITLE,
                'minutes': source['minutes'], 'trainerMinutes': source['trainerMinutes'], 'sets': source['sets'],
                'blocks': source['blocks']}
    tier = None
    if plan is not None and plan_mode != 'untiered':
        scored = has_scores(profile)
        alternate = 'lower' if current == 'higher' else 'higher'
        tier = {'current': current,
                'recommended': ('higher' if modes['day'] == 'full' else 'lower') if scored else None,
                'reason': REASONS[modes['day'] if scored else None],
                'canSwitch': plan_mode == 'planned',
                'alternate': {'tier': alternate, 'minutes': PLANS[alternate]['minutes'], 'sets': PLANS[alternate]['sets']}}
    brief_state, brief_at = writing('brief')
    brief = None
    if brief_state == 'ready' and plan is not None:
        day = modes['day'] if has_scores(profile) else None
        if modes['words'] == 'short':
            brief = dict(SHORT_BRIEFS[day], text=joined(SHORT_BRIEFS[day]), at=iso(brief_at))
        else:
            brief = {'text': BRIEFS[day], 'at': iso(brief_at)}
    last = None
    if modes['report'] != 'noworkout':
        report_state, report_at = writing('report')
        last = {'activityId': 'stub-activity-push', 'title': 'Daily Lift: Push — Chest, Shoulders & Triceps',
                'date': trainer_day(-1), 'minutes': 60, 'volumeLb': 18450, 'sets': 21,
                'report': {'text': REPORT, 'at': iso(report_at)} if report_state == 'ready' else None,
                'reportPending': report_state == 'pending'}
        if report_state == 'ready' and modes['words'] == 'short':
            last['report'] = dict(SHORT_REPORT, text=joined(SHORT_REPORT), at=iso(report_at))
            last.update(REPORT_FIGURES, compare=dict(REPORT_FIGURES['compare'], date=trainer_day(-7)))
    answer = {'date': trainer_day(), 'profile': {'key': profile, 'name': PROFILES[profile]}, 'plan': plan, 'tier': tier,
              'oura': oura_today(profile), 'brief': brief, 'briefPending': brief_state == 'pending' and plan is not None,
              'lastWorkout': last}
    if modes['notes'] != 'absent':
        answer['notes'] = active_notes(profile)
    answer['away'] = away_view(profile)
    return answer


def oura_status(profile, base):
    configured = STATE.modes['oura'] != 'unconfigured'
    connected = configured and STATE.oura[profile] != 'off'
    return {'configured': configured, 'connected': connected,
            'connectURL': '%s/v1/oura/connect?profile=%s' % (base, quote(profile)) if configured else None,
            'latest': oura_today(profile) if connected else None}


# Words in a message -> the planner's term (longest first, so "split squat" isn't read as "squat").
MOVES = [('split squat', 'split squats'), ('lateral lunge', 'lateral lunges'), ('lunge', 'lunges'),
         ('overhead', 'overhead press'), ('bench', 'bench press'), ('deadlift', 'deadlifts'), ('squat', 'squats'),
         ('pull-up', 'pull-ups'), ('pullup', 'pull-ups'), ('pulling', 'rows'), ('row', 'rows'), ('curl', 'curls'),
         ('calf', 'calf raises'), ('bridge', 'glute bridges'), ('fly', 'chest flies'), ('flies', 'chest flies')]
# A body part -> what the planner leaves out when it hurts and the message names no movement.
PARTS = {'knee': ['lunges', 'split squats'], 'shoulder': ['overhead press'], 'back': ['deadlifts'],
         'elbow': ['skull crushers'], 'wrist': ['front raises'], 'hip': ['lateral lunges'], 'ankle': ['calf raises'],
         'neck': ['shrugs']}
FEEDBACK = re.compile(r"\b(hurt|hurts|sore|too|more|less|don't|dont|no)\b")
FORGET = re.compile(r'\b(forget|remove)\b')
STOP = {'forget', 'remove', 'note', 'notes', 'about', 'that', 'this', 'the', 'please', 'from', 'your', 'with', 'what'}


def moves_in(words):
    """The planner's terms for the movements a message names, in the order of MOVES."""
    found, rest = [], words
    for key, term in MOVES:
        pattern = r'\b' + re.escape(key)
        if re.search(pattern, rest):
            rest = re.sub(pattern, ' ', rest)
            if term not in found:
                found.append(term)
    return found


def make_note(words):
    """A planning note from a message that sounds like feedback, and the coach's answer about it."""
    moves = moves_in(words)
    hurt = re.search(r'\b(hurt|hurts|sore|pain|tight)\b', words)
    part = re.search(r'\b((left|right) )?(knee|shoulder|back|elbow|wrist|hip|ankle|neck)(s)?\b', words)
    if hurt or part:
        verb = 'sore after' if hurt and hurt.group(1) == 'sore' else 'hurt during'
        where = moves[0] if moves else 'the last workout'
        if part:
            base = part.group(3)
            phrase = (part.group(1) or '') + base + (part.group(4) or '')
            avoid = moves or PARTS[base]
            text = '%s %s %s; keep %s-heavy work light.' % (phrase.capitalize(), verb, where, base)
            answer = ("Sorry it hurt. I'll keep %s-heavy work light in your next Daily Lifts.\n"
                      "- Leaving out %s for a week.\n"
                      "- Tell me when it feels better and I'll bring them back." % (base, ' and '.join(avoid)))
        else:
            avoid = moves
            text = 'Something hurt during %s; go easy on it.' % where
            answer = ("Sorry it hurt. I'll go easy on it in your next Daily Lifts.\n"
                      "- %s\n- Tell me where it hurt and I can be more specific."
                      % ('Leaving out %s for a week.' % ' and '.join(avoid) if avoid else 'Lighter starting weights.'))
        return note('n_' + secrets.token_hex(3), text, avoid=avoid), answer
    if 'too easy' in words:
        return (note('n_' + secrets.token_hex(3), 'That workout felt too easy; go up a step.'),
                "Good to hear. I'll make your next Daily Lift a step harder.\n"
                "- Starting weights go up about 2%.\n- The same kind of movements, so you can feel the difference.")
    if 'too hard' in words or 'too much' in words:
        return (note('n_' + secrets.token_hex(3), 'That workout felt too hard; ease off a step.'),
                "Thanks for telling me. I'll ease your next Daily Lift off a step.\n"
                "- Starting weights come down about 5%.\n- Rests stay as they are.")
    if re.search(r'\bmore\b', words):
        return (note('n_' + secrets.token_hex(3), ('More %s in the next workouts.' % ' and '.join(moves)) if moves
                     else 'Wants more of a challenge.', prefer=moves),
                "Noted: %s in your next Daily Lifts." % (('more ' + ' and '.join(moves)) if moves else 'a bit more challenge'))
    avoid = moves
    return (note('n_' + secrets.token_hex(3), ('Leave out %s for now.' % ' and '.join(avoid)) if avoid
                 else 'Said: "%s"' % words.strip()[:80], avoid=avoid),
            "Noted. Your next Daily Lifts %s." % (('leave out ' + ' and '.join(avoid)) if avoid else 'take that into account'))


def forget(profile, words):
    """Takes the notes the message names out (the newest when it names none; all of them for "all")."""
    notes = STATE.notes[profile]
    if not notes:
        return [], "There's nothing in my notes to forget."
    tokens = {t for t in re.findall(r'[a-z\-]{4,}', words) if t not in STOP}
    named = [n for n in notes if tokens & set(re.findall(r'[a-z\-]{4,}', (n['text'] + ' ' + ' '.join(n['avoid'] + n['prefer'])).lower()))]
    gone = notes if re.search(r'\ball\b', words) else (named or notes[:1])
    STATE.notes[profile] = [n for n in notes if n not in gone]
    return ([{'id': n['id'], 'text': n['text']} for n in gone],
            "Done: that's out of my notes, so your next Daily Lifts won't use it.")


def reply_to(profile, text):
    """A canned answer: a short lead and a list, with a switch when the question is about how hard today is."""
    words, current = text.lower(), STATE.current[profile]
    if 'about right' in words or 'just right' in words:
        return ("Good. Your next Daily Lift keeps the same weights and pace.\n"
                "- Keep logging how they feel: it's how the plan stays right.", None)
    if any(w in words for w in ('too much', 'tired', 'sore', 'light', 'easier', 'knee', 'hard')):
        if current == 'higher':
            return ("If you feel it, take the lighter version: the same movements in 44 minutes.\n"
                    "- Readiness is %s, so the full plan is fine on paper.\n"
                    "- How your knees feel in the warm-up counts more than the score.\n"
                    "- You can switch back until you start." % (oura_today(profile).get('readiness') or 'not in yet'),
                    {'type': 'switch_tier', 'tier': 'lower', 'label': 'Switch to the lighter version'})
        return ("You're on the lighter version, which fits today's numbers.\n"
                "- 15 sets, 44 minutes.\n"
                "- If the warm-up feels easy, the full version is still there.",
                {'type': 'switch_tier', 'tier': 'higher', 'label': 'Switch to the full version'})
    if 'focus' in words:
        return ("Depth and control today.\n"
                "- Squat to the same depth every rep.\n"
                "- 3 seconds down on the deadlifts.\n"
                "- End a set early rather than round your back.", None)
    if any(w in words for w in ('last', 'yesterday', 'went', 'go?')):
        return (REPORT, None)
    return ("I read today's plan, your Oura numbers and the last two weeks of workouts.\n"
            "- Today: legs, %d minutes at your pace.\n"
            "- Yesterday: push, 18,450 lb." % PLANS[current]['minutes'], None)


# MARK: the server

class Handler(BaseHTTPRequestHandler):
    server_version = 'CoachStub/1'

    def log_message(self, fmt, *args):
        pass

    def reply(self, status, body=None, html=None):
        if status == 204:
            self.send_response(204)
            self.send_header('Content-Length', '0')
            self.end_headers()
            return
        if html is not None:
            data, kind = html.encode('utf-8'), 'text/html; charset=utf-8'
        else:
            data, kind = json.dumps(body, ensure_ascii=False).encode('utf-8'), 'application/json; charset=utf-8'
        self.send_response(status)
        self.send_header('Content-Type', kind)
        self.send_header('Content-Length', str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def body(self):
        length = int(self.headers.get('Content-Length') or 0)
        raw = self.rfile.read(length) if length else b''
        try:
            return json.loads(raw.decode('utf-8')) if raw else None
        except (ValueError, UnicodeDecodeError):
            raise Refused(400, 'The body is not JSON')

    def do_GET(self):
        self.handle_any('GET')

    def do_POST(self):
        self.handle_any('POST')

    def do_PUT(self):
        self.handle_any('PUT')

    def do_DELETE(self):
        self.handle_any('DELETE')

    def handle_any(self, method):
        parts = urlsplit(self.path)
        path, query = parts.path, parse_qs(parts.query)
        prefixed = path == PREFIX or path.startswith(PREFIX + '/')
        if prefixed:
            path = path[len(PREFIX):] or '/'
        base = 'http://%s%s' % (self.headers.get('Host') or '127.0.0.1:%d' % ARGS.port, PREFIX if prefixed else '')
        body = None
        try:
            if method in ('POST', 'PUT'):
                body = self.body()
            with STATE.lock:
                STATE.log.append({'at': iso(now()), 'method': method, 'path': self.path, 'body': body})
                del STATE.log[:-200]
            result = self.route(method, path, query, body, base)
        except Refused as refused:
            answer = {'error': refused.message}
            if refused.retry_after is not None:
                answer['retryAfter'] = refused.retry_after
            result = (refused.status, answer)
        if len(result) == 3:
            self.reply(result[0], html=result[2])
        else:
            self.reply(*result)

    def route(self, method, path, query, body, base):
        if path.startswith('/_stub/'):
            with STATE.lock:
                return self.admin(method, path, body)
        if STATE.modes['login'] == 'forbidden':
            raise Refused(403, "This Tailscale login isn't allowed to use the coach.")
        if method == 'GET' and path == '/v1/status':
            with STATE.lock:
                return 200, {'ok': True, 'version': '1.0.0-stub', 'model': {'reachable': STATE.modes['model'] == 'up'},
                             'oura': {'configured': STATE.modes['oura'] != 'unconfigured'},
                             'profiles': [{'key': k, 'name': v} for k, v in PROFILES.items()]}
        if method == 'GET' and path == '/v1/oura/connect':
            profile = (query.get('profile') or [''])[0]
            with STATE.lock:
                if profile not in PROFILES:
                    return 404, None, '<p>Unknown profile.</p>'
                if STATE.modes['oura'] == 'unconfigured':
                    return 503, None, '<p>Oura is not set up on this service.</p>'
                STATE.oura[profile] = 'connected'
            return 200, None, ('<!doctype html><meta name="viewport" content="width=device-width">'
                               '<body style="font: 17px -apple-system; padding: 24px">'
                               '<h2>Oura is connected for %s.</h2><p>Stub: no Oura sign-in happened. You can close this '
                               'page.</p></body>' % PROFILES[profile])
        m = re.fullmatch(r'/v1/profiles/([^/]+)(/.*)', path)
        if not m:
            raise Refused(404, 'Unknown path')
        profile, rest = m.group(1), m.group(2)
        if profile not in PROFILES:
            raise Refused(404, 'Unknown profile')
        if method == 'GET' and rest == '/today':
            with STATE.lock:
                return 200, today(profile)
        if method == 'POST' and rest == '/today/tier':
            return self.switch(profile, body)
        if method == 'POST' and rest == '/custom/add':
            with STATE.lock:
                for m in STATE.threads[profile]:
                    card = m.get('workout')
                    if card and card['id'] == (body or {}).get('id'):
                        card['savedWorkoutId'] = 'stub-custom-' + card['id']
                        return 200, {'id': card['id'], 'workoutId': card['savedWorkoutId'], 'title': card['plan']['title']}
            raise Refused(409, 'That preview is out of date. Use the latest workout or ask for a new one.')
        if rest == '/chat':
            if method == 'GET':
                limit = (query.get('limit') or ['50'])[0]
                if not limit.isdigit() or not 1 <= int(limit) <= 200:
                    raise Refused(400, 'limit must be 1-200')
                with STATE.lock:
                    return 200, {'messages': STATE.threads[profile][-int(limit):]}
            if method == 'POST':
                return self.chat(profile, body)
            if method == 'DELETE':
                with STATE.lock:
                    STATE.threads[profile] = []
                return (204,)
        if method == 'GET' and rest == '/oura':
            with STATE.lock:
                return 200, oura_status(profile, base)
        if method == 'POST' and rest == '/oura/connect':
            return 200, {'url': oura_status(profile, base)['connectURL']}
        if method == 'POST' and rest == '/oura/disconnect':
            with STATE.lock:
                STATE.oura[profile] = 'off'
            return (204,)
        if rest == '/away':
            with STATE.lock:
                if method == 'GET':
                    return 200, {'away': away_view(profile)}
                if method == 'DELETE':
                    STATE.away.pop(profile, None)
                    return (204,)
                if method == 'PUT':
                    back = (body or {}).get('back') if isinstance(body, dict) else None
                    try:
                        back_day = datetime.date.fromisoformat(back)
                    except (TypeError, ValueError):
                        raise Refused(400, 'Send {"back": "YYYY-MM-DD"}')
                    first = datetime.date.fromisoformat(trainer_day())
                    if back_day <= first:
                        raise Refused(400, "The day you're back must be after the day you leave")
                    if (back_day - first).days > 90:
                        raise Refused(400, 'A time away can be at most 90 days')
                    STATE.away[profile] = {'from': first.isoformat(), 'back': back_day.isoformat()}
                    return 200, {'away': away_view(profile)}
        notes = re.fullmatch(r'/notes(?:/([^/]+))?', rest)
        if notes:
            with STATE.lock:
                if STATE.modes['notes'] == 'absent':
                    raise Refused(404, 'Unknown path')
                nid = notes.group(1)
                if method == 'GET' and nid is None:
                    return 200, {'notes': active_notes(profile)}
                if method == 'DELETE' and nid is not None:
                    kept = [n for n in STATE.notes[profile] if n['id'] != nid]
                    if len(kept) == len(STATE.notes[profile]):
                        raise Refused(404, 'No such note.')
                    STATE.notes[profile] = kept
                    return (204,)
        raise Refused(404, 'Unknown path')

    def switch(self, profile, body):
        if not isinstance(body, dict) or body.get('tier') not in ('higher', 'lower'):
            raise Refused(400, 'tier must be "higher" or "lower"')
        with STATE.lock:
            forced = STATE.modes['switch']
            if forced == '409':
                raise Refused(409, "Today's plan was changed somewhere else.")
            if forced == '503':
                raise Refused(503, "The trainer isn't reachable right now.", 20)
            if STATE.modes['plan'] in ('in_progress', 'completed'):
                raise Refused(409, 'The workout has started, so its version stays.')
            if STATE.modes['plan'] in ('none', 'untiered'):
                raise Refused(409, "Today's plan has no other version.")
        time.sleep(ARGS.switch_delay)
        with STATE.lock:
            STATE.current[profile] = body['tier']
            return 200, today(profile)

    def chat(self, profile, body):
        text = body.get('text') if isinstance(body, dict) else None
        if not isinstance(text, str) or not 1 <= len(text.strip()) <= 1000:
            raise Refused(400, 'text must be 1-1000 characters')
        with STATE.lock:
            if STATE.modes['model'] == 'down':
                raise Refused(503, "the coach's model isn't answering right now.", 30)
        with STATE.lock:
            delay = ARGS.chat_delay if STATE.chat_delay is None else STATE.chat_delay
        time.sleep(delay)
        with STATE.lock:
            asked = message(STATE.next_id(), 'user', text.strip(), now() - datetime.timedelta(seconds=delay))
            words, action = reply_to(profile, text)
            noted, forgot, lowered = None, None, text.lower()
            if STATE.modes['notes'] != 'absent':
                if FORGET.search(lowered):
                    forgot, words = forget(profile, lowered)
                    action = None
                elif FEEDBACK.search(lowered) and (not lowered.rstrip().endswith('?') or re.search(r'\b(hurt|sore)\b', lowered)):
                    noted, words = make_note(lowered)
                    STATE.notes[profile] = [noted] + [n for n in STATE.notes[profile] if n['text'] != noted['text']]
                    # Feeling it today too: the lighter version is one tap away.
                    action = ({'type': 'switch_tier', 'tier': 'lower', 'label': 'Switch to the lighter version'}
                              if 'too hard' in lowered and current_tier(profile) == 'higher' else None)
            answer = message(STATE.next_id(), 'coach', words, now(), action, noted, forgot)
            if re.search(r'\b(custom|make|build|create)\b', lowered):
                custom = 'custom' in lowered
                moves = (('Bar Bench Press', 3), ('Lying Chest Fly', 3), ('Upright Row', 3),
                         ('Lying Triceps Extension', 2))
                answer['workout'] = {'id': STATE.next_id(), 'day': today(profile)['date'], 'plan': {
                    'kind': 'tonal', 'status': 'planned', 'title': 'Chest and triceps', 'equipment': 'Tonal',
                    'minutes': 34, 'sets': sum(n for _, n in moves), 'restSec': 60,
                    'blocks': [{'rounds': n, 'items': [{'name': name, 'reps': 10, 'modes': []}]} for name, n in moves]}}
                if custom:
                    answer['workout']['custom'] = True
                answer['text'] = ('Save this to your Custom Workouts. Your Daily Lift stays as it is.' if custom
                                  else 'Add this to replace today\u2019s Tonal plan.')
            STATE.threads[profile] += [asked, answer]
            return 200, {'reply': answer, 'messages': STATE.threads[profile][-50:]}

    def admin(self, method, path, body):
        if method == 'GET' and path == '/_stub/state':
            return 200, {'modes': STATE.modes, 'current': STATE.current, 'oura': STATE.oura, 'notes': STATE.notes,
                         'pendingUntil': {k: iso(v) if v else None for k, v in STATE.pending_until.items()},
                         'requests': STATE.log[-60:]}
        if method == 'POST' and path == '/_stub/reset':
            STATE.reset()
            return 200, {'ok': True}
        if method == 'POST' and path == '/_stub/mode':
            if not isinstance(body, dict):
                raise Refused(400, 'Send {"day"?, "plan"?, "brief"?, "report"?, "oura"?, "model"?, "chat"?, ...}')
            pending_for = body.pop('pendingFor', 10)
            if 'chatDelay' in body:
                STATE.chat_delay = float(body.pop('chatDelay'))
            for key, value in body.items():
                value = str(value)
                if key not in MODES or value not in MODES[key]:
                    raise Refused(400, '%s: one of %s' % (key, MODES.get(key)))
                STATE.modes[key] = value
                if key == 'day':
                    STATE.current = {p: 'higher' if value == 'full' else 'lower' for p in PROFILES}
                if key in ('brief', 'report'):
                    STATE.pending_until[key] = now() + datetime.timedelta(seconds=float(pending_for)) if value == 'pending' else None
                if key == 'oura':
                    STATE.oura = {p: {'unconfigured': 'off'}.get(value, value) for p in PROFILES}
                if key == 'chat':
                    STATE.threads = {p: canned_thread() if value == 'thread' else [] for p in PROFILES}
                if key == 'notes' and value != 'absent':
                    STATE.notes = {p: seeded_notes(p) if value == 'seeded' else [] for p in PROFILES}
            return 200, {'modes': STATE.modes}
        raise Refused(404, 'Unknown stub path')


def main():
    global ARGS, STATE
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('--port', type=int, required=True)
    parser.add_argument('--chat-delay', type=float, default=4.0, help='seconds before a chat answer (default 4)')
    parser.add_argument('--switch-delay', type=float, default=1.5, help='seconds a version switch takes (default 1.5)')
    parser.add_argument('--person', action='append', default=[], help='KEY=NAME of somebody it coaches (repeatable)')
    ARGS = parser.parse_args()
    if ARGS.person:
        PROFILES.clear()
        PROFILES.update(p.split('=', 1) for p in ARGS.person)
        STATE = State()
    server = ThreadingHTTPServer(('127.0.0.1', ARGS.port), Handler)
    print(f'coach stub on http://127.0.0.1:{ARGS.port}{PREFIX}', flush=True)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass
    finally:
        server.server_close()


if __name__ == '__main__':
    main()
