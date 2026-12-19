///|
priv struct DuetTake {
  player : Duet
  out : FixedArray[Float]
  log : DuetLog
}

///|
fn play_duet(
  links : DuetLinks,
  edit~ : Bool,
  frames~ : Int32 = DRUM_FRAMES,
  sizes~ : Array[Int32] = [31, 0, 512, 79, 1, 131],
  reset_at~ : Int32 = -1,
  reverse~ : Bool = false,
  mute_a~ : Bool = false,
) -> DuetTake raise {
  guard sizes.all(n => n >= 0) && sizes.any(n => n > 0) else {
    fail("invalid duet blocks")
  }
  let player = Duet(links, edit~, reverse~, mute_a~)
  let log = DuetLog(frames)
  let trace = Some(log)
  let out = FixedArray::make(frames, @float.not_a_number)
  let mut start = 0
  for i = 0; start < frames; i = (i + 1) % sizes.length() {
    let end = (start + sizes[i]).min(frames)
    player.block(out, start, end, trace, reset_at~)
    start = end
  }
  { player, out, log, }
}

///|
/// All changing state, including an unfinished control interval and the
/// remaining envelopes. Build this snapshot outside the measured path.
fn duet_state(d : Duet) -> Array[Double] {
  let state = [
    d.drum.tone.modulator.phase(),
    d.drum.tone.carrier.phase(),
    d.low.osc.phase(),
    d.mid.osc.phase(),
    d.high.osc.phase(),
  ]
  for
    env in [
      d.drum.volume,
      d.drum.drop,
      d.drum.index,
      d.low.amp,
      d.mid.amp,
      d.high.amp,
    ] {
    state.push(env.level.to_double())
    state.push(env.left.to_double())
  }
  for part in [d.a, d.b] {
    let m = part.meter
    for
      value in [
        part.phase,
        part.rate,
        part.steps.to_double(),
        part.rms,
        part.hz,
        m.power,
        m.difference,
        m.previous,
        m.remainder.to_double(),
      ] {
      state.push(value)
    }
  }
  state
}

///|
/// Check in frame order so a shifted strike cannot obscure an earlier
/// rate, detector or dry-sample error.
fn check_duet_frame(
  x : DuetTrack,
  y : DuetTrack,
  n : Int32,
  offset : Int32,
  context : String,
  voice : String,
) -> Unit raise {
  let i = offset + n
  guard x.rate[n].is_finite() &&
    x.rate[n] >= 2 &&
    x.rate[n] <= 24 &&
    x.rate[n] == y.rate[i] &&
    x.phase[n].is_finite() &&
    x.phase[n] == y.phase[i] else {
    fail(
      "\{context} \{voice} frame \{i} rate/phase: expected \{x.rate[n]}/\{x.phase[n]}, got \{y.rate[i]}/\{y.phase[i]}",
    )
  }
  guard x.cell[n] == y.cell[i] &&
    x.velocity[n].is_finite() &&
    x.velocity[n].reinterpret_as_uint() == y.velocity[i].reinterpret_as_uint() else {
    fail(
      "\{context} \{voice} frame \{i} cell/velocity: expected \{x.cell[n]}/\{x.velocity[n]}, got \{y.cell[i]}/\{y.velocity[i]}",
    )
  }
  if !x.dry[n].is_finite() ||
    x.dry[n].reinterpret_as_uint() != y.dry[i].reinterpret_as_uint() {
    check_clock_audio(
      x.dry[:],
      y.dry[offset:],
      "\{context} \{voice} dry, origin \{offset}",
    )
  }
  if n % 48 == 47 {
    let j = n / 48
    let k = offset / 48 + j
    guard y.ticks > k &&
      x.at[j] + offset == y.at[k] &&
      x.rms[j].is_finite() &&
      x.hz[j].is_finite() &&
      x.rms[j] == y.rms[k] &&
      x.hz[j] == y.hz[k] else {
      fail(
        "\{context} \{voice} frame/RMS/Hz: expected \{x.at[j] + offset}/\{x.rms[j]}/\{x.hz[j]}, got \{y.at[k]}/\{y.rms[k]}/\{y.hz[k]}",
      )
    }
  }
}

