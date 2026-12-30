///|
/// Parse a MIDI note written either as an unsigned integer (`"0"`..`"127"`,
/// per MIDI 1.0 where Middle C = 60, accepting leading zeros such as `"00"` or
/// `"012"`) or in Scientific Pitch Notation (`C4 = 60`, `C-1 = 0`, `G9 = 127`,
/// `Cb4 = 59`, `B#4 = 72`).
///
/// When a note name omits its octave (e.g. `"C"`, `"Eb"`), `default_octave` is
/// used if supplied; otherwise an explicit octave is required.
/// Rejects signed bare numbers (`"+60"`, `"-1"`), mixed accidentals (`#b`),
/// triple accidentals (`###`), and pitches outside MIDI `0..127`.
pub fn MidiNote::parse(text : StringView, default_octave? : Int32) -> MidiNote? {
  guard !text.is_empty() else { return None }
  match text {
    ['0'..<='9', ..] => parse_midi_number(text)
    ['a'..<='g' | 'A'..<='G', ..] =>
      parse_scientific_pitch(text, default_octave?)
    _ => None
  }
}

///|
/// Parse an unsigned decimal MIDI integer in `0..127`.
fn parse_midi_number(text : StringView) -> MidiNote? {
  let mut value = 0
  for ch in text {
    guard ch is ('0'..<='9') else { return None }
    if value > 127 {
      return None
    }
    value = value * 10 + (ch.to_int() - '0'.to_int())
  }
  try MidiNote(value) catch {
    _ => None
  } noraise {
    note => Some(note)
  }
}

///|
/// Parse a natural letter (`A`–`G`, case-insensitive) into its C-based semitone
/// offset (`C=0, D=2, E=4, F=5, G=7, A=9, B=11`) and the remaining suffix.
fn parse_note_letter(text : StringView) -> (Int32, StringView)? {
  match text {
    ['c' | 'C', .. rest] => Some((0, rest))
    ['d' | 'D', .. rest] => Some((2, rest))
    ['e' | 'E', .. rest] => Some((4, rest))
    ['f' | 'F', .. rest] => Some((5, rest))
    ['g' | 'G', .. rest] => Some((7, rest))
    ['a' | 'A', .. rest] => Some((9, rest))
    ['b' | 'B', .. rest] => Some((11, rest))
    _ => None
  }
}

///|
/// Parse an optional accidental (`#`, `##`, `b`, `bb`).
/// Rejects mixed (`#b`, `b#`) and triple (`###`, `bbb`) accidentals.
fn parse_accidental(text : StringView) -> (Int32, StringView)? {
  match text {
    ['#', '#', '#' | 'b', ..]
    | ['b', 'b', 'b' | '#', ..]
    | ['#', 'b', ..]
    | ['b', '#', ..] => None
    ['#', '#', .. rest] => Some((2, rest))
    ['#', .. rest] => Some((1, rest))
    ['b', 'b', .. rest] => Some((-2, rest))
    ['b', .. rest] => Some((-1, rest))
    _ => Some((0, text))
  }
}

///|
/// Parse an explicit Scientific Pitch Notation octave: `"-1"` (for `C-1` = 0)
/// or a single digit `"0"`..`"9"`.
fn parse_scientific_octave(text : StringView) -> Int32? {
  match text {
    "-1" => Some(-1)
    ['0'..<='9' as digit] => Some(digit.to_int() - '0'.to_int())
    _ => None
  }
}

///|
/// Parse `<letter><accidental?><octave?>` in Scientific Pitch Notation
/// (`C4 = 60`). Accidentals shift relative to the written letter, so `Cb4` is
/// MIDI 59 (`B3`) and `B#4` is MIDI 72 (`C5`).
fn parse_scientific_pitch(
  text : StringView,
  default_octave? : Int32,
) -> MidiNote? {
  guard parse_note_letter(text) is Some((letter_semitone, after_letter)) else {
    return None
  }
  guard parse_accidental(after_letter) is Some((accidental_offset, octave_text)) else {
    return None
  }
  let octave = if octave_text.is_empty() {
    guard default_octave is Some(fallback) else { return None }
    fallback
  } else {
    guard parse_scientific_octave(octave_text) is Some(explicit) else {
      return None
    }
    explicit
  }
  guard octave >= -1 && octave <= 9 else { return None }
  let midi_number = (octave + 1) * 12 + letter_semitone + accidental_offset
  try MidiNote(midi_number) catch {
    _ => None
  } noraise {
    note => Some(note)
  }
}

///|
/// Parse one unmodified note name (default octave 4, e.g. `"Bb"`, `"A4"`,
/// `"C-1"`) or fractional MIDI number (e.g. `"60.5"`) as a sample's recorded
/// root pitch in `[0.0, 127.0]`. Leading and trailing ASCII whitespace is
/// ignored.
pub fn RootPitch::parse(text : StringView) -> RootPitch? {
  let trimmed = trim_ascii_whitespace(text)
  guard !trimmed.is_empty() else { return None }
  match trimmed {
    ['0'..<='9' | '.', ..] => {
      guard parse_unsigned_decimal(trimmed) is Some(midi) else { return None }
      try RootPitch(midi) catch {
        _ => None
      } noraise {
        root => Some(root)
      }
    }
    ['a'..<='g' | 'A'..<='G', ..] =>
      match parse_scientific_pitch(trimmed, default_octave=4) {
        Some(note) => Some(RootPitch::assume_valid(note.number.to_double()))
        None => None
      }
    _ => None
  }
}

///|
fn trim_ascii_whitespace(text : StringView) -> StringView {
  let mut s = text
  while s is [' ' | '\t' | '\r' | '\n', .. rest] {
    s = rest
  }
  while s is [.. rest, ' ' | '\t' | '\r' | '\n'] {
    s = rest
  }
  s
}

///|
/// Parse an unsigned decimal number (digits with an optional single `.`,
/// at least one digit total) for MIDI root pitches.
fn parse_unsigned_decimal(text : StringView) -> Double? {
  let mut int_part = 0.0
  let mut frac_part = 0.0
  let mut frac_scale = 0.1
  let mut seen_dot = false
  let mut digits = 0
  for ch in text {
    if ch is ('0'..<='9') {
      digits += 1
      let d = (ch.to_int() - '0'.to_int()).to_double()
      if seen_dot {
        frac_part += d * frac_scale
        frac_scale *= 0.1
      } else {
        int_part = int_part * 10.0 + d
        if int_part > 128.0 {
          return None
        }
      }
    } else if ch == '.' && !seen_dot {
      seen_dot = true
    } else {
      return None
    }
  }
  guard digits > 0 else { return None }
  Some(int_part + frac_part)
}
