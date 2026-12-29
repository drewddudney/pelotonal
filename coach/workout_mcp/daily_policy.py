"""What the Daily Lift runner tells the model, and the deterministic rules a model plan must pass.

- Candidates: movements the profile has done before with a recorded weight, on the machine and rep-counted (so the
  trainer has a starting weight and counts reps), most recent first, within `candidate_days`.
- The plan schema given to the model (response_format json_schema): only candidate movement ids (an enum), reps
  within the policy, no weight or mode fields at all. Every field is required, so strict servers accept it too.
- The brief: a compact, deterministic summary of recent training built from read-only tool results.
- policy_problems(): the runner's own checks on a parsed plan (schema, set and movement counts, estimated length,
  text rules). The MCP server's validate_daily_lift_plan tool checks again before anything is saved.

With Daily Lift settings (companion API 2.1 or newer; PlanRules.from_settings) the plan also follows the profile's
goal (a goal profile from the runner settings: reps, rest, movements per block, rounds, movement count, sets), its
length, its block setup rule and, with a split, the next day of the rotation:
- candidates are only movements whose first (primary) muscle group belongs to that day; on muscle and endurance days
  (goal profile core_finisher) movements whose primary group is Abs or Obliques may also come as a "core finisher":
  one last block of at most 2 of them and at most 6 sets. Short core work can so end any split day without counting
  as a core day (the companion's next-day rule leaves core sets out unless the rotation has a core day);
- the brief lists the candidates grouped by setup (gear, arm height, arm angle) and the plan schema gives the model
  one block shape per setup group (anyOf), so a block can only hold movements of one group;
- policy_problems() checks the same rules with precise messages (which block, which movements, which setups).
Without settings everything works as before (PlanRules.from_policy).

The prompts name no product, person or catalog content; everything specific is read at run time.
"""
import collections
import copy
import datetime as dt
import hashlib
import json
import math
import re
import unicodedata

from . import planner_notes, plans, setups, variety
from .schema import validate
from .units import number

# Tools the model may call during the read-only step. The write tools are never offered to the model.
MODEL_TOOLS = ('get_training_overview', 'list_workouts', 'get_workout', 'get_movement_history', 'find_movements',
               'get_readiness')
WRITE_TOOLS = ('create_daily_lift', 'clear_daily_lift')
MAX_ANSWER_CHARS = 64 * 1024
_THINK = re.compile(r'<think>.*?</think>', re.S | re.I)
_FENCE = re.compile(r'^```[A-Za-z]*\s*(.*?)\s*```$', re.S)

SYSTEM_TOOLS = (
    'You help plan one strength workout for one person on a home cable strength trainer whose motors set the '
    'resistance. Right now you only read: you may call the read-only tools to look up details, for example the sets '
    'of a recent workout or the history of a movement. Then reply with a short note (at most 120 words) on what '
    'today\'s session should focus on and why. The session must differ from the recent ones: name what they left '
    'out, not what to repeat. Do not write the plan yet.')

SYSTEM_PLAN = (
    'You plan one strength workout ("Daily Lift") for one person on a home cable strength trainer whose motors set the '
    'resistance. Answer with one JSON object that matches the schema, and nothing else.\n'
    'Rules:\n'
    '- Use only movementId values from the candidate list. Each one has been done before, so the trainer knows a '
    'starting weight for it.\n'
    '{load_rule}'
    '- A block repeats its items `rounds` times. Each item is one set of `reps` repetitions of one movement; its '
    '`restSec` is the rest after that set (a block\'s `restSec` is only the default for its items).\n'
    '- Time: every set takes {setup} seconds besides its reps (getting to it, setting up and the breather '
    'before it) plus {per_rep} seconds per rep, plus the rest after it (the rest after the very last set does '
    'not count). The whole workout must take {dmin} to {dmax} minutes.\n'
    '- At most {max_sets} working sets in all (rounds x items, summed over the blocks); {mmin} to {mmax} different '
    'movements; at most {per_move} sets of any one movement; {bmin} to {bmax} blocks of at most {items} items; at most '
    '{rounds} rounds per block; reps {rmin} to {rmax}; rest {smin} to {smax} seconds.\n'
    '{rest_rule}{mode_rule}'
    '- Balance the week: favour muscle groups that have rested longest and have high readiness; go easy on groups '
    'trained in the last two days or with low readiness.\n'
    '- title: one line naming the focus, at most {title} characters, no dates or names. description: one or two plain '
    'sentences, at most {desc} characters, no links.')

SYSTEM_PLAN_SETTINGS = (
    'You plan one strength workout ("Daily Lift") for one person on a home cable strength trainer whose motors set the '
    'resistance. Answer with one JSON object that matches the schema, and nothing else.\n'
    'Rules:\n'
    '- Use only movementId values from the candidate list. Each one has been done before, so the trainer knows a '
    'starting weight for it.\n'
    '{load_rule}'
    '- A block repeats its items `rounds` times. Each item is one set of `reps` repetitions of one movement; its '
    '`restSec` is the rest after that set (a block\'s `restSec` is only the default for its items).\n'
    '- Goal: {goal} ({goal_words}): reps {rmin} to {rmax}, mostly {tmin} to {tmax}; rest {smin} to {smax} seconds '
    'after each set; {imin} to {imax} movements per block; {romin} to {romax} rounds per block; {mmin} to {mmax} '
    'different movements.{compounds}\n'
    '{rest_rule}{mode_rule}{day_rule}{setup_rule}{variety_rule}'
    '- Time: every set takes {setup} seconds besides its reps (getting to it, setting up and the breather '
    'before it) plus {per_rep} seconds per rep, plus the rest after it (the rest after the very last set does '
    'not count). The whole workout must take {dmin} to {dmax} minutes: at about '
    '{per_set} seconds per set that is roughly {sets_low} to {sets_high} working sets.\n'
    '- At most {max_sets} working sets in all (rounds x items, summed over the blocks); at most {per_move} sets of '
    'any one movement; {bmin} to {bmax} blocks; each movement at most once per block.\n'
    '- Within these rules, favour muscle groups that have rested longest and have high readiness.\n'
    '- title: one line naming the focus{title_day}, at most {title} characters, no dates or names. description: one '
    'or two plain sentences, at most {desc} characters, no links.')
LOAD_RULE = '- Never include weights, loads, percentages or training modes. The trainer chooses the load for every set.\n'
LOAD_RULE_MODES = ('- Never include weights, loads or percentages. The trainer chooses the load for every set; its '
                   'modes are set only with the mode fields below.\n')
MODE_RULE = (
    '- Modes (fields of each item; the trainer runs them the way its own coached programs do): warmUpSet true '
    'makes that movement\'s first round a lighter warm-up set (60% of its working weight), and the movement still '
    'needs {working} working sets after it, so a block with a warm-up has at least {warm_rounds} rounds (1 warm-up + '
    '{working} working sets). Give the first movement of every main block a warm-up set (the other movements of the '
    'first block may have one too; never a core finisher). lastSet '
    '"burnout" makes the movement\'s last set go to failure: about one movement per block, often its last '
    'movement. {drop_rule} eccentric true (heavier while lowering) or chains true (heavier toward the end of each '
    'rep), never both on one movement: on a few compound movements. spotter true lets the trainer lighten a rep '
    'that stalls: heavy presses, rows and squats. Every other mode field is false and lastSet "none". A '
    'candidate marked "no ..." must not get that mode. A warm-up set takes as long as any other set.\n')
DROP_RULE = 'lastSet "dropSet" drops the weight partway through the last set: at most {drops} in the workout.'
DROP_RULE_NONE = 'lastSet "dropSet" is not used.'
REST_RULE = ('- Rest: at most {per_block} movement{s} in each block may have a rest after {them} (restSec 1 to {cap}); '
             'every other movement gets restSec 0, so its set follows straight away. Make the time with more '
             'sets, rounds or blocks, never with longer rests.\n')
REST_CAP_RULE = ('- Rest: at most {cap} seconds after any set. Make the time with more sets, rounds or blocks, '
                 'never with longer rests.\n')
REST_NONE_RULE = ('- Rest: none: every restSec is 0, so each set follows straight away. Make the time with more '
                  'sets, rounds or blocks.\n')
DAY_RULE = ('- Day: this is a {label} day ({groups}); the candidate list holds only {label} movements{finisher}.\n')
FINISHER_RULE = (', plus optional core finisher movements: used at all, they go in one last block of at most {items} '
                 'of them and at most {sets} sets')
SETUP_RULES = {
    'same': ('- Setup: every movement of a block comes from ONE setup group of the candidate list (same gear, arm '
             'height and arm angle), so nothing on the trainer changes inside a block. Put blocks that share gear '
             'next to each other, so the person changes as little as possible between blocks.\n'),
    'same_gear': ('- Setup: every movement of a block comes from ONE gear group of the candidate list (the same '
                  'gear; arm positions may differ). Put blocks with the same gear next to each other.\n'),
    'any': '',
}

ASK_TOOLS = ('\n\nBefore planning you may look up details with the tools (at most {calls} calls). Then write your '
             'short note.')
