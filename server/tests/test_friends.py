"""Friends in other homes: nothing leaves before somebody wants it, only the promised numbers leave, and strangers' posts do no harm."""
import json
import os
import sqlite3
import tempfile
import time
import unittest
from unittest.mock import patch
import uuid

from gym import friends, nostr, posts, qr, relays, serve
from gym.friends import Friends
from made_up_relay import Relay
from test_household import Home
import trainer_client as trainer

# The test vectors of BIP 340: secret key, public key, random bytes, message, signature.
SIGNED = ('B7E151628AED2A6ABF7158809CF4F3C762E7160F38B4DA56A784D9045190CFEF',
          'DFF1D77F2A671C5F36183726DB2341BE58FEAE1DA2DECED843240F7B502BA659',
          '0000000000000000000000000000000000000000000000000000000000000001',
          '243F6A8885A308D313198A2E03707344A4093822299F31D0082EFA98EC4E6C89',
          '6896BD60EEAE296DB48A229FF71DFE071BDE413E6D43F917DC8DCF8C78DE33418906D11AC976ABCCB20B091292BFF4EA897EFCB639EA871CFA95F6DE339E4B0A')
WRONG = {
    'a key that is not on the curve': ('EEFDEA4CDB677750A420FEE807EACF21EB9898AE79B9768766E4FAA04A2D4A34', SIGNED[4]),
    'an odd y': (SIGNED[1], 'FFF97BD5755EEEA420453A14355235D382F6472F8568A18B2F057A14602975563CC27944640AC607CD107AE10923D9EF7A73C643E166BE5EBEAFA34B1AC553E2'),
    'another message': (SIGNED[1], '1FA62E331EDBC21C394792D2AB1100A7B432B013DF3F6FF4F99FCB33E0E1515F28890B3EDB6E7189B630448B515CE4F8622A954CFE545735AAEA5134FCCDB2BD'),
    'r as large as the field': (SIGNED[1], 'FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEFFFFFC2F69E89B4C5564D00349106B8497785DD7D1D713A8AE82B32FA79D5F7FC407D39B'),
    's as large as the order': (SIGNED[1], '6CFF5C3BA86C69EA4B7376F31A9BCB4F74C1976089B2D9963DA2E5543E177769FFFFFFFFFFFFFFFFFFFFFFFFFFFFFFFEBAAEDCE6AF48A03BBFD25E8CD0364141')}


def setUpModule():
    """Friends is taken out for now. These tests keep it working for the day it comes back."""
    for change in (patch.object(friends, 'ON', True), patch.dict(os.environ, PELOTONAL_FRIENDS='on')):
        change.start()
        unittest.addModuleCleanup(change.stop)


class SignatureTests(unittest.TestCase):
    def test_the_vectors_of_the_standard(self):
        secret, public, extra, message, signature = map(bytes.fromhex, SIGNED)
        self.assertEqual(public.hex(), nostr.public_key(secret))
        self.assertEqual(signature, nostr.sign(message, secret, extra))
        self.assertTrue(nostr.verify(message, public, signature))
        for why, (key, sign) in WRONG.items():
            with self.subTest(why):
                self.assertFalse(nostr.verify(message, bytes.fromhex(key), bytes.fromhex(sign)))

    def test_every_change_of_a_post_is_noticed(self):
        post = nostr.event(nostr.new_key(), 30101, [['d', 'x']], 'quote " and\nline 💪')
        self.assertTrue(nostr.genuine(post))
        other = nostr.public_key(nostr.new_key())
        for change in ({'content': 'other'}, {'pubkey': other}, {'created_at': post['created_at'] + 1}, {'kind': 7}, {'tags': []},
                       {'id': '0' * 64}, {'sig': '0' * 128}, {'content': '\ud800'}, {'tags': [[1]]}, {'created_at': True}):
            with self.subTest(change):
                self.assertFalse(nostr.genuine({**post, **change}))
        self.assertFalse(nostr.genuine('text'))

    def test_a_friend_code_survives_typing_and_a_wrong_letter_is_noticed(self):
        public = '3bf0c63fcb93463407af97a5e5ee64fa883d107ef9e558472c4eb9aaaefa459d'          # the example of NIP-19
        code = 'npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6'
        self.assertEqual(code, nostr.code(public))
        for typed in (code, ' ' + code[:20] + '\n' + code[20:], code.upper(), 'nostr:' + code, public, public.upper()):
            self.assertEqual(public, nostr.read_code(typed), typed)
        for typed in (code[:-1], code[:-1] + 'q', code.replace('8', '9', 1), 'nsec1' + code[5:], '', None, 7, '0' * 64, 'f' * 64):
            self.assertIsNone(nostr.read_code(typed), typed)

    def test_the_picture_of_a_code(self):
        rows = qr.rows('npub180cvv07tjdrrgpa0j7j7tmnyl2yr6yr7l8j4s3evf6u64th6gkwsyjh6w6')
        self.assertEqual((37, {37}), (len(rows), set(map(len, rows))))
        self.assertEqual(READ_BY_A_PHONE, sum(int(row, 2) << 37 * at for at, row in enumerate(rows)) % (2 ** 61 - 1))

    def test_longer_codes_get_a_larger_picture(self):
        text = 'homegym://connect/gym.example.org#hgc_' + 'aB3_-xYz' * 30
        for length, (size, read) in LARGER_READ_BY_A_MAC.items():
            rows = qr.rows(text[:length])
            self.assertEqual((size, {size}), (len(rows), set(map(len, rows))))
            self.assertEqual(read, sum(int(row, 2) << size * at for at, row in enumerate(rows)) % (2 ** 61 - 1))
        with self.assertRaises(ValueError):
            qr.rows(text[:181])


