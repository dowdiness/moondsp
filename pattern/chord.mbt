///|
/// Chord notation parsing and MIDI note mapping for named chords and explicit
/// voicings.
///
/// Supports three first-class chord representations:
///   - Named chords: `C`, `Dm`, `Cm9`, `Abmaj7#11`, `G7b9#5`, `Cm6add9`,
///     `Cmaj7no5`, `Fmaj7/C`, `Cm93/G`, etc.
///   - Explicit note-name voicings: `{C3,Eb3,G3,Bb3,D4}` (strictly ascending,
///     explicit octave required on every pitch).
///   - Explicit MIDI-number voicings: `{48,51,55,58,62}` (strictly ascending
///     MIDI integers 0–127).
///
/// Harmonic identity, interval semantics, and voicing invariants live in
/// `@harmony`; this file owns only their textual notation.

///|
using @harmony {
  type Chord,
  type ChordModifier,
  type ChordQuality,
  type PitchClass,
  type Voicing,
}

///|
/// A parsed chord atom preserving the distinction between a named chord's
/// harmonic identity and an explicit authored voicing (which has no inferred
/// harmonic root).
#derive(Eq, Debug)
pub(all) enum ChordAtom {
  Named(chord~ : Chord, root~ : @pitch.MidiNote)
  Explicit(Voicing)
}

///|
/// Realize this chord atom as a concrete ascending MIDI voicing.
pub fn ChordAtom::voicing(
  self : ChordAtom,
) -> Voicing raise @harmony.InvalidVoicing {
  match self {
    Named(chord~, root~) => chord.voice(root)
    Explicit(voicing) => voicing
  }
}

///|
/// Notation names for each base quality, longest first for deterministic
/// longest-prefix matching.
let quality_names : Array[(String, ChordQuality)] = [
  ("mMaj9", MinorMajor9),
  ("mMaj7", MinorMajor7),
  ("7sus4", Dominant7Sus4),
  ("maj13", Major13),
  ("maj11", Major11),
  ("min13", Minor13),
  ("min11", Minor11),
  ("m7b5", HalfDiminished7),
  ("maj9", Major9),
  ("maj7", Major7),
  ("min9", Minor9),
  ("min7", Minor7),
  ("dim7", Diminished7),
  ("aug7", Augmented7),
  ("sus4", Sus4),
  ("sus2", Sus2),
  ("add9", Add9),
  ("mM9", MinorMajor9),
  ("mM7", MinorMajor7),
  ("M13", Major13),
  ("M11", Major11),
  ("m13", Minor13),
  ("m11", Minor11),
  ("dim", Diminished),
  ("aug", Augmented),
  ("min", Minor),
  ("M9", Major9),
  ("M7", Major7),
  ("m9", Minor9),
  ("m7", Minor7),
  ("m6", Minor6),
  ("+7", Augmented7),
  ("ø7", HalfDiminished7),
  ("13", Dominant13),
  ("11", Dominant11),
  ("m", Minor),
  ("7", Dominant7),
  ("9", Dominant9),
  ("6", Major6),
  ("+", Augmented),
  ("ø", HalfDiminished7),
  ("", Major),
]