ASK_PLAN = '\n\nWrite the Daily Lift plan for {day} now, as one JSON object.'
ASK_REPAIR = ('That plan was not accepted:\n{problems}\nReturn a corrected plan as one JSON object. Keep what was '
              'fine and use only movementId values from the candidate list.')


CORE_GROUPS = ('Abs', 'Obliques')
FINISHER_ITEMS = 2              # a core finisher block: at most this many movements ...
FINISHER_SETS = 6               # ... and at most this many sets
FINISHER_ROUNDS = (1, 3)
MAX_FINISHER_CANDIDATES = 8
MODE_FIELDS = ('warmUpSet', 'lastSet', 'eccentric', 'chains', 'spotter')
GOAL_WORDS = {'strength': ('strength', 'heavier sets of few reps with long rests'),
              'muscle': ('build muscle', 'moderate reps with moderate rests'),
              'endurance': ('calorie burn', 'many reps with short rests, as circuits')}
SETUP_WORDS = {'same': 'same gear and arm position in every block', 'same_gear': 'same gear in every block',
               'any': 'no block setup rule'}
ARM_ORDER = {'high': 0, 'middle': 1, 'low': 2, None: 3}


class Candidate:
    def __init__(self, movement_id, name, groups, days_ago, total_sets, accessory, setup=None, primary=None,
                 disabled=()):
        self.movement_id = movement_id
        self.disabled = frozenset(disabled or ())      # catalog disabledModes names (eccentric, dropSets, ...)
        self.name = name
        self.groups = groups
        self.days_ago = days_ago
        self.total_sets = total_sets
        self.accessory = accessory
        self.setup = setup or {'accessory': accessory, 'armHeight': None, 'armAngle': None}
        self.primary = primary if primary is not None else (groups[0] if groups else None)
        self.finisher = False
        self.region = self.area = None      # the part it trains (variety.area), set by variety.shortlist
        # Several muscle groups besides core and forearms: a compound movement (a heuristic; only "compounds first"
        # on strength days uses it).
        self.compound = len([g for g in groups if g not in CORE_GROUPS and g != 'Forearms']) >= 2


class PlanRules:
    """The rules one plan follows: the runner policy alone (no Daily Lift settings: exactly as before), or the
    profile's settings with the goal profile they pick. Attributes the policy has and these rules do not set are
    read from the policy."""

    def __init__(self, policy):
        self._policy = policy
        self.settings = None                 # the companion's "effective" settings, when they are used
        self.reps, self.rest_s = list(policy.reps), list(policy.rest_s)
        self.typical_reps = None
        self.min_rounds, self.max_rounds = plans.ROUNDS[0], policy.max_rounds
        self.min_items_per_block, self.max_items_per_block = 1, policy.max_items_per_block
        self.movements, self.max_sets = list(policy.movements), policy.max_sets
        self.max_sets_per_movement = policy.max_sets_per_movement
        self.blocks, self.duration_min = list(policy.blocks), list(policy.duration_min)
        self.goal = self.block_setup = self.day = None
        self.finisher = self.compounds_first = False
        self.modes = bool(getattr(policy, 'modes', False))
        self.max_drop_sets = getattr(policy, 'max_drop_sets', 1)
        self.send_duration = bool(getattr(policy, 'send_duration', False))
        self.set_seconds = getattr(policy, 'set_seconds', plans.SETUP_SECONDS)
        self.rep_seconds = getattr(policy, 'rep_seconds', plans.SECONDS_PER_REP)
        self._limit_rests()

    def _limit_rests(self):
        """policy.rest_max_s and policy.rests_per_block. When either limits anything (a cap under the most rest these
        rules allow, or fewer resting movements than a block may hold), every set rests 0 to the cap: the lowest
        rest no longer applies, since a set may follow straight away. Run again after the goal changes rest_s."""
        cap = getattr(self._policy, 'rest_max_s', plans.REST[1])
        self.rests_per_block = getattr(self._policy, 'rests_per_block', plans.ITEMS[1])
        self.rest_limited = cap < self.rest_s[1] or self.rests_per_block < self.max_items_per_block
        if self.rest_limited:
            self.rest_s = [0, min(self.rest_s[1], cap)]

    def use_features(self, features):
        """Turn off what the server cannot take (planFeatures: plans.FEATURES the companion API lists); returns
        notes for the run log."""
        known = features is not None
        features, notes = set(features or ()), []
        why = ('the companion API does not take it (needs companion 2.2 on backend v125)' if known else
               'what the companion API takes is unknown (it is read with the Daily Lift settings; '
               'policy.follow_settings, companion 2.1 or newer)')
        if self.modes and 'modes' not in features:
            self.modes = False
            notes.append('policy.modes is on, but %s; planned without modes' % why)
        if self.send_duration and 'durationSec' not in features:
            self.send_duration = False
            notes.append('policy.send_duration is on, but %s; the trainer shows its own estimate' % why)
        return notes

    def __getattr__(self, name):
        if name.startswith('_'):
            raise AttributeError(name)
        return getattr(self._policy, name)

    @classmethod
    def from_policy(cls, policy):
        return cls(policy)

    @classmethod
    def from_settings(cls, policy, goals, effective):
        out = cls(policy)
        goal = goals[effective['goal']]
        out.settings = effective
        out.goal = effective['goal']
        out.reps, out.typical_reps, out.rest_s = list(goal.reps), list(goal.typical_reps), list(goal.rest_s)
        out.min_rounds, out.max_rounds = goal.rounds
        out.min_items_per_block, out.max_items_per_block = goal.items_per_block
        out.movements, out.max_sets = list(goal.movements), goal.max_sets
        out.max_sets_per_movement = min(policy.max_sets_per_movement, goal.max_sets)
        out.duration_min = [effective['minMinutes'], effective['maxMinutes']]
        out.block_setup = effective['blockSetup']
        out.day = effective.get('nextDay')
        out.finisher = bool(goal.core_finisher) and out.day is not None and not (
            set(out.day['muscleGroups']) & set(CORE_GROUPS))
        out.compounds_first = bool(goal.compounds_first)
        out._limit_rests()
        return out

    def log_view(self):
        """What decided the plan, for the run log (no names or ids)."""
        if self.settings is None:
            return {'source': 'policy', 'goal': None, 'day': None, 'minMinutes': self.duration_min[0],
                    'maxMinutes': self.duration_min[1], 'blockSetup': None}
        eff = self.settings
        return {'source': 'settings', 'goal': self.goal, 'goalSource': eff.get('goalSource'),
                'day': (self.day or {}).get('type'), 'minMinutes': self.duration_min[0],
                'maxMinutes': self.duration_min[1], 'lengthSource': eff.get('lengthSource'),
                'blockSetup': self.block_setup, 'coreFinisher': self.finisher}

    def set_budget(self):
        """(seconds per typical set, fewest and most working sets that fit the length)."""
        reps = self.typical_reps or self.reps
        if self.rest_limited:
            # Rests only after some movements: the cap after rests_per_block of a middling block's movements.
            items = (self.min_items_per_block + self.max_items_per_block) / 2.0
            rest = self.rest_s[1] * min(1.0, self.rests_per_block / items)
        else:
            rest = (self.rest_s[0] + self.rest_s[1]) / 2.0
        per_set = self.set_seconds + self.rep_seconds * (reps[0] + reps[1]) / 2.0 + rest
        low = int(math.ceil((self.duration_min[0] * 60 + rest) / per_set))
        high = int(math.floor((self.duration_min[1] * 60 + rest) / per_set))
        low, high = min(low, self.max_sets), min(max(high, low), self.max_sets)
        return int(round(per_set)), low, high


def read_settings(structured):
    """(the "effective" settings, None) from a get_daily_lift_settings result, or (None, why) when it cannot be
    used."""
    eff = (structured or {}).get('effective') if isinstance(structured, dict) else None
    if not isinstance(eff, dict):
        return None, 'the answer has no effective settings'
    if eff.get('goal') not in GOAL_WORDS:
        return None, 'unknown goal'
    low, high = eff.get('minMinutes'), eff.get('maxMinutes')
    if not all(isinstance(v, int) and not isinstance(v, bool) and 5 <= v <= 180 for v in (low, high)) or low > high:
        return None, 'the length is not a range of whole minutes'
    if eff.get('blockSetup') not in setups.RULES:
        return None, 'unknown block setup rule'
    day = eff.get('nextDay')
    if day is not None:
        groups = day.get('muscleGroups') if isinstance(day, dict) else None
        if not (isinstance(groups, list) and groups and all(isinstance(g, str) and g for g in groups)
                and isinstance(day.get('label'), str) and isinstance(day.get('type'), str)):
            return None, 'the next day is not readable'
        eff = dict(eff, nextDay={'type': day['type'][:30], 'label': _clean(day['label'], 30) or day['type'][:30],
                                 'muscleGroups': [_clean(g, 40) for g in groups][:12],
                                 'reason': _clean(day.get('reason'), 300) or ''})
    return eff, None


def _days_ago(text, today):
    try:
        return (today - dt.date.fromisoformat(text)).days if isinstance(text, str) else None
    except ValueError:
        return None


def _clean(text, limit=60):
    if not isinstance(text, str):
        return None
    text = ' '.join(''.join(ch for ch in text if unicodedata.category(ch) not in ('Cc', 'Cf')).split())
    return text[:limit] or None