///|
fn check_duet(
  expected : DuetLog,
  take : DuetTake,
  context : String,
  offset~ : Int32 = 0,
  mute_a~ : Bool = false,
) -> Unit raise {
  let length = expected.a.dry.length()
  assert_eq(take.out.length(), offset + length)
  for n in 0..<length {
    check_duet_frame(expected.a, take.log.a, n, offset, context, "A")
    check_duet_frame(expected.b, take.log.b, n, offset, context, "B")
    let b = expected.b.dry[n]
    let sample = 0.70F * (if mute_a { b } else { expected.a.dry[n] + b })
    let actual = take.out[offset + n]
    guard sample.is_finite() &&
      sample.reinterpret_as_uint() == actual.reinterpret_as_uint() else {
      fail(
        "\{context} monitor frame \{n+offset}: expected \{sample}, got \{actual}",
      )
    }
  }
  assert_eq(take.log.a.ticks, offset / 48 + expected.a.ticks)
  assert_eq(take.log.b.ticks, offset / 48 + expected.b.ticks)
  // The recorder spans the reset. Its edit count and last edit frame
  // include the prefix, even when the suffix has not reached cell 16.
  let (edits, edit) = if offset == 0 {
    (expected.edits, expected.edit_at)
  } else {
    let prefix = duet_reference(take.player.links, take.player.edit, offset)
    let last = if expected.edits == 0 {
      prefix.edit_at
    } else {
      offset + expected.edit_at
    }
    (prefix.edits + expected.edits, last)
  }
  guard take.log.edits == edits && take.log.edit_at == edit else {
    fail(
      "\{context} edit count/frame: expected \{edits}/\{edit}, got \{take.log.edits}/\{take.log.edit_at}",
    )
  }
}

///|
test "two dry clocks agree with the score reader across partial blocks and reset" {
  let links = duet_links(BothWays, false)
  let frames = DRUM_FRAMES + 17
  let expected = duet_reference(links, true, frames)
  let single = play_duet(links, edit=true, frames~, sizes=[1])
  check_duet(expected, single, "single frames")
  let state = duet_state(single.player)
  assert_true(state.all(v => v.is_finite()))
  for
    sizes in [
      [64],
      [128],
      [480],
      [31, 512, 79, 0, 1, 131],
      [0, 47, 0, 1, 0, 1, 79],
    ] {
    let take = play_duet(links, edit=true, frames~, sizes~)
    check_duet(expected, take, "blocks \{repr(sizes)}")
    assert_eq(duet_state(take.player), state)
  }
  let reset = play_duet(
    links,
    edit=true,
    frames=frames + 317,
    sizes=[317, 0, 128, 31],
    reset_at=317,
  )
  check_duet(expected, reset, "reset during both tails", offset=317)
  assert_eq(duet_state(reset.player), state)
}

///|
test "reset restarts the score but keeps earlier edits on the absolute timeline" {
  let links = duet_links(BothWays, false)
  // Reset runs before the given frame. Only earlier edits survive in the log.
  for
    (origin, frames, count, last) in [
      (91954, 413, 0, -1),
      (91955, 413, 1, 91954),
      (100000, 413, 1, 91954),
      (100000, 121017, 2, 191954),
    ] {
    let expected = duet_reference(links, true, frames)
    let take = play_duet(
      links,
      edit=true,
      frames=origin + frames,
      reset_at=origin,
    )
    let fresh = play_duet(links, edit=true, frames~)
    check_clock_audio(fresh.out[:], take.out[origin:], "post-reset output")
    assert_eq(duet_state(take.player), duet_state(fresh.player))
    check_duet(
      expected,
      take,
      "reset at \{origin}, replay \{frames}",
      offset=origin,
    )
    assert_eq(take.log.edits, count)
    assert_eq(take.log.edit_at, last)
  }
}

///|
/// When no recorder is installed, inspect the state directly after a tick.
/// The rate used for this sample is the one held on entry.
fn check_live_part(
  track : DuetTrack,
  part : DuetPart,
  n : Int32,
  rate : Double,
  voice : String,
) -> Unit raise {
  guard rate == track.rate[n] &&
    part.phase == track.phase[n] &&
    part.cell == track.cell[n] &&
    part.velocity == track.velocity[n] &&
    part.dry.reinterpret_as_uint() == track.dry[n].reinterpret_as_uint() else {
    fail(
      "record off \{voice} frame \{n} rate/phase/cell/velocity/dry: expected \{track.rate[n]}/\{track.phase[n]}/\{track.cell[n]}/\{track.velocity[n]}/\{track.dry[n]}, got \{rate}/\{part.phase}/\{part.cell}/\{part.velocity}/\{part.dry}",
    )
  }
  if n % 48 == 47 {
    let j = n / 48
    guard track.rms[j] == part.rms && track.hz[j] == part.hz else {
      fail(
        "record off \{voice} frame \{n} RMS/Hz: expected \{track.rms[j]}/\{track.hz[j]}, got \{part.rms}/\{part.hz}",
      )
    }
  }
}

