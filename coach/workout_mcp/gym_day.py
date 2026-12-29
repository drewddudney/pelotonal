"""Day-scoped gym workouts. A phone plan has no machine commands, load or trainer ID."""
import datetime as dt
import json
import os
import re

from . import planner_notes, tiers
from .daily_state import ensure_dir, ref_of, write_private

# Alternatives are independent of the trainer movement catalog. Dumbbell exercises
# can all be done standing or on the floor without a rack or bench.
MOVES = {
    'chest': ('Dumbbell floor press', 'Dumbbell squeeze press on floor', 'Alternating dumbbell floor press'),
    'triceps': ('Lying dumbbell triceps extension', 'Dumbbell kickback per side', 'Close-grip dumbbell floor press'),
    'shoulders': ('Standing dumbbell shoulder press', 'Dumbbell lateral raise', 'Dumbbell reverse fly'),
    'back': ('One-arm dumbbell row per side', 'Dumbbell pullover on floor', 'Bent-over dumbbell row'),
    'biceps': ('Dumbbell hammer curl', 'Standing dumbbell curl', 'Alternating dumbbell curl per side'),
    'quads': ('Dumbbell goblet squat', 'Dumbbell reverse lunge per side', 'Dumbbell split squat per side'),
    'glutes': ('Dumbbell Romanian deadlift', 'Dumbbell glute bridge', 'Dumbbell sumo squat'),
    'core': ('Dumbbell dead bug per side', 'Dumbbell suitcase march per side', 'Dumbbell side bend per side'),
}
MACHINES = {
    'chest': ('Chest press machine', 'Pec deck'),
    'triceps': ('Cable triceps pressdown', 'Triceps extension machine'),
    'shoulders': ('Shoulder press machine', 'Reverse pec deck'),
    'back': ('Lat pulldown', 'Seated cable row'),
    'biceps': ('Cable curl', 'Biceps curl machine'),
    'quads': ('Leg press', 'Leg extension'),
    'glutes': ('Seated leg curl', 'Hip thrust machine'),
    'core': ('Cable crunch', 'Cable Pallof press per side'),
}
BODY = {
    'chest': ('Push-up', 'Kneeling push-up'), 'triceps': ('Close-grip push-up',),
    'shoulders': ('Pike push-up', 'Prone Y raise'), 'back': ('Prone W raise', 'Reverse snow angel'),
    'biceps': ('Self-resisted curl per side',), 'quads': ('Squat', 'Reverse lunge per side'),
    'glutes': ('Glute bridge', 'Bodyweight hip hinge'), 'core': ('Dead bug per side', 'Bird dog per side'),
}
FOCUS = {
    'push': ('Chest and triceps', 'chest triceps shoulders chest triceps shoulders'),
    'pull': ('Back and biceps', 'back biceps back shoulders biceps back'),
    'legs': ('Lower body', 'quads glutes quads glutes core quads'),
    'upper': ('Upper body', 'chest back shoulders biceps triceps back'),
    'full': ('Full body', 'quads back chest glutes shoulders core'),
    'arms': ('Arms', 'biceps triceps biceps triceps shoulders biceps'),
    'core': ('Core', 'core core core'),
    'shoulders': ('Shoulders', 'shoulders shoulders shoulders'),
    'glutes': ('Glutes', 'glutes glutes glutes'),
    'chest': ('Chest', 'chest chest chest'),
    'back': ('Back', 'back back back'),
}
GEAR = {'gym': 'Gym', 'dumbbells': 'Dumbbells only', 'bodyweight': 'Bodyweight', 'machines': 'Machines only'}
ROTATION = ('push', 'legs', 'pull', 'full')
GROUPS = [('full', r'full.body|total.body'), ('upper', r'upper.body'), ('legs', r'legs?|lower.body|quads?'),
          ('push', r'push|chest.*tri(?:ceps)?'), ('pull', r'pull|back.*bi(?:ceps)?'), ('arms', r'arms?|biceps|triceps'),
          ('core', r'abs|core'), ('glutes', r'glutes?'), ('shoulders', r'shoulders?'),
          ('back', r'back'), ('chest', r'chest')]


def focus_in(text):
    return next((key for key, rx in GROUPS if re.search(r'\b(?:' + rx + r')\b', text, re.I)), None)


def path(state, key, day):
    return os.path.join(state, 'gym-days', ref_of(key), dt.date.fromisoformat(day).isoformat() + '.json')