def select_candidates(found, policy, today):
    """(candidates, notes) from find_movements(doneByProfile=true) rows. `policy` may be PlanRules: with a split day
    only movements whose primary muscle group belongs to the day are candidates, and core finisher candidates (marked
    .finisher) come after them."""
    rows, notes = [], []
    for item in found or []:
        if not isinstance(item, dict) or not isinstance(item.get('movementId'), str):
            continue
        if item.get('canPlan') is not True or item.get('onMachine') is not True or item.get('countReps') is not True:
            continue
        if (number(item.get('totalSets')) or 0) < 1 or not (number(item.get('latest1RMLb')) or 0) > 0:
            continue
        if not plans.MOVEMENT_ID.match(item['movementId']):
            continue
        groups = [g for g in (_clean(x, 40) for x in item.get('muscleGroups') or []) if g][:4]
        rows.append(Candidate(item['movementId'], _clean(item.get('name')) or 'movement', groups,
                              _days_ago(item.get('lastDone'), today), int(number(item.get('totalSets')) or 0),
                              _clean(item.get('accessory'), 40), setup=setups.setup_of(item),
                              disabled=[m for m in item.get('disabledModes') or [] if isinstance(m, str)]))
    day = getattr(policy, 'day', None)
    finishers = []
    if day:
        wanted = set(day['muscleGroups'])
        if getattr(policy, 'finisher', False):
            finishers = [c for c in rows if c.primary in CORE_GROUPS]
        rows = [c for c in rows if c.primary in wanted]
    else:
        rows, note = rest_worked_groups(rows, policy)
        if note:
            notes.append(note)
    if variety.on(policy):
        # Everything the person knows; variety.shortlist picks the date's candidates from it.
        known = [c for c in rows if c.days_ago is None or c.days_ago <= policy.rotation_days]
        chosen = known if len(known) >= policy.min_candidates else rows
        chosen.sort(key=lambda c: c.name)
        for c in sorted(finishers, key=lambda c: c.name):
            c.finisher = True
            chosen.append(c)
        return chosen, notes
    recent = [c for c in rows if c.days_ago is not None and c.days_ago <= policy.candidate_days]
    chosen = recent
    if len(recent) < policy.min_candidates and len(rows) > len(recent):
        chosen = rows
        notes.append('fewer than %d movements were done in the last %d days, so older ones are candidates too'
                     % (policy.min_candidates, policy.candidate_days))
    chosen.sort(key=lambda c: (c.days_ago if c.days_ago is not None else 99999, -c.total_sets, c.name))
    if len(chosen) > policy.max_candidates:
        notes.append('only the %d most recently done movements are candidates' % policy.max_candidates)
        chosen = chosen[:policy.max_candidates]
    if finishers:
        finishers = [c for c in finishers if c.days_ago is not None and c.days_ago <= policy.candidate_days] or finishers
        finishers.sort(key=lambda c: (c.days_ago if c.days_ago is not None else 99999, -c.total_sets, c.name))
        for c in finishers[:MAX_FINISHER_CANDIDATES]:
            c.finisher = True
            chosen.append(c)
    return chosen, notes


def rest_worked_groups(rows, policy):
    """(rows, note) with no split day. A muscle group that was the primary group of a plannable movement done within
    policy.rest_worked_days calendar days of the plan's date (that day included) rests: movements with that primary
    group are left out, so the same muscles don't lead two days in a row, as a split would have it. Core groups never
    rest. When fewer than max(min_candidates, 2 x the fewest movements a plan uses) movements would be left, every
    row stays and the note says so. rest_worked_days 0 turns this off."""
    days = getattr(policy, 'rest_worked_days', 0) or 0
    if days <= 0:
        return rows, None
    worked = sorted({c.primary for c in rows if c.primary and c.primary not in CORE_GROUPS
                     and c.days_ago is not None and c.days_ago <= days})
    if not worked:
        return rows, None
    kept = [c for c in rows if c.primary not in worked]
    least = max(policy.min_candidates, 2 * policy.movements[0])
    span = 'since yesterday' if days == 1 else 'in the last %d days' % days
    if len(kept) < least:
        return rows, ('no split: %s led a workout %s, but fewer than %d other movements would be left, so they stay '
                      'candidates' % (', '.join(worked), span, least))
    return kept, 'no split: %s movements are left out (they led a workout %s)' % (', '.join(worked), span)


def main_candidates(candidates):
    return [c for c in candidates if not c.finisher]


def setup_groups(candidates, rule):
    """[(label, [candidates])] by setup: gear + arm height + arm angle ("same"), gear ("same_gear") or one group
    of all candidates (any other rule). Groups that share gear sit next to each other; under "same", a movement
    without a known arm position is a group of its own (it must be alone in a block); core finisher groups come
    last."""
    groups = collections.OrderedDict()
    for c in candidates:
        if rule in ('same', 'same_gear'):
            key = setups.key_of(c.setup, rule) if setups.known(c.setup, rule) else ('~alone', c.movement_id)
        else:
            key = ('all',)
        groups.setdefault((c.finisher,) + key, []).append(c)

    def order(item):
        (finisher, *key), members = item
        if key[0] == '~alone':
            return (finisher, 1, '', 0, 0, key[1])
        if key == ['all']:
            return (finisher, 0, '', 0, 0, '')
        accessory = (key[0] or '').lower()
        height = ARM_ORDER.get(key[1] if len(key) > 1 else None, 3)
        angle = ARM_ORDER.get(key[2] if len(key) > 2 else None, 3)
        return (finisher, 0, accessory, height, angle, '')
    out = []
    for (finisher, *key), members in sorted(groups.items(), key=order):
        setup = members[0].setup
        if key == ['all']:
            label = 'all candidates'
        elif rule == 'same_gear':
            label = '%s (arm positions may differ)' % (setup['accessory'] or 'gear unknown')
        else:
            label = setups.label(setup)
        out.append((label, members))
    return out


def catalog_of(candidates):
    """The candidates as a small catalog for setups.setup_problems / setups.changes."""
    return {c.movement_id: dict(c.setup, name=c.name) for c in candidates}


def _block_schema(ids, policy, items, rounds):
    rest = {'type': 'integer', 'minimum': policy.rest_s[0], 'maximum': policy.rest_s[1]}
    item = {'type': 'object', 'additionalProperties': False, 'required': ['movementId', 'reps', 'restSec'],
            'properties': {'movementId': {'type': 'string', 'enum': list(ids)},
                           'reps': {'type': 'integer', 'minimum': policy.reps[0], 'maximum': policy.reps[1]},
                           'restSec': rest}}
    if getattr(policy, 'modes', False):
        # Every field required (strict decoding); "none"/false = no mode. server_plan drops the unset ones.
        item['properties'].update({'warmUpSet': {'type': 'boolean'},
                                   'lastSet': {'type': 'string', 'enum': ['none'] + list(plans.LAST_SETS)},
                                   'eccentric': {'type': 'boolean'}, 'chains': {'type': 'boolean'},
                                   'spotter': {'type': 'boolean'}})
        item['required'] = item['required'] + list(MODE_FIELDS)
    return {'type': 'object', 'additionalProperties': False, 'required': ['rounds', 'restSec', 'items'],
            'properties': {'rounds': {'type': 'integer', 'minimum': rounds[0], 'maximum': rounds[1]},
                           'restSec': dict(rest),
                           'items': {'type': 'array', 'minItems': items[0], 'maxItems': items[1], 'items': item}}}


def _plan_schema(block, title_max=plans.TITLE_MAX):
    return {'type': 'object', 'additionalProperties': False, 'required': ['title', 'description', 'blocks'],
            'properties': {'title': {'type': 'string', 'minLength': 1, 'maxLength': title_max},
                           'description': {'type': 'string', 'maxLength': plans.DESCRIPTION_MAX},
                           'blocks': {'type': 'array', 'minItems': None, 'maxItems': None, 'items': block}}}


def plan_schema(candidates, policy):
    """The JSON schema the model's answer must match (also checked locally): every candidate id, the policy's
    limits. With PlanRules the rounds start at their minimum."""
    # A core finisher block may have fewer rounds than the goal's other blocks (settings_problems checks those).
    fewest = plans.ROUNDS[0] if getattr(policy, 'finisher', False) else getattr(policy, 'min_rounds', plans.ROUNDS[0])
    rounds = (fewest, policy.max_rounds)
    out = _plan_schema(_block_schema([c.movement_id for c in candidates], policy,
                                     (1, policy.max_items_per_block), rounds), title_room(policy))
    out['properties']['blocks'].update(minItems=policy.blocks[0], maxItems=policy.blocks[1])
    return out


