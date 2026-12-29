"""Variety for planned workouts. Without it the planner offered the most recently done movements first
and the model copied the last workout of the same day type, so a push day was the previous push day again.

area() names the part of a muscle area a movement trains (upper chest, lower chest, lats, hips ...). shortlist()
turns everything the person can do into a short list for one date: the movements done in the last policy.repeat_days
rest, every part of the day offers a few others (rested longest and well known first), and a recent one comes back
only when its part has nothing else or too little is left. problems() holds the plan to it: a movement in one block
only, no part too often, and enough different parts.
"""
import collections
import datetime as dt
import json
import math

from . import dates, planner_notes, plans, setups

CHAT_REPEAT_DAYS = 14       # chat-made workouts: policy.repeat_days' default
PER_AREA = 3                # movements offered per part
PER_FINISHER = 8            # core finisher movements offered
STALE_DAYS, KNOWN_SETS = 42, 150        # rest and familiarity count no further than this
COVER = 0.6                 # share of the day's parts a plan trains
REGIONS_NO_SPLIT = 3        # chest, back, legs ...: fewest in a workout without a split day
CORE = ('Abs', 'Obliques')
# The regions of a split day, by the muscle groups the day has (a leg day's squats count as quads or glutes alike).
REGION = {'chest': 'Chest', 'shoulders': 'Shoulders', 'triceps': 'Triceps', 'back': 'Back', 'biceps': 'Biceps',
          'legs': 'Legs', 'core': 'Core', 'other': 'Other'}
LEGS = ('Quads', 'Hamstrings', 'Glutes', 'Calves')


def area(name, primary=None):
    """(region, part) of a movement, from its name; the primary muscle group decides what the name leaves open."""
    low = ' %s ' % (name or '').lower().replace('-', ' ')

    def has(*words):
        return any(w in low for w in words)
    if primary in CORE or has(' chop ', ' lift ', 'pallof', 'crunch', 'dead bug', 'bird dog', 'bridge with row'):
        if has('crunch'):
            return 'core', 'abs, crunch'
        if has('pallof', 'dead bug', 'bird dog', 'bridge', 'plank', 'star'):
            return 'core', 'core, bracing'
        return 'core', 'core, rotation'
    if has('calf'):
        return 'legs', 'calves'
    # Arms and legs at once: never the main movement of a part.
    if has('push pull', ' to press ', 'squat with row', 'lunge with single arm row', 'with triceps extension',
           'squat single arm chest press'):
        return 'other', 'several areas at once'
    if has('leg extension'):
        return 'legs', 'quads, leg extension'
    if has('hamstring curl', 'leg curl'):
        return 'legs', 'hamstrings, curl'
    if has('abduction', 'kickback') and not has('triceps'):
        return 'legs', 'glutes, isolated'
    if has('glute bridge', 'hip thrust'):
        return 'legs', 'glutes, hip thrust'
    if has('lateral lunge', 'curtsey', 'curtsy'):
        return 'legs', 'hips, side to side'
    if has('rdl', 'deadlift', 'pull through', 'hip hinge'):
        return 'legs', 'hamstrings, hinge'
    if has('lunge', 'split squat', 'step up'):
        return 'legs', 'quads and glutes, single leg'
    if has('squat'):
        return 'legs', 'quads and glutes, squat'
    if primary == 'Triceps' or has('triceps', 'skull crusher'):
        if has('overhead', 'skull crusher', 'lying'):
            return 'triceps', 'triceps, long head'
        return 'triceps', 'triceps, pressdown and press'
    if primary == 'Biceps' or has('curl'):
        if has('hammer', 'reverse grip'):
            return 'biceps', 'biceps and forearms, hammer or reverse curl'
        return 'biceps', 'biceps, curl'
    if has('reverse fly', 'face pull', 'y pull', 'rear delt'):
        return ('shoulders' if primary == 'Shoulders' else 'back'), 'rear shoulders and upper back'
    if has('incline'):
        return 'chest', 'upper chest'
    if has('pullover', 'straight arm'):
        return 'back', 'lats, straight arm'
    if has('pulldown', 'chinup', 'chin up', 'pullup', 'pull up'):
        return 'back', 'lats, pulldown'
    if has('upright row', 'lateral raise', 'shrug'):
        return 'shoulders', 'side shoulders and traps'
    if has(' row '):
        return 'back', 'middle back, row'
    if primary == 'Chest' or has('chest', 'bench press', 'fly'):
        if has('decline'):
            return 'chest', 'lower chest'
        return 'chest', 'chest, fly' if has('fly') else 'middle chest, press'
    if primary == 'Shoulders' or has('overhead press', 'front raise', 'shoulder press'):
        return 'shoulders', 'front shoulders, press or raise'
    if primary in LEGS:
        return 'legs', primary.lower()
    return 'other', (primary or 'other').lower()