class Bench:
    """A household without the web, with its own clock."""

    def __init__(self, test, relay_urls, people=('River', 'Kai')):
        temp = tempfile.TemporaryDirectory()
        test.addCleanup(temp.cleanup)
        self.home = Home(temp.name)
        self.home.cli('setup_server.py', '--time-zone', 'Europe/London', '--trainer-serial', 'FICTIONAL_33',
                      *[word for name in people for word in ('--person', name)], '--port', str(self.home.trainer))
        friends.choose_relays(self.home.data, relay_urls)
        self.gym = serve.Gym(self.home.data)
        self.gym.prepare()
        self.friends, self.time = self.gym.friends, time.time()
        self.friends.clock = lambda: self.time
        self.uid = {row['displayName']: row['nativeUserId'] for row in self.gym.people.directory()}

    def on(self, name, **wanted):
        self.friends.settings(self.uid[name], {'on': True, 'nickname': name + ' lifts', **wanted})
        return self.page(name)

    def page(self, name):
        return self.friends.page(self.uid[name])

    def finish(self, name, title='Push', **more):
        """A finished workout, straight in the history."""
        done = summary(title, **more)
        entry = type('Entry', (), {'id': done['id'], 'at': friends.when(done['UTCTimestamp'])})
        past = type('Past', (), {'entries': [entry]})
        real_past, real_summary = self.gym.history.past, self.gym.recordings.summary
        uid = self.uid[name]
        self.gym.history.past = lambda who: type('Past', (), {'entries': [entry, *real_past(who).entries]}) if who == uid else real_past(who)
        self.gym.recordings.summary = lambda who, ident: done if ident == done['id'] else real_summary(who, ident)
        return done['id']


def iso(seconds):
    return time.strftime('%Y-%m-%dT%H:%M:%S.000Z', time.gmtime(seconds))


def summary(title='Push', *, pounds=4321, minutes=42, bests=('Bench Press',), ended=None):
    ended = ended or time.time()
    group = lambda name: {'movementId': str(uuid.uuid4()), 'movementName': name, 'sets': [{'prs': []}, {'prs': ['Strength'] if name in bests else []}]}
    return {'id': str(uuid.uuid4()), 'workoutId': str(uuid.uuid4()), 'userId': 'secret-user-id', 'name': title, 'duration': minutes * 60, 'totalVolume': pounds, 'totalReps': 80,
            'UTCTimestamp': iso(ended - minutes * 60), 'endTime': iso(ended), 'movementSets': [group('Bench Press'), group('Seated Row')],
            'workoutHeartRate': {'avgHeartRate': 141}, 'calories': [{'calories': 333}]}


class FriendsTest(unittest.TestCase):
    def setUp(self):
        self.relay = Relay()
        self.addCleanup(self.relay.close)
        real = relays.connect

        def only_here(host, *more):
            self.assertEqual('127.0.0.1', host, 'a test wanted to talk to a real relay')
            return real(host, *more)
        self.enterContext(patch.object(relays, 'connect', only_here))

    def two(self):
        """Two homes that follow each other and share their workouts."""
        one, two = Bench(self, [self.relay.url]), Bench(self, [self.relay.url], ('Toni',))
        river, toni = one.on('River', workouts=True), two.on('Toni', workouts=True)
        one.friends.follow(one.uid['River'], toni['code'], 'Toni K')
        two.friends.follow(two.uid['Toni'], river['code'])
        return one, two


