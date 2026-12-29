"""Made-up JPEGs, written here from nothing: pictures of flat squares, 8 by 8 pixels each. Shown small they look like faces."""


def part(mark, data):
    return b'\xff' + bytes([mark]) + (len(data) + 2).to_bytes(2, 'big') + data


PLACE = part(0xe1, b'Exif\0\0MM\0*\0\0\0\x08 GPS 12.345 N 67.890 W')         # what a camera adds: where it was taken
PROFILE = part(0xe2, b'ICC_PROFILE\0\x01\x01 a made-up one')
SMALL = part(0xe0, b'JFXX\0\x10 a small copy of the whole photo')
PRINT, WORDS = part(0xed, b'Photoshop 3.0\0'), part(0xfe, b'Ana at home')


def jpeg(size, color, tall=None, extra=b'', frame=0xc0):
    """color(x, y) is the (red, green, blue) of the square at x and y, both from 0 to 1. extra: more parts for the head."""
    tall, bits, last = tall or size, [], [0, 0, 0]
    for y in range(0, tall, 8):
        for x in range(0, size, 8):
            red, green, blue = color((x + 4) / size, (y + 4) / tall)
            light = .299 * red + .587 * green + .114 * blue
            for n, value in enumerate((light - 128, .564 * (blue - light), .713 * (red - light))):
                value = max(-128, min(127, round(value)))
                step, last[n] = value - last[n], value
                long = abs(step).bit_length()
                bits.append(f'{long:04b}')                              # how many bits the step has, the step, and no detail
                bits.append(f'{step if step > 0 else step + (1 << long) - 1:0{long}b}' if long else '')
                bits.append('0')
    bits = ''.join(bits)
    bits += '1' * (-len(bits) % 8)
    lines = int(bits, 2).to_bytes(len(bits) // 8, 'big').replace(b'\xff', b'\xff\0')
    return (b'\xff\xd8' + part(0xe0, b'JFIF\0\x01\x01\0\0\x01\0\x01\0\0') + extra + part(0xdb, b'\0' + b'\x08' * 64)
            + part(frame, b'\x08' + tall.to_bytes(2, 'big') + size.to_bytes(2, 'big') + b'\x03\x01\x11\0\x02\x11\0\x03\x11\0')
            + part(0xc4, b'\0' + bytes([0, 0, 0, 9]) + bytes(12) + bytes(range(9))) + part(0xc4, b'\x10\x01' + bytes(16))
            + part(0xda, b'\x03\x01\0\x02\0\x03\0\0\x3f\0') + lines + b'\xff\xd9')


def face(ground, shirt, hair, skin):
    """A head and shoulders."""
    def inside(x, y, cx, cy, wide, tall):
        return ((x - cx) / wide) ** 2 + ((y - cy) / tall) ** 2 < 1

    def color(x, y):
        if any(inside(x, y, eye, .47, .022, .03) for eye in (.43, .57)) or inside(x, y, .5, .58, .06, .035) and y > .59:
            return 60, 40, 40
        if inside(x, y, .5, .3, .2, .13) or inside(x, y, .5, .42, .19, .24) and y < .36:
            return hair
        if inside(x, y, .5, .47, .165, .22) or abs(x - .5) < .065 and .6 < y < .76:
            return skin
        if inside(x, y, .5, 1.02, .36, .3):
            return shirt
        return tuple(min(255, round(value * (1.12 - .5 * y))) for value in ground)
    return color


ANA = face((70, 150, 190), (240, 240, 235), (52, 34, 28), (236, 188, 150))
BEN = face((210, 150, 90), (40, 60, 90), (196, 150, 80), (224, 172, 132))
