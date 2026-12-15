import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:score67_control/console_view.dart';

void main() {
  test('every selection survives a new controller and cached page return', () {
    final storage = <String, String>{'score67-console': 'ball'};
    ConsoleViewPreference open() => ConsoleViewPreference(
      read: (key) => storage[key],
      write: (key, value) => storage[key] = value,
    );
    final cached = open();
    expect(cached.view, ConsoleView.ball);
    for (final view in ConsoleView.values) {
      open().select(view);
      expect(storage['score67-console'], view.name);
      expect(open().view, view);
      cached.restore();
      expect(cached.view, view);
    }
  });

  test('a failed save does not reset the view on returning to the tab', () {
    final pref = ConsoleViewPreference(
      read: (_) => 'classic',
      write: (_, _) => throw StateError('storage unavailable'),
    );
    pref.select(ConsoleView.board);
    pref.restore();
    expect(pref.view, ConsoleView.board);
  });

  test('a blocked read falls back to classic', () {
    final pref = ConsoleViewPreference(
      read: (_) => throw StateError('storage unavailable'),
      write: (_, _) {},
    );
    expect(pref.view, ConsoleView.classic);
  });

  test('only a phone held upright is asked to turn', () {
    // Phones upright: rotate screen.
    expect(needsRotation(const Size(390, 844)), isTrue);
    expect(needsRotation(const Size(360, 740)), isTrue);
    // Phones in landscape: console.
    expect(needsRotation(const Size(844, 390)), isFalse);
    expect(needsRotation(const Size(780, 300)), isFalse);
    // Desktop windows and tablets taller than wide cannot be turned: console.
    expect(needsRotation(const Size(960, 1080)), isFalse);
    expect(needsRotation(const Size(720, 1000)), isFalse);
    expect(needsRotation(const Size(820, 1180)), isFalse);
    expect(needsRotation(const Size(1440, 900)), isFalse);
  });
}