def decoding_schema(candidates, policy):
    """The schema the model decodes with. Under a block setup rule ("same" or "same_gear") each block is one of
    several shapes (anyOf), one per setup group, listing only that group's movements, so the model cannot mix
    setups in a block; groups of fewer movements than a goal's fewest-per-block allow fewer. Otherwise the plain
    plan_schema."""
    if getattr(policy, 'block_setup', None) not in ('same', 'same_gear'):
        return plan_schema(candidates, policy)
    shapes = []
    for _label, members in setup_groups(candidates, policy.block_setup):
        ids = [c.movement_id for c in members]
        if members[0].finisher:
            items = (1, min(FINISHER_ITEMS, len(ids)))
            rounds = (FINISHER_ROUNDS[0], min(FINISHER_ROUNDS[1], policy.max_rounds))
        else:
            most = min(policy.max_items_per_block, len(ids))
            items = (min(policy.min_items_per_block, most), most)
            rounds = (policy.min_rounds, policy.max_rounds)
        shapes.append(_block_schema(ids, policy, items, rounds))
    out = _plan_schema(shapes[0] if len(shapes) == 1 else {'anyOf': shapes}, title_room(policy))
    out['properties']['blocks'].update(minItems=policy.blocks[0], maxItems=policy.blocks[1])
    return out


def response_format(schema, mode):
    if mode == 'json_schema':
        return {'type': 'json_schema', 'json_schema': {'name': 'daily_lift_plan', 'strict': True, 'schema': schema}}
    if mode == 'json_object':
        return {'type': 'json_object'}
    return None


def system_plan(policy):
    if getattr(policy, 'settings', None) is not None:
        return _system_plan_settings(policy)
    return SYSTEM_PLAN.format(setup=policy.set_seconds, per_rep=_pace_number(policy.rep_seconds),
                              dmin=policy.duration_min[0],
                              dmax=policy.duration_min[1], max_sets=policy.max_sets, mmin=policy.movements[0],
                              mmax=policy.movements[1], per_move=policy.max_sets_per_movement,
                              bmin=policy.blocks[0], bmax=policy.blocks[1], items=policy.max_items_per_block,
                              rounds=policy.max_rounds, rmin=policy.reps[0], rmax=policy.reps[1],
                              smin=policy.rest_s[0], smax=policy.rest_s[1], title=title_room(policy),
                              desc=plans.DESCRIPTION_MAX, rest_rule=rest_rule(policy), **mode_words(policy))


def _pace_number(value):
    """2 for 2.0, 2.5 for 2.5 (the prompt's seconds per rep)."""
    return int(value) if float(value).is_integer() else round(float(value), 1)


def _system_plan_settings(rules):
    words = GOAL_WORDS[rules.goal]
    per_set, low, high = rules.set_budget()
    day_rule = ''
    if rules.day:
        finisher = FINISHER_RULE.format(items=FINISHER_ITEMS, sets=FINISHER_SETS) if rules.finisher else ''
        day_rule = DAY_RULE.format(label=rules.day['label'], groups=', '.join(rules.day['muscleGroups']),
                                   finisher=finisher)
    return SYSTEM_PLAN_SETTINGS.format(
        goal=words[0], goal_words=words[1], rmin=rules.reps[0], rmax=rules.reps[1], tmin=rules.typical_reps[0],
        tmax=rules.typical_reps[1], smin=rules.rest_s[0], smax=rules.rest_s[1], imin=rules.min_items_per_block,
        imax=rules.max_items_per_block, romin=rules.min_rounds, romax=rules.max_rounds, mmin=rules.movements[0],
        mmax=rules.movements[1],
        compounds=(' Start with compound movements (marked "compound" in the list).' if rules.compounds_first
                   else ''),
        day_rule=day_rule, variety_rule=variety.prompt_rule(rules), setup_rule=SETUP_RULES[rules.block_setup], setup=rules.set_seconds,
        per_rep=_pace_number(rules.rep_seconds), dmin=rules.duration_min[0], dmax=rules.duration_min[1], per_set=per_set,
        sets_low=low, sets_high=high, max_sets=rules.max_sets, per_move=rules.max_sets_per_movement,
        bmin=rules.blocks[0], bmax=rules.blocks[1],
        title_day=(' (start it with "%s")' % rules.day['label'] if rules.day else ''), title=title_room(rules),
        desc=plans.DESCRIPTION_MAX, rest_rule=rest_rule(rules), **mode_words(rules))


def mode_words(rules):
    """The load rule and the mode rule of the prompt (policy.modes, when the server takes modes)."""
    if getattr(rules, 'modes', False):
        drops = (DROP_RULE.format(drops='one' if rules.max_drop_sets == 1 else rules.max_drop_sets)
                 if rules.max_drop_sets > 0 else DROP_RULE_NONE)
        warm = warm_up_rounds(rules)
        return {'load_rule': LOAD_RULE_MODES,
                'mode_rule': MODE_RULE.format(drop_rule=drops, warm_rounds=warm, working=warm - 1)}
    return {'load_rule': LOAD_RULE, 'mode_rule': ''}


def rest_rule(rules):
    """The prompt line for policy.rest_max_s / policy.rests_per_block ('' when they limit nothing)."""
    if not getattr(rules, 'rest_limited', False):
        return ''
    cap, per_block = rules.rest_s[1], rules.rests_per_block
    if cap <= 0 or per_block <= 0:
        return REST_NONE_RULE
    if per_block < rules.max_items_per_block:
        return REST_RULE.format(per_block=per_block, s='' if per_block == 1 else 's',
                                them='it' if per_block == 1 else 'them', cap=cap)
    return REST_CAP_RULE.format(cap=cap)


# ------------------------------------------------------------------------------------------------ the brief
def _ago(days):
    if days is None:
        return 'unknown'
    return 'today' if days == 0 else ('1 day ago' if days == 1 else '%d days ago' % days)


def group_rest(found, today):
    """{muscle group: days since it was last trained} from every movement the profile has done."""
    rest = {}
    for item in found or []:
        if not isinstance(item, dict):
            continue
        days = _days_ago(item.get('lastDone'), today)
        if days is None:
            continue
        for group in item.get('muscleGroups') or []:
            name = _clean(group, 40)
            if name and (name not in rest or days < rest[name]):
                rest[name] = days
    return rest


def _candidate_line(c, with_setup=False, mark_compound=False, modes=False):
    bits = [c.name, ', '.join(c.groups) or 'muscle groups unknown']
    if with_setup:
        bits.append(setups.label(c.setup))
    if c.area:
        bits += ['part: %s' % c.area, 'last done %s' % _ago(c.days_ago)]
    else:
        bits += ['last done %s' % _ago(c.days_ago), '%d sets done before' % c.total_sets]
    if mark_compound and c.compound:
        bits.append('compound')
    if modes:
        off = [plans.MODE_WORDS[m] for m in ('eccentric', 'chains', 'spotter', 'burnout', 'dropSet')
               if plans.DISABLED_NAMES[m] in c.disabled]
        if off:
            bits.append('no ' + ', '.join(off))
    return '- %s: %s' % (c.movement_id, ' | '.join(bits))


def settings_lines(rules):
    """The plan settings section of the brief."""
    eff = rules.settings
    words = GOAL_WORDS[rules.goal]
    source = {'tonal': 'from the trainer goal "%s"' % _clean(eff.get('tonalGoal'), 60),
              'settings': 'chosen in the settings', 'default': 'the default'}.get(eff.get('goalSource'), '')
    length = {'tonal': "the trainer's preferred length", 'settings': 'chosen in the settings',
              'default': 'the default'}.get(eff.get('lengthSource'), '')
    lines = ['Plan settings for this date (they decide the plan):',
             '- goal: %s%s' % (words[0], ' (%s)' % source if source else ''),
             '- length: %d to %d minutes%s' % (rules.duration_min[0], rules.duration_min[1],
                                               ' (%s)' % length if length else ''),
             '- block setup: %s' % SETUP_WORDS[rules.block_setup]]
    if rules.day:
        lines.append('- day: %s (%s)%s' % (rules.day['label'], ', '.join(rules.day['muscleGroups']),
                                           ': ' + rules.day['reason'] if rules.day.get('reason') else ''))
    else:
        lines.append('- day: no split; balance the week')
    return lines


def candidate_lines(candidates, rules):
    """The candidate section of the brief: grouped by setup under a block setup rule."""
    mark = rules.compounds_first
    lines = []
    if rules.block_setup in ('same', 'same_gear'):
        what = 'gear, arm height and arm angle' if rules.block_setup == 'same' else 'gear'
        lines.append('Candidate movements (the only movementId values allowed), grouped by setup (%s). Every block '
                     'uses movements of one group only:' % what)
        finisher_title = False
        for number, (label, members) in enumerate(setup_groups(candidates, rules.block_setup), 1):
            if members[0].finisher and not finisher_title:
                lines.append('Core finisher movements (optional; only in one last block of at most %d of them and '
                             '%d sets):' % (FINISHER_ITEMS, FINISHER_SETS))
                finisher_title = True
            lines.append('Setup group %d: %s' % (number, label))
            lines.extend(_candidate_line(c, mark_compound=mark, modes=rules.modes) for c in members)
        return lines
    lines.append('Candidate movements (the only movementId values allowed):')
    lines.extend(_candidate_line(c, with_setup=True, mark_compound=mark, modes=rules.modes)
                 for c in main_candidates(candidates))
    extra = [c for c in candidates if c.finisher]
    if extra:
        lines.append('Core finisher movements (optional; only in one last block of at most %d of them and %d sets):'
                     % (FINISHER_ITEMS, FINISHER_SETS))
        lines.extend(_candidate_line(c, with_setup=True, modes=rules.modes) for c in extra)
    return lines


