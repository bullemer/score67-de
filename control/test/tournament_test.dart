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
}

class _Refused implements Exception {
  final String code;
  _Refused(this.code);
  @override
  String toString() => 'ApiError:$code'; // as main.dart's ApiError
}
