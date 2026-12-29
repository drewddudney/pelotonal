"""What the coach says: the morning brief, the report on a finished workout, chat answers and the words of the morning
notice. Pure prompt building and answer parsing; the model call is passed in (`ask(messages, max_tokens, schema=None)
-> text`). Every fact the model sees comes from the trainer, the Daily Lift tier file or Oura; the prompts tell it to
use nothing else.

Short by design: the app shows the plan, the Oura numbers, the workout's figures and its standouts (worked out here
from the numbers, not by the model) beside the coach's words, so it writes a headline, one sentence and up to two
short cues for the morning, a headline, one sentence and one suggestion after a workout, and a sentence or two in
chat. Every piece has a hard length cap here, whatever the model sends.
"""
import json
import re

from . import planner_notes as pn

COACH = 'Coach'              # the name when the settings give none
PERSONA = (
    "You are {coach}, the coach of a small home gym built around a cable strength trainer. You are talking with "
    "{name}. Speak plainly and warmly, like a good coach texting a friend: short sentences, no hype, no emojis, no "
    "headings, no tables, no markdown other than \"- \" bullets. They read you on a phone, so say the one thing that "
    "matters and stop. Use only the facts given in this conversation; never make up numbers, scores, workouts or "
    "history. The trainer picks the weights, so never prescribe pounds. You are "
    "not a doctor: for pain, illness or injury, tell them to rest and check with a professional.")

VERSION_WORDS = {'higher': 'the full plan', 'lower': 'the lighter version'}
SHORT_VERSION = {'higher': 'full plan', 'lower': 'lighter version'}
BRIEF_TOKENS = 500
REPORT_TOKENS = 600
CHAT_TOKENS = 700
MAX_TEXT = 1500
HEADLINE_MAX = 48            # about 6 words
LINE_MAX = 170               # one sentence of about 20 words
TIP_MAX = 64                 # about 8 words
TIPS_MAX = 2
NEXT_MAX = 90                # about 10 words
REPLY_MAX = 600              # a chat answer: a sentence or two, a short list when asked for
POINTS_MAX = 3               # a chat answer's list, when asked for: items of about 8 words
POINT_MAX = 70
STANDOUTS_MAX = 3
NOTICE_TITLE_MAX = 60
NOTICE_BODY_MAX = 240
# Reports saved before the short form (a paragraph, no figures) are written again while still fresh.
REPORT_FORMAT = 2



def _string(limit, low=1):
    return {'type': 'string', 'minLength': low, 'maxLength': limit}


BRIEF_SCHEMA = {
    'type': 'object', 'additionalProperties': False, 'required': ['headline', 'line', 'tips'],
    'properties': {'headline': _string(HEADLINE_MAX), 'line': _string(LINE_MAX),
                   'tips': {'type': 'array', 'maxItems': TIPS_MAX, 'items': _string(TIP_MAX)}}}
REPORT_SCHEMA = {
    'type': 'object', 'additionalProperties': False, 'required': ['headline', 'line', 'next'],
    'properties': {'headline': _string(HEADLINE_MAX), 'line': _string(LINE_MAX), 'next': _string(NEXT_MAX, 0)}}
TERMS = {'type': 'array', 'maxItems': pn.TERMS_MAX, 'items': {'type': 'string', 'maxLength': pn.TERM_MAX}}
FEEDBACK_EMPTY = {'note': '', 'avoid': [], 'prefer': [], 'days': 0, 'forget': []}
CHAT_SCHEMA = {
    'type': 'object', 'additionalProperties': False, 'required': ['reply', 'points', 'suggest', 'feedback'],
    'properties': {
        'reply': {'type': 'string', 'minLength': 1, 'maxLength': REPLY_MAX},
        # A list asked for, as items: the model server's strict JSON allows no line breaks inside a string, so a
        # list written into `reply` stops at its first line ("Here's what's in it:").
        'points': {'type': 'array', 'maxItems': POINTS_MAX, 'items': {'type': 'string', 'maxLength': POINT_MAX}},
        'suggest': {'type': 'string', 'enum': ['none', 'lower', 'higher']},
        # A note for the Daily Lift planner (planner_notes), or the empty one.
        'feedback': {'type': 'object', 'additionalProperties': False,
                     'required': ['note', 'avoid', 'prefer', 'days', 'forget'],
                     'properties': {'note': {'type': 'string', 'maxLength': pn.TEXT_MAX},
                                    'avoid': TERMS, 'prefer': TERMS,
                                    'days': {'type': 'integer', 'minimum': 0, 'maximum': pn.DAYS_MAX},
                                    'forget': {'type': 'array', 'maxItems': 6,
                                               'items': {'type': 'string', 'maxLength': 20}}}},
    },
}