class SharingTests(FriendsTest):
    def test_nothing_leaves_before_somebody_turns_it_on(self):
        home = Bench(self, [self.relay.url])
        home.finish('River')
        self.assertEqual({'on': False, 'nickname': '', 'canRide': False, 'leftovers': False}, home.page('River'))
        self.assertFalse(home.friends._used())
        home.friends.look()
        self.assertEqual(([], []), (self.relay.told, self.relay.asked))
        page = home.on('River')                               # following only: workouts stay here
        self.assertFalse(page['workouts'] or page['rides'])
        home.finish('River')
        home.friends.look()
        self.assertEqual([], self.relay.told)
        self.assertEqual(1, len(self.relay.asked))

    def test_only_what_is_finished_afterwards_is_shared_and_only_once(self):
        home = Bench(self, [self.relay.url])
        home.finish('River', 'Before', ended=time.time() - 60)
        home.on('River', workouts=True)
        home.finish('River', 'After', ended=time.time() + 30)
        home.finish('Kai', 'Of somebody else', ended=time.time() + 30)
        home.finish('River', 'Too short', ended=time.time() + 30, minutes=0)
        for _ in range(3):
            home.friends.look()
        self.assertEqual(['After'], [json.loads(event['content'])['routineName'] for event in self.relay.told])
        self.assertEqual(['After'], [row['title'] for row in home.page('River')['posts']])

    def test_a_post_has_the_promised_numbers_and_nothing_of_the_home(self):
        home = Bench(self, [self.relay.url])
        home.on('River', workouts=True)
        home.friends.settings(home.uid['River'], {'nickname': 'Iron Otter'})
        ident = home.finish('River', ended=time.time() + 5)
        home.friends.look()
        event, = self.relay.told
        self.assertTrue(nostr.genuine(event))
        content = json.loads(event['content'])
        self.assertEqual(('workout_completion', 'Iron Otter', 'Push', 'Push', 4321, 4, 4, 80, 1, 2520, ['Bench Press'], 'pelotonal'),
                         tuple(content[key] for key in ('type', 'userName', 'routineName', 'templateName', 'totalVolumeLb', 'totalSets',
                                                        'setsCount', 'repsCount', 'prCount', 'durationSec', 'prs', 'app')))
        self.assertEqual((30101, ['app', 'pelotonal'], ['title', 'Push']), (event['kind'], event['tags'][3], event['tags'][4]))
        # None of the ids, names and body numbers this household has.
        everything = event['content'] + json.dumps(event['tags']) + ''.join(self.relay.heads)
        for secret in ('River', 'Kai', ident, home.uid['River'], home.gym.id, 'FICTIONAL_33', 'secret-user-id', 'Europe'):
            self.assertNotIn(secret, everything)
        # Heart rates. Any digits can be in the id of the post, in its time and in what the connection itself says.
        told = json.dumps({key: value for key, value in content.items() if key not in ('sessionId', 'completedAt')})
        for secret in ('141', '333'):
            self.assertNotIn(secret, told)

    def test_friends_see_each_other_and_react(self):
        one, two = self.two()
        one.finish('River', ended=time.time() + 5)
        one.friends.look()
        two.friends.look()
        row, = two.page('Toni')['posts']
        self.assertEqual(('River lifts', False, 'workout', 4321, 4, 80, 2520, ['Bench Press'], 'Pelotonal'),
                         tuple(row[key] for key in ('name', 'mine', 'kind', 'pounds', 'sets', 'reps', 'seconds', 'bests', 'app')))
        self.assertEqual(1, two.page('Toni')['unseen'])
        two.friends.seen(two.uid['Toni'])
        two.friends.react(two.uid['Toni'], row['id'], '🔥', True)
        two.friends.react(two.uid['Toni'], row['id'], '🔥', True)       # a second tap of a slow finger is not a second one
        two.friends.look()
        one.friends.look()
        sign = lambda home, name: home.page(name)['posts'][0]['reactions'][1]
        self.assertEqual({'emoji': '🔥', 'count': 1, 'mine': False, 'names': ['Toni K']}, sign(one, 'River'))
        self.assertEqual({'emoji': '🔥', 'count': 1, 'mine': True, 'names': []}, sign(two, 'Toni'))
        two.friends.react(two.uid['Toni'], row['id'], '🔥', False)
        two.friends.look()
        one.friends.look()
        self.assertEqual(0, sign(one, 'River')['count'])
        self.assertEqual('River lifts', two.page('Toni')['friends'][0]['name'])      # their own nickname, none was typed

    def test_what_is_taken_back_stays_gone(self):
        one, two = self.two()
        one.finish('River', ended=time.time() + 5)
        one.friends.look()
        two.friends.look()
        one.friends.take_back(one.uid['River'], one.page('River')['posts'][0]['id'])
        for home in (one, two, one, two):                    # this relay keeps the post although it was asked to delete it
            home.friends.look()
        self.assertEqual(([], []), (one.page('River')['posts'], two.page('Toni')['posts']))
        request, = self.relay.of(posts.GONE)
        self.assertEqual(['e', 'a', 'k'], [tag[0] for tag in request['tags']])

    def test_turning_it_off_keeps_back_what_still_waits(self):
        home = Bench(self, [self.relay.url])
        home.on('River', workouts=True)
        home.finish('River', ended=time.time() + 5)
        with patch.object(friends.Friends, '_visit', lambda *_: ({}, None)):
            home.friends._due = lambda *_: []                # made, but the thread has not taken it along yet
            home.friends.look()
        del home.friends._due
        self.assertTrue(home.page('River')['posts'][0]['waiting'])
        home.friends.settings(home.uid['River'], {'on': False})
        home.friends.look()
        self.assertEqual(([], False), (self.relay.told, home.friends._used()))
        page = home.on('River', workouts=True)
        home.friends.look()
        self.assertEqual(([], []), (page['posts'], self.relay.told))

    def test_everything_can_be_taken_back_after_turning_it_off(self):
        home = Bench(self, [self.relay.url])
        home.on('River', workouts=True)
        home.finish('River', ended=time.time() + 5)
        home.friends.look()
        home.friends.settings(home.uid['River'], {'on': False})
        self.assertTrue(home.page('River')['leftovers'])
        home.friends.take_back(home.uid['River'])
        self.relay.obeys = True
        home.friends.look()
        self.assertEqual([posts.GONE], [event['kind'] for event in self.relay.events.values()])
        self.assertFalse(home.page('River')['leftovers'])

    def test_a_relay_that_is_away_or_refuses_costs_nothing(self):
        other = Relay()
        self.addCleanup(other.close)
        home = Bench(self, [self.relay.url, other.url, 'ws://127.0.0.1:9'])
        home.on('River', workouts=True)
        home.finish('River', ended=time.time() + 5)
        other.answer = lambda _event: 'rate-limited: slow down'
        home.friends.look()
        self.assertEqual((1, 0, ''), (len(self.relay.events), len(other.events), home.page('River')['problem']))
        self.assertFalse(home.page('River')['posts'][0]['waiting'])
        other.answer = lambda _event: ''
        home.friends.look()                                  # too early: it is asked again after a minute
        self.assertEqual((1, 0), (len(self.relay.told), len(other.events)))
        home.time += 61
        home.friends.look()
        self.assertEqual((1, 1), (len(self.relay.told), len(other.events)))
        home.time += friends.GIVE_UP
        home.friends.look()
        with home.friends.store.read() as db:
            self.assertEqual(0, db.execute('SELECT COUNT(*) FROM sending').fetchone()[0])

    def test_without_the_internet_the_page_says_so_and_the_post_waits(self):
        home = Bench(self, ['ws://127.0.0.1:9'])
        home.on('River', workouts=True)
        home.finish('River', ended=time.time() + 5)
        home.friends.look()
        page = home.page('River')
        self.assertEqual((friends.ALONE, True), (page['problem'], page['posts'][0]['waiting']))

    def test_a_damaged_list_of_relays_never_becomes_the_public_ones(self):
        home = Bench(self, [self.relay.url])
        for text in ('{', '{"relays": []}', '{"relays": ["https://example.org"]}', '{"relays": "wss://nos.lol"}'):
            (home.home.data / friends.FILE).write_text(text)
            with patch('sys.stderr'):
                self.assertEqual([], friends.relays_of(home.home.data), text)
        self.assertRaises(ValueError, friends.choose_relays, home.home.data, ['wss://ok.example.org', 'nonsense'])
        friends.choose_relays(home.home.data, [])
        self.assertEqual(list(friends.RELAYS), friends.relays_of(home.home.data))


