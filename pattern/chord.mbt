///|
/// Chord quality definitions and MIDI note mapping for chord names.
///
/// Supports standard chord notation:
///   C, Dm, G7, F#m7, Bb, Cmaj7, Am, Esus4, Cdim, Caug, Dm7b5, etc.
///
/// Each chord name is parsed into a root MIDI note + quality intervals,
/// producing an array of MIDI note numbers for note events. Qualities and
/// explicit voicings come from `@harmony`; this file owns only their notation.

///|
using @harmony {type ChordQuality}

///|
/// Notation names for each quality, longest first for longest-prefix matching.
let quality_names : Array[(String, ChordQuality)] = [
  ("m7b5", HalfDiminished7),
  ("mMaj7", MinorMajor7),
  ("mM7", MinorMajor7),
  ("7sus4", Dominant7Sus4),
  ("maj7", Major7),
  ("min7", Minor7),
  ("dim7", Diminished7),
  ("aug7", Augmented7),
  ("sus4", Sus4),
  ("sus2", Sus2),
  ("add9", Add9),
  ("maj9", Major9),
  ("min9", Minor9),
  ("M9", Major9),
  ("M7", Major7),
  ("m7", Minor7),
  ("m9", Minor9),
  ("m6", Minor6),
  ("dim", Diminished),
  ("aug", Augmented),
  ("min", Minor),
  ("+7", Augmented7),
  ("ø7", HalfDiminished7),
  ("m", Minor),
  ("7", Dominant7),
  ("9", Dominant9),
  ("6", Major6),
  ("+", Augmented),
  ("ø", HalfDiminished7),
  ("", Major),
]

///|
/// Parse root note letter (A-G, case insensitive) to semitone offset from C.
fn parse_root_note(letter : UInt16) -> Int32? {
  match letter {
    'c' | 'C' => Some(0)
    'd' | 'D' => Some(2)
    'e' | 'E' => Some(4)
    'f' | 'F' => Some(5)
    'g' | 'G' => Some(7)
    'a' | 'A' => Some(9)
    'b' | 'B' => Some(11)
    _ => None
  }
}

///|
fn accidental_delta(c : UInt16) -> Int32? {
  match c {
    '#' | 's' => Some(1)
    'b' | 'f' => Some(-1)
    _ => None
  }
}

///|
/// An omitted octave is the default; otherwise `-1` (when negative octaves are
/// allowed, since MIDI 0 is `C-1`) or one digit (`0`–`9`), optionally
/// zero-prefixed (`00`–`09`) to distinguish `C07` from `C7`.
fn parse_octave(
  s : String,
  default_octave : Int32,
  allow_negative~ : Bool = false,
) -> Int32? {
  if s.is_empty() {
    return Some(default_octave)
  }
  if allow_negative && s == "-1" {
    return Some(-1)
  }
  guard s.length() == 1 || (s.length() == 2 && s[0] == '0') else { return None }
  let c = s[s.length() - 1]
  guard c >= '0' && c <= '9' else { return None }
  Some(c.to_int() - '0'.to_int())
}

///|
/// Parse a spelled pitch `<root><accidental?><tail>` into a validated MIDI note
/// and the tail's payload.
///
/// The tail parser is tried before each accidental is consumed, so a chord's
/// quality prefix like `sus4` in `Esus4` or `C#sus4` takes precedence over
/// treating `s` as a sharp, while `Css` consumes two sharp accidentals.
fn[T] parse_spelled_pitch(
  name : String,
  parse_tail : (String) -> (T, Int32)?,
) -> (@pitch.MidiNote, T)? {
  guard name.length() >= 1 && parse_root_note(name[0]) is Some(root) else {
    return None
  }
  let suffix = name[1:].to_owned()
  let mut accidental = 0
  for count in 0..<3 {
    if parse_tail(suffix[count:].to_owned()) is Some((payload, octave)) {
      let midi = (octave + 1) * 12 + root + accidental
      let note = @pitch.MidiNote(midi) catch { _ => return None }
      return Some((note, payload))
    }
    // At most two accidentals, in one direction: ## and bb, never #b.
    guard count < 2 &&
      count < suffix.length() &&
      accidental_delta(suffix[count]) is Some(delta) &&
      (count == 0 || delta == accidental) else {
      return None
    }
    accidental += delta
  }
  None
}

