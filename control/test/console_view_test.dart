import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:score67_control/console_view.dart';

void main() {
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
