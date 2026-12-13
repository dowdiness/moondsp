///|
/// A number from `bits`: any `Int32`, or one within 4 of 0 or of 127.
fn candidate(bits : Int32) -> Int32 {
  let near = (bits / 3 % 9).abs() - 4
  match (bits % 3).abs() {
    0 => bits
    1 => near
    _ => 127 + near
  }
}

///|
/// Whether `number` is a MIDI note: accepted and read back as itself, or
/// rejected naming itself.
fn accepted(number : Int32) -> Bool? {
  try @pitch.MidiNote(number) catch {
    InvalidMidiNote(rejected) =>
      if rejected == number {
        Some(false)
      } else {
        None
      }
  } noraise {
    note => if note.number() == number { Some(true) } else { None }
  }
}

///|
test "prop: a MIDI note is exactly a number from 0 to 127" {
  @qc.quick_check_fn(
    (bits : Int32) => {
      let number = candidate(bits)
      accepted(number) == Some(0 <= number && number <= 127)
    },
    max_success=2000,
  )
}

///|
test "prop: MidiNote::assume_valid builds what MidiNote builds" {
  @qc.quick_check_fn(
    (bits : Int32) => {
      let number = candidate(bits)
      guard 0 <= number && number <= 127 else { return true }
      (try @pitch.MidiNote(number) catch {
        _ => None
      } noraise {
        note => Some(note)
      }) ==
      Some(@pitch.MidiNote::assume_valid(number))
    },
    max_success=2000,
  )
}

///|
test "prop: MIDI notes order and compare as their numbers" {
  @qc.quick_check_fn(
    (input : (Int32, Int32)) => {
      let a = (input.0 % 128).abs()
      let b = (input.1 % 128).abs()
      let x = @pitch.MidiNote::assume_valid(a)
      let y = @pitch.MidiNote::assume_valid(b)
      Compare::compare(x, y) == a.compare(b) && (x == y) == (a == b)
    },
    max_success=1000,
  )
}

///|
test "panic MidiNote::assume_valid aborts below 0" {
  ignore(@pitch.MidiNote::assume_valid(-1))
}

///|
test "panic MidiNote::assume_valid aborts above 127" {
  ignore(@pitch.MidiNote::assume_valid(128))
}
