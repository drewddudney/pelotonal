"""Block setups: the gear and arm position a movement needs on the trainer, and the block rule of Daily Lift plans.

A movement's setup is its accessory (the gear) plus armHeight and armAngle ("high", "middle" or "low"), as a
companion API of version 2.1 or newer reports them in its movement catalog. The profile's blockSetup setting picks
the rule:
  same       every movement of a block has the same gear, arm height and arm angle; a movement whose arm position
             is unknown must be alone in its block
  same_gear  every movement of a block has the same gear
  any        no rule
The companion applies the same rule when it checks or saves a plan, and these messages use its wording, so a model
that repairs a plan reads the same sentence from both.

changes() counts what a plan makes the person do, the way the sets run: inside each block the items repeat round
after round, and every switch between two sets in a row that needs other gear is a gear swap, other arm height or
angle an arm move. Changes between blocks are counted apart (blockChanges).
"""
ARM_VALUES = ('high', 'middle', 'low')
RULES = ('same', 'same_gear', 'any')


def arm_value(value):
    if isinstance(value, str) and value.strip().lower() in ARM_VALUES:
        return value.strip().lower()
    return None


def setup_of(info):
    """{accessory, armHeight, armAngle} of a companion catalog entry (unknown parts are None)."""
    info = info if isinstance(info, dict) else {}
    accessory = info.get('accessory')
    accessory = ' '.join(accessory.split())[:40] if isinstance(accessory, str) and accessory.strip() else None
    return {'accessory': accessory, 'armHeight': arm_value(info.get('armHeight')),
            'armAngle': arm_value(info.get('armAngle'))}


def catalog_has_arms(catalog):
    """True when the companion's catalog carries arm positions at all (companion 2.1 or newer)."""
    return any(isinstance(info, dict) and 'armHeight' in info for info in (catalog or {}).values())


def key_of(setup, rule):
    if rule == 'same_gear':
        return (setup['accessory'],)
    return (setup['accessory'], setup['armHeight'], setup['armAngle'])


def known(setup, rule):
    return None not in key_of(setup, rule)


def describe(setup, rule='same'):
    if rule == 'same_gear':
        return setup['accessory'] or 'gear unknown'
    return '%s, arm height %s, arm angle %s' % (setup['accessory'] or 'gear unknown', setup['armHeight'] or 'unknown',
                                                setup['armAngle'] or 'unknown')


def label(setup):
    """A short label for prompts: "Handles, arms middle / angle middle"."""
    return '%s, arm height %s, arm angle %s' % (setup['accessory'] or 'gear unknown', setup['armHeight'] or 'unknown',
                                                setup['armAngle'] or 'unknown')


def _name(catalog, movement_id):
    info = catalog.get(movement_id) if isinstance(catalog, dict) else None
    name = info.get('name') if isinstance(info, dict) else None
    return ' '.join(name.split())[:60] if isinstance(name, str) and name.strip() else movement_id


def setup_problems(plan, catalog, rule):
    """Problems of a plan under a block setup rule, one per block, naming the block, its moves and their setups."""
    if rule not in ('same', 'same_gear'):
        return []
    errors = []
    what = 'gear and arm position' if rule == 'same' else 'gear'
    for b, block in enumerate((plan or {}).get('blocks') or []):
        if not isinstance(block, dict):
            continue
        moves = list(dict.fromkeys(item.get('movementId') for item in block.get('items') or []
                                   if isinstance(item, dict) and isinstance(item.get('movementId'), str)))
        if len(moves) < 2:
            continue
        rows = [(_name(catalog, m), setup_of(catalog.get(m))) for m in moves]
        unknown = [name for name, setup in rows if not known(setup, rule)]
        listed = '; '.join('%s (%s)' % (name, describe(setup, rule)) for name, setup in rows)
        if unknown:
            errors.append('blocks[%d]: %s %s no %s in the catalog, so %s must be alone in a block (block setup '
                          '"%s"); this block has: %s' % (
                              b, ', '.join(unknown), 'has' if len(unknown) == 1 else 'have',
                              'arm position' if rule == 'same' else 'gear', 'it' if len(unknown) == 1 else 'each',
                              rule, listed))
        elif len(set(key_of(setup, rule) for _, setup in rows)) > 1:
            errors.append('blocks[%d]: block setup "%s" means one %s per block, but this block mixes %s; split it '
                          'into blocks of one setup each' % (b, rule, what, listed))
    return errors


def block_setups(plan, catalog):
    """[{block, accessory, armHeight, armAngle, mixed}] per block: the setup of its first movement and whether any
    other movement of the block needs another one (gear or arm position)."""
    out = []
    for b, block in enumerate((plan or {}).get('blocks') or []):
        items = [i for i in (block or {}).get('items') or [] if isinstance(i, dict)]
        setups = [setup_of(catalog.get(i.get('movementId'))) for i in items]
        first = setups[0] if setups else setup_of(None)
        out.append(dict(first, block=b, mixed=len(set(key_of(s, 'same') for s in setups)) > 1))
    return out


def changes(plan, catalog):
    """{workingSets, gearSwaps, armMoves, blocksMixingGear, blocksMixingArms, blockChanges} of a plan."""
    sets = swaps = moves = mixed_gear = mixed_arms = between = 0
    previous = None
    for block in (plan or {}).get('blocks') or []:
        items = [i for i in (block or {}).get('items') or [] if isinstance(i, dict)]
        rounds = block.get('rounds', 1) if isinstance(block.get('rounds'), int) else 1
        setups = [setup_of(catalog.get(i.get('movementId'))) for i in items]
        if not setups:
            continue
        mixed_gear += len({s['accessory'] for s in setups}) > 1
        mixed_arms += len({(s['armHeight'], s['armAngle']) for s in setups}) > 1
        order = [s for _ in range(max(1, rounds)) for s in setups]
        sets += len(order)
        for one, two in zip(order, order[1:]):
            swaps += one['accessory'] != two['accessory']
            moves += (one['armHeight'], one['armAngle']) != (two['armHeight'], two['armAngle'])
        if previous is not None and key_of(previous, 'same') != key_of(setups[0], 'same'):
            between += 1
        previous = order[-1]
    return {'workingSets': sets, 'gearSwaps': swaps, 'armMoves': moves, 'blocksMixingGear': mixed_gear,
            'blocksMixingArms': mixed_arms, 'blockChanges': between}
