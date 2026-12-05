import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:score67_control/tournament.dart';

Widget host(Widget child) => MaterialApp(
  theme: ThemeData.dark(),
  home: Scaffold(
    body: ListView(padding: const EdgeInsets.all(12), children: [child]),
  ),
);

Map<String, dynamic> sample({
  List<Object?>? firstResult,
  bool manual = false,
}) => {
  'slug': 'abc',
  'name': 'Hallencup',
  'sport': 'football',
  'starts_at': DateTime(2026, 12, 6, 10).millisecondsSinceEpoch,
  'admin': true,
  'private': false,
  'link': 'https://score67.de/t/abc',
  'teams': [
    {'id': 'a', 'name': 'FC Rot', 'short': 'FCR', 'color': '#c8102e'},
    {'id': 'b', 'name': 'SV Blau', 'short': 'SVB', 'color': '#1d4ed8'},
    {'id': 'c', 'name': 'TSV Grün', 'short': 'TSV', 'color': '#16a34a'},
  ],
  'games': [
    {
      'match_id': 'm1',
      'home': 'a',
      'away': 'b',
      'phase': 'pre_game',
      'active': true,
      'revision': 0,
      'scheduled_at': DateTime(2026, 12, 6, 10).millisecondsSinceEpoch,
      'score': [0, 0],
      'result': firstResult,
      'manual': manual,
    },
    {
      'match_id': 'm2',
      'home': 'b',
      'away': 'c',
      'phase': 'pre_game',
      'active': false,
      'revision': 0,
      'scheduled_at': DateTime(2026, 12, 6, 10, 12).millisecondsSinceEpoch,
      'score': [0, 0],
      'result': null,
      'manual': false,
    },
  ],
  'table': [
    for (final (i, n) in ['FC Rot', 'SV Blau', 'TSV Grün'].indexed)
      {
        'team': 'x$i',
        'name': n,
        'color': '#ffffff',
        'rank': i + 1,
        'played': 0,
        'won': 0,
        'drawn': 0,
        'lost': 0,
        'for': 0,
        'against': 0,
        'diff': 0,
        'points': 0,
      },
  ],
  'share': {'table': 'Tabelle FC Rot', 'next': 'Next', 'schedule': 'Plan'},
};

