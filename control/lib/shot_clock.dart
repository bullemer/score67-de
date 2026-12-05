import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Basketball shot clock, as the server keeps it in the game state:
///
///     state['shot_clock'] = {enabled, full_s, short_s, remaining_ms,
///                            running, started_at}
///
/// It runs and stops with the game clock; a period start sets it back to
/// [ShotClock.fullS], stopped. Absent (or not enabled) = no shot clock.
/// Commands: shot_reset {seconds}, shot_adjust {seconds}, shot_clock
/// {enabled, full_s, short_s}.
class ShotClock {
  final bool enabled, running;
  final int fullS, shortS, remainingMs;
  final num? startedAt;
  const ShotClock({
    required this.enabled,
    required this.running,
    required this.fullS,
    required this.shortS,
    required this.remainingMs,
    this.startedAt,
  });

  /// The shot clock of [state], or null for a game without one.
  static ShotClock? of(Map? state) {
    final raw = state?['shot_clock'];
    if (raw is! Map || raw['enabled'] != true) return null;
    final full = (raw['full_s'] as num?)?.toInt() ?? 24;
    return ShotClock(
      enabled: true,
      running: raw['running'] == true,
      fullS: full,
      shortS: (raw['short_s'] as num?)?.toInt() ?? math.min(14, full),
      remainingMs: (raw['remaining_ms'] as num?)?.round() ?? full * 1000,
      startedAt: raw['started_at'] as num?,
    );
  }

  /// Time left at [now] (server ms), never below 0.
  int remainingAt(int now) {
    final spent = running && startedAt != null
        ? math.max(0, now - startedAt!.round())
        : 0;
    return math.max(0, remainingMs - spent);
  }

  /// Whole seconds as a shot clock shows them: 23.4 s left reads "24" until
  /// the second has passed, like the clock in the hall.
  static int shownSeconds(int ms) => (ms / 1000).ceil();

  /// The digits on the board: whole seconds, tenths in the last 5 s (4.3),
  /// like the browser displays (common.mjs shotText).
  static String shownText(int ms) => ms < 5000 && ms > 0
      ? ((ms ~/ 100) / 10).toStringAsFixed(1)
      : '${shownSeconds(ms)}';
}

/// Game phases in which the clocks are on screen.
bool clockPhase(Map? state) => state?['phase'] == 'period_running';

/// The shot clock is shown while a period is played and only as long as the
/// game clock has at least as much time left (FIBA: switched off when fewer
/// seconds than the shot clock remain in the period).
bool shotClockShown(Map? state, int now, int gameRemainingMs) {
  final shot = ShotClock.of(state);
  if (shot == null || !clockPhase(state)) return false;
  if (state?['clock']?['enabled'] != true) return true;
  return gameRemainingMs >= shot.remainingAt(now);
}

/// Shot clock commands are shown at once and may be sent behind taps that
/// are still on their way, like the game clock.
const shotActions = {'shot_reset', 'shot_adjust', 'shot_clock'};

/// Applies a not yet confirmed command to the shot clock of the optimistic
/// state [s] (changed in place). [at] = when the tap happened (server ms).
void projectShot(
  Map<String, dynamic> s,
  String action,
  Map<String, dynamic> data,
  int at,
) {
  final raw = s['shot_clock'];
  if (action == 'shot_clock') {
    final current = raw is Map ? Map<String, dynamic>.from(raw) : {};
    final full =
        (data['full_s'] as num?)?.toInt() ??
        (current['full_s'] as num?)?.toInt() ??
        24;
    final enabled = data['enabled'] == true;
    s['shot_clock'] = {
      ...current,
      'enabled': enabled,
      'full_s': full,
      'short_s':
          (data['short_s'] as num?)?.toInt() ??
          (current['short_s'] as num?)?.toInt() ??
          math.min(14, full),
      // Switched on: full time, running if the game clock runs.
      if (enabled && current['enabled'] != true) ...{
        'remaining_ms': full * 1000,
        'running': s['clock']?['running'] == true,
        'started_at': s['clock']?['running'] == true ? at : null,
      },
    };
    return;
  }
  if (raw is! Map) return;
  final shot = ShotClock.of(s);
  if (shot == null) return;
  final left = shot.remainingAt(at);
  if (action == 'shot_reset') {
    final seconds = (data['seconds'] as num?)?.toInt() ?? shot.fullS;
    raw['remaining_ms'] = seconds * 1000;
  } else if (action == 'shot_adjust') {
    final seconds = (data['seconds'] as num?)?.toInt() ?? 0;
    // The server keeps a corrected shot clock within 0–99 s.
    raw['remaining_ms'] = (left + seconds * 1000).clamp(0, 99000);
  } else {
    return;
  }
  if (raw['running'] == true) raw['started_at'] = at;
}

/// The shot clock follows the game clock: Start lets it run, Stop holds it.
void projectShotWithClock(Map<String, dynamic> s, String action, int at) {
  final raw = s['shot_clock'];
  final shot = ShotClock.of(s);
  if (raw is! Map || shot == null) return;
  if (action == 'clock_stop' && shot.running) {
    raw['remaining_ms'] = shot.remainingAt(at);
    raw['running'] = false;
    raw['started_at'] = null;
  } else if (action == 'clock_start' && !shot.running) {
    raw['running'] = true;
    raw['started_at'] = at;
  }
}

/// Buzzer sounds, synthesized on the phone (no sound files).
enum BuzzerSound { short, long, horn }

BuzzerSound? buzzerSoundFrom(String? name) => switch (name) {
  'short' => BuzzerSound.short,
  'long' => BuzzerSound.long,
  'horn' => BuzzerSound.horn,
  _ => null,
};

