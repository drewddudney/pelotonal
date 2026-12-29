"""What friends share with each other: written so that Swonal's Swocial feed shows it too, and read with care.

A post is public. So it has the nickname a person chose for it and what the workout came to, never the name in the
household, a heart rate, a weight of the body or anything about the home.
The form is that of Swocial (github.com/brombomb/swonal-ui, MIT): kind 30101 for a workout, 30102 for a workout plan, 7 for
a reaction, 5 to take something back.
"""
import hashlib
import json
import re
import time
import unicodedata

from . import nostr, starter
from .checks import FREE_LIFTS, REST, BadRequest, number, when

WORKOUT, PLAN, REACTION, GONE = 30101, 30102, 7, 5
APP, SWONAL = 'pelotonal', 'swonal'
EMOJI = ('💪', '🔥', '🏆')
METERS_PER_MILE = 1609.344
MOST_NAME, MOST_TITLE, MOST_WORDS, MOST_BESTS = 32, 80, 400, 12

# Our movements under the name they have in Swonal, where the same movement is there. Its import goes by names.
NAMES = {
    'bench-press': 'Bench Press', 'bar-bench-press': 'Barbell Bench Press', 'chest-fly': 'Bench Chest Fly',
    'standing-press': 'Standing Chest Press', 'one-arm-press': 'Single-Arm Chest Press', 'standing-fly': 'Middle Chest Fly',
    'overhead-press': 'Standing Overhead Press', 'seated-press': 'Seated Overhead Press',
    'bar-overhead-press': 'Standing Barbell Overhead Press', 'lateral-raise': 'Single-Arm Cable Lateral Raise',
    'front-raise': 'Front Raise', 'pressdown': 'Tricep Extension', 'overhead-extension': 'Overhead Tricep Extension',
    'skull-crusher': 'Barbell Skull Crusher', 'push-up': 'Push-Up', 'seated-row': 'Seated Cable Row',
    'bent-row': 'Bent-Over Barbell Row', 'one-arm-row': 'Single-Arm Bent Over Row', 'lat-pulldown': 'Lat Pulldown',
    'alt-pulldown': 'Alternating Neutral-Grip Lat Pulldown', 'straight-arm-pulldown': 'Barbell Straight Arm Pulldown',
    'face-pull': 'Face Pull', 'reverse-fly': 'Standing Reverse Fly', 'upright-row': 'Upright Row', 'shrug': 'Cable Shrug',
    'biceps-curl': 'Bicep Curl', 'alt-curl': 'Alternating Biceps Curl', 'bar-curl': 'Barbell Bicep Curl',
    'hammer-curl': 'Hammer Curl', 'goblet-squat': 'Goblet Squat', 'front-squat': 'Barbell Front Squat',
    'sumo-squat': 'Mini Sumo Squat', 'split-squat': 'Resisted Split Squat', 'reverse-lunge': 'Resisted Alternating Lunge',
    'lateral-lunge': 'Lateral Lunge', 'deadlift': 'Barbell Deadlift', 'romanian-deadlift': 'Romanian Deadlift',
    'single-leg-deadlift': 'Single-Leg RDL', 'hip-thrust': 'Barbell Hip Thrust', 'glute-bridge': 'Barbell Lying Glute Bridge',
    'pull-through': 'Cable Pull-Through', 'calf-raise': 'Standing Calf Raise', 'leg-curl': 'Prone Bench Hamstring Curl',
    'kickback': 'Standing Straight Leg Glute Kickback', 'hip-abduction': 'Standing Hip Abduction',
    'pallof-press': 'Pallof Press', 'high-chop': 'Standing Woodchopper', 'low-lift': 'Standing Lift', 'rotation': 'Middle Chop',
    'kneeling-crunch': 'Kneeling Cable Crunch', 'squat': 'Bodyweight Squat', 'plank': 'Pillar Bridge',
    'side-plank': 'Lateral Bridge', 'dead-bug': 'Dead Bug', 'bird-dog': 'Bird Dog', 'crunch': 'Crunch',
    'mountain-climber': 'Mountain Climber', 'jumping-jack': 'Jumping Jack', 'cat-cow': 'Cat-Cow'}
