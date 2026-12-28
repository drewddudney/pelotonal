"""The words of a song with the second each line is sung, from lrclib.net, a free collection that asks for no account.

The site gets the title, artist, album and length of the song, and nothing else. It is asked only for a song that plays
while Lyrics is on in the trainer app (music.Words). Standard library only. The AirPlay relay uses this same file.
"""
import json
import re
import unicodedata
import urllib.error
import urllib.parse
import urllib.request

SITE = 'https://lrclib.net/api/'
AGENT = 'airplay-lyrics/1.0'
TIMEOUT, MAX_ANSWER = 8, 4 << 20
MAX_LINES, MAX_LINE, MAX_BYTES = 512, 300, 40 * 1024      # the app takes 512 lines and 64 KB for the whole answer
STAMP = re.compile(r'\[(\d{1,3}):(\d{1,2}(?:[.:]\d{1,3})?)\]')
OFFSET = re.compile(r'^\s*\[offset:\s*([+-]?\d{1,6})\s*\]', re.I | re.M)
WORD_STAMP = re.compile(r'<\d{1,3}:\d{1,2}(?:[.:]\d{1,3})?>')
TAIL = re.compile(r'\s*(?:[\[(]([^\])]*)[\])]|\s-\s([^-]*))\s*$')
AND = r',|;|/|\s(?:&|and|x|with|feat\.?|ft\.?|featuring)\s'
# What a title may carry in brackets or behind a dash while the singing stays the same, and what makes it another recording
SAME = re.compile(r'remaster|\b(?:mono|stereo|deluxe|explicit|clean|bonus track|(?:album|single|original|radio) '
                  r'(?:version|edit)|feat|ft|featuring|with|from|official|video|audio|lyrics?|visuali[sz]er|hd|hq|4k|'
                  r'(?:19|20)\d\d(?: mix| version)?)\b', re.I)
OTHER = re.compile(r'\b(?:live|remix|acoustic|unplugged|demo|instrumental|karaoke|cover|sped|slowed|reverb|nightcore|'
                   r'session|rehearsal|outtake|take|tribute|extended|orchestral|piano|a ?cappella|reprise|alternate|'
                   r'early)\b', re.I)


def find(title, artist, album, seconds):
    """[[second, line], ...] in order; an empty line is a pause. [] = the site has none for this song.
    OSError or ValueError = it did not answer properly, so ask again later."""
    names = [(title, artist)]
    video = split(title)
    if video:                                   # a music video: the artist stands in the title
        names.append((video[1], video[0]))
    for name, who in names:
        lines = exact(name, who, album, seconds) or similar(name, who, seconds)
        if lines:
            return lines
    return []


def ask(path, **query):
    request = urllib.request.Request(SITE + path + '?' + urllib.parse.urlencode(query),
                                     headers={'User-Agent': AGENT, 'Accept': 'application/json'})
    try:
        with urllib.request.urlopen(request, timeout=TIMEOUT) as answer:
            return json.loads(answer.read(MAX_ANSWER))
    except urllib.error.HTTPError as error:
        error.close()
        if error.code == 404:
            return None
        raise


def exact(title, artist, album, seconds):
    song = ask('get', track_name=title, artist_name=artist, album_name=album, duration=seconds)
    text = song.get('syncedLyrics') if isinstance(song, dict) else None
    return parse(text, seconds) if isinstance(text, str) else []


def similar(title, artist, seconds):
    """The site often has the song under a slightly different title ("Dreams - 2004 Remaster"). Taken only if it is the
    same song by the same artist, no live version or remix, and as long as ours within 2 seconds."""
    name, kind = recording(title)
    first = re.split(AND, artist, maxsplit=1, flags=re.I)[0].strip()
    for who in dict.fromkeys((artist, first or artist)):    # "Fleetwood Mac, Stevie Nicks" finds nothing, one name does
        songs, fits = ask('search', track_name=name, artist_name=who), []
        for song in songs if isinstance(songs, list) else []:
            try:
                theirs, other = recording(song['trackName'])
                off = abs(float(song['duration']) - seconds - .5)               # ours has lost its fraction
                if ((plain(theirs), other) == (plain(name), kind) and off <= 2.5 and song['syncedLyrics']
                        and singers(artist) & singers(song['artistName'])):
                    fits.append((plain(song['trackName']) != plain(title), off, len(fits), song['syncedLyrics']))
            except (KeyError, TypeError, ValueError, AttributeError):
                continue
        for *_, text in sorted(fits)[:3]:
            lines = parse(text, seconds)
            if lines:
                return lines
    return []


def parse(text, seconds):
    """An LRC sheet -> lines. Every time stands once and none is behind the end: the app refuses anything else."""
    shift = OFFSET.search(text)
    shift = int(shift[1]) if shift else 0                   # above 0: everything earlier
    times = {}
    for row in text.splitlines():
        row, stamps = row.strip(), []
        while stamp := STAMP.match(row):
            stamps.append(stamp)
            row = row[stamp.end():].lstrip()
        words = WORD_STAMP.sub('', row)
        words = ' '.join(''.join(c if c.isprintable() else ' ' for c in words).split())[:MAX_LINE]
        for stamp in stamps:
            at = max(0, round(int(stamp[1]) * 60000 + float(stamp[2].replace(':', '.')) * 1000) - shift)
            if at < seconds * 1000 + 3000 and not times.get(at):
                times[at] = words
    lines, size = [], 0
    for at in sorted(times)[:MAX_LINES]:
        size += len(times[at].encode()) + 16
        if size > MAX_BYTES:
            break
        lines.append([at / 1000, times[at]])
    return lines if any(words for _, words in lines) else []


def split(title):
    """'Artist - Song [HD]' -> ('Artist', 'Song'), or None."""
    left, _, right = title.replace('\u2013', '-').partition(' - ')
    right = re.sub(r'\s*[\[(][^\])]*[\])]', '', right).strip()
    return (left.strip(), right) if left.strip() and right else None


def plain(text):
    """Only the letters and numbers, so that "Don\u2019t Stop!" and "dont stop" are the same."""
    text = unicodedata.normalize('NFKD', text).casefold().replace('&', ' and ')
    return ''.join(c for c in text if c.isalnum())


def recording(title):
    """'Dreams (2004 Remaster)' -> ('Dreams', ''), 'Dreams - Live 2018' -> ('Dreams - Live 2018', 'live')."""
    title = title.replace('\u2013', '-').replace('\u2014', '-')
    while True:
        tail = TAIL.search(title)
        words = (tail[1] or tail[2] or '') if tail else ''
        if not tail or not title[:tail.start()].strip() or OTHER.search(words) or not SAME.search(words):
            other = OTHER.search(title)
            return title.strip(), other[0].casefold() if other else ''
        title = title[:tail.start()]


def singers(artist):
    """Everybody who is named, each alone, and all together."""
    return {plain(name) for name in [artist, *re.split(AND, artist, flags=re.I)]} - {''}
