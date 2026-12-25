///|
/// The built-in instruments that are written in the instrument notation. A score
/// can take a copy of one and change it.
let written_instruments : String =
  #|// Two saws, one a little above the note and one a little below.
  #|process wide_saw(pitch, apart = 0.003) {
  #|  output 0.5 * (saw(pitch * (1 - apart)) + saw(pitch * (1 + apart)));
  #|}
  #|
  #|// Keys and mallets
  #|
  #|instrument epiano {
  #|  let body = sine(note.pitch, bend: 0.2 * sine(note.pitch) * decay(1500ms));
  #|  let tine = 0.12 * sine(note.pitch * 7) * decay(250ms);
  #|
  #|  output 0.5 * (body + tine) * decay(4s) * adsr(2ms, 0, 1, 150ms);
  #|}
  #|
  #|instrument organ {
  #|  let low = 0.8 * sine(note.pitch / 2) + sine(note.pitch);
  #|  let high = 0.6 * sine(note.pitch * 2) + 0.4 * sine(note.pitch * 3) + 0.25 * sine(note.pitch * 4);
  #|
  #|  output 0.17 * (low + high) * adsr(5ms, 0, 1, 50ms);
  #|}
  #|
  #|instrument marimba {
  #|  let bar = sine(note.pitch) * decay(900ms);
  #|  let knock = 0.4 * sine(note.pitch * 4) * decay(180ms) + 0.12 * sine(note.pitch * 10) * decay(60ms);
  #|
  #|  output 0.6 * (bar + knock);
  #|}
  #|
  #|// One sine bends another. The bend fades first, so the bell starts bright.
  #|instrument bell {
  #|  let shine = 0.35 * sine(note.pitch * 3.5) * decay(900ms);
  #|
  #|  output 0.45 * sine(note.pitch, bend: shine) * decay(3s);
  #|}
  #|
  #|instrument glass {
  #|  let low = sine(note.pitch) * decay(2500ms);
  #|  let middle = 0.4 * sine(note.pitch * 2.76) * decay(1400ms);
  #|  let high = 0.2 * sine(note.pitch * 5.4) * decay(600ms);
  #|
  #|  output 0.4 * (low + middle + high);
  #|}
  #|
  #|// A string that is let go. It loses its high part first.
  #|instrument harp {
  #|  let string = lowpass(saw(note.pitch), 300hz + 5000hz * decay(400ms));
  #|
  #|  output 0.6 * string * decay(1800ms);
  #|}
  #|
  #|// Held notes
  #|
  #|instrument strings {
  #|  let players = wide_saw(note.pitch) + wide_saw(note.pitch, apart: 0.007);
  #|
  #|  output 0.35 * lowpass(players, 2400hz) * adsr(250ms, 0, 1, 500ms);
  #|}
  #|
  #|// Louder is brighter.
  #|instrument brass {
  #|  let level = adsr(60ms, 200ms, 0.7, 150ms);
  #|
  #|  output 0.7 * lowpass(wide_saw(note.pitch), 300hz + 3500hz * level, q: 1) * level;
  #|}
  #|
  #|instrument flute {
  #|  let sway = 1 + 0.004 * sine(5hz);
  #|  let tone = sine(note.pitch * sway) + 0.15 * sine(note.pitch * 2 * sway);
  #|  let breath = 0.3 * bandpass(noise(), note.pitch * 2, q: 3);
  #|
  #|  output 0.4 * (tone + breath) * adsr(70ms, 100ms, 0.85, 120ms);
  #|}
  #|
  #|instrument lead {
  #|  let two = 0.5 * (square(note.pitch) + square(note.pitch * 1.006));
  #|
  #|  output 0.4 * lowpass(two, 3500hz) * adsr(5ms, 200ms, 0.7, 120ms);
  #|}
  #|
  #|// Low notes
  #|
  #|instrument sub {
  #|  output 0.35 * (sine(note.pitch) + 0.12 * sine(note.pitch * 2)) * adsr(5ms, 0, 1, 70ms);
  #|}
  #|
  #|instrument acid {
  #|  let open = 250hz + 2500hz * decay(300ms);
  #|
  #|  output 0.28 * lowpass(saw(note.pitch), open, q: 7) * adsr(3ms, 0, 1, 40ms);
  #|}
  #|
  #|// Drums
  #|
  #|// A long, deep kick that can play a bass line.
  #|instrument boom {
  #|  output 0.8 * sine(note.pitch + 150hz * decay(80ms)) * decay(1500ms);
  #|}
  #|
  #|instrument tom {
  #|  let skin = sine(note.pitch * (1 + 0.8 * decay(150ms))) * decay(600ms);
  #|
  #|  output 0.7 * (skin + 0.2 * noise() * decay(40ms));
  #|}
  #|
  #|instrument rim {
  #|  let wood = 0.5 * triangle(480hz) + 0.35 * triangle(1720hz);
  #|
  #|  output wood * decay(60ms) + 0.4 * highpass(noise(), 3000hz) * decay(20ms);
  #|}
  #|
  #|instrument cowbell {
  #|  let metal = 0.5 * (square(540hz) + square(800hz));
  #|
  #|  output bandpass(metal, 1500hz, q: 1) * (0.6 * decay(60ms) + 0.6 * decay(450ms));
  #|}
  #|
  #|instrument shaker {
  #|  output 0.9 * bandpass(noise(), 6500hz, q: 1.5) * adsr(20ms, 90ms, 0, 30ms);
  #|}
  #|
  #|instrument crash {
  #|  let metal = 0.3 * square(note.pitch * 1.34) * square(note.pitch * 2.07) + noise();
  #|
  #|  output 0.6 * highpass(metal, 4500hz) * decay(2500ms);
  #|}