# Swonal's words for the handles and the weight modes both programs have.
HANDLES = {'Handles': 'HANDLES', 'StraightBar': 'BAR', 'Rope': 'ROPE', 'AnkleStraps': 'ANKLE_STRAPS'}
MODES = {'eccentric': 'eccentric', 'chains': 'chains', 'spotter': 'spotter', 'burnout': 'burnout'}
SAFE_POUNDS = 10            # Swonal lifts a planned weight as it is written; ours are never shared


class Unknown(ValueError):
    """A shared workout with movements this household does not have."""

    def __init__(self, names):
        super().__init__('This workout needs movements you do not have: %s' % ', '.join(names))


def plain(value, longest, otherwise=''):
    """Text of a stranger as one short line, without signs that hide or turn other text."""
    if not isinstance(value, str):
        return otherwise
    value = ''.join(' ' if each.isspace() else each for each in value[:longest * 8]
                    if each.isspace() or unicodedata.category(each) not in ('Cc', 'Cf', 'Cs', 'Co', 'Cn'))
    value = ' '.join(value.split())
    return (value[:longest - 1].rstrip() + '…' if len(value) > longest else value) or otherwise


def whole(value, most):
    """A number of a stranger, 0 when it is none or makes no sense."""
    return round(value) if number(value) and 0 <= value <= most else 0


# ---------------------------------------------------------------- writing
def _place(secret, kind, ident):
    """The same for the same workout, so that a second post replaces the first. Says nothing about the household."""
    return hashlib.sha256(secret + ('%s:%s' % (kind, ident)).encode()).hexdigest()[:32]


def _post(secret, kind, what, place, title, content, at):
    tags = [['d', '%s-%s-%s' % (APP, what, place)], ['t', APP], ['t', what], ['app', APP], ['title', title]]
    return nostr.event(secret, kind, tags, json.dumps(content, ensure_ascii=False), at)


def _finished(secret, nickname, ident, title, seconds, ended, at, words, **more):
    place = _place(secret, 'finished', ident)
    return _post(secret, WORKOUT, 'workout', place, title, {
        'type': 'workout_completion', 'sessionId': place, 'userName': nickname, 'routineName': title, 'templateName': title,
        'totalVolumeLb': 0, 'totalSets': 0, 'setsCount': 0, 'repsCount': 0, 'prCount': 0, 'durationSec': int(seconds),
        'prs': [], 'summaryText': words, 'completedAt': ended, 'app': APP, **more}, at)


def workout(secret, nickname, done, at=None):
    """`done` is the summary of a finished workout."""
    groups = [group for group in done['movementSets'] if group['movementId'] != REST]
    sets, pounds = sum(len(group['sets']) for group in groups), round(done['totalVolume'])
    bests = list(dict.fromkeys(group['movementName'] for group in groups if any(line.get('prs') for line in group['sets'])))[:MOST_BESTS]
    title = plain(done['name'], MOST_TITLE, 'Free Lift' if done['workoutId'] in FREE_LIFTS else 'Workout')
    return _finished(secret, nickname, done['id'], title, done['duration'], done['endTime'], at,
                     'Completed %s: %s lb across %d sets! 💪' % (title, format(pounds, ','), sets),
                     totalVolumeLb=pounds, totalSets=sets, setsCount=sets, repsCount=done['totalReps'], prCount=len(bests), prs=bests)


def ride(secret, nickname, done, at=None):
    """`done` is a ride as the bike sent it. For Swonal it is a workout without sets."""
    seconds, meters = done['durationMs'] // 1000, done.get('distanceMeters') or 0
    title = plain(done.get('title'), MOST_TITLE, 'Bike Ride')
    miles, more = round(meters / METERS_PER_MILE, 2), {'rideMeters': round(meters)}
    if done.get('workJoules') and done.get('measuredMs'):
        more['rideWatts'] = round(done['workJoules'] / (done['measuredMs'] / 1000))
    if done.get('averageCadence'):
        more['rideCadence'] = round(done['averageCadence'])
    return _finished(secret, nickname, 'ride:' + done['id'], title, seconds, done['completedAt'], at,
                     'Rode %s miles in %d minutes! 💪' % (miles, round(seconds / 60)), activity='ride', **more)


