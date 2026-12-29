"""How people look on every device: letters, colors and pictures."""
import base64
import hashlib
import unittest

import gym_lab
from gym_lab import MINUTE, ms
import made_up_pictures as pictures
from made_up_pictures import ANA, BEN, jpeg
from my_gym import looks as people
from my_gym.checks import Refused

COLORS = {row['name']: row['color'] for row in people.PALETTE}
MADE = {}


def made(size=256, color=ANA, **more):
    key = size, color, tuple(more.items())
    if key not in MADE:
        MADE[key] = jpeg(size, color, **more)
    return MADE[key]


def text(data):
    return base64.b64encode(data).decode()


class Rules(unittest.TestCase):
    def test_initials(self):
        for name, letters in {'Kim': 'K', 'mary ann lee': 'ML', 'Ana Ana': 'AA', ' Ben  de  Groot ': 'BG', 'Ana 💪': 'A', 'élodie': 'É',
                              'E\u0301lodie': 'É', 'Jean-Luc Picard': 'JP', "O'Neil": 'O', '(Ben) Jr.': 'BJ', '李小龙': '李', '7 of 9': '79',
                              '💪': '💪', 'Straße ßa': 'SS'}.items():
            self.assertEqual(people.initials(name), letters, name)

    def test_colors(self):
        def colors(*found):
            return [row['color'] for row in people.colored([{'color': color} for color in found])]
        self.assertEqual(colors(None, None, None), [COLORS['Blue'], COLORS['Violet'], COLORS['Orange']])
        self.assertEqual(colors('#4DA3FF', None, '#9B7BFF', None), ['#4DA3FF', COLORS['Orange'], '#9B7BFF', COLORS['Mint']])
        self.assertEqual(colors('#123456', None), ['#123456', COLORS['Blue']])
        many = colors(*[None] * 10)
        self.assertEqual((len(set(many[:8])), set(many)), (8, set(COLORS.values())))

    def test_the_palette(self):
        self.assertEqual([(row['name'], row['color']) for row in people.PALETTE], [
            ('Lime', '#DCFF31'), ('Mint', '#38EF97'), ('Blue', '#50A5FF'), ('Violet', '#9878FF'), ('Pink', '#FE8498'),
            ('Orange', '#FFA416'), ('Red', '#FF4D49'), ('Gold', '#FFD449')])


class Checks(unittest.TestCase):
    def test_a_plain_one_stays_as_it_is(self):
        for size in (256, 512, 1024):
            self.assertEqual(people.picture(made(size)), made(size))

    def test_only_the_picture_stays(self):
        """Not the place, not the camera, not the words, not the small copy of the whole photo; but the colors' profile."""
        dirty = made(extra=pictures.PLACE + pictures.PROFILE + pictures.PRINT + pictures.SMALL + pictures.part(0xe5, b'what') + pictures.WORDS)
        self.assertEqual(people.picture(dirty), made(extra=pictures.PROFILE))
        self.assertNotIn(b'GPS', people.picture(dirty))
        self.assertEqual(people.picture(made().replace(b'\xff\xdb', b'\xff\xff\xff\xdb', 1)), made())      # filling between parts

    def test_drawn_in_several_rounds(self):
        """As a camera's progressive JPEG: tables and lines more than once."""
        one = made(frame=0xc2)
        lines = one[one.index(b'\xff\xda'):-2]
        tables = one[one.index(b'\xff\xc4'):one.index(b'\xff\xda')]
        self.assertEqual(people.picture(one[:-2] + tables + pictures.WORDS + lines + b'\xff\xd9'), one[:-2] + tables + lines + b'\xff\xd9')

    def refused(self, data, status=400):
        with self.assertRaises(Refused) as caught:
            people.picture(data)
        self.assertEqual(caught.exception.status, status)

    def test_what_is_none(self):
        good = made()
        head, lines = good[:good.index(b'\xff\xda')], good[good.index(b'\xff\xda'):]
        frame = good[good.index(b'\xff\xc0'):good.index(b'\xff\xc4')]
        for name, data in {
                'empty': b'', 'short': b'\xff\xd8\xff\xd9', 'png': b'\x89PNG\r\n\x1a\n' + bytes(400), 'page': b'<html>' + bytes(400),
                'cut off': good[:-900], 'without its end': good[:-2], 'more behind it': good + b'PK\x03\x04', 'another one behind it': good + good,
                'no lines': head + b'\xff\xd9', 'lines first': b'\xff\xd8' + lines, 'two frames': good.replace(frame, frame * 2),
                'no frame': good.replace(frame, b''), 'part without an end': head + b'\xff\xe1\xff\xff' + lines,
                'part without a length': head + b'\xff\xe1\x00\x01' + lines, 'words between': head + b'words' + lines}.items():
            with self.subTest(name):
                self.refused(data)

    def test_other_shapes(self):
        for name, data in {'not square': made(256, tall=264), 'too small': made(248), 'too large': made(1032), 'lossless': made(frame=0xc3),
                           'arithmetic': made(frame=0xc9), '12 bit': made().replace(b'\x00\x11\x08', b'\x00\x11\x0c', 1),
                           'four colors': made().replace(b'\x03\x01\x11', b'\x04\x01\x11', 1)}.items():
            with self.subTest(name):
                self.refused(data)

    def test_every_cut_and_every_wrong_byte_in_the_head(self):
        good = made(extra=pictures.PLACE)
        for n in range(0, len(good) - 1, 7):
            self.refused(good[:n] + b'\xff\xd9' if n < good.index(b'\xff\xda') else good[:n] + b'\xff')
        for n in range(good.index(b'\xff\xda')):
            broken = good[:n] + bytes([good[n] ^ 0xff]) + good[n + 1:]
            try:
                kept = people.picture(broken)
            except Refused:
                continue
            self.assertTrue(kept[:2] == b'\xff\xd8' and kept[-2:] == b'\xff\xd9' and b'GPS' not in kept)