def compact(data):
    return json.dumps(data, ensure_ascii=False, separators=(',', ':'), sort_keys=True)


def clean_text(text, limit=MAX_TEXT):
    """The model's text as the app shows it: no reasoning blocks, no headings or bold, cut to `limit`."""
    text = re.sub(r'<think>.*?</think>', '', text or '', flags=re.S)
    text = re.sub(r'^\s*#+\s*', '', text, flags=re.M)
    text = text.replace('**', '').replace('__', '')
    text = re.sub(r'^\s*[*•]\s+', '- ', text, flags=re.M)
    text = re.sub(r'\n{3,}', '\n\n', text).strip()
    return trim(text, limit)


def trim(text, limit):
    """`text` cut to `limit` characters: at the last sentence or line end that fits when there is one past the
    middle, else at a word, with an ellipsis."""
    if len(text) <= limit:
        return text
    cut = text[:limit]
    end = max(cut.rfind('. '), cut.rfind('.\n'), cut.rfind('! '), cut.rfind('? '), cut.rfind('\n'))
    if end >= limit // 2:
        return cut[:end + 1].rstrip()
    return (cut[:cut.rfind(' ')] if ' ' in cut else cut).rstrip(',;:—– ') + '…'


def one_line(text, limit):
    """`text` as one short line: plain words, no bullet, no line breaks, at most `limit` characters."""
    text = clean_text(text if isinstance(text, str) else '', 20 * limit)
    text = ' '.join(re.sub(r'^\s*-\s+', '', text, flags=re.M).split())
    return trim(text, limit)


GREETING = re.compile(r'^(good (morning|afternoon|evening)|morning|hi|hey|hello)\b', re.I)


def first_sentence(text):
    """The first sentence of plain text that isn't a greeting."""
    sentences = re.split(r'(?<=[.!?])\s+(?=[A-Z0-9"“])', ' '.join((text or '').split()))
    for sentence in sentences:
        if not GREETING.match(sentence):
            return sentence
    return sentences[0] if sentences else ''


def capital(text):
    return text[:1].upper() + text[1:] if text else text


def joined(headline, line, points=(), last=None):
    """The pieces as one text, for apps that show only text: the headline (their lead), the line, the points as
    "- " bullets, then the last line."""
    text = '\n\n'.join(p for p in (headline, line) if p)
    if points:
        text += '\n' + '\n'.join('- ' + p for p in points)
    if last:
        text += '\n\n' + last
    return text


def day_name(plan):
    """"Legs" from "Daily Lift: Legs — Compound Squat & Hinge Focus"."""
    title = re.sub(r'^\s*Daily Lift\s*:\s*', '', (plan or {}).get('title') or '', flags=re.I)
    name = re.split(r'\s+[—–-]\s+|:\s+|\s+\(', title, maxsplit=1)[0].strip()
    return name[:30].strip() or "Today's lift"


def plain_headline(plan, tier):
    """"Legs, full plan": the headline when the coach wrote none."""
    version = SHORT_VERSION.get((tier or {}).get('current'))
    return '%s, %s' % (day_name(plan), version) if version else day_name(plan)


