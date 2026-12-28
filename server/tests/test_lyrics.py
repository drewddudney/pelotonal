"""The words of a song: what is taken from the site and what is not. A stand-in answers; nothing leaves this computer."""
import io
import json
import threading
import time
import unittest
import urllib.error
from unittest.mock import patch
import urllib.parse

from gym import lyrics, music

SHEET = '[00:01.00]one\n[00:05.00]two'


def song(name, artist='The Examples', length=258.0, sheet=SHEET):
    return {'trackName': name, 'artistName': artist, 'duration': length, 'syncedLyrics': sheet}


class LyricsTests(unittest.TestCase):
    def setUp(self):
        self.exact, self.there, self.asked = None, [], []
        site = patch.object(lyrics.urllib.request, 'urlopen', self.answer)
        site.start()
        self.addCleanup(site.stop)

    def answer(self, request, timeout):
        url = urllib.parse.urlsplit(request.full_url)
        self.assertEqual(('https', 'lrclib.net'), (url.scheme, url.netloc))
        self.asked.append((url.path, dict(urllib.parse.parse_qsl(url.query, keep_blank_values=True))))
        if url.path == '/api/get' and self.exact is None:
            raise urllib.error.HTTPError(request.full_url, 404, 'Not found', {}, io.BytesIO())
        return io.BytesIO(json.dumps(self.exact if url.path == '/api/get' else self.there).encode())

    def test_the_site_gets_the_song_and_nothing_else(self):
        self.exact = song('Dreams')
        self.assertEqual([[1.0, 'one'], [5.0, 'two']], lyrics.find('Dreams', 'The Examples', 'First', 257))
        self.assertEqual([('/api/get', {'track_name': 'Dreams', 'artist_name': 'The Examples', 'album_name': 'First',
                                        'duration': '257'})], self.asked)

    def test_another_spelling_is_taken_but_no_other_recording(self):
        def found(title, *there, artist='The Examples'):
            self.there = there
            return bool(lyrics.find(title, artist, '', 257))
        remaster = 'Dreams (2004 Remaster)'
        for name in ('Dreams - 2004 Remaster', 'Dreams', 'dreams', 'Dreams (Remastered)'):
            self.assertTrue(found(remaster, song(name)), name)
        for name in ('Dreams (Live)', 'Dreams - Live 1977', 'Dreams (Remix)', 'Dreams (Karaoke Version)', 'Sweet Dreams'):
            self.assertFalse(found(remaster, song(name)), name)
        self.assertFalse(found(remaster, song('Dreams', length=254.0)))
        self.assertFalse(found(remaster, song('Dreams', artist='Somebody Else')))
        self.assertFalse(found(remaster, song('Dreams', sheet=None)))
        self.assertFalse(found(remaster, 'nonsense', {'trackName': 5}, {}))
        self.assertTrue(found('Dreams (Live)', song('Dreams (Live)')))
        self.assertTrue(found(remaster, song('Dreams'), artist='The Examples, A Guest'))
        self.assertTrue(found('The Examples - Dreams [Official Video]', song('Dreams'), artist='Some Channel'))
        self.assertFalse(found('Dreams', song('Dreams'), artist=''))

    def test_no_answer_is_not_the_same_as_no_words(self):
        self.assertEqual([], lyrics.find('Dreams', 'The Examples', '', 257))
        with patch.object(lyrics.urllib.request, 'urlopen', side_effect=urllib.error.URLError('away')):
            with self.assertRaises(OSError):
                lyrics.find('Dreams', 'The Examples', '', 257)

    def test_a_sheet_becomes_lines_the_app_takes(self):
        self.assertEqual([[0.5, 'early'], [9.0, 'chorus'], [12.25, ''], [30.0, 'chorus'], [31.0, 'big words']],
                         lyrics.parse('[ar:Somebody]\n[offset:+500]\n[00:30.50][00:09.50]chorus\n[0:01]early\n'
                                      '[00:12.75]\n[00:30.50]twice\n[00:31:50]<00:31.50>big\x07 <00:32.00>words\n'
                                      '[99:00.00]behind the end\nno time', 200))
        self.assertEqual([], lyrics.parse('Only words\nwithout times', 200))
        self.assertEqual([], lyrics.parse('[00:01.00]\n[00:02.00]', 200))
        many = '\n'.join('[%d:%02d.00]%s' % (n // 60, n % 60, '\u6b4c' * 400) for n in range(900))
        lines = lyrics.parse(many, 900)
        self.assertLess(len(json.dumps(lines, ensure_ascii=False).encode()), 60 * 1024)
        self.assertEqual(lyrics.MAX_LINE, len(lines[0][1]))
        self.assertEqual(512, len(lyrics.parse('\n'.join('[%d:%02d.00]la' % (n // 60, n % 60) for n in range(900)), 900)))

    def test_each_song_is_asked_for_once(self):
        clock, asked, away = [0.0], [], [True]

        def find(*song):
            asked.append(song[0])
            if away[0]:
                raise OSError
            return [] if song[0] == 'Without words' else [[1.0, song[0]]]
        words = music.Words(find, clock=lambda: clock[0])

        def of(title):
            first = words.of(title, 'Band', '', 200)
            end = time.monotonic() + 5
            while words.busy and time.monotonic() < end:
                time.sleep(0.005)
            return first
        self.assertEqual([], of('One'))
        of('One')
        self.assertEqual(['One'], asked)                    # nobody answered: not again at once
        clock[0], away[0] = 61.0, False
        self.assertEqual([], of('One'))
        self.assertEqual([[1.0, 'One']], of('One'))
        of('Without words')
        self.assertEqual([], of('Without words'))
        self.assertEqual(['One', 'One', 'Without words'], asked)
        for n in range(words.KEPT):
            of(str(n))
        self.assertEqual(words.KEPT, len(words.known))
        self.assertNotIn(('One', 'Band', '', 200), words.known)

    def test_a_slow_answer_holds_nothing_up(self):
        go, asked = threading.Event(), []
        words = music.Words(lambda *song: asked.append(song) or go.wait(5) and [])
        began = time.monotonic()
        for _ in range(20):
            self.assertEqual([], words.of('One', 'Band', '', 200))
        go.set()
        self.assertLess(time.monotonic() - began, 1)
        self.assertEqual(1, len(asked))


if __name__ == '__main__':
    unittest.main()
