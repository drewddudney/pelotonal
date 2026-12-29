"""Build a reviewable workout. No write capability or trainer weight field here."""

import datetime as dt
import json
import math
import re
from statistics import median

from . import coach, daily_policy, dates, gym_day, plans, units, variety
from .companion import CompanionError


class ConstraintError(ValueError):
    """An actionable, public planning error."""


FOCUS = {k: (title, groups.split()) for k, (title, groups) in gym_day.FOCUS.items()}
FOCUS.update(
    legs=('Leg day', ['quads', 'hamstrings', 'glutes', 'calves', 'quads', 'glutes']),
    hamstrings=('Hamstrings', ['hamstrings']),
    calves=('Calves', ['calves']),
    biceps=('Biceps', ['biceps']),
    triceps=('Triceps', ['triceps']),
    quads=('Quads', ['quads']),
)
ALIASES = {'abs': 'core', 'obliques': 'core', 'forearms': 'biceps'}
GEAR = {
    'dumbbells': r'dumb[\s-]?bells?|dbs?',
    'bench': r'bench(?:es)?',
    'machines': r'machines?',
    'cables': r'cables?',
    'barbell': r'barbells?',
    'kettlebell': r'kettle ?bells?',
    'bands': r'(?:resistance )?bands?',
}
# Exercise, required equipment, comparable Tonal movement, load notation.
EXTRA = {
    'chest': [
        ('Dumbbell bench press', 'dumbbells bench', 'Bench Press', 'each'),
        ('Barbell bench press', 'barbell bench', 'Barbell Bench Press', 'total'),
    ],
    'back': [
        ('Bench-supported dumbbell row per side', 'dumbbells bench', 'Single-Arm Bent Over Row', 'one'),
        ('Barbell row', 'barbell', 'Barbell Bent Over Row', 'total'),
    ],
    'glutes': [
        ('Dumbbell hip thrust', 'dumbbells bench', 'Barbell Hip Thrust', 'one'),
        ('Kettlebell sumo deadlift', 'kettlebell', 'Sumo Deadlift', 'one'),
    ],
    'hamstrings': [
        ('Dumbbell Romanian deadlift', 'dumbbells', 'RDL', 'each'),
        ('Barbell Romanian deadlift', 'barbell', 'Barbell RDL', 'total'),
        ('Seated leg curl', 'machines', 'Standing Single-Leg Hamstring Curl', 'stack'),
        ('Hamstring walkout', '', '', 'body'),
    ],
    'quads': [
        ('Kettlebell goblet squat', 'kettlebell', 'Goblet Squat', 'one'),
        ('Dumbbell squat to bench', 'dumbbells bench', 'Racked Squat to Bench', 'each'),
        ('Sit to stand', 'bench', '', 'body'),
    ],
    'calves': [
        ('Dumbbell calf raise', 'dumbbells', 'Resisted Calf Raise', 'each'),
        ('Standing calf raise', '', '', 'body'),
        ('Seated calf raise', 'machines', '', 'stack'),
    ],
    'shoulders': [('Barbell overhead press', 'barbell', 'Standing Barbell Overhead Press', 'total')],
    'biceps': [('Barbell curl', 'barbell', 'Barbell Biceps Curl', 'total')],
}
MATCH = {
    'Dumbbell goblet squat': 'Goblet Squat',
    'Dumbbell floor press': 'Floor Press',
    'Alternating dumbbell curl per side': 'Alternating Biceps Curl',
    'Dumbbell suitcase march per side': 'Suitcase March',
    'Dumbbell kickback per side': 'Triceps Kickback',
    'Dumbbell dead bug per side': 'Resisted Dead Bug',
    'Cable curl': 'Biceps Curl',
    'Biceps curl machine': 'Biceps Curl',
    'Triceps extension machine': 'Triceps Extension',
    'Hip thrust machine': 'Barbell Hip Thrust',
    'Cable Pallof press per side': 'Standing Pallof Press',
    'Cable crunch': 'Seated Cable Crunch',
    'Dumbbell reverse lunge per side': 'Resisted Alternating Lunge',
    'Dumbbell split squat per side': 'Split Squat',
    'Dumbbell Romanian deadlift': 'RDL',
    'Dumbbell sumo squat': 'Racked Squat',
    'One-arm dumbbell row per side': 'Single-Arm Bent Over Row',
    'Bent-over dumbbell row': 'Bent Over Row',
    'Standing dumbbell curl': 'Biceps Curl',
    'Dumbbell hammer curl': 'Hammer Curl',
    'Standing dumbbell shoulder press': 'Standing Overhead Press',
    'Dumbbell lateral raise': 'Lateral Raise',
    'Dumbbell reverse fly': 'Reverse Fly',
    'Lying dumbbell triceps extension': 'Skull Crusher',
    'Dumbbell glute bridge': 'Resisted Glute Bridge',
    'Dumbbell pullover on floor': 'Pullover',
    'Seated cable row': 'Seated Row',
    'Lat pulldown': 'Seated Lat Pulldown',
    'Chest press machine': 'Bench Press',
    'Shoulder press machine': 'Seated Overhead Press',
    'Cable triceps pressdown': 'Triceps Extension',
}
BANDS = dict(
    chest='Band chest press',
    back='Band row',
    shoulders='Band lateral raise',
    biceps='Band curl',
    triceps='Band triceps extension',
    quads='Band squat',
    glutes='Banded glute bridge',
    hamstrings='Band hip hinge',
    core='Band Pallof press per side',
)


def gym_choices(group):
    yield from EXTRA.get(group, [])
    for m in gym_day.MOVES.get(group, []):
        one = any(
            x in m.lower()
            for x in ('goblet', 'bridge', 'one-arm', 'sumo', 'pullover', 'suitcase', 'side bend', 'kickback')
        )
        yield m, 'dumbbells', MATCH.get(m, ''), 'one' if one else 'each'
    for m in gym_day.MACHINES.get(group, []):
        yield m, 'cables' if 'cable' in m.lower() else 'machines', MATCH.get(m, ''), 'stack'
    if group in BANDS:
        yield BANDS[group], 'bands', '', 'band'
    for m in gym_day.BODY.get(group, []):
        yield m, '', '', 'body'