def plan_facts(plan):
    """Today's plan for a prompt: title, minutes, sets and the blocks with names, reps and modes."""
    if not plan:
        return None
    return {'title': plan.get('title'), 'minutesAtTheirPace': plan.get('minutes'), 'workingSets': plan.get('sets'),
            'status': plan.get('status'),
            'blocks': [{'rounds': b.get('rounds'),
                        'movements': [dict({'name': i.get('name'), 'reps': i.get('reps')},
                                           **({'modes': i['modes']} if i.get('modes') else {}))
                                      for i in b.get('items') or []]}
                       for b in plan.get('blocks') or []]}


def tier_facts(tier):
    if not tier:
        return None
    out = {'onTheTrainer': VERSION_WORDS.get(tier.get('current'), tier.get('current')),
           'why': tier.get('reason')}
    other = tier.get('alternate')
    if other:
        out['otherVersion'] = {'is': VERSION_WORDS.get(other.get('tier'), other.get('tier')),
                               'minutes': other.get('minutes'), 'workingSets': other.get('sets')}
    return out


def oura_facts(oura):
    if not oura or not oura.get('connected'):
        return 'not connected'
    if not oura.get('day'):
        return "today's scores are not in yet"
    keys = ('readiness', 'sleep', 'hrv', 'restingHr', 'sleepMinutes', 'resilience', 'temperature')
    return {k: oura.get(k) for k in keys if oura.get(k) is not None}


# ------------------------------------------------------------------------------------------------ brief
def brief_messages(name, day, plan, tier, oura, recent, settings=None, notes=None, coach=COACH):
    facts = {'date': day, 'todaysDailyLift': plan_facts(plan), 'version': tier_facts(tier),
             'ouraToday': oura_facts(oura), 'recentWorkouts': recent or [],
             'dailyLiftSettings': settings}
    if notes:
        facts['whatTheyToldYouBeforeThisPlan'] = notes
    ask = ("Write {name}'s morning brief for today's Daily Lift as JSON with three parts. headline: at most 6 words "
           "naming the day and the version on the trainer (like \"Legs, full plan today\" or \"Push day, lighter "
           "version\"). line: one sentence of at most 20 words: why this version, or what today is about%s. tips: "
           "zero, one or two cues for today's movements, at most 8 words each (like \"Slow the deadlift on the way "
           "down\"). The app shows the blocks, minutes, sets and Oura numbers beside your words, so don't list them "
           "and don't greet. Mention an Oura score only if one is given.").format(name=name) % (
        ", or how it follows what they told you (whatTheyToldYouBeforeThisPlan) without claiming more than the plan "
        "shows" if notes else '')
    return [{'role': 'system', 'content': PERSONA.format(name=name, coach=coach)},
            {'role': 'user', 'content': 'Facts (JSON): %s\n\n%s' % (compact(facts), ask)}]


def parse_brief(text, plan=None, tier=None):
    """{headline, line, tips, text} from the model's answer, each piece cut to its cap; `text` joins them for apps that
    show only text. A plain-text answer gives its first sentence as the line; a missing headline comes from the plan."""
    data = extract_json(text)
    if isinstance(data, dict) and isinstance(data.get('line'), str):
        headline = one_line(data.get('headline'), HEADLINE_MAX).rstrip('.')
        line = one_line(data['line'], LINE_MAX)
        tips = data.get('tips') if isinstance(data.get('tips'), list) else []
        tips = [one_line(t, TIP_MAX).rstrip('.') for t in tips if isinstance(t, str)]
    else:
        headline, line, tips = '', one_line(first_sentence(clean_text(text)), LINE_MAX), []
    headline = headline or plain_headline(plan, tier)
    tips = [capital(t) for t in tips if t][:TIPS_MAX]
    return {'headline': headline, 'line': line, 'tips': tips, 'text': joined(headline, line, tips)}


def brief(ask, name, day, plan, tier, oura, recent, settings=None, notes=None, coach=COACH):
    """{headline, line, tips, text}."""
    answer = ask(brief_messages(name, day, plan, tier, oura, recent, settings, notes, coach), BRIEF_TOKENS,
                 schema=BRIEF_SCHEMA)
    return parse_brief(answer, plan, tier)


