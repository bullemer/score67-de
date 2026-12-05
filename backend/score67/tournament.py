"""Tournaments: one day, one to four groups (everyone plays everyone in
their group), optionally followed by a knockout round (quarter-finals,
semi-finals, match for third place, final).

A tournament is one scoreboard: every tournament game is an ordinary game
(Match) on it, scored with the normal console, shown on its LED panels and
shared with its links. The tournament row adds the teams, the order of the
games and results entered by hand. Standings are always computed, never
stored. Knockout games know where their teams come from ("slots": 2nd of
group A, winner of semi-final 1); the teams are filled in as soon as that is
decided. Pure functions here; routes in app.py."""
from datetime import datetime, timedelta, timezone

POINTS = {"football": {"win": 3, "draw": 1, "loss": 0}, "basketball": {"win": 2, "draw": 1, "loss": 0}}
MIN_TEAMS, MAX_TEAMS = 3, 16
GROUP_NAMES = "ABCD"
KNOCKOUT_SIZES = (0, 2, 4, 8)

# First knockout round: (group, rank) of home and away, by (groups, teams in the
# knockout round). Group winners meet runners-up of another group, and teams
# of one group are kept apart until as late as possible.
SEEDS = {
    (1, 2): [((0, 1), (0, 2))],
    (1, 4): [((0, 1), (0, 4)), ((0, 2), (0, 3))],
    (1, 8): [((0, 1), (0, 8)), ((0, 4), (0, 5)), ((0, 2), (0, 7)), ((0, 3), (0, 6))],
    (2, 2): [((0, 1), (1, 1))],
    (2, 4): [((0, 1), (1, 2)), ((1, 1), (0, 2))],
    (2, 8): [((0, 1), (1, 4)), ((1, 2), (0, 3)), ((1, 1), (0, 4)), ((0, 2), (1, 3))],
    (4, 4): [((0, 1), (1, 1)), ((2, 1), (3, 1))],
    (4, 8): [((0, 1), (1, 2)), ((2, 1), (3, 2)), ((1, 1), (0, 2)), ((3, 1), (2, 2))],
}
# Game for third place when the knockout round is only the final: the next two
# of the table (one group) or both runners-up (two groups).
THIRD_SEEDS = {1: ((0, 3), (0, 4)), 2: ((0, 2), (1, 2))}
ROUND = {8: "qf", 4: "sf", 2: "final"}
STAGE_ORDER = ("group", "qf", "sf", "third", "final")


