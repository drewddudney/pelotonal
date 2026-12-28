"""The QR code of a friend's code, so that a phone can read it off the screen.

Always version 5 with error correction M, 37 modules wide: it has room for 84 letters, and an npub has 63.
"""
SIZE, ROOM, FIRST, SECOND, CHECK = 37, 84, 43, 43, 24


def _tables():
    powers, value = [], 1
    for _ in range(255):
        powers.append(value)
        value = value << 1 ^ (0x11d if value & 128 else 0)
    return powers, {value: power for power, value in enumerate(powers)}


POWERS, LOGS = _tables()


def _times(a, b):
    return POWERS[(LOGS[a] + LOGS[b]) % 255] if a and b else 0


def _check(data):
    """The 24 check bytes of one block (Reed and Solomon)."""
    maker = [1]
    for power in range(CHECK):
        maker = [a ^ _times(b, POWERS[power]) for a, b in zip(maker + [0], [0] + maker)]
    rest = list(data) + [0] * CHECK
    for place in range(len(data)):
        if factor := rest[place]:
            for step, each in enumerate(maker):
                rest[place + step] ^= _times(each, factor)
    return rest[len(data):]


def _bits(text):
    raw = text.encode()
    if len(raw) > ROOM:
        raise ValueError('too long')
    bits = '0100' + format(len(raw), '08b') + ''.join(format(byte, '08b') for byte in raw) + '0000'
    data = [int(bits[at:at + 8].ljust(8, '0'), 2) for at in range(0, len(bits), 8)][:FIRST + SECOND]
    data += [(0xec, 0x11)[place % 2] for place in range(FIRST + SECOND - len(data))]
    blocks = [data[:FIRST], data[FIRST:]]
    mixed = [byte for row in (zip(*blocks), zip(*map(_check, blocks))) for both in row for byte in both]
    return ''.join(format(byte, '08b') for byte in mixed) + '0' * 7


MASKS = (lambda x, y: (x + y) % 2, lambda x, y: y % 2, lambda x, y: x % 3, lambda x, y: (x + y) % 3,
         lambda x, y: (y // 2 + x // 3) % 2, lambda x, y: x * y % 2 + x * y % 3,
         lambda x, y: (x * y % 2 + x * y % 3) % 2, lambda x, y: ((x + y) % 2 + x * y % 3) % 2)


def _frame():
    """{(x, y): dark} of everything that is the same in every code, with the places of the format kept free."""
    found = {}
    for left, top in ((0, 0), (SIZE - 7, 0), (0, SIZE - 7)):
        for x in range(-1, 8):
            for y in range(-1, 8):
                if 0 <= left + x < SIZE and 0 <= top + y < SIZE:
                    found[left + x, top + y] = max(abs(x - 3), abs(y - 3)) not in (2, 4)
    for x in range(-2, 3):
        for y in range(-2, 3):
            found[30 + x, 30 + y] = max(abs(x), abs(y)) != 1
    for at in range(8, SIZE - 8):
        found[at, 6] = found[6, at] = at % 2 == 0
    for x, y, _ in _format(0):
        found[x, y] = False
    found[8, SIZE - 8] = True
    return found


def _format(mask):
    value = rest = mask                  # correction M is 00
    for _ in range(10):
        rest = rest << 1 ^ (rest >> 9) * 0x537
    bits = (value << 10 | rest) ^ 0x5412
    for bit in range(15):
        dark = bool(bits >> bit & 1)
        yield (8, (bit if bit < 6 else bit + 1 if bit < 8 else SIZE - 15 + bit), dark)
        yield ((SIZE - 1 - bit if bit < 8 else 7 if bit == 8 else 14 - bit), 8, dark)


def _penalty(rows):
    dark, found = sum(map(sum, rows)), 0
    for lines in (rows, list(zip(*rows))):
        for line in lines:
            text, run = ''.join('1' if each else '0' for each in line), 1
            for one, two in zip(text, text[1:] + ' '):
                run, found = (run + 1, found) if one == two else (1, found + (run - 2 if run > 4 else 0))
            found += 40 * sum(text[at:at + 11] in ('10111010000', '00001011101') for at in range(SIZE - 10))
    found += 3 * sum(rows[y][x] == rows[y][x + 1] == rows[y + 1][x] == rows[y + 1][x + 1]
                     for y in range(SIZE - 1) for x in range(SIZE - 1))
    return found + 10 * int(abs(dark * 20 - SIZE * SIZE * 10) / (SIZE * SIZE))


def rows(text):
    """37 lines of 37 signs, 1 is dark. The light edge around it is up to whoever draws it."""
    frame, bits, data = _frame(), iter(_bits(text)), {}
    for step, right in enumerate(each for each in range(SIZE - 1, 0, -2) if each):
        right -= right <= 6
        for y in range(SIZE) if step % 2 else range(SIZE - 1, -1, -1):
            for x in (right, right - 1):
                if (x, y) not in frame:
                    data[x, y] = next(bits) == '1'
    best = None
    for mask, light in enumerate(MASKS):
        full = {**frame, **{(x, y): dark ^ (light(x, y) == 0) for (x, y), dark in data.items()}}
        full.update(((x, y), dark) for x, y, dark in _format(mask))
        made = [[full[x, y] for x in range(SIZE)] for y in range(SIZE)]
        best = min(best or (1 << 30, 0, None), (_penalty(made), mask, made), key=lambda each: each[:2])
    return [''.join('1' if dark else '0' for dark in row) for row in best[2]]
