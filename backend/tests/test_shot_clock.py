"""Basketball shot clock: runs with the game clock, resets to 24/14 (3x3: 12),
shown only while the game clock has at least as much time left, and carried
into the next game and into tournament games."""
import time
from uuid import uuid4

from fastapi.testclient import TestClient
import pytest

from score67 import display_feed
from score67.domain import RuleError, apply, initial_state, shot_remaining, shot_visible
from test_score67 import system, state, command  # noqa: F401  (fixture)

T0 = 1_800_000_000_000


def run(s, action, data=None, at=T0):
    return apply(s, action, data or {}, at)[0]


def running_game(**config):
    s = initial_state(4, 10, "basketball", shot_clock={"enabled": True, **config})
    s = run(s, "period_start")
    return run(s, "clock_start")


def test_defaults_and_3x3():
    s = initial_state(4, 10, "basketball", shot_clock={"enabled": True})
    assert s["shot_clock"] == {"enabled": True, "full_s": 24, "short_s": 14, "remaining_ms": 24000,
                               "running": False, "started_at": None}
    three = initial_state(None, None, "basketball", variant="3x3", shot_clock={"enabled": True})
    assert (three["shot_clock"]["full_s"], three["shot_clock"]["short_s"]) == (12, 12)
    assert "shot_clock" not in initial_state(4, 10, "basketball")
    assert "shot_clock" not in initial_state(2, 45, "football", shot_clock={"enabled": True})
    with pytest.raises(RuleError):
        initial_state(4, 10, "basketball", shot_clock={"enabled": True, "full_s": 100})


def test_runs_and_stops_with_the_game_clock():
    s = running_game()
    assert shot_remaining(s, T0 + 5000) == 19000
    s = run(s, "clock_stop", at=T0 + 5000)
    assert s["shot_clock"]["running"] is False and shot_remaining(s, T0 + 60000) == 19000
    s = run(s, "clock_start", at=T0 + 60000)
    assert shot_remaining(s, T0 + 62000) == 17000
    # Runs out and stays at 0; the game clock goes on.
    assert shot_remaining(s, T0 + 90000) == 0
    s = run(s, "clock_stop", at=T0 + 90000)
    s = run(s, "clock_start", at=T0 + 91000)
    assert s["shot_clock"]["running"] is False and s["clock"]["running"] is True


def test_reset_adjust_and_period_start():
    s = running_game()
    s = run(s, "shot_reset", {"seconds": 14}, at=T0 + 10000)
    assert shot_remaining(s, T0 + 12000) == 12000 and s["shot_clock"]["running"]
    s = run(s, "shot_adjust", {"seconds": -2}, at=T0 + 12000)
    assert shot_remaining(s, T0 + 12000) == 10000
    s = run(s, "shot_adjust", {"seconds": 99}, at=T0 + 12000)
    assert shot_remaining(s, T0 + 12000) == 99000   # capped at 99 s
    s = run(s, "clock_stop", at=T0 + 13000)
    s = run(s, "shot_reset", {"seconds": 24}, at=T0 + 14000)
    assert s["shot_clock"]["running"] is False and shot_remaining(s, T0 + 20000) == 24000
    s = run(s, "period_end", at=T0 + 15000)
    with pytest.raises(RuleError):   # in the break: nothing to correct
        run(s, "shot_adjust", {"seconds": -5}, at=T0 + 16000)
    s = run(s, "period_start", at=T0 + 17000)
    assert s["shot_clock"]["remaining_ms"] == 24000 and s["shot_clock"]["running"] is False
    s = run(s, "clock_adjust", {"seconds": 30}, at=T0 + 18000)
    assert s["shot_clock"]["remaining_ms"] == 24000   # the game clock alone
    for bad in ({"seconds": 0}, {"seconds": 100}, {"seconds": "24"}, {}):
        with pytest.raises(RuleError):
            run(s, "shot_reset", bad)
    with pytest.raises(RuleError):
        run(s, "shot_adjust", {"seconds": -100})


