"""Something the trainer's server is asked again and again. Whoever reads waits only so long; an answer that comes later is there
for the next one, and a server that is away costs only the news."""
import threading
import time

from .checks import ApiError

AGAIN = 2                       # seconds until a question without an answer is asked once more


class Question:
    def __init__(self, ask, life):
        self._ask, self._life = ask, life
        self._lock, self._running, self._next, self._answered = threading.Lock(), None, 0, False
        self.value = None

    def start(self):
        """Asks when it is time to. The event to wait for, None when the last answer is still new."""
        with self._lock:
            if self._running is None:
                if time.monotonic() < self._next:
                    return None
                done = threading.Event()
                threading.Thread(target=self._try, args=(done,), daemon=True).start()
                self._running = done
            return self._running

    def _try(self, done):
        answered = False
        try:
            self.value, answered = self._ask(), True
        except (ApiError, OSError, AttributeError, LookupError, TypeError, ValueError):
            pass                        # no answer, or not one we understand: the last one stays
        finally:
            with self._lock:
                self._answered, self._running = answered, None
                self._next = time.monotonic() + (self._life if answered else AGAIN)
            done.set()

    def read(self, until):
        """(the newest answer there is by then, whether it is a new one). None: nobody ever answered."""
        running = self.start()
        done = running is None or running.wait(max(0, until - time.monotonic()))
        return self.value, done and self._answered


class Lifts:
    """What the trainer's server knows, for the week over all machines: {person: the answer of gym/home.py, lifts}."""

    def __init__(self, ask, friends=None, life=2, friends_life=900):
        """ask: the lifts of one profile id. friends: how many friends this home has; asking for it makes the server look."""
        self._ask, self._life, self._people = ask, life, {}
        self._lock = threading.Lock()
        self._friends = Question(friends, friends_life) if friends else None

    def read(self, people, until):
        """({key: lifts or None when nobody knows}, whether the server answers). All are asked at once: a slow server costs its
        time only once. people: {key: profile id}."""
        with self._lock:
            asked = {}
            for key, ident in people.items():
                if ident not in self._people:
                    self._people[ident] = Question(lambda ident=ident: self._ask(ident), self._life)
                asked[key] = self._people[ident]
        for question in asked.values():
            question.start()
        found = {key: question.read(until) for key, question in asked.items()}
        return {key: value for key, (value, _) in found.items()}, any(new for _, new in found.values())

    def friends(self, until):
        """None when it is not known by now. A page does not wait long for it."""
        if not self._friends:
            return None
        count, new = self._friends.read(min(until, time.monotonic() + 1))
        return count if new else None