# Length edits refer to the visible estimate, not the target used to build the last draft.
MINUTE = r'(?:minutes?|mins?|m)\b'
RANGE = r'(?P<low>\d{1,3})\s*(?:-|to|through|and)\s*(?P<high>\d{1,3})\b'
LENGTH = re.compile(
    rf'(?<![\d.])(?:{RANGE}(?:[ -]*{MINUTE})?|(?P<single>\d{{1,3}})[ -]*{MINUTE}|'
    r'(?P<hours>an?|one|1|half an?)\s+hours?\b)'
)
LONGER = re.compile(
    r"\b(longer|extend it|too short|not (?:nearly |quite )?long(?: enough)?|isn't long enough|"
    r'need more than (?:that|this)|more time|more volume|more sets|more exercises|add (?:a |some )?time)\b'
)
SHORTER = re.compile(r'\b(shorter|too long|less time|cut it down|trim it|fewer sets|less volume)\b')


def duration_request(text, previous):
    """Find the requested time even when a correction also quotes the old time."""
    current = (previous or {}).get('minutes')
    direction = 1 if LONGER.search(text) else -1 if SHORTER.search(text) else 0
    targets = []
    for match in LENGTH.finditer(text):
        before, after = text[: match.start()], text[match.end() :]
        if re.match(r'\s*(?:of )?(?:rest|breaks?|between sets|warm[ -]?up|cool[ -]?down)\b', after):
            continue
        if match['low']:
            low, high = int(match['low']), int(match['high'])
            # A rep range, a weight limit or set counts aren't a time window.
            if re.match(r'\s*(?:reps?|sets?|rounds?|seconds?|sec|lb|kg|pound|kilo|#|x|\d)', after):
                continue
            if not re.search(MINUTE, match[0]) and (
                min(low, high) < 10 or ('and' in match[0] and not before.endswith('between '))
            ):
                continue
        else:
            low = high = int(match['single']) if match['single'] else 30 if 'half' in match['hours'] else 60
        if current and low == high:
            if re.search(r'\b(?:add|extend by|another|extra|increase by|longer by)\s*$', before) or re.match(
                r'\s*(?:more|longer|extra)\b', after
            ):
                low = high = current + low
            elif re.search(r'\b(?:remove|subtract|cut|trim|shorten by|reduce by)\s*$', before) or re.match(
                r'\s*(?:less|shorter|off)\b', after
            ):
                low = high = current - low
        if low == high == current and direction:
            continue
        if re.search(r'\b(?:instead of|rather than|not|from)\s+(?:a |the )?$', before) and targets:
            continue
        targets.append((low, high))
    if current:
        bare = re.search(
            r'(?:^|(?:make it|i want|i need|aim for|change it to|bump it to|go for|shoot for)\s+)(\d{2})[.!? ]*$',
            text,
        )
        if bare and not re.search(r'\b(?:dumbbell|weight|bench|reps?|sets?)\b', text):
            targets.append((int(bare[1]), int(bare[1])))
    if targets:
        low, high = targets[-1]
        if not 10 <= low <= high <= 90:
            raise ConstraintError('Choose a workout length between 10 and 90 minutes.')
        return low, high
    part = re.search(r'\b(half|twice|double) (?:the |that |as )?(?:time|length|long|minutes)\b', text)
    if current and part:
        goal = min(90, max(10, round(current * (0.5 if part[1] == 'half' else 2))))
        return goal, goal
    if current and direction:
        if current >= 90 and direction > 0 or current <= 10 and direction < 0:
            raise ConstraintError('That’s already at the time limit. I can plan from 10 to 90 minutes.')
        goal = min(90, max(10, current + direction * 10))
        return goal, goal
    return None


def timing(service, key, spec):
    """Use the same profile pace and optional trainer duration as the morning planner."""
    if spec['gym']:
        return None
    ok, data, _ = service.call('get_daily_lift_settings', {'profile': key})
    if not ok:
        data = {}
    effective, _ = daily_policy.read_settings(data)
    policy = service.s.policy_for(key)
    rules = (
        daily_policy.PlanRules.from_settings(policy, service.s.goals, effective)
        if effective
        else daily_policy.PlanRules.from_policy(policy)
    )
    rules.use_features(data.get('planFeatures'))
    return rules


def fit_length(spec, available, rules, prior=None):
    """Search valid block counts and balanced rounds. Do not pad the timer or stretch rests."""
    if not available:
        return []
    target = spec['minutes']
    setup, per_rep = daily_policy.pace(rules if rules and rules.send_duration else None)
    rest = spec['rest']
    seconds = setup + per_rep * spec['reps'] + rest
    max_rounds = min(5, rules.max_rounds if rules else 5)
    max_sets = rules.max_sets if rules else plans.MAX_WORKING_SETS
    choices = []
    most = min(available, plans.BLOCKS[1])
    for count in range(most if spec.get('blocks') else 1, most + 1):
        if spec.get('fixedRounds'):
            totals = [count * spec['rounds']]
        else:
            totals = range(count, count * max_rounds + 1)
        for total in totals:
            if total > max_sets:
                continue
            length = round((total * seconds - rest) / 60)
            if (
                prior
                and spec.get('requestedLength')
                and prior.get('kind') == ('gym' if spec['gym'] else 'tonal')
            ):
                # A legacy preview may have used the generic builder pace. A change of
                # pace alone must never pass for adding or removing actual work.
                old_time, old_sets = prior.get('minutes'), prior.get('sets')
                if old_time and old_sets and abs(target - old_time) >= 3:
                    if target > old_time and (length <= old_time or total <= old_sets):
                        continue
                    if target < old_time and (length >= old_time or total >= old_sets):
                        continue
            # Prefer the target, then a familiar number of rounds with even blocks.
            score = (abs(length - target), abs(total / count - spec['rounds']), total % count != 0, -count)
            rounds, extra = divmod(total, count)
            choices.append((score, [rounds + int(i < extra) for i in range(count)]))
    if not choices:
        raise ConstraintError(
            'I can’t fit that length with these exercises and set limits. Try changing the sets or focus.'
        )
    return min(choices)[1]


