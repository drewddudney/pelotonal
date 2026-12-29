"""Refusals with their HTTP answer, and the few checks every part needs."""
import json
import math
import unicodedata

from companion.companion_api import ApiError


class Refused(ApiError, ValueError):
    """Another answer than the wanted one: a status, words for people, and what else belongs to it."""

    def __init__(self, status, words, **more):
        super().__init__(status, words, {'WWW-Authenticate': 'Bearer'} if status == 401 else None, more)


def need(ok, words, status=400):
    if not ok:
        raise Refused(status, words)


def _constant(_):
    raise ValueError('not a number')


def _finite(text):
    value = float(text)
    if not math.isfinite(value):
        raise ValueError('number out of range')
    return value


def parse(raw):
    """JSON without NaN, and without half letters that nobody can write down again."""
    try:
        found = json.loads(raw.decode(), parse_constant=_constant, parse_float=_finite)
        if b'\\u' in raw:
            json.dumps(found, ensure_ascii=False).encode()
        return found
    except (ValueError, RecursionError):
        raise Refused(400, 'This is not JSON') from None


def dump(value):
    """One text per value, so that equal things compare equal."""
    return json.dumps(value, ensure_ascii=False, sort_keys=True, allow_nan=False, separators=(',', ':'))


def whole(value, what, low, high):
    need(type(value) is int and low <= value <= high, 'Invalid ' + what)
    return value


def label(value, what, longest, shortest=1):
    """One line of text without control characters."""
    need(isinstance(value, str) and shortest <= len(value.strip()) <= longest
         and not any(unicodedata.category(c) in ('Cc', 'Cs', 'Zl', 'Zp') for c in value),
         '%s has %d to %d characters' % (what, shortest, longest))
    return value.strip()


def person_of(key, people):
    need(isinstance(key, str) and key in people, 'Nobody in this home by that key')
    return key
