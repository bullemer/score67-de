from itertools import combinations

import pytest
import time
from uuid import uuid4

from score67 import tournament
from test_score67 import system, state  # noqa: F401  (fixture)


def start(client, teams=("FC Rot", "SV Blau", "TSV Grün", "Eintracht"), **extra):
    body = {"name": "Hallenturnier", "sport": "football", "starts_at": int((time.time() + 3600) * 1000),
            "periods": 1, "minutes": 10, "break_minutes": 2,
            "teams": [{"name": n} for n in teams], **extra}
    r = client.post("/api/tournaments", json=body)
    assert r.status_code == 201, r.text
    return r.json()


def play(client, slug, match_id, home, away):
    """Activate a tournament game and score it to the end with the normal commands."""
    def send(action, data=None):
        s = client.get(f"/api/s/{slug}/matches/{match_id}/state").json()
        r = client.post(f"/api/s/{slug}/matches/{match_id}/commands", json={
            "command_id": str(uuid4()), "expected_revision": s["revision"], "action": action, "data": data or {}})
        assert r.status_code == 200, r.text
    send("activate")
    send("period_start")
    for _ in range(home):
        send("score", {"team": "home", "points": 1})
    for _ in range(away):
        send("score", {"team": "away", "points": 1})
    send("game_end")


def test_round_robin_every_pair_once_balanced_and_rested():
    for n in range(3, 17):
        order = tournament.round_robin(n)
        assert sorted(tuple(sorted(p)) for p in order) == sorted(combinations(range(n), 2))
        homes = [sum(1 for h, _ in order if h == t) for t in range(n)]
        assert max(homes) - min(homes) <= 2
        if n >= 5:
            assert not any(set(a) & set(b) for a, b in zip(order, order[1:])), n


def test_standings_order_points_difference_goals():
    teams = [{"id": i, "name": n, "short": n[:3], "color": "#fff"} for i, n in enumerate(["Alpha", "Beta", "Gamma"])]
    games = [{"match_id": "1", "home": 0, "away": 1, "result": {"home": 2, "away": 0}},
             {"match_id": "2", "home": 1, "away": 2, "result": {"home": 3, "away": 3}},
             {"match_id": "3", "home": 2, "away": 0, "result": None}]
    rows = tournament.standings(teams, games, {"3": {"phase": "finished", "home": {"score": 1}, "away": {"score": 0}}},
                                tournament.POINTS["football"])
    assert [(r["name"], r["points"], r["diff"]) for r in rows] == [("Gamma", 4, 1), ("Alpha", 3, 1), ("Beta", 1, -2)]
    assert [r["rank"] for r in rows] == [1, 2, 3]


def test_create_tournament_makes_games_saves_teams_and_shows_on_dashboard(system):
    _, client = system
    created = start(client)
    slug = created["slug"]
    assert created["games"] == 6 and len(created["pin"]) == 6
    t = client.get(f"/api/s/{slug}/tournament").json()
    assert t["admin"] and t["name"] == "Hallenturnier" and len(t["teams"]) == 4
    assert [g["phase"] for g in t["games"]] == ["pre_game"] * 6
    assert t["games"][0]["active"]
    # Times follow the order: 10 min play + 2 min break.
    starts = [g["scheduled_at"] for g in t["games"]]
    assert all(b - a == 12 * 60 * 1000 for a, b in zip(starts, starts[1:]))
    assert [r["points"] for r in t["table"]] == [0, 0, 0, 0]
    assert "FC Rot" in t["share"]["table"] and t["link"].endswith(f"/t/{slug}")
    # The games carry team names and colours; new teams were saved for later.
    game = client.get(f"/api/s/{slug}/matches/{t['games'][0]['match_id']}/state").json()
    assert game["tournament"] is True and game["period_count"] == 1 and game["period_length_min"] == 10
    names = {team["name"] for team in client.get("/api/teams?sport=football").json()["teams"]}
    assert {"FC Rot", "SV Blau", "TSV Grün", "Eintracht"} <= names
    board = next(b for b in client.get("/api/dashboard").json()["boards"] if b["slug"] == slug)
    assert board["tournament"]["name"] == "Hallenturnier" and board["tournament"]["games"] == 6