def build_brief(day, server_today, overview, workouts, found, candidates, readiness, recent_days=14, notes=(),
                rules=None, extra=()):
    """Plain text the model reads first. Deterministic: same data, same text. `rules` (PlanRules with settings)
    adds the plan settings and groups the candidates by setup; without them the text is as before. `extra` lines go
    at the end (the person's notes for the planner, person_note_lines)."""
    when = dt.date.fromisoformat(day)
    lines = ['Date to plan: %s (%s).' % (day, when.strftime('%A'))]
    if server_today and server_today != day:
        lines.append("Today on the trainer's calendar: %s." % server_today)
    totals = overview.get('totals') if isinstance(overview.get('totals'), dict) else {}
    since = overview.get('daysSinceLastWorkout')
    lines.append('')
    lines.append('Training in the last %s days: %s workouts on %s days, about %s minutes in all; last workout %s.' % (
        overview.get('days'), totals.get('workouts'), totals.get('activeDays'), totals.get('minutes'),
        _ago(since) if isinstance(since, int) else 'not in this period'))
    weeks = [w for w in overview.get('weeks') or [] if isinstance(w, dict)]
    if weeks:
        lines.append('Per week: ' + '; '.join('week of %s: %s workouts, %s min' % (
            w.get('weekStart'), w.get('workouts'), w.get('minutes')) for w in weeks))
    areas = [a for a in overview.get('byTargetArea') or [] if isinstance(a, dict)]
    if areas:
        lines.append('Target areas: ' + ', '.join('%s %s' % (_clean(a.get('targetArea'), 40), a.get('workouts'))
                                                 for a in areas))
    prefs = overview.get('preferences') if isinstance(overview.get('preferences'), dict) else None
    if prefs:
        parts = []
        if prefs.get('level'):
            parts.append('level %s' % _clean(prefs['level'], 40))
        if prefs.get('goals'):
            parts.append('goals: %s' % ', '.join(_clean(g, 40) or '' for g in prefs['goals'][:4]))
        if prefs.get('workoutsPerWeek'):
            parts.append('%s workouts per week' % prefs['workoutsPerWeek'])
        if prefs.get('shortestMinutes') or prefs.get('longestMinutes'):
            parts.append('usual length %s to %s minutes' % (prefs.get('shortestMinutes') or '?',
                                                             prefs.get('longestMinutes') or '?'))
        if parts:
            lines.append('Preferences: ' + '; '.join(parts) + '.')

    rows = [w for w in (workouts or {}).get('workouts') or [] if isinstance(w, dict)]
    lines.append('')
    if rows:
        lines.append('Workouts in the last %d days (newest first; get_workout takes the activityId):' % recent_days)
        for w in rows:
            weekday = ''
            try:
                weekday = dt.date.fromisoformat(w.get('date')).strftime('%a') + ' '
            except (TypeError, ValueError):
                pass
            bits = [b for b in (_clean(w.get('targetArea'), 40), _clean(w.get('type'), 40)) if b]
            if w.get('durationMin') is not None:
                bits.append('%s min' % w['durationMin'])
            ident = w.get('activityId') if isinstance(w.get('activityId'), str) else None
            lines.append('- %s %s%s%s%s' % (w.get('date'), weekday, _clean(w.get('title')) or 'workout',
                                            ' (%s)' % ', '.join(bits) if bits else '',
                                            ', activityId %s' % ident if ident and plans.MOVEMENT_ID.match(ident)
                                            else ''))
    else:
        lines.append('No workouts in the last %d days.' % recent_days)

    rest = group_rest(found, dt.date.fromisoformat(server_today) if server_today else when)
    if rest:
        lines.append('')
        lines.append('Days since each muscle group was last trained: ' + ', '.join(
            '%s %s' % (name, days) for name, days in sorted(rest.items(), key=lambda kv: (kv[1], kv[0]))))
    muscles = [m for m in (readiness or {}).get('muscles') or [] if isinstance(m, dict)]
    if muscles:
        basis = (readiness.get('provenance') or {}).get('basis') or (readiness.get('provenance') or {}).get(
            'dataSource')
        lines.append('Muscle readiness (0-100, 100 = fully recovered%s): %s' % (
            '; %s' % _clean(str(basis), 60) if basis else '',
            ', '.join('%s %s' % (_clean(m.get('muscle'), 40), m.get('readiness')) for m in muscles[:20])))
    else:
        lines.append('Muscle readiness: not available.')

    lines.append('')
    if rules is not None and rules.settings is not None:
        lines.extend(settings_lines(rules))
        lines.append('')
        lines.extend(candidate_lines(candidates, rules))
        for note in notes:
            lines.append('Note: %s.' % note)
        lines.extend(extra)
        return '\n'.join(lines)
    lines.append('Candidate movements (the only movementId values allowed):')
    for c in candidates:
        lines.append('- %s: %s | %s | last done %s | %d sets done before' % (
            c.movement_id, c.name, ', '.join(c.groups) or 'muscle groups unknown', _ago(c.days_ago), c.total_sets))
    for note in notes:
        lines.append('Note: %s.' % note)
    lines.extend(extra)
    return '\n'.join(lines)


# ------------------------------------------------------------------------------------------------ the person's notes
def leave_out(candidates, person_notes, need):
    """The candidates without the movements the person's notes ask to leave out (planner_notes `avoid` terms, newest
    note first). A term that would leave fewer than `need` main candidates is kept (the plan could not be made
    otherwise). Returns (candidates, left out names, terms kept)."""
    out, left, kept = list(candidates), [], []
    for note in person_notes:
        for term in note.get('avoid') or []:
            hit = [c for c in out if planner_notes.matches(term, c.name)]
            if not hit:
                continue
            rest = [c for c in out if c not in hit]
            if len(main_candidates(rest)) < need:
                kept.append(term)
                continue
            out = rest
            left.extend(c.name for c in hit)
    return out, left, kept


def said_on(note, zone=None):
    """The date a note was made, in `zone` (a tzinfo) when given, else as stored (UTC)."""
    at = note.get('at')
    if isinstance(at, str) and zone is not None:
        try:
            when = dt.datetime.fromisoformat(at.replace('Z', '+00:00'))
        except ValueError:
            when = None
        if when is not None:
            if when.tzinfo is None:
                when = when.replace(tzinfo=dt.timezone.utc)
            return when.astimezone(zone).date().isoformat()
    return (at or note['from'])[:10]


def person_note_lines(person_notes, candidates, left=(), kept=(), zone=None):
    """Brief lines for the notes that count for the date: what the person told their coach, newest first (dated in
    `zone`), with the candidates their `prefer` terms name. Soft guidance: the rules above stay in force."""
    if not person_notes:
        return []
    lines = ['', 'What the person told their coach about coming workouts (newest first). Follow it as far as the '
                 'rules above allow; it never overrides them:']
    for note in person_notes:
        bits = [note['text'] if note['text'].endswith(('.', '!', '?', '…')) else note['text'] + '.']
        liked = [c.name for c in main_candidates(candidates)
                 if any(planner_notes.matches(t, c.name) for t in note.get('prefer') or [])]
        if liked:
            bits.append('Wants more of: %s.' % ', '.join(liked[:6]))
        elif note.get('prefer'):
            bits.append('Wants more of: %s (not among today\'s candidates).' % ', '.join(note['prefer']))
        lines.append('- %s: %s' % (said_on(note, zone), ' '.join(bits)))
    if left:
        lines.append('Left out of the candidates because of these notes: %s.' % ', '.join(sorted(set(left))))
    if kept:
        lines.append('Not left out (too few movements would remain): %s; use them sparingly if at all.'
                     % ', '.join(kept))
    return lines


def tool_digest(entries, limit_chars):
    """Text of the read-only tool results for the plan step, newest last, within `limit_chars`."""
    out, used = [], 0
    for name, arguments, text in entries:
        shown = {k: v for k, v in (arguments or {}).items() if k != 'profile'}
        head = '%s(%s): ' % (name, json.dumps(shown, sort_keys=True, ensure_ascii=False))
        room = max(0, min(1500, limit_chars - used - len(head)))
        if room <= 0:
            break
        body = text if len(text) <= room else text[:room] + ' ...'
        out.append(head + body)
        used += len(head) + len(body)
    return '\n'.join(out)


# ------------------------------------------------------------------------------------------------ checking answers
def _no_constant(name):
    raise ValueError('%s is not a number JSON allows' % name)


def extract_plan(text):
    """(plan dict, None) or (None, why) for the model's answer text."""
    if not isinstance(text, str) or not text.strip():
        return None, 'the answer was empty'
    if len(text) > MAX_ANSWER_CHARS:
        return None, 'the answer is far too long'
    body = _THINK.sub('', text).strip()
    fenced = _FENCE.match(body)
    if fenced:
        body = fenced.group(1).strip()

    def parse(chunk):
        return json.loads(chunk, parse_constant=_no_constant)
    try:
        plan = parse(body)
    except (ValueError, RecursionError) as error:
        start, end = body.find('{'), body.rfind('}')
        plan = None
        if 0 <= start < end:
            try:
                plan = parse(body[start:end + 1])
            except (ValueError, RecursionError):
                plan = None
        if plan is None:
            return None, 'the answer is not valid JSON (%s)' % str(error).split(':')[0][:60]
    if not isinstance(plan, dict):
        return None, 'the answer must be one JSON object with title, description and blocks'
    return plan, None


