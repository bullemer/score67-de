"""The compact feed for LED scoreboard firmware (ESP32, 64 × 32 panel).

The public game state carries the whole game log and grows to tens of KB;
a display needs a few hundred bytes. The server also formats everything
language- or rule-dependent (short period labels, which fouls to show,
the clock value), so the firmware only draws. Always the complete state,
never a diff; ``seq`` increases so the device can drop stale messages.
See docs/DISPLAY-API.md."""
from .domain import elapsed, period_ms, shot_remaining, shot_visible

FORMAT_VERSION = 1


def period_label(s):
    """ASCII and short for a 3×5 pixel font: Q3, H2, 5/8, OT1, ET2 (empty
    before kickoff); in a penalty shootout its score, "P 4:3" (7 chars max)."""
    period, count = s.get("period") or 0, s.get("period_count") or 1
    if s.get("shootout") and s.get("phase") in ("shootout", "finished"):
        home, away = s["shootout"]["score"]
        return f"P {home}:{away}"[:7]
    if s.get("sport") == "football" and period > count:
        return f"ET{period - count}"
    if not period or count == 1:
        return ""
    if s.get("sport") == "tennis":
        return f"S{period}"
    if s.get("sport") == "basketball" and period > count:
        return f"OT{period - count}"
    if count == 4:
        return f"Q{period}"
    if count == 2:
        return f"H{period}"
    return f"{period}/{count}"


def clock(s, now_ms):
    """The clock as shown at ``now_ms`` (ms, server time): basketball counts
    down the period, football up across halves (start of the 2nd half = 45:00)."""
    c = s.get("clock") or {}
    if not c.get("enabled") or s.get("phase") in ("pre_game", "no_match", "shootout", None):
        return {"visible": False}
    spent = round(elapsed(s, now_ms))
    if s.get("sport") == "basketball":
        return {"visible": True, "running": bool(c.get("running")), "direction": "down",
                "ms": max(0, period_ms(s) - spent), "at": now_ms}
    period, count = s.get("period") or 1, s.get("period_count") or 1
    regular = min(period - 1, count) * s.get("period_length_min", 45)
    start = (regular + max(0, period - 1 - count) * s.get("overtime_length_min", 15)) * 60000
    return {"visible": True, "running": bool(c.get("running")), "direction": "up",
            "ms": start + spent, "at": now_ms}


def shot(s, now_ms):
    """The basketball shot clock as shown at ``now_ms``, same shape as clock();
    hidden without one, outside a period and once the game clock has less
    time left (domain.shot_visible)."""
    if not shot_visible(s, now_ms):
        return {"visible": False}
    sc = s["shot_clock"]
    left = shot_remaining(s, now_ms)
    return {"visible": True, "running": bool(sc.get("running")) and left > 0, "ms": left, "at": now_ms}


def team(s, side):
    t = s.get(side) or {}
    counters = t.get("counters") or {}
    fouls = None
    if s.get("sport") == "basketball" and s.get("foul_mode") in ("team", "both"):
        fouls = counters.get("team_fouls")
    return {"short": (t.get("short") or "")[:3].upper(), "score": t.get("score", 0),
            "color": t.get("color") or "#ffffff", "fouls": fouls,
            "red_cards": counters.get("red_cards", 0) if s.get("sport") == "football" else None}


def payload(*, now_ms, name, brightness, identify, mode, code=None, s=None, firmware=None, msg=None, lang=None):
    """mode: "pairing" (not claimed: show ``code``), "idle" (no scoreboard
    assigned) or "game" (``s`` = public state of the assigned board)."""
    out = {"v": FORMAT_VERSION, "seq": now_ms, "server_now": now_ms, "mode": mode, "name": name,
           "brightness": brightness, "identify": identify}
    if firmware:
        out["firmware"] = firmware   # an update to install when idle (see firmware.offer)
    if code:
        # pairing: claim the panel; idle/game: connect a game in its LED tab
        out["code"] = code
    if lang:
        out["lang"] = lang   # the board's language: "ENDE" or "FINAL" on the panel
    if mode == "game" and s is not None:
        out.update(sport=s.get("sport"), phase=s.get("phase"), period=period_label(s),
                   home=team(s, "home"), guest=team(s, "away"), possession=s.get("possession"),
                   clock=clock(s, now_ms), shot=shot(s, now_ms))
        if msg:
            out["msg"] = msg   # shown instead of the score for msg.ms (led_messages)
    return out
