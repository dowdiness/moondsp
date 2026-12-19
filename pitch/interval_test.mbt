///|
test "MidiNote x Interval satisfies Z-torsor laws and bounds checking" {
  let d4 = @pitch.MidiNote(62)
  let a4 = @pitch.MidiNote(69)

  assert_eq(d4.octave(), 4)
  assert_eq(d4.transpose(Default::default()), d4)
  assert_eq(d4.measure_to(a4), @pitch.Interval::fifth())
  assert_eq(d4.transpose(d4.measure_to(a4)), a4)
  assert_eq(a4.measure_to(d4), -@pitch.Interval::fifth())

  let a = @pitch.Interval(7)
  let b = @pitch.Interval(-3)
  assert_eq(d4.transpose(a + b), d4.transpose(a).transpose(b))
  assert_eq(@pitch.Interval::octaves(2), @pitch.Interval(24))

  // Fail-closed on MIDI out-of-range transpose
  let oob = try {
    let _ = @pitch.MidiNote(120).transpose(@pitch.Interval::octaves(1))
    false
  } catch {
    @pitch.InvalidMidiNote(132) => true
    _ => false
  }
  assert_true(oob)
}