///|
test "reversing voices, muting the bass and recording preserve both dry paths" {
  let links = duet_links(BothWays, false)
  let frames = 121017
  let plain = play_duet(links, edit=true, frames~)
  let back = play_duet(links, edit=true, frames~, reverse=true)
  assert_true(back.player.reverse && !plain.player.reverse)
  check_duet(plain.log, back, "reverse")
  let solo = play_duet(links, edit=true, frames~, mute_a=true)
  check_duet(plain.log, solo, "B monitor", mute_a=true)
  check_clock_audio(plain.out[:], solo.out[:], "mute audible", first=1)
  let state = duet_state(plain.player)
  for take in [plain, back, solo] {
    assert_eq(duet_state(take.player), state)
    let live = Duet(
      links,
      edit=true,
      reverse=take.player.reverse,
      mute_a=take.player.mute_a,
    )
    let out = FixedArray::make(frames, @float.not_a_number)
    for n in 0..<frames {
      let left = live.a.rate
      let right = live.b.rate
      live.block(out, n, n + 1, None)
      check_live_part(take.log.a, live.a, n, left, "A")
      check_live_part(take.log.b, live.b, n, right, "B")
      guard live.changed == (take.log.edit_at == n) else {
        fail(
          "record off frame \{n} edit: expected \{take.log.edit_at}, got \{live.changed}",
        )
      }
    }
    check_clock_audio(take.out[:], out[:], "record off")
    assert_eq(duet_state(live), state)
  }
}

///|
fn DuetTrack::mean(self : DuetTrack) -> Double {
  let mut total = 0.0
  for rate in self.rate {
    total += rate
  }
  total / self.rate.length().to_double()
}

///|
/// Observation frame, applied rate, phase after update, score crossing,
/// actual strike and first signed waveform change are different questions.
fn duet_differences(x : DuetTrack, y : DuetTrack) -> Array[Int32] {
  let mut hz = -1
  let mut rms = -1
  let mut rate = -1
  let mut phase = -1
  let mut cell = -1
  let mut hit = -1
  let mut dry = -1
  for k in 0..<x.ticks {
    if hz < 0 && x.hz[k] != y.hz[k] {
      hz = x.at[k]
    }
    if rms < 0 && x.rms[k] != y.rms[k] {
      rms = x.at[k]
    }
  }
  for n in 0..<x.dry.length() {
    if rate < 0 && x.rate[n] != y.rate[n] {
      rate = n
    }
    if phase < 0 && x.phase[n] != y.phase[n] {
      phase = n
    }
    if cell < 0 && x.cell[n] != y.cell[n] {
      cell = n
    }
    if hit < 0 && x.velocity[n] != y.velocity[n] {
      hit = n
    }
    if dry < 0 &&
      x.dry[n].reinterpret_as_uint() != y.dry[n].reinterpret_as_uint() {
      dry = n
    }
  }
  [hz, rms, rate, phase, cell, hit, dry]
}

///|
fn checked_duet(
  links : DuetLinks,
  edit : Bool,
  label : String,
) -> DuetTake raise {
  let take = play_duet(links, edit~)
  check_duet(duet_reference(links, edit, DRUM_FRAMES), take, label)
  take
}

///|
fn DuetTrack::hits(self : DuetTrack) -> Array[(Int32, Int32)] {
  [
    for n, velocity in self.velocity if velocity > 0 => (self.cell[n], n)
  ]
}

///|
/// With a fixed score, any unmatched cells must be at the end of a take.
fn hit_shifts(x : DuetTrack, y : DuetTrack) -> (Int32, Int32, Int32) raise {
  let left = x.hits()
  let right = y.hits()
  let mut moved = 0
  let mut lo = 0
  let mut hi = 0
  for i in 0..<left.length().min(right.length()) {
    assert_eq(left[i].0, right[i].0)
    let delta = right[i].1 - left[i].1
    if delta != 0 {
      moved += 1
    }
    lo = lo.min(delta)
    hi = hi.max(delta)
  }
  (moved, lo, hi)
}

///|
/// Keep the return disconnected. Calibrate by the unedited B rate, then
/// compare the clock responses to the same change of timbre.
fn check_forward(
  links : DuetLinks,
  name : String,
  first : Array[Int32],
  shifts : (Int32, Int32, Int32),
) -> Double raise {
  let x = checked_duet(links, false, name).log
  let y = checked_duet(links, true, name).log
  assert_eq(y.edit_at, 96000)
  assert_eq(duet_differences(x.a, y.a), [96047, 96047, -1, -1, -1, -1, 96001])
  assert_eq(x.a.hits(), y.a.hits())
  assert_eq(duet_differences(x.b, y.b), first)
  assert_eq(hit_shifts(x.b, y.b), shifts)
  assert_eq(x.b.hits().length(), y.b.hits().length())
  x.b.mean()
}