def on(rules):
    return getattr(rules, 'settings', None) is not None and bool(getattr(rules, 'variety', False))


def recent(days_ago, rules):
    return days_ago is not None and days_ago <= rules.repeat_days


def score(days_ago, total_sets):
    """0 to 1: rested longest and best known first."""
    rest = STALE_DAYS if days_ago is None else max(0, min(days_ago, STALE_DAYS))
    known = min(1.0, math.log1p(max(0, total_sets or 0)) / math.log1p(KNOWN_SETS))
    return 0.5 * rest / STALE_DAYS + 0.5 * known


def rotation(options, stat_of, day, zone=None):
    """Chat-made workouts: `options` with the movements done in the last two weeks at the end (the ones done longest
    ago before the others), the rest best first (score). `stat_of(option)`: the companion's movement stats or None."""
    today = dt.date.fromisoformat(day)

    def rank(option):
        stat = stat_of(option) or {}
        last = dates.day_of(stat.get('lastPerformed'), zone) if stat.get('lastPerformed') else None
        ago = (today - last).days if last else None
        late = ago is not None and ago <= CHAT_REPEAT_DAYS
        return (late, -ago if late else 0, -round(score(ago, stat.get('totalSets')), 4), option[0])
    return sorted(options, key=rank)


def day_regions(day):
    if not day:
        return None
    groups = set(day['muscleGroups'])
    out = {key for key, group in REGION.items() if group in groups}
    if groups & set(LEGS):
        out.add('legs')
    if groups & set(CORE):
        out.add('core')
    return out


def _wanted(rules):
    """Movements a plan of this length needs when each is in one block only."""
    _per_set, low, _high = rules.set_budget()
    return min(rules.movements[1], max(rules.movements[0], int(math.ceil(low / float(rules.max_rounds)))))


def _least(rules):
    """Fewest movements to offer: what the plan needs, with room to choose within the block setup rule."""
    return max(rules.min_candidates, int(math.ceil(2 * _wanted(rules))))


