import 'package:flutter_test/flutter_test.dart';
import 'package:score67_control/command_queue.dart';
import 'package:score67_control/console_view.dart';
import 'package:score67_control/shot_clock.dart';

Map<String, dynamic> server({bool running = false, int remaining = 24000}) => {
  'match_id': 'm1',
  'sport': 'basketball',
  'phase': 'period_running',
  'period': 1,
  'clock': {
    'enabled': true,
    'running': running,
    'elapsed_ms': 60000,
    'started_at': running ? 1000 : null,
  },
  'shot_clock': {
    'enabled': true,
    'full_s': 24,
    'short_s': 14,
    'remaining_ms': remaining,
    'running': running,
    'started_at': running ? 1000 : null,
  },
  'events': <dynamic>[],
  'home': {'score': 10, 'counters': <String, dynamic>{}},
  'away': {'score': 7, 'counters': <String, dynamic>{}},
};

Map<String, dynamic> tap(String action, Map<String, dynamic> data, int at) => {
  'command_id': '$action-$at',
  'match_id': 'm1',
  'action': action,
  'data': data,
  'at': at,
};

void main() {
  group('BuzzerWatch', () {
    test('buzzes once when a running clock reaches zero', () {
      final watch = BuzzerWatch();
      expect(watch.expired('shot', 2000, true), isFalse);
      expect(watch.expired('shot', 300, true), isFalse);
      expect(watch.expired('shot', 0, true), isTrue);
      // Every further refresh still reads 0: silent.
      expect(watch.expired('shot', 0, true), isFalse);
      expect(watch.expired('shot', 0, false), isFalse);
      // Reset to 24, runs out again: buzzes again.
      expect(watch.expired('shot', 24000, true), isFalse);
      expect(watch.expired('shot', 0, true), isTrue);
    });

    test('silent when first seen at zero or set to zero while stopped', () {
      final watch = BuzzerWatch();
      expect(watch.expired('game', 0, true), isFalse);
      expect(watch.expired('shot', 5000, false), isFalse);
      expect(watch.expired('shot', 0, false), isFalse);
    });

    test('keys are separate (shot clock and game clock)', () {
      final watch = BuzzerWatch();
      watch.expired('shot', 100, true);
      watch.expired('game', 100, true);
      expect(watch.expired('shot', 0, true), isTrue);
      expect(watch.expired('game', 0, true), isTrue);
    });
  });

  group('ShotClock', () {
    test('counts down while running, never below zero', () {
      final shot = ShotClock.of(server(running: true))!;
      expect(shot.remainingAt(1000), 24000);
      expect(shot.remainingAt(11000), 14000);
      expect(shot.remainingAt(99000), 0);
      expect(ShotClock.shownSeconds(13400), 14);
      expect(
        ShotClock.of({
          'shot_clock': {'enabled': false},
        }),
        isNull,
      );
      expect(ShotClock.of({}), isNull);
    });

    test('shown only while the game clock has at least as much time', () {
      final s = server(remaining: 20000);
      expect(shotClockShown(s, 0, 30000), isTrue);
      expect(shotClockShown(s, 0, 20000), isTrue);
      expect(shotClockShown(s, 0, 19999), isFalse);
      expect(shotClockShown({...s, 'phase': 'break'}, 0, 600000), isFalse);
    });
  });

  group('optimistic state', () {
    test('shot reset and adjust show at once, behind other taps', () {
      expect(tappable('shot_reset'), isTrue);
      expect(tappable('shot_adjust'), isTrue);
      expect(tappable('score_adjust'), isTrue);
      final s = optimisticState(server(remaining: 5000), [
        tap('shot_reset', {'seconds': 14}, 2000),
        tap('shot_adjust', {'seconds': -3}, 2100),
      ]);
      expect(s['shot_clock']['remaining_ms'], 11000);
      // A correction stays within 0–99 s, like on the server.
      final high = optimisticState(server(remaining: 98000), [
        tap('shot_adjust', {'seconds': 5}, 1000),
      ]);
      expect(high['shot_clock']['remaining_ms'], 99000);
    });

    test('the shot clock starts and stops with the game clock', () {
      final started = optimisticState(server(), [tap('clock_start', {}, 5000)]);
      expect(started['shot_clock']['running'], isTrue);
      expect(started['shot_clock']['started_at'], 5000);
      final stopped = optimisticState(server(running: true), [
        tap('clock_stop', {'elapsed_ms': 70000}, 4000),
      ]);
      expect(stopped['shot_clock']['running'], isFalse);
      expect(stopped['shot_clock']['remaining_ms'], 21000);
    });

    test('switching the shot clock on starts at full time', () {
      final s = optimisticState(
        {...server(), 'shot_clock': null},
        [
          tap('shot_clock', {'enabled': true, 'full_s': 12, 'short_s': 12}, 1),
        ],
      );
      expect(ShotClock.of(s)!.fullS, 12);
      expect(s['shot_clock']['remaining_ms'], 12000);
      expect(s['shot_clock']['running'], isFalse);
      // Switched on while the game clock runs: it runs at once.
      final live = optimisticState(
        {...server(running: true), 'shot_clock': null},
        [
          tap('shot_clock', {'enabled': true}, 7000),
        ],
      );
      expect(live['shot_clock']['running'], isTrue);
      expect(live['shot_clock']['started_at'], 7000);
      expect(live['shot_clock']['remaining_ms'], 24000);
    });

    test('team +1/−1 shows at once and never below zero', () {
      final s = optimisticState(server(), [
        tap('score_adjust', {'team': 'home', 'delta': 1}, 1),
        tap('score_adjust', {'team': 'away', 'delta': -1}, 2),
      ]);
      expect(s['home']['score'], 11);
      expect(s['away']['score'], 6);
    });
  });

  test('saved view: old classic/ball values still work', () {
    expect(consoleViewFrom(null), ConsoleView.classic);
    expect(consoleViewFrom('classic'), ConsoleView.classic);
    expect(consoleViewFrom('ball'), ConsoleView.ball);
    expect(consoleViewFrom('board'), ConsoleView.board);
    expect(consoleViewFrom('anything'), ConsoleView.classic);
  });

  test('buzzer settings survive a reload', () {
    const settings = BuzzerSettings(
      enabled: false,
      shotEnd: null,
      periodEnd: BuzzerSound.horn,
    );
    final back = BuzzerSettings.decode(settings.encode());
    expect(back.enabled, isFalse);
    expect(back.shotEnd, isNull);
    expect(back.periodEnd, BuzzerSound.horn);
    final fresh = BuzzerSettings.decode(null);
    expect(fresh.enabled, isTrue);
    expect(fresh.shotEnd, BuzzerSound.short);
  });
}
