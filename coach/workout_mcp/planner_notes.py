"""Notes for the Daily Lift planner: what a person told their coach (the coach service's chat) that should shape their
coming workouts, for example "knees sore after lunges, go easy on them this week" or "more arm work". Python 3 stdlib
only.

One owner-only JSON file per profile, <state_dir>/notes/<profile ref>.json, so each person's notes reach only their
own plans. The coach service adds and removes notes; the runner reads the ones that count for the date it plans
(`from` <= date <= `until`) and puts them in the brief, and leaves out the candidate movements a note's `avoid` terms
name (never so many that too few movements are left).

A note: {"id": "n_3f9a1c", "text": "...", "avoid": ["lunges"], "prefer": ["biceps curl"], "from": "2032-12-11",
"until": "2032-12-17", "at": "2032-12-10T23:05:00Z", "source": "coach-chat", "messageId": "m_..."}
"""
import datetime as dt
import json
import os
import re
import secrets
import time

from .daily_state import ensure_dir, ref_of, write_private

VERSION = 1
MAX_KEPT = 40           # notes kept in one file, newest first (expired ones go on every write)
MAX_USED = 8            # notes the planner reads for one date, newest first
TEXT_MAX = 240
TERM_MAX = 40
TERMS_MAX = 6
DAYS_MAX = 60
DEFAULT_DAYS = 7
ID_RE = re.compile(r'^n_[0-9a-f]{6,16}$')
DATE_RE = re.compile(r'^\d{4}-\d{2}-\d{2}$')
SOURCES = ('coach-chat', 'app')


def path_of(state_dir, key):
    return os.path.join(state_dir, 'notes', '%s.json' % ref_of(key))


def now_iso(clock=time.time):
    return dt.datetime.fromtimestamp(clock(), dt.timezone.utc).strftime('%Y-%m-%dT%H:%M:%SZ')


def clean_text(text, limit=TEXT_MAX):
    """One line of plain text, at most `limit` characters ('' for anything else)."""
    if not isinstance(text, str):
        return ''
    text = ' '.join(text.replace('\u0000', ' ').split()).strip()
    if len(text) > limit:
        cut = text[:limit - 1]
        text = (cut[:cut.rfind(' ')] if ' ' in cut else cut).rstrip(' ,;:-') + '…'
    return text


def clean_terms(values):
    """At most TERMS_MAX different short terms (movement names or words like "lunges")."""
    out, seen = [], set()
    for value in values if isinstance(values, (list, tuple)) else []:
        term = clean_text(value, TERM_MAX).strip(' .,;:!?"\'')
        if term and term.lower() not in seen:
            seen.add(term.lower())
            out.append(term)
        if len(out) == TERMS_MAX:
            break
    return out


def _valid(note):
    return (isinstance(note, dict) and isinstance(note.get('id'), str) and ID_RE.match(note['id'])
            and isinstance(note.get('text'), str) and note['text']
            and all(isinstance(note.get(k), str) and DATE_RE.match(note[k]) for k in ('from', 'until'))
            and note['from'] <= note['until'])


def view(note):
    """A note as the API and the planner show it."""
    return {'id': note['id'], 'text': note['text'], 'avoid': list(note.get('avoid') or []),
            'prefer': list(note.get('prefer') or []), 'from': note['from'], 'until': note['until'],
            'at': note.get('at')}


def load(state_dir, key):
    """The profile's notes, newest first ([] when there is no file or it cannot be read)."""
    try:
        with open(path_of(state_dir, key), encoding='utf-8') as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return []
    if not isinstance(data, dict) or data.get('v') != VERSION:
        return []
    notes = [n for n in data.get('notes') or [] if _valid(n)]
    return sorted(notes, key=lambda n: n.get('at') or '', reverse=True)


def save(state_dir, key, notes, today):
    """Write the notes that have not expired by `today` (an ISO date), newest MAX_KEPT."""
    kept = [n for n in notes if _valid(n) and n['until'] >= today]
    kept = sorted(kept, key=lambda n: n.get('at') or '', reverse=True)[:MAX_KEPT]
    path = path_of(state_dir, key)
    ensure_dir(os.path.dirname(path))
    write_private(path, json.dumps({'v': VERSION, 'notes': kept}, ensure_ascii=False).encode('utf-8'))
    return kept


def new_note(text, avoid, prefer, first_day, days, source='coach-chat', message_id=None, clock=time.time,
             last_day_at_least=None):
    """A note that counts for the Daily Lifts from `first_day` (an ISO date) for `days` days (1 to DAYS_MAX; anything
    else is DEFAULT_DAYS), and at least until `last_day_at_least` when given (a note that starts on a day whose plan
    may never be made still reaches the next one). None when it says nothing (no text, no terms)."""
    text = clean_text(text)
    avoid, prefer = clean_terms(avoid), clean_terms(prefer)
    if not text:
        parts = (['leave out %s' % ', '.join(avoid)] if avoid else []) + (
            ['more %s' % ', '.join(prefer)] if prefer else [])
        text = clean_text('; '.join(parts).capitalize())
    if not text:
        return None
    if not isinstance(days, int) or isinstance(days, bool) or not 1 <= days <= DAYS_MAX:
        days = DEFAULT_DAYS
    first = dt.date.fromisoformat(first_day)
    last = (first + dt.timedelta(days=days - 1)).isoformat()
    if isinstance(last_day_at_least, str) and DATE_RE.match(last_day_at_least):
        last = max(last, last_day_at_least)
    return {'id': 'n_' + secrets.token_hex(4), 'text': text, 'avoid': avoid, 'prefer': prefer,
            'from': first.isoformat(), 'until': last,
            'at': now_iso(clock), 'source': source if source in SOURCES else 'coach-chat',
            'messageId': message_id if isinstance(message_id, str) else None}


def add(state_dir, key, note, today):
    """Add a note (a same-text note that has not expired is replaced: its dates are the new note's). Returns the
    note as saved."""
    notes = [n for n in load(state_dir, key) if n['text'].lower() != note['text'].lower()]
    save(state_dir, key, [note] + notes, today)
    return note


def remove(state_dir, key, ids, today):
    """Remove the notes with these ids; returns the removed ones (newest first)."""
    wanted = {i for i in ids or () if isinstance(i, str)}
    notes = load(state_dir, key)
    gone = [n for n in notes if n['id'] in wanted]
    if gone:
        save(state_dir, key, [n for n in notes if n['id'] not in wanted], today)
    return gone


def current(notes, today):
    """Notes that have not expired by `today`: what the person sees as remembered (newest first)."""
    return [n for n in notes if n['until'] >= today]


def for_date(notes, day):
    """The notes that count for the plan of `day` (newest first, at most MAX_USED)."""
    return [n for n in notes if n['from'] <= day <= n['until']][:MAX_USED]


# ------------------------------------------------------------------------------------------------ matching
def _words(text):
    out = []
    for word in re.findall(r'[a-z0-9]+', (text or '').lower()):
        if len(word) > 4 and word.endswith('es') and word[:-2].endswith(('ss', 'sh', 'ch', 'x')):
            word = word[:-2]
        elif len(word) > 3 and word.endswith('s') and not word.endswith('ss'):
            word = word[:-1]
        out.append(word)
    return out


def matches(term, name):
    """True when every word of `term` is a word of the movement `name` (plurals folded): "lunges" matches "Racked
    Reverse Lunge", "bench press" matches "Incline Bench Press", "row" does not match "Arrow"."""
    want, have = _words(term), set(_words(name))
    return bool(want) and all(w in have for w in want)