# ------------------------------------------------------------------------------------------------ report
def workout_facts(workout):
    """A finished workout for a prompt: totals and each movement's sets."""
    return {'title': workout.get('title'), 'date': workout.get('date'), 'minutes': workout.get('durationMin'),
            'volumeLb': workout.get('volumeLb'), 'reps': workout.get('reps'), 'calories': workout.get('calories'),
            'movements': [{'name': m.get('name'), 'block': m.get('block'),
                           'sets': ['%sx%s lb' % (s.get('reps'), s.get('weightLb')) if s.get('weightLb') is not None
                                    else '%s reps' % s.get('reps') for s in m.get('sets') or []],
                           'topWeightLb': m.get('topWeightLb'), 'volumeLb': m.get('volumeLb')}
                          for m in workout.get('movements') or []]}


def comparisons(workout, previous):
    """Per movement: this workout's top weight and volume against the same movement in `previous` (an earlier
    workout of the same kind), when both have it."""
    if not previous:
        return []
    before = {m.get('movementId'): m for m in previous.get('movements') or [] if m.get('movementId')}
    out = []
    for m in workout.get('movements') or []:
        old = before.get(m.get('movementId'))
        if old is None:
            continue
        out.append({'name': m.get('name'), 'topWeightLb': m.get('topWeightLb'), 'before': old.get('topWeightLb'),
                    'volumeLb': m.get('volumeLb'), 'volumeBefore': old.get('volumeLb')})
    return out


def _num(value):
    return value if isinstance(value, (int, float)) and not isinstance(value, bool) else None


def lb(value):
    """45 -> "45", 47.5 -> "47.5"."""
    return '%d' % round(value) if abs(value - round(value)) < 0.05 else '%.1f' % value


def working_sets(movement):
    return [s for s in movement.get('sets') or [] if isinstance(s, dict) and not s.get('warmUp')]


def alike(workout, other, share=0.4):
    """Whether two workouts are the same kind, by the movements they share: at least two, and at least `share` of the
    smaller one's (a push day isn't compared with a pull day that has the same target area)."""
    def ids(w):
        return {m.get('movementId') for m in (w or {}).get('movements') or [] if isinstance(m, dict) and m.get('movementId')}
    mine, theirs = ids(workout), ids(other)
    shared = len(mine & theirs)
    return bool(mine and theirs) and shared >= max(2, share * min(len(mine), len(theirs)))


def workout_stats(workout):
    """The figures the app shows for a finished workout: {minutes, volumeLb, sets, reps}."""
    movements = [m for m in workout.get('movements') or [] if isinstance(m, dict)]
    sets = sum(m['workingSets'] if isinstance(m.get('workingSets'), int) else len(working_sets(m)) for m in movements)
    return {'minutes': workout.get('durationMin'), 'volumeLb': _num(workout.get('volumeLb')), 'sets': sets or None,
            'reps': workout.get('reps')}


def compare_view(previous):
    """The earlier workout of the same kind as figures, for the app's "than last time": {date, title, minutes,
    volumeLb, sets, reps}, or None."""
    if not previous:
        return None
    return dict(workout_stats(previous), date=previous.get('date'), title=previous.get('title'))


FALLS_ON_PURPOSE = frozenset(('dropSet', 'burnout'))


