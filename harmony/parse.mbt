///|
/// Universal standard pitch-class and chord-symbol parsing.
///
/// Supports standard chord symbols (`C`, `Dm`, `Cm9`, `Abmaj7#11`, `G7b9#5`,
/// `Cm6add9`, `Cmaj7no5`, `Fmaj7/C`, `Cø7`, etc.) using `#` and `b` accidentals
/// exclusively. Mini-notation dialect rules (brace voicings `{...}` and
/// embedded trailing octaves such as `Cm93/G`) live in `mini/`.

///|
/// Why a chord symbol could not be parsed or validated.
#derive(Eq, Debug)
pub(all) suberror ChordParseError {
  InvalidHarmony(InvalidChord)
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
    InvalidSyntax(message) => logger.write_string(message)
  }
}

///|
/// Parse `<letter><accidental?>` (`#`, `##`, `b`, `bb`) in a single zero-copy
/// `StringView` match, rejecting mixed (`#b`) or triple (`###`) accidentals.
fn parse_root_prefix(text : StringView) -> (Int32, StringView)? {
  let (base, rest) = match text {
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
/// Parse a pitch-class spelling (`<letter><accidental?>`) with no octave, such
/// as `"C"`, `"F#"`, `"Bb"`, or `"Ebb"`.
pub fn PitchClass::parse(text : StringView) -> PitchClass? {
  match parse_root_prefix(text) {
    Some((semitone, "")) => Some(PitchClass(semitone))
    _ => None
  }
}

///|
/// Split a chord symbol into its body and optional `/<bass>` pitch class using
/// a single zero-allocation scan.
fn split_slash_bass(
  symbol : StringView,
) -> (StringView, PitchClass?) raise ChordParseError {
  match symbol.find("/") {
    None => (symbol, None)
    Some(slash_index) => {
      let body = symbol[:slash_index]
      let bass_text = symbol[slash_index + 1:]
      guard bass_text.find("/") is None else {
        raise InvalidSyntax("multiple '/' in chord '\{symbol}'")
      }
      guard PitchClass::parse(bass_text) is Some(bass) else {
        raise InvalidSyntax("invalid slash bass '\{bass_text}'")
      }
      (body, Some(bass))
    }
  }
}

///|
/// Match the longest standard chord quality prefix.
/// `lexmatch ... with longest` guarantees ordering safety between overlapping
/// tokens such as `"m"` vs `"mMaj9"`, `"maj7"` vs `"m"`, or `"7"` vs `"7sus4"`.
fn parse_chord_quality(
  text : StringView,
) -> (ChordQuality, Array[ChordModifier], StringView) {
  lexmatch text with longest {
    (re"^(mMaj9|mM9)", after=rest) => (MinorMajor9, [], rest)
    (re"^(mMaj7|mM7)", after=rest) => (MinorMajor7, [], rest)
    (re"^7sus4", after=rest) => (Dominant7Sus4, [], rest)
    (re"^(maj13|M13)", after=rest) => (Major13, [], rest)
    (re"^(maj11|M11)", after=rest) => (Major11, [], rest)
    (re"^(min13|m13)", after=rest) => (Minor13, [], rest)
    (re"^(min11|m11)", after=rest) => (Minor11, [], rest)
    (re"^(maj9|M9)", after=rest) => (Major9, [], rest)
    (re"^(maj7|M7)", after=rest) => (Major7, [], rest)
    (re"^(min9|m9)", after=rest) => (Minor9, [], rest)
    (re"^(min7|m7)", after=rest) => (Minor7, [], rest)
    (re"^dim7", after=rest) => (Diminished7, [], rest)
    (re"^(aug7|\+7)", after=rest) => (Dominant7, [Alter(Sharp5)], rest)
    (re"^sus4", after=rest) => (Sus4, [], rest)
    (re"^sus2", after=rest) => (Sus2, [], rest)
    (re"^dim", after=rest) => (Diminished, [], rest)
    (re"^(aug|\+)", after=rest) => (Augmented, [], rest)
    (re"^m6", after=rest) => (Minor6, [], rest)
    (re"^(min|m)", after=rest) => (Minor, [], rest)
    (re"^(ø7|ø)", after=rest) => (Minor7, [Alter(Flat5)], rest)
    (re"^13", after=rest) => (Dominant13, [], rest)
    (re"^11", after=rest) => (Dominant11, [], rest)
    (re"^7", after=rest) => (Dominant7, [], rest)
    (re"^9", after=rest) => (Dominant9, [], rest)
    (re"^6", after=rest) => (Major6, [], rest)
    _ => (Major, [], text)
  }
}

///|
/// Parse zero or more trailing chord modifiers (`add9`, `#11`, `b5`, `no3`).
fn parse_chord_modifiers(
  text : StringView,
  initial : Array[ChordModifier],
) -> Array[ChordModifier] raise ChordParseError {
  let modifiers = initial
  let mut rest = text
  while !rest.is_empty() {
    lexmatch rest with longest {
      (re"^add13", after=tail) => {
        modifiers.push(Add(Add13))
        rest = tail
      }
      (re"^add11", after=tail) => {
        modifiers.push(Add(Add11))
        rest = tail
      }
      (re"^add9", after=tail) => {
        modifiers.push(Add(Add9))
        rest = tail
      }
      (re"^add4", after=tail) => {
        modifiers.push(Add(Add4))
        rest = tail
      }
      (re"^add2", after=tail) => {
        modifiers.push(Add(Add2))
        rest = tail
      }
      (re"^#11", after=tail) => {
        modifiers.push(Alter(Sharp11))
        rest = tail
      }
      (re"^b13", after=tail) => {
        modifiers.push(Alter(Flat13))
        rest = tail
      }
      (re"^no5", after=tail) => {
        modifiers.push(Omit(No5))
        rest = tail
      }
      (re"^no3", after=tail) => {
        modifiers.push(Omit(No3))
        rest = tail
      }
      (re"^b5", after=tail) => {
        modifiers.push(Alter(Flat5))
        rest = tail
      }
      (re"^#5", after=tail) => {
        modifiers.push(Alter(Sharp5))
        rest = tail
      }
      (re"^b9", after=tail) => {
        modifiers.push(Alter(Flat9))
        rest = tail
      }
      (re"^#9", after=tail) => {
        modifiers.push(Alter(Sharp9))
        rest = tail
      }
      _ => raise InvalidSyntax("unrecognized chord suffix '\{rest}'")
    }
  }
  modifiers
}

///|
/// Parse a universal standard chord symbol (e.g. `"Cmaj7"`, `"Dm7b5/C"`,
/// `"G7b9#5"`, `"Cm6add9"`). Rejects octave suffixes and brace voicings.
pub fn Chord::parse(symbol : StringView) -> Chord raise ChordParseError {
  let (body, bass) = split_slash_bass(symbol)
  guard parse_root_prefix(body) is Some((root_semitone, after_root)) else {
    raise InvalidSyntax("invalid chord root in '\{symbol}'")
  }
  let (quality, implied_modifiers, after_quality) = parse_chord_quality(
    after_root,
  )
  let modifiers = parse_chord_modifiers(after_quality, implied_modifiers)
  Chord(PitchClass(root_semitone), quality, modifiers~, bass?) catch {
    err => raise InvalidHarmony(err)
  }
}
