///|
/// A built-in instrument that is written in the instrument notation.
priv struct Written {
  name : String
  description : String
  root : @pitch.RootPitch
  /// What follows `instrument` and the name.
  body : String
}

///|
fn written(
  name : String,
  description : String,
  root~ : Double = 60.0,
  body : String,
) -> Written {
  { name, description, root: root_of(root), body, }
}

///|
/// The process that several of them call.
let written_process : String =
  #|// Two saws, one a little above the note and one a little below.
  #|process wide_saw(pitch, apart = 0.003) {
  #|  output 0.5 * (saw(pitch * (1 - apart)) + saw(pitch * (1 + apart)));
  #|}

///|
/// A score can take a copy of one, with `instrument` and a name before it.
let written_instruments : ReadOnlyArray[Written] = [
  // Keys and mallets
  written(
    "epiano",
    "electric piano",
    (
      #|{
      #|  let body = sine(note.pitch, bend: 0.2 * sine(note.pitch) * decay(1500ms));
      #|  let tine = 0.12 * sine(note.pitch * 7) * decay(250ms);
      #|
      #|  output 0.5 * (body + tine) * decay(4s) * adsr(2ms, 0, 1, 150ms);
      #|}
    ),
  ),
  written(
    "organ",
    "drawbar organ",
    (
      #|{
      #|  let low = 0.8 * sine(note.pitch / 2) + sine(note.pitch);
      #|  let high = 0.6 * sine(note.pitch * 2) + 0.4 * sine(note.pitch * 3) + 0.25 * sine(note.pitch * 4);
      #|
      #|  output 0.17 * (low + high) * adsr(5ms, 0, 1, 50ms);
      #|}
    ),
  ),
  written(
    "marimba",
    "wooden bars",
    (
      #|{
      #|  let bar = sine(note.pitch) * decay(900ms);
      #|  let knock = 0.4 * sine(note.pitch * 4) * decay(180ms) + 0.12 * sine(note.pitch * 10) * decay(60ms);
      #|
      #|  output 0.6 * (bar + knock);
      #|}
    ),
  ),
  // One sine bends another. The bend fades first, so the bell starts bright.
  written(
    "bell",
    "bright bell that rings",
    (
      #|{
      #|  let shine = 0.35 * sine(note.pitch * 3.5) * decay(900ms);
      #|
      #|  output 0.45 * sine(note.pitch, bend: shine) * decay(3s);
      #|}
    ),
  ),
  written(
    "glass",
    "struck glass",
    (
      #|{
      #|  let low = sine(note.pitch) * decay(2500ms);
      #|  let middle = 0.4 * sine(note.pitch * 2.76) * decay(1400ms);
      #|  let high = 0.2 * sine(note.pitch * 5.4) * decay(600ms);
      #|
      #|  output 0.4 * (low + middle + high);
      #|}
    ),
  ),
  // A string that is let go. It loses its high part first.
  written(
    "harp",
    "plucked string that rings",
    (
      #|{
      #|  let string = lowpass(saw(note.pitch), 300hz + 5000hz * decay(400ms));
      #|
      #|  output 0.6 * string * decay(1800ms);
      #|}
    ),
  ),
  // Held notes
  written(
    "strings",
    "slow string section",
    (
      #|{
      #|  let players = wide_saw(note.pitch) + wide_saw(note.pitch, apart: 0.007);
      #|
      #|  output 0.35 * lowpass(players, 2400hz) * adsr(250ms, 0, 1, 500ms);
      #|}
    ),
  ),
  // Louder is brighter.
  written(
    "brass",
    "brass section",
    (
      #|{
      #|  let level = adsr(60ms, 200ms, 0.7, 150ms);
      #|
      #|  output 0.7 * lowpass(wide_saw(note.pitch), 300hz + 3500hz * level, q: 1) * level;
      #|}
    ),
  ),
  written(
    "flute",
    "breathy flute",
    (
      #|{
      #|  let sway = 1 + 0.004 * sine(5hz);
      #|  let tone = sine(note.pitch * sway) + 0.15 * sine(note.pitch * 2 * sway);
      #|  let breath = 0.3 * bandpass(noise(), note.pitch * 2, q: 3);
      #|
      #|  output 0.4 * (tone + breath) * adsr(70ms, 100ms, 0.85, 120ms);
      #|}
    ),
  ),
  written(
    "lead",
    "bright square lead",
    (
      #|{
      #|  let two = 0.5 * (square(note.pitch) + square(note.pitch * 1.006));
      #|
      #|  output 0.4 * lowpass(two, 3500hz) * adsr(5ms, 200ms, 0.7, 120ms);
      #|}
    ),
  ),
  // Low notes
  written(
    "sub",
    "deep, pure bass",
    root=36,
    (
      #|{
      #|  output 0.35 * (sine(note.pitch) + 0.12 * sine(note.pitch * 2)) * adsr(5ms, 0, 1, 70ms);
      #|}
    ),
  ),
  written(
    "acid",
    "squelching bass",
    root=36,
    (
      #|{
      #|  let open = 250hz + 2500hz * decay(300ms);
      #|
      #|  output 0.28 * lowpass(saw(note.pitch), open, q: 7) * adsr(3ms, 0, 1, 40ms);
      #|}
    ),
  ),
  // Drums
  // A long, deep kick that can play a bass line.
  written(
    "boom",
    "long, deep kick that plays notes",
    root=36,
    (
      #|{
      #|  output 0.8 * sine(note.pitch + 150hz * decay(80ms)) * decay(1500ms);
      #|}
    ),
  ),
  written(
    "tom",
    "tom drum that plays notes",
    root=45,
    (
      #|{
      #|  let skin = sine(note.pitch * (1 + 0.8 * decay(150ms))) * decay(600ms);
      #|
      #|  output 0.7 * (skin + 0.2 * noise() * decay(40ms));
      #|}
    ),
  ),
  written(
    "rim",
    "rim shot",
    (
      #|{
      #|  let wood = 0.5 * triangle(480hz) + 0.35 * triangle(1720hz);
      #|
      #|  output wood * decay(60ms) + 0.4 * highpass(noise(), 3000hz) * decay(20ms);
      #|}
    ),
  ),
  written(
    "cowbell",
    "cowbell",
    (
      #|{
      #|  let metal = 0.5 * (square(540hz) + square(800hz));
      #|
      #|  output bandpass(metal, 1500hz, q: 1) * (0.6 * decay(60ms) + 0.6 * decay(450ms));
      #|}
    ),
  ),
  written(
    "shaker",
    "shaker",
    (
      #|{
      #|  output 0.9 * bandpass(noise(), 6500hz, q: 1.5) * adsr(20ms, 90ms, 0, 30ms);
      #|}
    ),
  ),
  written(
    "crash",
    "crash cymbal",
    (
      #|{
      #|  let metal = 0.3 * square(note.pitch * 1.34) * square(note.pitch * 2.07) + noise();
      #|
      #|  output 0.6 * highpass(metal, 4500hz) * decay(2500ms);
      #|}
    ),
  ),
]

///|
/// The text that defines them, for the sound bank to read.
#internal(sound_bank)
pub fn written_text() -> String {
  let text = StringBuilder()
  text <+ "\{written_process}"
  for each in written_instruments {
    text <+ "\ninstrument \{each.name} \{each.body}"
  }
  text.to_string()
}
