"""Basketball 3x3: a basket counts 1, from behind the arc 2, free throws 1;
no 3-pointers. One period of 10 minutes and three players by default."""
import time
from uuid import uuid4

from test_score67 import system, state, command, control_state  # noqa: F401  (fixture)
from test_tournament import play


def create3(client, **extra):
    r = client.post('/api/scoreboards', json={'sport': 'basketball', 'basketball_variant': '3x3', **extra})
    assert r.status_code == 201, r.text
    return r.json()['slug']


def test_3x3_defaults_and_regular_game_unchanged(system):
    _, client = system
    s = state(client, create3(client))
    assert s['variant'] == '3x3' and s['period_count'] == 1 and s['period_length_min'] == 10 and s['lineup_size'] == 3
    regular = state(client, client.post('/api/scoreboards', json={'sport': 'basketball'}).json()['slug'])
    assert 'variant' not in regular and regular['period_count'] == 4 and regular['lineup_size'] == 5
    # An explicit format wins over the 3x3 defaults; 3x3 only exists in basketball.
    s = state(client, create3(client, period_count=2, period_length_min=7, lineup_size=4))
    assert (s['period_count'], s['period_length_min'], s['lineup_size']) == (2, 7, 4)
    football = state(client, client.post('/api/scoreboards', json={'sport': 'football', 'basketball_variant': '3x3'}).json()['slug'])
    assert 'variant' not in football
    assert client.post('/api/scoreboards', json={'sport': 'basketball', 'basketball_variant': '4x4'}).status_code == 422


def test_3x3_scores_one_and_two_never_three(system):
    _, client = system
    slug = create3(client)
    command(client, slug, 'period_start')
    player = {'id': str(uuid4()), 'number': '4', 'name': 'Kim'}
    command(client, slug, 'squad', {'team': 'home', 'players': [player]})
    assert command(client, slug, 'score', {'team': 'home', 'points': 1, 'player_id': player['id']}).status_code == 200
    assert command(client, slug, 'score', {'team': 'home', 'points': 2, 'player_id': player['id']}).status_code == 200
    assert command(client, slug, 'score', {'team': 'home', 'points': 1, 'detail': 'free_throw', 'player_id': player['id']}).status_code == 200
    r = command(client, slug, 'score', {'team': 'away', 'points': 3})
    assert r.status_code == 422 and r.json()['error'] == 'invalid_score'
    assert command(client, slug, 'three_missed', {'team': 'home'}).status_code == 422
    assert command(client, slug, 'one_missed', {'team': 'home', 'player_id': player['id']}).status_code == 200
    assert command(client, slug, 'two_missed', {'team': 'home', 'player_id': player['id']}).status_code == 200
    s = control_state(client, slug)
    assert s['home']['score'] == 4 and s['away']['score'] == 0
    row = next(p for p in s['home']['statistics']['players'] if p['id'] == player['id'])
    # One basket inside (fgm1), one behind the arc (fgm2), one free throw (ftm).
    assert (row['pts'], row['fgm1'], row['fgm2'], row['fgm3'], row['ftm'], row['fgx1'], row['fgx2']) == (4, 1, 1, 0, 1, 1, 1)
    # Corrections take back 1 or 2, not 3.
    assert command(client, slug, 'score_correction', {'team': 'home', 'points': -3}).status_code == 422


def test_regular_basketball_keeps_three_pointers_and_no_one_point_miss(system):
    _, client = system
    slug = client.post('/api/scoreboards', json={'sport': 'basketball'}).json()['slug']
    command(client, slug, 'period_start')
    assert command(client, slug, 'score', {'team': 'home', 'points': 3}).status_code == 200
    assert command(client, slug, 'one_missed', {'team': 'home'}).status_code == 422
    assert command(client, slug, 'three_missed', {'team': 'home'}).status_code == 200
    assert control_state(client, slug)['home']['statistics']['totals']['fgm1'] == 0


def test_next_game_on_the_board_stays_3x3(system):
    _, client = system
    slug = create3(client)
    command(client, slug, 'period_start')
    command(client, slug, 'game_end')
    s = state(client, slug)
    r = client.post(f'/api/s/{slug}/matches/{s["match_id"]}/commands', json={
        'command_id': str(uuid4()), 'expected_revision': s['revision'], 'action': 'new_match', 'data': {}})
    assert r.status_code == 200, r.text
    games = client.get('/api/dashboard').json()['boards'][0]['matches']
    assert len(games) == 2 and all(g['variant'] == '3x3' for g in games)
    # A new game added from the dashboard can pick the mode too.
    created = client.post(f'/api/s/{slug}/matches', json={'command_id': str(uuid4()), 'sport': 'basketball',
                                                          'basketball_variant': '3x3', 'scheduled_at': int((time.time() + 86400) * 1000)})
    assert created.status_code == 201, created.text
    assert all(g['variant'] == '3x3' for g in client.get('/api/dashboard').json()['boards'][0]['matches'])


def test_3x3_tournament_games(system):
    _, client = system
    body = {"name": "3x3 Cup", "sport": "basketball", "basketball_variant": "3x3",
            "starts_at": int((time.time() + 3600) * 1000), "periods": 1, "minutes": 10, "break_minutes": 0,
            "teams": [{"name": n} for n in ("Ost", "West", "Nord", "Süd")], "knockout": 2}
    r = client.post("/api/tournaments", json=body)
    assert r.status_code == 201, r.text
    t = r.json()
    slug = t["slug"]
    view = client.get(f"/api/s/{slug}/tournament").json()
    assert view["settings"]["variant"] == "3x3"
    for g in view["games"]:
        m = client.get(f"/api/s/{slug}/matches/{g['match_id']}/state").json()
        assert m["variant"] == "3x3" and m["lineup_size"] == 3
    first = view["games"][0]
    play(client, slug, first["match_id"], 2, 1)   # 1-point baskets
    m = client.get(f"/api/s/{slug}/matches/{first['match_id']}/state").json()
    assert (m["home"]["score"], m["away"]["score"]) == (2, 1)


def test_knockout_added_later_stays_3x3(system):
    _, client = system
    body = {"name": "3x3 Cup", "sport": "basketball", "basketball_variant": "3x3",
            "starts_at": int((time.time() + 3600) * 1000), "periods": 1, "minutes": 10, "break_minutes": 0,
            "teams": [{"name": n} for n in ("Ost", "West", "Nord", "Süd", "Mitte")]}
    slug = client.post("/api/tournaments", json=body).json()["slug"]
    r = client.put(f"/api/s/{slug}/tournament", json={"knockout": 2, "third_place": True})
    assert r.status_code == 200, r.text
    ko = [g for g in r.json()["games"] if g.get("stage", "group") != "group"]
    assert {g["stage"] for g in ko} == {"final", "third"}
    for g in ko:
        m = client.get(f"/api/s/{slug}/matches/{g['match_id']}/state").json()
        assert m["variant"] == "3x3" and m["lineup_size"] == 3
