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
/// and modifier parsing run in a single deterministic pass over `StringView`
/// without backtracking or intermediate string allocations. Harmonic identity,
/// interval semantics, and voicing invariants live in `@harmony`; this file owns
/// only their textual notation.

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
  Named(chord~ : Chord, root~ : @pitch.MidiNote?)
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
  default_octave~ : Int32 = 4,
) -> Voicing raise @harmony.InvalidVoicing {
  match self {
    Named(chord~, root=Some(root)) => chord.voice(root)
    Named(chord~, root=None) => {
      let root = @pitch.MidiNote(
        (default_octave + 1) * 12 + chord.root.semitone(),
      ) catch {
        _ => raise @harmony.InvalidVoicing
      }
      chord.voice(root)
    }
    Explicit(voicing) => voicing
  }
}

///|
/// Parse `<root><accidental?>` (`#`, `##`, `b`, `bb`) in a single zero-copy
/// `StringView` match, rejecting mixed (`#b`) or triple (`###`) accidentals.
fn parse_root_prefix(s : StringView) -> (Int32, StringView)? {
  let (base, rest) = match s {
    ['c' | 'C', .. rest] => (0, rest)
    ['d' | 'D', .. rest] => (2, rest)
    ['e' | 'E', .. rest] => (4, rest)
    ['f' | 'F', .. rest] => (5, rest)
    ['g' | 'G', .. rest] => (7, rest)
    ['a' | 'A', .. rest] => (9, rest)
    ['b' | 'B', .. rest] => (11, rest)
    _ => return None
  }
  match rest {
    ['#', '#', '#' | 'b', ..]
    | ['b', 'b', 'b' | '#', ..]
    | ['#', 'b', ..]
    | ['b', '#', ..] => None
    ['#', '#', .. tail] => Some((base + 2, tail))
    ['#', .. tail] => Some((base + 1, tail))
    ['b', 'b', .. tail] => Some((base - 2, tail))
    ['b', .. tail] => Some((base - 1, tail))
    _ => Some((base, rest))
  }
}

///|
/// Parse a pitch class spelling (`<root><accidental?>`) with no octave, used
/// for slash chord basses such as `/G`, `/C#`, or `/Bb`.
pub fn parse_pitch_class(s : StringView) -> PitchClass? {
  match parse_root_prefix(s) {
    Some((semitone, "")) => Some(PitchClass(semitone))
    _ => None
  }
}

///|
/// Parse an explicit octave: `-1` (when negative octaves are allowed, since
/// MIDI 0 is `C-1`) or one digit (`0`–`9`), optionally zero-prefixed (`00`–`09`)
/// to distinguish `C07` from `C7`.
fn parse_explicit_octave(
  s : StringView,
  allow_negative~ : Bool = false,
) -> Int32? {
  match s {
    "-1" if allow_negative => Some(-1)
    ['0'..<='9' as c] | ['0', '0'..<='9' as c] =>
      Some(c.to_int() - '0'.to_int())
    _ => None
  }
}

