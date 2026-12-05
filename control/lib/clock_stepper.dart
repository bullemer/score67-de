import 'package:flutter/material.dart';

import 'match_console.dart';

/// Setting the game clock without typing: the new time in large type, minus
/// and plus buttons for minutes and seconds, cancel or apply. Used by every
/// console (basketball counts the time left, football the time played).
///
/// The caller keeps the prepared change ([ClockEdit.delta], in seconds of the
/// shown time) and sends it as one relative clock_adjust.
class ClockStepper extends StatelessWidget {
  /// "Restzeit setzen" (basketball) or "Uhr stellen" (football).
  final String label;

  /// The shown clock after the change ("09:04", "47:30").
  final String preview;

  /// Called with -60, -10, -1, 1, 10 or 60.
  final void Function(int seconds) onStep;
  final VoidCallback onCancel;

  /// Null while nothing changed (or the scorer may not write).
  final VoidCallback? onApply;
  final String cancelText, applyText;

  const ClockStepper({
    super.key,
    required this.label,
    required this.preview,
    required this.onStep,
    required this.onCancel,
    required this.onApply,
    required this.cancelText,
    required this.applyText,
  });

  static const steps = [-60, -10, -1, 60, 10, 1];
  static const _button = Color(0xff1f2937), _green = Color(0xff22c55e);

  Widget step(int seconds) {
    final size = seconds.abs();
    final text =
        '${seconds < 0 ? '−' : '+'}${size >= 60 ? '${size ~/ 60} min' : '$size s'}';
    return Expanded(
      child: Padding(
        padding: const EdgeInsets.all(3),
        child: FilledButton(
          key: ValueKey('clock-step-$seconds'),
          style: FilledButton.styleFrom(
            backgroundColor: _button,
            foregroundColor: Colors.white,
            padding: EdgeInsets.zero,
            minimumSize: const Size(40, 48),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(8),
            ),
          ),
          onPressed: () => onStep(seconds),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              text,
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: const Color(0xff151e2a),
    child: Padding(
      padding: const EdgeInsets.all(6),
      child: Column(
        children: [
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                children: [
                  Text(
                    '$label  ',
                    style: const TextStyle(color: Colors.white70),
                  ),
                  Text(
                    preview,
                    key: const ValueKey('clock-preview'),
                    style: const TextStyle(
                      fontSize: 44,
                      fontWeight: FontWeight.w900,
                      color: foulTrouble,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
          Row(children: [for (final s in steps.take(3)) step(s)]),
          Row(children: [for (final s in steps.skip(3)) step(s)]),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: OutlinedButton(
                    key: const ValueKey('clock-cancel'),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(40, 44),
                    ),
                    onPressed: onCancel,
                    child: Text(cancelText),
                  ),
                ),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: FilledButton(
                    key: const ValueKey('clock-apply'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(40, 44),
                      backgroundColor: _green,
                      foregroundColor: Colors.black,
                    ),
                    onPressed: onApply,
                    child: Text(applyText),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

/// What a console needs to offer clock setting: the shown clock in seconds
/// (time left in basketball, time played in the period in football), the
/// allowed range, how to show a value, and the label.
class ClockEdit {
  final int seconds, max;
  final String label;
  final String Function(int seconds) format;
  const ClockEdit({
    required this.seconds,
    required this.max,
    required this.label,
    required this.format,
  });

  /// The prepared change after one more step, kept within 0..[max] so the
  /// preview never shows a time the clock cannot take.
  int step(int delta, int by) => (seconds + delta + by).clamp(0, max) - seconds;

  String preview(int delta) => format((seconds + delta).clamp(0, max));
}
