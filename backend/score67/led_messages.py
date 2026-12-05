"""Messages on LED panels: a greeting, a cheer or a small graphic that
interrupts the score for a few seconds (docs/DISPLAY-FIRMWARE.md, "Nachrichten").

The server only sends data; the panel draws it (reference: static/led.mjs).
One message per scoreboard at a time, kept in memory: they last seconds, so a
restart losing one does not matter."""
import re
import secrets
import time

ICONS = ("heart", "star", "basketball", "football", "trophy", "flame")
EFFECTS = ("static", "blink", "rainbow")
KINDS = ("text", "periods", "lead", "polonia", "bram", "table")
MIN_SECONDS, MAX_SECONDS = 3, 60
MAX_TABLE_SECONDS = 120   # a table pages through, twice
MAX_TEXT = 60
LEAD_COLUMNS = 62   # one column per pixel inside a 1 px border on 64 px
# Tables (standings, schedule): what the panel's fixed buffers hold (firmware feed.h).
TABLE_COLS, TABLE_SECTIONS, TABLE_ROWS, TABLE_CELL, TABLE_LABEL, TABLE_TITLE = 8, 6, 48, 7, 5, 12
TABLE_COLORS = ("text", "dim", "score", "running", "stopped", "red")
# Panels that draw tables (older ones get the scrolling text instead).
TABLE_FIRMWARE = (0, 2, 9)
# Characters the panel font has (3×5, static/led.mjs SMALL); umlauts spelled out.
_SPELL = {"Ä": "AE", "Ö": "OE", "Ü": "UE", "ß": "SS", "’": "'", "–": "-", "—": "-"}
_ALLOWED = re.compile(r"[^A-Z0-9 !?.,:'/<>+\-=#()*]")

_current: dict[str, dict] = {}


def clean_text(text):
    """Upper case, umlauts spelled out, characters the panel cannot draw dropped."""
    out = "".join(_SPELL.get(ch, ch) for ch in (text or "").upper())
    return re.sub(r"\s+", " ", _ALLOWED.sub("", out)).strip()[:MAX_TEXT]


def team(s, side):
    t = s.get(side) or {}
    return {"short": (t.get("short") or "")[:3].upper(), "color": t.get("color") or "#ffffff"}


SCORING = ("score", "score_correction", "score_adjust")


def score_timeline(events):
    """(period, home, away) after every scoring entry: the game's score history,
    summed from the entries (undone ones are left out by the caller)."""
    home = away = 0
    points = [(1, 0, 0)]
    for e in events:
        p = e.payload or {}
        if p.get("type") not in SCORING or p.get("team") not in ("home", "away"):
            continue
        if p["team"] == "home":
            home += int(p.get("points") or 0)
        else:
            away += int(p.get("points") or 0)
        points.append((int(p.get("period") or 1), home, away))
    return points


def period_points(s, events):
    """Points per period [[home, guest], …] from the score history."""
    count = max(int(s.get("period") or 0), 1)
    timeline = score_timeline(events)
    result, before = [], (0, 0)
    for p in range(1, count + 1):
        upto = [(h, g) for period, h, g in timeline if period <= p]
        end = upto[-1] if upto else before
        result.append([max(0, end[0] - before[0]), max(0, end[1] - before[1])])
        before = end
    return result


def lead_curve(s, events, columns=LEAD_COLUMNS):
    """Home lead (negative: guest leads) over the game, resampled to ``columns``."""
    leads = [h - g for _, h, g in score_timeline(events)]
    if len(leads) < 2:
        return [leads[0] if leads else 0] * columns
    return [leads[round(i * (len(leads) - 1) / (columns - 1))] for i in range(columns)]


