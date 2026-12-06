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
    bool periodOver = false,
    VoidCallback? onEndPeriod,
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
            onEndPeriod: onEndPeriod,
            base: MatchConsole(
              state: state,
              t: (key) => key,
              clock: '09:00',
              period: 'Q1',
              running: running,
              periodOver: periodOver,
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
              onEditTeam: (team) => log.add('edit_team $team'),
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

  testWidgets('shot clock tenths in the last 5 seconds', (tester) async {
    Map<String, dynamic> running(int ms) => game(
      running: true,
      shot: {
        'enabled': true,
        'full_s': 24,
        'short_s': 14,
        'remaining_ms': ms,
        'running': true,
        'started_at': now,
      },
    );
    String shown() => tester
        .widget<Text>(find.byKey(const ValueKey('board-shot-digits')))
        .data!;
    await mount(tester, running(4300));
    expect(shown(), '4.3');
    await mount(tester, running(23400));
    expect(shown(), '24');
    await mount(tester, running(0));
    expect(shown(), '0');
    expect(ShotClock.shownText(5000), '5');
    expect(ShotClock.shownText(4999), '4.9');
    expect(ShotClock.shownText(50), '0.0');
  });

  testWidgets('no shot clock reset once the period time is up', (tester) async {
    await mount(tester, game(), periodOver: true);
    await tap(tester, 'board-shot-reset-24');
    await tap(tester, 'board-shot-reset-14');
    await tap(tester, 'board-shot');
    expect(find.byKey(const ValueKey('shot-preview')), findsNothing);
    expect(log, isEmpty);
  });

  testWidgets('no shot clock reset before the period starts', (tester) async {
    await mount(tester, {...game(), 'phase': 'break'});
    await tap(tester, 'board-shot-reset-24');
    expect(log, isEmpty);
  });

  for (final size in const [
    Size(780, 300),
    Size(740, 280),
    Size(800, 340),
    Size(915, 360),
    Size(844, 390),
    Size(1180, 820),
    Size(390, 844),
    Size(360, 740),
    Size(412, 800),
  ]) {
    testWidgets('layout ${size.width.toInt()}x${size.height.toInt()}', (
      tester,
    ) async {
      await mount(tester, game(), size: size);
      expect(tester.takeException(), isNull);
      if (size.width > size.height) {
        // Landscape: every game button fits on screen, no scrolling; the
        // display takes the left part at full height.
        for (final key in [
          'board-score-plus-home',
          'board-score-minus-away',
          'board-start',
          'board-pause',
          'board-shot-reset-24',
          'board-shot-reset-14',
          'board-foul-plus-home',
          'board-foul-minus-away',
          'board-possession-home',
          'board-possession-away',
          'board-timeout-home',
          'board-timeout-away',
          'board-buzzer-horn',
          'board-more',
        ]) {
          final box = tester.getRect(find.byKey(ValueKey(key)));
          expect(box.bottom, lessThanOrEqualTo(size.height), reason: key);
          expect(box.right, lessThanOrEqualTo(size.width), reason: key);
          expect(box.left, greaterThanOrEqualTo(size.width * .5), reason: key);
          expect(box.height, greaterThanOrEqualTo(34), reason: key);
        }
        final display = tester.getRect(
          find.byKey(const ValueKey('board-display-fit')),
        );
        expect(display.right, lessThanOrEqualTo(size.width * .56));
        // The scaled display fills its part in one direction (contain).
        final shown = tester.getRect(
          find
              .descendant(
                of: find.byKey(const ValueKey('board-display-fit')),
                matching: find.byType(SizedBox),
              )
              .first,
        );
        expect(
          shown.height >= display.height * .97 ||
              shown.width >= display.width * .97,
          isTrue,
          reason: 'display $shown in $display',
        );
        expect(display.height, greaterThanOrEqualTo(size.height * .95));
        // "Mehr" shows the tabs in place of the display.
        await tester.tap(find.byKey(const ValueKey('board-more')));
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('board-tab-1')));
        await tester.pump();
        expect(find.text('settings-content'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byKey(const ValueKey('board-more')));
        await tester.pump();
        expect(find.byKey(const ValueKey('board-display-fit')), findsOneWidget);
      }
    });
  }

  for (final (name, size) in [
    ('portrait', const Size(390, 844)),
    ('landscape', const Size(780, 300)),
  ]) {
    testWidgets('$name: tapping a team name edits the team', (tester) async {
      await mount(tester, game(), size: size);
      await tap(tester, 'board-team-away');
      expect(log, ['edit_team away']);
    });
  }

  testWidgets('landscape without shot clock: possession in row two', (
    tester,
  ) async {
    await mount(tester, game(shot: null), size: const Size(780, 300));
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('board-shot-reset-24')), findsNothing);
    for (final key in ['board-possession-home', 'board-timeout-away']) {
      final box = tester.getRect(find.byKey(ValueKey(key)));
      expect(box.bottom, lessThanOrEqualTo(300), reason: key);
    }
  });

  test('3x3 defaults to 12 seconds', () {
    final config = ShotClockConfig.defaults('3x3', enabled: true);
    expect(config.toJson(), {'enabled': true, 'full_s': 12, 'short_s': 12});
    expect(const ShotClockConfig().toJson(), isNull);
  });

  for (final (name, size) in [
    ('portrait', const Size(400, 860)),
    ('landscape', const Size(900, 420)),
  ]) {
    testWidgets('$name: tapping the period number ends the period', (
      tester,
    ) async {
      await mount(
        tester,
        game(running: true),
        size: size,
        onEndPeriod: () => log.add('end_period'),
      );
      await tap(tester, 'board-period');
      expect(log, ['end_period']);
    });
  }

  testWidgets('period number does nothing when ending is not possible', (
    tester,
  ) async {
    await mount(tester, game());
    await tap(tester, 'board-period');
    expect(log, isEmpty);
  });
}