///|
test "only the chosen forward path moves the metal strikes" {
  let open = check_forward(
    duet_links(Open, false),
    "open",
    [-1, -1, -1, -1, -1, -1, -1],
    (0, 0, 0),
  )
  assert_eq(open, 6.5)
  let bright = check_forward(
    duet_links(Bright, false),
    "brightness",
    [101327, 101327, 96048, 96048, 101279, 101279, 101280],
    (43, -1384, 0),
  )
  let level = check_forward(
    duet_links(ByRms, false),
    "level",
    [102815, 102815, 96048, 96048, 102770, 102770, 102771],
    (33, 0, 1),
  )
  assert_true((bright - level).abs() < 1.0e-9)
  let strong = check_forward(
    duet_links(Bright, true),
    "strong brightness",
    [97535, 97535, 96096, 96096, 97531, 97531, 97532],
    (45, -5132, 0),
  )
  let loud = check_forward(
    duet_links(ByRms, true),
    "strong level",
    [99695, 99695, 96048, 96048, 99649, 99649, 99650],
    (45, 0, 5),
  )
  assert_true((strong - loud).abs() < 1.0e-9)
}

///|
test "return shifts A after the B strike, even against offline mean-rate controls" {
  let links = duet_links(BothWays, false)
  let x = checked_duet(links, false, "two-way original").log
  let y = checked_duet(links, true, "two-way edit").log
  assert_eq(y.edit_at, 91954)
  assert_eq(duet_differences(x.a, y.a), [
    91967, 91967, 101184, 101184, 103676, 103676, 91955,
  ])
  assert_eq(duet_differences(x.b, y.b), [
    101183, 101183, 91968, 91968, 94184, 101182, 101183,
  ])
  assert_eq(x.a.cell[103804], 18)
  assert_eq(y.a.cell[103676], 18)
  assert_eq(x.b.cell[102596], 14)
  assert_eq(y.b.cell[101182], 14)
  assert_eq(hit_shifts(x.a, y.a), (50, -340, 25))
  assert_eq(hit_shifts(x.b, y.b), (43, -1820, 0))
  // Reject the pilot's sustained drive from the vanishing PM tail. This
  // check classifies the evidence offline. RMS is absent from the mapping.
  for log in [x, y] {
    let mut quiet = 0
    for i in 0..<log.a.ticks {
      if log.a.rms[i] < 0.001 && log.a.hz[i] > 0 {
        assert_true(log.a.hz[i] < links.knee_hz)
        quiet += 1
      }
    }
    assert_true(quiet > 0)
  }
  // Hold the very same two rates for both members of this edit contrast.
  let fixed = fixed_duet(y.a.mean(), y.b.mean())
  let plain = checked_duet(fixed, false, "mean original").log
  let match_edit = checked_duet(fixed, true, "mean edit").log
  assert_eq(duet_differences(plain.b, match_edit.b), [
    -1, -1, -1, -1, -1, -1, -1,
  ])
  assert_eq(plain.a.hits(), match_edit.a.hits())
  for (a, b, count) in [(match_edit.a, y.a, 62), (match_edit.b, y.b, 52)] {
    assert_true((a.mean() - b.mean()).abs() < 1.0e-9)
    assert_eq(a.hits().length(), count)
    assert_eq(b.hits().length(), count)
  }
  assert_eq(hit_shifts(match_edit.a, y.a), (61, -599, 100))
  assert_eq(hit_shifts(match_edit.b, y.b), (51, -1209, 288))
}

///|
test "strong coupling clips the early target and adds a final metal strike" {
  let links = duet_links(BothWays, true)
  let x = checked_duet(links, false, "strong original").log
  let y = checked_duet(links, true, "strong edit").log
  assert_eq(y.edit_at, 85864)
  assert_eq(duet_differences(x.a, y.a), [
    85871, 85871, 93648, 93648, 95902, 95902, 85865,
  ])
  assert_eq(duet_differences(x.b, y.b), [
    93647, 93647, 85968, 85968, 88231, 93607, 93608,
  ])
  assert_eq(hit_shifts(x.b, y.b), (45, -5531, 0))
  assert_eq(x.b.hits().length(), 54)
  assert_eq(y.b.hits().length(), 55)
  assert_eq(y.b.hits()[54], (82, 575587))
}