def test_saved_team_players_come_along(system):
    _, client = system
    saved = client.post("/api/teams", json={"sport": "football", "name": "Polonia", "short": "POL", "color": "#c8102e",
                                            "players": [{"number": "7", "name": "Kowalski"}]}).json()
    body = {"name": "Cup", "sport": "football", "starts_at": int((time.time() + 60) * 1000),
            "teams": [{"saved_team_id": saved["id"]}, {"name": "A"}, {"name": "B"}]}
    slug = client.post("/api/tournaments", json=body).json()["slug"]
    t = client.get(f"/api/s/{slug}/tournament").json()
    pol = next(team["id"] for team in t["teams"] if team["name"] == "Polonia")
    game = next(g for g in t["games"] if pol in (g["home"], g["away"]))
    side = "home" if game["home"] == pol else "away"
    s = client.get(f"/api/s/{slug}/matches/{game['match_id']}/state").json()
    assert [(p["number"], p["name"]) for p in s[side]["squad"]] == [("7", "Kowalski")]
    assert s[side]["short"] == "POL" and s[side]["color"] == "#c8102e"


def test_scored_games_and_manual_results_make_the_table(system):
    _, client = system
    slug = start(client, teams=("A", "B", "C"))["slug"]
    t = client.get(f"/api/s/{slug}/tournament").json()
    ids = {team["name"]: team["id"] for team in t["teams"]}
    first, second, third = t["games"]
    play(client, slug, first["match_id"], 2, 1)
    # Second game entered by hand (played without the console).
    r = client.put(f"/api/s/{slug}/tournament/result", json={"match_id": second["match_id"], "home": 0, "away": 0})
    assert r.status_code == 200 and r.json()["games"][1]["manual"]
    t = r.json()
    assert t["games"][0]["result"] == [2, 1] and t["games"][1]["result"] == [0, 0] and t["games"][2]["result"] is None
    winner = first["home"]
    top = t["table"][0]
    assert top["team"] == winner and top["points"] >= 3
    assert sum(r["played"] for r in t["table"]) == 4
    # A correction overrides the scored result; removing it brings the score back.
    corrected = client.put(f"/api/s/{slug}/tournament/result", json={"match_id": first["match_id"], "home": 0, "away": 3}).json()
    assert corrected["games"][0]["result"] == [0, 3]
    restored = client.put(f"/api/s/{slug}/tournament/result", json={"match_id": first["match_id"]}).json()
    assert restored["games"][0]["result"] == [2, 1] and not restored["games"][0]["manual"]
    assert set(ids.values()) == {r["team"] for r in restored["table"]}
    assert third["match_id"] in {g["match_id"] for g in restored["games"]}


def test_reorder_moves_times_and_refuses_unknown_games(system):
    _, client = system
    slug = start(client)["slug"]
    t = client.get(f"/api/s/{slug}/tournament").json()
    order = [g["match_id"] for g in t["games"]]
    new = [order[-1], *order[:-1]]
    moved = client.put(f"/api/s/{slug}/tournament", json={"order": new}).json()
    assert [g["match_id"] for g in moved["games"]] == new
    assert moved["games"][0]["scheduled_at"] == t["games"][0]["scheduled_at"]
    game = client.get(f"/api/s/{slug}/matches/{new[0]}/state").json()
    assert game["scheduled_at"] == t["games"][0]["scheduled_at"]
    assert client.put(f"/api/s/{slug}/tournament", json={"order": order[:-1]}).status_code == 409
    later = client.put(f"/api/s/{slug}/tournament", json={"starts_at": t["starts_at"] + 600000, "name": "Wintercup"}).json()
    assert later["games"][0]["scheduled_at"] == t["games"][0]["scheduled_at"] + 600000 and later["name"] == "Wintercup"


def test_others_read_only_public_page_and_led(system):
    app, client = system
    slug = start(client)["slug"]
    page = client.get(f"/t/{slug}")
    assert page.status_code == 200 and "Hallenturnier" in page.text
    assert client.post(f"/api/s/{slug}/tournament/led", json={"show": "table"}).status_code == 200
    led = client.get(f"/api/s/{slug}/led").json()
    assert led["msg"]["kind"] == "table" and led["msg"]["sections"][0]["title"] == "TABELLE"
    client.cookies.clear()
    view = client.get(f"/api/s/{slug}/tournament").json()
    assert not view["admin"] and "share" not in view
    assert client.put(f"/api/s/{slug}/tournament", json={"name": "X"}).status_code == 401
    assert client.put(f"/api/s/{slug}/tournament/result", json={"match_id": view["games"][0]["match_id"], "home": 1, "away": 0}).status_code == 401
    assert client.post(f"/api/s/{slug}/tournament/led", json={"show": "next"}).status_code == 401


