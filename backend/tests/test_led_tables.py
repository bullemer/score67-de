"""Tournament standings and schedule as paged tables on the LED panels
(led_messages kind "table"); older panel firmware gets the scrolling text."""
from fastapi.testclient import TestClient

from score67 import led_messages, tournament
from test_score67 import system  # noqa: F401  (fixture)
from test_tournament import start, play


def led(client, slug, show):
    assert client.post(f"/api/s/{slug}/tournament/led", json={"show": show}).status_code == 200
    return client.get(f"/api/s/{slug}/led").json()["msg"]


def test_standings_table_one_group(system):
    _, client = system
    t = start(client, teams=("Rot", "Blau", "Gruen", "Weiss", "Gelb"))
    slug = t["slug"]
    games = client.get(f"/api/s/{slug}/tournament").json()["games"]
    play(client, slug, games[0]["match_id"], 2, 1)
    msg = led(client, slug, "table")
    assert msg["kind"] == "table" and msg["page_ms"] == 5000 and "fallback" not in msg and "text" not in msg
    assert [c["label"] for c in msg["cols"]] == ["#", "TEAM", "SP", "S", "U", "N", "+/-", "PKT"]   # football: draws
    (section,) = msg["sections"]
    assert section["title"] == "TABELLE" and len(section["rows"]) == 5
    first = section["rows"][0]
    assert first[0] == "1" and first[2:] == ["1", "1", "0", "0", "+1", "3"]
    # Five teams: two pages of four rows on 64 x 32, every page twice at 5 s.
    assert tournament.led_pages(msg) == 2 and 15 <= msg["ms"] / 1000 <= 20


def test_standings_two_groups_basketball_one_section_each(system):
    _, client = system
    slug = start(client, sport="basketball", teams=("A1", "A2", "A3", "B1", "B2", "B3"), groups=2)["slug"]
    msg = led(client, slug, "table")
    assert [s["title"] for s in msg["sections"]] == ["GRUPPE A", "GRUPPE B"]
    assert "U" not in [c["label"] for c in msg["cols"]]   # no draws in basketball
    assert all(len(s["rows"]) == 3 for s in msg["sections"])
    assert tournament.led_pages(msg) == 2 and tournament.led_pages(msg, 8) == 2


def test_schedule_starts_at_the_next_game(system):
    _, client = system
    slug = start(client, teams=("Rot", "Blau", "Gruen", "Weiss", "Gelb"))["slug"]
    games = client.get(f"/api/s/{slug}/tournament").json()["games"]
    for g in games[:3]:
        play(client, slug, g["match_id"], 1, 0)
    msg = led(client, slug, "next")
    (section,) = msg["sections"]
    assert section["title"] == "SPIELPLAN" and len(section["rows"]) == 10
    assert section["start"] == 2   # the last one played, then the open ones
    assert section["rows"][0][2] == "1:0" and section["rows"][3][2] == ["-:-", "dim"]
    assert section["rows"][0][0] == "1" and "-" in section["rows"][0][1]
    assert [c["prio"] for c in msg["cols"]] == [2, 0, 1]


def test_old_firmware_gets_scrolling_text(system):
    app, client = system
    slug = start(client)["slug"]
    device = TestClient(app)
    old = device.post("/api/display/register", json={"device_key": "o" * 40, "fw": "0.2.8"}).json()
    new = TestClient(app).post("/api/display/register", json={"device_key": "n" * 40, "fw": "0.2.9"}).json()
    for reg in (old, new):
        assert client.post(f"/api/s/{slug}/displays", json={"code": reg["code"]}).status_code == 200
    games = client.get(f"/api/s/{slug}/tournament").json()["games"]
    play(client, slug, games[0]["match_id"], 1, 0)
    led(client, slug, "table")

    def feed(reg):
        return device.get("/api/display/state?format=compact", headers={"Authorization": f"Bearer {reg['token']}"}).json()
    assert feed(old)["msg"]["kind"] == "text" and feed(old)["msg"]["text"].startswith("TABELLE")
    assert feed(new)["msg"]["kind"] == "table" and len(feed(new)["msg"]["sections"][0]["rows"]) == 4
    assert [led_messages.draws_tables(v) for v in ("0.2.9", "0.3.0", "1.0.0", "0.2.8", "", None, "dev")] == \
        [True, True, True, False, False, False, False]


def test_table_is_capped_to_what_the_panel_holds():
    table = {"cols": [{"label": "VERYLONG", "w": 30, "align": "r", "prio": 1, "color": "pink"}] * 12,
             "sections": [{"title": "x" * 40, "rows": [["äbcdefghij"] * 12] * 100, "start": 500}] * 9}
    out = led_messages.clean_table(table)
    assert len(out["cols"]) == 8 and out["cols"][0] == {"label": "VERYL", "w": 7, "align": "r", "prio": 1, "color": "text"}
    assert len(out["sections"]) == 1 and len(out["sections"][0]["rows"]) == 48
    assert out["sections"][0]["rows"][0][0] == "AEBCDEF" and out["sections"][0]["start"] == 47
    assert len(out["sections"][0]["title"]) == 12
    try:
        led_messages.clean_table({"cols": []})
        raise AssertionError("empty table accepted")
    except ValueError:
        pass