/// When the controller buzzes by itself; kept per browser.
class BuzzerSettings {
  final bool enabled;

  /// Sound when the shot clock runs out; null = silent.
  final BuzzerSound? shotEnd;

  /// Sound when the game clock reaches 0:00 at the end of a period.
  final BuzzerSound? periodEnd;
  const BuzzerSettings({
    this.enabled = true,
    this.shotEnd = BuzzerSound.short,
    this.periodEnd = BuzzerSound.long,
  });

  BuzzerSettings copyWith({
    bool? enabled,
    BuzzerSound? Function()? shotEnd,
    BuzzerSound? Function()? periodEnd,
  }) => BuzzerSettings(
    enabled: enabled ?? this.enabled,
    shotEnd: shotEnd == null ? this.shotEnd : shotEnd(),
    periodEnd: periodEnd == null ? this.periodEnd : periodEnd(),
  );

  String encode() =>
      '${enabled ? 1 : 0};${shotEnd?.name ?? 'off'};${periodEnd?.name ?? 'off'}';

  static BuzzerSettings decode(String? raw) {
    final parts = (raw ?? '').split(';');
    if (parts.length != 3) return const BuzzerSettings();
    return BuzzerSettings(
      enabled: parts[0] != '0',
      shotEnd: buzzerSoundFrom(parts[1]),
      periodEnd: buzzerSoundFrom(parts[2]),
    );
  }
}

/// Notices the moment a running clock reaches zero, once.
///
/// Fed with every screen refresh; a refresh that only redraws the same zero
/// (or a reload while it already reads zero) does not buzz again. A clock that
/// got time back (reset, new period, correction) is armed again.
class BuzzerWatch {
  final _last = <String, int>{};
  final _fired = <String>{};

  /// [key] names the clock and its context (e.g. `shot:match:period`),
  /// [remainingMs] its time left, [running] whether it counts. True exactly
  /// once per run-out.
  bool expired(String key, int remainingMs, bool running) {
    final before = _last[key];
    _last[key] = remainingMs;
    if (remainingMs > 0) {
      _fired.remove(key);
      return false;
    }
    if (before == null || before <= 0 || !running) {
      // First look already at zero, or a stopped clock set to zero by hand.
      return false;
    }
    return _fired.add(key);
  }

  void reset() {
    _last.clear();
    _fired.clear();
  }
}

/// Shot clock values chosen when a game (or tournament) is created.
class ShotClockConfig {
  final bool enabled;
  final int fullS, shortS;
  const ShotClockConfig({
    this.enabled = false,
    this.fullS = 24,
    this.shortS = 14,
  });

  /// 3x3 plays with 12 seconds, and resets to 12 as well.
  static ShotClockConfig defaults(String variant, {bool enabled = false}) =>
      variant == '3x3'
      ? ShotClockConfig(enabled: enabled, fullS: 12, shortS: 12)
      : ShotClockConfig(enabled: enabled);

  ShotClockConfig copyWith({bool? enabled, int? fullS, int? shortS}) {
    final full = fullS ?? this.fullS;
    return ShotClockConfig(
      enabled: enabled ?? this.enabled,
      fullS: full,
      shortS: math.min(shortS ?? this.shortS, full),
    );
  }

  /// The create request's `shot_clock`; only sent when switched on.
  Map<String, dynamic>? toJson() =>
      enabled ? {'enabled': true, 'full_s': fullS, 'short_s': shortS} : null;
}

/// "Shotclock" switch with the full and short reset values.
class ShotClockSetup extends StatelessWidget {
  final ShotClockConfig value;
  final String Function(String) t;
  final ValueChanged<ShotClockConfig>? onChanged;
  const ShotClockSetup({
    super.key,
    required this.value,
    required this.t,
    required this.onChanged,
  });

  Widget stepper(
    String label,
    String key,
    int seconds,
    int min,
    int max,
    ValueChanged<int> set,
  ) {
    final change = onChanged == null ? null : set;
    return Row(
      children: [
        Expanded(child: Text(label)),
        IconButton(
          key: ValueKey('$key-minus'),
          onPressed: change == null || seconds <= min
              ? null
              : () => change(seconds - 1),
          icon: const Icon(Icons.remove_circle_outline),
        ),
        SizedBox(
          width: 44,
          child: Text(
            '$seconds s',
            key: ValueKey('$key-value'),
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontWeight: FontWeight.w800,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ),
        IconButton(
          key: ValueKey('$key-plus'),
          onPressed: change == null || seconds >= max
              ? null
              : () => change(seconds + 1),
          icon: const Icon(Icons.add_circle_outline),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      SwitchListTile(
        key: const ValueKey('shot-clock-switch'),
        contentPadding: EdgeInsets.zero,
        title: Text(t('shot.enable')),
        subtitle: Text(
          t('shot.enable.note'),
          style: const TextStyle(color: Color(0xffb5c2d4)),
        ),
        value: value.enabled,
        onChanged: onChanged == null
            ? null
            : (v) => onChanged!(value.copyWith(enabled: v)),
      ),
      if (value.enabled) ...[
        stepper(
          t('shot.full'),
          'shot-full',
          value.fullS,
          5,
          60,
          (v) => onChanged!(value.copyWith(fullS: v)),
        ),
        stepper(
          t('shot.short'),
          'shot-short',
          value.shortS,
          1,
          value.fullS,
          (v) => onChanged!(value.copyWith(shortS: v)),
        ),
      ],
    ],
  );
}
