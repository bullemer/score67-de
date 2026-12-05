import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:score67_control/clock_stepper.dart';
import 'package:score67_control/command_queue.dart';
import 'package:score67_control/match_console.dart';

String two(int n) => n.toString().padLeft(2, '0');

/// Football, second half, 47:30 shown (2:30 played in the half).
Map<String, dynamic> football({bool running = true}) => {
  'sport': 'football',
  'phase': 'period_running',
  'period': 2,
  'period_count': 2,
  'period_length_min': 45,
  'clock': {'enabled': true, 'running': running},
  'events': <dynamic>[],
  for (final (side, short) in [('home', 'FCA'), ('away', 'SVB')])
    side: {
      'short': short,
      'name': short,
      'color': side == 'home' ? '#c8102e' : '#1d4ed8',
      'score': 1,
      'counters': {'team_fouls': 0},
      'on_court': <String>[],
      'squad': <dynamic>[],
    },
};

ClockEdit footballEdit(int played) => ClockEdit(
  seconds: played,
  max: 45 * 60 + 30 * 60,
  label: 'clock.set_football',
  format: (s) => s > 45 * 60
      ? '90+${two((s - 2700) ~/ 60)}:${two((s - 2700) % 60)}'
      : '${two((2700 + s) ~/ 60)}:${two((2700 + s) % 60)}',
);

void main() {
  late List<String> log;
  setUp(() => log = []);

  Future<void> mount(
    WidgetTester tester, {
    ClockEdit? edit,
    bool canWrite = true,
  }) async {
    tester.view.physicalSize = const Size(844, 390);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: MatchConsole(
            state: football(),
            t: (key) => key,
            clock: '47:30',
            period: 'H2',
            running: true,
            onStartNext: () async => true,
            onStartClock: () async => true,
            onToggleActive: (_, _) {},
            lineupMax: 11,
            canToggleClock: true,
            canTap: true,
            canWrite: canWrite,
            connected: true,
            sync: const SizedBox(),
            onMenu: (_) {},
            onToggleClock: () {},
            clockEdit: edit,
            onAdjustClock: (seconds) => log.add('clock_adjust $seconds'),
            onUndo: null,
            onSubstitutions: (_) {},
            onAction: (_, _, _) {},
            onPossession: (_) {},
            onEditTeam: (_) {},
            onEditPlayer: (_, _) {},
            onScoreTap: (_) {},
            tabs: const [('Feed', SizedBox()), ('Periods', SizedBox())],
          ),
        ),
      ),
    );
  }

  String preview(WidgetTester tester) =>
      tester.widget<Text>(find.byKey(const ValueKey('clock-preview'))).data!;

  testWidgets('football: tap the clock, step, apply sends clock_adjust', (
    tester,
  ) async {
    await mount(tester, edit: footballEdit(150));
    expect(find.byKey(const ValueKey('clock-edit')), findsOneWidget);
    await tester.tap(find.text('47:30'));
    await tester.pump();
    expect(find.text('clock.set_football  '), findsOneWidget);
    expect(preview(tester), '47:30');
    // No text field, no dialog.
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.byKey(const ValueKey('clock-step-60')));
    await tester.tap(find.byKey(const ValueKey('clock-step-10')));
    await tester.tap(find.byKey(const ValueKey('clock-step--1')));
    await tester.pump();
    expect(preview(tester), '48:39');
    await tester.tap(find.byKey(const ValueKey('clock-apply')));
    await tester.pump();
    expect(log, ['clock_adjust 69']);
    expect(find.byKey(const ValueKey('clock-preview')), findsNothing);
  });

  testWidgets('football: never below the half start, added time shown', (
    tester,
  ) async {
    await mount(tester, edit: footballEdit(20));
    await tester.tap(find.text('47:30'));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('clock-step--60')));
    await tester.pump();
    expect(preview(tester), '45:00');
    // Nothing changed beyond 0:00 of the half: −20 s.
    await tester.tap(find.byKey(const ValueKey('clock-apply')));
    expect(log, ['clock_adjust -20']);
  });

  testWidgets('added time and the cap of 30 minutes', (tester) async {
    await mount(tester, edit: footballEdit(44 * 60));
    await tester.tap(find.text('47:30'));
    await tester.pump();
    for (var i = 0; i < 3; i++) {
      await tester.tap(find.byKey(const ValueKey('clock-step-60')));
    }
    await tester.pump();
    expect(preview(tester), '90+02:00');
    for (var i = 0; i < 40; i++) {
      await tester.tap(find.byKey(const ValueKey('clock-step-60')));
    }
    await tester.pump();
    expect(preview(tester), '90+30:00');
    await tester.tap(find.byKey(const ValueKey('clock-cancel')));
    await tester.pump();
    expect(log, isEmpty);
  });

  testWidgets('nothing opens without a settable clock or rights', (
    tester,
  ) async {
    await mount(tester);
    await tester.tap(find.text('47:30'));
    await tester.pump();
    expect(find.byKey(const ValueKey('clock-preview')), findsNothing);
    expect(find.byKey(const ValueKey('clock-edit')), findsNothing);
    await mount(tester, edit: footballEdit(150), canWrite: false);
    await tester.tap(find.text('47:30'));
    await tester.pump();
    expect(find.byKey(const ValueKey('clock-preview')), findsNothing);
  });

  test('clock_adjust is shown at once, also behind unconfirmed taps', () {
    expect(tappable('clock_adjust'), isTrue);
    Map<String, dynamic> server(String sport) => {
      'match_id': 'm',
      'sport': sport,
      'events': <dynamic>[],
      'clock': {
        'enabled': true,
        'running': false,
        'elapsed_ms': 60000,
        'started_at': null,
      },
    };
    List<Map<String, dynamic>> queue(int seconds) => [
      {
        'command_id': 'c1',
        'match_id': 'm',
        'action': 'clock_adjust',
        'data': {'seconds': seconds},
        'at': 1000,
      },
    ];
    // Football counts up: +30 s shown = 30 s more played.
    expect(
      optimisticState(server('football'), queue(30))['clock']['elapsed_ms'],
      90000,
    );
    // Basketball shows the time left: +30 s left = 30 s less played.
    expect(
      optimisticState(server('basketball'), queue(30))['clock']['elapsed_ms'],
      30000,
    );
    expect(
      optimisticState(server('football'), queue(-120))['clock']['elapsed_ms'],
      0,
    );
  });
}