# A workout for the Custom tab instead of today's Daily Lift.
CUSTOM = re.compile(
    r"\b(?:custom|(?:separate|extra|additional|bonus|standalone) (?:\w+ ){0,3}(?:workout|session|lift|routine)|"
    r"just another (?:\w+ ){0,3}workout|for later|"
    r"(?:not|isn't|aren't|without|don't|separate from|besides|apart from|on top of|in addition to)\b[^.!?]{0,30}\bdaily(?: lift)?)\b"
)
FOR_TODAY = re.compile(r"\b(?:today'?s?|as my daily|my daily lift|replace my daily)\b")
SAVE = re.compile(
    r"(?:(?:yes|yeah|yep|ok|okay|great|perfect|cool|nice|looks good)[,.! ]+)?(?:(?:can|could) you |go ahead and |now )?(?:please )?save (?:it|this|that)(?: one| workout)?"
    r"(?: (?:to|in|as) (?:my |a )?(?:tonal |custom |saved )*(?:workouts?|tab|library|tonal|custom))?(?: please)?[.! ]*"
)
NAMED = re.compile(r"\b(?:called|named|name it|call it|titled)\s+[\"“']?([^\"”.,!?\n]{2,50}?)(?=\s+(?:with|that|for|but|including|and (?:make|add|include|put))\b|[\"”.,!?\n]|$)", re.I)


def wants_custom(text):
    return bool(CUSTOM.search(text.lower().replace('’', "'")))


def starts_fresh(text):
    """A request for a custom workout of its own, rather than a change to the preview ("make it a custom one")."""
    return wants_custom(text) and not re.search(r'\b(?:make|turn|change|switch|put) (?:it|this|that)\b', text.lower())


def wants_save(text):
    return bool(SAVE.fullmatch(' '.join(text.lower().replace('’', "'").split())))


POSITIONS = gym_day.terms('seated standing lying barbell bent over single arm leg alternating neutral half tall kneeling '
                          'goblet racked suitcase resisted wide close grip reverse lat')


def named_movements(s):
    """The movements a request lists ("with bench press, rows and curls"), as phrases to look up in the catalog."""
    found = re.search(r'\b(?:with|including|includes?|using|of)\s+(.+)', s)
    if not found:
        return []
    out = []
    for part in re.split(r',|\band\b|&|\+|\bplus\b', found[1]):
        part = re.split(r'\b(?:called|named|that|for|in|about|without|no|not|on|at)\b|[.!?]', part)[0]
        part = re.sub(r'\b(?:a|an|the|some|my|lots of|more)\b', ' ', part).strip()
        if gym_day.terms(part) and not re.search(r'\d|\b(?:sets?|reps?|rests?|minutes?|bench|weights?)$', part):
            out.append(' '.join(part.split())[:50])
    return out[:8]


