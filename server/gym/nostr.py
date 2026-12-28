"""Signed posts as Nostr relays pass them on: the key of a person, the code friends exchange, signatures and their check.

The rules are public: NIP-01 (a post), NIP-19 (npub codes) and BIP 340 (the signature). A post is worth only as much as its
signature: a relay is a stranger's computer and may send anything.
"""
import hashlib
import json
import re
import secrets
import time

P = 2 ** 256 - 2 ** 32 - 977
N = 0xFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141
G = (0x79BE667EF9DCBBAC55A06295CE870B07029BFCDB2DCE28D959F2815B16F81798,
     0x483ADA7726A3C4655DA4FBFC0E1108A8FD17B448A68554199C47D08FFB10D4B8, 1)
NOWHERE = (0, 1, 0)                      # the point at infinity; points are (x, y, z) with x/z² and y/z³

LETTERS = 'qpzry9x8gf2tvdw0s3jn54khce6mua7l'
HEX = re.compile('[0-9a-f]{64}')
MOST_LETTERS, MOST_TAGS = 64 * 1024, 200


# ---------------------------------------------------------------- the curve
def _double(a):
    x, y, z = a
    if not z:
        return NOWHERE
    yy = y * y % P
    s, m = 4 * x * yy % P, 3 * x * x % P
    nx = (m * m - 2 * s) % P
    return nx, (m * (s - nx) - 8 * yy * yy) % P, 2 * y * z % P


def _add(a, b):
    if not a[2] or not b[2]:
        return b if not a[2] else a
    (x1, y1, z1), (x2, y2, z2) = a, b
    zz1, zz2 = z1 * z1 % P, z2 * z2 % P
    u1, u2, s1, s2 = x1 * zz2 % P, x2 * zz1 % P, y1 * zz2 * z2 % P, y2 * zz1 * z1 % P
    if u1 == u2:
        return _double(a) if s1 == s2 else NOWHERE
    h, r = u2 - u1, s2 - s1
    hh = h * h % P
    hhh, v = h * hh % P, u1 * hh % P
    x = (r * r - hhh - 2 * v) % P
    return x, (r * (v - x) - s1 * hhh) % P, h * z1 * z2 % P


def _sum(first, a, second, b):
    """first·a + second·b in one go."""
    both, found = _add(a, b), NOWHERE
    for bit in range(255, -1, -1):
        found = _double(found)
        one, two = first >> bit & 1, second >> bit & 1
        if one or two:
            found = _add(found, both if one and two else a if one else b)
    return found


def _times(number, point):
    return _sum(number, point, 0, NOWHERE)


def _flat(point):
    """(x, y), None for the point at infinity."""
    if not point[2]:
        return None
    one = pow(point[2], -1, P)
    return point[0] * one * one % P, point[1] * one * one * one % P


