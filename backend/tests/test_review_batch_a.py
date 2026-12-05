"""Regression tests for the 12-05 review, batch A (backend)."""
import time
from uuid import uuid4

from fastapi.testclient import TestClient

import score67.app as score67_app
from score67.audience import Audience
from test_score67 import system  # noqa: F401  (fixture)


def board(client):
    r = client.post('/api/scoreboards', json={})
    assert r.status_code == 201, r.text
    return r.json()


def test_logo_work_needs_a_controller_first(system, monkeypatch):
    app, client = system
    slug = board(client)['slug']
    match_id = client.get(f'/api/s/{slug}/state').json()['match_id']
    work = []
    monkeypatch.setattr(score67_app, 'encode_logo', lambda data: work.append('decode') or b'png')
    monkeypatch.setattr(score67_app, 'fixture_logos', lambda body: work.append('fetch') or {})
    stranger = TestClient(app)
    r = stranger.post(f'/api/s/{slug}/matches/{match_id}/logo', json={'team': 'home', 'data': 'data:image/png;base64,AA=='})
    assert r.status_code == 401
    r = stranger.post(f'/api/s/{slug}/matches', json={'command_id': str(uuid4()), 'home': 'A', 'away': 'B'})
    assert r.status_code == 401
    assert work == []


def test_revoking_a_joined_browser_removes_all_its_access(system):
    app, client = system
    created = board(client)
    slug = created['slug']
    phone, laptop = TestClient(app), TestClient(app)
    assert phone.post(f'/api/s/{slug}/admin/claim', json={'pin': created['pin'], 'label': 'Phone'}).status_code == 200
    assert laptop.post(f'/api/s/{slug}/admin/claim', json={'pin': created['pin'], 'label': 'Laptop'}).status_code == 200
    # The laptop joins the phone's device: both now have the board, but it is listed once.
    code = phone.post('/api/device/link', json={}).json()['code']
    assert laptop.post('/api/device/join', json={'code': code}).json() == {'boards': 1}
    entries = client.get(f'/api/s/{slug}/admins').json()
    assert [e['label'] for e in entries if not e['current']] == ['Phone']
    # Revoking that entry locks out both browsers of the device.
    phone_id = next(e['id'] for e in entries if e['label'] == 'Phone')
    assert client.delete(f'/api/s/{slug}/admins/{phone_id}').json() == {'ok': True}
    assert phone.get(f'/api/s/{slug}/admins').status_code == 401
    assert laptop.get(f'/api/s/{slug}/admins').status_code == 401


def test_revoke_without_merge_duplicates_still_removes_every_entry_of_the_device(system):
    app, client = system
    created = board(client)
    slug = created['slug']
    phone = TestClient(app)
    for _ in range(2):  # the same browser claimed twice: two entries on one device
        assert phone.post(f'/api/s/{slug}/admin/claim', json={'pin': created['pin']}).status_code == 200
    entries = [e for e in client.get(f'/api/s/{slug}/admins').json() if not e['current']]
    assert client.delete(f'/api/s/{slug}/admins/{entries[0]["id"]}').json() == {'ok': True}
    assert phone.get(f'/api/s/{slug}/admins').status_code == 401


def test_tournament_team_in_a_group_that_does_not_exist_is_refused(system):
    _, client = system
    body = {'name': 'Cup', 'sport': 'football', 'starts_at': int((time.time() + 3600) * 1000),
            'periods': 1, 'minutes': 10, 'break_minutes': 0, 'groups': 2,
            'teams': [{'name': n, 'group': g} for n, g in (('A', 0), ('B', 0), ('C', 1), ('D', 1), ('E', 2))]}
    r = client.post('/api/tournaments', json=body)
    assert r.status_code == 422
    body['teams'][-1]['group'] = 1
    assert client.post('/api/tournaments', json=body).status_code == 201


def test_odd_inputs_are_client_errors_not_500(system):
    app, client = system
    slug = board(client)['slug']
    assert client.put(f'/api/s/{slug}/privacy', json={'private': True}).json() == {'private': True}
    viewer = TestClient(app, raise_server_exceptions=False)
    assert viewer.get(f'/api/s/{slug}/state?k=%C3%A4%E2%82%AC').status_code == 403
    assert viewer.get('/api/forum/99999999999999999999999').status_code == 404
    post = {'title': 'T', 'body': 'Hi', 'name': 'C', 'email': 'c@example.org', 'thread_id': 10 ** 25}
    assert viewer.post('/api/forum/posts', json=post).status_code == 422
    assert viewer.post('/api/scoreboards', json={'scheduled_at': 10 ** 17}).status_code == 422


def test_one_address_cannot_inflate_the_audience():
    now = [0]
    audience = Audience(clock=lambda: now[0], per_source=3, max_entries=5)
    for i in range(10):  # a client that drops its viewer cookie every time
        audience.count('one', f'fake-{i}', 'same-ip')
    assert audience.count('one') == 3
    assert audience.count('one', 'fake-0', 'same-ip') == 3  # known viewers keep counting
    assert audience.count('one', 'real', 'other-ip') == 4
    assert audience.count('two', 'x', 'third-ip') == 1
    assert audience.count('two', 'y', 'fourth-ip') == 1  # overall cap of 5 reached