def interpret(text, previous, away, fresh=None):
    """Preserve same-day edits. Explicit exclusions win over inventory and inferred gym defaults."""
    s = text.lower().replace('’', "'").replace('–', '-')
    custom = wants_custom(s)
    if starts_fresh(s) if fresh is None else fresh:
        previous = None
    name = NAMED.search(text)
    if name:
        s = NAMED.sub(' ', s)  # "called Leg Burner" says nothing about the muscles
    if custom and not re.search(r'\b(how|why|did|was)\b', s):
        s = re.sub(r'\b(?:for |on )?(?:tomorrow|next week)\b', ' ', s)
    if re.search(
        r'\b(tomorrow|next week|yesterday|last workout|hurt|hurts|pain|injur\w*|sore|forget|remember)\b', s
    ):
        return None
    if (
        re.search(r'\b(how|what|when|where|which|why)\b', s)
        and '?' in s
        and not re.search(
            r'\b(create|build|design|make me|generate|switch|change|swap|replace|what can i do with)\b', s
        )
    ):
        return None
    if re.search(
        r'\b(i felt|that workout felt|too easy|just right|too hard|that hurt|forget|next time)\b', s
    ):
        return None
    if re.search(r'\b(?:run|running|cardio|pilates|yoga|swimming|hiit|cycling)\b', s) and 'workout' in s:
        raise ConstraintError(
            'I can build strength workouts. Tell me the muscles, time and equipment you want to use.'
        )
    if re.search(r'\b(?:switch|change|make|turn)\b', s):
        destination = re.split(r'\b(?:to|into|instead of)\b', s)
        focus = gym_day.focus_in(destination[-1]) if len(destination) > 1 and 'instead of' not in s else None
    else:
        focus = None
    focus = focus or gym_day.focus_in(s)
    if re.search(r'\b(leg|legs|lower body)\b', s) and not re.search(
        r'\b(?:from|instead of|no|skip) (?:a )?legs?\b', s
    ):
        focus = 'legs'
    if not re.search(r'\b(legs?|lower body|full body|upper body|push|pull)\b', s):
        focus = next(
            (
                g
                for g in ['quads', 'hamstrings', 'calves', 'biceps', 'triceps']
                if re.search(r'\b' + g + r'\b', s)
            ),
            focus,
        )
    if 'biceps' in s and 'triceps' in s:
        focus = 'arms'
    requested = re.search(
        r'\b(make|build|generate|create|design|plan me|give me|put me on|set up|switch|swap|replace|change|do|train|hit|want|need|program|put together|work on|work out)\b',
        s,
    )
    gear = list(
        re.finditer(r'\b(' + '|'.join('(?P<' + k + '>' + v + ')' for k, v in GEAR.items()) + r')\b', s)
    )
    if previous and not previous.get('gym') and not away and not re.search(r'\b(?:gym|hotel)\b', s):
        # "no barbell" about a Tonal workout: a preference, not a gym without one.
        gear = [m for m in gear if not re.search(r"\b(?:no|without|avoid|skip|remove|less|don't want)\s+(?:\w+\s+)?$", s[: m.start()])]
    gym = bool(
        gear
        or re.search(
            r'\b(gym|hotel|body ?weight|no equipment|free weights?|travel(?:ing)?|away from home)\b', s
        )
    )
    explicit = re.search(r'\b(workouts?|day|routine|session|lift|split|training|plan)\b', s)
    edit = re.search(
        r'\b(instead|shorter|longer|only|without|exclude|remove|skip|avoid|no|reps?|sets?|mins?|minutes?|lbs?|kg|seconds?|rest day)\b',
        s,
    )
    if re.match(r'(why|how (?:much|many|did|was)|what (?:is|did|was|are)|when|should|is |did )', s):
        return None
    length = duration_request(s, previous)
    if not (
        (length and (previous or explicit or focus or away))
        or (requested and (focus or explicit or gym))
        or (focus and ('day' in s or 'workout' in s or len(s.split()) <= 3))
        or (gym and (edit or explicit or re.search(r'\b(have|there|got|available|here)\b', s)))
        or (
            previous
            and re.search(
                r'\d+(?:\s*[x×]|\s*(?:lb|pound|kg))|\b(?:swap|substitute|different|include|add|instead|replace|tonal)\b',
                s,
            )
        )
        or ((previous or away) and (edit or focus or requested and not 'version' in s))
    ):
        return None
    spec = dict(previous or {})
    tonal = bool(re.search(r'\b(?:on (?:my |the )?tonal|at home|tonal workout|use (?:my |the )?tonal)\b', s))
    if 'tonal' in s and not re.search(
        r'\b(no tonal|away|gym|hotel|not on|without|dumbbell|based on|history|data)\b', s
    ):
        tonal = True
    if re.search(r'\b(no tonal|not on (?:the )?tonal|not at home|without (?:my |a )?tonal)\b', s):
        tonal = False
        gym = True
    if previous and re.search(r'\b(heavier|lighter|full|light|lower|higher) version\b', s):
        return None
    if not tonal and re.search(
        r'\b(away|traveling|travelling|no tonal|not home|not at home|don.t have my tonal)\b', s
    ):
        gym = True
    if custom and not {k for m in gear for k in GEAR if m.group(k)} - {'bench'} and not re.search(r'\b(gym|hotel|body ?weight|no equipment|free weights?|dumbbells?)\b', s):
        tonal, gym = True, False
    elif (previous or {}).get('custom') and not gym:
        tonal = True
    if tonal and away and not (custom or (previous or {}).get('custom')):
        raise ConstraintError(
            'You’re away. End vacation mode to send a lift to Tonal, or ask for a gym workout.'
        )
    if tonal:
        spec = {
            k: v
            for k, v in spec.items()
            if k in ('focus', 'minutes', 'reps', 'rounds', 'rest', 'fixedRounds')
            or (previous or {}).get('custom') and k in ('groups', 'avoid', 'selected', 'asked', 'byMoves', 'areas', 'extra', 'exact')
        }
        spec['gym'] = False
    elif gym or away:
        spec['gym'] = True
    spec.setdefault('gym', False)
    if not spec['gym'] and (custom or (previous or {}).get('custom') and not FOR_TODAY.search(s)):
        spec['custom'] = True
    else:
        spec.pop('custom', None)
    if name:
        spec['name'] = ' '.join(name[1].split()).strip('\'" ')
    elif (previous or {}).get('name'):
        spec['name'] = previous['name']
    if focus:
        spec.pop('groups', None)
        targets = list(
            dict.fromkeys(
                re.findall(
                    r'\b(chest|back|biceps|triceps|quads|glutes|hamstrings|calves|shoulders|core|abs)\b', s
                )
            )
        )
        if len(targets) > 1 and focus not in ('legs', 'upper', 'full'):
            spec['groups'] = [ALIASES.get(g, g) for g in targets]
    asked = named_movements(s) if not spec['gym'] else []
    if asked:
        spec['asked'] = asked
        if not focus and not (previous or {}).get('focus'):
            spec['byMoves'] = True
    elif focus or not previous:
        spec.pop('asked', None)
        spec.pop('byMoves', None)
    spec['focus'] = focus or spec.get('focus', 'full')
    spec['restDay'] = 'rest day' in s
    if re.search(r'\b(?:cardio|yoga|pilates|running) only\b', s):
        raise ConstraintError('I can draft a lifting session. Which muscles would you like to train?')
    if spec['restDay'] and not spec['gym']:
        return None
    include, exclude = set(), set()
    for m in gear:
        key = next(k for k in GEAR if m.group(k))
        prefix = re.split(r'[,.;]|\b(?:but|have|has|with|there is|there are|got)\b', s[: m.start()])[-1]
        negative = (
            re.search(r"\b(no|without|missing|except|avoid|exclude|not|isn't|aren't)\b", prefix)
            or re.search(r"(?:don'?t|doesn'?t|do not|does not) have (?:any |a )?$", s[: m.start()])
            or re.match(r' (?:are |is )?(?:unavailable|missing|not available)', s[m.end() :])
        )
        (exclude if negative else include).add(key)
    if re.search(r'body ?weight(?: only)?|no (?:equipment|weights)', s) and 'no bodyweight' not in s:
        include = {'bodyweight'}
    if (
        spec['gym']
        and 'only' in s
        and re.search(
            r'\b(only|just) (?:a |an )?(?:leg press|leg extension|chest press|lat pulldown|pec deck|seated (?:leg curl|row))',
            s,
        )
    ):
        raise ConstraintError('Tell me which machines you have, or ask for a bodyweight alternative.')
    if include:
        items = (
            include
            if not previous
            or 'only' in s
            or 'just ' in s
            or not previous.get('gym')
            or 'bodyweight' in include
            or 'bench' in include
            and 'dumbbells' in include
            else set(previous.get('items', [])) | include
        )
        if 'machines' in include and 'only' in s:
            items.add('cables')
    else:
        items = set(spec.get('items', ['dumbbells', 'bench', 'machines', 'cables']))
    if 'dumbbells' in exclude and 'machines' in exclude and 'bench' not in include:
        items.discard('bench')
    if 'machines' in exclude:
        exclude.add('cables')
    if 'bodyweight' in items and len(items) > 1:
        items.discard('bodyweight')
    spec['items'] = sorted(items - exclude)
    if (
        spec['gym']
        and re.search(r'\b(only|just)\b', s)
        and not include
        and re.search(r'\b(trx|smith|rack|pull.up bar|treadmill|bike|ball|rope)\b', s)
    ):
        raise ConstraintError('I can build a bodyweight plan here. Would that work?')
    cap = re.search(r'(\d+(?:\.\d+)?)\s*(?:-?\s*)(lb[s]?|pounds?|kg[s]?|kilos?|kilograms?|#)', s)
    if cap and not spec['gym'] and not tonal and not previous:
        raise ConstraintError('Which equipment is that weight limit for? Try “dumbbells up to 25 lb”.')
    if cap and spec['gym']:
        if re.search(r'\b(?:total|combined|between both)\b', s) and not 'total body' in s:
            spec['totalCap'] = True
        elif re.search(r'\b(each|per hand|per dumbbell)\b', s):
            spec['totalCap'] = False
        spec['cap'] = float(cap[1])
        if not 0 < spec['cap'] <= 1000:
            raise ConstraintError('What is the maximum available weight, in lb or kg?')
        spec['unit'] = 'kg' if cap[2].startswith('k') else 'lb'
    elif re.search(r'\b(up to|max(?:imum)?(?: of)?|go to|heaviest is) (\d+)\b', s):
        raise ConstraintError('Is that weight in lb or kg? Include the unit so I can cap your plan.')
    for key, pattern, default, low, high in [
        ('rounds', r'(\d+) *(?:sets?|rounds?)', 3, 1, 5),
        ('reps', r'(\d+) *reps?', 10, 1, 30),
        ('rest', r'(\d+)[ -]*(?:sec|second)', 60, 15, 180),
    ]:
        match = re.search(pattern, s)
        if match:
            if key == 'rounds':
                spec['fixedRounds'] = True
            spec[key] = int(match[1])
            if not low <= spec[key] <= high:
                raise ConstraintError('Use %d–%d for %s.' % (low, high, key))
        spec.setdefault(key, default)
    if re.search(r'\b(strength|heavy)\b', s) and 'reps' not in s:
        spec.update(reps=6)
        if not re.search(r'\d+ *(?:sec|second)', s):
            spec['rest'] = 90
    if re.search(r'\b(light|lighter|endurance)\b', s) and 'reps' not in s:
        spec.update(reps=12)
    if re.search(
        r'\b(no (?:leg press|leg extension|pec deck|lat pulldown)|without (?:leg press|leg extension|pec deck|lat pulldown))',
        s,
    ):
        spec['avoid'] = spec.get('avoid', []) + re.findall(
            r'(?:no|without) (leg press|leg extension|pec deck|lat pulldown)', s
        )
    spec.pop('requestedLength', None)
    if length:
        spec['requestedLength'] = list(length)
        spec['minutes'] = round(sum(length) / 2)
    elif not previous or previous.get('gym') != spec['gym']:
        spec.pop('minutes', None)
    if spec['gym']:
        spec.setdefault('minutes', 35)
    pair = re.search(r'\b([1-5])\s*[×x]\s*([1-9]|[12]\d|30)\b', s)
    if pair:
        spec.update(rounds=int(pair[1]), reps=int(pair[2]), fixedRounds=True)
    spec['avoid'] = list(
        dict.fromkeys(
            spec.get('avoid', [])
            + re.findall(
                r'\b(?:no|avoid|skip|without|remove|exclude|replace|swap|instead of) (?:the )?(lunges?|squats?|deadlifts?|push-?ups?|presses|rows?|curls?|jumps?|bench|leg press|leg extensions?|overhead)\b',
                s,
            )
        )
    )
    return spec