def test_create_refuses_duplicate_teams_and_too_few(system):
    _, client = system
    base = {"name": "Cup", "starts_at": int(time.time() * 1000)}
    assert client.post("/api/tournaments", json={**base, "teams": [{"name": "A"}, {"name": "a"}, {"name": "B"}]}).status_code == 422
    assert client.post("/api/tournaments", json={**base, "teams": [{"name": "A"}, {"name": "B"}]}).status_code == 422


@pytest.mark.parametrize("system", [True], indirect=True)
def test_tournament_and_the_one_running_game_rule(system):
    """Production rule: one unfinished scoreboard per browser. Planning a tournament
    is not playing: it can be created next to an open game and does not block
    other scoreboards until one of its games runs."""
    _, client = system
    open_game = client.post("/api/scoreboards", json={}).json()["slug"]
    start_body = {"name": "Cup", "starts_at": int(time.time() * 1000), "teams": [{"name": n} for n in "ABC"]}
    created = client.post("/api/tournaments", json=start_body)
    assert created.status_code == 201, created.text
    slug = created.json()["slug"]
    # The open game still blocks starting a tournament game, with a clear code.
    t = client.get(f"/api/s/{slug}/tournament").json()
    second = t["games"][1]
    r = client.post(f"/api/s/{slug}/matches/{second['match_id']}/commands", json={
        "command_id": str(uuid4()), "expected_revision": second["revision"], "action": "activate", "data": {}})
    assert r.status_code == 409 and r.json()["error"] == "active_scoreboard_exists"
    # Once the open game is gone, the waiting tournament does not block a new scoreboard.
    s = client.get(f"/api/s/{open_game}/state").json()
    client.post(f"/api/s/{open_game}/matches/{s['match_id']}/commands", json={
        "command_id": str(uuid4()), "expected_revision": s["revision"], "action": "trash", "data": {}})
    # Any unplayed game may go first: game 2 starts although game 1 was never played.
    second = client.get(f"/api/s/{slug}/tournament").json()["games"][1]
    r = client.post(f"/api/s/{slug}/matches/{second['match_id']}/commands", json={
        "command_id": str(uuid4()), "expected_revision": second["revision"], "action": "activate", "data": {}})
    assert r.status_code == 200, r.text
    assert client.get(f"/api/s/{slug}/tournament").json()["games"][1]["active"]
    assert client.post("/api/scoreboards", json={}).status_code == 201


@pytest.mark.parametrize("system", [True], indirect=True)
def test_open_game_is_named_and_tournament_archives(system):
    """A refused start names the open game (active-games), archiving moves a
    tournament to the dashboard's archive and is refused while a game runs."""
    _, client = system
    open_game = client.post("/api/scoreboards", json={}).json()["slug"]
    slug = start(client, teams=("A", "B", "C"))["slug"]
    assert len(client.get("/api/active-games").json()["games"]) == 1   # the banner: one shortcut
    open_games = client.get("/api/active-games?all=1").json()["games"]
    blocker = next(g for g in open_games if g["slug"] == open_game)
    assert blocker["phase"] == "pre_game" and blocker["match_id"] and blocker["revision"] == 0
    assert all(g["slug"] != slug for g in open_games)   # the waiting tournament is not "open"
    # Trash the blocker as the tournament page does, then the tournament game starts.
    r = client.post(f"/api/s/{open_game}/matches/{blocker['match_id']}/commands", json={
        "command_id": str(uuid4()), "expected_revision": blocker["revision"], "action": "trash", "data": {}})
    assert r.status_code == 200
    g = client.get(f"/api/s/{slug}/tournament").json()["games"][0]
    play(client, slug, g["match_id"], 1, 0)
    board = next(b for b in client.get("/api/dashboard").json()["boards"] if b["slug"] == slug)
    assert board["tournament"]["played"] == 1 and board["tournament"]["archived"] is False
    # A running game keeps the tournament from being archived.
    second = client.get(f"/api/s/{slug}/tournament").json()["games"][1]
    for action in ("activate", "period_start"):
        s = client.get(f"/api/s/{slug}/matches/{second['match_id']}/state").json()
        client.post(f"/api/s/{slug}/matches/{second['match_id']}/commands", json={
            "command_id": str(uuid4()), "expected_revision": s["revision"], "action": action, "data": {}})
    r = client.put(f"/api/s/{slug}/tournament", json={"archived": True})
    assert r.status_code == 409 and r.json()["error"] == "finish_first"
    s = client.get(f"/api/s/{slug}/matches/{second['match_id']}/state").json()
    client.post(f"/api/s/{slug}/matches/{second['match_id']}/commands", json={
        "command_id": str(uuid4()), "expected_revision": s["revision"], "action": "game_end", "data": {}})
    assert client.put(f"/api/s/{slug}/tournament", json={"archived": True}).json()["archived"] is True
    board = next(b for b in client.get("/api/dashboard").json()["boards"] if b["slug"] == slug)
    assert board["tournament"]["archived"] is True and board["tournament"]["played"] == 2
    assert client.put(f"/api/s/{slug}/tournament", json={"archived": False}).json()["archived"] is False


