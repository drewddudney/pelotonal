"""Daily Lift plans: the only thing a model may write. Everything is checked here before anything is sent, with the
same rules the companion API applies, so most problems are caught without a network round trip.

A plan:
  title        one line of plain text, at most 60 characters
  description  optional, at most 300 characters, no links
  blocks       1 to 8 blocks, each {rounds 1-5 (default 1), restSec 0-180 (default 30), items 1-12}
  items        {movementId from the catalog, reps 1-30 or seconds 10-120 (exactly one), restSec 0-180 (default:
               the block's restSec)}
At most 60 working sets in all (rounds times items, summed over the blocks).

Never allowed: any weight, load or percentage field, and every training mode or flag (eccentric, chains, burnout,
spotter, drop sets, warm-up, progressive, calibration) under any other name. The trainer keeps choosing loads with its
own starting-weight rule.

With a companion API that lists "modes" in /v1/status dailyLiftFeatures (2.2 or newer, on trainer backend v125),
items may also carry the trainer's own modes, the way its programs use them: warmUpSet (the movement's first round is
a warm-up set; the trainer takes 60 percent of the working weight; needs rounds >= 2), lastSet ("burnout" or
"dropSet" on the movement's last set), eccentric or chains (every set; not both) and spotter (every set but a
burnout or drop set). A mode the catalog disables for a movement (disabledModes) is refused. With "durationSec" in
the features a plan may say how long the trainer shows it (durationSec, from the builder estimate up to the same at
SLOWEST_SET_SECONDS per set). Every movement must be a catalog movement that is not a placeholder, used on the machine, with rep counting
(always; a timed item is a timed set of such a movement). With the default policy (familiar movements only) it must
also have a recorded weight for the profile, so a starting weight exists for every set; turning that policy off drops
only the recorded-weight rule.

Text is plain: no control, invisible (format), surrogate or line/paragraph-separator characters (the description may
hold line breaks and tabs), no web addresses, and no "scheme:" links (javascript:, data:, mailto:, tel: ...).

The duration estimate is the companion builder's formula: each working set costs a fixed setup time plus a fixed
time per rep (or the set's seconds), and each rest counts except the rest after the very last movement.
"""
import re
import unicodedata

from .units import number

TITLE_MAX = 60
DESCRIPTION_MAX = 300
BLOCKS = (1, 8)
ROUNDS = (1, 5)
ITEMS = (1, 12)
REST = (0, 180)
REPS = (1, 30)
SECONDS = (10, 120)
MAX_WORKING_SETS = 60
DEFAULT_ROUNDS = 1
DEFAULT_REST = 30
SETUP_SECONDS = 20
SECONDS_PER_REP = 4
LONG_PLAN_MINUTES = 90
# Plan features a companion API may take (its /v1/status dailyLiftFeatures; companion 2.2 or newer).
FEATURES = ('modes', 'durationSec')
MODE_KEYS = ('warmUpSet', 'lastSet', 'eccentric', 'chains', 'spotter')
LAST_SETS = ('burnout', 'dropSet')
# The catalog's disabledModes name of each mode a plan can set.
DISABLED_NAMES = {'eccentric': 'eccentric', 'chains': 'chains', 'spotter': 'spotter', 'burnout': 'burnout',
                  'dropSet': 'dropSets'}
MODE_WORDS = {'eccentric': 'eccentric', 'chains': 'chains', 'spotter': 'spotter', 'burnout': 'burnout',
              'dropSet': 'drop set'}
WARM_UP_PERCENT = 60            # what the builder gives a warm-up set (the trainer's own programs use 60)
SLOWEST_SET_SECONDS = 240       # durationSec may assume at most this many seconds per set besides its reps
DURATION_SLACK = 60
MAX_ERRORS = 20

