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

/// Only a phone held upright gets the "turn the phone" screen: narrower than
/// 600 px and taller than wide. A desktop window or a tablet that is taller
/// than wide cannot be turned and shows the console instead.
bool needsRotation(Size size) => size.height > size.width && size.width < 600;