///|
/// Match the longest quality prefix in a single zero-copy `StringView` pass.
fn match_quality_prefix(
  s : StringView,
) -> (ChordQuality, Array[ChordModifier], StringView) {
  match s {
    [.. "mMaj9", .. rest] | [.. "mM9", .. rest] => (MinorMajor9, [], rest)
    [.. "mMaj7", .. rest] | [.. "mM7", .. rest] => (MinorMajor7, [], rest)
    [.. "7sus4", .. rest] => (Dominant7Sus4, [], rest)
    [.. "maj13", .. rest] | [.. "M13", .. rest] => (Major13, [], rest)
    [.. "maj11", .. rest] | [.. "M11", .. rest] => (Major11, [], rest)
    [.. "min13", .. rest] | [.. "m13", .. rest] => (Minor13, [], rest)
    [.. "min11", .. rest] | [.. "m11", .. rest] => (Minor11, [], rest)
    [.. "maj9", .. rest] | [.. "M9", .. rest] => (Major9, [], rest)
    [.. "maj7", .. rest] | [.. "M7", .. rest] => (Major7, [], rest)
    [.. "min9", .. rest] | [.. "m9", .. rest] => (Minor9, [], rest)
    [.. "min7", .. rest] | [.. "m7", .. rest] => (Minor7, [], rest)
    [.. "dim7", .. rest] => (Diminished7, [], rest)
    [.. "aug7", .. rest] | [.. "+7", .. rest] =>
      (Dominant7, [Alter(Sharp5)], rest)
    [.. "sus4", .. rest] => (Sus4, [], rest)
    [.. "sus2", .. rest] => (Sus2, [], rest)
    [.. "dim", .. rest] => (Diminished, [], rest)
    [.. "aug", .. rest] | [.. "+", .. rest] => (Augmented, [], rest)
    [.. "m6", .. rest] => (Minor6, [], rest)
    [.. "min", .. rest] | [.. "m", .. rest] => (Minor, [], rest)
    [.. "ø7", .. rest] | [.. "ø", .. rest] => (Minor7, [Alter(Flat5)], rest)
    [.. "13", .. rest] => (Dominant13, [], rest)
    [.. "11", .. rest] => (Dominant11, [], rest)
    [.. "7", .. rest] => (Dominant7, [], rest)
    [.. "9", .. rest] => (Dominant9, [], rest)
    [.. "6", .. rest] => (Major6, [], rest)
    _ => (Major, [], s)
  }
}

///|
/// Parse zero or more compositional modifiers followed by an optional octave.
fn parse_modifiers_and_octave(
  s : StringView,
  initial_modifiers : Array[ChordModifier],
) -> (Array[ChordModifier], Int32?) raise ChordParseError {
  let modifiers = initial_modifiers
  let mut rest = s
  while !rest.is_empty() {
    match rest {
      [.. "add13", .. tail] => {
        modifiers.push(Add(Add13))
        rest = tail
      }
      [.. "add11", .. tail] => {
        modifiers.push(Add(Add11))
        rest = tail
      }
      [.. "add9", .. tail] => {
        modifiers.push(Add(Add9))
        rest = tail
      }
      [.. "add4", .. tail] => {
        modifiers.push(Add(Add4))
        rest = tail
      }
      [.. "add2", .. tail] => {
        modifiers.push(Add(Add2))
        rest = tail
      }
      [.. "#11", .. tail] => {
        modifiers.push(Alter(Sharp11))
        rest = tail
      }
      [.. "b13", .. tail] => {
        modifiers.push(Alter(Flat13))
        rest = tail
      }
      [.. "no5", .. tail] => {
        modifiers.push(Omit(No5))
        rest = tail
      }
      [.. "no3", .. tail] => {
        modifiers.push(Omit(No3))
        rest = tail
      }
      [.. "b5", .. tail] => {
        modifiers.push(Alter(Flat5))
        rest = tail
      }
      [.. "#5", .. tail] => {
        modifiers.push(Alter(Sharp5))
        rest = tail
      }
      [.. "b9", .. tail] => {
        modifiers.push(Alter(Flat9))
        rest = tail
      }
      [.. "#9", .. tail] => {
        modifiers.push(Alter(Sharp9))
        rest = tail
      }
      _ => break
    }
  }
  if rest.is_empty() {
    (modifiers, None)
  } else {
    match parse_explicit_octave(rest) {
      Some(octave) => (modifiers, Some(octave))
      None => raise InvalidSyntax("unrecognized chord suffix '\{rest}'")
    }
  }
}

///|
/// Split a named chord into its chord body and optional slash bass (`/<bass>`).
fn split_slash_bass(
  name : StringView,
) -> (StringView, PitchClass?) raise ChordParseError {
  match name.split("/").collect() {
    [body] => (body, None)
    [body, bass_str] =>
      match parse_pitch_class(bass_str) {
        Some(bass) => (body, Some(bass))
        None => raise InvalidSyntax("invalid slash bass '\{bass_str}'")
      }
    _ => raise InvalidSyntax("multiple '/' in chord '\{name}'")
  }
}

