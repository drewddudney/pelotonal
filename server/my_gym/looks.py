"""How the people of a home look on every device: letters, color and picture."""
import base64
import hashlib
import re
import unicodedata

from gym import colors
from gym.colors import PALETTE  # noqa: F401

from .checks import Refused, need, whole

COLOR = re.compile(r'#[0-9A-Fa-f]{6}')
LARGEST = 184320                # as base64 it still fits into one request
SENDERS = ('phone', 'page', 'icloud', 'machine')


def initials(name):
    """'Alex' -> A, 'Mary Ann Lee' -> ML."""
    words = unicodedata.normalize('NFC', name).split()
    words = [word for word in words if any(map(str.isalnum, word))] or words
    return ''.join(next(filter(str.isalnum, word), word[0]).upper()[:1] for word in words[:1] + words[1:][-1:])


def colored(rows):
    """Everybody with a color. One worked out here, for somebody from before people got theirs at once, is not written back."""
    taken = [row['color'] for row in rows if row['color']]
    for row in rows:
        color = row['color']
        if not color:
            color = colors.free(taken)
            taken.append(color)
        yield dict(row, color=color, automaticColor=not row['color'])


NEXT = re.compile(rb'\xff[^\x00\xd0-\xd7\xff]')          # what ends the lines of a picture: a mark that is not one of theirs
FRAMES, LINES = {*range(0xc0, 0xd0)} - {0xc4, 0xc8, 0xcc}, 0xda
DRAWN = {0xc0, 0xc1, 0xc2, 0xc4, 0xdb, 0xdd, LINES}
EXTRA = {0xe0: b'JFIF\0', 0xe2: b'ICC_PROFILE\0', 0xee: b'Adobe'}


def _stays(mark, part):
    """Only what is needed to draw the picture. Everything else can say where it was taken, or hold it uncropped."""
    if mark == 0xe0 and len(part) != 18:            # with a small picture inside
        return False
    return mark in DRAWN or mark in EXTRA and part[4:].startswith(EXTRA[mark])


def picture(data):
    """A JPEG as it is kept here. Refuses everything that is not a square one of 256 to 1024 pixels."""
    wrong = Refused(400, 'Send a square JPEG of 256 to 1024 pixels')
    kept, at, size, drawn = [b'\xff\xd8'], 2, None, False
    if data[:2] != b'\xff\xd8' or data[-2:] != b'\xff\xd9':
        raise wrong
    while at < len(data) - 2:
        if data[at] != 0xff:
            raise wrong
        while data[at + 1] == 0xff and at < len(data) - 2:
            at += 1                                                     # a mark may have any number of FF before it
        mark, end = data[at + 1], at + 2 + int.from_bytes(data[at + 2:at + 4], 'big')
        if mark < 0xc0 or 0xd0 <= mark <= 0xd9 or not at + 4 < end <= len(data) - 2:
            raise wrong
        part = data[at:end]
        if mark in FRAMES:
            tall, wide = int.from_bytes(part[5:7], 'big'), int.from_bytes(part[7:9], 'big')
            if size or mark > 0xc2 or len(part) < 10 or part[4] != 8 or part[9] not in (1, 3) \
                    or tall != wide or not 256 <= wide <= 1024:
                raise wrong
            size = wide
        elif mark == LINES:
            follows = NEXT.search(data, end)
            if not size or not follows:
                raise wrong
            end, drawn = follows.start(), True
            part = data[at:end]
        if _stays(mark, part):
            kept.append(part)
        at = end
    if not drawn or at != len(data) - 2:
        raise wrong
    return b''.join(kept) + b'\xff\xd9'


def photos(db):
    return {row['person']: _photo(row) for row in db.execute(
        'SELECT person,etag,length(jpeg) AS bytes,updated_at FROM photos')}


def photo(db, person):
    """(etag, updated at, JPEG), or 404."""
    row = db.execute('SELECT etag,updated_at,jpeg FROM photos WHERE person=? AND jpeg IS NOT NULL', (person,)).fetchone()
    need(row, 'There is no picture', 404)
    return row['etag'], row['updated_at'], row['jpeg']


def checked(body, now):
    """(JPEG or None, the time it was chosen or None) of a request."""
    need(isinstance(body, dict) and 'jpeg' in body, 'Send a picture, or null to remove it')
    at = body.get('updatedAt')
    if at is not None:
        at = min(whole(at, 'time', 1, 2 ** 53 - 1), now)
    return None if body['jpeg'] is None else picture(_decoded(body['jpeg'])), at


def keep(db, person, jpeg, at, by, now):
    """The newest picture wins, whichever way it came. False: there is a newer one. No time means now, and that is always
    later than what is here."""
    need(by in SENDERS, 'Say who sends the picture: ' + ', '.join(SENDERS))
    old = db.execute('SELECT updated_at FROM photos WHERE person=?', (person,)).fetchone()
    last = old['updated_at'] if old else 0
    at = max(now, last + 1) if at is None else at
    if at > last:
        db.execute('INSERT OR REPLACE INTO photos VALUES(?,?,?,?,?)',
                   (person, jpeg, jpeg and hashlib.sha256(jpeg).hexdigest(), at, by))
    return at >= last


def _photo(row):
    if row['etag'] is None:
        return {'etag': None, 'updatedAt': row['updated_at']}
    return {'etag': row['etag'], 'bytes': row['bytes'], 'updatedAt': row['updated_at']}


def _decoded(text):
    need(isinstance(text, str), 'Send the picture as base64')
    try:
        data = base64.b64decode(''.join(text.split()), validate=True)
    except ValueError:
        raise Refused(400, 'Send the picture as base64') from None
    need(len(data) <= LARGEST, 'This picture is too large', 413)
    return data