class StrangerTests(FriendsTest):
    def follow_stranger(self):
        home, secret = Bench(self, [self.relay.url]), nostr.new_key()
        home.on('River')
        home.friends.follow(home.uid['River'], nostr.code(nostr.public_key(secret)))
        return home, secret

    def bring(self, *events):
        self.relay.events.update({event['id']: event for event in events})

    def swonal(self, secret, kind=30101, at=None, **content):
        """A post as Swonal writes it."""
        usual = {'type': 'workout_completion', 'sessionId': 'abc', 'userName': 'Rob', 'routineName': 'Leg Day', 'totalVolumeLb': 22000,
                 'durationSec': 3000, 'setsCount': 18, 'repsCount': 160, 'prs': ['Goblet Squat'], 'completedAt': iso(time.time())}
        return nostr.event(secret, kind, [['d', 'swonal-session-%s' % uuid.uuid4()], ['t', 'swonal'], ['app', 'swonal']],
                           json.dumps({**usual, **content}), at)

    def test_a_post_of_swonal_is_shown(self):
        home, secret = self.follow_stranger()
        self.bring(self.swonal(secret))
        home.friends.look()
        row, = home.page('River')['posts']
        self.assertEqual(('Rob', 'Leg Day', 22000, 18, 160, 3000, ['Goblet Squat'], 'Swonal'),
                         tuple(row[key] for key in ('name', 'title', 'pounds', 'sets', 'reps', 'seconds', 'bests', 'app')))

    def test_both_kinds_of_reactions_of_swonal_count(self):
        home, secret = self.follow_stranger()
        home.on('River', workouts=True)
        home.finish('River', ended=time.time() + 5)
        home.friends.look()
        post, = self.relay.of(30101)
        tags = [['e', post['id']], ['p', post['pubkey']], ['k', '30101']]
        self.bring(nostr.event(secret, 7, tags, json.dumps({'emoji': '💪', 'targetEventId': post['id']})),       # its tablet
                   nostr.event(secret, 7, tags, '🏆'), nostr.event(secret, 7, tags, '👎'),                         # its server
                   nostr.event(nostr.new_key(), 7, tags, '🔥'))                                                   # nobody we follow
        home.friends.look()
        self.assertEqual([1, 0, 1], [sign['count'] for sign in home.page('River')['posts'][0]['reactions']])

    def test_false_and_foreign_posts_are_left_out(self):
        home, secret = self.follow_stranger()
        good, forged = self.swonal(secret), self.swonal(secret, routineName='Forged')
        forged['content'] = forged['content'].replace('22000', '99000')
        stranger = nostr.new_key()
        steal = nostr.event(stranger, 5, [['e', good['id']], ['a', '30101:%s:%s' % (good['pubkey'], good['tags'][0][1])]], '')
        self.bring(good, forged, self.swonal(stranger), steal, self.swonal(secret, at=int(time.time()) + 90000),
                   self.swonal(secret, type='something'), nostr.event(secret, 30101, [], 'no json'), nostr.event(secret, 1, [], 'hello'))
        with patch.object(self.relay, 'fits', lambda *_: True):                                   # it sends what nobody asked for
            home.friends.look()
        self.assertEqual([good['id']], [row['id'] for row in home.page('River')['posts']])

    def test_odd_values_become_harmless(self):
        home, secret = self.follow_stranger()
        self.bring(self.swonal(secret, routineName='A\u202eB\n<b>' + 'x' * 500, userName=['no'], totalVolumeLb=-5, setsCount='9', repsCount=True,
                               durationSec=1e300, prs=[1, 'Bench\u0000 Press', {}] + ['y'] * 90, completedAt='2199-01-01T00:00:00Z'))
        home.friends.look()
        row, = home.page('River')['posts']
        self.assertEqual((0, 0, 0, 0), tuple(row[key] for key in ('pounds', 'sets', 'reps', 'seconds')))
        self.assertTrue(row['title'].startswith('AB <b>x') and len(row['title']) == posts.MOST_TITLE)
        self.assertEqual('Bench Press', row['bests'][0])
        self.assertLessEqual(len(row['bests']), posts.MOST_BESTS)
        self.assertTrue(row['name'].startswith('Friend '))
        self.assertLess(row['at'], '2199')

    def test_a_relay_may_send_garbage(self):
        home, secret = self.follow_stranger()
        for answers in ([['EVENT']], [['NOTICE', 'x']], [['EVENT', None, 5]], [7], [{}], [[]], [['CLOSED']]):
            with self.subTest(answers), patch.object(self.relay, 'hear', lambda line, said, rows=answers: [
                    self.relay.say(line, *row) if isinstance(row, list) else line.wfile.write(b'\x81\x01x') for row in rows]
                    + [self.relay.say(line, 'EOSE', said[1])] if said[0] == 'REQ' else None):
                home.friends.look()
                self.assertEqual(([], ''), (home.page('River')['posts'], home.friends._problem))

    def test_forgetting_a_friend_forgets_the_posts(self):
        home, secret = self.follow_stranger()
        self.bring(self.swonal(secret))
        home.friends.look()
        home.friends.unfollow(home.uid['River'], nostr.code(nostr.public_key(secret)))
        home.friends.look()
        page = home.page('River')
        self.assertEqual(([], []), (page['posts'], page['friends']))
        with home.friends.store.read() as db:
            self.assertEqual(0, db.execute('SELECT COUNT(*) FROM posts').fetchone()[0])