def _equipment(move):
    """What Swonal calls the thing in the hands. One it has no word for is still held like handles."""
    return HANDLES.get((move.get('onMachineInfo') or {}).get('accessory'), 'HANDLES') if move['onMachine'] else 'BODYWEIGHT'


def _as_built(item):
    """An item the way somebody would ask for it: "only the first set is a warm-up" without "some set is a warm-up" beside it."""
    once = {'name', 'warmUp' if item['warmUpSet'] else None, item['lastSet']}
    return {**{key: value for key, value in item.items() if value and key not in once}, 'restSec': item['restSec']}


def plan(secret, nickname, body, catalog, at=None):
    """An own workout for others to try. No weight goes along."""
    from companion import builder
    keys = _keys()
    blocks = [block for block in builder.blocks_from_workout(body) if block['items']]        # one that is only a rest is nothing to do
    shown, used = [], {}
    for block in blocks:
        items = []
        for item in block['items']:
            move = used[item['movementId']] = catalog[item['movementId']]
            handle = HANDLES.get((move.get('onMachineInfo') or {}).get('accessory')) if move['onMachine'] else None
            items.append({
                'exerciseId': move['id'], 'sets': block['rounds'], 'targetReps': item['reps'] or 10,
                'mode': next((MODES[key] for key in MODES if item[key]), 'standard'), 'modifierPct': 0,
                'targetWeightLb': SAFE_POUNDS, 'autoWeight': True, 'accessory': handle if handle != 'ANKLE_STRAPS' else None,
                'targetSeconds': item['seconds'], 'setTargets': None, 'note': None})
        rests = [item['restSec'] for item in block['items']]
        shown.append({'blockType': 'STRAIGHT_SET' if len(items) == 1 else 'SUPERSET' if len(items) == 2 else 'CIRCUIT',
                      'restSeconds': max(rests, default=0), 'items': items})
    refs = [{'id': ident, 'name': NAMES.get(keys.get(ident)) or move['name'], 'ownName': move['name'],
             'muscleGroup': (move.get('muscleGroups') or [''])[0],
             'accessory': _equipment(move)} for ident, move in used.items()]
    title = plain(body['title'], MOST_TITLE, 'Workout')
    exact = [{'rounds': block['rounds'], 'items': [_as_built(item) for item in block['items']]} for block in blocks]
    place = _place(secret, 'plan', body['id'])
    return _post(secret, PLAN, 'routine', place, title, {
        'type': 'routine_share', 'templateId': place, 'name': title, 'description': plain(body.get('description'), MOST_WORDS),
        'authorName': nickname, 'blocks': shown, 'exercises': refs, 'app': APP, 'exactBlocks': exact}, at)


def reaction(secret, post, emoji, at=None):
    """Swonal's two programs read the content, others the tags."""
    return nostr.event(secret, REACTION, [['e', post['id']], ['p', post['pubkey']], ['k', str(post['kind'])]],
                       json.dumps({'emoji': emoji, 'targetEventId': post['id'], 'targetPubkey': post['pubkey']}, ensure_ascii=False), at)


def take_back(secret, own, at=None):
    """Asks the relays to forget these posts (NIP-09). Most do; nobody can make them."""
    tags = []
    for post in own:
        tags.append(['e', post['id']])
        if post['kind'] in (WORKOUT, PLAN):
            tags.append(['a', '%d:%s:%s' % (post['kind'], post['pubkey'], nostr.tag(post, 'd'))])
    tags += [['k', str(kind)] for kind in sorted({post['kind'] for post in own})]
    return nostr.event(secret, GONE, tags, '', at)


# ---------------------------------------------------------------- reading
def _content(event):
    try:
        found = json.loads(event['content'])
    except (ValueError, RecursionError):
        return None
    return found if isinstance(found, dict) else None


def place(event):
    """Where a post belongs: a new one with the same place replaces the old one. For a reaction: to what it is."""
    if event['kind'] == REACTION:
        return nostr.tag(event, 'e')
    return nostr.tag(event, 'd')


def taken_back(event):
    """(ids, places) this request wants gone. Only posts of the same person count."""
    ids = {each[1] for each in event['tags'] if len(each) > 1 and each[0] == 'e' and nostr.HEX.fullmatch(each[1])}
    places = set()
    for each in event['tags']:
        kind, _, rest = (each[1] if len(each) > 1 and each[0] == 'a' else '').partition(':')
        owner, _, where = rest.partition(':')
        if kind in (str(WORKOUT), str(PLAN)) and owner == event['pubkey'] and where:
            places.add((int(kind), where))
    return ids, places


