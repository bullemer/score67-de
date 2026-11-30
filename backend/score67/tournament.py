"""Tournaments, first form: one day, one group, everyone plays everyone.

A tournament is one scoreboard: every tournament game is an ordinary game
(Match) on it, scored with the normal console, shown on its LED panels and
shared with its links. The tournament row adds the teams, the order of the
games and results entered by hand. Standings are always computed, never
stored. Pure functions here; routes in app.py."""
from datetime import datetime, timedelta, timezone

POINTS = {"football": {"win": 3, "draw": 1, "loss": 0}, "basketball": {"win": 2, "draw": 1, "loss": 0}}
MIN_TEAMS, MAX_TEAMS = 3, 16


def round_robin(count):
    """Every pair of team indexes once, ordered for a single field: round by
    round (circle method), then picked so teams rest as long as possible
    between their games and nobody plays twice in a row where avoidable.
    Home and away alternate."""
    teams = list(range(count)) + ([None] if count % 2 else [])
    n = len(teams)
    pairs = []
    for rnd in range(n - 1):
        for i in range(n // 2):
            a, b = teams[i], teams[n - 1 - i]
            if a is None or b is None:
                continue
            # The fixed team switches sides every round; the others by round and slot.
            pairs.append((a, b) if (rnd + i) % 2 == 0 else (b, a))
        teams = [teams[0], teams[-1], *teams[1:-1]]
    order, last_played = [], {}
    while pairs:
        slot = len(order)

        def rest(pair):
            return min(slot - last_played.get(t, -10 ** 6) for t in pair)

        best = max(range(len(pairs)), key=lambda k: (rest(pairs[k]), -k))
        pair = pairs.pop(best)
        for t in pair:
            last_played[t] = slot
        order.append(pair)
    # Home side: whoever has had fewer home than away games so far, then swap
    # single games while that evens out home and away games further.
    balance = [0] * count            # home games minus away games
    balanced = []
    for a, b in order:
        if balance[b] < balance[a]:
            a, b = b, a
        balance[a] += 1
        balance[b] -= 1
        balanced.append([a, b])
    improved = True
    while improved:
        improved = False
        for game in balanced:
            a, b = game
            if balance[a] - balance[b] > 2:
                game.reverse()
                balance[a] -= 2
                balance[b] += 2
                improved = True
    return [tuple(game) for game in balanced]


def slot_minutes(settings):
    """Minutes from one game's start to the next: playing time plus break."""
    return settings["periods"] * settings["minutes"] + settings["break_minutes"]


def game_times(starts_at, settings, count):
    """Planned start of each slot (epoch seconds)."""
    step = slot_minutes(settings) * 60
    return [starts_at + i * step for i in range(count)]


def result_of(game, live):
    """(home, away, source) of a game that counts, else None. A result entered
    by hand wins over the scored one; a game counts once it is finished."""
    if game.get("result"):
        return game["result"]["home"], game["result"]["away"], "manual"
    if live and live.get("phase") == "finished":
        return live["home"]["score"], live["away"]["score"], "game"
    return None


def standings(teams, games, lives, points):
    """Table rows, best first: points, goal (point) difference, goals scored,
    then the name. lives: match_id -> state of that game (or missing)."""
    rows = {t["id"]: {"team": t["id"], "name": t["name"], "short": t["short"], "color": t["color"],
                      "played": 0, "won": 0, "drawn": 0, "lost": 0, "for": 0, "against": 0, "points": 0}
            for t in teams}
    for g in games:
        r = result_of(g, lives.get(g["match_id"]))
        if not r or g["home"] not in rows or g["away"] not in rows:
            continue
        for side, own, other in (("home", r[0], r[1]), ("away", r[1], r[0])):
            row = rows[g[side]]
            row["played"] += 1
            row["for"] += own
            row["against"] += other
            outcome = "won" if own > other else "lost" if own < other else "drawn"
            row[outcome] += 1
            row["points"] += points[{"won": "win", "lost": "loss", "drawn": "draw"}[outcome]]
    table = sorted(rows.values(), key=lambda r: (-r["points"], -(r["for"] - r["against"]), -r["for"], r["name"].lower()))
    for i, row in enumerate(table):
        row["diff"] = row["for"] - row["against"]
        row["rank"] = i + 1
    return table


def clock(ts, tz_minutes):
    """'14:30' in the organiser's time zone (minutes east of UTC, from the browser)."""
    return (datetime.fromtimestamp(ts, timezone.utc) + timedelta(minutes=tz_minutes)).strftime("%H:%M")


WORDS = {
    "de": {"table": "Tabelle", "schedule": "Spielplan", "next": "Nächste Spiele", "live": "Live", "pts": "Pkt.",
           "led_table": "TABELLE", "led_next": "NAECHSTE", "none": "Keine offenen Spiele."},
    "en": {"table": "Standings", "schedule": "Schedule", "next": "Next games", "live": "Live", "pts": "pts",
           "led_table": "TABLE", "led_next": "NEXT", "none": "No games left."},
}


def share_texts(name, language, rows, games, teams, lives, link, tz_minutes):
    """Plain texts for WhatsApp: standings, full schedule, next games."""
    w = WORDS.get(language, WORDS["de"])
    by_id = {t["id"]: t for t in teams}

    def line(g, with_result=True):
        home, away = by_id[g["home"]]["name"], by_id[g["away"]]["name"]
        r = result_of(g, lives.get(g["match_id"])) if with_result else None
        live = lives.get(g["match_id"]) or {}
        if r:
            score = f" {r[0]}:{r[1]}"
        elif live.get("phase") in ("period_running", "break", "shootout"):
            score = f" {live['home']['score']}:{live['away']['score']} ({w['live']})"
        else:
            score = ""
        return f"{clock(g['scheduled_at'], tz_minutes)} {home} – {away}{score}"

    table = "\n".join(f"{r['rank']}. {r['name']} {r['points']} {w['pts']} ({r['for']}:{r['against']})" for r in rows)
    schedule = "\n".join(line(g) for g in games)
    open_games = [g for g in games if not result_of(g, lives.get(g["match_id"]))][:3]
    upcoming = "\n".join(line(g) for g in open_games) or w["none"]
    return {"table": f"🏆 {name} – {w['table']}\n{table}\n\n{link}",
            "schedule": f"📅 {name} – {w['schedule']}\n{schedule}\n\n{link}",
            "next": f"⏭ {name} – {w['next']}\n{upcoming}\n\n{link}"}


def led_texts(language, rows, games, teams, lives):
    """Short scrolling texts for the LED panels (max 60 characters, panel font)."""
    w = WORDS.get(language, WORDS["de"])
    by_id = {t["id"]: t for t in teams}
    table = w["led_table"]
    for r in rows:
        part = f" {r['rank']} {r['short']} {r['points']}"
        if len(table) + len(part) > 60:
            break
        table += part
    upcoming = w["led_next"]
    for g in [g for g in games if not result_of(g, lives.get(g["match_id"]))
              and (lives.get(g["match_id"]) or {}).get("phase") in (None, "pre_game")]:
        part = f" {by_id[g['home']]['short']}-{by_id[g['away']]['short']}"
        if len(upcoming) + len(part) > 60:
            break
        upcoming += part
    return {"table": table, "next": upcoming}