def test_knockout_plans_and_formats():
    plan = tournament.knockout_plan(2, 8, True)
    assert [(g["stage"], g["number"]) for g in plan] == [("qf", 1), ("qf", 2), ("qf", 3), ("qf", 4),
                                                         ("sf", 1), ("sf", 2), ("third", 1), ("final", 1)]
    assert plan[4]["slots"] == [{"winner": 0}, {"winner": 1}] and plan[6]["slots"] == [{"loser": 4}, {"loser": 5}]
    # Every group place goes to exactly one first-round game.
    for (groups, size), pairs in tournament.SEEDS.items():
        places = sorted(p for pair in pairs for p in pair)
        assert places == sorted((g, r) for g in range(groups) for r in range(1, size // groups + 1))
    assert tournament.knockout_plan(1, 0, False) == []
    assert tournament.knockout_error(1, [5], 4, True) is None
    assert tournament.knockout_error(2, [3, 3], 8, False) == "knockout_format"   # 4 per group from 3 teams
    assert tournament.knockout_error(3, [3, 3, 3], 4, False) == "knockout_format"
    assert tournament.knockout_error(2, [4, 1], 0, False) == "group_too_small"
    assert tournament.knockout_error(1, [3], 2, True) == "knockout_format"       # third place needs a 4th team
    assert tournament.knockout_error(1, [4], 0, True) == "knockout_format"       # no knockout, no third place
    assert tournament.knockout_error(4, [2, 2, 2, 2], 2, True) == "knockout_format"
    # Only a final: third place from the tables (3rd v 4th; both runners-up).
    assert [g["slots"] for g in tournament.knockout_plan(1, 2, True)] == [
        [{"group": 0, "rank": 3}, {"group": 0, "rank": 4}], [{"group": 0, "rank": 1}, {"group": 0, "rank": 2}]]
    assert [g["slots"][0] for g in tournament.knockout_plan(2, 2, True)] == [{"group": 0, "rank": 2}, {"group": 0, "rank": 1}]
    order = tournament.group_order([[0, 2, 4], [1, 3, 5]])
    assert [g for _, _, g in order] == [0, 1, 0, 1, 0, 1]


def enter(client, slug, game, home, away):
    r = client.put(f"/api/s/{slug}/tournament/result", json={"match_id": game["match_id"], "home": home, "away": away})
    assert r.status_code == 200, r.text
    return r.json()


def test_groups_then_semis_third_and_final(system):
    _, client = system
    names = ("A1", "B1", "A2", "B2", "A3", "B3")   # spread in turn: A, B, A, B, ...
    created = start(client, teams=names, groups=2, knockout=4, third_place=True)
    slug = created["slug"]
    assert created["games"] == 3 + 3 + 4
    t = client.get(f"/api/s/{slug}/tournament").json()
    assert [team["group"] for team in t["teams"]] == ["A", "B"] * 3
    assert [g["stage"] for g in t["games"]] == ["group"] * 6 + ["sf", "sf", "third", "final"]
    assert [g["group"] for g in t["games"][:6]] == ["A", "B"] * 3
    sf1, sf2, third, final = t["games"][6:]
    assert sf1["home"] is None and sf1["slots"] == ["1. Gruppe A", "2. Gruppe B"] and final["slots"] == ["Sieger HF 1", "Sieger HF 2"]
    assert [g["name"] for g in t["groups"]] == ["A", "B"] and len(t["table"]) == 6
    placeholder = client.get(f"/api/s/{slug}/matches/{sf1['match_id']}/state").json()
    assert placeholder["home"]["name"] == "1. Gruppe A" and placeholder["home"]["short"] == "A1"
    # Not before the teams are known.
    s = client.get(f"/api/s/{slug}/matches/{sf1['match_id']}/state").json()
    r = client.post(f"/api/s/{slug}/matches/{sf1['match_id']}/commands", json={
        "command_id": str(uuid4()), "expected_revision": s["revision"], "action": "activate", "data": {}})
    assert r.status_code == 409 and r.json()["error"] == "teams_open"
    assert client.put(f"/api/s/{slug}/tournament/result", json={"match_id": sf1["match_id"], "home": 1, "away": 0}).status_code == 409
    # Group games: the team named first wins every game it plays (A1 > A2 > A3, B1 > B2 > B3).
    ids = {team["name"]: team["id"] for team in t["teams"]}
    rank = {team["id"]: team["name"] for team in t["teams"]}
    for g in t["games"][:6]:
        home_better = rank[g["home"]] < rank[g["away"]]
        t = enter(client, slug, g, 2 if home_better else 0, 0 if home_better else 2)
    sf1, sf2, third, final = t["games"][6:]
    assert (sf1["home"], sf1["away"]) == (ids["A1"], ids["B2"]) and (sf2["home"], sf2["away"]) == (ids["B1"], ids["A2"])
    game = client.get(f"/api/s/{slug}/matches/{sf1['match_id']}/state").json()
    assert game["home"]["name"] == "A1" and game["away"]["name"] == "B2"
    assert final["home"] is None
    # A knockout game needs a winner.
    assert client.put(f"/api/s/{slug}/tournament/result", json={"match_id": sf1["match_id"], "home": 1, "away": 1}).status_code == 422
    t = enter(client, slug, sf1, 0, 1)      # B2 beats A1
    t = enter(client, slug, sf2, 3, 1)      # B1 beats A2
    third, final = t["games"][8:]
    assert (third["home"], third["away"]) == (ids["A1"], ids["A2"]) and (final["home"], final["away"]) == (ids["B2"], ids["B1"])
    t = enter(client, slug, third, 2, 0)
    assert t["podium"] == []
    # The final is scored in the console.
    play(client, slug, final["match_id"], 1, 2)
    t = client.get(f"/api/s/{slug}/tournament").json()
    assert t["podium"] == [ids["B1"], ids["B2"], ids["A1"]]
    assert "🥇 B1" in t["share"]["table"] and "Gruppe A\n1. A1" in t["share"]["table"]
    assert "Finale: B2 – B1 1:2" in t["share"]["schedule"]
    assert client.post(f"/api/s/{slug}/tournament/led", json={"show": "table"}).status_code == 200
    from score67 import led_messages
    assert led_messages.feed_part(slug, tables=False)["text"].startswith("TABELLE 1 B1 2 B2 3 A1")
    places = client.get(f"/api/s/{slug}/led").json()["msg"]["sections"][0]
    assert places["title"] == "ENDSTAND" and [r[:2] for r in places["rows"]] == [["1", "B1"], ["2", "B2"], ["3", "A1"]]
    # Group results changed after the semi-finals were played: played games keep their teams.
    t = enter(client, slug, t["games"][0], 0, 9)
    assert (t["games"][6]["home"], t["games"][6]["away"]) == (ids["A1"], ids["B2"])


def test_one_group_final_and_bad_formats(system):
    _, client = system
    slug = start(client, teams=("A", "B", "C"), knockout=2)["slug"]
    t = client.get(f"/api/s/{slug}/tournament").json()
    assert [g["stage"] for g in t["games"]] == ["group"] * 3 + ["final"]
    assert t["games"][3]["slots"] == ["1. Gruppe A", "2. Gruppe A"] and t["groups"][0]["name"] == ""
    for g in t["games"][:3]:
        t = enter(client, slug, g, 1, 0)
    final = t["games"][3]
    assert None not in (final["home"], final["away"])
    body = {"name": "Cup", "starts_at": int(time.time() * 1000), "teams": [{"name": n} for n in "ABCDEF"]}
    assert client.post("/api/tournaments", json={**body, "groups": 2, "knockout": 8}).json()["error"] == "knockout_format"
    assert client.post("/api/tournaments", json={**body, "groups": 3, "knockout": 0}).status_code == 201
    chosen = {**body, "groups": 2, "teams": [{"name": n, "group": 0 if n < "D" else 1} for n in "ABCDEF"]}
    slug = client.post("/api/tournaments", json=chosen).json()["slug"]
    assert [team["group"] for team in client.get(f"/api/s/{slug}/tournament").json()["teams"]] == list("AAABBB")


def command(client, slug, match_id, action, data=None):
    s = client.get(f"/api/s/{slug}/matches/{match_id}/state").json()
    return client.post(f"/api/s/{slug}/matches/{match_id}/commands", json={
        "command_id": str(uuid4()), "expected_revision": s["revision"], "action": action, "data": data or {}})


def five_team_cup(client):
    """One group A > B > C > D > E (the team named first wins), then semi-finals."""
    created = start(client, teams=tuple("ABCDE"), knockout=4)
    slug = created["slug"]
    t = client.get(f"/api/s/{slug}/tournament").json()
    ids = {team["name"]: team["id"] for team in t["teams"]}
    rank = {team["id"]: team["name"] for team in t["teams"]}
    for g in [g for g in t["games"] if g["stage"] == "group"]:
        home_better = rank[g["home"]] < rank[g["away"]]
        t = enter(client, slug, g, 2 if home_better else 0, 0 if home_better else 2)
    return slug, t, ids


def flip_d_and_e(client, slug, t, ids):
    """Late correction: E beat D, so E is fourth now."""
    game = next(g for g in t["games"] if {g["home"], g["away"]} == {ids["D"], ids["E"]})
    e_home = game["home"] == ids["E"]
    return enter(client, slug, game, 9 if e_home else 0, 0 if e_home else 9)


@pytest.mark.parametrize("manual", [False, True])
def test_late_group_correction_keeps_played_knockout_teams(system, manual):
    _, client = system
    slug, t, ids = five_team_cup(client)
    sf = next(g for g in t["games"] if g["stage"] == "sf" and ids["D"] in (g["home"], g["away"]))
    d_home = sf["home"] == ids["D"]
    if manual:
        enter(client, slug, sf, 1 if d_home else 0, 0 if d_home else 1)
    else:
        play(client, slug, sf["match_id"], 1 if d_home else 0, 0 if d_home else 1)
    final = next(g for g in client.get(f"/api/s/{slug}/tournament").json()["games"] if g["stage"] == "final")
    assert ids["D"] in (final["home"], final["away"])
    t = flip_d_and_e(client, slug, t, ids)
    assert t["table"][3]["name"] == "E"
    after = next(g for g in t["games"] if g["match_id"] == sf["match_id"])
    assert (after["home"], after["away"]) == (sf["home"], sf["away"]) and after["result"] == ([1, 0] if d_home else [0, 1])
    final = next(g for g in t["games"] if g["stage"] == "final")
    assert ids["D"] in (final["home"], final["away"]) and ids["E"] not in (final["home"], final["away"])
    state_name = client.get(f"/api/s/{slug}/matches/{sf['match_id']}/state").json()
    assert "D" in (state_name["home"]["name"], state_name["away"]["name"])


def test_unplayed_knockout_game_follows_a_group_correction(system):
    _, client = system
    slug, t, ids = five_team_cup(client)
    t = flip_d_and_e(client, slug, t, ids)
    sf = next(g for g in t["games"] if g["stage"] == "sf" and ids["A"] in (g["home"], g["away"]))
    assert ids["E"] in (sf["home"], sf["away"]) and ids["D"] not in (sf["home"], sf["away"])


def test_knockout_draw_needs_penalties_in_the_console(system):
    _, client = system
    slug, t, ids = five_team_cup(client)
    sf = next(g for g in t["games"] if g["stage"] == "sf")
    mid = sf["match_id"]
    for action in ("activate", "period_start", "period_end"):
        assert command(client, slug, mid, action).status_code == 200
    r = command(client, slug, mid, "game_end")
    assert r.status_code == 422 and r.json()["error"] == "knockout_draw"
    assert command(client, slug, mid, "shootout_start", {"first": "home"}).status_code == 200
    r = command(client, slug, mid, "game_end")                 # shootout not decided yet
    assert r.status_code == 422 and r.json()["error"] == "knockout_draw"
    for scored in (True, False) * 3:                            # 3:0, decided
        assert command(client, slug, mid, "shootout_kick", {"scored": scored}).status_code == 200
    assert client.get(f"/api/s/{slug}/matches/{mid}/state").json()["phase"] == "finished"
    t = client.get(f"/api/s/{slug}/tournament").json()
    game = next(g for g in t["games"] if g["match_id"] == mid)
    assert game["result"] == [0, 0] and game["shootout"] == [3, 0] and game["winner"] == "home"
    final = next(g for g in t["games"] if g["stage"] == "final")
    assert sf["home"] in (final["home"], final["away"])
    assert "0:0 (3:0 i. E.)" in t["share"]["schedule"]
    # A group game may still end in a draw.
    group = next(g for g in t["games"] if g["stage"] == "group")
    enter(client, slug, group, None, None)
    for action in ("activate", "period_start", "game_end"):
        assert command(client, slug, group["match_id"], action).status_code == 200


def test_forgotten_tied_knockout_game_asks_for_the_winner(system):
    from test_score67 import finish_overdue_matches
    app, client = system
    slug, t, ids = five_team_cup(client)
    sf = next(g for g in t["games"] if g["stage"] == "sf")
    for action in ("activate", "period_start"):
        assert command(client, slug, sf["match_id"], action).status_code == 200
    with app.state.sessions() as db:
        assert finish_overdue_matches(db, time.time() + 600 * 60) == 1
    t = client.get(f"/api/s/{slug}/tournament").json()
    game = next(g for g in t["games"] if g["match_id"] == sf["match_id"])
    assert game["phase"] == "finished" and game["result"] == [0, 0] and game["undecided"] is True
    final = next(g for g in t["games"] if g["stage"] == "final")
    assert final["undecided"] is False and None in (final["home"], final["away"])
    # The organiser enters the result with the penalties: decided, the final gets the winner.
    t = enter(client, slug, game, 5, 4)
    game = next(g for g in t["games"] if g["match_id"] == sf["match_id"])
    assert game["undecided"] is False and game["manual"] is True
    final = next(g for g in t["games"] if g["stage"] == "final")
    assert sf["home"] in (final["home"], final["away"])


@pytest.mark.parametrize("manual", [False, True])
def test_group_correction_after_a_played_knockout_game_is_flagged(system, manual):
    _, client = system
    slug, t, ids = five_team_cup(client)
    sf = next(g for g in t["games"] if g["stage"] == "sf" and ids["D"] in (g["home"], g["away"]))
    d_home = sf["home"] == ids["D"]
    if manual:
        enter(client, slug, sf, 1 if d_home else 0, 0 if d_home else 1)
    else:
        play(client, slug, sf["match_id"], 1 if d_home else 0, 0 if d_home else 1)
    assert all("conflict" not in g for g in client.get(f"/api/s/{slug}/tournament").json()["games"])
    t = flip_d_and_e(client, slug, t, ids)
    game = next(g for g in t["games"] if g["match_id"] == sf["match_id"])
    assert sorted(game["conflict"]) == ["A", "E"] and game["manual"] is manual
    assert [g["match_id"] for g in t["games"] if "conflict" in g] == [sf["match_id"]]
    if manual:
        # Removing the result frees the game: the new teams move in, nothing to flag.
        t = enter(client, slug, game, None, None)
        game = next(g for g in t["games"] if g["match_id"] == sf["match_id"])
        assert "conflict" not in game and {game["home"], game["away"]} == {ids["A"], ids["E"]}


def knockout(client, slug, knockout, third_place=False):
    return client.put(f"/api/s/{slug}/tournament", json={"knockout": knockout, "third_place": third_place})


def test_final_and_third_place_added_to_a_running_round_robin(system):
    _, client = system
    # Like the 3x3 day of 05.12.: five teams, round robin, no knockout chosen.
    slug = start(client, teams=tuple("ABCDE"))["slug"]
    t = client.get(f"/api/s/{slug}/tournament").json()
    assert len(t["games"]) == 10 and t["settings"]["knockout"] == 0
    play(client, slug, t["games"][0]["match_id"], 1, 0)
    r = knockout(client, slug, 2, True)
    assert r.status_code == 200, r.text
    t = r.json()
    assert [g["stage"] for g in t["games"]] == ["group"] * 10 + ["third", "final"]
    assert t["settings"]["knockout"] == 2 and t["settings"]["third_place"] is True
    third, final = t["games"][10:]
    assert third["slots"] == ["3. Gruppe A", "4. Gruppe A"] and final["slots"] == ["1. Gruppe A", "2. Gruppe A"]
    starts = [g["scheduled_at"] for g in t["games"]]
    assert all(b - a == 12 * 60 * 1000 for a, b in zip(starts, starts[1:]))
    state = client.get(f"/api/s/{slug}/matches/{final['match_id']}/state").json()
    assert state["home"]["name"] == "1. Gruppe A" and state["scheduled_at"] == final["scheduled_at"]
    # The team named first wins: the table is A, B, C, D, E.
    ids = {team["name"]: team["id"] for team in t["teams"]}
    rank = {team["id"]: team["name"] for team in t["teams"]}
    for g in t["games"][1:10]:
        home_better = rank[g["home"]] < rank[g["away"]]
        t = enter(client, slug, g, 2 if home_better else 0, 0 if home_better else 2)
    third, final = t["games"][10:]
    assert (final["home"], final["away"]) == (ids["A"], ids["B"]) and (third["home"], third["away"]) == (ids["C"], ids["D"])
    t = enter(client, slug, third, 3, 1)
    t = enter(client, slug, final, 0, 2)
    assert t["podium"] == [ids["B"], ids["A"], ids["C"]]


def test_knockout_round_changed_and_removed_until_it_starts(system):
    _, client = system
    slug = start(client, teams=tuple("ABCDE"), knockout=4, third_place=True)["slug"]
    before = [g["match_id"] for g in client.get(f"/api/s/{slug}/tournament").json()["games"][10:]]
    t = knockout(client, slug, 2).json()
    assert [g["stage"] for g in t["games"][10:]] == ["final"] and t["settings"]["third_place"] is False
    assert not {g["match_id"] for g in t["games"]} & set(before)
    gone = client.get(f"/api/s/{slug}/matches/{before[0]}/state")
    assert gone.status_code == 410
    # The same choice again changes nothing.
    assert [g["match_id"] for g in knockout(client, slug, 2).json()["games"]] == [g["match_id"] for g in t["games"]]
    t = knockout(client, slug, 0).json()
    assert [g["stage"] for g in t["games"]] == ["group"] * 10
    assert knockout(client, slug, 8).json()["error"] == "knockout_format"        # 8 from 5 teams
    assert client.put(f"/api/s/{slug}/tournament", json={"knockout": 3}).status_code == 422
    # Only the organiser.
    other = client.__class__(client.app)
    assert knockout(other, slug, 4).status_code in (401, 403)


@pytest.mark.parametrize("manual", [False, True])
def test_knockout_round_stays_once_a_knockout_game_started(system, manual):
    _, client = system
    slug, t, ids = five_team_cup(client)
    sf1 = t["games"][10]
    if manual:
        enter(client, slug, sf1, 1, 0)
    else:
        assert command(client, slug, sf1["match_id"], "activate").status_code == 200
        assert command(client, slug, sf1["match_id"], "period_start").status_code == 200
    r = knockout(client, slug, 2)
    assert r.status_code == 409 and r.json()["error"] == "knockout_started"
    assert [g["stage"] for g in client.get(f"/api/s/{slug}/tournament").json()["games"][10:]] == ["sf", "sf", "final"]


def test_two_groups_final_with_third_place_of_the_runners_up(system):
    _, client = system
    slug = start(client, teams=("A1", "B1", "A2", "B2"), groups=2, knockout=2, third_place=True)["slug"]
    t = client.get(f"/api/s/{slug}/tournament").json()
    third, final = t["games"][2:]
    assert third["slots"] == ["2. Gruppe A", "2. Gruppe B"] and final["slots"] == ["1. Gruppe A", "1. Gruppe B"]
    body = {"name": "Cup", "starts_at": int(time.time() * 1000), "teams": [{"name": n} for n in "ABC"]}
    assert client.post("/api/tournaments", json={**body, "knockout": 2, "third_place": True}).json()["error"] == "knockout_format"


def test_basketball_tournament_with_eight_periods_of_five_minutes(system):
    from score67.display_feed import period_label
    _, client = system
    t = start(client, sport="basketball", periods=8, minutes=5, break_minutes=3)
    slug = t["slug"]
    view = client.get(f"/api/s/{slug}/tournament").json()
    assert view["settings"]["periods"] == 8 and view["settings"]["minutes"] == 5
    # 8 × 5 min play + 3 min break between games.
    starts = [g["scheduled_at"] for g in view["games"]]
    assert all(b - a == (8 * 5 + 3) * 60 * 1000 for a, b in zip(starts, starts[1:]))
    match_id = view["games"][0]["match_id"]

    def send(action, data=None):
        s = client.get(f"/api/s/{slug}/matches/{match_id}/state").json()
        r = client.post(f"/api/s/{slug}/matches/{match_id}/commands", json={
            "command_id": str(uuid4()), "expected_revision": s["revision"], "action": action, "data": data or {}})
        assert r.status_code == 200, r.text
        return r.json()

    send("activate")
    for period in range(1, 9):
        s = send("period_start")
        assert s["period"] == period and s["period_count"] == 8 and s["period_length_min"] == 5
        assert period_label(s) == f"{period}/8"
        if period == 8:
            send("score", {"team": "home", "points": 2})
        s = send("period_end")
    # Not tied after the 8th period: the game is over (no overtime).
    assert s["phase"] == "finished"


def test_eight_periods_only_for_basketball_tournaments(system):
    _, client = system
    body = {"name": "Cup", "sport": "football", "starts_at": int((time.time() + 3600) * 1000), "periods": 8,
            "minutes": 5, "teams": [{"name": n} for n in ("A", "B", "C")]}
    assert client.post("/api/tournaments", json=body).status_code == 422
    assert client.post("/api/tournaments", json={**body, "sport": "basketball", "periods": 3}).status_code == 422