def emoji_of(event):
    """One of our three signs, None for everything else."""
    found = _content(event)
    said = (found or {}).get('emoji') if found else event['content']
    return next((each for each in EMOJI if isinstance(said, str) and said.strip().rstrip('\ufe0f') == each), None)


def author_of(event):
    """The nickname a post was written under."""
    found = _content(event) or {}
    return plain(found.get('userName') if event['kind'] == WORKOUT else found.get('authorName'), MOST_NAME)


def _at(event, found):
    """When it was finished. A post may come later, when the server was offline, but never before."""
    try:
        ended = when(found.get('completedAt')).timestamp()
    except BadRequest:
        ended = 0
    seconds = ended if 0 <= event['created_at'] - ended <= 30 * 86400 else event['created_at']
    return time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime(seconds))


def read(event):
    """What the page shows of a post, None when it is nothing for it."""
    found = _content(event)
    if found is None:
        return None
    app = nostr.tag(event, 'app')
    row = {'app': {APP: 'Pelotonal', SWONAL: 'Swonal'}.get(app, ''), 'at': _at(event, found)}
    if event['kind'] == PLAN and found.get('type') == 'routine_share':
        refs = [ref for ref in found['exercises'] if isinstance(ref, dict)] if isinstance(found.get('exercises'), list) else []
        names = [plain(ref.get('ownName') if app == APP else ref.get('name'), MOST_TITLE) for ref in refs[:60]]
        return {**row, 'kind': 'plan', 'title': plain(found.get('name'), MOST_TITLE, 'Workout'),
                'words': plain(found.get('description'), MOST_WORDS), 'moves': [name for name in names if name]}
    if event['kind'] != WORKOUT or found.get('type') != 'workout_completion':
        return None
    sets = whole(found.get('setsCount'), 1000) or whole(found.get('totalSets'), 1000)
    row.update(title=plain(found.get('routineName') or found.get('templateName'), MOST_TITLE, 'Workout'),
               seconds=whole(found.get('durationSec'), 86400))
    if app == APP and found.get('activity') == 'ride':
        return {**row, 'kind': 'ride', 'miles': round(whole(found.get('rideMeters'), 1e6) / METERS_PER_MILE, 1),
                'watts': whole(found.get('rideWatts'), 3000), 'cadence': whole(found.get('rideCadence'), 300)}
    bests = found['prs'] if isinstance(found.get('prs'), list) else []
    return {**row, 'kind': 'workout', 'pounds': whole(found.get('totalVolumeLb'), 1e6), 'sets': sets,
            'reps': whole(found.get('repsCount'), 100000),
            'bests': [name for name in (plain(each, MOST_TITLE) for each in bests[:MOST_BESTS]) if name]}


# ---------------------------------------------------------------- a shared workout becomes an own one
def _keys():
    return {row['id']: row['key'] for row in starter.source_movements()}


def _same_equipment(hits, accessory, catalog):
    """Of movements with a fitting name the one with the same equipment. A cable is never taken for none, or none for a cable."""
    if accessory not in ('BODYWEIGHT', *HANDLES.values()):
        return hits[0] if hits else None
    return next((each for each in hits if _equipment(catalog[each]) == accessory), None) or next(
        (each for each in hits if catalog[each]['onMachine'] == (accessory != 'BODYWEIGHT')), None)