def _load_fields(value, path=''):
    """Paths of fields anywhere in the answer whose names look like a weight, load or training mode."""
    found = []
    if isinstance(value, dict):
        for key, item in value.items():
            where = '%s.%s' % (path, key) if path else str(key)
            if plans.is_load_key(key):
                found.append(where[:60])
            found.extend(_load_fields(item, where))
    elif isinstance(value, list):
        for index, item in enumerate(value):
            found.extend(_load_fields(item, '%s[%d]' % (path, index)))
    return found


def _bad_text(text):
    return any(unicodedata.category(ch) in ('Cc', 'Cf', 'Cs') for ch in text if ch not in '\n\t')


def policy_problems(plan, candidates, policy, schema):
    """[(code, message)] for a parsed plan; empty when it passes every runner rule."""
    problems = []
    loads = _load_fields(plan)
    if getattr(policy, 'modes', False):
        loads = [f for f in loads if f.rsplit('.', 1)[-1] not in MODE_FIELDS]
    if loads:
        problems.append(('load_field', 'plans never set weights or training modes; remove: %s' % ', '.join(loads[:5])))
    for message in validate(plan, schema, limit=12):
        if 'must be one of' in message and '.movementId' in message:
            message = message.split(' must be one of')[0] + ' must be a movementId from the candidate list'
        problems.append(('schema', message))
    if problems:
        return problems
    title = plan['title'].strip()
    if not title or '\n' in plan['title'] or _bad_text(title):
        problems.append(('text', 'title must be one line of plain text'))
    if plans.LINK.search(title) or plans.LINK.search(plan['description']):
        problems.append(('text', 'title and description must not contain links or web addresses'))
    if _bad_text(plan['description']):
        problems.append(('text', 'description must be plain text'))
    sets = collections.Counter()
    working = 0
    for block in plan['blocks']:
        for item in block['items']:
            sets[item['movementId']] += block['rounds']
            working += block['rounds']
    if getattr(policy, 'settings', None) is not None:
        problems.extend(settings_problems(plan, candidates, policy))
        problems.extend(variety.problems(plan, candidates, policy))
    if working > policy.max_sets:
        problems.append(('sets', 'the plan has %d working sets; at most %d are allowed' % (working, policy.max_sets)))
    problems.extend(rest_problems(plan, policy))
    problems.extend(mode_problems(plan, candidates, policy))
    low, high = policy.movements[0], policy.movements[1]
    low = min(low, len(main_candidates(candidates)) if getattr(policy, 'settings', None) is not None
              else len(candidates))
    if not low <= len(sets) <= high:
        problems.append(('movements', 'the plan uses %d different movements; use %d to %d' % (len(sets), low, high)))
    names = {c.movement_id: c.name for c in candidates}
    for movement_id, count in sorted(sets.items()):
        if count > policy.max_sets_per_movement:
            problems.append(('per_movement', '%s has %d sets; at most %d sets of one movement'
                             % (names.get(movement_id, movement_id), count, policy.max_sets_per_movement)))
    minutes = estimate_minutes(plan, policy)
    if not policy.duration_min[0] <= minutes <= policy.duration_min[1]:
        message = ('the plan takes about %d minutes; it must take %d to %d minutes (each set takes %d s besides its '
                   'reps plus %s s per rep, plus its rest)' % (minutes, policy.duration_min[0], policy.duration_min[1],
                                                            pace(policy)[0], _pace_number(pace(policy)[1])))
        if getattr(policy, 'settings', None) is not None and working:
            per_set = plans.estimate_seconds(plan, *pace(policy)) / float(working)
            target = (policy.duration_min[0] + policy.duration_min[1]) / 2.0        # aim for the middle
            change = max(1, int(round(abs(target - minutes) * 60 / per_set)))
            message += '; %s about %d working sets (at about %d s per set in this plan) to land near %d minutes' % (
                'add' if minutes < policy.duration_min[0] else 'remove', change, round(per_set), round(target))
            hint = _length_hint(plan, candidates, policy, minutes)
            if hint:
                message += '; ' + hint
        if getattr(policy, 'rest_limited', False) and minutes < policy.duration_min[0]:
            message += ('; rests may not grow (at most %d seconds, after at most %d movements per block), so add '
                        'sets, rounds or blocks' % (policy.rest_s[1], policy.rests_per_block))
        problems.append(('duration', message))
    return problems


def warm_up_rounds(rules):
    """Fewest rounds of a block with a warm-up set: the warm-up plus the goal's fewest working rounds (a warm-up
    set and then the working sets), at least 2 and never above the most rounds."""
    low = getattr(rules, 'min_rounds', plans.ROUNDS[0]) or plans.ROUNDS[0]
    high = getattr(rules, 'max_rounds', plans.ROUNDS[1]) or plans.ROUNDS[1]
    return max(2, min(low + 1, high))


def mode_problems(plan, candidates, rules):
    """[(code, message)] for the mode fields (policy.modes); nothing when modes are off (the schema has no mode
    fields then, and the load check refuses them)."""
    if not getattr(rules, 'modes', False):
        return []
    out, drops, used = [], 0, 0
    warm_rounds = warm_up_rounds(rules)
    by_id = {c.movement_id: c for c in candidates}
    for number, block in enumerate(plan['blocks']):
        for index, item in enumerate(block['items']):
            where = 'blocks[%d].items[%d]' % (number, index)
            last = item.get('lastSet') if item.get('lastSet') in plans.LAST_SETS else None
            flags = [k for k in ('eccentric', 'chains', 'spotter') if item.get(k) is True]
            if item.get('warmUpSet') is True and block['rounds'] < warm_rounds:
                out.append(('modes', '%s: with a warm-up set this movement needs %d working set%s after it, so its '
                                     'block needs at least %d rounds; add a round or set warmUpSet false'
                            % (where, warm_rounds - 1, '' if warm_rounds == 2 else 's', warm_rounds)))
            used += bool(flags or last or item.get('warmUpSet') is True)
            drops += last == 'dropSet'
            if 'eccentric' in flags and 'chains' in flags:
                out.append(('modes', '%s: eccentric and chains cannot both be on one movement' % where))
            c = by_id.get(item.get('movementId'))
            for mode in flags + ([last] if last else []):
                if c is not None and plans.DISABLED_NAMES[mode] in c.disabled:
                    out.append(('modes', '%s: %s has no %s on the trainer; turn it off for this movement'
                                % (where, c.name, plans.MODE_WORDS[mode])))
    if drops > rules.max_drop_sets:
        out.append(('modes', 'the plan has %d drop sets; at most %d (set the others\' lastSet to "burnout" or '
                             '"none")' % (drops, rules.max_drop_sets)))
    if not used and not getattr(rules, 'derived', False):
        out.append(('modes', 'the plan uses none of the trainer\'s modes; use them like a coach: a warm-up set on '
                             'the first movement of most blocks and a burnout on the last set of one or two '
                             'movements'))
    return out


def rest_problems(plan, rules):
    """[(code, message)] for policy.rests_per_block (the schema holds every rest to the cap)."""
    if not getattr(rules, 'rest_limited', False):
        return []
    out = []
    for number, block in enumerate(plan['blocks']):
        resting = sum(1 for item in block['items'] if item.get('restSec'))
        if resting > rules.rests_per_block:
            out.append(('rest', 'blocks[%d] has a rest after %d movements; at most %d may have one, so set restSec 0 on '
                                'the others (their sets follow straight away)' % (number, resting, rules.rests_per_block)))
    return out


HINT_SETUP_WORDS = {'same': ' that share one setup (gear and arm position)', 'same_gear': ' that use the same gear'}


def _length_hint(plan, candidates, rules, minutes):
    """What to change when block rounds alone cannot bring the plan into its length range (every block other than
    a core finisher at the goal's most rounds is still too short, or at its fewest still too long); None when
    rounds could do it. A model told only "add about 5 working sets" kept adding a round here and
    there and stopped at 42-43 minutes after its last repair."""
    low, high = rules.duration_min
    finisher_ids = {c.movement_id for c in candidates if c.finisher}

    warm_rounds = warm_up_rounds(rules) if getattr(rules, 'modes', False) else 0

    def at(rounds):
        trial = json.loads(json.dumps(plan))
        for block in trial['blocks']:
            if block['items'] and not all(i['movementId'] in finisher_ids for i in block['items']):
                warm = any(i.get('warmUpSet') is True for i in block['items'])
                block['rounds'] = max(rounds, warm_rounds) if warm else rounds
        return estimate_minutes(trial, rules)
    if minutes < low:
        most = at(rules.max_rounds)
        if most < low:
            return ('even with %d rounds in every block it would take only about %d minutes, so more rounds cannot '
                    'fix it: add a block of %d to %d movements%s from the candidate list, or add movements to blocks '
                    'that have fewer than %d' % (rules.max_rounds, most, rules.min_items_per_block,
                                                 rules.max_items_per_block, HINT_SETUP_WORDS.get(rules.block_setup, ''),
                                                 rules.max_items_per_block))
    elif minutes > high:
        fewest = at(rules.min_rounds)
        if fewest > high:
            return ('even with %d rounds in every block%s it would take about %d minutes, so fewer rounds cannot '
                    'fix it: remove a block or some movements' % (
                        rules.min_rounds, (' (%d in a block with a warm-up set)' % warm_rounds
                                           if warm_rounds > rules.min_rounds else ''), fewest))
    return None


