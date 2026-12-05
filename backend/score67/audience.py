"""Ephemeral browser presence for the single-worker scoreboard server.

No IP addresses or viewing history are retained: entries keep a hash of the
connection's address for at most 65 seconds, so one machine cannot inflate a
board's count by dropping its viewer cookie on every request.
"""
import time

PER_SOURCE = 50      # viewers one address may add to a board (club Wi-Fi, mobile carrier NAT)
MAX_ENTRIES = 50000  # all boards together: beyond this, new viewers are not counted


class Audience:
    def __init__(self, clock=time.monotonic, per_source=PER_SOURCE, max_entries=MAX_ENTRIES):
        self.clock = clock
        self.per_source = per_source
        self.max_entries = max_entries
        self.viewers = {}   # (slug, viewer) -> (seen, source)

    def count(self, slug, viewer=None, source=None):
        now = self.clock()
        self.viewers = {key: entry for key, entry in self.viewers.items() if now - entry[0] < 65}
        key = (slug, viewer)
        if viewer and (key in self.viewers or self._room(slug, source)):
            self.viewers[key] = (now, source)
        return sum(board == slug for board, _ in self.viewers)

    def _room(self, slug, source):
        if len(self.viewers) >= self.max_entries:
            return False
        same = sum(1 for (board, _), (_, src) in self.viewers.items() if board == slug and src == source)
        return same < self.per_source