def _finder(event, found, catalog):
    """A function that finds our movement for one of theirs, and the names it did not find."""
    spoken = lambda name: ' '.join(re.sub('[^a-z0-9]+', ' ', name.lower()).split()) if isinstance(name, str) else ''
    usable = [row for row in catalog.values() if row['id'] != REST and row.get('publishState') == 'published']
    ours = {spoken(row['name']): row['id'] for row in usable}
    theirs = {spoken(NAMES[row['key']]): row['id'] for row in starter.source_movements()
              if row['key'] in NAMES and row['id'] in catalog}
    own, refs, missing = nostr.tag(event, 'app') == APP, {}, []
    for ref in found['exercises'] if isinstance(found.get('exercises'), list) else []:
        if isinstance(ref, dict) and isinstance(ref.get('id'), str):
            refs.setdefault(ref['id'], ref)

    def find(ident):
        if own and isinstance(ident, str) and ident in catalog and ident != REST:
            return ident
        ref = refs.get(ident) if isinstance(ident, str) else None
        said = spoken((ref or {}).get('name'))
        # "Reverse Lunge" and "Glute Bridge" are other movements there, so our own names count only for our own posts.
        hits = [own and ours.get(spoken((ref or {}).get('ownName'))), theirs.get(said),
                said not in map(spoken, ('Reverse Lunge', 'Glute Bridge')) and ours.get(said)]
        hit = _same_equipment([each for each in hits if each], (ref or {}).get('accessory'), catalog)
        if not hit:
            missing.append(plain((ref or {}).get('name'), MOST_TITLE, 'one without a name'))
        return hit or REST
    return find, missing


def _exact(blocks, find, _catalog):
    for block in blocks:
        yield {'rounds': block['rounds'], 'items': [dict(item, movementId=find(item['movementId'])) for item in block['items']]}


def _theirs(blocks, find, catalog):
    """Swonal's blocks: a straight one does all sets of a movement before the next, the others go round."""
    for block in blocks:
        items = [item for item in block.get('items') or [] if isinstance(item, dict)]
        rest = min(whole(block.get('restSeconds'), 3600), 600)
        rows = []
        for item in items:
            targets = [each for each in item.get('setTargets') or [] if isinstance(each, dict)]
            first = targets[0] if targets else {}
            seconds = whole(first.get('seconds') or item.get('targetSeconds'), 3600)
            reps = whole(first.get('reps') or item.get('targetReps'), 1000)
            goal = {'seconds': min(max(seconds, 5), 600)} if seconds else {'reps': min(max(reps or 10, 1), 100)}
            mode = item.get('mode')
            row = min(max(len(targets) or whole(item.get('sets'), 100), 1), 10), {
                'movementId': find(item.get('exerciseId')), **goal, **({mode: True} if mode in MODES else {})}
            # There a movement for one side stands twice, once for each. Here the trainer changes sides by itself.
            if not (rows and rows[-1] == row and catalog[row[1]['movementId']]['isTwoSided']):
                rows.append(row)
        if block.get('blockType') in ('SUPERSET', 'CIRCUIT') and rows:
            yield {'rounds': max(rounds for rounds, _ in rows),
                   'items': [dict(row, restSec=rest if at == len(rows) - 1 else 0) for at, (_, row) in enumerate(rows)]}
        else:
            for rounds, row in rows:
                yield {'rounds': rounds, 'items': [dict(row, restSec=rest)]}


def _possible(item, movement):
    """Without the weight modes this movement must not have."""
    machine = movement.get('onMachineInfo') or {}
    off = {mode for mode in ('eccentric', 'chains', 'spotter', 'burnout', 'dropSet')
           if not movement['onMachine'] or machine.get(mode.replace('Set', 'Sets') + 'Disabled')}
    return {key: value for key, value in item.items() if key not in off and not (key == 'lastSet' and value in off)}


def adopt(event, author, catalog, uid, ident):
    """The shared workout as one of `uid`. Refuses the whole when one movement is not here, so nothing else is lifted instead."""
    from companion import builder
    found = _content(event) or {}
    find, missing = _finder(event, found, catalog)
    exact = nostr.tag(event, 'app') == APP and isinstance(found.get('exactBlocks'), list)
    try:
        blocks = list((_exact if exact else _theirs)(found['exactBlocks'] if exact else found.get('blocks') or [], find, catalog))
        if missing:
            raise Unknown(list(dict.fromkeys(missing)))
        blocks = [dict(block, items=[_possible(item, catalog[item['movementId']]) for item in block['items']]) for block in blocks]
        title = plain(found.get('name'), MOST_TITLE, 'Workout')
        words = plain(found.get('description'), MOST_WORDS)
        return builder.expand({'title': '%s (from %s)' % (title, author), 'description': words, 'blocks': blocks}, catalog, uid, ident)
    except builder.BuilderError as error:
        raise ValueError(str(error)) from None
    except (KeyError, TypeError, AttributeError):
        raise ValueError('This shared workout cannot be read') from None