class WorkoutTests(FriendsTest):
    def test_a_workout_goes_to_another_home_and_back_exactly(self):
        one, two = self.two()
        mine = one.gym.library.shelf(one.uid['River'])
        for body in mine:
            one.friends.share(one.uid['River'], body['id'])
        one.friends.look()
        two.friends.look()
        from companion import builder
        rows = two.page('Toni')['posts']
        self.assertEqual(sorted(body['title'] for body in mine), sorted(row['title'] for row in rows))
        for row in rows:
            source = next(body for body in mine if body['title'] == row['title'])
            saved = two.friends.adopt(two.uid['Toni'], row['id'])
            self.assertEqual(row['title'] + ' (from River lifts)', saved['title'])
            self.assertEqual(saved, two.friends.adopt(two.uid['Toni'], row['id']))                # twice is the same one
            body = two.gym.library.workout(two.uid['Toni'], saved['workoutId'])
            self.assertEqual(builder.blocks_from_workout(source), builder.blocks_from_workout(body), row['title'])
        everything = json.dumps(self.relay.told)
        self.assertNotIn(one.uid['River'], everything)
        self.assertNotIn(mine[0]['id'], everything)

    def test_single_warm_ups_and_last_sets_survive_and_a_block_of_rest_does_not_matter(self):
        one, two = self.two()
        from companion import builder
        uid, catalog = one.uid['River'], one.gym.library.catalog()
        ident = next(row['id'] for row in catalog.values() if row['name'] == 'Bench Press')
        body = builder.expand({'title': 'Heavy', 'blocks': [
            {'rounds': 3, 'items': [{'movementId': ident, 'reps': 8, 'warmUpSet': True, 'lastSet': 'burnout', 'restSec': 60}]},
            {'rounds': 2, 'items': [{'movementId': ident, 'reps': 5, 'warmUp': True, 'restSec': 30}]}]}, catalog, uid, str(uuid.uuid4()))
        lonely = dict(next(row for row in body['sets'] if row['movementId'] == posts.REST), id=str(uuid.uuid4()),
                      blockNumber=3, setGroup=1, round=1, repetition=1, repetitionTotal=1)
        with patch.object(one.gym.library, 'workout', lambda *_: {**body, 'sets': [*body['sets'], lonely]}):
            one.friends.share(uid, body['id'])
        one.friends.look()
        two.friends.look()
        saved = two.friends.adopt(two.uid['Toni'], two.page('Toni')['posts'][0]['id'])
        self.assertEqual(builder.blocks_from_workout(body), builder.blocks_from_workout(two.gym.library.workout(two.uid['Toni'], saved['workoutId'])))

    def test_the_same_name_with_other_equipment_is_another_movement(self):
        rows = {name: {'id': name, 'name': 'Row', 'onMachine': thing != 'none', 'onMachineInfo': {'accessory': thing}}
                for name, thing in (('bar', 'StraightBar'), ('floor', 'none'), ('handles', 'Handles'), ('loops', 'Loops'))}
        for want, accessory, hits in (('bar', 'BAR', ('handles', 'bar')), ('handles', 'BAR', ('floor', 'handles')), ('floor', 'BODYWEIGHT', ('bar', 'floor')),
                                      (None, 'BODYWEIGHT', ('bar',)), (None, 'ROPE', ('floor',)), ('floor', None, ('floor', 'bar')), ('loops', 'HANDLES', ('loops',)),
                                      ('bar', 7, ('bar',)), (None, None, ())):
            with self.subTest(accessory=accessory, hits=hits):
                self.assertEqual(want, posts._same_equipment(list(hits), accessory, rows))

    def test_what_swonal_gets(self):
        home = Bench(self, [self.relay.url])
        home.on('River')
        body = home.gym.library.shelf(home.uid['River'])[0]
        home.friends.share(home.uid['River'], body['id'])
        home.friends.look()
        event, = self.relay.told
        content = json.loads(event['content'])
        self.assertEqual((30102, 'routine_share', 'River lifts', body['title']),
                         (event['kind'], content['type'], content['authorName'], content['name']))
        used = {item['exerciseId'] for block in content['blocks'] for item in block['items']}
        self.assertEqual(used, {ref['id'] for ref in content['exercises']})
        for block in content['blocks']:
            self.assertIn(block['blockType'], ('STRAIGHT_SET', 'SUPERSET', 'CIRCUIT'))
            for item in block['items']:
                self.assertTrue(item['autoWeight'] and item['targetWeightLb'] <= 10 and 1 <= item['sets'] <= 10)

    def shared(self, blocks, names):
        """A workout plan as Swonal shares it."""
        ids = {name: str(uuid.uuid4()) for name in names}
        for block in blocks:
            for item in block['items']:
                item['exerciseId'] = ids[item['exerciseId']]
        return nostr.event(nostr.new_key(), 30102, [['d', 'swonal-routine-1'], ['app', 'swonal']], json.dumps({
            'type': 'routine_share', 'name': 'Upper A', 'description': '', 'authorName': 'Huz', 'blocks': blocks,
            'exercises': [{'id': ident, 'name': name} for name, ident in ids.items()]}))

    def adopted(self, event):
        from companion import builder
        gym = Bench(self, [self.relay.url]).gym
        uid = gym.people.directory()[0]['nativeUserId']
        body = posts.adopt(event, 'Huz', gym.library.catalog(), uid, str(uuid.uuid4()))
        gym.library.create(uid, body)
        names = {row['id']: row['name'] for row in gym.library.catalog().values()}
        return [(block['rounds'], [(item['name'], item['reps'] or -item['seconds'], item['restSec']) for item in block['items']])
                for block in builder.blocks_from_workout(body, names)]

    def test_a_workout_of_swonal_becomes_ours(self):
        item = lambda name, sets, reps, **more: {'exerciseId': name, 'sets': sets, 'targetReps': reps, 'mode': 'standard', **more}
        event = self.shared([
            {'blockType': 'SUPERSET', 'restSeconds': 45, 'items': [item('Standing Chest Press', 2, 8), item('Seated Cable Row', 2, 8)]},
            {'blockType': 'STRAIGHT_SET', 'restSeconds': 60, 'items': [item('Barbell Deadlift', 3, 5), item('Pillar Bridge', 2, 0, targetSeconds=40)]},
            {'blockType': 'CIRCUIT', 'restSeconds': 0, 'items': [item('Single-Arm Bent Over Row', 3, 10), item('Single-Arm Bent Over Row', 3, 10)]},
        ], ['Standing Chest Press', 'Seated Cable Row', 'Barbell Deadlift', 'Pillar Bridge', 'Single-Arm Bent Over Row'])
        self.assertEqual([(2, [('Standing Chest Press', 8, 0), ('Seated Row', 8, 45)]), (3, [('Barbell Deadlift', 5, 60)]), (2, [('Plank', -40, 60)]),
                          (3, [('Single-Arm Bent Over Row', 10, 0)])], self.adopted(event))

    def test_a_movement_that_is_not_here_refuses_the_whole_workout(self):
        item = {'sets': 2, 'targetReps': 8, 'mode': 'standard'}
        event = self.shared([{'blockType': 'SUPERSET', 'items': [{**item, 'exerciseId': name} for name in ('Bench Press', 'Turkish Swing', 'Moon Walk')]}],
                            ['Bench Press', 'Turkish Swing', 'Moon Walk'])
        with self.assertRaisesRegex(ValueError, r'^This workout needs movements you do not have: Turkish Swing, Moon Walk$'):
            self.adopted(event)
        for broken in ('x', [1], [{'items': 5}], [{'items': [{}]}], []):
            with self.subTest(broken), self.assertRaises(ValueError):
                self.adopted(nostr.event(nostr.new_key(), 30102, [['app', 'swonal']], json.dumps({'type': 'routine_share', 'blocks': broken})))
            with self.subTest(exact=broken), self.assertRaises(ValueError):
                self.adopted(nostr.event(nostr.new_key(), 30102, [['app', 'pelotonal']], json.dumps({'type': 'routine_share', 'exactBlocks': broken})))