def settings_problems(plan, candidates, rules):
    """[(code, message)] for the rules that come with Daily Lift settings: one movement once per block, the block
    setup rule, movements per block, the core finisher block and compounds first."""
    problems = []
    by_id = {c.movement_id: c for c in candidates}
    blocks = plan['blocks']
    for number, block in enumerate(blocks):
        ids = [i['movementId'] for i in block['items']]
        twice = sorted(set(m for m in ids if ids.count(m) > 1))
        if twice:
            problems.append(('per_block', 'blocks[%d] lists %s more than once; use each movement once per block'
                             % (number, ', '.join(by_id[m].name for m in twice if m in by_id))))
    for message in setups.setup_problems(plan, catalog_of(candidates), rules.block_setup):
        problems.append(('setup', message))
    last = len(blocks) - 1
    for number, block in enumerate(blocks):
        members = [by_id[i['movementId']] for i in block['items'] if i['movementId'] in by_id]
        finishers = [c for c in members if c.finisher]
        if finishers and number != last:
            problems.append(('finisher', 'blocks[%d] uses core finisher movements (%s); they may only be in the last '
                                         'block' % (number, ', '.join(c.name for c in finishers))))
        elif finishers and len(finishers) != len(members):
            problems.append(('finisher', 'blocks[%d] mixes core finisher movements with others; a core finisher block '
                                         'holds only core finisher movements' % number))
        elif finishers:
            if len(members) > FINISHER_ITEMS or block['rounds'] * len(members) > FINISHER_SETS:
                problems.append(('finisher', 'blocks[%d] is a core finisher with %d movements and %d sets; at most %d '
                                             'movements and %d sets' % (number, len(members),
                                                                         block['rounds'] * len(members),
                                                                         FINISHER_ITEMS, FINISHER_SETS)))
            continue
        if not members:
            continue
        if not rules.min_rounds <= block['rounds'] <= rules.max_rounds:
            problems.append(('rounds', 'blocks[%d].rounds is %d; a %s plan uses %d to %d rounds per block'
                             % (number, block['rounds'], GOAL_WORDS[rules.goal][0], rules.min_rounds,
                                rules.max_rounds)))
        if rules.block_setup in ('same', 'same_gear') and setups.known(members[0].setup, rules.block_setup):
            key = setups.key_of(members[0].setup, rules.block_setup)
            group = [c for c in main_candidates(candidates) if setups.known(c.setup, rules.block_setup)
                     and setups.key_of(c.setup, rules.block_setup) == key]
        elif rules.block_setup in ('same', 'same_gear'):
            group = [members[0]]
        else:
            group = main_candidates(candidates)
        fewest = min(rules.min_items_per_block, len(group))
        if len(set(c.movement_id for c in members)) < fewest:
            unused = [c.name for c in group if c.movement_id not in set(m.movement_id for m in members)][:3]
            problems.append(('per_block', 'blocks[%d] has %d movement%s; a %s plan puts %d to %d movements of one '
                                          'setup group in each block (add for example: %s)'
                             % (number, len(members), '' if len(members) == 1 else 's', GOAL_WORDS[rules.goal][0],
                                rules.min_items_per_block, rules.max_items_per_block, ', '.join(unused))))
    if rules.compounds_first and blocks:
        compounds = [c for c in main_candidates(candidates) if c.compound]
        first = [by_id[i['movementId']] for i in blocks[0]['items'] if i['movementId'] in by_id]
        if compounds and not any(c.compound for c in first):
            problems.append(('compounds_first', 'blocks[0] should start the %s plan with a compound movement (one '
                                                'marked "compound" in the list, for example %s)'
                             % (GOAL_WORDS[rules.goal][0], compounds[0].name)))
    return problems


FIT_REMOVALS = 2          # fit_length removes at most this many movements or blocks from a plan that is too long


def fit_length(plan, candidates, rules, check=None):
    """A copy of the plan whose block rounds are changed, one round at a time and within the goal's rounds (a core
    finisher within its own limits; a block with a warm-up set keeps warm_up_rounds), until its estimated length is
    inside the range. A plan still too long at the fewest rounds also loses up to FIT_REMOVALS movements or whole
    blocks (never the first block, a block's lead movement or a warm-up movement), fitting the rounds again. Of the
    results that pass `check` (plan -> True when every rule passes; None: all pass) the one that takes out the
    fewest main movements (core finisher movements are optional) wins, then the fewest removals, then the one
    nearest the middle of the range. None when nothing works. Otherwise movements, reps, rests and modes stay as
    the model chose them; the caller checks the result with every rule again. Only with Daily Lift settings."""
    if getattr(rules, 'settings', None) is None or not plan.get('blocks'):
        return None
    fine = check or (lambda p: True)
    out = _fit_rounds(plan, candidates, rules)
    if out is not None and fine(out):
        return out
    if estimate_minutes(plan, rules) <= rules.duration_min[1]:
        return None
    target = (rules.duration_min[0] + rules.duration_min[1]) * 30.0
    finisher_ids = {c.movement_id for c in candidates if c.finisher}
    before = collections.Counter(i['movementId'] for b in plan['blocks'] for i in b['items'])
    layer, seen, found = [json.loads(json.dumps(plan))], set(), []
    for removals in range(1, FIT_REMOVALS + 1):
        following = []
        for base in layer:
            for trial in _removals(base):
                key = plan_digest(trial)
                if key in seen:
                    continue
                seen.add(key)
                following.append(trial)
                fitted = _fit_rounds(trial, candidates, rules)
                if fitted is None or not fine(fitted):
                    continue
                gone = before - collections.Counter(i['movementId'] for b in fitted['blocks'] for i in b['items'])
                main = sum(n for m, n in gone.items() if m not in finisher_ids)
                gap = abs(plans.estimate_seconds(fitted, *pace(rules)) - target)
                found.append((main, removals, gap, len(found), fitted))
        layer = following
    return min(found)[4] if found else None


# ------------------------------------------------------------------------------------------------ tiers
LOWER_TITLE_SUFFIX = ' (lighter)'
LOWER_MIN_MINUTES = 15


LOWER_SPREAD = 4            # minutes either side of share x the full plan's length
LOWER_GAP = 3               # the lighter version is at least this many minutes shorter than the full one


def tier_rules(rules, share, full_minutes=None):
    """PlanRules for the lighter version of a day: the same rules with the length range around `share` of the full
    plan's minutes (LOWER_SPREAD either side, at least LOWER_MIN_MINUTES, at least LOWER_GAP shorter than the full
    plan; without full_minutes, `share` of the day's range), and as few as one block and two movements (it keeps the
    full plan's first blocks). `derived` marks a plan cut from a checked one. An empty range (lo > hi) means the full
    plan is too short to have a lighter version."""
    out = copy.copy(rules)
    low, high = rules.duration_min
    if full_minutes:
        center = int(round(full_minutes * share))
        lo = max(LOWER_MIN_MINUTES, center - LOWER_SPREAD)
        out.duration_min = [lo, min(max(lo + 2 * LOWER_SPREAD, center + LOWER_SPREAD), full_minutes - LOWER_GAP)]
    else:
        lo = max(LOWER_MIN_MINUTES, int(round(low * share)) - 3)
        out.duration_min = [lo, max(lo + 6, int(round(high * share)))]
    out.blocks = [1, rules.blocks[1]]
    out.movements = [min(2, rules.movements[0]), rules.movements[1]]
    out.derived = True
    return out


def lighten_modes(plan):
    """The lighter version's modes: no drop sets, eccentric or chains; the last burnout stays, the others go;
    warm-up sets and spotter stay."""
    out = json.loads(json.dumps(plan))
    burnouts = []
    for block in out['blocks']:
        for item in block['items']:
            if item.get('lastSet') == 'dropSet':
                item['lastSet'] = 'none'
            for key in ('eccentric', 'chains'):
                if item.get(key) is True:
                    item[key] = False
            if item.get('lastSet') == 'burnout':
                burnouts.append(item)
    for item in burnouts[:-1]:
        item['lastSet'] = 'none'
    return out


