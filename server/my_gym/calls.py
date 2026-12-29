"""What a machine may ask: `/v1/machine...`. The same on the address of the phones and on the door in the home network.

A machine signs in once with a code and has its own token from then on. It reads what it shows and sends its own workouts.
"""
import base64
import re

from .checks import need, parse
from .workouts import PAGE

ID = '([A-Za-z0-9_-]{1,128})'
PREFIX = '/v1/machine'


def _photo(gym, own, _query, _body, key):
    etag, at, jpeg = gym.machine_photo(own, key)
    return {'etag': etag, 'updatedAt': at, 'jpeg': base64.b64encode(jpeg).decode()}


def _number(query, name, default, low, high):
    given = query.get(name, [str(default)])
    need(len(given) == 1 and re.fullmatch('[0-9]{1,15}', given[0]) and low <= int(given[0]) <= high, 'Invalid ' + name)
    return int(given[0])


ROUTES = tuple((method, re.compile(PREFIX + path), call) for method, path, call in (
    ('GET', '', lambda gym, own, query, body: gym.machine(own)),
    ('GET', '/sessions', lambda gym, own, query, body: gym.news(
        own, _number(query, 'after', 0, 0, 10 ** 15), _number(query, 'limit', PAGE, 1, PAGE))),
    ('PUT', '/sessions', lambda gym, own, query, body: gym.upload(own, body)),
    ('GET', '/trace/' + ID, lambda gym, own, query, body, ident: gym.machine_chart(own, ident)),
    ('PUT', '/trace/' + ID, lambda gym, own, query, body, ident: gym.keep_machine_chart(own, ident, body)),
    ('GET', '/photo/' + ID, _photo),
    ('PUT', '/photo/' + ID, lambda gym, own, query, body, key: gym.change_machine_photo(own, key, body))))


def answers(path):
    return path == PREFIX or path.startswith(PREFIX + '/')


def answer(gym, method, path, query, headers, raw):
    """(status, value). raw: the body as it came."""
    if (method, path) == ('POST', PREFIX + '/pair'):
        return 201, gym.pair(parse(raw or b''))
    for wanted, pattern, call in ROUTES:
        found = pattern.fullmatch(path)
        if found and wanted == method:
            own = signed_in(gym, headers)
            return 200, call(gym, own, query, parse(raw or b'') if method == 'PUT' else None, *found.groups())
    need(False, 'There is nothing here', 404)


def signed_in(gym, headers):
    """The machine this token belongs to."""
    token = re.fullmatch('Bearer (hgc_[A-Za-z0-9_-]{43})', headers.get('Authorization') or '')
    found = token and gym.machines.of(token[1], headers.get('X-HomeGym-App'))
    need(found, 'Connect this machine again', 401)
    return found