def initial(state, key, day, trip):
    record = tiers.load(state, key, day) or {}
    version = (record.get('plans') or {}).get(record.get('current')) or {}
    focus = focus_in((version.get('sent') or {}).get('title', ''))
    date = dt.date.fromisoformat(day)
    if not focus:
        previous = date - dt.timedelta(days=1)
        last = load(state, key, previous.isoformat(), trip) if previous.isoformat() >= trip['from'] else None
        prior = (last or {}).get('focus')
        focus = ROTATION[(ROTATION.index(prior) + 1) % len(ROTATION)] if prior in ROTATION else ROTATION[date.toordinal() % len(ROTATION)]
    notes = planner_notes.for_date(planner_notes.load(state, key), day)
    return dict(date=day, trip=trip.get('at', trip['from']), gear='gym', focus=focus, minutes=min(60, version.get('minutes') or 35),
                avoid=list(dict.fromkeys(term.lower() for n in notes for term in n.get('avoid', []))),
                prefer=[], reps=10, rest=75, revision=0, turn=date.toordinal() // len(ROTATION))


def load(state, key, day, trip):
    try:
        with open(path(state, key, day), encoding='utf-8') as f:
            record = json.load(f)
    except FileNotFoundError:
        return None
    return record if record['trip'] == trip.get('at', trip['from']) and record['date'] == day else None


def save(state, key, spec):
    dest = path(state, key, spec['date'])
    ensure_dir(os.path.dirname(dest))
    write_private(dest, json.dumps(spec, ensure_ascii=False).encode('utf-8'))


def today(state, key, day, trip, persist=False):
    saved = load(state, key, day, trip)
    if saved:
        return saved
    spec = initial(state, key, day, trip)
    if persist:
        # A chat edit may have arrived after the early morning runner read.
        # Publish only if no plan exists. Keep a concurrent edit intact.
        dest = path(state, key, day)
        ensure_dir(os.path.dirname(dest))
        import tempfile
        with tempfile.NamedTemporaryFile(dir=os.path.dirname(dest)) as tmp:
            tmp.write(json.dumps(spec, ensure_ascii=False).encode('utf-8'))
            tmp.flush()
            try:
                os.link(tmp.name, dest)
            except FileExistsError:
                return load(state, key, day, trip) or spec
    return spec


def choices(gear, group):
    if gear == 'dumbbells':
        return MOVES[group]
    if gear == 'bodyweight':
        return BODY[group]
    if gear == 'machines':
        return MACHINES[group]
    return (MACHINES[group][0], MOVES[group][0], MACHINES[group][1], *MOVES[group][1:])


def terms(text):
    def stem(w):
        w = re.sub(r'(?<=fl)ies$', 'y', re.sub(r'(?<=ch|sh|ss)es$', '', w))     # crunches, presses, flies
        return 'calf' if w == 'calves' else w.rstrip('s')
    return {stem(w) for w in re.findall('[a-z]+', text.lower())} - {'dumbbell', 'machine', 'per', 'side', 'on'}


def turned(spec, group):
    """The group's choices, starting one further each time the split comes round again (spec['turn']; a plan without
    it stays as it is)."""
    options = choices(spec['gear'], group)
    start = (spec.get('turn') or 0) % len(options)
    return options[start:] + options[:start]


def exercises(spec):
    groups = FOCUS[spec['focus']][1].split()
    candidates = []
    for i, group in enumerate(groups):
        options = turned(spec, group)
        offset = groups[:i].count(group)
        candidates.extend(options[offset:offset+1])
    available = list(dict.fromkeys(candidates + [m for g in groups for m in turned(spec, g)]))
    if spec.get('order'):
        available = spec['order']
    avoid = spec['avoid']
    def allowed(move):
        return not any((terms(x) and terms(x) <= terms(move)) or x.lower() in move.lower() for x in avoid)
    available = [x for x in available if allowed(x)]
    preferred = [x for x in available if any(terms(y) and terms(y) <= terms(x) for y in spec['prefer'])]
    return list(dict.fromkeys(preferred + available))


def plan(spec):
    focus = FOCUS[spec['focus']][0]
    gear = GEAR[spec['gear']]
    if spec.get('restDay'):
        return dict(kind='gym', title='Rest day', status='rest', minutes=0, sets=0, blocks=[], equipment=gear)
    moves = exercises(spec)
    if not moves:
        raise ValueError('No movements fit those choices')
    minutes = spec['minutes']
    count = min(len(moves), max(2, min(6, (minutes + 4) // 8)))
    if spec.get('order'):
        count = len(moves)
    rounds = spec.get('rounds') or max(1, min(4, round((minutes-5)*60 / (count*(spec['rest']+55)))))
    blocks = []
    for move in moves[:count]:
        entry = {'name': move, 'reps': spec['reps'], 'modes': ['Rest %d sec between sets' % spec['rest']]}
        blocks.append({'rounds': rounds, 'items': [entry]})
    return dict(kind='gym', title=focus + ' · ' + gear, status='planned', equipment=gear,
                minutes=minutes, sets=rounds*count, blocks=blocks)


def brief(spec, workout, at):
    if spec.get('restDay'):
        line = 'No lifting today. Tomorrow gets its own plan.'
    else:
        line = 'Start with five minutes of easy movement. Finish each exercise before moving on. Rest %d seconds between sets.' % spec['rest']
    return dict(headline=workout['title'], line=line, text=line, at=at,
                tips=[] if spec.get('restDay') else ['Ask me to change the equipment, exercises or time for today.'])


def summary(spec):
    view = plan(spec)
    if spec.get('restDay'):
        return 'Today is a rest day.'
    moves = ', '.join(b['items'][0]['name'] for b in view['blocks'])
    return ('Today’s %d-minute plan • %s. %d sets of %d reps each, resting %d seconds. %s.' %
            (spec['minutes'], view['title'], view['blocks'][0]['rounds'], spec['reps'], spec['rest'], moves))

# Edits are data, never model-authored commands. Each field not mentioned stays
# unchanged. A replacement sequence must reference the allowed exercise list.
FIELDS = {
    'change': {'type': 'boolean'},
    'gear': {'type': 'string', 'enum': ['keep', *GEAR]},
    'focus': {'type': 'string', 'enum': ['keep', *FOCUS]},
    'minutes': {'type': 'integer', 'minimum': 0, 'maximum': 90},
    'rounds': {'type': 'integer', 'minimum': 0, 'maximum': 5},
    'reps': {'type': 'integer', 'minimum': 0, 'maximum': 30},
    'rest': {'type': 'integer', 'minimum': 0, 'maximum': 180},
    'omit': {'type': 'array', 'items': {'type': 'string'}, 'maxItems': 6},
    'moves': {'type': 'array', 'items': {'type': 'string'}, 'maxItems': 8},
    'answer': {'type': 'string'},
}
EDIT = {'type': 'object', 'properties': FIELDS, 'required': list(FIELDS), 'additionalProperties': False}
EDIT_PROMPT = """You are editing one person's ordinary gym workout for today in the Home Gym app.
Return JSON with change, gear, focus, minutes, rounds, reps, rest (seconds), omit, moves and answer.
Only a direct request or equipment constraint in the LAST message can change today's plan. No change for a
question, another person, a future day, an injury, or unclear instructions. Answer those briefly in answer.
Set change false if the request cannot be satisfied. Never claim you changed the plan. Do not assign weights.
Use 'keep' for unchanged gear/focus, 0 for unchanged numbers, [] for unchanged lists. Choose gear gym,
machines, dumbbells or bodyweight. Use minutes 10-90, rounds 1-5, reps 1-30, rest 15-180. Omit is additional
excluded exercise names or words. For simple equipment, time or focus changes leave moves empty.
For a specific exercise replacement or order, supply the complete revised moves using exact names from the
catalog, preserving the unaffected movements. Keep existing equipment restrictions unless explicitly changed.
Never include Tonal, bench-dependent exercises with dumbbells, or any machine settings. Changes apply today only."""


def quick_edit(text, spec):
    """Common short requests also work when the model is unavailable."""
    words = re.sub(r'[^a-z0-9 ]+', ' ', text.lower().replace('’', "'"))
    words = ' '.join(words.split())
    if re.fullmatch(r'(?:show |what s |give me )?(?:my |the )?(?:plan|workout)(?: for)?(?: today)?', words):
        return {'answer': summary(spec)}
    if re.fullmatch(r'(?:make (?:it|today) (?:a )?)?(?:rest day|skip today|no workout today)(?: today)?', words):
        return {'change': True, 'restDay': True}
    if words in ('no equipment', 'no equipment today', 'no weights today'):
        return {'change': True, 'gear': 'bodyweight'}
    if re.search(r'\b(tomorrow|next|yesterday|later|instead of|without|don t|not|avoid|why|how|what|if|pain|hurt|no)\b', words):
        return None
    if words in ('no bench', 'no bench today', 'there is no bench'):
        return {'change': True, 'omit':['bench']}
    request = {}
    if re.search(r'\b(dumbbells?|dbs?)\b', words):
        request['gear'] = 'dumbbells'
    elif re.search(r'\b(body ?weight|no equipment)\b', words):
        request['gear'] = 'bodyweight'
    elif re.search(r'\bmachines? only\b', words):
        request['gear'] = 'machines'
    elif re.search(r'\b(normal|regular|full) gym\b', words):
        request['gear'] = 'gym'
    for field, unit in [('minutes', 'min(?:ute)?s?'), ('reps', 'reps?'), ('rounds', 'sets?|rounds?'), ('rest', 'sec(?:ond)?s?')]:
        match = re.search(r'\b(\d+) (?:' + unit + r')\b', words)
        if match:
            request[field] = int(match[1])
            words = words.replace(match[0], ' ')
    if words == 'shorter' or words == 'make it shorter':
        return {'change': True, 'minutes': max(10, spec['minutes'] - 10)}
    if 'full body' in words:
        request['focus'] = 'full'
        words = words.replace('full body', '')
    elif focus_in(words):
        request['focus'] = focus_in(words)
    vocabulary = set('a an my me us we our the i can you make change go use with to in it for have has want wants would please only thing available here gym regular normal full at all got is this that s bc because there are they do give just need workout today day lift plan equipment hotel dumbbell dumbbells db dbs bodyweight body weight machine machines arms back chest legs push pull upper lower core abs glutes shoulders rest of between sets'.split())
    if request and not set(words.split()) - vocabulary:
        return dict(request, change=True)
    return None


def edit(ask, spec, name, text, thread, vacation):
    cleaned = re.sub(r'^' + re.escape(name) + r'\s+(?:wants?|needs?)\s+', '', text.strip(), flags=re.I)
    raw = quick_edit(cleaned, spec)
    if raw is None:
        context = {'away': vacation, 'name': name, 'current': plan(spec), 'focus': spec['focus'], 'gear': spec['gear'],
                   'focusOptions': list(FOCUS), 'catalog': {g: [x for names in mapping.values() for x in names]
                                                           for g, mapping in [('dumbbells', MOVES), ('machines', MACHINES), ('bodyweight', BODY)]},
                   'messages': [m.get('text','')[:500] for m in thread[-4:]]}
        result = ask([{'role': 'system', 'content': EDIT_PROMPT},
                      {'role': 'user', 'content': json.dumps(context, ensure_ascii=False, separators=(',', ':'))},
                      {'role': 'user', 'content': text}], 600, schema=EDIT)
        try:
            raw = json.loads(result)
        except ValueError:
            raw = None
        if not isinstance(raw, dict) or set(raw) != set(FIELDS):
            return None, 'I couldn’t confirm that edit. Your plan is unchanged.'
    if raw.get('change') is not True:
        answer = raw.get('answer')
        return None, answer[:650] if isinstance(answer, str) and answer else 'What would you like to change today?'
    new = dict(spec, restDay=raw.get('restDay', False))
    for k, allowed in [('gear', GEAR), ('focus', FOCUS)]:
        if raw.get(k, 'keep') != 'keep':
            if raw[k] not in allowed:
                raise ValueError('Unknown option')
            new[k] = raw[k]
            new.pop('order', None)
    for k, low in [('minutes', 10), ('rounds', 1), ('reps', 1), ('rest', 15)]:
        n = raw.get(k, 0)
        if type(n) is not int or n and not low <= n <= FIELDS[k]['maximum']:
            return None, 'I can use %d–%d for %s. Your plan is unchanged.' % (low, FIELDS[k]['maximum'], k)
        if n:
            new[k] = n
    omit = raw.get('omit', [])
    moves = raw.get('moves', [])
    if not isinstance(omit, list) or not isinstance(moves, list) or not all(isinstance(x,str) and 0 < len(x) <= 70 for x in omit + moves):
        raise ValueError('Invalid movement change')
    new['avoid'] = list(dict.fromkeys(spec['avoid'] + [term.lower() for term in omit]))[-40:]
    if new.get('minutes') and raw.get('minutes') and not raw.get('rounds'):
        new.pop('rounds', None)
    if not omit and not moves and new == spec:
        return None, summary(spec)
    if moves:
        allowed = {move for group in MOVES for move in choices(new['gear'], group)}
        if not set(moves) <= allowed or len(moves)>8:
            return None, 'Those exercises need different equipment. I kept today’s plan.'
        new['order'] = list(dict.fromkeys(moves))
    if new.get('order') and not raw.get('moves') and raw.get('minutes'):
        new['order'] = new['order'][:max(2, (new['minutes']+4)//8)]
    new['revision'] += 1
    if not new['restDay'] and not exercises(new):
        return None, 'I couldn’t keep those constraints. Your plan is unchanged.'
    return new, summary(new)
