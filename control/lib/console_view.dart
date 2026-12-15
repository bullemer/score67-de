import 'dart:ui' show Size;

/// The three basketball consoles: the classic one (action buttons, both
/// teams), the ball console (built around possession) and the scoreboard
/// ("Anzeigetafel": big digits, +1/−1, shot clock, buzzer).
enum ConsoleView { classic, ball, board }

/// Reads the saved default view. Older versions stored 'classic' or 'ball'
/// under the same key; anything unknown falls back to the classic console.
ConsoleView consoleViewFrom(String? saved) => switch (saved) {
  'ball' => ConsoleView.ball,
  'board' => ConsoleView.board,
  _ => ConsoleView.classic,
};

/// localStorage key of the default view (kept from the classic/ball toggle).
const consoleViewKey = 'score67-console';

/// One preference for every basketball game in this browser. Keep the
/// current selection usable even when the browser denies storage access.
class ConsoleViewPreference {
  final String? Function(String) read;
  final void Function(String, String) write;
  ConsoleView _view = ConsoleView.classic;
  ConsoleView get view => _view;
  bool _unsaved = false;

  ConsoleViewPreference({required this.read, required this.write}) {
    restore();
  }

  void select(ConsoleView next) {
    _view = next;
    try {
      write(consoleViewKey, next.name);
      _unsaved = false;
    } catch (_) {
      _unsaved = true;
    }
  }

  void restore() {
    if (_unsaved) return;
    try {
      _view = consoleViewFrom(read(consoleViewKey));
    } catch (_) {
      // Retain this session's selection if the browser blocks storage.
    }
  }
}

/// Only a phone held upright gets the "turn the phone" screen: narrower than
/// 600 px and taller than wide. A desktop window or a tablet that is taller
/// than wide cannot be turned and shows the console instead.
bool needsRotation(Size size) => size.height > size.width && size.width < 600;