def reference(service, key, movement, day):
    """Prefer ordinary work sets. Separate Spotter and variable resistance. Imported weights without known units are unusable."""

    def read():
        return service.core.client.get(
            '/v1/profiles/%s/movements/%s' % (key, movement),
            query={'limit': 4},
            route='/v1/profiles/{p}/movements/{id}',
        )

    try:
        rows = service.cached(('working', key, movement), 300, read).get('sessions', [])
    except CompanionError:
        return None
    weights = []
    assisted = []
    for row in rows[:4]:
        try:
            age = (dt.date.fromisoformat(day) - dt.date.fromisoformat(row['date'][:10])).days
        except (KeyError, TypeError, ValueError):
            continue
        if not 0 <= age <= 120:
            continue
        for item in row.get('sets') or []:
            if (
                item.get('warmUp')
                or item.get('dropSet')
                or item.get('burnout')
                or item.get('eccentric')
                or (units.number(item.get('reps')) or 0) < 6
            ):
                continue
            w, basis = units.set_weight(item)
            if basis == units.DISPLAYED and w and w > 0:
                (assisted if units.set_modes(item) else weights).append(w)
    if len(weights) >= 2:
        return median(weights), False
    if len(assisted) >= 2:
        return median(assisted), True
    return None


def dose(spec, kind, weight):
    if kind == 'body':
        return 'Bodyweight'
    if kind == 'band':
        return 'Light band'
    if kind == 'stack':
        return 'Start at the lightest setting'
    if not weight:
        return 'Start unloaded' if 'cap' in spec else 'Start with the lightest option'
    # A conservative first trial only, never a conversion or machine command.
    unit = spec.get('unit', 'lb')
    step = 2 if unit == 'kg' else 5
    cap = spec.get('cap', math.inf)
    if spec.get('totalCap') and kind == 'each':
        cap /= 2
    trial = min(cap, weight * 0.5 / (2.20462262 if unit == 'kg' else 1))
    trial = math.floor(trial / step) * step
    if trial < step:
        return 'Start unloaded'
    return 'Try %d %s %s' % (
        trial,
        unit,
        {'each': 'per hand', 'one': 'total', 'total': 'including bar'}[kind],
    )


def may_ask(text, spec, previous, away):
    """Is this message worth reading as a request for a workout?"""
    return bool(spec is not None or previous or any(coach.mentioned(text)) or coach.TOPIC.search(text.lower()))


def on_screen(previous, plan):
    """The workout being looked at, for coach.understand()."""
    if not previous or not plan:
        return None
    areas = previous.get('areas')
    if not areas:
        focus = previous.get('focus')
        areas = ([[g, 'main'] for g in previous['groups'] if g in coach.AREAS] if previous.get('groups')
                 else [[focus, 'main']] if focus in coach.AREAS else [])
    return dict(title=plan.get('title'), minutes=plan.get('minutes'), areas=areas, avoid=previous.get('avoid') or [],
                exercises=[i['name'] for b in plan.get('blocks') or [] for i in b['items']])


