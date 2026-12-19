///|
test "Interval forms an additive group over semitones" {
  let zero : @pitch.Interval = Default::default()
  let fifth = @pitch.Interval(7)
  let fourth = @pitch.Interval(5)
  let octave = @pitch.Interval::octaves(1)
  assert_true(zero.semitones() == 0)
  assert_true(fifth + fourth == octave)
  assert_true(octave - fifth == fourth)
  assert_true(fifth + -fifth == zero)
  assert_true((-fifth).abs() == fifth)
  assert_true(@pitch.Interval::octaves(-2).semitones() == -24)
}

///|
test "prop: MidiNote transpose and interval_to are exact inverses in 0..127" {
  @qc.quick_check_fn(
    (input : (Int32, Int32)) => {
      let a = @pitch.MidiNote::assume_valid((input.0 % 128).abs())
      let b = @pitch.MidiNote::assume_valid((input.1 % 128).abs())
      let diff = a.interval_to(b)
      let ok = try a.transpose(diff) catch {
        _ => false
      } noraise {
        reached => reached == b
      }
      let rev = b.interval_to(a)
      ok && rev == -diff
    },
    max_success=1000,
  )
}

///|
test "MidiNote::transpose rejects out-of-range targets" {
  let low = @pitch.MidiNote(0)
  let high = @pitch.MidiNote(127)
  let below : Result[@pitch.MidiNote, @pitch.InvalidMidiNote] = try
    low.transpose(@pitch.Interval(-1))
  catch {
    err => Err(err)
  } noraise {
    note => Ok(note)
  }
  let above : Result[@pitch.MidiNote, @pitch.InvalidMidiNote] = try
    high.transpose(@pitch.Interval(1))
  catch {
    err => Err(err)
  } noraise {
    note => Ok(note)
  }
  assert_true(below == Err(@pitch.InvalidMidiNote(-1)))
  assert_true(above == Err(@pitch.InvalidMidiNote(128)))
}