def knockout_error(groups, sizes, knockout, third):
    """Why this format cannot be played (an error code), or None."""
    if groups != len(sizes) or not 1 <= groups <= len(GROUP_NAMES) or knockout not in KNOCKOUT_SIZES:
        return "invalid_value"
    if min(sizes) < (3 if groups == 1 else 2):
        return "group_too_small"
    if knockout and ((groups, knockout) not in SEEDS or knockout // groups > min(sizes)):
        return "knockout_format"
    if third and (not knockout or knockout == 2 and (groups not in THIRD_SEEDS or groups == 1 and min(sizes) < 4)):
        return "knockout_format"
    return None


def knockout_plan(groups, knockout, third):
    """The knockout games in play order: [{stage, number, slots: [home, away]}].
    A slot is {"group": g, "rank": r} or {"winner"|"loser": index in this list}."""
    if not knockout:
        return []
    if knockout == 2 and third:
        # Only a final: the game for third place is drawn from the tables too.
        (h3, a3), ((h, a),) = THIRD_SEEDS[groups], SEEDS[(groups, 2)]
        return [{"stage": "third", "number": 1, "slots": [{"group": h3[0], "rank": h3[1]}, {"group": a3[0], "rank": a3[1]}]},
                {"stage": "final", "number": 1, "slots": [{"group": h[0], "rank": h[1]}, {"group": a[0], "rank": a[1]}]}]
    plan = [{"stage": ROUND[knockout], "number": i + 1,
             "slots": [{"group": h[0], "rank": h[1]}, {"group": a[0], "rank": a[1]}]}
            for i, (h, a) in enumerate(SEEDS[(groups, knockout)])]
    previous = list(range(len(plan)))
    size = knockout // 2
    while size >= 2:
        current = []
        if size == 2 and third and len(previous) == 2:
            plan.append({"stage": "third", "number": 1, "slots": [{"loser": previous[0]}, {"loser": previous[1]}]})
        for i in range(0, len(previous), 2):
            plan.append({"stage": ROUND[size], "number": i // 2 + 1,
                         "slots": [{"winner": previous[i]}, {"winner": previous[i + 1]}]})
            current.append(len(plan) - 1)
        previous = current
        size //= 2
    return plan


def group_order(groups):
    """Every group's round robin, the groups taking turns on the one field.
    groups: [[team index, ...], ...] → [(home, away, group), ...]."""
    lists = [[(members[h], members[a], g) for h, a in round_robin(len(members))] for g, members in enumerate(groups)]
    order = []
    while any(lists):
        for games in lists:
            if games:
                order.append(games.pop(0))
    return order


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
        if g.get("stage", "group") != "group":
            continue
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


def group_tables(teams, games, lives, points):
    """[{"name": "A" (or "" with one group), "table": rows, "complete": bool}]."""
    count = max([t.get("group", 0) for t in teams] + [0]) + 1
    out = []
    for g in range(count):
        members = [t for t in teams if t.get("group", 0) == g]
        ids = {t["id"] for t in members}
        mine = [x for x in games if x.get("stage", "group") == "group" and x["home"] in ids]
        out.append({"name": GROUP_NAMES[g] if count > 1 else "",
                    "table": standings(members, mine, lives, points),
                    "complete": all(result_of(x, lives.get(x["match_id"])) for x in mine)})
    return out


def winner_of(game, live):
    """'home' or 'away' once a knockout game is decided (a draw needs penalties)."""
    r = result_of(game, live)
    if not r:
        return None
    if r[0] != r[1]:
        return "home" if r[0] > r[1] else "away"
    if r[2] == "game" and live and live.get("shootout"):
        return live["shootout"].get("winner")
    return None


def locked(game, live):
    """A knockout game whose teams no longer change: it has been started or
    its result was entered. A late group correction must not move a played
    game (or the result entered for it) to other teams."""
    return bool(game.get("result")) or (live or {}).get("phase") not in (None, "pre_game")


def shootout_of(game, live):
    """[home, away] penalties of a game decided by a shootout, else None."""
    r = result_of(game, live)
    if not r or r[2] != "game" or not (live or {}).get("shootout"):
        return None
    score = live["shootout"].get("score")
    return list(score) if score else None


def undecided(game, live):
    """A knockout game that ended level without a shootout winner (e.g. ended
    automatically after it was forgotten): its winner must be entered."""
    r = result_of(game, live)
    return game.get("stage", "group") != "group" and bool(r) and not winner_of(game, live)


def resolve(teams, games, lives, points, conflicts=None):
    """The teams of every knockout game as far as decided: match_id → [home id
    or None, away id or None]. Group games keep their teams, and so does a
    knockout game that is locked() (later rounds follow who really played).
    conflicts (a dict) receives match_id → [home, away] for locked games whose
    places the current tables would give to other teams."""
    tables = group_tables(teams, games, lives, points)
    index = {g["match_id"]: i for i, g in enumerate(games)}
    knockout = [g for g in games if g.get("stage", "group") != "group"]
    out = {}

    def team(slot):
        if "group" in slot:
            info = tables[slot["group"]] if slot["group"] < len(tables) else None
            if not info or not info["complete"] or slot["rank"] > len(info["table"]):
                return None
            return info["table"][slot["rank"] - 1]["team"]
        source = next((g for g in knockout if g.get("ko") == slot.get("winner", slot.get("loser"))), None)
        if not source:
            return None
        sides = out.get(source["match_id"]) or [None, None]
        won = winner_of({**source, "home": sides[0], "away": sides[1]}, lives.get(source["match_id"]))
        if not won or None in sides:
            return None
        if "loser" in slot:
            won = "away" if won == "home" else "home"
        return sides[0] if won == "home" else sides[1]

    for g in sorted(knockout, key=lambda g: (STAGE_ORDER.index(g["stage"]), index[g["match_id"]])):
        if locked(g, lives.get(g["match_id"])):
            out[g["match_id"]] = [g["home"], g["away"]]
            # The tables changed after it was played: who would belong here now.
            if conflicts is not None:
                now = [team(g["slots"][0]), team(g["slots"][1])]
                if None not in now and now != out[g["match_id"]]:
                    conflicts[g["match_id"]] = now
        else:
            out[g["match_id"]] = [team(g["slots"][0]), team(g["slots"][1])]
    return out


def podium(games, lives):
    """Team ids of the winner, runner-up and third once the final (and the game
    for third place) are decided; [] without a knockout round."""
    final = next((g for g in games if g.get("stage") == "final"), None)
    if not final or None in (final["home"], final["away"]):
        return []
    won = winner_of(final, lives.get(final["match_id"]))
    if not won:
        return []
    places = [final[won], final["away" if won == "home" else "home"]]
    third = next((g for g in games if g.get("stage") == "third"), None)
    if third and None not in (third["home"], third["away"]):
        w = winner_of(third, lives.get(third["match_id"]))
        if w:
            places.append(third[w])
    return places


def slot_label(slot, games, language):
    """'1. Gruppe A', 'Sieger HF 1' for a knockout place whose team is open."""
    w = WORDS.get(language, WORDS["de"])
    if "group" in slot:
        return w["slot_group"].format(rank=slot["rank"], group=GROUP_NAMES[slot["group"]])
    source = next((g for g in games if g.get("ko") == slot.get("winner", slot.get("loser"))), None)
    stage = w["stage_short"][source["stage"]] if source else "?"
    number = f" {source['number']}" if source and sum(1 for g in games if g.get("stage") == source["stage"]) > 1 else ""
    return w["slot_winner" if "winner" in slot else "slot_loser"].format(game=f"{stage}{number}")


def slot_short(slot, games):
    """Three characters for the console and the LED panels: A1, W1 (winner), L2."""
    if "group" in slot:
        return f"{GROUP_NAMES[slot['group']]}{slot['rank']}"
    source = next((g for g in games if g.get("ko") == slot.get("winner", slot.get("loser"))), None)
    return f"{'W' if 'winner' in slot else 'L'}{source['number'] if source else ''}"[:3]


def stage_label(game, games, language):
    """'Gruppe A', 'Halbfinale 1', 'Finale' (None for the only group)."""
    w = WORDS.get(language, WORDS["de"])
    stage = game.get("stage", "group")
    if stage == "group":
        return w["group"].format(group=GROUP_NAMES[game["group"]]) if game.get("group") is not None else None
    several = sum(1 for g in games if g.get("stage") == stage) > 1
    return w["stage"][stage] + (f" {game['number']}" if several else "")


def clock(ts, tz_minutes):
    """'14:30' in the organiser's time zone (minutes east of UTC, from the browser)."""
    return (datetime.fromtimestamp(ts, timezone.utc) + timedelta(minutes=tz_minutes)).strftime("%H:%M")


WORDS = {
    "de": {"table": "Tabelle", "schedule": "Spielplan", "next": "Nächste Spiele", "live": "Live", "pts": "Pkt.",
           "led_table": "TABELLE", "led_next": "NAECHSTE", "none": "Keine offenen Spiele.",
           "group": "Gruppe {group}", "slot_group": "{rank}. Gruppe {group}", "slot_winner": "Sieger {game}",
           "slot_loser": "Verlierer {game}", "winner": "Turniersieger", "pens": "{h}:{a} i. E.",
           "stage": {"qf": "Viertelfinale", "sf": "Halbfinale", "third": "Spiel um Platz 3", "final": "Finale"},
           "stage_short": {"qf": "VF", "sf": "HF", "third": "P3", "final": "Finale"},
           "led_schedule": "SPIELPLAN", "led_group": "GRUPPE {group}", "led_places": "ENDSTAND",
           "led_stage": {"qf": "VF", "sf": "HF", "third": "P3", "final": "FIN"},
           "led_cols": {"rank": "#", "team": "TEAM", "played": "SP", "won": "S", "drawn": "U", "lost": "N",
                        "diff": "+/-", "points": "PKT", "game": "SPIEL", "no": "NR", "result": "ERG"}},
    "en": {"table": "Standings", "schedule": "Schedule", "next": "Next games", "live": "Live", "pts": "pts",
           "led_table": "TABLE", "led_next": "NEXT", "none": "No games left.",
           "group": "Group {group}", "slot_group": "{rank}. Group {group}", "slot_winner": "Winner {game}",
           "slot_loser": "Loser {game}", "winner": "Winner", "pens": "{h}–{a} on pens",
           "stage": {"qf": "Quarter-final", "sf": "Semi-final", "third": "Third place", "final": "Final"},
           "stage_short": {"qf": "QF", "sf": "SF", "third": "3rd", "final": "Final"},
           "led_schedule": "SCHEDULE", "led_group": "GROUP {group}", "led_places": "FINAL",
           "led_stage": {"qf": "QF", "sf": "SF", "third": "3RD", "final": "FIN"},
           "led_cols": {"rank": "#", "team": "TEAM", "played": "P", "won": "W", "drawn": "D", "lost": "L",
                        "diff": "+/-", "points": "PTS", "game": "GAME", "no": "NO", "result": "RES"}},
}


def side_name(game, side, games, by_id, language, key="name"):
    """A team's name, or where it will come from while that is open."""
    team = by_id.get(game[side]) if game[side] else None
    if team:
        return team[key]
    slot = game["slots"][0 if side == "home" else 1]
    return slot_short(slot, games) if key == "short" else slot_label(slot, games, language)


LED_PAGE_MS = 5000      # one page of a table on the panel
LED_MAX_ROWS = 48       # all sections together (the panel keeps them in a fixed buffer)
LED_ROWS_SMALL = 4      # rows a 64 x 32 panel shows per page (duration of the message)


def led_tables(language, sport, groups, games, teams, lives, places=()):
    """Standings and schedule as tables for the LED panels (led_messages kind
    "table"; drawn by static/led.mjs and the firmware). Columns carry a width in
    characters and a priority: a narrow panel leaves out the higher numbers.
    Cells are text, or [text, colour] where one cell needs another colour."""
    w = WORDS.get(language, WORDS["de"])
    c = w["led_cols"]
    by_id = {t["id"]: t for t in teams}
    football = sport == "football"

    def col(key, width, align, prio, color="text"):
        return {"label": c[key], "w": width, "align": align, "prio": prio, "color": color}

    table_cols = [col("rank", 2, "r", 0, "dim"), col("team", 3, "l", 0), col("played", 2, "r", 2, "dim"),
                  col("won", 2, "r", 4), *([col("drawn", 2, "r", 4)] if football else []), col("lost", 2, "r", 4),
                  col("diff", 4, "r", 3), col("points", 3, "r", 1, "score")]
    sections = []
    if places and places[0] in by_id:
        sections.append({"title": w["led_places"], "rows": [
            [str(i + 1), by_id[p]["short"], "", "", *([""] if football else []), "", "", ""]
            for i, p in enumerate(places) if p in by_id]})
    for group in groups:
        rows = []
        for r in group["table"]:
            diff = r["for"] - r["against"]
            rows.append([str(r["rank"]), r["short"], str(r["played"]), str(r["won"]),
                         *([str(r["drawn"])] if football else []), str(r["lost"]),
                         f"+{diff}" if diff > 0 else str(diff), str(r["points"])])
        title = w["led_group"].format(group=group["name"]) if group["name"] else w["led_table"]
        sections.append({"title": title, "rows": rows})
    table = {"cols": table_cols, "sections": sections, "page_ms": LED_PAGE_MS}

    rows, start = [], None
    for i, g in enumerate(games):
        live = lives.get(g["match_id"]) or {}
        stage = g.get("stage", "group")
        several = sum(1 for x in games if x.get("stage") == stage) > 1
        label = str(i + 1) if stage == "group" else w["led_stage"][stage] + (str(g["number"]) if several else "")
        pair = f"{side_name(g, 'home', games, by_id, language, 'short')}-{side_name(g, 'away', games, by_id, language, 'short')}"
        r = result_of(g, live)
        if r:
            outcome = f"{r[0]}:{r[1]}"
        elif live.get("phase") not in (None, "pre_game"):
            outcome = [f"{live['home']['score']}:{live['away']['score']}", "running"]
            start = i if start is None else start
        else:
            outcome = ["-:-", "dim"]
            start = i if start is None else start
        rows.append([label, pair, outcome])
    # Starts with the page of the first open game; the last one played stays in view.
    start = max(0, (len(rows) if start is None else start) - 1)
    offset = max(0, min(start, len(rows) - LED_MAX_ROWS))
    schedule = {"cols": [col("no", 3, "l", 2, "dim"), col("game", 7, "l", 0), col("result", 6, "r", 1, "score")],
                "sections": [{"title": w["led_schedule"], "rows": rows[offset:offset + LED_MAX_ROWS],
                              "start": min(start - offset, max(0, len(rows) - offset - 1))}],
                "page_ms": LED_PAGE_MS}
    return {"table": table, "next": schedule}


def led_pages(table, rows_per_page=LED_ROWS_SMALL):
    """Pages a panel showing rows_per_page rows needs for the table."""
    return sum(max(1, -(-len(s["rows"]) // rows_per_page)) for s in table["sections"])


def share_texts(name, language, groups, games, teams, lives, link, tz_minutes, places=()):
    """Plain texts for WhatsApp: standings, full schedule, next games.
    groups: group_tables(); places: podium()."""
    w = WORDS.get(language, WORDS["de"])
    by_id = {t["id"]: t for t in teams}

    def line(g):
        home, away = side_name(g, "home", games, by_id, language), side_name(g, "away", games, by_id, language)
        r = result_of(g, lives.get(g["match_id"]))
        live = lives.get(g["match_id"]) or {}
        if r:
            pens = shootout_of(g, live)
            score = f" {r[0]}:{r[1]}" + (f" ({w['pens'].format(h=pens[0], a=pens[1])})" if pens else "")
        elif live.get("phase") in ("period_running", "break", "shootout"):
            score = f" {live['home']['score']}:{live['away']['score']} ({w['live']})"
        else:
            score = ""
        stage = stage_label(g, games, language)
        return f"{clock(g['scheduled_at'], tz_minutes)} {f'{stage}: ' if stage and g.get('stage', 'group') != 'group' else ''}{home} – {away}{score}"

    parts = []
    if places:
        medals = ["🥇", "🥈", "🥉"]
        parts.append("\n".join(f"{medals[i]} {by_id[p]['name']}" for i, p in enumerate(places) if p in by_id))
    for group in groups:
        rows = "\n".join(f"{r['rank']}. {r['name']} {r['points']} {w['pts']} ({r['for']}:{r['against']})" for r in group["table"])
        parts.append(f"{w['group'].format(group=group['name'])}\n{rows}" if group["name"] else rows)
    table = "\n\n".join(parts)
    schedule = "\n".join(line(g) for g in games)
    open_games = [g for g in games if not result_of(g, lives.get(g["match_id"]))][:3]
    upcoming = "\n".join(line(g) for g in open_games) or w["none"]
    return {"table": f"🏆 {name} – {w['table']}\n{table}\n\n{link}",
            "schedule": f"📅 {name} – {w['schedule']}\n{schedule}\n\n{link}",
            "next": f"⏭ {name} – {w['next']}\n{upcoming}\n\n{link}"}


def led_texts(language, groups, games, teams, lives, places=()):
    """Short scrolling texts for the LED panels (max 60 characters, panel font)."""
    w = WORDS.get(language, WORDS["de"])
    by_id = {t["id"]: t for t in teams}

    def fill(text, parts):
        for part in parts:
            if len(text) + len(part) > 60:
                break
            text += part
        return text

    if places and places[0] in by_id:
        table = fill(w["led_table"], [f" {i + 1} {by_id[p]['short']}" for i, p in enumerate(places) if p in by_id])
    else:
        parts = []
        for group in groups:
            for r in group["table"]:
                head = f" {group['name']}:" if group["name"] and r["rank"] == 1 else ""
                parts.append(f"{head} {r['rank']} {r['short']} {r['points']}")
        table = fill(w["led_table"], parts)
    upcoming = fill(w["led_next"], [
        f" {side_name(g, 'home', games, by_id, language, 'short')}-{side_name(g, 'away', games, by_id, language, 'short')}"
        for g in games if not result_of(g, lives.get(g["match_id"]))
        and (lives.get(g["match_id"]) or {}).get("phase") in (None, "pre_game")])
    return {"table": table, "next": upcoming}