def shortlist(candidates, rules, prefer=()):
    """(candidates, notes, brief lines). `candidates`: everything the person can do on the date
    (daily_policy.select_candidates); `prefer`: words the person asked for more of, which are offered even when done
    lately."""
    main = [c for c in candidates if not c.finisher]
    core = [c for c in candidates if c.finisher]
    for c in candidates:
        c.region, c.area = area(c.name, c.primary)
    regions = day_regions(rules.day)
    if regions:
        fits = [c for c in main if c.region in regions]
        if len(fits) >= _least(rules):
            main = fits

    def liked(c):
        return any(planner_notes.matches(t, c.name) for t in prefer)

    def rank(c):
        return (not liked(c), -round(score(c.days_ago, c.total_sets), 4), c.name)
    parts = collections.OrderedDict()
    for c in sorted(main, key=rank):
        parts.setdefault(c.area, []).append(c)
    rested = {part: min([c.days_ago for c in members if c.days_ago is not None] or [999])
              for part, members in parts.items()}
    chosen, late = [], []
    for members in parts.values():
        fresh = [c for c in members if liked(c) or not recent(c.days_ago, rules)]
        if fresh:
            chosen += fresh[:PER_AREA]
        else:
            late.append(max(members, key=lambda c: (c.days_ago, c.total_sets)))
    # A part with nothing else (calves, hamstring curls) skips a workout or two before its movement comes back,
    # unless its whole region would be missing.
    have = {c.region for c in chosen}
    back = [c for c in late if c.days_ago > rules.repeat_days // 2 or c.region not in have]
    chosen += back

    def key_of(c):
        return setups.key_of(c.setup, rules.block_setup) if setups.known(c.setup, rules.block_setup) else None
    if rules.block_setup in ('same', 'same_gear'):
        # A setup with too few movements for a block gets more of the same setup, when there are any.
        for key in list(dict.fromkeys(key_of(c) for c in chosen)):
            if key is None:
                continue
            more = [c for c in sorted(main, key=rank)
                    if c not in chosen and key_of(c) == key and not recent(c.days_ago, rules)]
            short = rules.min_items_per_block - sum(key_of(c) == key for c in chosen)
            chosen += more[:max(0, short)]
    least = _least(rules)
    if len(chosen) < least:
        left = [c for c in main if c not in chosen]
        left.sort(key=lambda c: (recent(c.days_ago, rules), -(c.days_ago if c.days_ago is not None else 9999), c.name))
        back += [c for c in left[:least - len(chosen)] if recent(c.days_ago, rules)]
        chosen += left[:least - len(chosen)]
    if len(chosen) > rules.max_candidates:
        # One movement of every part first, then the second of each, and so on.
        seen, order = collections.Counter(), []
        for c in chosen:
            order.append((seen[c.area], len(order), c))
            seen[c.area] += 1
        chosen = [c for _, _, c in sorted(order, key=lambda x: x[:2])[:rules.max_candidates]]
    benched = [c for c in main if recent(c.days_ago, rules) and c not in chosen]
    notes = []
    if benched:
        notes.append('variety: %d movements done in the last %d days rest (%s)' % (
            len(benched), rules.repeat_days, ', '.join(sorted(c.name for c in benched)[:12])))
    back = [c for c in back if c in chosen]
    if back:
        notes.append('variety: done lately but offered, since too few others are left: %s'
                     % ', '.join(sorted(c.name for c in back)))
    if core:
        fresh = sorted((c for c in core if not recent(c.days_ago, rules)), key=rank)
        core = (fresh + sorted((c for c in core if c not in fresh), key=rank))[:PER_FINISHER]
    present = {c.area for c in chosen}
    lines = ['', 'Days since each part was last trained (favour the ones that waited longest): '
             + ', '.join('%s %s' % (part, days if days < 999 else 'long ago')
                         for part, days in sorted(rested.items(), key=lambda kv: (-kv[1], kv[0])) if part in present)]
    return chosen + core, notes, lines


def limits(candidates, rules):
    """(parts offered, fewest parts in a plan, most movements of one part)."""
    parts = list(dict.fromkeys(c.area for c in candidates if not c.finisher and c.area))
    need = min(len(parts), rules.movements[0] + 2, _wanted(rules), max(1, int(math.ceil(COVER * len(parts)))))
    most = 2 if 2 * len(parts) >= 1.6 * _wanted(rules) else 3
    return parts, need, most + (getattr(rules, 'part_extra', None) or 0)


def prompt_rule(rules):
    if not on(rules):
        return ''
    return ('- Variety: build a new workout. Never copy a recent one. Each movement is in one block only. Every '
            'candidate names the part of the muscle area it trains: spread the workout over many different parts, '
            'at most two or three movements of the same part, and choose the parts that waited longest first.\n')


def problems(plan, candidates, rules):
    """[('variety', message)]. Not for the lighter version, which is cut from a checked plan."""
    if not on(rules) or getattr(rules, 'derived', False):
        return []
    by_id = {c.movement_id: c for c in candidates}
    if not any(c.area for c in candidates):
        return []
    blocks = collections.Counter(m for b in plan['blocks'] for m in {i['movementId'] for i in b['items']})
    out = []
    twice = sorted(by_id[m].name for m, n in blocks.items() if n > 1 and m in by_id)
    if twice:
        out.append('%s %s in more than one block; use each movement in one block only and put a different candidate in '
                   'the other block' % (', '.join(twice), 'is' if len(twice) == 1 else 'are'))
    used = [by_id[m] for m in blocks if m in by_id and not by_id[m].finisher]
    parts, need, most = limits(candidates, rules)
    count = collections.Counter(c.area for c in used)
    unused = [p for p in parts if p not in count]

    def examples(wanted):
        return '; '.join('%s: %s' % (p, ', '.join(c.name for c in candidates
                                                  if c.area == p and not c.finisher)) for p in wanted[:4])
    for part, n in count.items():
        if n > most:
            out.append('%d movements train the same part (%s); use at most %d of them%s' % (
                n, part, most, ' and take other parts instead (%s)' % examples(unused) if unused else ''))
    if len(count) < need:
        out.append('the plan trains %d different parts; train at least %d (not used yet: %s)'
                   % (len(count), need, examples(unused)))
    regions = collections.OrderedDict()
    for c in candidates:
        if not c.finisher and c.region != 'other':
            regions.setdefault(c.region, []).append(c)
    if rules.day:
        for region, members in regions.items():
            if not any(c.region == region for c in used):
                out.append('the plan has nothing for the %s; add for example %s'
                           % (region, ', '.join(c.name for c in members[:3])))
    elif len({c.region for c in used}) < min(REGIONS_NO_SPLIT, len(regions)):
        left = [region for region in regions if not any(c.region == region for c in used)]
        out.append('a workout without a split trains at least %d muscle areas; add something for the %s'
                   % (REGIONS_NO_SPLIT, ' or the '.join(left)))
    return [('variety', message) for message in out]


# ------------------------------------------------------------------------------------------------ mending a plan
MENDABLE = ('compounds_first', 'variety', 'duration', 'modes', 'movements', 'sets', 'per_movement', 'per_block', 'rest')


def mend(plan, candidates, rules, estimate):
    """A copy of the model's plan with what the rules ask for put right in code, or None when it cannot be. Local
    models stop well short of an hour once every movement is in one block only, and repairing by asking again ended
    in no plan at all in a third of the trial days. What the model chose stays, except a movement used twice, a third
    movement of one part and modes the trainer does not have; then the parts that are missing (and more, until the
    length can be reached) are added from the candidates, best first. Block rounds are left to fit_length; the
    caller checks the result with every rule. `estimate(plan)`: minutes."""
    if not on(rules) or not plan.get('blocks'):
        return None
    plan = json.loads(json.dumps(plan))
    by_id = {c.movement_id: c for c in candidates}
    if any(i['movementId'] not in by_id for b in plan['blocks'] for i in b['items']):
        return None
    main = [c for c in candidates if not c.finisher]
    parts, need, most = limits(candidates, rules)
    if any(c.area is None for c in main):
        return None
    tied = rules.block_setup in ('same', 'same_gear')

    def key_of(c):
        if not tied:
            return 'any'
        return setups.key_of(c.setup, rules.block_setup) if setups.known(c.setup, rules.block_setup) else c.movement_id
    groups = collections.defaultdict(list)
    for c in main:
        groups[key_of(c)].append(c)

    def is_core(block):
        return bool(block['items']) and all(by_id[i['movementId']].finisher for i in block['items'])
    warm = max(2, min(rules.min_rounds + 1, rules.max_rounds))       # daily_policy.warm_up_rounds
    used, count, blocks, drops = set(), collections.Counter(), [], 0
    for block in plan['blocks']:
        kept = []
        for item in block['items']:
            c = by_id[item['movementId']]
            if c.movement_id in used or (not c.finisher and count[c.area] >= most):
                continue
            used.add(c.movement_id)
            count[c.area] += not c.finisher
            for mode in ('eccentric', 'chains', 'spotter'):
                if item.get(mode) is True and plans.DISABLED_NAMES[mode] in c.disabled:
                    item[mode] = False
            if item.get('eccentric') is True and item.get('chains') is True:
                item['chains'] = False
            last = item.get('lastSet')
            if last in plans.LAST_SETS and plans.DISABLED_NAMES[last] in c.disabled:
                item['lastSet'] = 'none'
            drops += item.get('lastSet') == 'dropSet'
            if item.get('lastSet') == 'dropSet' and drops > rules.max_drop_sets:
                item['lastSet'] = 'none' if plans.DISABLED_NAMES['burnout'] in c.disabled else 'burnout'
            kept.append(item)
        if kept:
            if any(i.get('warmUpSet') is True for i in kept) and not all(
                    by_id[i['movementId']].finisher for i in kept):
                block = dict(block, rounds=max(block['rounds'], warm))
            blocks.append(dict(block, items=kept))
    plan['blocks'] = blocks

    def total(core=False):
        return sum(len(b['items']) for b in plan['blocks'] if core or not is_core(b))

    def at(rounds):
        trial = json.loads(json.dumps(plan))
        for b in trial['blocks']:
            if not is_core(b):
                b['rounds'] = max(rounds, warm) if any(i.get('warmUpSet') is True for i in b['items']) else rounds
        return estimate(trial)

    def item_for(c, block, lead):
        resting = sum(1 for i in block['items'] if i.get('restSec'))
        rest = rules.rest_s[1] if resting < getattr(rules, 'rests_per_block', plans.ITEMS[1]) else 0
        reps = rules.typical_reps or rules.reps
        item = {'movementId': c.movement_id, 'reps': int(round(sum(reps) / 2.0)), 'restSec': rest}
        if rules.modes:
            item.update(warmUpSet=bool(lead), lastSet='none', eccentric=False, chains=False, spotter=False)
        return item

    def put(c, block, lead=False):
        block['items'].append(item_for(c, block, lead))
        used.add(c.movement_id)
        count[c.area] += 1

    def wanted(c):
        """Order of adding: a region the plan lacks, then a part it lacks, then the part used least; best first."""
        regions = {by_id[m].region for m in used if not by_id[m].finisher}
        return (c.region in regions, count[c.area] > 0, c.region == 'other', count[c.area],
                -score(c.days_ago, c.total_sets), c.name)

    def open_ones():
        return sorted((c for c in main if c.movement_id not in used and count[c.area] < most), key=wanted)

    def fewest(key):
        return min(rules.min_items_per_block, len(groups[key]))

    def new_block(c):
        key = key_of(c)
        mates = [x for x in open_ones() if x is not c and key_of(x) == key
                 and (x.area != c.area or count[c.area] + 2 <= most)]
        size = fewest(key)
        if 1 + len(mates) < size or total(True) + size > rules.movements[1] or len(plan['blocks']) >= rules.blocks[1]:
            return False
        block = {'rounds': warm if rules.modes else rules.min_rounds, 'restSec': rules.rest_s[0], 'items': []}
        put(c, block, lead=True)
        for x in mates[:size - 1]:
            put(x, block)
        spots = [n for n, b in enumerate(plan['blocks']) if not is_core(b)]
        gear = [n for n in spots if by_id[plan['blocks'][n]['items'][0]['movementId']].setup.get('accessory')
                == c.setup.get('accessory')]
        plan['blocks'].insert((gear or spots or [-1])[-1] + 1, block)
        return True

    def add_one(choices):
        for c in choices:
            homes = [b for b in plan['blocks'] if not is_core(b) and len(b['items']) < rules.max_items_per_block
                     and key_of(by_id[b['items'][0]['movementId']]) == key_of(c)]
            if homes and total(True) < rules.movements[1]:
                put(c, min(homes, key=lambda b: len(b['items'])))
                return True
            if new_block(c):
                return True
        return False
    def swap(choices):
        """A movement of a part the plan has twice makes room for one of `choices` from the same setup."""
        for c in choices:
            for block in reversed(plan['blocks']):
                if is_core(block) or key_of(by_id[block['items'][0]['movementId']]) != key_of(c):
                    continue
                for n in range(len(block['items']) - 1, -1, -1):
                    old = by_id[block['items'][n]['movementId']]
                    if count[old.area] < 2:
                        continue
                    new = dict(block['items'][n], movementId=c.movement_id)
                    if rules.modes:
                        new.update(lastSet='none', eccentric=False, chains=False, spotter=False)
                    block['items'][n] = new
                    used.discard(old.movement_id)
                    used.add(c.movement_id)
                    count[old.area] -= 1
                    count[c.area] += 1
                    return True
        return False
    # Blocks left with fewer movements than a block needs: a mate from the same setup, or the block goes.
    for block in list(plan['blocks']):
        if is_core(block):
            continue
        key = key_of(by_id[block['items'][0]['movementId']])
        while len(block['items']) < fewest(key):
            mates = [c for c in open_ones() if key_of(c) == key]
            if not mates:
                plan['blocks'].remove(block)
                for i in block['items']:
                    used.discard(i['movementId'])
                    count[by_id[i['movementId']].area] -= 1
                break
            put(mates[0], block)
    # Too many movements for the length: the part used most gives one up, later ones first.
    while plan['blocks'] and (total(True) > rules.movements[1] or at(rules.min_rounds) > rules.duration_min[1]):
        spare = [(count[by_id[i['movementId']].area], n, k) for n, b in enumerate(plan['blocks'])
                 for k, i in enumerate(b['items']) if not is_core(b) and k > 0
                 and len(b['items']) > fewest(key_of(by_id[b['items'][0]['movementId']]))]
        cores = [n for n, b in enumerate(plan['blocks']) if is_core(b)]
        if spare:
            _, n, k = max(spare)
            gone = [plan['blocks'][n]['items'].pop(k)]
        elif cores:
            gone = plan['blocks'].pop(cores[-1])['items']
        elif len(plan['blocks']) > 1:
            gone = plan['blocks'].pop()['items']
        else:
            break
        for i in gone:
            used.discard(i['movementId'])
            count[by_id[i['movementId']].area] -= not by_id[i['movementId']].finisher

    def fits():
        return at(rules.min_rounds) <= rules.duration_min[1]

    def add_fitting(choices):
        before = json.dumps(plan), set(used), collections.Counter(count)
        for c in choices:
            if add_one([c]):
                # A warm-up set holds its block at the most rounds; later blocks do without one when time is short.
                for block in reversed(plan['blocks'][1:]):
                    if fits():
                        break
                    for item in block['items']:
                        if item.get('warmUpSet'):
                            item['warmUpSet'] = False
                if fits():
                    return True
                plan.clear()
                plan.update(json.loads(before[0]))
                used.clear()
                used.update(before[1])
                count.clear()
                count.update(before[2])
        return False
    middle = sum(rules.duration_min) / 2.0

    def lacking():
        regions = {by_id[m].region for m in used if not by_id[m].finisher}
        every = {c.region for c in main if c.region != 'other'}
        if len([p for p in parts if count[p]]) < need:
            return {p for p in parts if count[p] == 0}
        if not rules.day and len(regions) >= min(REGIONS_NO_SPLIT, len(every)):
            return set()
        return {c.area for c in main if c.region in every - regions}
    for _ in range(2 * rules.movements[1]):
        missing = lacking()
        lacks = [c for c in open_ones() if c.area in missing]
        if missing and (add_fitting(lacks) or swap(lacks)):
            continue
        if at(rules.max_rounds) >= middle or not add_fitting(open_ones()):
            break
    if rules.compounds_first and plan['blocks'] and not any(
            by_id[i['movementId']].compound for i in plan['blocks'][0]['items']):
        n = next((n for n, b in enumerate(plan['blocks']) if not is_core(b)
                  and any(by_id[i['movementId']].compound for i in b['items'])), 0)
        plan['blocks'].insert(0, plan['blocks'].pop(n))
    return plan if plan['blocks'] else None
