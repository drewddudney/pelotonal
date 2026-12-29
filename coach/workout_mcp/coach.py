"""Chat requests for a workout, understood and designed.

Until now keyword rules chose one focus and a fixed list filled it: "leg day with some core work" lost the core, "I want
abs in there too" replaced the legs, and the same request always gave the same workout. Now:
  understand()  the local model reads the message with the conversation and the workout on screen: new workout or a
                change, and every area the result trains. Areas named in the text are checked against its answer, and
                keyword rules stand in when the model cannot answer.
  pick()        the local model designs the workout from the movements the person can do. Code holds it to the request:
                every area is there, a change keeps the rest, a new one is not one that was just shown.
No write capability and no weights here.
"""
import json
import re

from . import gym_day, variety

# area: (title, muscle groups as in workout_cards.FOCUS, words for it)
AREAS = {
    'full': ('Full body', 'quads back chest hamstrings shoulders core', r'(?:full|total|whole)[ -]body'),
    'upper': ('Upper body', 'chest back shoulders biceps triceps back', r'upper[ -]body'),
    'legs': ('Legs', 'quads hamstrings glutes calves quads glutes', r'legs?|lower[ -]body'),
    'push': ('Push', 'chest triceps shoulders chest triceps shoulders', r'push(?![ -]?ups?)'),
    'pull': ('Pull', 'back biceps back shoulders biceps back', r'pull(?![ -]?(?:ups?|downs?|overs?|through))'),
    'arms': ('Arms', 'biceps triceps biceps triceps', r'arms?(?! (?:row|press|curl))'),
    'chest': ('Chest', 'chest', r'chest(?! (?:press|fly|flies|flys))|pecs?'),
    'back': ('Back', 'back', r'(?<!get )(?<!put )(?<!them )(?<!it )(?<!come )(?<!go )(?<!bring )(?<!i\'m )(?<!i am )back(?! (?:squats?|home|to|in)\b)|lats?(?! pull)'),
    'shoulders': ('Shoulders', 'shoulders', r'shoulders?(?! press)|delts?'),
    'biceps': ('Biceps', 'biceps', r'biceps?(?! curls?)|bis'),
    'triceps': ('Triceps', 'triceps', r'triceps?(?! (?:extensions?|kickbacks?))|tris'),
    'quads': ('Quads', 'quads', r'quads?'),
    'hamstrings': ('Hamstrings', 'hamstrings', r'hamstrings?(?! curls?)|hams?|hammies'),
    'glutes': ('Glutes', 'glutes', r'glutes?(?! bridges?)|butt|booty'),
    'calves': ('Calves', 'calves', r'calf(?! raises?)|calves'),
    'core': ('Core', 'core', r'core|abs?|abdominals?|obliques?|stomach|midsection|six[ -]pack'),
}
PARTS = {'legs': ('quads', 'hamstrings', 'glutes', 'calves'), 'arms': ('biceps', 'triceps'),
         'push': ('chest', 'shoulders', 'triceps'), 'pull': ('back', 'biceps'),
         'upper': ('chest', 'back', 'shoulders', 'biceps', 'triceps', 'arms', 'push', 'pull')}
PARTS['full'] = tuple(a for a in AREAS if a != 'full')
NOT_WANTED = (r"(?:\b(?:no|not|without|skip|remove|drop|minus|exclude|avoid|instead of|rather than|swap(?: out)?|replace|"
              r"take out|don't want|do not want|did|sore)\s+(?:(?:the|any|my|more|a|all|so much|as much)\s+)*)$")
