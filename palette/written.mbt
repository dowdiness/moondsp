///|
/// A built-in instrument that is written in the sound notation.
priv struct Written {
  name : String
  description : String
  root : @pitch.RootPitch
  /// Whether it has an input `envelope`, which a score can change.
  has_envelope : Bool
  text : String
}

///|
fn written(
  name : String,
  description : String,
  root~ : Double = 60.0,
  has_envelope~ : Bool = false,
  text : String,
) -> Written {
  { name, description, root: root_of(root), has_envelope, text, }
}

///|
/// The sound that several of them call.
let wide_saw : String =
  #|// Two saws, one a little above the note and one a little below.
  #|sound wide_saw(pitch, apart = 0.003) {
  #|  output 0.5 * (saw(pitch * (1 - apart)) + saw(pitch * (1 + apart)));
  #|}

///|
/// A score can take a copy of one.
let written_instruments : ReadOnlyArray[Written] = [
  // Keys and mallets
  written(
    "epiano",
    "electric piano",
    has_envelope=true,
    (
      #|sound epiano(pitch, envelope = attack(0.002).release(0.15)) {
      #|  let body = sine(pitch, 0.2 * sine(pitch) * decay(1.5));
      #|  let tine = 0.12 * sine(pitch * 7) * decay(0.25);
      #|
      #|  output 0.5 * (body + tine) * decay(4) * envelope;
      #|}
    ),
  ),
  written(
    "organ",
    "drawbar organ",
    has_envelope=true,
    (
      #|sound organ(pitch, envelope = attack(0.005).release(0.05)) {
      #|  let low = 0.8 * sine(pitch / 2) + sine(pitch);
      #|  let high = 0.6 * sine(pitch * 2) + 0.4 * sine(pitch * 3) + 0.25 * sine(pitch * 4);
      #|
      #|  output 0.17 * (low + high) * envelope;
      #|}
    ),
  ),
  written(
    "marimba",
    "wooden bars",
    (
      #|sound marimba(pitch) {
      #|  let bar = sine(pitch) * decay(0.9);
      #|  let knock = 0.4 * sine(pitch * 4) * decay(0.18) + 0.12 * sine(pitch * 10) * decay(0.06);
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
      #|sound bell(pitch) {
      #|  let shine = 0.35 * sine(pitch * 3.5) * decay(0.9);
      #|
      #|  output 0.45 * sine(pitch, shine) * decay(3);
      #|}
    ),
  ),
  written(
    "glass",
    "struck glass",
    (
      #|sound glass(pitch) {
      #|  let low = sine(pitch) * decay(2.5);
      #|  let middle = 0.4 * sine(pitch * 2.76) * decay(1.4);
      #|  let high = 0.2 * sine(pitch * 5.4) * decay(0.6);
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
      #|sound harp(pitch) {
      #|  let string = saw(pitch).lpf(300 + 5000 * decay(0.4));
      #|
      #|  output 0.6 * string * decay(1.8);
      #|}
    ),
  ),
  // Held notes
  written(
    "strings",
    "slow string section",
    has_envelope=true,
    (
      #|sound strings(pitch, envelope = attack(0.25).release(0.5)) {
      #|  let players = wide_saw(pitch) + wide_saw(pitch, 0.007);
      #|
      #|  output 0.35 * players.lpf(2400) * envelope;
      #|}
    ),
  ),
  // Louder is brighter.
  written(
    "brass",
    "brass section",
    has_envelope=true,
    (
      #|sound brass(pitch, envelope = attack(0.06).decay(0.2).sustain(0.7).release(0.15)) {
      #|  output 0.7 * wide_saw(pitch).lpf(300 + 3500 * envelope, 1) * envelope;
      #|}
    ),
  ),
  written(
    "flute",
    "breathy flute",
    has_envelope=true,
    (
      #|sound flute(pitch, envelope = attack(0.07).decay(0.1).sustain(0.85).release(0.12)) {
      #|  let sway = 1 + 0.004 * sine(5);
      #|  let tone = sine(pitch * sway) + 0.15 * sine(pitch * 2 * sway);
      #|  let breath = 0.3 * noise().bpf(pitch * 2, 3);
      #|
      #|  output 0.4 * (tone + breath) * envelope;
      #|}
    ),
  ),
  written(
    "lead",
    "bright square lead",
    has_envelope=true,
    (
      #|sound lead(pitch, envelope = attack(0.005).decay(0.2).sustain(0.7).release(0.12)) {
      #|  let two = 0.5 * (square(pitch) + square(pitch * 1.006));
      #|
      #|  output 0.4 * two.lpf(3500) * envelope;
      #|}
    ),
  ),
  // Low notes
  written(
    "sub",
    "deep, pure bass",
    root=36,
    has_envelope=true,
    (
      #|sound sub(pitch, envelope = attack(0.005).release(0.07)) {
      #|  output 0.35 * (sine(pitch) + 0.12 * sine(pitch * 2)) * envelope;
      #|}
    ),
  ),
  written(
    "acid",
    "squelching bass",
    root=36,
    has_envelope=true,
    (
      #|sound acid(pitch, envelope = attack(0.003).release(0.04)) {
      #|  let open = 250 + 2500 * decay(0.3);
      #|
      #|  output 0.28 * saw(pitch).lpf(open, 7) * envelope;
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
      #|sound boom(pitch) {
      #|  output 0.8 * sine(pitch + 150 * decay(0.08)) * decay(1.5);
      #|}
    ),
  ),
  written(
    "tom",
    "tom drum that plays notes",
    root=45,
    (
      #|sound tom(pitch) {
      #|  let skin = sine(pitch * (1 + 0.8 * decay(0.15))) * decay(0.6);
      #|
      #|  output 0.7 * (skin + 0.2 * noise() * decay(0.04));
      #|}
    ),
  ),
  written(
    "rim",
    "rim shot",
    (
      #|sound rim() {
      #|  let wood = 0.5 * tri(480) + 0.35 * tri(1720);
      #|
      #|  output wood * decay(0.06) + 0.4 * noise().hpf(3000) * decay(0.02);
      #|}
    ),
  ),
  written(
    "cowbell",
    "cowbell",
    (
      #|sound cowbell() {
      #|  let metal = 0.5 * (square(540) + square(800));
      #|
      #|  output metal.bpf(1500, 1) * (0.6 * decay(0.06) + 0.6 * decay(0.45));
      #|}
    ),
  ),
  written(
    "shaker",
    "shaker",
    (
      #|sound shaker() {
      #|  output 0.9 * noise().bpf(6500, 1.5) * attack(0.02).decay(0.2);
      #|}
    ),
  ),
  written(
    "crash",
    "crash cymbal",
    (
      #|sound crash(pitch) {
      #|  let metal = 0.3 * square(pitch * 1.34) * square(pitch * 2.07) + noise();
      #|
      #|  output 0.6 * metal.hpf(4500) * decay(2.5);
      #|}
    ),
  ),
]

///|
/// The text that defines them, for the sound bank to read.
#internal(sound_bank)
pub fn written_text() -> String {
  let text = StringBuilder()
  text <+ "\{wide_saw}"
  for each in written_instruments {
    text <+ "\n\{each.text}"
  }
  text.to_string()
}