def test_switch_on_off_and_configure_mid_game():
    s = run(initial_state(4, 10, "basketball"), "period_start")
    with pytest.raises(RuleError):
        run(s, "shot_reset", {"seconds": 24})        # no shot clock yet
    s = run(s, "clock_start")
    s = run(s, "shot_clock", {"enabled": True, "full_s": 30, "short_s": 20}, at=T0 + 1000)
    assert s["shot_clock"]["full_s"] == 30 and shot_remaining(s, T0 + 3000) == 28000
    s = run(s, "shot_clock", {"enabled": False}, at=T0 + 3000)
    assert not shot_visible(s, T0 + 3000)
    with pytest.raises(RuleError):
        run(s, "shot_reset", {"seconds": 24})
    with pytest.raises(RuleError):
        run(s, "shot_clock", {"enabled": True, "foo": 1})
    football = run(initial_state(2, 45, "football"), "period_start")
    with pytest.raises(RuleError):
        run(football, "shot_clock", {"enabled": True})
    over = run(s, "game_end", at=T0 + 4000)
    with pytest.raises(RuleError):
        run(over, "shot_clock", {"enabled": True})


def test_visible_only_while_the_game_clock_has_more_time():
    s = initial_state(4, 1, "basketball", shot_clock={"enabled": True})   # 1-minute periods
    assert not shot_visible(s, T0)                    # before the period
    s = run(run(s, "period_start"), "clock_start")
    assert shot_visible(s, T0)                        # 60 s game, 24 s shot
    s = run(s, "shot_reset", {"seconds": 24}, at=T0 + 40000)
    assert not shot_visible(s, T0 + 40000)            # 20 s game < 24 s shot: switched off
    assert display_feed.shot(s, T0 + 40000) == {"visible": False}
    s = run(s, "shot_reset", {"seconds": 14}, at=T0 + 41000)
    assert display_feed.shot(s, T0 + 43000) == {"visible": True, "running": True, "ms": 12000, "at": T0 + 43000}
    # The period runs out: the shot clock stops with it at the period end.
    late = T0 + 120000
    out = run(s, "clock_stop", at=late)
    assert out["shot_clock"]["running"] is False and shot_remaining(out, late) == 0


def test_period_running_out_stops_the_shot_clock_at_that_moment():
    s = initial_state(4, 1, "basketball", shot_clock={"enabled": True, "full_s": 30})
    s = run(run(s, "period_start"), "clock_start")
    s = run(s, "shot_reset", {"seconds": 14}, at=T0 + 50000)   # 10 s game left, 14 s shot
    # Any later command normalizes: game over at T0+60000 with 4 s on the shot clock.
    s = run(s, "possession", {"team": "home"}, at=T0 + 90000)
    assert s["clock"]["running"] is False
    assert s["shot_clock"]["running"] is False and s["shot_clock"]["remaining_ms"] == 4000


