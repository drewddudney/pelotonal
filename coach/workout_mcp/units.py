"""Units: the one place that decides what a weight number means.

Companion API v2 adds a `units` object to every recorded set: perMotorLb, displayedLb (what the trainer shows: per
handle, or the whole bar for a straight bar), volumeLb, weightBasis (what the raw recorded weight was) and repsPerSide
(one count per side, for one-sided movements). Older companions send only weightLb, whose meaning can differ by
accessory and by where the row came from (an imported history row may count a bar as a whole while a recent home row
counts one motor). This module never guesses a multiplier: without displayedLb it reports the number as recorded and
labels it "as-recorded".

Volume is reported as recorded by the trainer backend (it counts every motor in use).
"""

DISPLAYED = 'displayed'
AS_RECORDED = 'as-recorded'
MIXED = 'mixed'
MODE_FLAGS = ('dropSet', 'burnout', 'spotter', 'eccentric', 'chains')

NOTE_DISPLAYED = 'weightLb is what the trainer displays (per handle, or the whole bar for a straight bar)'
NOTE_AS_RECORDED = ('weightLb is as recorded; for some accessories older imported rows count both motors while '
                    'recent rows count one, so compare a movement only within one source')
NOTE_VOLUME = 'volumeLb counts every motor in use, as the trainer records it'


def number(value):
    """int/float (not bool, not NaN or infinite) or None."""
    if isinstance(value, bool) or not isinstance(value, (int, float)):
        return None
    if value != value or value in (float('inf'), float('-inf')):
        return None
    return value


def lb(value):
    """Pounds rounded for display: whole numbers stay ints, others keep one decimal."""
    value = number(value)
    if value is None:
        return None
    rounded = round(float(value), 1)
    return int(rounded) if rounded.is_integer() else rounded


def whole(value):
    value = number(value)
    return int(round(value)) if value is not None else None


def minutes(seconds):
    seconds = number(seconds)
    return int(round(seconds / 60.0)) if seconds is not None else None


def _normalised(item):
    norm = item.get('units')
    return norm if isinstance(norm, dict) else item


def set_weight(item):
    """(weightLb, basis) for one recorded set row from the companion."""
    displayed = number(_normalised(item).get('displayedLb'))
    if displayed is not None:
        return lb(displayed), DISPLAYED
    return lb(item.get('weightLb')), AS_RECORDED


def reps_per_side(item):
    """[side 1 reps, side 2 reps] when the companion knows them (one-sided movements), else None."""
    sides = _normalised(item).get('repsPerSide')
    if isinstance(sides, list) and sides and all(whole(x) is not None for x in sides):
        return [whole(x) for x in sides[:4]]
    return None


def set_modes(item):
    """Names of the training modes a recorded set used (read-only information)."""
    return [flag for flag in MODE_FLAGS if item.get(flag) is True]


def top_weight(sets_out, fallback=None):
    """Heaviest working set (warm-ups excluded when any working set has a weight)."""
    working = [s['weightLb'] for s in sets_out if s.get('weightLb') is not None and not s.get('warmUp')]
    anything = [s['weightLb'] for s in sets_out if s.get('weightLb') is not None]
    if working:
        return max(working)
    if anything:
        return max(anything)
    return lb(fallback)


def basis_of(bases):
    """One basis label for a list of per-set bases."""
    found = sorted(set(b for b in bases if b))
    if not found:
        return None
    return found[0] if len(found) == 1 else MIXED


def notes_for(basis):
    if basis == DISPLAYED:
        return [NOTE_DISPLAYED]
    if basis == MIXED:
        return [NOTE_DISPLAYED + ' where the server knows it; other weights are as recorded', NOTE_AS_RECORDED]
    return [NOTE_AS_RECORDED]
