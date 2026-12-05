import 'shot_clock.dart';
import 'buzzer_stub.dart'
    if (dart.library.js_interop) 'buzzer_web.dart'
    as impl;

export 'shot_clock.dart' show BuzzerSound;

/// Plays a buzzer on this device: [BuzzerSound.short] (0.6 s),
/// [BuzzerSound.long] (1.8 s) or [BuzzerSound.horn] (two low blasts).
/// Synthesized with WebAudio in the browser; silent where that is missing.
void playBuzzer(BuzzerSound sound) => impl.play(sound);

/// Browsers only allow sound after a tap: called from the first one so the
/// automatic buzzers (shot clock, period end) can sound later.
void unlockBuzzer() => impl.unlock();