TOP_KEYS = ('title', 'description', 'blocks')
BLOCK_KEYS = ('rounds', 'restSec', 'items')
ITEM_KEYS = ('movementId', 'reps', 'seconds', 'restSec')
MOVEMENT_ID = re.compile(r'^[A-Za-z0-9_-]{1,128}$')
PLACEHOLDER_PREFIX = '00000000-0000-0000-0000-'
LINK = re.compile(r'(?i)(?:[a-z][a-z0-9+.-]*://|www\.|\b[a-z0-9-]+\.(?:com|net|org|io|app|dev|ts\.net)\b)')
# "scheme:" links without "//"; only when the colon is followed by something other than a space, so prose such as
# "Training data: three sessions" still passes. The companion API applies the same rule.
SCHEME = re.compile(r'(?i)\b(?:javascript|vbscript|data|mailto|tel|sms|file|ftp|blob|intent|https?|wss?):(?=\S)')
BAD_TEXT_CATEGORIES = ('Cc', 'Cf', 'Cs', 'Zl', 'Zp')     # control, format, surrogate, line and paragraph separators
LOAD_WORDS = ('weight', 'load', 'resist', 'percent', 'eccentric', 'chain', 'burnout', 'spotter', 'dropset',
              'warmup', 'progressive', 'calibrat', 'flex', 'isometric', 'isokinetic')
LOAD_KEYS = {'lb', 'lbs', 'kg', 'kgs', 'pounds', 'mode', 'modes', 'pct'}

PLAN_SCHEMA = {
    'type': 'object',
    'additionalProperties': False,
    'required': ['title', 'blocks'],
    'description': 'A workout plan. It never contains weights or training modes; the trainer picks loads itself.',
    'properties': {
        'title': {'type': 'string', 'minLength': 1, 'maxLength': TITLE_MAX,
                  'description': 'One line, at most %d characters.' % TITLE_MAX},
        'description': {'type': 'string', 'maxLength': DESCRIPTION_MAX,
                        'description': 'Optional, at most %d characters, no links.' % DESCRIPTION_MAX},
        'durationSec': {'type': 'integer', 'minimum': 0, 'maximum': 6 * 3600, 'description': (
            'Companion 2.2+ (planFeatures "durationSec"): the length the trainer shows, in seconds, from the '
            'builder estimate up to the same at %d s per set.' % SLOWEST_SET_SECONDS)},
        'blocks': {
            'type': 'array', 'minItems': BLOCKS[0], 'maxItems': BLOCKS[1],
            'description': 'Blocks run in order; within a block the items repeat for the given rounds.',
            'items': {
                'type': 'object',
                'additionalProperties': False,
                'required': ['items'],
                'properties': {
                    'rounds': {'type': 'integer', 'minimum': ROUNDS[0], 'maximum': ROUNDS[1],
                               'description': 'How many times the items repeat (default %d).' % DEFAULT_ROUNDS},
                    'restSec': {'type': 'integer', 'minimum': REST[0], 'maximum': REST[1],
                                'description': 'Rest after each item, in seconds (default %d).' % DEFAULT_REST},
                    'items': {
                        'type': 'array', 'minItems': ITEMS[0], 'maxItems': ITEMS[1],
                        'items': {
                            'type': 'object',
                            'additionalProperties': False,
                            'required': ['movementId'],
                            'properties': {
                                'movementId': {'type': 'string', 'pattern': MOVEMENT_ID.pattern,
                                               'description': 'A movementId from find_movements.'},
                                'reps': {'type': 'integer', 'minimum': REPS[0], 'maximum': REPS[1],
                                         'description': 'Reps per set. Give reps or seconds, not both.'},
                                'seconds': {'type': 'integer', 'minimum': SECONDS[0], 'maximum': SECONDS[1],
                                            'description': 'Timed set length. Give reps or seconds, not both.'},
                                'restSec': {'type': 'integer', 'minimum': REST[0], 'maximum': REST[1],
                                            'description': "Rest after this item (default: the block's restSec)."},
                                'warmUpSet': {'type': 'boolean', 'description': (
                                    'Companion 2.2+ (planFeatures "modes"): the first round of this movement is a '
                                    'lighter warm-up set (60 percent of the working weight). Needs rounds >= 2.')},
                                'lastSet': {'type': ['string', 'null'], 'enum': list(LAST_SETS) + [None],
                                            'description': ('Companion 2.2+: "burnout" (to failure) or "dropSet" '
                                                            '(the weight drops when reps slow) on the last set.')},
                                'eccentric': {'type': 'boolean', 'description': (
                                    'Companion 2.2+: heavier while lowering, on every set. Not with chains.')},
                                'chains': {'type': 'boolean', 'description': (
                                    'Companion 2.2+: heavier toward the end of each rep, on every set. Not with '
                                    'eccentric.')},
                                'spotter': {'type': 'boolean', 'description': (
                                    'Companion 2.2+: the trainer lightens the weight when a rep stalls (every set '
                                    'but a burnout or drop set).')},
                            },
                        },
                    },
                },
            },
        },
    },
}