def clean_table(table):
    """A table message as the panel can hold it: sizes capped, text in the panel
    font, colours from TABLE_COLORS. Raises ValueError."""
    cols = []
    for c in (table.get("cols") or [])[:TABLE_COLS]:
        width = max(1, min(TABLE_CELL, int(c.get("w") or 1)))
        cols.append({"label": clean_text(c.get("label"))[:TABLE_LABEL], "w": width,
                     "align": "r" if c.get("align") == "r" else "l", "prio": max(0, min(9, int(c.get("prio") or 0))),
                     "color": c.get("color") if c.get("color") in TABLE_COLORS else "text"})
    if not cols:
        raise ValueError("table")

    def cell(value, width):
        text, color = (value[0], value[1]) if isinstance(value, (list, tuple)) else (value, None)
        text = clean_text(str(text))[:width]
        return [text, color] if color in TABLE_COLORS else text

    sections, left = [], TABLE_ROWS
    for sec in (table.get("sections") or [])[:TABLE_SECTIONS]:
        if sections and not left:
            break   # the row buffer is full: later sections would be empty
        rows = [[cell(v, c["w"]) for v, c in zip(row, cols)] for row in (sec.get("rows") or [])[:left]]
        left -= len(rows)
        out = {"title": clean_text(sec.get("title"))[:TABLE_TITLE], "rows": rows}
        if sec.get("start"):
            out["start"] = max(0, min(len(rows) - 1, int(sec["start"])))
        sections.append(out)
    if not sections:
        raise ValueError("table")
    return {"cols": cols, "sections": sections, "page_ms": max(2000, min(20000, int(table.get("page_ms") or 5000)))}


def create(slug, s, events, *, kind, text=None, icon=None, effect=None, color=None, seconds=8, table=None):
    """Validated message for the board, replacing the one shown. Raises ValueError.
    kind "table": ``table`` (cols, sections, page_ms) and ``text`` as the
    scrolling fallback for panels that cannot draw tables."""
    if kind not in KINDS:
        raise ValueError("kind")
    seconds = max(MIN_SECONDS, min(MAX_TABLE_SECONDS if kind == "table" else MAX_SECONDS, int(seconds)))
    msg = {"id": secrets.token_hex(4), "kind": kind}
    if kind == "table":
        msg.update(clean_table(table or {}), fallback=clean_text(text))
    elif kind == "text":
        text = clean_text(text)
        if icon is not None and icon not in ICONS:
            raise ValueError("icon")
        if not text and not icon:
            raise ValueError("text")
        if effect not in (None, *EFFECTS):
            raise ValueError("effect")
        if color is not None and not re.fullmatch(r"#[0-9a-fA-F]{6}", color):
            raise ValueError("color")
        msg.update(text=text, icon=icon, effect=effect or "static", color=color or "#ffa31a")
    elif kind in ("periods", "lead"):
        msg.update(home=team(s, "home"), guest=team(s, "away"))
        if kind == "periods":
            msg["periods"] = period_points(s, events)
        else:
            msg["lead"] = lead_curve(s, events)
    msg["until"] = time.time() + seconds
    _current[slug] = msg
    return feed_part(slug)


def clear(slug):
    _current.pop(slug, None)


def active(slug, now=None):
    msg = _current.get(slug)
    if msg and msg["until"] <= (now or time.time()):
        _current.pop(slug, None)
        return None
    return msg


def feed_part(slug, now=None, tables=True):
    """The ``msg`` of the compact feed: like the clock, ``ms`` left at server_now.
    tables=False (older panel firmware): a table comes as its scrolling text."""
    now = now or time.time()
    msg = active(slug, now)
    if not msg:
        return None
    if msg["kind"] == "table" and not tables:
        out = {"id": msg["id"], "kind": "text", "text": msg.get("fallback") or "", "effect": "static", "color": "#ffa31a"}
    else:
        out = {k: v for k, v in msg.items() if k not in ("until", "fallback") and v is not None}
    out["ms"] = max(0, round((msg["until"] - now) * 1000))
    return out


def draws_tables(fw_version):
    """Whether a panel with this firmware draws kind "table" (x.y.z, else no)."""
    m = re.fullmatch(r"(\d+)\.(\d+)\.(\d+)", fw_version or "")
    return bool(m) and tuple(int(p) for p in m.groups()) >= TABLE_FIRMWARE


def signature(slug):
    """Changes when a message starts, is replaced or ends (display sockets)."""
    msg = active(slug)
    return msg["id"] if msg else None