def standouts(workout, previous, limit=STANDOUTS_MAX):
    """Up to `limit` movements worth a look, from the numbers alone, best news first: heavier than the same movement
    last time ("up"), a weight that fell across the working sets ("faded"; drop sets and burnouts fall on purpose and
    don't count), lighter than last time ("down"), one weight for every set ("held"). Each {name, kind, text}."""
    before = {m.get('movementId'): m for m in (previous or {}).get('movements') or []
              if isinstance(m, dict) and m.get('movementId')}
    found = []
    for m in workout.get('movements') or []:
        if not isinstance(m, dict):
            continue
        name = ' '.join(str(m.get('name') or '').split())[:40]
        if not name:
            continue
        top = _num(m.get('topWeightLb'))
        old = _num((before.get(m.get('movementId')) or {}).get('topWeightLb'))
        weights = [w for w in (_num(s.get('weightLb')) for s in working_sets(m)
                               if not FALLS_ON_PURPOSE.intersection(s.get('modes') or [])) if w]
        if top and old and abs(top - old) >= 1:
            kind = 'up' if top > old else 'down'
            found.append({'name': name, 'kind': kind, 'text': '%s lb, %s from %s' % (lb(top), kind, lb(old))})
        elif len(weights) >= 2 and weights[-1] <= weights[0] - 2 and weights[-1] <= weights[0] * 0.95:
            found.append({'name': name, 'kind': 'faded',
                          'text': '%s to %s lb across the sets' % (lb(weights[0]), lb(weights[-1]))})
        elif len(weights) >= 3 and max(weights) - min(weights) < 1:
            found.append({'name': name, 'kind': 'held',
                          'text': '%s lb for all %d sets' % (lb(weights[0]), len(weights))})
    rank = {'up': 0, 'faded': 1, 'down': 2, 'held': 3}
    found.sort(key=lambda s: rank[s['kind']])
    return found[:limit]


def report_messages(name, workout, plan_info, previous, recent, shown=None, coach=COACH):
    facts = {'finishedWorkout': workout_facts(workout), 'plannedAs': plan_info,
             'sameMovementsLastTime': ({'date': previous.get('date'), 'title': previous.get('title'),
                                        'movements': comparisons(workout, previous)} if previous else None),
             'recentWorkouts': recent or [], 'standoutsTheAppShows': shown or []}
    ask = ("Tell {name} how this workout went, as JSON with three parts. headline: at most 6 words on the session as "
           "a whole (like \"More volume than your last push\" or \"Steady legs day\"). line: one sentence of at most "
           "22 words with the one thing worth knowing from the facts (a standout, or how it compares with the recent "
           "workouts). next: one thing to try next time, at most 10 words (like \"Hold one weight on the overhead "
           "press\"), or \"\" when there is nothing useful. The app shows the minutes, volume, sets and the "
           "standouts beside your words, so don't repeat their numbers.").format(name=name)
    return [{'role': 'system', 'content': PERSONA.format(name=name, coach=coach)},
            {'role': 'user', 'content': 'Facts (JSON): %s\n\n%s' % (compact(facts), ask)}]


def parse_report(text):
    """{headline, line, next, text} from the model's answer, each piece cut to its cap. A plain-text answer gives its
    first sentence as the line and its "Next time:" line, if any, as next."""
    data = extract_json(text)
    if isinstance(data, dict) and isinstance(data.get('line'), str):
        headline = one_line(data.get('headline'), HEADLINE_MAX).rstrip('.')
        line = one_line(data['line'], LINE_MAX)
        after = one_line(data.get('next'), NEXT_MAX)
    else:
        words = clean_text(text)
        headline, line = '', one_line(first_sentence(words.split('\n')[0]), LINE_MAX)
        found = re.search(r'Next time:\s*(.+)', words)
        after = one_line(found.group(1), NEXT_MAX) if found else ''
    after = capital(re.sub(r'^next time\s*[:,.-]?\s*', '', after, flags=re.I))
    headline = headline or 'How it went'
    return {'headline': headline, 'line': line, 'next': after,
            'text': joined(headline, line, last='Next time: ' + after if after else None)}


def report(ask, name, workout, plan_info, previous, recent, shown=None, coach=COACH):
    """{headline, line, next, text}."""
    answer = ask(report_messages(name, workout, plan_info, previous, recent, shown, coach), REPORT_TOKENS,
                 schema=REPORT_SCHEMA)
    return parse_report(answer)


# ------------------------------------------------------------------------------------------------ notice
def plan_figures(plan, tier=None):
    """"66 min · 23 sets · full plan"."""
    plan = plan or {}
    parts = ['%d min' % plan['minutes'] if isinstance(plan.get('minutes'), int) else None,
             '%d sets' % plan['sets'] if isinstance(plan.get('sets'), int) else None,
             SHORT_VERSION.get((tier or {}).get('current'))]
    return ' · '.join(p for p in parts if p)