def lower_tier(plan, candidates, rules, lower_rules, check=None):
    """The lighter version of a checked plan (model format): every movement stays, in its order, with
    lighten_modes, fewer rounds (block rounds within the goal; a block with a warm-up set keeps warm_up_rounds) and,
    when that is not enough, fewer blocks from the end (core finisher blocks first, never the first block), fitted
    into lower_rules' length; as a last resort fit_length takes single movements out. `check(plan)` -> True when
    every rule passes. None when no version fits (the day then has no lighter version)."""
    if getattr(lower_rules, 'settings', None) is None or not plan.get('blocks') or \
            lower_rules.duration_min[0] > lower_rules.duration_min[1]:
        return None
    fine = check or (lambda p: True)
    finisher_ids = {c.movement_id for c in candidates if c.finisher}
    light = lighten_modes(plan)
    trial = light
    while True:
        fitted = _fit_rounds(trial, candidates, lower_rules)
        if fitted is not None and fine(fitted):
            return fitted
        blocks = trial['blocks']
        if len(blocks) <= 1:
            break
        finishers = [n for n, b in enumerate(blocks) if n and b['items']
                     and all(i['movementId'] in finisher_ids for i in b['items'])]
        trial = json.loads(json.dumps(trial))
        del trial['blocks'][finishers[-1] if finishers else len(blocks) - 1]
    return fit_length(light, candidates, lower_rules, check=fine)


def title_lower(plan):
    """The lighter version's title: the saved title plus LOWER_TITLE_SUFFIX when it still fits."""
    title = plan.get('title') or ''
    if title.endswith(LOWER_TITLE_SUFFIX) or len(title) + len(LOWER_TITLE_SUFFIX) > plans.TITLE_MAX:
        return plan
    return dict(plan, title=title + LOWER_TITLE_SUFFIX)


def _removals(plan):
    """Copies of the plan with one movement or one whole block taken out: never the first block, never a block's
    first movement (its lead lift) or a movement with a warm-up set; later blocks and later movements first."""
    out = []
    for b in range(len(plan['blocks']) - 1, -1, -1):
        items = plan['blocks'][b]['items']
        for i in range(len(items) - 1, 0, -1):
            if items[i].get('warmUpSet') is not True:
                trial = json.loads(json.dumps(plan))
                del trial['blocks'][b]['items'][i]
                out.append(trial)
        if b > 0:
            trial = json.loads(json.dumps(plan))
            del trial['blocks'][b]
            out.append(trial)
    return out


def _fit_rounds(plan, candidates, rules):
    """fit_length by block rounds alone."""
    finisher_ids = {c.movement_id for c in candidates if c.finisher}
    warm_rounds = warm_up_rounds(rules) if getattr(rules, 'modes', False) else 0
    low, high = rules.duration_min
    target = (low + high) * 30.0                                 # the middle of the range, in seconds
    out = json.loads(json.dumps(plan))
    blocks = out['blocks']

    def limits(block):
        warm = warm_rounds if any(i.get('warmUpSet') is True for i in block['items']) else 0
        if block['items'] and all(i['movementId'] in finisher_ids for i in block['items']):
            most = max(FINISHER_ROUNDS[0], min(FINISHER_ROUNDS[1], rules.max_rounds,
                                               FINISHER_SETS // len(block['items'])))
            return max(FINISHER_ROUNDS[0], warm), max(most, warm)
        return max(rules.min_rounds, warm), rules.max_rounds

    def allowed(candidate):
        counts = collections.Counter()
        for block in candidate['blocks']:
            for item in block['items']:
                counts[item['movementId']] += block['rounds']
        return (sum(counts.values()) <= rules.max_sets
                and all(n <= rules.max_sets_per_movement for n in counts.values()))
    for _ in range(4 * len(blocks) * (plans.ROUNDS[1] - plans.ROUNDS[0] + 1)):
        minutes = estimate_minutes(out, rules)
        if low <= minutes <= high:
            return out
        step = 1 if minutes < low else -1
        best = None
        for index, block in enumerate(blocks):
            fewest, most = limits(block)
            rounds = block['rounds'] + step
            if not fewest <= rounds <= most:
                continue
            trial = json.loads(json.dumps(out))
            trial['blocks'][index]['rounds'] = rounds
            if not allowed(trial):
                continue
            gap = abs(plans.estimate_seconds(trial, *pace(rules)) - target)
            if best is None or gap < best[0]:
                best = (gap, trial)
        if best is None:
            return None
        out = best[1]
        blocks = out['blocks']
    return None


def name_the_day(plan, rules):
    """With a split day the title names the day: "<Day>: <title>" unless the title already has the day's name."""
    if not getattr(rules, 'day', None):
        return plan
    label = rules.day['label']
    title = plan['title'].strip()
    if label.lower() in title.lower():
        return plan
    named = '%s: %s' % (label, title)
    if len(named) > plans.TITLE_MAX:
        named = named[:plans.TITLE_MAX].rsplit(' ', 1)[0].rstrip(' :,-')
    return dict(plan, title=named)


def title_room(rules):
    """How long the model's own title may be, so the saved title (prefix, day, title) fits plans.TITLE_MAX."""
    prefix = (getattr(rules, 'title_prefix', '') or '').strip()
    if not prefix:
        return plans.TITLE_MAX
    room = plans.TITLE_MAX - len(prefix) - 2
    day = getattr(rules, 'day', None)
    if day:
        room -= len(day['label']) + 3
    return max(20, room)


def title_the_plan(plan, rules):
    """The title the Daily Lift is saved with: policy.title_prefix, then the day (when the model's title lacks it),
    then the model's title: "Daily Lift: Push \u2014 Chest, Shoulders & Triceps". Without a prefix: name_the_day.
    Cut at a word when longer than plans.TITLE_MAX."""
    prefix = (getattr(rules, 'title_prefix', '') or '').strip()
    if not prefix:
        return name_the_day(plan, rules)
    title = plan['title'].strip()
    if title.lower().startswith(prefix.lower()):
        title = title[len(prefix):].lstrip(' :-\u2014\u2013')
    day = getattr(rules, 'day', None)
    if day and title and day['label'].lower() not in title.lower():
        title = '%s \u2014 %s' % (day['label'], title)
    named = '%s: %s' % (prefix, title) if title else prefix
    if len(named) > plans.TITLE_MAX:
        named = named[:plans.TITLE_MAX].rsplit(' ', 1)[0].rstrip(' :,-\u2014\u2013')
    return dict(plan, title=named)


def pace(rules):
    """(seconds per set besides its reps, seconds per rep) of these rules; the builder's formula without rules."""
    if rules is None:
        return plans.SETUP_SECONDS, plans.SECONDS_PER_REP
    return (getattr(rules, 'set_seconds', plans.SETUP_SECONDS) or plans.SETUP_SECONDS,
            getattr(rules, 'rep_seconds', plans.SECONDS_PER_REP) or plans.SECONDS_PER_REP)


def estimate_minutes(plan, rules=None):
    """Minutes at the rules' pace (policy.set_seconds / policy.rep_seconds); the builder's formula without rules."""
    return int(round(plans.estimate_seconds(plan, *pace(rules)) / 60.0))


def builder_minutes(plan):
    """Minutes by the companion builder's own formula: what the trainer shows unless the plan says otherwise."""
    return int(round(plans.estimate_seconds(plan) / 60.0))


def server_item(item, rules=None):
    out = {'movementId': item['movementId'], 'reps': int(item['reps']), 'restSec': int(item['restSec'])}
    if getattr(rules, 'modes', False):
        for key in ('warmUpSet', 'eccentric', 'chains', 'spotter'):
            if item.get(key) is True:
                out[key] = True
        if item.get('lastSet') in plans.LAST_SETS:
            out['lastSet'] = item['lastSet']
    return out


def server_plan(plan, rules=None):
    """The plan as the MCP server's plan tools take it (an empty description is left out). With rules: their mode
    fields (policy.modes; only the ones that are set) and, with policy.send_duration, durationSec at their pace."""
    out = {'title': plan['title'].strip()}
    if plan.get('description', '').strip():
        out['description'] = plan['description'].strip()
    out['blocks'] = [{'rounds': int(b['rounds']), 'restSec': int(b['restSec']),
                      'items': [server_item(i, rules) for i in b['items']]} for b in plan['blocks']]
    if getattr(rules, 'send_duration', False):
        seconds = plans.estimate_seconds(out, *pace(rules))
        low = plans.estimate_seconds(out)
        high = plans.estimate_seconds(out, setup=plans.SLOWEST_SET_SECONDS)
        out['durationSec'] = int(round(min(max(seconds, low), high) / 60.0)) * 60
    return out


def plan_digest(plan):
    return hashlib.sha256(json.dumps(plan, sort_keys=True, separators=(',', ':'), ensure_ascii=True)
                          .encode('ascii')).hexdigest()


def plan_shape(plan, rules=None):
    """Counts only (for the run log): no title, no ids. estimatedMin is at the rules' pace."""
    blocks = plan.get('blocks') or []
    items = [i for b in blocks for i in b.get('items') or []]
    return {'blocks': len(blocks), 'items': len(items),
            'workingSets': sum((b.get('rounds') or 1) * len(b.get('items') or []) for b in blocks),
            'movements': len(set(i.get('movementId') for i in items)), 'estimatedMin': estimate_minutes(plan, rules),
            'builderMin': builder_minutes(plan),
            'warmUpSets': sum(1 for i in items if i.get('warmUpSet') is True),
            'burnouts': sum(1 for i in items if i.get('lastSet') == 'burnout'),
            'dropSets': sum(1 for i in items if i.get('lastSet') == 'dropSet'),
            'modeMovements': sum(1 for i in items if any(i.get(k) is True for k in ('eccentric', 'chains', 'spotter')))}
