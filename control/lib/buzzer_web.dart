import 'package:web/web.dart' as web;

import 'shot_clock.dart';

web.AudioContext? _context;

web.AudioContext? _audio() {
  try {
    return _context ??= web.AudioContext();
  } catch (_) {
    return null;
  }
}

void unlock() {
  final audio = _audio();
  if (audio != null && audio.state == 'suspended') audio.resume();
}

/// One tone: a square/sawtooth wave with a short fade in and out, so it
/// sounds like a hall buzzer rather than a click.
void _tone(
  web.AudioContext audio,
  double start,
  double seconds,
  double frequency,
  String wave,
  double volume,
) {
  final osc = audio.createOscillator();
  final gain = audio.createGain();
  osc.type = wave;
  osc.frequency.value = frequency;
  gain.gain.setValueAtTime(0.0001, start);
  gain.gain.exponentialRampToValueAtTime(volume, start + 0.03);
  gain.gain.setValueAtTime(volume, start + seconds - 0.08);
  gain.gain.exponentialRampToValueAtTime(0.0001, start + seconds);
  osc.connect(gain);
  gain.connect(audio.destination);
  osc.start(start);
  osc.stop(start + seconds + 0.02);
}

void play(BuzzerSound sound) {
  final audio = _audio();
  if (audio == null) return;
  if (audio.state == 'suspended') audio.resume();
  final now = audio.currentTime;
  switch (sound) {
    case BuzzerSound.short:
      _tone(audio, now, 0.6, 330, 'square', 0.25);
    case BuzzerSound.long:
      _tone(audio, now, 1.8, 330, 'square', 0.25);
    case BuzzerSound.horn:
      for (final at in [0.0, 0.7]) {
        _tone(audio, now + at, 0.55, 165, 'sawtooth', 0.35);
        _tone(audio, now + at, 0.55, 220, 'sawtooth', 0.2);
      }
  }
}