def _bad_text(text, multiline):
    """True when the text holds control, invisible formatting or line/paragraph-separator characters (newline and
    tab only if multiline)."""
    for ch in text:
        if multiline and ch in '\n\t':
            continue
        if unicodedata.category(ch) in BAD_TEXT_CATEGORIES:
            return True
    return False


def has_link(text):
    """True when the text holds a web address or a "scheme:" link."""
    return bool(LINK.search(text) or SCHEME.search(text))


def _is_load_key(key):
    flat = re.sub(r'[^a-z]', '', str(key).lower())
    return flat in LOAD_KEYS or any(word in flat for word in LOAD_WORDS)


def is_load_key(key):
    """True when a field name looks like a weight, load, percentage or training mode."""
    return _is_load_key(key)


def _keys(obj, allowed, where, errors, later=()):
    for key in obj:
        if key in allowed:
            continue
        shown = str(key)[:40]
        if key in later:
            errors.append('%s: "%s" needs a companion API that takes it in Daily Lift plans (companion 2.2 or newer '
                          'on trainer backend v125); remove it' % (where, shown))
            continue
        if _is_load_key(key):
            errors.append('%s: "%s" is not allowed; plans never set weights or training modes (the trainer picks '
                          'loads itself)' % (where, shown))
        else:
            errors.append('%s: unknown field "%s" (allowed: %s)' % (where, shown, ', '.join(allowed)))


def _whole(value, bounds, what, errors):
    low, high = bounds
    if isinstance(value, float) and value.is_integer():
        value = int(value)
    if isinstance(value, bool) or not isinstance(value, int) or not low <= value <= high:
        errors.append('%s must be a whole number from %d to %d' % (what, low, high))
        return None
    return value


def movement_name(movement, movement_id):
    name = movement.get('name') if isinstance(movement, dict) else None
    return name if isinstance(name, str) and name.strip() else 'movement %s' % movement_id


def is_familiar(stat):
    """Done before by this profile with a recorded weight (sets done and an estimated one-rep max above zero)."""
    if not isinstance(stat, dict) or (number(stat.get('totalSets')) or 0) < 1:
        return False
    return any((number(stat.get(key)) or 0) > 0 for key in ('best1RMLb', 'latest1RMLb'))


def is_generic(movement_id, movement):
    return movement_id.startswith(PLACEHOLDER_PREFIX) or (isinstance(movement, dict) and
                                                          movement.get('generic') is True)


def movement_problem(movement_id, movement, stat, familiar_only, history_known=True):
    """Why a plan may not use this movement for this profile (a short reason), or None when it may."""
    if movement is None:
        return 'is not in the movement catalog (use find_movements)'
    if is_generic(movement_id, movement):
        return 'is a placeholder, not an exercise'
    if movement.get('onMachine') is not True or movement.get('countReps') is not True:
        return 'cannot be planned: only on-machine movements with rep counting can be'
    if not familiar_only:
        return None
    if history_known and not is_familiar(stat):
        return 'has no recorded weight for this profile yet; pick one from find_movements with doneByProfile=true'
    return None


def estimate_seconds(plan, setup=SETUP_SECONDS, per_rep=SECONDS_PER_REP):
    """Seconds the plan takes: per set `setup` plus `per_rep` per rep (or the set's seconds), plus every rest but
    the one after the very last set. The defaults are the companion builder's own formula."""
    total = 0
    blocks = plan['blocks']
    for b, block in enumerate(blocks):
        items = block['items']
        for r in range(block['rounds']):
            for i, item in enumerate(items):
                total += setup + (item['reps'] * per_rep if item.get('reps') else item['seconds'])
                last = b == len(blocks) - 1 and r == block['rounds'] - 1 and i == len(items) - 1
                if item['restSec'] and not last:
                    total += item['restSec']
    return total


def _minute(seconds):
    return int(round(seconds / 60.0)) * 60


def plan_disabled(movement):
    """Catalog names (DISABLED_NAMES values) of the modes a plan may not give this catalog movement: its
    disabledModes, and with companion 2.2's planModes (what trainer backend v125 takes: on the machine, standard
    resistance, the disable key present and false) every mode that list leaves out."""
    movement = movement if isinstance(movement, dict) else {}
    listed = movement.get('disabledModes')
    out = {m for m in listed if m in DISABLED_NAMES.values()} if isinstance(listed, list) else set()
    allowed = movement.get('planModes')
    if isinstance(allowed, list):
        out.update(DISABLED_NAMES[mode] for mode in DISABLED_NAMES if mode not in allowed)
    return out


