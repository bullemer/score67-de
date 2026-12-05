import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:score67_control/board_console.dart';
import 'package:score67_control/clock_stepper.dart';
import 'package:score67_control/match_console.dart';
import 'package:score67_control/shot_clock.dart';

const now = 1000000;

Map<String, dynamic> game({
  bool running = false,
  Map<String, dynamic>? shot = const {
    'enabled': true,
    'full_s': 24,
    'short_s': 14,
    'remaining_ms': 24000,
    'running': false,
    'started_at': null,
  },
}) => {
  'match_id': 'm1',
  'sport': 'basketball',
  'phase': 'period_running',
  'period': 1,
  'period_count': 4,
  'period_length_min': 10,
  'foul_mode': 'team',
  'possession': null,
  'clock': {'enabled': true, 'running': running},
  'shot_clock': ?shot,
  'events': <dynamic>[],
  for (final (side, short) in [('home', 'BSV'), ('away', 'TOW')])
    side: {
      'short': short,
      'name': short,
      'color': side == 'home' ? '#2563eb' : '#dc2626',
      'score': side == 'home' ? 4 : 0,
      'counters': {'team_fouls': side == 'home' ? 2 : 0},
    },
};

void main() {
  late List<String> log;
  setUp(() => log = []);

  Future<void> mount(
    WidgetTester tester,
    Map<String, dynamic> state, {
    Size size = const Size(400, 860),
    int gameLeftMs = 540000,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final running = state['clock']['running'] == true;
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: BoardConsole(
            now: () => now,
            gameRemainingMs: () => gameLeftMs,
            onAdjustScore: (team, delta) =>
                log.add('score_adjust $team $delta'),
            onAdjustFoul: (team, delta) => log.add('foul $team $delta'),
            onShot: (action, data) => log.add('$action ${data['seconds']}'),
            onBuzzer: (sound) => log.add('buzzer ${sound.name}'),
            base: MatchConsole(
              state: state,
              t: (key) => key,
              clock: '09:00',
              period: 'Q1',
              running: running,
              onStartNext: () async => true,
              onStartClock: () async => true,
              onToggleActive: (_, _) {},
              lineupMax: 5,
              canToggleClock: true,
              canTap: true,
              canWrite: true,
              connected: true,
              sync: const SizedBox(),
              onMenu: (_) {},
              onToggleClock: () => log.add('toggle'),
              clockEdit: ClockEdit(
                seconds: 540,
                max: 600,
                label: 'clock_set',
                format: (s) =>
                    '${(s ~/ 60).toString().padLeft(2, '0')}:${(s % 60).toString().padLeft(2, '0')}',
              ),
              onAdjustClock: (seconds) => log.add('clock_adjust $seconds'),
              onUndo: null,
              onSubstitutions: (_) {},
              onAction: (action, team, player) => log.add('$action $team'),
              onPossession: (team) => log.add('possession $team'),
              onEditTeam: (_) {},
              onEditPlayer: (_, _) {},
              onScoreTap: (_) {},
              tabs: const [
                ('Feed', Text('feed-content')),
                ('Settings', Text('settings-content')),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, String key) async {
    final finder = find.byKey(ValueKey(key));
    await tester.ensureVisible(finder);
    await tester.pump();
    await tester.tap(finder);
    await tester.pump();
  }

  for (final (name, size) in [
    ('portrait', const Size(400, 860)),
    ('landscape', const Size(900, 420)),
  ]) {
    testWidgets('$name: score, start, shot clock reset and fouls', (
      tester,
    ) async {
      await mount(tester, game(), size: size);
      expect(tester.takeException(), isNull);
      expect(find.text('04'), findsOneWidget); // home score
      expect(find.text('24'), findsWidgets); // shot clock shown
      await tap(tester, 'board-score-plus-home');
      await tap(tester, 'board-score-minus-home');
      await tap(tester, 'board-start');
      await tap(tester, 'board-shot-reset-24');
      await tap(tester, 'board-shot-reset-14');
      await tap(tester, 'board-foul-plus-away');
      await tap(tester, 'board-foul-minus-home');
      await tap(tester, 'board-possession-away');
      await tap(tester, 'board-timeout-home');
      await tap(tester, 'board-buzzer-horn');
      expect(log, [
        'score_adjust home 1',
        'score_adjust home -1',
        'toggle',
        'shot_reset 24',
        'shot_reset 14',
        'foul away 1',
        'foul home -1',
        'possession away',
        'timeout home',
        'buzzer horn',
      ]);
    });
  }

  testWidgets('pause only while the clock runs; minus stops at 0', (
    tester,
  ) async {
    await mount(tester, game(running: true));
    await tap(tester, 'board-start');
    await tap(tester, 'board-pause');
    // Away has 0 points and 0 fouls: nothing to take away.
    await tap(tester, 'board-score-minus-away');
    await tap(tester, 'board-foul-minus-away');
    expect(log, ['toggle']);
  });

  testWidgets('shot clock hidden when less game time is left', (tester) async {
    await mount(tester, game(), gameLeftMs: 15000);
    expect(find.byKey(const ValueKey('board-shot')), findsNothing);
  });

  testWidgets('no shot clock: no reset buttons', (tester) async {
    await mount(tester, game(shot: null));
    expect(find.byKey(const ValueKey('board-shot')), findsNothing);
    expect(find.byKey(const ValueKey('board-shot-reset-24')), findsNothing);
  });

  testWidgets('tapping the clocks opens their steppers', (tester) async {
    await mount(tester, game());
    await tap(tester, 'board-clock');
    await tap(tester, 'clock-step-10');
    await tester.tap(find.text('save'));
    await tester.pump();
    await tap(tester, 'board-shot');
    expect(find.byKey(const ValueKey('shot-preview')), findsOneWidget);
    await tap(tester, 'shot-step-minus');
    await tap(tester, 'shot-step-minus');
    await tap(tester, 'shot-apply');
    expect(log, ['clock_adjust 10', 'shot_adjust -2']);
  });

  testWidgets('the classic tabs open below the buttons', (tester) async {
    await mount(tester, game());
    expect(find.text('settings-content'), findsNothing);
    await tap(tester, 'board-tab-1');
    expect(find.text('settings-content'), findsOneWidget);
  });

  test('3x3 defaults to 12 seconds', () {
    final config = ShotClockConfig.defaults('3x3', enabled: true);
    expect(config.toJson(), {'enabled': true, 'full_s': 12, 'short_s': 12});
    expect(const ShotClockConfig().toJson(), isNull);
  });
}
