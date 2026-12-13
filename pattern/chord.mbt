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
/// Accidentals use `#` and `b` exclusively, so root parsing, quality matching,
/// and modifier parsing run in a single deterministic pass without backtracking.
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
/// Why a chord atom could not be parsed or realized.
#derive(Eq, Debug)
pub(all) suberror ChordParseError {
  InvalidHarmony(@harmony.InvalidChord)
  InvalidVoicing
  InvalidSyntax(String)
}

///|
pub impl Show for ChordParseError with fn output(self, logger) {
  match self {
    InvalidHarmony(DuplicateModifier(_)) =>
      logger.write_string("duplicate chord modifier")
    InvalidHarmony(ConflictingModifier(_)) =>
      logger.write_string("conflicting chord modifier")
    InvalidHarmony(MissingOmittedTone(No3)) =>
      logger.write_string("cannot omit 3rd from a chord without a 3rd")
    InvalidHarmony(MissingOmittedTone(No5)) =>
      logger.write_string("cannot omit 5th from a chord without a 5th")
    InvalidHarmony(DuplicatePitchClass(_)) =>
      logger.write_string("chord tones collide on the same pitch class")
    InvalidVoicing =>
      logger.write_string(
        "chord voicing must be strictly ascending MIDI pitches in 0..127",
      )
    InvalidSyntax(msg) => logger.write_string(msg)
  }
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
/// Notation names for each base quality (and surface shorthands like `ø7` and
/// `aug7`), longest first for single-pass deterministic longest-prefix match.
let quality_names : Array[(String, ChordQuality, Array[ChordModifier])] = [
  ("mMaj9", MinorMajor9, []),
  ("mMaj7", MinorMajor7, []),
  ("7sus4", Dominant7Sus4, []),
  ("maj13", Major13, []),
  ("maj11", Major11, []),
  ("min13", Minor13, []),
  ("min11", Minor11, []),
  ("maj9", Major9, []),
  ("maj7", Major7, []),
  ("min9", Minor9, []),
  ("min7", Minor7, []),
  ("dim7", Diminished7, []),
  ("aug7", Dominant7, [Alter(Sharp5)]),
  ("sus4", Sus4, []),
  ("sus2", Sus2, []),
  ("mM9", MinorMajor9, []),
  ("mM7", MinorMajor7, []),
  ("M13", Major13, []),
  ("M11", Major11, []),
  ("m13", Minor13, []),
  ("m11", Minor11, []),
  ("dim", Diminished, []),
  ("aug", Augmented, []),
  ("min", Minor, []),
  ("M9", Major9, []),
  ("M7", Major7, []),
  ("m9", Minor9, []),
  ("m7", Minor7, []),
  ("m6", Minor6, []),
  ("+7", Dominant7, [Alter(Sharp5)]),
  ("ø7", Minor7, [Alter(Flat5)]),
  ("13", Dominant13, []),
  ("11", Dominant11, []),
  ("m", Minor, []),
  ("7", Dominant7, []),
  ("9", Dominant9, []),
  ("6", Major6, []),
  ("+", Augmented, []),
  ("ø", Minor7, [Alter(Flat5)]),
  ("", Major, []),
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
    '#' => Some(1)
    'b' => Some(-1)
    _ => None
  }
}

///|
/// Greedily parse `<root><accidental?>` (`#`, `##`, `b`, `bb`) in a single pass
/// and return the semitone offset from C together with the unconsumed suffix.
/// Rejects mixed accidentals like `C#b` or triple accidentals like `C###`.
fn parse_root_prefix(s : String) -> (Int32, String)? {
  guard s.length() >= 1 && parse_root_note(s[0]) is Some(root) else {
    return None
  }
  let mut pos = 1
  let mut accidental = 0
  let mut direction = 0
  while pos < s.length() && accidental_delta(s[pos]) is Some(delta) {
    if direction == 0 {
      direction = delta
    } else if delta != direction {
      return None
    }
    accidental += delta
    pos += 1
    if pos > 3 {
      return None
    }
  }
  Some((root + accidental, s[pos:].to_owned()))
}

