// A hall buzzer made with WebAudio (no sound files): two detuned saw tones
// through a low-pass filter with a short attack and release. Browsers only
// play sound after a user gesture, so unlock() must run from a click.
let context = null;

export function unlock() {
  context ??= new (window.AudioContext || window.webkitAudioContext)();
  if (context.state === 'suspended') context.resume();
  return context;
}

export function buzz(seconds = 0.8, volume = 0.5) {
  if (!context || context.state !== 'running') return false;
  const start = context.currentTime + 0.01;
  const end = start + seconds;
  const gain = context.createGain();
  gain.gain.setValueAtTime(0, start);
  gain.gain.linearRampToValueAtTime(volume, start + 0.02);
  gain.gain.setValueAtTime(volume, end - 0.05);
  gain.gain.linearRampToValueAtTime(0, end);
  const filter = context.createBiquadFilter();
  filter.type = 'lowpass';
  filter.frequency.value = 2400;
  filter.connect(gain).connect(context.destination);
  for (const frequency of [220, 223.5]) {
    const tone = context.createOscillator();
    tone.type = 'sawtooth';
    tone.frequency.value = frequency;
    tone.connect(filter);
    tone.start(start);
    tone.stop(end);
  }
  return true;
}