def item_modes(item, rounds, movement, at, errors):
    """The item's mode fields, checked: {key: value} of the ones that are set (warmUpSet/eccentric/chains/spotter
    true, lastSet "burnout" or "dropSet"). "none" for lastSet means null."""
    out = {}
    for key in ('warmUpSet', 'eccentric', 'chains', 'spotter'):
        value = item.get(key, False)
        if not isinstance(value, bool):
            errors.append('%s %s must be true or false' % (at, key))
        elif value:
            out[key] = True
    last = item.get('lastSet')
    if last is not None and last != 'none':
        if last not in LAST_SETS:
            errors.append('%s lastSet must be "burnout", "dropSet" or null' % at)
        else:
            out['lastSet'] = last
    if out.get('warmUpSet') and isinstance(rounds, int) and rounds < 2:
        errors.append('%s: a warm-up set needs at least 2 rounds in its block (the warm-up is round 1)' % at)
    if out.get('eccentric') and out.get('chains'):
        errors.append('%s: eccentric and chains cannot both be on one movement' % at)
    disabled = plan_disabled(movement)
    for mode in [k for k in ('eccentric', 'chains', 'spotter') if out.get(k)] + [out.get('lastSet')]:
        if mode and DISABLED_NAMES[mode] in disabled:
            errors.append('%s: %s has no %s on the trainer' % (at, movement_name(movement, item.get('movementId')),
                                                              MODE_WORDS[mode]))
    return out


