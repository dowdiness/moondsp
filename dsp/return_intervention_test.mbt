///|
fn first_stereo_change(a : @dsp.StereoBuffer, b : @dsp.StereoBuffer) -> Int32 {
  for n in 0..<a.length() {
    if !exact_return(a.left()[n], b.left()[n]) ||
      !exact_return(a.right()[n], b.right()[n]) {
      return n
    }
  }
  -1
}

///|
/// Replay the original rate sequence with the edited send. The shadow
/// hears the changed effects but cannot change the timing of its strikes.
/// A difference against it isolates the second trip around the loop.
fn fixed_return_timing(
  song : ReplyScore,
  edit : ReturnPlan,
  original : ReturnLog,
) -> ReturnLog raise {
  let frames = original.rate.length()
  let shadow = Return64(song, edit)
  let output = @dsp.StereoBuffer::filled(frames)
  let frozen = ReturnLog(frames)
  let trace = Some(frozen)
  for i = 0; i < frames; i = i + 48 {
    shadow.clock.rate = original.rate[i]
    shadow.block(output, i, (i + 48).min(frames), trace)
  }
  assert_eq(first_stereo_change(original.dry, frozen.dry), -1)
  assert_eq(original.cell, frozen.cell)
  frozen
}

///|
fn send_intervention() -> Array[Int32] raise {
  let song = reply_pattern()
  let plan = ReturnPlan()
  let edit = { ..plan, change_at: 96019, }
  let frames = 120000
  let original = render_return(song, plan, frames).log
  let played = render_return(song, edit, frames).log
  let frozen = fixed_return_timing(song, edit, original)
  let mut reading = -1
  for k in 0..<played.ticks {
    if original.rms[k] != played.rms[k] {
      reading = played.at[k]
      break
    }
  }
  let mut rate = -1
  let mut cell = -1
  for n in 0..<frames {
    if rate < 0 && original.rate[n] != played.rate[n] {
      rate = n
    }
    if played.cell[n] != original.cell[n] {
      cell = n
      break
    }
  }
  [
    edit.change_at,
    first_stereo_change(original.echo, played.echo),
    first_stereo_change(original.room, played.room),
    reading,
    rate,
    cell,
    first_stereo_change(frozen.dry, played.dry),
    first_stereo_change(frozen.room, played.room),
  ]
}

///|
test "changing one delay send returns through the clock and excites the room again" {
  assert_eq(send_intervention(), [
    96019, 105019, 106234, 105023, 108048, 112715, 112716, 113931,
  ])
}

///|
test "a 20 ms gain cut preserves measurement, beat recovery does not erase effects" {
  let score = reply_pattern()
  let plan = ReturnPlan(motion=Anchored)
  // Short version of the 4 s intervention for the unit suite.
  let cue = 500
  let changed = { ..plan, cut_ms: cue, }
  let plain = render_return(score, plan, 72000)
  let edited = render_return(score, changed, 72000)
  verify_return_clock(changed, edited.log)
  for n in 0..<(48 * cue) {
    assert_eq(plain.log.rate[n], edited.log.rate[n])
  }
  assert_not_eq(plain.log.rate[48 * cue], edited.log.rate[48 * cue])
  for k in (cue - 1)..<(cue + 19) {
    assert_eq(edited.log.drive[k], 0)
    assert_true(edited.log.rms[k] > 0)
  }
  assert_not_eq(edited.log.drive[cue + 19], 0)
  assert_not_eq(first_stereo_change(plain.log.dry, edited.log.dry), -1)
  for i in [47999, 71999] {
    assert_eq(plain.log.phase[i], (i + 1).to_double() * 8000.0)
    assert_eq(edited.log.phase[i], plain.log.phase[i])
    assert_not_eq(edited.log.room.left()[i], plain.log.room.left()[i])
  }
}
