///|
/// Mini-notation chord-step parsing.
///
/// Layered directly on `@harmony.Chord::parse` and `@pitch.MidiNote::parse`:
/// - Standard chord symbols: `C`, `Dm`, `Cm9`, `Abmaj7#11`, `Fmaj7/C`, `Cø7`.
/// - Brace-delimited explicit voicings: `{C3,Eb3,G3}`, `{48,51,55}`, or mixed
///   `MidiNote` entries (`{48,Eb3,G3}`), strictly ascending in `0..127`.

///|
/// Why a Mini chord step could not be parsed or realized.
priv suberror MiniChordParseError {
  Standard(@harmony.ChordParseError)
  InvalidVoicing
  InvalidSyntax(String)
}

///|
impl Show for MiniChordParseError with fn output(self, logger) {
  match self {
    Standard(err) => Show::output(err, logger)
    InvalidVoicing =>
      logger.write_string(
        "chord voicing must be strictly ascending MIDI pitches in 0..127",
      )
    InvalidSyntax(message) => logger.write_string(message)
  }
}

///|
/// Realize a parsed harmonic step as a concrete ascending MIDI voicing.
fn default_voicing(
  step : @harmony.HarmonicStep,
  default_octave~ : Int32 = 4,
) -> @harmony.Voicing raise @harmony.InvalidVoicing {
  match step {
    Named(chord) => {
      let root = chord.root.in_octave(default_octave) catch {
        _ => raise @harmony.InvalidVoicing
      }
      chord.voice(root)
    }
    Explicit(voicing) => voicing
  }
}

///|
/// Parse `{48,51,55}` or `{C3,Eb3,G3}` in a single zero-allocation comma scan.
/// Every entry is parsed with `@pitch.MidiNote::parse` (explicit octave or
/// unsigned MIDI integer) and validated as strictly ascending in `0..127`.
fn parse_explicit_voicing(
  text : StringView,
) -> @harmony.Voicing raise MiniChordParseError {
  guard text.length() >= 2 && text[0] == '{' && text[text.length() - 1] == '}' else {
    raise InvalidSyntax("unterminated explicit voicing '\{text}'")
  }
  let inner = text[1:text.length() - 1]
  guard !inner.is_empty() else {
    raise InvalidSyntax("empty explicit voicing '\{text}'")
  }
  let notes : Array[@pitch.MidiNote] = []
  let mut cursor = inner
  while true {
    let (entry, next_cursor) = match cursor.find(",") {
      Some(comma_idx) => (cursor[:comma_idx], Some(cursor[comma_idx + 1:]))
      None => (cursor, None)
    }
    guard !entry.is_empty() else {
      raise InvalidSyntax("empty entry in explicit voicing '\{text}'")
    }
    guard @pitch.MidiNote::parse(entry) is Some(note) else {
      raise InvalidSyntax("invalid pitch '\{entry}' in explicit voicing")
    }
    notes.push(note)
    match next_cursor {
      Some(rest) => cursor = rest
      None => break
    }
  }
  @harmony.Voicing(notes) catch {
    _ => raise InvalidVoicing
  }
}

///|
/// Parse a Mini chord step: either a brace-delimited explicit voicing
/// (`{C3,Eb3,G3}`, `{48,51,55}`) or a universal standard chord symbol.
fn parse_chord_step(
  text : StringView,
) -> @harmony.HarmonicStep raise MiniChordParseError {
  if text.has_prefix("{") || text.contains("}") {
    return Explicit(parse_explicit_voicing(text))
  }
  let chord = @harmony.Chord::parse(text) catch { err => raise Standard(err) }
  Named(chord)
}