ADDS = re.compile(r"^\s*(?:and|plus|with|also|some)\b|\b(?:too|also|as well|add|along with|in there|throw in|toss in|mix in|plus|include|in addition|on top)\b")
OTHER = re.compile(r"\b(?:different|another|new one|start over|something else|else|redo|again|not that|same)\b")
SAVE_IT = re.compile(r"^(?!.*\b(?:don't|do not|did|didn't|how|why|not)\b).*\bsave (?:it|this|that|the)\b")
SAVING = re.compile(r"\b(?:save|keep|store|add (?:it|this|that) to my custom)\b")
MORE, LESS = re.compile(r"\b(?:more|enough) (?:\w+ )?$"), re.compile(r"\b(?:less|fewer|not (?:so|as) much) (?:\w+ )?$")
NUMBER = {'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5, 'six': 6}
TOPIC = re.compile(r"\b(?:workouts?|lift|session|routine|exercises?|moves?|movements?|train|sets?|reps?|minutes?)\b")
ORDERS = re.compile(r"\b(?:make|build|create|give me|design|generate|custom|add|put)\b")
SOME = 4            # one movement in four for an area asked for as "some"
OPTIONS = 14        # movements offered per area
GENERIC = set('work workout workouts exercise exercises move moves movement movements day stuff thing things training '
              'session some more extra focus light heavy tonal custom lift daily minute minutes strength too also well there in please'.split())


def plain(text):
    return text.lower().replace('’', "'").replace('–', '-')


def mentioned(text):
    """(areas asked for, areas ruled out), in the order of the text."""
    s, yes, no = plain(text), {}, {}
    for key, (_, _, words) in AREAS.items():
        for m in re.finditer(r'\b(?:' + words + r')\b', s):
            (no if re.search(NOT_WANTED, s[:m.start()]) else yes).setdefault(key, m.start())
    return sorted(yes, key=yes.get), sorted(set(no) - set(yes), key=lambda k: no[k])


def counts(text):
    """{area: exercises} from "3 leg exercises and 3 core"."""
    out, s = {}, plain(text)
    if not re.search(r'\b(?:exercises?|moves?|movements?)\b', s):
        return out
    for key, (_, _, words) in AREAS.items():
        m = re.search(r'\b(\d|%s)\s+(?:%s)\b(?! (?:sets?|reps?|rounds?|min))' % ('|'.join(NUMBER), words), s)
        if m:
            out[key] = int(NUMBER.get(m[1], m[1]))
    return {k: n for k, n in out.items() if 1 <= n <= 8} if sum(out.values()) <= 8 else {}


def leaning(text, pattern):
    """Areas they want more or less of."""
    s = plain(text)
    return [k for k, (_, _, words) in AREAS.items()
            if any(pattern.search(s[:m.start()]) for m in re.finditer(r'\b(?:' + words + r')\b', s))]


def tidy(areas):
    """[[area, 'main' or 'some']] without doubles; core beside another area is a part of the workout, not half."""
    out = {}
    for key, amount in areas:
        if key in AREAS:
            out.setdefault(key, amount if amount == 'some' else 'main')
    for whole, parts in PARTS.items():
        if whole in out and whole != 'full':
            # "leg day with extra glutes" keeps glutes as an accent of legs
            for part in parts:
                if part in out:
                    out[part] = 'some'
    if 'full' in out and len(out) > 1:
        out = {k: ('main' if k == 'full' else 'some') for k in out}
    if len(out) > 1 and 'core' in out:
        out['core'] = 'some'
    if out and 'main' not in out.values():
        out[next(iter(out))] = 'main'
    return [list(x) for x in sorted(out.items(), key=lambda kv: (kv[1] != 'main', kv[0] == 'core'))][:6]


def title(areas):
    names = [AREAS[k][0] for k, _ in areas]
    if len(names) == 1:
        return {'legs': 'Leg day', 'push': 'Push day', 'pull': 'Pull day'}.get(areas[0][0], names[0])
    return ' + '.join(names[:1] + [n.lower() for n in names[1:]])


READ = """You read one message to a strength coach that builds workouts on a cable strength trainer, and say what the person wants.
"onScreen" is the workout shown to them now (or null) and "earlier" is the conversation before this message.
Return JSON:
- intent: "new" = they want a workout built, or a different one from the one on screen. "change" = they want the workout
  on screen altered (add, remove, swap, longer, shorter, harder) and the rest kept. "save" = they only want the
  workout on screen saved or kept as it is. "other" = anything else: a
  question, how they feel, a remark that asks for no workout.
- areas: EVERY body area the resulting workout must train, most important first. "main" for what the workout is about,
  "some" for an extra part ("with some core", "abs too"). For a change, include the areas on screen that stay.
  "I want abs in there too" with a leg workout on screen = legs main + core some. "ab work" = core. Naming the areas they want ("I want legs and core") is a request, not a remark. Use legs for a leg
  day, not the single muscles. Empty when they name none and nothing is on screen.
- remove_areas: areas they do not want.
- add_moves: particular exercises they ask for, as short names ("bench press"). Never an area such as "ab work".
- remove_moves: particular exercises or equipment they do not want ("lunges", "barbell").
If they complain that the workout on screen lacks something they asked for, that is a change that adds it."""


def understand(service, text, current=None, earlier=()):
    """{'intent', 'areas', 'remove', 'add_moves', 'remove_moves', 'model'}. `current`: {'title', 'areas', 'exercises'}."""
    yes, no = mentioned(text)
    yes = [k for k in yes if k not in leaning(text, LESS)]          # "less core" asks for no more of it
    s = plain(text)
    had = [list(x) for x in (current or {}).get('areas') or []]
    adds = bool(current and ADDS.search(s))
    got = None
    names = list(AREAS)
    words = {'type': 'array', 'items': {'type': 'string'}, 'maxItems': 8}
    schema = {'type': 'object', 'additionalProperties': False,
              'required': ['intent', 'areas', 'remove_areas', 'add_moves', 'remove_moves'],
              'properties': {
                  'intent': {'type': 'string', 'enum': ['new', 'change', 'save', 'other']},
                  'areas': {'type': 'array', 'maxItems': 6, 'items': {
                      'type': 'object', 'additionalProperties': False, 'required': ['area', 'amount'],
                      'properties': {'area': {'type': 'string', 'enum': names},
                                     'amount': {'type': 'string', 'enum': ['main', 'some']}}}},
                  'remove_areas': {'type': 'array', 'maxItems': 6, 'items': {'type': 'string', 'enum': names}},
                  'add_moves': words, 'remove_moves': words}}
    try:
        answer = json.loads(service.ask(
            [{'role': 'system', 'content': READ},
             {'role': 'user', 'content': json.dumps({'earlier': list(earlier)[-6:], 'onScreen': current or None,
                                                     'message': text})}], 400, schema=schema))
        if answer['intent'] in ('new', 'change', 'save', 'other'):
            got = {'intent': answer['intent'],
                   'areas': [[a['area'], a['amount']] for a in answer['areas'] if a['area'] in AREAS],
                   'remove': [a for a in answer['remove_areas'] if a in AREAS],
                   'add_moves': [str(x)[:50] for x in answer['add_moves']],
                   'remove_moves': [str(x)[:50] for x in answer['remove_moves']]}
    except Exception as error:      # offline, or not the JSON asked for: the keyword rules below
        service.log.info('request read by rules (%s)' % type(error).__name__)
    if got is None:
        change = bool(current) and (adds or not yes) and not OTHER.search(s)
        got = {'intent': 'change' if change else 'new', 'remove': no, 'add_moves': [], 'remove_moves': [],
               'areas': (had if change else []) + [[k, 'some' if change else 'main'] for k in yes], 'model': False}
        if not change and not yes:
            got['areas'] = had
    else:
        got['model'] = True
        if got['intent'] == 'change' and not current:
            got['intent'] = 'new'
        gone = set(no) | set(got['remove']) - set(yes)
        if got['intent'] == 'change' and (adds or not yes):
            # An addition never takes away what was there.
            got['areas'] = [a for a in had if a[0] not in gone] + got['areas']
        elif got['intent'] == 'new' and not got['areas'] and not yes:
            got['areas'] = had
        if yes:                     # the areas named are the areas: none the model added by itself
            keep = {a[0] for a in had} if got['intent'] == 'change' else set()
            got['areas'] = [a for a in got['areas'] if a[0] in yes or a[0] in keep]
        for key in yes:             # whatever the model made of it, an area in the text is in the workout
            if key not in [a[0] for a in got['areas']] and key not in gone:
                got['areas'].append([key, 'some' if got['areas'] else 'main'])
        got['remove'] = sorted(gone)
    if current and SAVE_IT.search(s) and not yes and got['intent'] != 'change':
        got['intent'] = 'save'
    if got['intent'] == 'save' and (not current or not SAVE_IT.search(s) and not re.search(
            r"^(?!.*\b(?:did|didn't|how|why|was)\b).*\b(?:keep|store)\b", s)):
        got['intent'] = 'other'
    if got['intent'] == 'other' and yes and not re.search(r'\?\s*$|\b(?:sore|hurts?|pain|tired|felt|feels?)\b', s):
        got['intent'] = 'new'       # "I want legs and core" names a workout
    if current and got['intent'] == 'new' and ADDS.search(s) and not OTHER.search(s) \
            and not re.search(r'\b(?:workouts?|day|session|routine|custom|build|create|make me)\b', s):
        got['intent'] = 'change'                # "and calves"
        got['areas'] = had + got['areas']
    less = [k for k in leaning(text, LESS) if k in [a[0] for a in had]]
    if had and got['intent'] in ('new', 'change') and (less or leaning(text, MORE) and not OTHER.search(s) and not ORDERS.search(s)):
        got['intent'] = 'change'
        got['remove'] = [k for k in got['remove'] if k not in less]
        got['areas'] = had + got['areas']
    listed = [a[0] for a in got['areas']]
    for whole, parts in PARTS.items():
        if whole not in listed:
            continue
        out = [k for k in got['remove'] if k in parts]
        if out and whole != 'full':             # "upper body but no shoulders"
            got['areas'] = [a for a in got['areas'] if a[0] != whole and a[0] not in ('arms', 'push', 'pull')]
            got['areas'] += [[k, 'main'] for k in parts if k not in out and k not in ('arms', 'push', 'pull')
                             and k not in [a[0] for a in got['areas']]]
        else:                                   # the parts of a push day are not extra areas
            spare = [a for a in got['areas'] if a[0] in parts and a[0] not in yes and a not in had]
            got['areas'] = [[a[0], 'main'] if a[0] == whole and any(x[1] == 'main' for x in spare) else a
                            for a in got['areas'] if a not in spare]
    got['counts'] = {k: n for k, n in counts(text).items() if k in [a[0] for a in got['areas']]}
    got['less'] = less
    # Asked for again although it is there: they want more of it.
    got['more'] = [k for k in yes if k in [a[0] for a in had] or any(k in PARTS.get(a[0], ()) for a in had)] if got['intent'] == 'change' and wants_more(s, adds) else []
    if got['intent'] == 'new':
        got['areas'].sort(key=lambda a: yes.index(a[0]) if a[0] in yes else len(yes))
    got['areas'] = tidy([a for a in got['areas'] if a[0] not in got['remove']])
    got['add_moves'] = [p for p in got['add_moves'] if movement_words(p)]
    got['remove_moves'] = [p for p in got['remove_moves'] if movement_words(p)]
    # "put back the lunges"
    for phrase in (current or {}).get('avoid') or []:
        if re.search(r'\b(?:put|bring|add|want|use)\b.*\b(?:back|again)\b|\bok(?:ay)? with\b', s) \
                and gym_day.terms(phrase) and gym_day.terms(phrase) <= gym_day.terms(s):
            got['remove_moves'] = [p for p in got['remove_moves'] if p != phrase]
            if phrase not in got['add_moves']:
                got['add_moves'].append(phrase)
    # A list of exercises is the workout: nothing is added to it.
    got['only'] = got['intent'] == 'new' and not yes and len(got['add_moves']) >= 3
    if got['only']:
        got['areas'] = []
    return got


def wants_more(s, adds):
    return adds or bool(re.search(r'\b(?:more|enough)\b', s))


def movement_words(phrase):
    """A phrase that can name a movement, not an area ("core work") or filler."""
    s = plain(phrase)
    for _, _, words in AREAS.values():
        s = re.sub(r'\b(?:' + words + r')\b(?=\s*(?:$|work|day|exercises?|stuff|training|moves?|too|also|as well|in there|please))', ' ', s)
    return bool(set(re.findall(r'[a-z]+', s)) - GENERIC)


def trains(area, name, info):
    """Does a Tonal movement belong in this area of a workout?"""
    muscles = [g.lower() for g in info.get('muscleGroups') or []]
    region, part = variety.area(name, (info.get('muscleGroups') or [None])[0])
    if region == 'other':
        return False
    if area == 'core':
        return region == 'core' and info.get('bodyRegion') in (None, 'CORE')
    if area == 'full':
        return True
    if region == 'core':
        return False
    if area == 'legs':
        return region == 'legs'
    if area == 'calves':
        return part == 'calves'
    if area in ('quads', 'hamstrings', 'glutes'):
        return region == 'legs' and part != 'calves' and (area in muscles[:1] or area in part)
    rear = part == 'rear shoulders and upper back'
    if area == 'push':
        return region in ('chest', 'shoulders', 'triceps') and not rear
    if area == 'pull':
        return region in ('back', 'biceps') or rear
    if area == 'upper':
        return region in ('chest', 'back', 'shoulders', 'biceps', 'triceps')
    if area == 'arms':
        return region in ('biceps', 'triceps')
    return region == area or area == 'shoulders' and rear


def quotas(areas, count, extra=None, exact=None):
    """{area: movements} for a workout of `count`; every area gets one while there is room."""
    count = max(count, 1)
    out = {k: 0 for k, _ in areas}
    for key, amount in areas:
        if amount == 'some':
            out[key] = max(1, round(count / SOME) + (extra or {}).get(key, 0))
    if exact and set(exact) == set(out):
        return dict(exact)
    out.update(exact or {})
    main = [k for k, a in areas if a == 'main' and k not in (exact or {})]
    if not main:
        return out
    while sum(out.values()) + len(main) > count and max(out.values()) > 1:
        out[max(out, key=out.get)] -= 1
    left = count - sum(out.values())
    for i, key in enumerate(main):
        out[key] = max(1, left // len(main) + (i < left % len(main)))
    return out


DESIGN = """You are a strength coach designing one workout on a Tonal. Choose exercises ONLY from the numbered options.
Return JSON "order": option numbers in training order, exactly "count" of them.
- Do what the request says. "perArea" is how many exercises each area needs.
- Cover different movement patterns and parts; no near-duplicates such as two kinds of reverse lunge.
- Big compound lifts first, smaller ones after them, core last.
- "keep" must stay when it is not empty. "must" has to be in. Avoid "justShown": those were in their last workouts.
- "restedDays" is how long since they did it: prefer the rested ones."""


def pick(service, areas, options, count, text, keep=(), must=(), shown=(), design=True, rested=None, extra=None, exact=None, more=()):
    """The movements, in order. `options`: {area: [item]}, best first, where an item is (name, id, kind).
    `keep`: items of the workout being changed; `must`: items asked for by name; `shown`: names shown lately."""
    need = quotas(areas, count, extra, exact)
    for key in more:                            # "more glutes": more than the workout has now
        need[key] = max(need[key], min(count - len(areas) + 1, sum(i in options[key] for i in keep) + 1))
    while sum(need.values()) > count:
        spare = [k for k in need if k not in more and need[k] > 1]
        if not spare:
            break
        need[max(spare, key=need.get)] -= 1
    home = {}
    order = sorted(areas, key=lambda a: a[1] == 'main')         # an accent claims its movements before the whole
    for key, _ in order:
        for item in options[key]:
            home.setdefault(item, key)
    table = []
    for key, _ in areas:
        mine = [i for i in options[key] if home[i] == key]
        fresh = [i for i in mine if i[0] not in shown]
        table += (fresh + [i for i in mine if i[0] in shown])[:OPTIONS * (2 if need[key] > 3 else 1)]
    table = list(dict.fromkeys([*must, *keep, *table]))
    ideas = []
    if design and table:
        number = {'type': 'integer', 'minimum': 0, 'maximum': len(table) - 1}
        schema = {'type': 'object', 'additionalProperties': False, 'required': ['order'],
                  'properties': {'order': {'type': 'array', 'items': number, 'minItems': 1, 'maxItems': 8}}}
        ask = {'request': text, 'count': count, 'perArea': {AREAS[k][0]: n for k, n in need.items()},
               'must': [i[0] for i in must], 'keep': [i[0] for i in keep],
               'justShown': [i[0] for i in table if i[0] in shown and i not in keep],
               'options': ['%d %s (%s; %s)%s' % (n, i[0], AREAS[home[i]][0] if i in home else 'asked for',
                                                 variety.area(i[0])[1],
                                                 ' restedDays %s' % rested(i) if rested and rested(i) is not None else '')
                           for n, i in enumerate(table)]}
        try:
            answer = json.loads(service.ask([{'role': 'system', 'content': DESIGN},
                                             {'role': 'user', 'content': json.dumps(ask)}], 300, schema=schema))
            ideas = [table[n] for n in dict.fromkeys(answer['order']) if type(n) is int and 0 <= n < len(table)]
        except Exception as error:
            service.log.info('workout designed by rules (%s)' % type(error).__name__)
    if not keep:
        ideas = [i for i in ideas if i[0] not in shown]
    chosen, used = [], dict.fromkeys(need, 0)

    def words(name):
        out = gym_day.terms(name) - gym_day.terms('standing seated barbell single arm resisted goblet suitcase racked '
                                                  'alternating neutral grip half kneeling')
        return out

    def same(item):
        region, part = variety.area(item[0])
        mine = [c for c in chosen if home.get(c) == home.get(item)]
        return (sum(variety.area(c[0])[1] == part for c in mine), sum(bool(words(c[0]) & words(item[0])) for c in mine))

    def take(item, force=False):
        mine = [k for k, _ in order if item in options[k]]
        # A hip thrust in "legs with more glutes" counts for the legs once the glutes have theirs.
        key = next((k for k in mine if used[k] < need[k]), home.get(item))
        if item in chosen or len(chosen) >= count or key is None and not force:
            return
        if key:
            home[item] = key
        waiting = sum(used[k] == 0 for k in need if k != key)
        if not force and (used[key] >= need[key] or count - len(chosen) <= waiting or (same(item)[0] >= (1 if need[key] <= 2 else 2))):
            return
        chosen.append(item)
        if key:
            used[key] += 1
    for item in must:
        take(item, True)
    for item in [*keep, *ideas]:
        take(item)
    # An area without anything comes first, then the rest of every share.
    for key, goal in [(k, 1) for k, _ in order] + [(k, need[k]) for k, _ in order]:
        while used[key] < min(goal, need[key]) and len(chosen) < count:
            left = [i for i in options[key] if i not in chosen and home[i] == key]
            if not left:
                break
            region = {}
            for c in chosen:
                region[variety.area(c[0])[0]] = region.get(variety.area(c[0])[0], 0) + 1
            best = min(left, key=lambda i: (i[0] in shown, same(i)[0] if key not in ('full', 'upper', 'push', 'pull', 'arms')
                                            else region.get(variety.area(i[0])[0], 0), *same(i), options[key].index(i)))
            chosen.append(best)
            used[key] += 1
    # An area with too few movements leaves room: give it to the others.
    for item in [i for key, _ in areas for i in options[key]]:
        if len(chosen) >= count:
            break
        if same(item)[0] < 2 and item[0] not in shown:
            chosen.append(item) if item not in chosen else None
    place = {i: n for n, i in enumerate([*keep, *ideas])}
    last = {k: n for n, (k, _) in enumerate(areas)}
    return sorted(chosen, key=lambda i: (home.get(i) == 'core', last.get(home.get(i), 0) if len(areas) > 1 and not ideas else 0,
                                         place.get(i, 99)))


def missing(areas, chosen, options):
    """Areas of the request without a movement."""
    return [k for k, _ in areas if options[k] and not any(i in options[k] for i in chosen)]


def join(names):
    names = list(names)
    return ' and '.join([', '.join(names[:-1]), names[-1]] if len(names) > 1 else names)


def say(areas, before, after, change, unknown=()):
    """What was built or changed, in a sentence or two."""
    out = []
    if change and before:
        added, gone = [n for n in after if n not in before], [n for n in before if n not in after]
        if added:
            out.append('Added %s.' % join(added))
        if gone:
            out.append('Took out %s.' % join(gone))
        if not added and not gone and not unknown:
            out.append('Same exercises, with the sets adjusted.')
    elif len(areas) > 1:
        out.append('Built a new workout with %s.' % join(AREAS[k][0].lower() for k, _ in areas))
    elif areas:
        out.append('Built a new %s workout.' % AREAS[areas[0][0]][0].lower().replace('legs', 'leg'))
    if unknown:
        out.append('I couldn’t find %s among the moves you’ve done on Tonal%s.' % (
            join('“%s”' % u for u in unknown), ', so nothing else changed' if change and before == after else ''))
    return ' '.join(out)