///|
/// What follows the root and its accidentals: a quality name, possibly the
/// empty name of a major chord, then an octave.
fn parse_quality_and_octave(
  s : String,
  default_octave : Int32,
) -> (ChordQuality, Int32)? {
  for entry in quality_names {
    let (key, quality) = entry
    if s.has_prefix(key) &&
      parse_octave(s[key.length():].to_owned(), default_octave) is Some(octave) {
      return Some((quality, octave))
    }
  }
  None
}

///|
/// A named chord's root MIDI pitch and quality.
fn parse_named_chord(
  name : String,
  default_octave : Int32,
) -> (@pitch.MidiNote, ChordQuality)? {
  parse_spelled_pitch(name, tail => {
    parse_quality_and_octave(tail, default_octave)
  })
}

///|
/// Parse a brace-delimited set of absolute MIDI pitches without normalizing it.
fn parse_explicit_pitches(name : String) -> Array[Int32]? {
  let len = name.length()
  guard len >= 3 && name[0] == '{' && name[len - 1] == '}' else { return None }
  let notes : Array[Int32] = []
  let mut pos = 1
  let end = len - 1
  while pos < end {
    let mut pitch = 0
    let digits_start = pos
    while pos < end && name[pos] >= '0' && name[pos] <= '9' {
      let digit = name[pos].to_int() - '0'.to_int()
      // Stop before overflow; Voicing owns the MIDI range.
      guard pitch < 1000 else { return None }
      pitch = pitch * 10 + digit
      pos += 1
    }
    guard pos > digits_start else { return None }
    notes.push(pitch)
    if pos < end {
      guard name[pos] == ',' else { return None }
      pos += 1
      guard pos < end else { return None }
    }
  }
  Some(notes)
}

///|
/// Parse a named chord or a brace-delimited explicit MIDI pitch set.
///
/// Named chord format: `<root><accidental?><quality?><octave?>`.
/// Explicit format: `{n,n,...}` with strictly ascending MIDI pitches 0–127.
/// Returns `None` if either form is malformed or unsupported, or if a named
/// chord's pitches leave MIDI 0 to 127.
///
/// Quality is matched with longest-prefix semantics on the suffix
/// AFTER any accidental. Quality-only names like "Esus4" are matched
/// directly without accidental parsing (the 's' starts "sus4", not a sharp).
///
pub fn parse_chord(name : String) -> Array[Int32]? {
  parse_chord_with_default_octave(name, 4)
}

///|
fn parse_chord_with_default_octave(
  name : String,
  default_octave : Int32,
) -> Array[Int32]? {
  let voicing = try {
    if !name.is_empty() && name[0] == '{' {
      guard parse_explicit_pitches(name) is Some(pitches) else { return None }
      @harmony.Voicing(pitches.map(pitch => @pitch.MidiNote(pitch)))
    } else {
      guard parse_named_chord(name, default_octave) is Some((root, quality)) else {
        return None
      }
      quality.voice(root)
    }
  } catch {
    _ => return None
  }
  Some(voicing.pitches().map(pitch => pitch.number()))
}

///|
/// Parse a note name (e.g., "C4", "F#3", "Bb5", "Eb", "C-1") into a MIDI note
/// number in 0–127. The octave defaults to 4 (middle C) if not specified.
/// Returns `None` if the name cannot be parsed or leaves MIDI 0–127.
///
/// Examples:
///   note_name_to_midi("C4")  → Some(60.0)
///   note_name_to_midi("F#3") → Some(54.0)
///   note_name_to_midi("Bb5") → Some(82.0)
///   note_name_to_midi("C")   → Some(60.0)  (default octave 4)
///   note_name_to_midi("C-1") → Some(0.0)
///   note_name_to_midi("X")   → None
pub fn note_name_to_midi(name : String) -> Double? {
  match
    parse_spelled_pitch(name, tail => {
      parse_octave(tail, 4, allow_negative=true).map(octave => ((), octave))
    }) {
    Some((note, _)) => Some(note.number().to_double())
    None => None
  }
}

///|
/// Parse a chord name with an explicit octave override, returning
/// the MIDI note numbers as `Double` for use in `ControlMap`.
///
/// Returns `None` if the chord name is unrecognized.
pub fn chord_notes(name : String, octave~ : Int32 = 4) -> Array[Double]? {
  match parse_chord_with_default_octave(name, octave) {
    Some(notes) => Some(notes.map(fn(n) { n.to_double() }))
    None => None
  }
}
