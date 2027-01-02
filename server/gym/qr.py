"""QR codes, so that a phone can read a friend's code or the way to this home off the screen.

Error correction M, and the smallest of five sizes the words fit in: version 5 has room for 84 letters, version 9 for 180.
"""
# version: (check bytes of a block, the data bytes of each block, where the small squares stand)
SIZES = {5: (24, (43,) * 2, (6, 30)), 6: (16, (27,) * 4, (6, 34)), 7: (18, (31,) * 4, (6, 22, 38)),
         8: (22, (38, 38, 39, 39), (6, 24, 42)), 9: (22, (36, 36, 36, 37, 37), (6, 26, 46))}
ROOM = sum(SIZES[9][1]) - 2


def _tables():
    powers, value = [], 1
    for _ in range(255):
        powers.append(value)
        value = value << 1 ^ (0x11d if value & 128 else 0)
    return powers, {value: power for power, value in enumerate(powers)}


POWERS, LOGS = _tables()


def _times(a, b):
    return POWERS[(LOGS[a] + LOGS[b]) % 255] if a and b else 0


def _check(data, count):
    """The check bytes of one block (Reed and Solomon)."""
    maker = [1]
    for power in range(count):
        maker = [a ^ _times(b, POWERS[power]) for a, b in zip(maker + [0], [0] + maker)]
    rest = list(data) + [0] * count
    for place in range(len(data)):
        if factor := rest[place]:
            for step, each in enumerate(maker):
                rest[place + step] ^= _times(each, factor)
    return rest[len(data):]


def _version(raw):
    for version, (_, blocks, _) in SIZES.items():
        if len(raw) <= sum(blocks) - 2:
            return version
    raise ValueError('too long')


def _bits(raw, version):
    count, lengths, _ = SIZES[version]
    bits = '0100' + format(len(raw), '08b') + ''.join(format(byte, '08b') for byte in raw) + '0000'
    data = [int(bits[at:at + 8], 2) for at in range(0, len(bits), 8)]
    data += [(0xec, 0x11)[place % 2] for place in range(sum(lengths) - len(data))]
    blocks, at = [], 0
    for length in lengths:
        blocks.append(data[at:at + length])
        at += length
    checks = [_check(block, count) for block in blocks]
    mixed = [block[place] for place in range(max(lengths)) for block in blocks if place < len(block)]
    mixed += [byte for row in zip(*checks) for byte in row]
    return ''.join(format(byte, '08b') for byte in mixed) + '0' * 7


MASKS = (lambda x, y: (x + y) % 2, lambda x, y: y % 2, lambda x, y: x % 3, lambda x, y: (x + y) % 3,
         lambda x, y: (y // 2 + x // 3) % 2, lambda x, y: x * y % 2 + x * y % 3,
         lambda x, y: (x * y % 2 + x * y % 3) % 2, lambda x, y: ((x + y) % 2 + x * y % 3) % 2)


def _frame(version):
    """{(x, y): dark} of everything that is the same in every code, with the places of the format kept free."""
    found, size, squares = {}, 17 + 4 * version, SIZES[version][2]
    for left, top in ((0, 0), (size - 7, 0), (0, size - 7)):
        for x in range(-1, 8):
            for y in range(-1, 8):
                if 0 <= left + x < size and 0 <= top + y < size:
                    found[left + x, top + y] = max(abs(x - 3), abs(y - 3)) not in (2, 4)
    for at in range(8, size - 8):
        found[at, 6] = found[6, at] = at % 2 == 0
    for left in squares:
        for top in squares:
            if (left, top) not in ((6, 6), (6, squares[-1]), (squares[-1], 6)):
                for x in range(-2, 3):
                    for y in range(-2, 3):
                        found[left + x, top + y] = max(abs(x), abs(y)) != 1
    if version > 6:                      # larger codes say their version, twice
        rest = version
        for _ in range(12):
            rest = rest << 1 ^ (rest >> 11) * 0x1f25
        for bit in range(18):
            x, y = size - 11 + bit % 3, bit // 3
            found[x, y] = found[y, x] = bool((version << 12 | rest) >> bit & 1)
    for x, y, _ in _format(0, size):
        found[x, y] = False
    found[8, size - 8] = True
    return found


def _format(mask, size):
    value = rest = mask                  # correction M is 00
    for _ in range(10):
        rest = rest << 1 ^ (rest >> 9) * 0x537
    bits = (value << 10 | rest) ^ 0x5412
    for bit in range(15):
        dark = bool(bits >> bit & 1)
        yield (8, (bit if bit < 6 else bit + 1 if bit < 8 else size - 15 + bit), dark)
        yield ((size - 1 - bit if bit < 8 else 7 if bit == 8 else 14 - bit), 8, dark)


def _penalty(rows):
    size, dark, found = len(rows), sum(map(sum, rows)), 0
    for lines in (rows, list(zip(*rows))):
        for line in lines:
            text, run = ''.join('1' if each else '0' for each in line), 1
            for one, two in zip(text, text[1:] + ' '):
                run, found = (run + 1, found) if one == two else (1, found + (run - 2 if run > 4 else 0))
            found += 40 * sum(text[at:at + 11] in ('10111010000', '00001011101') for at in range(size - 10))
    found += 3 * sum(rows[y][x] == rows[y][x + 1] == rows[y + 1][x] == rows[y + 1][x + 1]
                     for y in range(size - 1) for x in range(size - 1))
    return found + 10 * int(abs(dark * 20 - size * size * 10) / (size * size))


def rows(text):
    """As many lines as signs in each, from 37 to 53, 1 is dark. The light edge around it is up to whoever draws it."""
    raw = text.encode()
    version = _version(raw)
    size, frame, bits, data = 17 + 4 * version, _frame(version), iter(_bits(raw, version)), {}
    for step, right in enumerate(each for each in range(size - 1, 0, -2) if each):
        right -= right <= 6
        for y in range(size) if step % 2 else range(size - 1, -1, -1):
            for x in (right, right - 1):
                if (x, y) not in frame:
                    data[x, y] = next(bits) == '1'
    best = None
    for mask, light in enumerate(MASKS):
        full = {**frame, **{(x, y): dark ^ (light(x, y) == 0) for (x, y), dark in data.items()}}
        full.update(((x, y), dark) for x, y, dark in _format(mask, size))
        made = [[full[x, y] for x in range(size)] for y in range(size)]
        best = min(best or (1 << 30, 0, None), (_penalty(made), mask, made), key=lambda each: each[:2])
    return [''.join('1' if dark else '0' for dark in row) for row in best[2]]


def printed(text):
    """The same for a terminal: dark on light whatever its colors are, two rows in one line, with the light edge."""
    made = rows(text)
    edge, width = 4, len(made) + 8
    wide = ['0' * width] * edge + ['0' * edge + row + '0' * edge for row in made] + ['0' * width] * (edge + 1)
    signs = {'00': ' ', '10': '\u2580', '01': '\u2584', '11': '\u2588'}
    return '\n'.join('\x1b[30;107m' + ''.join(signs[a + b] for a, b in zip(*wide[at:at + 2])) + '\x1b[0m'
                     for at in range(0, len(wide) - 1, 2))