///|
/// Parse a pitch class spelling (`<root><accidental?>`) with no octave, used
/// for slash chord basses such as `/G`, `/C#`, or `/Bb`.
fn parse_pitch_class(s : String) -> PitchClass? {
  match parse_root_prefix(s) {
    Some((semitone, "")) => Some(PitchClass(semitone))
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
/// Match the longest quality prefix in a single deterministic step.
fn match_quality_prefix(
  s : String,
) -> (ChordQuality, Array[ChordModifier], String) {
  for entry in quality_names {
    let (key, quality, implied_modifiers) = entry
    if s.has_prefix(key) {
      return (quality, implied_modifiers.copy(), s[key.length():].to_owned())
    }
  }
  (Major, [], s)
}

///|
/// Parse zero or more compositional modifiers followed by an optional octave.
fn parse_modifiers_and_octave(
  s : String,
  initial_modifiers : Array[ChordModifier],
  default_octave : Int32,
) -> (Array[ChordModifier], Int32) raise ChordParseError {
  let modifiers = initial_modifiers
  let mut rest = s
  while !rest.is_empty() {
    let mut matched : (Int32, ChordModifier)? = None
    for entry in modifier_names {
      let (key, modifier) = entry
      if rest.has_prefix(key) {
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
    Some(octave) => (modifiers, octave)
    None => raise InvalidSyntax("unrecognized chord suffix '\{rest}'")
  }
}

///|
/// Split a named chord into its chord body and optional slash bass (`/<bass>`).
fn split_slash_bass(
  name : String,
) -> (String, PitchClass?) raise ChordParseError {
  let mut slash_pos : Int32 = -1
  for i in 0..<name.length() {
    if name[i] == '/' {
      if slash_pos >= 0 {
        raise InvalidSyntax("multiple '/' in chord '\{name}'")
      }
      slash_pos = i
    }
  }
  if slash_pos < 0 {
    return (name, None)
  }
  let body = name[:slash_pos].to_owned()
  let bass_str = name[slash_pos + 1:].to_owned()
  match parse_pitch_class(bass_str) {
    Some(bass) => (body, Some(bass))
    None => raise InvalidSyntax("invalid slash bass '\{bass_str}'")
  }
}

///|
/// A named chord's validated harmonic identity and root MIDI pitch.
fn parse_named_chord(
  name : String,
  default_octave : Int32,
) -> (Chord, @pitch.MidiNote) raise ChordParseError {
  let (body, bass) = split_slash_bass(name)
  guard parse_root_prefix(body) is Some((root_semitone, tail)) else {
    raise InvalidSyntax("invalid chord root in '\{name}'")
  }
  let (quality, implied_modifiers, mod_tail) = match_quality_prefix(tail)
  let (modifiers, octave) = parse_modifiers_and_octave(
    mod_tail, implied_modifiers, default_octave,
  )
  let root = @pitch.MidiNote((octave + 1) * 12 + root_semitone) catch {
    _ => raise InvalidVoicing
  }
  let root_pc = PitchClass(root.number())
  let chord = match bass {
    Some(bass_pc) =>
      Chord::new(root_pc, quality, modifiers~, bass=bass_pc) catch {
        err => raise InvalidHarmony(err)
      }
    None =>
      Chord::new(root_pc, quality, modifiers~) catch {
        err => raise InvalidHarmony(err)
      }
  }
  (chord, root)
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
  guard parse_root_prefix(entry) is Some((semitone, tail)) && !tail.is_empty() else {
    return None
  }
  guard parse_octave(tail, 4, allow_negative=true) is Some(octave) else {
    return None
  }
  try @pitch.MidiNote((octave + 1) * 12 + semitone) catch {
    _ => None
  } noraise {
    note => Some(note)
  }
}

///|
/// Parse a brace-delimited set of either all MIDI integers (`{48,51,55,58,62}`)
/// or all note names with explicit octaves (`{C3,Eb3,G3,Bb3,D4}`), without
/// sorting or deduplicating.
fn parse_explicit_voicing(name : String) -> Voicing raise ChordParseError {
  let len = name.length()
  guard len >= 3 && name[0] == '{' && name[len - 1] == '}' else {
    raise InvalidSyntax("malformed explicit voicing '\{name}'")
  }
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
  guard entries is [first, ..] && !first.is_empty() else {
    raise InvalidSyntax("empty explicit voicing '\{name}'")
  }
  let first_char = first[0]
  let notes : Array[@pitch.MidiNote] = []
  if first_char >= '0' && first_char <= '9' {
    for entry in entries {
      guard parse_explicit_midi_entry(entry) is Some(note) else {
        raise InvalidSyntax("invalid MIDI pitch '\{entry}' in '\{name}'")
      }
      notes.push(note)
    }
  } else if (first_char >= 'a' && first_char <= 'g') ||
    (first_char >= 'A' && first_char <= 'G') {
    for entry in entries {
      guard parse_explicit_note_entry(entry) is Some(note) else {
        raise InvalidSyntax("invalid note name '\{entry}' in '\{name}'")
      }
      notes.push(note)
    }
  } else {
    raise InvalidSyntax("invalid voicing entry '\{first}' in '\{name}'")
  }
  Voicing(notes) catch {
    _ => raise InvalidVoicing
  }
}

///|
/// Parse a chord atom into either a named chord (preserving harmonic identity)
/// or an explicit voicing (preserving exact authored pitches without inferring
/// a root). Validates that the realized voicing stays within MIDI 0–127.
pub fn parse_chord_atom(
  name : String,
  default_octave~ : Int32 = 4,
) -> ChordAtom raise ChordParseError {
  if name.has_prefix("{") {
    return Explicit(parse_explicit_voicing(name))
  }
  let (chord, root) = parse_named_chord(name, default_octave)
  let atom = Named(chord~, root~)
  ignore(atom.voicing() catch { _ => raise InvalidVoicing })
  atom
}

///|
/// Parse a note name (e.g., "C4", "F#3", "Bb5", "Eb", "C-1") into a MIDI note
/// number in 0–127. The octave defaults to 4 (middle C) if not specified.
/// Returns `None` if the name cannot be parsed or leaves MIDI 0–127.
pub fn note_name_to_midi(name : String) -> Double? {
  guard parse_root_prefix(name) is Some((semitone, tail)) else { return None }
  guard parse_octave(tail, 4, allow_negative=true) is Some(octave) else {
    return None
  }
  let note = @pitch.MidiNote((octave + 1) * 12 + semitone) catch {
    _ => return None
  }
  Some(note.number().to_double())
}

///|
/// Parse a chord name with an explicit octave override, returning
/// the MIDI note numbers as `Double` for use in `ControlMap`.
///
/// Returns `None` if the chord name is unrecognized or invalid.
pub fn chord_notes(name : String, octave~ : Int32 = 4) -> Array[Double]? {
  let atom = parse_chord_atom(name, default_octave=octave) catch {
    _ => return None
  }
  let voicing = atom.voicing() catch { _ => return None }
  Some(voicing.pitches().map(pitch => pitch.number().to_double()))
}