def apply(spec, got, previous, text):
    """Put what coach.understand() read into the spec."""
    change = got['intent'] == 'change'
    if got['areas']:
        spec['areas'] = got['areas']
        first = got['areas'][0][0]
        spec['focus'] = first if first in FOCUS else 'full'
        spec.pop('groups', None)
        if not change and not spec.get('byMoves'):
            spec.pop('asked', None)
    before = list((previous or {}).get('asked') or []) if change else []
    # What the keyword rules took for movements counts only when it can be one ("core work" cannot).
    now = got['add_moves'] or [p for p in spec.get('asked') or [] if coach.movement_words(p) and p not in before]
    if not got['areas'] and now:
        spec['byMoves'] = True
    asked = [p for p in dict.fromkeys(before + now) if p not in got['remove_moves']]
    if asked:
        spec['asked'] = asked[:8]
    else:
        spec.pop('asked', None)
        spec.pop('byMoves', None)
    if got['areas']:
        spec.pop('byMoves', None)
    spec['avoid'] = [a for a in dict.fromkeys(spec.get('avoid', []) + [p.lower() for p in got['remove_moves']])
                     if not any(gym_day.terms(a) and gym_day.terms(a) <= gym_day.terms(p) for p in got['add_moves'])]
    spec['change'] = change
    spec['only'] = got['only']
    if got['only']:
        spec.pop('areas', None)
    extra = dict(spec.get('extra') or {}) if change else {}
    spec['more'] = got['more']
    spec['less'] = got['less']
    for k in got['more']:
        extra[k] = min(3, extra.get(k, 0) + 1)
    for k in got['less']:
        extra[k] = max(-2, extra.get(k, 0) - 1)
    exact = got['counts'] or (dict(spec.get('exact') or {}) if change and not got['more'] and not got['less'] else {})
    spec['exact'] = {k: n for k, n in exact.items() if k in [a[0] for a in got['areas']]}
    # "add lateral raises": the exercise, not a whole area with it, unless it is one they have never done.
    had = [a[0] for a in (previous or {}).get('areas') or []]
    named = coach.mentioned(text)[0]
    spec['implied'] = ([k for k, _ in got['areas'] if k not in had and k not in named]
                       if change and had and got['add_moves'] else [])
    spec['extra'] = {k: n for k, n in extra.items() if k in [a[0] for a in got['areas']]}
    if not change:
        spec.pop('selected', None)
        if not NAMED.search(text):
            spec.pop('name', None)
    return spec


def choose(service, text, options, default, previous):
    """The local model can reorder or swap only within the vetted, equipment-filtered pool."""
    if not text or not options:
        return default
    names = [i[0] for i in options]
    number = {'type': 'integer', 'minimum': 0, 'maximum': len(options) - 1}
    schema = {
        'type': 'object',
        'properties': {'order': {'type': 'array', 'items': number, 'maxItems': 8}},
        'required': ['order'],
        'additionalProperties': False,
    }
    prompt = """As a coach, choose exercises for this request using ONLY the numbered options.
Return JSON order as a list of integer indices. Prefer the suggested list and length unless the user wants
changes. Preserve the previous exercises where applicable. Use a balanced range of movements and avoid
redundant variations. Follow any omissions. If none fit return an empty order. No load selection."""
    context = {
        'request': text,
        'options': dict(enumerate(names)),
        'suggested': [names.index(i[0]) for i in default],
        'previous': previous,
    }
    result = service.ask(
        [dict(role='system', content=prompt), dict(role='user', content=json.dumps(context))],
        300,
        schema=schema,
    )
    try:
        order = json.loads(result)['order']
        if (
            isinstance(order, list)
            and 0 < len(order) <= 8
            and all(type(i) == int and 0 <= i < len(options) for i in order)
        ):
            return [options[i] for i in dict.fromkeys(order)]
    except (TypeError, KeyError, ValueError):
        pass
    raise ConstraintError('I couldn’t match those exercises to the equipment. What else is available?')