def test_api_create_feed_undo_and_next_game(system):
    app, client = system
    r = client.post('/api/scoreboards', json={'sport': 'basketball', 'shot_clock': {'enabled': True, 'short_s': 14}})
    assert r.status_code == 201, r.text
    slug = r.json()['slug']
    assert state(client, slug)['shot_clock']['full_s'] == 24
    assert client.post('/api/scoreboards', json={'sport': 'basketball', 'shot_clock': {'enabled': True, 'full_s': 0}}).status_code == 422
    assert command(client, slug, 'period_start').status_code == 200
    assert command(client, slug, 'clock_start').status_code == 200
    reset = command(client, slug, 'shot_reset', {'seconds': 14}).json()
    assert reset['shot_clock']['remaining_ms'] <= 14000
    undone = command(client, slug, 'undo', {'event_id': reset['events'][-1]['id']}).json()
    assert undone['shot_clock']['remaining_ms'] == 24000 and undone['shot_clock']['running'] is True
    assert command(client, slug, 'shot_reset', {'seconds': 0}).status_code == 422
    # The LED feed carries it.
    device = TestClient(app)
    reg = device.post('/api/display/register', json={'device_key': 's' * 40}).json()
    client.post(f'/api/s/{slug}/displays', json={'code': reg['code']})
    feed = device.get('/api/display/state?format=compact', headers={'Authorization': f'Bearer {reg["token"]}'}).json()
    assert feed['shot']['visible'] is True and 0 < feed['shot']['ms'] <= 24000
    # A rematch on the board keeps the shot clock settings, fresh.
    command(client, slug, 'game_end')
    s = state(client, slug)
    assert client.post(f'/api/s/{slug}/matches/{s["match_id"]}/commands', json={
        'command_id': str(uuid4()), 'expected_revision': s['revision'], 'action': 'new_match', 'data': {}}).status_code == 200
    nxt = state(client, slug)['shot_clock']
    assert nxt == {"enabled": True, "full_s": 24, "short_s": 14, "remaining_ms": 24000, "running": False, "started_at": None}
    # Without a shot clock nothing changes, and the feed says so.
    plain = client.post('/api/scoreboards', json={'sport': 'basketball'}).json()['slug']
    assert 'shot_clock' not in state(client, plain)


def test_tournament_games_and_knockout_added_later_get_it(system):
    _, client = system
    body = {"name": "Cup", "sport": "basketball", "starts_at": int((time.time() + 3600) * 1000),
            "periods": 1, "minutes": 10, "break_minutes": 0, "basketball_variant": "3x3",
            "shot_clock": {"enabled": True},
            "teams": [{"name": n} for n in ("Ost", "West", "Nord", "Süd")]}
    r = client.post("/api/tournaments", json=body)
    assert r.status_code == 201, r.text
    slug = r.json()["slug"]
    later = client.put(f"/api/s/{slug}/tournament", json={"knockout": 2})
    assert later.status_code == 200, later.text
    for g in later.json()["games"]:
        sc = client.get(f"/api/s/{slug}/matches/{g['match_id']}/state").json()["shot_clock"]
        assert (sc["enabled"], sc["full_s"], sc["short_s"]) == (True, 12, 12)


def test_timeout_stops_the_shot_clock_too():
    # Found in the e2e run: a timeout stopped the game clock but the shot clock ran on.
    s = running_game()
    s = run(s, "timeout", {"team": "home"}, T0 + 5000)
    assert not s["clock"]["running"] and not s["shot_clock"]["running"]
    assert shot_remaining(s, T0 + 60000) == 19000
    s = run(s, "clock_start", at=T0 + 70000)
    assert s["shot_clock"]["running"] and shot_remaining(s, T0 + 71000) == 18000


def test_reset_and_adjust_only_while_the_period_is_played():
    s = initial_state(4, 1, "basketball", shot_clock={"enabled": True})
    for action, data in (("shot_reset", {"seconds": 14}), ("shot_adjust", {"seconds": -1})):
        with pytest.raises(RuleError):   # before the first period
            run(s, action, data)
    s = run(run(s, "period_start"), "clock_start")
    assert run(s, "shot_reset", {"seconds": 14}, T0 + 1000)["shot_clock"]["remaining_ms"] == 14000
    # The period's minute has run out (PERIODE BEENDEN): nothing to reset.
    late = T0 + 61_000
    for action, data in (("shot_reset", {"seconds": 24}), ("shot_adjust", {"seconds": 1})):
        with pytest.raises(RuleError):
            run(s, action, data, late)
    s = run(s, "period_end", {}, late)
    for action, data in (("shot_reset", {"seconds": 24}), ("shot_adjust", {"seconds": 1})):
        with pytest.raises(RuleError):   # in the break
            run(s, action, data, late + 1000)
    # Switching it on or off stays possible in the break.
    assert run(s, "shot_clock", {"enabled": False}, late + 1000)["shot_clock"]["enabled"] is False