///|
/// A named chord's validated harmonic identity and root MIDI pitch.
fn parse_named_chord(
  name : StringView,
) -> (Chord, @pitch.MidiNote?) raise ChordParseError {
  let (body, bass) = split_slash_bass(name)
  guard parse_root_prefix(body) is Some((root_semitone, tail)) else {
    raise InvalidSyntax("invalid chord root in '\{name}'")
  }
  let (quality, implied_modifiers, mod_tail) = match_quality_prefix(tail)
  let (modifiers, octave) = parse_modifiers_and_octave(
    mod_tail, implied_modifiers,
  )
  let root : @pitch.MidiNote? = match octave {
    None => None
    Some(oct) =>
      Some(
        @pitch.MidiNote((oct + 1) * 12 + root_semitone) catch {
          _ => raise InvalidVoicing
        },
      )
  }
  let root_pc = PitchClass(root_semitone)
  let chord = Chord(root_pc, quality, modifiers~, bass?) catch {
    err => raise InvalidHarmony(err)
  }
  (chord, root)
}

///|
/// Parse an unsigned MIDI pitch integer inside a numeric explicit pitch set.
fn parse_explicit_midi_entry(entry : StringView) -> @pitch.MidiNote? {
  guard !entry.is_empty() else { return None }
  let mut pitch = 0
  for c in entry {
    guard c is ('0'..<='9') else { return None }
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

///|
/// Parse a spelled MIDI pitch with an explicit octave (e.g. `C3`, `Eb4`, `C-1`).
pub fn parse_midi_pitch(entry : StringView) -> @pitch.MidiNote? {
  parse_explicit_note_entry(entry)
}

///|
fn parse_explicit_note_entry(entry : StringView) -> @pitch.MidiNote? {
  guard parse_root_prefix(entry) is Some((semitone, tail)) && !tail.is_empty() else {
    return None
  }
  guard parse_explicit_octave(tail, allow_negative=true) is Some(octave) else {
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
fn parse_explicit_voicing(name : StringView) -> Voicing raise ChordParseError {
  guard name is ['{', .. inner, '}'] && !inner.is_empty() else {
    raise InvalidSyntax("malformed explicit voicing '\{name}'")
  }
  let entries = inner.split(",").collect()
  guard entries is [first, ..] && !first.is_empty() else {
    raise InvalidSyntax("empty explicit voicing '\{name}'")
  }
  let notes : Array[@pitch.MidiNote] = []
  match first {
    ['0'..<='9', ..] =>
      for entry in entries {
        guard parse_explicit_midi_entry(entry) is Some(note) else {
          raise InvalidSyntax("invalid MIDI pitch '\{entry}' in '\{name}'")
        }
        notes.push(note)
      }
    ['a'..<='g' | 'A'..<='G', ..] =>
      for entry in entries {
        guard parse_explicit_note_entry(entry) is Some(note) else {
          raise InvalidSyntax("invalid note name '\{entry}' in '\{name}'")
        }
        notes.push(note)
      }
    _ => raise InvalidSyntax("invalid voicing entry '\{first}' in '\{name}'")
  }
  Voicing(notes) catch {
    _ => raise InvalidVoicing
  }
}

///|
/// Parse a chord atom into either a named chord (preserving harmonic identity)
/// or an explicit voicing (preserving exact authored pitches without inferring
/// a root). Validates that the realized voicing stays within MIDI 0–127.
pub fn parse_chord_atom(name : String) -> ChordAtom raise ChordParseError {
  let view : StringView = name
  if view is ['{', ..] {
    return Explicit(parse_explicit_voicing(view))
  }
  let (chord, root) = parse_named_chord(view)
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
  let octave = if tail.is_empty() {
    4
  } else {
    guard parse_explicit_octave(tail, allow_negative=true) is Some(oct) else {
      return None
    }
    oct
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
  let atom = parse_chord_atom(name) catch { _ => return None }
  let voicing = atom.voicing(default_octave=octave) catch { _ => return None }
  Some(voicing.pitches().map(pitch => pitch.number().to_double()))
}