def build(service, key, day, spec, text='', previous=None, prior=None, shown=()):
    title, groups = FOCUS[spec['focus']]
    if spec.get('groups'):
        groups = spec['groups']
        title = ' + '.join(groups).capitalize()
    areas = spec.get('areas')
    if areas:
        groups = [g for k, _ in areas for g in coach.AREAS[k][1].split()]
        title = coach.title(areas)
    if spec.get('name'):
        title = spec['name'][: plans.TITLE_MAX]
    catalog = service.core.client.catalog()
    history = service.core.client.profile_movements(key)
    named = {m['name'].casefold(): i for i, m in catalog.items() if m.get('name')}
    photos = {
        'push-up': 'Pushup',
        'kneeling push-up': 'Kneeling Pushup',
        'squat': 'Bodyweight Squat',
        'dead bug per side': 'Dead Bug',
        'reverse lunge per side': 'Reverse Lunge',
        'bird dog per side': 'Bird Dog',
        'cable crunch': 'Seated Cable Crunch',
        'leg extension': 'Standing Leg Extension',
        'standing calf raise': 'Resisted Calf Raise',
        'dumbbell kickback per side': 'Triceps Kickback',
        'seated leg curl': 'Standing Single-Leg Hamstring Curl',
        'dumbbell dead bug per side': 'Resisted Dead Bug',
        'seated calf raise': 'Bent Knee Calf Raise',
        'dumbbell pullover on floor': 'Barbell Pullover',
        'dumbbell squeeze press on floor': 'Bench Press',
        'alternating dumbbell floor press': 'Bench Press',
        'dumbbell reverse fly': 'Reverse Fly',
        'lying dumbbell triceps extension': 'Skull Crusher',
        'alternating dumbbell curl per side': 'Biceps Curl',
        'sit to stand': 'Racked Squat to Bench',
        'bodyweight hip hinge': 'RDL',
        'reverse pec deck': 'Reverse Fly',
        'pec deck': 'Middle Chest Fly',
        'prone y raise': 'Y-Pull',
        'close-grip push-up': 'Triceps Pushup',
        'close-grip dumbbell floor press': 'Floor Press',
        'band chest press': 'Standing Chest Press',
        'band row': 'Seated Row',
        'band curl': 'Biceps Curl',
        'band triceps extension': 'Triceps Extension',
        'band lateral raise': 'Lateral Raise',
        'band pallof press per side': 'Standing Pallof Press',
        'band squat': 'Bodyweight Squat',
        'banded glute bridge': 'Glute Bridge',
        'band hip hinge': 'RDL',
        'reverse snow angel': 'Prone Shoulder Sweep',
        'kettlebell sumo deadlift': 'Barbell Sumo Deadlift',
        'chest press machine': 'Bench Press',
        'dumbbell lateral raise': 'Lateral Raise',
    }

    avoid = spec['avoid'] + [term.lower() for n in service.notes_list(key) for term in n.get('avoid', [])]

    def allowed(name):
        return not any(gym_day.terms(x) and gym_day.terms(x) <= gym_day.terms(name) for x in avoid)

    asked = []
    unknown = []
    if spec.get('asked'):
        known = [(m['name'], i, 'tonal') for i, m in catalog.items()
                 if not plans.movement_problem(i, m, history.get(i), True) and allowed(m['name'])]
        known = variety.rotation(known, lambda x: history.get(x[1]), day, service.zone)
        for phrase in spec['asked']:
            want = gym_day.terms(phrase)
            fits = [x for x in known if want <= gym_day.terms(x[0]) and x not in asked]
            if fits:
                # "rows" is a Bent Over Row before a Lateral Bridge with Row; rested ones first among equals.
                asked.append(min(fits, key=lambda x: (want != gym_day.terms(x[0]),
                                                      len(gym_day.terms(x[0]) - want - POSITIONS))))
            elif not any(want <= gym_day.terms(x[0]) for x in asked):
                unknown.append(phrase)
        if asked and spec.get('byMoves'):
            # Only movements were named: the rest of the workout trains the same muscles.
            first = [ALIASES.get(g.lower(), g.lower()) for x in asked
                     for g in (catalog[x[1]].get('muscleGroups') or [])[:1]]
            groups = list(dict.fromkeys(first)) or groups
            title = ' + '.join(groups).capitalize() if len(groups) < 4 else title
            if spec.get('name'):
                title = spec['name'][: plans.TITLE_MAX]
    pools = {}
    for group in set(groups):
        options = []
        if spec['gym']:
            for name, gear, source, kind in gym_choices(group):
                if set(gear.split()) <= set(spec['items']) and allowed(name):
                    options.append((name, named.get((source or name).casefold()), kind))
            # Rested and known movements first; fixed-list order would give the same workout every time.
            options = variety.rotation(options, lambda x: history.get(x[1]), day, service.zone)
            options.sort(key=lambda x: (x[2] == 'body', x[1] not in history))
        else:
            for i, m in catalog.items():
                if plans.movement_problem(i, m, history.get(i), True) or not allowed(m['name']):
                    continue
                muscles = [ALIASES.get(g.lower(), g.lower()) for g in m.get('muscleGroups', [])]
                if spec['focus'] == 'legs' and m.get('bodyRegion') in ('CORE', 'UPPER BODY'):
                    continue
                if group in muscles[:1] or group in muscles[:2] and spec['focus'] == 'legs':
                    region = variety.area(m['name'], (m.get('muscleGroups') or [None])[0])[0]
                    if region in {'push': ('back', 'other'), 'pull': ('chest', 'other')}.get(spec['focus'], ()):
                        continue
                    options.append((m['name'], i, 'tonal'))
            options = variety.rotation(options, lambda x: history.get(x[1]), day, service.zone)
        pools[group] = options
    rules = timing(service, key, spec)
    if 'minutes' not in spec:
        spec['minutes'] = round(sum(rules.duration_min) / 2)
    if (
        prior
        and rules
        and spec.get('requestedLength')
        and LONGER.search(text.lower())
        and not LENGTH.search(text.lower())
        and not re.search(r'\d', text)
        and prior.get('minutes', 0) < rules.duration_min[0]
    ):
        spec['requestedLength'] = list(rules.duration_min)
        spec['minutes'] = round(sum(rules.duration_min) / 2)
    chosen = list(asked)
    parts = [variety.area(x[0], (catalog[x[1]].get('muscleGroups') or [None])[0]) for x in asked]
    for g in groups * plans.BLOCKS[1]:
        candidates = [i for i in pools[g] if i not in chosen]

        # Prefer variety over a second variation of a movement already in this session.
        def diversity(i):
            def pattern(name):
                words = gym_day.terms(name) - {
                    'standing',
                    'seated',
                    'barbell',
                    'floor',
                    'lying',
                    'racked',
                    'single',
                    'arm',
                    'resisted',
                }
                return {'hinge'} if words.intersection({'rdl', 'deadlift'}) else words

            part = variety.area(i[0], g.capitalize())
            return sum(bool(pattern(i[0]) & pattern(other[0])) for other in chosen) + sum(
                part == other_part for other_part in parts)

        if len(chosen) >= plans.BLOCKS[1]:
            break
        item = min(candidates, key=diversity, default=None)
        if item:
            chosen.append(item)
            parts.append(variety.area(item[0], g.capitalize()))
        if len(chosen) >= plans.BLOCKS[1]:
            break
    if (
        spec['gym']
        and not spec['restDay']
        and not any(kind in ('one', 'each', 'total', 'band', 'stack') for _, _, kind in chosen)
    ):
        spec['items'] = (
            ['bodyweight'] if not any(name == 'Sit to stand' for name, _, _ in chosen) else spec['items']
        )
    if not chosen and not spec['restDay']:
        raise ConstraintError(
            'No matching movements yet. Try a different focus or tell me what equipment is available.'
        )
    if spec['restDay']:
        chosen = []
        title = 'Rest day'
    if areas and spec.get('implied') and not unknown:
        areas = spec['areas'] = [a for a in areas if a[0] not in spec['implied']]
        if not spec.get('name'):
            title = coach.title(areas)
    for k in list(spec.get('less') or []):
        # "less core" with one core exercise left takes it out
        if areas and len(areas) > 1 and k in [a[0] for a in areas] and \
                sum(1 for n in previous or [] if any(m.get('name') == n and coach.trains(k, n, m) for m in catalog.values())) <= 1:
            areas = spec['areas'] = [a for a in areas if a[0] != k]
            spec.get('extra', {}).pop(k, None)
            if not spec.get('name'):
                title = coach.title(areas)
    spec.pop('less', None)
    design = bool(areas) and not spec['restDay']
    if not areas and asked and spec.get('byMoves'):
        spec['areas'] = [[g, 'main'] for g in groups if g in coach.AREAS]      # what a later change starts from
    exact = spec.get('exact') or {}
    if design:
        menu = {}
        for k, _ in areas:
            if spec['gym']:
                # One of each muscle group in turn
                rows = [pools[g] for g in dict.fromkeys(coach.AREAS[k][1].split())]
                menu[k] = list(dict.fromkeys(r[n] for n in range(max(map(len, rows))) for r in rows if n < len(r)))
            else:
                menu[k] = variety.rotation(
                    [(m['name'], i, 'tonal') for i, m in catalog.items()
                     if coach.trains(k, m['name'], m) and allowed(m['name'])
                     and not plans.movement_problem(i, m, history.get(i), True)],
                    lambda x: history.get(x[1]), day, service.zone)
        empty = [coach.AREAS[k][0].lower() for k in menu if not menu[k]]
        if empty:
            raise ConstraintError('I don’t have any %s moves to use here, so I haven’t built it.' % coach.join(empty))
        everything = {i[0]: i for k in menu for i in menu[k]}
        keep = [everything[n] for n in previous or [] if n in everything] if spec.get('change') else []
        available = min(plans.BLOCKS[1], len(everything.keys() | {i[0] for i in asked}))
        if areas and set(exact) == {k for k, _ in areas}:
            spec['blocks'] = available = min(available, sum(exact.values()))
        else:
            spec.pop('blocks', None)
        count = max(len(fit_length(spec, available, rules, prior)), min(len(areas), available))
        held = [i for i in asked if not any(i in menu[k] for k in menu)]
        covered = sum(any(i in menu[k] for i in asked) for k in menu)
        count = min(available, max(count, len(asked) + len(areas) - covered if asked else 0, len(held) + len(areas)))
        today = dt.date.fromisoformat(day)

        def rested(item):
            last = (history.get(item[1]) or {}).get('lastPerformed')
            last = dates.day_of(last, service.zone) if last else None
            return (today - last).days if last else None

        chosen = coach.pick(service, areas, menu, count, text, keep, asked, shown, not spec['gym'], rested,
                            spec.get('extra'), exact, spec.pop('more', ()))
        gap = coach.missing(areas, chosen, menu)
        if gap:
            raise ConstraintError('I couldn’t fit %s into that length. Give me more minutes, or fewer areas.'
                                  % coach.join(coach.AREAS[k][0].lower() for k in gap))
    if spec.get('only') and len(asked) >= 2:
        chosen = list(asked)
        listed = dict(spec, blocks=len(asked))
        if not spec.get('requestedLength') and not spec.get('fixedRounds'):
            listed.update(fixedRounds=True, rounds=4)
        schedule = fit_length(listed, len(asked), rules, prior)
    else:
        try:
            schedule = fit_length(dict(spec, blocks=len(chosen)) if design else spec, len(chosen), rules, prior)
        except ConstraintError:
            schedule = fit_length(spec, len(chosen), rules, prior)
    if design and len(schedule) < len(chosen):
        chosen = coach.pick(service, areas, menu, len(schedule), text, chosen, asked, (), False, None, spec.get('extra'), exact)
    spec['unknown'] = unknown
    count = len(schedule)
    time_only = spec.get('requestedLength') and not re.search(
        r'\b(?:swap|replace|substitute|include|exercises?|movements?)\b', text, re.I
    )
    if (
        not spec['restDay']
        and not asked
        and not design
        and not time_only
        and re.search(
            r'\b(?:replace|swap|substitute|emphasis|focus on|include|add(?! \d+ min)|change out|different exercises|start with|finish with|prioritize|instead of|mix up)\b',
            text,
            re.I,
        )
    ):
        options = list(dict.fromkeys([*chosen, *(item for g in groups for item in pools[g][:15])]))
        chosen = choose(service, text, options, chosen[:count], previous or [])
        schedule = fit_length(spec, len(chosen), rules, prior)
    elif previous and not spec['restDay'] and not design:
        items = {i[0]: i for i in [*asked, *(i for g in groups for i in pools[g])]}
        prior = [items[name] for name in previous if name in items]
        chosen = list(dict.fromkeys(prior + chosen))[:count]
    chosen = chosen[: len(schedule)]
    spec['selected'] = [i[0] for i in chosen]
    blocks = []
    send = []
    for (name, mid, kind), rounds in zip(chosen, schedule):
        info = catalog.get(mid, {})
        picture = info.get('imageAssetId')
        if not picture:
            alternate = named.get(photos.get(name.lower(), '').casefold())
            picture = catalog.get(alternate, {}).get('imageAssetId')
        item = dict(name=name, reps=spec['reps'], modes=[], imageAssetId=picture)
        if kind == 'tonal':
            send.append(
                dict(
                    rounds=rounds,
                    restSec=spec['rest'],
                    items=[dict(movementId=mid, reps=spec['reps'], restSec=spec['rest'])],
                )
            )
        else:
            ref = (
                reference(service, key, mid, day) if mid in history and kind not in ('body', 'band') else None
            )
            weight, assisted = ref or (None, False)
            trial = weight
            if weight and (kind == 'each' and info.get('accessory') == 'StraightBar' or assisted):
                trial = weight / 2
            item['loadHint'] = dose(spec, kind, trial)
            if weight:
                item['basis'] = '%s · %g lb %s' % (
                    info['name'],
                    weight,
                    'total' if info.get('accessory') == 'StraightBar' else 'per handle',
                )
                if assisted:
                    item['basis'] += ' · Spotter or Chains'
        blocks.append(dict(rounds=rounds, items=[item]))
    minutes = (
        max(1, round((sum(schedule) * (20 + 4 * spec['reps'] + spec['rest']) - spec['rest']) / 60))
        if blocks
        else 0
    )
    payload = None
    if not spec['gym']:
        payload = daily_policy.server_plan({'title': title, 'blocks': send}, rules)
        report = service.need('validate_daily_lift_plan', dict(profile=key, date=day, plan=payload))
        if not report['ok']:
            raise ConstraintError(
                'I couldn’t validate that combination on Tonal. Try another exercise or duration.'
            )
        minutes = payload['durationSec'] // 60 if 'durationSec' in payload else report['estimatedMin']
    requested = spec.pop('requestedLength', None)
    if requested and blocks:
        lo, hi = requested
        tolerance = 2 if lo == hi else 0
        if not lo - tolerance <= minutes <= hi + tolerance:
            raise ConstraintError(
                'The closest I can fit with those exercises and set limits is %d minutes. Try changing the equipment, sets or focus.'
                % minutes
            )
    if blocks:
        spec['minutes'] = minutes
    gear = 'Tonal' if not spec['gym'] else ' + '.join(spec['items']).capitalize() or 'Bodyweight'
    if (
        spec['gym']
        and 'cap' in spec
        and set(spec['items']) & {'dumbbells', 'kettlebell', 'barbell', 'machines', 'cables'}
    ):
        gear += ' · max %g %s' % (spec['cap'], spec['unit'])
    if spec['gym'] and spec.get('totalCap') and 'max ' in gear:
        gear += ' combined'
    return dict(
        kind='gym' if spec['gym'] else 'tonal',
        title=title,
        status='rest' if not blocks else 'planned',
        equipment=gear,
        minutes=minutes,
        sets=sum(schedule),
        restSec=spec['rest'],
        blocks=blocks,
    ), payload
