"""What the tests of My Gym share: a time that stands still and a made-up home."""
import datetime as dt
from pathlib import Path
import sys
import tempfile
import unittest
from zoneinfo import ZoneInfo

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from companion.household import Household  # noqa: E402
from gym.people import People  # noqa: E402
from my_gym.gym import MyGym  # noqa: E402
import setup_server  # noqa: E402

ZONE = ZoneInfo('America/Menominee')
NOW = dt.datetime(2026, 12, 31, 19, 30, tzinfo=ZONE)                    # a Thursday
MINUTE, HOUR, DAY = dt.timedelta(minutes=1), dt.timedelta(hours=1), dt.timedelta(days=1)


def at(day, hour=18, minute=0, month=12, year=2026):
    return dt.datetime(year, month, day, hour, minute, tzinfo=ZONE)


def ms(when):
    return int(when.timestamp() * 1000)


class Clock:
    def __init__(self, now=NOW):
        self.now = now

    def __call__(self):
        return self.now.timestamp()


def ride(ident, person, ended, minutes=45, revision=1, **more):
    """One finished ride as the bike sends it."""
    return {'id': ident, 'person': person, 'revision': revision, 'endedAtMs': ms(ended), 'durationMs': minutes * 60000,
            'title': 'Coast Road', 'mode': 'scenic', 'metrics': {
                'measuredMs': minutes * 60000, 'workJoules': minutes * 60 * 174, 'distanceMeters': minutes * 540,
                'averageCadence': 84, 'averageHeart': 141, 'maxHeart': 166}, **more}


class Lab(unittest.TestCase):
    """A home of Ana and Ben, thrown away after every test."""
    PEOPLE = ('Ana', 'Ben')
    SERIAL = None

    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder, self.clock = Path(folder.name).resolve() / 'home', Clock()
        setup_server.create(self.folder, time_zone=ZONE.key, people=self.PEOPLE, serial=self.SERIAL)
        self.open()

    def open(self):
        """The home as after a restart."""
        self.home = Household(self.folder, People(self.folder / 'private' / 'people.sqlite3'))
        before = self.home.gym
        self.gym = self.home.gym = MyGym(self.home, self.clock)
        self.gym.paint, self.gym.address = before.paint, before.address
        self.machines = self.gym.machines

    @property
    def keys(self):
        return {row['displayName']: key for key, row in self.home.people().items()}

    def connect(self, kind='peloton-bike', people=None):
        """A machine that has signed in: its row."""
        issued = self.machines.add(kind)
        token = self.machines.pair(issued.code, '1.0')
        if people:
            self.machines.limit(issued.machine, people)
        return self.machines.of(token)