def notice_words(plan, tier, brief_view=None, update_from=None):
    """(title, body) of a morning notice. The first one carries the coach's brief (its headline and line) when there is
    one, else the plan's name; then the plan's figures. `update_from` is the version an earlier notice named: the
    one short notice sent when the version changed later in the morning, with the reason."""
    figures = plan_figures(plan, tier)
    if update_from:
        now = (tier or {}).get('current')
        title = 'Now the %s' % SHORT_VERSION.get(now, 'other version')
        lines = [one_line((tier or {}).get('reason'), LINE_MAX), figures]
    else:
        brief_view = brief_view or {}
        title = one_line(brief_view.get('headline'), NOTICE_TITLE_MAX) or plain_headline(plan, tier)
        line = one_line(brief_view.get('line'), LINE_MAX) or one_line((plan or {}).get('title'), LINE_MAX)
        lines = [line, figures]
    body = '\n'.join(p for p in lines if p)
    return trim(title, NOTICE_TITLE_MAX), trim(body, NOTICE_BODY_MAX)


# ------------------------------------------------------------------------------------------------ chat
CHAT_RULES = (
    "You are chatting in the Home Gym app about {name}'s workouts and today's plan. Answer in one or two short "
    "sentences, under 40 words, in reply (one paragraph, no line breaks, no bullets). Only when they ask for a list or "
    "detail, also fill points with up to three items of at most 8 words each (no dashes); otherwise points is []. Don't repeat numbers the app already shows (the plan, Oura, "
    "the last workout) unless they ask. Today's Daily Lift may have two versions on file: the full plan (\"higher\") and a lighter "
    "one cut from it (\"lower\"). When {name} clearly wants the other version today and it exists and the workout "
    "has not started, set suggest to that version; otherwise set suggest to \"none\". Never say you changed "
    "anything: the app shows a button that makes the switch. dailyLiftSettings.dayTypeTomorrow is what the planner "
    "will make next (it plans each morning); do not guess other days. When away is set, {name} is away (a trip): "
    "no Daily Lift is made from away.from until the morning of away.back; the plane button in the phone app "
    "changes it. You can draft a workout in chat for the person to review. Add to Today puts a preview on today; a custom workout is separate from the Daily Lift and goes to Custom Workouts when the person taps Save or says save it. Saving and building happen outside this answer: never say that something was saved, added or changed, and never write out a workout yourself. "
    "For requests you cannot interpret ask for the focus, equipment, time and weight limit with units. Do not "
    "claim a preview has already been saved. Never set trainer weights or change other "
    "days or settings; point them to the Daily Lift settings in the app for goal, length and split.\n\n"
    "Notes for the planner: the Daily Lift planner makes {name}'s next workouts each morning and reads the notes you "
    "leave it. When {name} tells you something that should shape coming workouts (how a workout felt, soreness or "
    "pain, movements they want less or more of, how hard they want it), fill feedback: note = one short sentence for "
    "the planner without their name or \"I\", as a short note they could read too (like \"Knees sore after lunges; "
    "keep knee-heavy work light\" or \"Last pull day felt too easy; push harder\"), avoid = "
    "movements or words they want left out (like \"lunges\"), prefer = ones they want more of, days = how long it "
    "counts (1 for only the next workout, 7 for about a week, up to 60 for a lasting preference). For anything else "
    "(questions, chat) leave note empty, the lists empty and days 0. Do not repeat a note already in "
    "notesForThePlanner; when they take one back, put its id in forget. When you leave a note you may say the planner will "
    "take it into account in their next Daily Lift (the planner picks the movements, sets and rests; the trainer only "
    "sets the weights, so never say the trainer will change anything).\n\n"
    "Answer as JSON: {{\"reply\": \"...\", \"points\": [], \"suggest\": \"none\" | \"lower\" | \"higher\", \"feedback\": "
    "{{\"note\": \"\", \"avoid\": [], \"prefer\": [], \"days\": 0, \"forget\": []}}}}.")