class RideTests(FriendsTest):
    def test_a_ride_is_shared_and_leaves_with_the_ride(self):
        home, rides = Bench(self, [self.relay.url]), {}
        home.friends.rides = lambda _profile, since: ([ride for ride in rides.values() if ride and since], [ident for ident, ride in rides.items() if not ride])
        home.on('River', rides=True)
        rides['r1'] = {'id': 'r1', 'rider': 'p1', 'durationMs': 1800000, 'measuredMs': 1800000, 'workJoules': 270000, 'distanceMeters': 14484,
                       'averageHeart': 141, 'averageCadence': 84.6, 'title': 'Evening Climb', 'completedAt': iso(time.time())}
        home.friends.look()
        home.friends.look()
        event, = self.relay.told
        self.assertNotIn('141', event['content'].replace(json.loads(event['content'])['sessionId'], ''))
        row, = home.page('River')['posts']
        self.assertEqual(('ride', 'Evening Climb', 9.0, 150, 85, 1800), tuple(row[key] for key in ('kind', 'title', 'miles', 'watts', 'cadence', 'seconds')))
        rides['r1'] = None
        home.friends.look()
        self.assertEqual(([], 1), (home.page('River')['posts'], len(self.relay.of(posts.GONE))))


class WebTests(FriendsTest):
    def test_the_trainer_and_the_phone_use_it(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        home = Home(temp.name)
        home.setup('--url', 'https://home.example.org')
        home.admin('friends', '--relay', self.relay.url)
        token = home.admin('phone', 'River', '--read', 'Kai')
        with home.running():
            river, kai = trainer.Person(home, 'River'), trainer.Person(home, 'Kai')
            self.assertFalse(river.call('/local/friends/{me}')['on'])
            page = river.call('/local/friends/{me}', {'on': True, 'nickname': 'Otter', 'workouts': True}, 'PUT')
            self.assertTrue(page['on'] and page['workouts'] and page['canRide'])
            self.assertEqual('Otter', kai.call('/local/friends/{me}', {'on': True, 'nickname': 'Heron'}, 'PUT')['nearby'][0]['name'])
            river.call('/local/friends/' + kai.id, expected=401)
            river.call('/local/friends/{me}/follow', {'code': 'npub1nonsense'}, expected=400)
            catalog = {row['id']: row for row in river.call('/v6/api/movements')}
            body = river.workout(next(iter(river.custom())))
            with sqlite3.connect(home.data / 'private/friends.sqlite3') as db:
                db.execute("UPDATE members SET workouts_since='2020-01-01T00:00:00.000Z' WHERE workouts_since IS NOT NULL")
            db.close()                                       # the recording below plays an hour ago
            trainer.record([river], body, catalog)
            for _ in range(200):                             # the post goes out by itself
                if self.relay.told:
                    break
                time.sleep(.05)
            self.assertEqual(body['title'], json.loads(self.relay.told[0]['content'])['routineName'])
            me = home.get('/v1/me', token)[1]
            keys = {row['name']: '/v1/profiles/' + row['key'] for row in me['profiles']}
            self.assertTrue(me['friends'])
            code, seen = home.get(keys['River'] + '/friends', token)
            self.assertEqual((200, body['title'], True), (code, seen['posts'][0]['title'], seen['posts'][0]['mine']))
            self.assertEqual(403, home.get(keys['Kai'] + '/friends', token)[0])
            friend = kai.call('/local/friends/{me}')['code']
            code, answer = home.get(keys['River'] + '/friends/follow', token, method='POST', body={'code': friend})
            self.assertEqual((200, ['Heron']), (code, [row['name'] for row in answer['friends']]))
            code, answer = home.get(keys['River'] + '/friends/follow', token, method='POST', body={'code': 'npub1x'})
            self.assertEqual((400, 'This is not a friend code. It begins with npub1'), (code, answer['error']))
            code, answer = home.get(keys['River'] + '/friends/follow/' + friend, token, method='DELETE')
            self.assertEqual((200, []), (code, answer['friends']))
            self.assertEqual(200, home.get(keys['River'] + '/friends/share', token, method='POST', body={'workoutId': body['id']})[0])
            home.get(keys['River'] + '/friends/follow', token, method='POST', body={'code': friend})
            kai.call('/local/friends/{me}/share', {'workoutId': kai.workout(next(iter(kai.custom())))['id']})
            plan = next(row for row in home.get(keys['River'] + '/friends', token)[1]['posts'] if not row['mine'])
            code, saved = home.get(keys['River'] + '/friends/save', token, method='POST', body={'post': plan['id']})
            self.assertEqual((201, plan['title'] + ' (from Heron)'), (code, saved['title']))
            mine = {row['workoutId']: row['madeHere'] for row in home.get(keys['River'] + '/custom-workouts', token)[1]['items']}
            self.assertTrue(mine[saved['workoutId']])        # the phone saved it, so the phone may remove it
            self.assertEqual(204, home.get(keys['River'] + '/custom-workouts/' + saved['workoutId'], token, method='DELETE')[0])
            self.assertEqual(404, home.get(keys['River'] + '/friends/relays', token)[0])
            self.assertEqual(200, home.get(keys['River'] + '/friends/posts/' + seen['posts'][0]['id'], token, method='DELETE')[0])
        self.assertIn(self.relay.url, home.admin('friends'))


class TakenOutTests(unittest.TestCase):
    def test_nobody_sees_it_and_nothing_goes_out(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        home, relay = Home(temp.name), Relay()
        self.addCleanup(relay.close)
        home.setup('--url', 'https://home.example.org')
        home.admin('friends', '--relay', relay.url)
        token = home.admin('phone', 'River')
        with home.running():                                 # turned on and shared, from a version that had it
            river = trainer.Person(home, 'River')
            river.call('/local/friends/{me}', {'on': True, 'nickname': 'Otter', 'workouts': True}, 'PUT')
        asked = len(relay.told)
        with patch.object(friends, 'ON', False), patch.dict(os.environ, PELOTONAL_FRIENDS=''), home.running():
            river = trainer.Person(home, 'River')
            river.call('/local/friends/{me}', expected=404)
            river.call('/local/friends/{me}/share', {'workoutId': next(iter(river.custom()))}, expected=404)
            trainer.record([river], river.workout(next(iter(river.custom()))), {row['id']: row for row in river.call('/v6/api/movements')})
            me = home.get('/v1/me', token)[1]
            self.assertIs(False, me['friends'])
            self.assertEqual(404, home.get('/v1/profiles/%s/friends' % me['profiles'][0]['key'], token)[0])
            self.assertNotIn('friends', [row['key'] for row in home.get('/v1/gym', token)[1]['gym']])
            time.sleep(.5)
        self.assertEqual(asked, len(relay.told))


READ_BY_A_PHONE = 122482091456449445          # this picture was read back with the reader of an iPhone
# The same for versions 6 to 9: {letters: (size, sum)}, each read back with Core Image.
LARGER_READ_BY_A_MAC = {106: (41, 1349256461693398166), 122: (45, 1153457439831284461), 152: (49, 1692958581593606741), 180: (53, 1353964126055859786)}

if __name__ == '__main__':
    unittest.main()