void main() {
  testWidgets('create: saved and new teams, summary, request body', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    Map<String, dynamic>? sent;
    String? went, pinFor;
    await tester.pumpWidget(
      host(
        TournamentCreatePage(
          t: (k) => k,
          language: 'de',
          clock: () => DateTime(2026, 12, 6, 9, 10),
          navigate: (p) => went = p,
          savePin: (slug, pin) => pinFor = '$slug:$pin',
          api: (path, method, body) async {
            if (method == 'GET') {
              return {
                'teams': [
                  {'id': 's1', 'name': 'Polonia', 'color': '#c8102e'},
                ],
              };
            }
            sent = body;
            return {'slug': 'new1', 'pin': '123456', 'games': 3};
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('09:30'), findsOneWidget); // next half hour
    await tester.tap(find.text('Polonia'));
    for (final name in ['SV Blau', 'TSV Grün']) {
      await tester.enterText(
        find.byKey(const ValueKey('tournament-new-team')),
        name,
      );
      await tester.tap(find.byKey(const ValueKey('tournament-add-team')));
      await tester.pump();
    }
    // Same name twice is refused.
    await tester.enterText(
      find.byKey(const ValueKey('tournament-new-team')),
      'sv blau',
    );
    await tester.tap(find.byKey(const ValueKey('tournament-add-team')));
    await tester.pump();
    expect(find.text('error.duplicate_team'), findsOneWidget);
    expect(find.text('tournament.summary'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tournament-create')));
    await tester.pumpAndSettle();
    expect(sent!['teams'], [
      {'saved_team_id': 's1'},
      {'name': 'SV Blau', 'color': '#c8102e'},
      {'name': 'TSV Grün', 'color': '#1d4ed8'},
    ]);
    expect(sent!['periods'], 1);
    expect(sent!['break_minutes'], 0);
    expect(
      sent!['starts_at'],
      DateTime(2026, 12, 6, 9, 30).millisecondsSinceEpoch,
    );
    expect(pinFor, 'new1:123456');
    expect(went, '/s/new1/tournament');
  });

  testWidgets('create: basketball 3x3 with shot clock', (tester) async {
    tester.view.physicalSize = const Size(420, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    Map<String, dynamic>? sent;
    await tester.pumpWidget(
      host(
        TournamentCreatePage(
          t: (k) => k,
          language: 'de',
          clock: () => DateTime(2026, 12, 6, 9, 10),
          navigate: (_) {},
          savePin: (_, _) {},
          api: (path, method, body) async {
            if (method == 'GET') return {'teams': []};
            sent = body;
            return {'slug': 'new1', 'pin': '123456', 'games': 3};
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('basketball'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('variant-3x3')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shot-clock-switch')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('shot-full-value'))).data,
      '12 s',
    );
    for (final name in ['Ost', 'West', 'Nord']) {
      await tester.enterText(
        find.byKey(const ValueKey('tournament-new-team')),
        name,
      );
      await tester.tap(find.byKey(const ValueKey('tournament-add-team')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('tournament-create')));
    await tester.pumpAndSettle();
    expect(sent!['basketball_variant'], '3x3');
    expect(sent!['shot_clock'], {'enabled': true, 'full_s': 12, 'short_s': 12});
  });

  testWidgets('tournament page: start game, enter result, share and LED', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    final calls = <String>[];
    final opened = <String>[];
    String? went;
    var data = sample();
    await tester.pumpWidget(
      host(
        TournamentPage(
          slug: 'abc',
          t: (k) => k,
          navigate: (p) => went = p,
          openLink: opened.add,
          refreshEvery: const Duration(hours: 1),
          api: (path, method, body) async {
            calls.add('$method $path ${body ?? ''}');
            if (path.endsWith('/result')) {
              data = sample(firstResult: [2, 1], manual: true);
            }
            return path.endsWith('/led') ? {'msg': {}} : data;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Hallencup'), findsOneWidget);
    expect(find.text('FC Rot – SV Blau'), findsWidgets);
    // The first game is already the active one: straight to the console.
    await tester.tap(find.byKey(const ValueKey('tournament-now')));
    expect(went, '/s/abc/control');
    // Enter a result by hand for the first game.
    await tester.tap(find.text('FC Rot – SV Blau').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('result-home-m1')), '2');
    await tester.enterText(find.byKey(const ValueKey('result-away-m1')), '1');
    await tester.tap(find.byKey(const ValueKey('result-save-m1')));
    await tester.pumpAndSettle();
    expect(
      calls.last,
      contains(
        'PUT /api/s/abc/tournament/result {match_id: m1, home: 2, away: 1}',
      ),
    );
    expect(find.text('2:1'), findsOneWidget);
    expect(
      find.text('tournament.status.manual', findRichText: true),
      findsNothing,
    );
    // Share tab: WhatsApp with the server's text, LED standings.
    await tester.tap(find.text('tournament.share'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('share-table')));
    expect(
      opened.single,
      'https://wa.me/?text=${Uri.encodeComponent('Tabelle FC Rot')}',
    );
    await tester.tap(find.byKey(const ValueKey('led-table')));
    await tester.pumpAndSettle();
    expect(
      calls.last,
      startsWith('POST /api/s/abc/tournament/led {show: table}'),
    );
    expect(find.text('tournament.led.sent'), findsOneWidget);
    // Standings tab lists every team.
    await tester.tap(find.text('tournament.table'));
    await tester.pumpAndSettle();
    expect(find.text('TSV Grün'), findsOneWidget);
  });

  testWidgets('starting another game activates it first', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    final calls = <String>[];
    String? went;
    final data = sample(firstResult: [1, 0]);
    await tester.pumpWidget(
      host(
        TournamentPage(
          slug: 'abc',
          t: (k) => k,
          navigate: (p) => went = p,
          openLink: (_) {},
          refreshEvery: const Duration(hours: 1),
          api: (path, method, body) async {
            calls.add('$method $path ${body?['action'] ?? ''}');
            return data;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Game 1 has a result, so "next" is game 2, not yet active.
    expect(find.text('tournament.start_game'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tournament-now')));
    await tester.pumpAndSettle();
    expect(calls.last, 'POST /api/s/abc/matches/m2/commands activate');
    expect(went, '/s/abc/control');
  });

  testWidgets('a page older than the game still starts it', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    final sent = <dynamic>[];
    String? went;
    var data = sample(firstResult: [1, 0]);
    await tester.pumpWidget(
      host(
        TournamentPage(
          slug: 'abc',
          t: (k) => k,
          navigate: (p) => went = p,
          openLink: (_) {},
          refreshEvery: const Duration(hours: 1),
          api: (path, method, body) async {
            if (method == 'POST') {
              sent.add(body!['expected_revision']);
              if (body['expected_revision'] != 3) {
                // Players were typed in on another phone meanwhile.
                data = sample(firstResult: [1, 0]);
                (data['games'] as List)[1]['revision'] = 3;
                throw _Refused('state_changed');
              }
              return {};
            }
            return data;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tournament-now')));
    await tester.pumpAndSettle();
    expect(sent, [0, 3]);
    expect(went, '/s/abc/control');
  });

  testWidgets('create: halves choice, and a refusal shows its reason', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    Map<String, dynamic>? sent;
    await tester.pumpWidget(
      host(
        TournamentCreatePage(
          t: (k) => k,
          language: 'de',
          clock: () => DateTime(2026, 12, 6, 9, 10),
          navigate: (_) {},
          savePin: (_, _) {},
          api: (path, method, body) async {
            if (method == 'GET') return {'teams': []};
            sent = body;
            throw _Refused('active_scoreboard_exists');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('tournament.minutes_game'), findsOneWidget);
    await tester.tap(find.text('tournament.format.halves'));
    await tester.pump();
    expect(find.text('tournament.minutes'), findsOneWidget);
    for (final name in ['A', 'B', 'C']) {
      await tester.enterText(
        find.byKey(const ValueKey('tournament-new-team')),
        name,
      );
      await tester.tap(find.byKey(const ValueKey('tournament-add-team')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('tournament-create')));
    await tester.pumpAndSettle();
    expect(sent!['periods'], 2);
    expect(find.text('error.active_scoreboard_exists'), findsOneWidget);
  });

  testWidgets('create: basketball 8 × 5 in one tap', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    Map<String, dynamic>? sent;
    await tester.pumpWidget(
      host(
        TournamentCreatePage(
          t: (k) => k,
          language: 'de',
          clock: () => DateTime(2026, 12, 6, 9, 10),
          navigate: (_) {},
          savePin: (_, _) {},
          api: (path, method, body) async {
            if (method == 'GET') return {'teams': []};
            sent = body;
            throw _Refused('active_scoreboard_exists');
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('basketball'));
    await tester.pumpAndSettle();
    expect(find.text('tournament.format.eighths'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('tournament-format-8x5')));
    await tester.pump();
    expect(find.text('tournament.minutes_period'), findsOneWidget);
    for (final name in ['A', 'B', 'C']) {
      await tester.enterText(
        find.byKey(const ValueKey('tournament-new-team')),
        name,
      );
      await tester.tap(find.byKey(const ValueKey('tournament-add-team')));
      await tester.pump();
    }
    await tester.tap(find.byKey(const ValueKey('tournament-create')));
    await tester.pumpAndSettle();
    expect(sent!['periods'], 8);
    expect(sent!['minutes'], 5);
    expect(sent!['sport'], 'basketball');
  });

  testWidgets('a refused start names the open game; trash it and start', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    final calls = <String>[];
    String? went;
    var blocked = true;
    final data = sample(firstResult: [1, 0]);
    await tester.pumpWidget(
      host(
        TournamentPage(
          slug: 'abc',
          t: (k) => k,
          navigate: (p) => went = p,
          openLink: (_) {},
          pin: '123456',
          refreshEvery: const Duration(hours: 1),
          api: (path, method, body) async {
            calls.add('$method $path ${body?['action'] ?? ''}');
            if (path == '/api/active-games?all=1') {
              return {
                'games': [
                  {
                    'slug': 'old',
                    'home': 'Home',
                    'away': 'Guest',
                    'match_id': 'x1',
                    'revision': 0,
                    'phase': 'pre_game',
                  },
                ],
              };
            }
            if (path == '/api/s/old/matches/x1/commands') {
              blocked = false;
              return {};
            }
            if (path.endsWith('/m2/commands') && blocked) {
              throw _Refused('active_scoreboard_exists');
            }
            return data;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tournament-now')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tournament-blockers')), findsOneWidget);
    expect(
      find.text('Home – Guest · tournament.blocked.not_started'),
      findsOneWidget,
    );
    expect(went, isNull);
    await tester.tap(find.byKey(const ValueKey('trash-old')));
    await tester.pumpAndSettle();
    expect(calls, contains('POST /api/s/old/matches/x1/commands trash'));
    expect(calls.last, 'POST /api/s/abc/matches/m2/commands activate');
    expect(went, '/s/abc/control');
    // The PIN for other devices is in the share tab.
    await tester.tap(find.text('tournament.share'));
    await tester.pumpAndSettle();
    expect(find.text('tournament.devices.pin 123 456'), findsOneWidget);
  });

  testWidgets('all played: standings and archive at hand', (tester) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    final calls = <String>[];
    final data = sample(firstResult: [1, 0]);
    (data['games'] as List)[1]['result'] = [2, 2];
    await tester.pumpWidget(
      host(
        TournamentPage(
          slug: 'abc',
          t: (k) => k,
          navigate: (_) {},
          openLink: (_) {},
          refreshEvery: const Duration(hours: 1),
          api: (path, method, body) async {
            calls.add('$method $path $body');
            return method == 'PUT' ? {...data, 'archived': true} : data;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('tournament.all_done'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('done-table')));
    await tester.pumpAndSettle();
    expect(find.text('TSV Grün'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('done-archive')));
    await tester.pumpAndSettle();
    expect(calls.last, 'PUT /api/s/abc/tournament {archived: true}');
    expect(find.byKey(const ValueKey('done-archive')), findsNothing);
  });

  testWidgets('create: search saved teams, groups, knockout and third place', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    Map<String, dynamic>? sent;
    await tester.pumpWidget(
      host(
        TournamentCreatePage(
          t: (k) => k,
          language: 'de',
          clock: () => DateTime(2026, 12, 6, 9, 10),
          navigate: (_) {},
          savePin: (_, _) {},
          api: (path, method, body) async {
            if (path == '/api/teams?sport=football') {
              return {
                'teams': [
                  for (var i = 1; i <= 15; i++)
                    {'id': 's$i', 'name': 'Team $i', 'color': '#c8102e'},
                ],
              };
            }
            if (method == 'GET') return {'boards': []};
            sent = body;
            return {'slug': 'new1', 'pin': '123456', 'games': 10};
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 15 saved teams: the first 12 and "show all", plus a search.
    expect(find.text('Team 12'), findsOneWidget);
    expect(find.text('Team 13'), findsNothing);
    await tester.enterText(
      find.byKey(const ValueKey('tournament-search')),
      '13',
    );
    await tester.pump();
    expect(find.text('Team 13'), findsOneWidget);
    expect(find.text('Team 1'), findsNothing);
    await tester.tap(find.text('Team 13'));
    await tester.enterText(
      find.byKey(const ValueKey('tournament-search')),
      'zzz',
    );
    await tester.pump();
    expect(find.text('tournament.no_match'), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('tournament-search')), '');
    await tester.pump();
    for (final n in ['Team 1', 'Team 2', 'Team 3', 'Team 4', 'Team 5']) {
      await tester.tap(find.text(n));
      await tester.pump();
    }
    // Two groups: spread A, B, A, B, ...; semi-finals need 2 per group.
    await tester.tap(find.text('2'));
    await tester.pumpAndSettle();
    expect(find.text('A'), findsNWidgets(3));
    expect(find.text('B'), findsNWidgets(3));
    await tester.tap(find.byKey(const ValueKey('knockout-4')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tournament-third')));
    await tester.pumpAndSettle();
    // Quarter-finals need 4 per group: not possible with 3.
    final quarter = tester.widget<ChoiceChip>(
      find.byKey(const ValueKey('knockout-8')),
    );
    expect(quarter.onSelected, isNull);
    // Move the last team (group B) to group A.
    await tester.ensureVisible(find.byKey(const ValueKey('team-group-5')));
    await tester.tap(find.byKey(const ValueKey('team-group-5')));
    await tester.pumpAndSettle();
    expect(find.text('A'), findsNWidgets(4));
    await tester.ensureVisible(find.byKey(const ValueKey('tournament-create')));
    await tester.tap(find.byKey(const ValueKey('tournament-create')));
    await tester.pumpAndSettle();
    expect(sent!['groups'], 2);
    expect(sent!['knockout'], 4);
    expect(sent!['third_place'], true);
    expect([for (final t in sent!['teams']) t['group']], [0, 1, 0, 1, 0, 0]);
    expect(sent!['teams'][0], {'saved_team_id': 's13', 'group': 0});
  });

  testWidgets('organiser adds a final later, not once it started', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    Map? sent;
    var started = false;
    Map<String, dynamic> data() {
      final base = sample();
      final teams = [
        ...(base['teams'] as List),
        {'id': 'd', 'name': 'Eintracht', 'short': 'EIN', 'color': '#facc15'},
      ];
      final games = List<Map<String, dynamic>>.from(base['games'] as List);
      if (sent != null) {
        games.add({
          ...games[1],
          'match_id': 'f',
          'home': null,
          'away': null,
          'phase': started ? 'period_running' : 'pre_game',
          'stage': 'final',
          'number': 1,
          'slots': ['1. Gruppe A', '2. Gruppe A'],
        });
      }
      return {
        ...base,
        'teams': teams,
        'games': games,
        'settings': {
          'groups': 1,
          'knockout': sent?['knockout'] ?? 0,
          'third_place': sent?['third_place'] ?? false,
        },
      };
    }

    await tester.pumpWidget(
      host(
        TournamentPage(
          slug: 'abc',
          t: (k) => k,
          navigate: (_) {},
          openLink: (_) {},
          refreshEvery: const Duration(hours: 1),
          api: (path, method, body) async {
            if (method == 'PUT') sent = body as Map;
            return data();
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('tournament.knockout.edit_note'), findsOneWidget);
    // Four teams in one group: semi-finals yes, quarter-finals no.
    ChoiceChip chip(int k) =>
        tester.widget<ChoiceChip>(find.byKey(ValueKey('edit-knockout-$k')));
    expect(chip(4).onSelected, isNotNull);
    expect(chip(8).onSelected, isNull);
    // No knockout round yet: no third place either.
    SwitchListTile third() =>
        tester.widget<SwitchListTile>(find.byKey(const ValueKey('edit-third')));
    expect(third().onChanged, isNull);
    await tester.ensureVisible(find.byKey(const ValueKey('edit-knockout-2')));
    await tester.tap(find.byKey(const ValueKey('edit-knockout-2')));
    await tester.pumpAndSettle();
    expect(sent, {'knockout': 2, 'third_place': false});
    // Final only, four teams: third place (3rd v 4th) can be added.
    expect(third().onChanged, isNotNull);
    await tester.ensureVisible(find.byKey(const ValueKey('edit-third')));
    await tester.tap(find.byKey(const ValueKey('edit-third')));
    await tester.pumpAndSettle();
    expect(sent, {'knockout': 2, 'third_place': true});
    // The final has started: shown, but no longer changeable.
    started = true;
    final state = tester.state(find.byType(TournamentPage)) as dynamic;
    await state.load();
    await tester.pumpAndSettle();
    expect(find.text('tournament.knockout.started'), findsOneWidget);
    expect(chip(0).onSelected, isNull);
    expect(third().onChanged, isNull);
  });
  testWidgets('knockout games: open teams, group tables and podium', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    var decided = false;
    Map<String, dynamic> data() {
      final base = sample(firstResult: [1, 0]);
      final games = List<Map<String, dynamic>>.from(base['games'] as List);
      games[1] = {
        ...games[1],
        'result': [2, 2],
      };
      games.add({
        'match_id': 'f',
        'home': decided ? 'a' : null,
        'away': decided ? 'c' : null,
        'phase': decided ? 'finished' : 'pre_game',
        'active': false,
        'revision': 0,
        'scheduled_at': DateTime(2026, 12, 6, 10, 24).millisecondsSinceEpoch,
        'score': [0, 0],
        'result': decided ? [3, 1] : null,
        'manual': false,
        'stage': 'final',
        'number': 1,
        'slots': ['1. Gruppe A', '1. Gruppe B'],
      });
      return {
        ...base,
        'games': games,
        'groups': [
          {'name': 'A', 'table': (base['table'] as List).sublist(0, 2)},
          {'name': 'B', 'table': (base['table'] as List).sublist(2)},
        ],
        'podium': decided ? ['a', 'c'] : [],
      };
    }

    await tester.pumpWidget(
      host(
        TournamentPage(
          slug: 'abc',
          t: (k) => k,
          navigate: (_) {},
          openLink: (_) {},
          refreshEvery: const Duration(hours: 1),
          api: (path, method, body) async => data(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Only the final is left and its teams are open.
    expect(find.text('tournament.teams_open'), findsOneWidget);
    expect(find.text('1. Gruppe A – 1. Gruppe B'), findsOneWidget);
    await tester.tap(find.text('1. Gruppe A – 1. Gruppe B'));
    await tester.pumpAndSettle();
    expect(find.text('tournament.teams_open'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('result-save-f')), findsNothing);
    await tester.tap(find.text('tournament.table'));
    await tester.pumpAndSettle();
    expect(find.text('tournament.group A'), findsOneWidget);
    expect(find.text('tournament.group B'), findsOneWidget);
    decided = true;
    await tester.tap(find.text('tournament.schedule'));
    final state = tester.state(find.byType(TournamentPage)) as dynamic;
    await state.load();
    await tester.pumpAndSettle();
    expect(find.text('🥇 FC Rot'), findsOneWidget);
    expect(find.text('🥈 TSV Grün'), findsOneWidget);
  });
  testWidgets('knockout games that need the organiser are flagged', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(420, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    Map<String, dynamic> knockout(String id, String stage, Map extra) => {
      'match_id': id,
      'home': 'a',
      'away': 'c',
      'phase': 'finished',
      'active': false,
      'revision': 0,
      'scheduled_at': DateTime(2026, 12, 6, 10, 24).millisecondsSinceEpoch,
      'score': [0, 0],
      'result': [0, 0],
      'manual': false,
      'stage': stage,
      'number': 1,
      'slots': ['1. Gruppe A', '2. Gruppe A'],
      'undecided': false,
      ...extra,
    };
    final base = sample(firstResult: [1, 0]);
    final data = {
      ...base,
      'games': [
        ...base['games'] as List,
        knockout('s', 'sf', {'undecided': true}),
        knockout('f', 'final', {
          'result': [2, 1],
          'manual': true,
          'conflict': ['SV Blau', 'TSV Grün'],
        }),
      ],
    };
    await tester.pumpWidget(
      host(
        TournamentPage(
          slug: 'abc',
          t: (k) => k,
          navigate: (_) {},
          openLink: (_) {},
          refreshEvery: const Duration(hours: 1),
          api: (path, method, body) async => data,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tournament-attention')), findsOneWidget);
    expect(find.text('tournament.undecided'), findsOneWidget);
    expect(find.text('tournament.conflict_manual'), findsOneWidget);
    expect(find.textContaining('tournament.status.undecided'), findsOneWidget);
    // "Open game" opens the game with its result entry and the same note.
    await tester.tap(find.byKey(const ValueKey('attention-s')));
    await tester.pumpAndSettle();
    expect(find.text('tournament.undecided'), findsNWidgets(2));
    expect(find.byKey(const ValueKey('result-save-s')), findsOneWidget);
  });
}

class _Refused implements Exception {
  final String code;
  _Refused(this.code);
  @override
  String toString() => 'ApiError:$code'; // as main.dart's ApiError
}