def _lift(x):
    """The point with this x and an even y, None when there is none."""
    if x >= P:
        return None
    square = (pow(x, 3, P) + 7) % P
    y = pow(square, (P + 1) // 4, P)
    return (x, P - y if y & 1 else y, 1) if y * y % P == square else None


# ---------------------------------------------------------------- BIP 340
def _tagged(name, data):
    tag = hashlib.sha256(name.encode()).digest()
    return hashlib.sha256(tag + tag + data).digest()


def new_key():
    return (secrets.randbelow(N - 1) + 1).to_bytes(32)


def _pair(secret):
    d = int.from_bytes(secret)
    if len(secret) != 32 or not 1 <= d < N:
        raise ValueError('not a key')
    x, y = _flat(_times(d, G))
    return (N - d if y & 1 else d), x.to_bytes(32)


def public_key(secret):
    return _pair(secret)[1].hex()


def sign(message, secret, extra=None):
    """`extra`: 32 random bytes; only tests say which."""
    d, public = _pair(secret)
    mask = _tagged('BIP0340/aux', secrets.token_bytes(32) if extra is None else extra)
    k = int.from_bytes(_tagged('BIP0340/nonce', (d ^ int.from_bytes(mask)).to_bytes(32) + public + message)) % N
    if not k:
        raise ValueError('no signature with this number')
    x, y = _flat(_times(k, G))
    start = x.to_bytes(32)
    e = int.from_bytes(_tagged('BIP0340/challenge', start + public + message)) % N
    made = start + (((N - k if y & 1 else k) + e * d) % N).to_bytes(32)
    if not verify(message, public, made):
        raise ValueError('the signature is wrong')
    return made


def verify(message, public, signature):
    if len(public) != 32 or len(signature) != 64:
        return False
    point, r, s = _lift(int.from_bytes(public)), int.from_bytes(signature[:32]), int.from_bytes(signature[32:])
    if point is None or r >= P or s >= N:
        return False
    e = int.from_bytes(_tagged('BIP0340/challenge', signature[:32] + public + message)) % N
    found = _flat(_sum(s, G, N - e, point))
    return found is not None and not found[1] & 1 and found[0] == r


# ---------------------------------------------------------------- the code friends exchange
def _check(values):
    found = 1
    for value in values:
        top, found = found >> 25, (found & 0x1ffffff) << 5 ^ value
        for bit, each in enumerate((0x3b6a57b2, 0x26508e6d, 0x1ea119fa, 0x3d4233dd, 0x2a1462b3)):
            if top >> bit & 1:
                found ^= each
    return found


_NPUB = [ord(c) >> 5 for c in 'npub'] + [0] + [ord(c) & 31 for c in 'npub']


def code(public):
    """npub1… of a public key in hex."""
    number = int(public, 16) << 4                       # 256 bits and 4 zeros are 52 letters
    data = [number >> 5 * place & 31 for place in range(51, -1, -1)]
    rest = _check(_NPUB + data + [0] * 6) ^ 1
    return 'npub1' + ''.join(LETTERS[value] for value in data + [rest >> 5 * place & 31 for place in range(5, -1, -1)])


def read_code(text):
    """The public key in hex of what somebody typed or pasted, None when it is not a code."""
    text = re.sub(r'\s', '', text) if isinstance(text, str) and len(text) <= 400 else ''
    text = (text if text != text.upper() else text.lower()).removeprefix('nostr:')
    if re.fullmatch('[0-9a-fA-F]{64}', text):
        found = text.lower()
    else:
        if not re.fullmatch('npub1[%s]{58}' % LETTERS, text):
            return None
        data = [LETTERS.index(letter) for letter in text[5:]]
        if _check(_NPUB + data) != 1 or data[51] & 15:
            return None
        found = '%064x' % (sum(value << 5 * (51 - place) for place, value in enumerate(data[:52])) >> 4)
    return found if _lift(int(found, 16)) else None


# ---------------------------------------------------------------- a post
def _fingerprint(event):
    text = json.dumps([0, event['pubkey'], event['created_at'], event['kind'], event['tags'], event['content']],
                      ensure_ascii=False, separators=(',', ':'))
    return hashlib.sha256(text.encode()).digest()


def event(secret, kind, tags, content, at=None):
    made = {'pubkey': public_key(secret), 'created_at': int(time.time() if at is None else at), 'kind': kind,
            'tags': tags, 'content': content}
    ident = _fingerprint(made)
    return {'id': ident.hex(), **made, 'sig': sign(ident, secret).hex()}


def shaped(event):
    """Whether this can be a post at all. Quick, without looking at the signature."""
    return (isinstance(event, dict) and all(isinstance(event.get(key), str) for key in ('id', 'pubkey', 'sig', 'content'))
            and bool(HEX.fullmatch(event['id']) and HEX.fullmatch(event['pubkey']) and re.fullmatch('[0-9a-f]{128}', event['sig']))
            and all(type(event.get(key)) is int and 0 <= event[key] < 1 << 40 for key in ('created_at', 'kind'))
            and len(event['content']) <= MOST_LETTERS and isinstance(event.get('tags'), list) and len(event['tags']) <= MOST_TAGS
            and all(isinstance(tag, list) and all(isinstance(part, str) and len(part) <= 1024 for part in tag)
                    for tag in event['tags']))


def genuine(event):
    """Whether the person of this post wrote exactly this."""
    if not shaped(event):
        return False
    try:
        ident = _fingerprint(event)
    except UnicodeEncodeError:
        return False
    return ident.hex() == event['id'] and verify(ident, bytes.fromhex(event['pubkey']), bytes.fromhex(event['sig']))


def tag(event, name):
    """The first value of a tag, '' without one."""
    return next((each[1] for each in event['tags'] if len(each) > 1 and each[0] == name), '')
