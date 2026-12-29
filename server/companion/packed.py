"""Long lists of JSON go out packed to whoever can unpack them: a years-long history is then a tenth of the way.

Only the routes that ask for it do this. An answer with a code or a key in it goes out as it is, because the length of a
packed answer says something about what is in it. The level is low: a higher one costs a small computer more than it saves.
"""
import gzip
import re

LEAST, LEVEL = 1024, 1


def wanted(headers):
    """Whether this caller says that it can unpack."""
    for each in ','.join(headers.get_all('Accept-Encoding', ())).lower().split(','):
        name, _, more = each.partition(';')
        if name.strip() == 'gzip':
            return not re.fullmatch(r'\s*q\s*=\s*0(\.0*)?\s*', more)
    return False


def pack(data, headers):
    """What goes out for `data`, and the headers that belong to it. `headers`: those of the request."""
    if len(data) < LEAST:
        return data, {}
    if not wanted(headers):
        return data, {'Vary': 'Accept-Encoding'}
    return gzip.compress(data, LEVEL, mtime=0), {'Vary': 'Accept-Encoding', 'Content-Encoding': 'gzip'}