def chat_messages(name, facts, thread, text, keep=16, coach=COACH):
    system = PERSONA.format(name=name, coach=coach) + '\n\n' + CHAT_RULES.format(name=name)
    messages = [{'role': 'system', 'content': system},
                {'role': 'user', 'content': 'Facts for this conversation (JSON): %s' % compact(facts)},
                {'role': 'assistant', 'content': compact({'reply': 'Got it.', 'points': [], 'suggest': 'none',
                                                          'feedback': FEEDBACK_EMPTY})}]
    for message in thread[-keep:]:
        if message.get('role') == 'user':
            messages.append({'role': 'user', 'content': message.get('text') or ''})
        elif message.get('role') == 'coach':
            messages.append({'role': 'assistant',
                             'content': compact(dict(split_points(message.get('text') or ''), suggest='none',
                                                     feedback=FEEDBACK_EMPTY))})
    messages.append({'role': 'user', 'content': text})
    return messages


def split_points(text):
    """An earlier answer as the model wrote it: {reply, points}, its "- " lines as points."""
    lines = (text or '').split('\n')
    points = [line.strip()[2:].strip() for line in lines if line.strip().startswith('- ')]
    reply = ' '.join(line.strip() for line in lines if line.strip() and not line.strip().startswith('- '))
    return {'reply': reply or (text or ''), 'points': points}


def chat_text(reply, points):
    """A chat answer as the app shows it: the sentences, then the points as "- " lines."""
    reply = clean_text(reply, REPLY_MAX)
    items = [one_line(p, POINT_MAX) for p in (points if isinstance(points, list) else []) if isinstance(p, str)]
    items = [i for i in items if i][:POINTS_MAX]
    return trim(reply + ''.join('\n- ' + i for i in items), REPLY_MAX + POINTS_MAX * (POINT_MAX + 3))


def extract_json(text):
    """The first JSON object in the text (models sometimes wrap it in prose or code fences), else None."""
    text = re.sub(r'<think>.*?</think>', '', text or '', flags=re.S)
    start = text.find('{')
    while start != -1:
        try:
            value, _ = json.JSONDecoder().raw_decode(text[start:])
        except ValueError:
            start = text.find('{', start + 1)
            continue
        return value if isinstance(value, dict) else None
    return None


def parse_feedback(data):
    """The planner note in a chat answer, cleaned: {note, avoid, prefer, days, forget}, or None when it says nothing."""
    fb = data.get('feedback') if isinstance(data, dict) else None
    if not isinstance(fb, dict):
        return None
    days = fb.get('days')
    out = {'note': pn.clean_text(fb.get('note')), 'avoid': pn.clean_terms(fb.get('avoid')),
           'prefer': pn.clean_terms(fb.get('prefer')),
           'days': days if isinstance(days, int) and not isinstance(days, bool) else 0,
           'forget': [i for i in fb.get('forget') or [] if isinstance(i, str) and pn.ID_RE.match(i)][:6]
           if isinstance(fb.get('forget'), list) else []}
    return out if (out['note'] or out['avoid'] or out['prefer'] or out['forget']) else None


def parse_chat_full(text):
    """(reply, suggest, feedback) from a chat answer; a plain-text answer becomes the reply with neither."""
    data = extract_json(text)
    if isinstance(data, dict) and isinstance(data.get('reply'), str) and data['reply'].strip():
        suggest = data.get('suggest') if data.get('suggest') in ('lower', 'higher') else None
        return chat_text(data['reply'], data.get('points')), suggest, parse_feedback(data)
    return clean_text(text, REPLY_MAX), None, None


def parse_chat(text):
    """(reply, suggest) from a chat answer; a plain-text answer becomes the reply with no suggestion."""
    return parse_chat_full(text)[:2]


def chat(ask, name, facts, thread, text, coach=COACH):
    """(reply, suggest, feedback) for one chat message."""
    return parse_chat_full(ask(chat_messages(name, facts, thread, text, coach=coach), CHAT_TOKENS, schema=CHAT_SCHEMA))