///|
/// Compositional chord modifiers, longest first for deterministic matching.
let modifier_names : Array[(String, ChordModifier)] = [
  ("add13", Add(Add13)),
  ("add11", Add(Add11)),
  ("add9", Add(Add9)),
  ("add4", Add(Add4)),
  ("add2", Add(Add2)),
  ("#11", Alter(Sharp11)),
  ("b13", Alter(Flat13)),
  ("no5", Omit(No5)),
  ("no3", Omit(No3)),
  ("b5", Alter(Flat5)),
  ("#5", Alter(Sharp5)),
  ("b9", Alter(Flat9)),
  ("#9", Alter(Sharp9)),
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
/// Parse a pitch class spelling (`<root><accidental?>`) with no octave, used
/// for slash chord basses such as `/G`, `/C#`, or `/Bb`.
fn parse_pitch_class(s : String) -> PitchClass? {
  guard s.length() >= 1 &&
    s.length() <= 3 &&
    parse_root_note(s[0]) is Some(root) else {
    return None
  }
  let mut accidental = 0
  for i in 1..<s.length() {
    guard accidental_delta(s[i]) is Some(delta) &&
      (i == 1 || delta == accidental) else {
      return None
    }
    accidental += delta
  }
  Some(PitchClass(root + accidental))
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
/// Parse zero or more compositional modifiers followed by an optional octave.
/// Alterations (`b5`, `#5`, `b9`, `#9`, `#11`, `b13`) are disallowed directly
/// on the bare empty quality `""` so spellings like `F#5`, `Bb5`, `Eb9`, and
/// `C#11` remain unambiguous root accidentals.
fn parse_modifiers_and_octave(
  s : String,
  default_octave : Int32,
  allow_alterations~ : Bool,
) -> (Array[ChordModifier], Int32)? {
  let modifiers : Array[ChordModifier] = []
  let mut rest = s
  while !rest.is_empty() {
    let mut matched : (Int32, ChordModifier)? = None
    for entry in modifier_names {
      let (key, modifier) = entry
      if rest.has_prefix(key) {
        if !allow_alterations && modifier is Alter(_) {
          return None
        }
        matched = Some((key.length(), modifier))
        break
      }
    }
    match matched {
      Some((consumed, modifier)) => {
        modifiers.push(modifier)
        rest = rest[consumed:].to_owned()
      }
      None => break
    }
  }
  match parse_octave(rest, default_octave) {
    Some(octave) => Some((modifiers, octave))
    None => None
  }
}

///|
/// What follows the root and its accidentals: a quality name (possibly the
/// empty name of a major chord), zero or more modifiers, then an octave.
fn parse_quality_modifiers_and_octave(
  s : String,
  default_octave : Int32,
) -> ((ChordQuality, Array[ChordModifier]), Int32)? {
  for entry in quality_names {
    let (key, quality) = entry
    if s.has_prefix(key) &&
      parse_modifiers_and_octave(
        s[key.length():].to_owned(),
        default_octave,
        allow_alterations=!key.is_empty(),
      )
      is Some((modifiers, octave)) {
      return Some(((quality, modifiers), octave))
    }
  }
  None
}

///|
/// Split a named chord into its chord body and optional slash bass (`/<bass>`).
/// Returns `None` if more than one `/` appears or if the bass part is invalid.
fn split_slash_bass(name : String) -> (String, PitchClass?)? {
  let mut slash_pos : Int32 = -1
  for i in 0..<name.length() {
    if name[i] == '/' {
      if slash_pos >= 0 {
        return None
      }
      slash_pos = i
    }
  }
  if slash_pos < 0 {
    return Some((name, None))
  }
  let body = name[:slash_pos].to_owned()
  let bass_str = name[slash_pos + 1:].to_owned()
  match parse_pitch_class(bass_str) {
    Some(bass) => Some((body, Some(bass)))
    None => None
  }
}

///|
/// A named chord's validated harmonic identity and root MIDI pitch.
fn parse_named_chord(
  name : String,
  default_octave : Int32,
) -> (Chord, @pitch.MidiNote)? {
  guard split_slash_bass(name) is Some((body, bass)) else { return None }
  guard parse_spelled_pitch(body, tail => {
      parse_quality_modifiers_and_octave(tail, default_octave)
    })
    is Some((root, (quality, modifiers))) else {
    return None
  }
  let root_pc = PitchClass(root.number())
  let chord = match bass {
    Some(bass_pc) =>
      Chord::new(root_pc, quality, modifiers~, bass=bass_pc) catch {
        _ => return None
      }
    None => Chord::new(root_pc, quality, modifiers~) catch { _ => return None }
  }
  Some((chord, root))
}

///|
/// Parse an unsigned MIDI pitch integer inside a numeric explicit pitch set.
fn parse_explicit_midi_entry(entry : String) -> @pitch.MidiNote? {
  guard !entry.is_empty() else { return None }
  let mut pitch = 0
  for i in 0..<entry.length() {
    let c = entry[i]
    guard c >= '0' && c <= '9' else { return None }
    // Stop before overflow; MidiNote owns the MIDI 0–127 range.
    guard pitch < 1000 else { return None }
    pitch = pitch * 10 + (c.to_int() - '0'.to_int())
  }
  try @pitch.MidiNote(pitch) catch {
    _ => None
  } noraise {
    note => Some(note)
  }
}

///|
/// Parse a spelled note name with a mandatory explicit octave (e.g. `C3`,
/// `Eb3`, `F#3`, `C-1`, `G9`) inside a named-pitch explicit voicing.
fn parse_explicit_note_entry(entry : String) -> @pitch.MidiNote? {
  match
    parse_spelled_pitch(entry, tail => {
      guard !tail.is_empty() else { return None }
      parse_octave(tail, 4, allow_negative=true).map(octave => ((), octave))
    }) {
    Some((note, _)) => Some(note)
    None => None
  }
}

///|
/// Parse a brace-delimited set of either all MIDI integers (`{48,51,55,58,62}`)
/// or all note names with explicit octaves (`{C3,Eb3,G3,Bb3,D4}`), without
/// sorting or deduplicating.
fn parse_explicit_voicing(name : String) -> Voicing? {
  let len = name.length()
  guard len >= 3 && name[0] == '{' && name[len - 1] == '}' else { return None }
  let entries : Array[String] = []
  let mut start = 1
  let end = len - 1
  for i in 1..<end {
    if name[i] == ',' {
      entries.push(name[start:i].to_owned())
      start = i + 1
    }
  }
  entries.push(name[start:end].to_owned())
  guard entries is [first, ..] && !first.is_empty() else { return None }
  let first_char = first[0]
  let notes : Array[@pitch.MidiNote] = []
  if first_char >= '0' && first_char <= '9' {
    for entry in entries {
      guard parse_explicit_midi_entry(entry) is Some(note) else { return None }
      notes.push(note)
    }
  } else if (first_char >= 'a' && first_char <= 'g') ||
    (first_char >= 'A' && first_char <= 'G') {
    for entry in entries {
      guard parse_explicit_note_entry(entry) is Some(note) else { return None }
      notes.push(note)
    }
  } else {
    return None
  }
  try Voicing(notes) catch {
    _ => None
  } noraise {
    voicing => Some(voicing)
  }
}

///|
/// Parse a chord atom into either a named chord (preserving harmonic identity)
/// or an explicit voicing (preserving exact authored pitches without inferring
/// a root). Validates that the realized voicing stays within MIDI 0–127.
pub fn parse_chord_atom(
  name : String,
  default_octave~ : Int32 = 4,
) -> ChordAtom? {
  if !name.is_empty() && name[0] == '{' {
    return parse_explicit_voicing(name).map(voicing => Explicit(voicing))
  }
  guard parse_named_chord(name, default_octave) is Some((chord, root)) else {
    return None
  }
  let atom = Named(chord~, root~)
  ignore(atom.voicing() catch { _ => return None })
  Some(atom)
}

///|
/// Parse a named chord or a brace-delimited explicit pitch set (numeric MIDI
/// or note names with explicit octaves).
///
/// Named chord format: `<root><accidental?><quality?><modifier*><octave?></bass?>`.
/// Explicit format: `{n,n,...}` or `{C3,Eb3,...}` with strictly ascending MIDI
/// pitches 0–127.
/// Returns `None` if either form is malformed or unsupported, or if a named
/// chord's pitches leave MIDI 0 to 127.
pub fn parse_chord(name : String) -> Array[Int32]? {
  parse_chord_with_default_octave(name, 4)
}

///|
fn parse_chord_with_default_octave(
  name : String,
  default_octave : Int32,
) -> Array[Int32]? {
  guard parse_chord_atom(name, default_octave~) is Some(atom) else {
    return None
  }
  let voicing = atom.voicing() catch { _ => return None }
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