class Kept(gym_lab.Lab):
    PEOPLE = ('Ana', 'Ben', 'Cleo')

    def look(self, name='Ana'):
        with self.home.connect() as db:
            return next(row for row in self.gym.people(db) if row['name'] == name)

    def put(self, data, status=200, name='Ana', by='phone', **more):
        try:
            return self.gym.change_photo(self.keys[name], {'jpeg': data and text(data), **more}, by)['photo']
        except Refused as refused:
            self.assertEqual(refused.status, status, refused)
            return refused.extra.get('person', {}).get('photo')

    def test_a_color_belongs_to_a_person_at_once_and_for_good(self):
        colors = [self.look(name)['color'] for name in self.PEOPLE]
        self.assertEqual(colors, [COLORS['Blue'], COLORS['Violet'], COLORS['Orange']])
        self.gym.recolor(self.keys['Ana'], '#38ef97')
        self.home.identities.remove(self.home.people()[self.keys['Ben']]['nativeUserId'])
        self.home.add('Vale')
        self.assertEqual([self.look(name)['color'] for name in ('Ana', 'Cleo', 'Vale')], [COLORS['Mint'], COLORS['Orange'], COLORS['Blue']])
        for wrong in ('orange', '#FFA4161', None, 5, '#FFA416\n'):
            with self.assertRaises(Refused):
                self.gym.recolor(self.keys['Ana'], wrong)

    def test_the_newest_picture_wins(self):
        now = ms(self.clock.now)
        self.assertEqual(self.put(made(extra=pictures.PLACE), updatedAt=now - 5000),
                         {'etag': hashlib.sha256(made()).hexdigest(), 'bytes': len(made()), 'updatedAt': now - 5000})
        first = self.look()['photo']
        self.assertEqual(self.put(made(color=BEN), 409, updatedAt=now - 5001), first)
        self.assertEqual(self.put(made(color=BEN), updatedAt=now - 5000), first)                        # the same change again
        self.assertEqual(self.put(made(color=BEN), updatedAt=now + 10 ** 9)['updatedAt'], now)          # never in the future
        self.assertEqual(self.put(made())['updatedAt'], now + 1)                                        # "now" is always later
        self.assertEqual(self.gym.photo(self.keys['Ana']), (first['etag'], now + 1, made()))
        self.assertIsNone(self.look('Ben')['photo'])

    def test_taken_away_on_purpose(self):
        self.put(made(), updatedAt=ms(self.clock.now - MINUTE))
        self.assertEqual(self.put(None), {'etag': None, 'updatedAt': ms(self.clock.now)})
        self.assertIsNone(self.put(made(), 409, updatedAt=ms(self.clock.now - MINUTE))['etag'])
        with self.assertRaises(Refused):
            self.gym.photo(self.keys['Ana'])

    def test_too_large(self):
        largest = made(extra=pictures.PROFILE)
        room = people.LARGEST - len(largest)
        more = b''.join(pictures.part(0xe2, b'ICC_PROFILE\0' + bytes(n - 16)) for n in [60000] * (room // 60000) + [room % 60000])
        largest = made(extra=pictures.PROFILE + more)
        self.assertEqual(self.put(largest)['bytes'], people.LARGEST)
        self.put(largest + b'x', 413)

    def test_a_bike_passes_one_on(self):
        bike, key, now = self.connect(people=[self.keys['Ana']]), self.keys['Ana'], ms(self.clock.now)
        self.assertEqual(self.gym.change_machine_photo(bike, key, {'jpeg': text(made()), 'updatedAt': now})['photo']['bytes'], len(made()))
        self.assertEqual(self.gym.machine_photo(bike, key)[2], made())
        with self.assertRaises(Refused) as caught:
            self.gym.change_machine_photo(bike, key, {'jpeg': None, 'updatedAt': now - 1})
        self.assertEqual((caught.exception.status, caught.exception.extra['photo']['bytes']), (409, len(made())))
        for wrong in ({'jpeg': text(made())}, {'updatedAt': now}, [], {'jpeg': 'x', 'updatedAt': now}):
            with self.assertRaises(Refused):
                self.gym.change_machine_photo(bike, key, wrong)
        for who in (self.keys['Ben'], 'nobody'):                    # not on this bike
            with self.assertRaises(Refused) as caught:
                self.gym.machine_photo(bike, who)
            self.assertEqual(caught.exception.status, 404)
        self.machines.remove(bike['id'])
        with self.assertRaises(Refused) as caught:
            self.gym.machine_photo(bike, key)
        self.assertEqual(caught.exception.status, 401)


if __name__ == '__main__':
    unittest.main()