def check_plan(raw, catalog, history=None, familiar_only=True, features=()):
    """Check a plan against the plan rules, the movement catalog ({id: movement}) and, when familiar_only, the
    profile's movement statistics ({id: stat}; None when they could not be read). Returns a report dict:
    {ok, errors, warnings, plan (normalised, or None), estimatedSec, workingSets, warmUpSets, blockCount,
    movements}. `features`: what the companion API takes (FEATURES); without "modes" the mode fields are refused,
    without "durationSec" a durationSec is."""
    features = frozenset(f for f in (features or ()) if f in FEATURES)
    top_keys = TOP_KEYS + (('durationSec',) if 'durationSec' in features else ())
    item_keys = ITEM_KEYS + (MODE_KEYS if 'modes' in features else ())
    warm_ups = 0
    errors, warnings = [], []
    movements, seen = [], set()
    working = 0
    clean_blocks = []
    clean_title, clean_description = None, ''
    if not isinstance(raw, dict):
        errors.append('the plan must be an object with a title and blocks')
        raw = {}
    _keys(raw, top_keys, 'the plan', errors, () if 'durationSec' in features else ('durationSec',))

    title = raw.get('title')
    if not isinstance(title, str) or not title.strip():
        errors.append('title is required: one line, at most %d characters' % TITLE_MAX)
    else:
        clean_title = title.strip()
        if len(clean_title) > TITLE_MAX:
            errors.append('title has %d characters; the limit is %d' % (len(clean_title), TITLE_MAX))
        if _bad_text(clean_title, multiline=False):
            errors.append('title must be one line of plain text')
        if has_link(clean_title):
            errors.append('title must not contain links or web addresses')
    description = raw.get('description')
    if description is not None:
        if not isinstance(description, str):
            errors.append('description must be text')
        else:
            clean_description = description.replace('\r\n', '\n').replace('\r', '\n').strip()
            if len(clean_description) > DESCRIPTION_MAX:
                errors.append('description has %d characters; the limit is %d'
                              % (len(clean_description), DESCRIPTION_MAX))
            if _bad_text(clean_description, multiline=True):
                errors.append('description must be plain text')
            if has_link(clean_description):
                errors.append('description must not contain links or web addresses')

    if familiar_only and history is None:
        errors.append("this profile's movement history could not be read, so movements cannot be checked")
    blocks = raw.get('blocks')
    if not isinstance(blocks, list) or not BLOCKS[0] <= len(blocks) <= BLOCKS[1]:
        errors.append('blocks must be a list of %d to %d blocks' % BLOCKS)
        blocks = blocks if isinstance(blocks, list) else []
    for b, block in enumerate(blocks, 1):
        where = 'block %d' % b
        if not isinstance(block, dict):
            errors.append('%s must be an object with items (and optionally rounds and restSec)' % where)
            continue
        _keys(block, BLOCK_KEYS, where, errors)
        rounds = _whole(block.get('rounds', DEFAULT_ROUNDS), ROUNDS, where + ' rounds', errors)
        rest = _whole(block.get('restSec', DEFAULT_REST), REST, where + ' restSec', errors)
        items = block.get('items')
        if not isinstance(items, list) or not ITEMS[0] <= len(items) <= ITEMS[1]:
            errors.append('%s needs a list of %d to %d items' % ((where,) + ITEMS))
            items = items if isinstance(items, list) else []
        clean_items = []
        for i, item in enumerate(items, 1):
            at = '%s item %d' % (where, i)
            if not isinstance(item, dict):
                errors.append('%s must be an object with movementId and reps or seconds' % at)
                continue
            _keys(item, item_keys, at, errors, () if 'modes' in features else MODE_KEYS)
            movement_id = item.get('movementId')
            movement = None
            if not isinstance(movement_id, str) or not MOVEMENT_ID.match(movement_id):
                errors.append('%s needs a movementId from find_movements' % at)
            else:
                movement = catalog.get(movement_id)
                problem = movement_problem(movement_id, movement, (history or {}).get(movement_id), familiar_only,
                                           history_known=history is not None)
                if problem:
                    shown = movement_name(movement, movement_id) if movement is not None else movement_id
                    errors.append('%s: %s %s' % (at, shown, problem))
                    if movement is not None and is_generic(movement_id, movement):
                        movement = None
            reps, seconds = item.get('reps'), item.get('seconds')
            if (reps is None) == (seconds is None):
                errors.append('%s needs exactly one of reps (%d-%d) or seconds (%d-%d)' % ((at,) + REPS + SECONDS))
                reps = seconds = None
            elif reps is not None:
                reps = _whole(reps, REPS, at + ' reps', errors)
            else:
                seconds = _whole(seconds, SECONDS, at + ' seconds', errors)
            item_rest = _whole(item.get('restSec', rest if rest is not None else DEFAULT_REST), REST,
                               at + ' restSec', errors)
            if movement is not None:
                name = movement_name(movement, movement_id)
                if movement_id not in seen:
                    seen.add(movement_id)
                    familiar = is_familiar(history.get(movement_id)) if history is not None else None
                    movements.append({'movementId': movement_id, 'name': name, 'familiar': familiar})
            entry = {'movementId': movement_id}
            if reps is not None:
                entry['reps'] = reps
            if seconds is not None:
                entry['seconds'] = seconds
            entry['restSec'] = item_rest
            if 'modes' in features:
                modes = item_modes(item, rounds, movement, at, errors)
                entry.update(modes)
                warm_ups += 1 if modes.get('warmUpSet') else 0
            clean_items.append(entry)
        if rounds:
            working += rounds * len(items)
        clean_blocks.append({'rounds': rounds, 'restSec': rest, 'items': clean_items})
    if working > MAX_WORKING_SETS:
        errors.append('the plan has %d working sets (rounds x items); the limit is %d' % (working, MAX_WORKING_SETS))

    plan, estimated = None, None
    if not errors:
        plan = {'title': clean_title}
        if clean_description:
            plan['description'] = clean_description
        plan['blocks'] = clean_blocks
        estimated = estimate_seconds(plan)
        if 'durationSec' in raw and 'durationSec' in features:
            shown = raw.get('durationSec')
            low = max(60, _minute(estimated) - DURATION_SLACK)
            high = _minute(estimate_seconds(plan, setup=SLOWEST_SET_SECONDS)) + DURATION_SLACK
            if isinstance(shown, bool) or not isinstance(shown, int) or not low <= shown <= high:
                errors.append('durationSec must be a whole number of seconds from %d to %d for this plan (the '
                              'builder estimate up to %d s per set)' % (low, high, SLOWEST_SET_SECONDS))
                plan = None
            else:
                plan['durationSec'] = _minute(shown)
        if estimated > LONG_PLAN_MINUTES * 60:
            warnings.append('this plan takes about %d minutes' % round(estimated / 60.0))
    if len(errors) > MAX_ERRORS:
        errors = errors[:MAX_ERRORS] + ['(more problems not shown)']
    return {'ok': not errors, 'errors': errors, 'warnings': warnings, 'plan': plan, 'estimatedSec': estimated,
            'workingSets': working, 'warmUpSets': warm_ups, 'blockCount': len(blocks), 'movements': movements}
