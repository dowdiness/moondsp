// Experiment-only sensitivity knob for the RETURN 64 response clock.
// It scales the attack detector's two thresholds while keeping measured
// levels in physical units. No public API or production instrument changes.

///|
fn knob_pulses(t : ReturnLog) -> Array[Int32] {
  let out = []
  for k in 1..<t.ticks {
    if t.pulse[k] {
      out.push(k)
    }
  }
  out
}

///|
fn knob_hit_frames(t : ReturnLog) -> Map[Int32, Int32] {
  let hits : Map[Int32, Int32] = Map([])
  for n, cell in t.cell {
    if cell >= 0 && !hits.contains(cell) {
      hits[cell] = n
    }
  }
  hits
}

///|
/// Count occupied cells whose frame differs from a fixed-clock take, and
/// report the largest absolute displacement in frames. Rest cells are not
/// musical hits even though the clock still visits them.
fn knob_moved(
  score : ReplyScore,
  t : ReturnLog,
  fixed : ReturnLog,
) -> (Int32, Int32) {
  let want = knob_hit_frames(fixed)
  let got = knob_hit_frames(t)
  let mut moved = 0
  let mut max_shift = 0
  for cell, n in got {
    let i = cell % score.a.length()
    let occupied = score.a[i] != 0 || score.b[i] != 0
    if occupied && want.contains(cell) && want[cell] != n {
      let d = (n - want[cell]).abs()
      moved += 1
      if d > max_shift {
        max_shift = d
      }
    }
  }
  (moved, max_shift)
}

///|
fn knob_first_rate_change(
  a : ReturnLog,
  b : ReturnLog,
  start~ : Int32 = 0,
) -> Int32 {
  for n in start..<a.rate.length() {
    if a.rate[n] != b.rate[n] {
      return n
    }
  }
  -1
}

///|
fn knob_first_dry_change(
  a : ReturnLog,
  b : ReturnLog,
  start~ : Int32 = 0,
) -> Int32 {
  for n in start..<a.dry.left().length() {
    if !exact_return(a.dry.left()[n], b.dry.left()[n]) ||
      !exact_return(a.dry.right()[n], b.dry.right()[n]) {
      return n
    }
  }
  -1
}

///|
fn knob_last_dry_change(a : ReturnLog, b : ReturnLog) -> Int32 {
  let mut last = -1
  for n in 0..<a.dry.left().length() {
    if !exact_return(a.dry.left()[n], b.dry.left()[n]) ||
      !exact_return(a.dry.right()[n], b.dry.right()[n]) {
      last = n
    }
  }
  last
}

///|
fn knob_same_clock_and_dry(a : ReturnLog, b : ReturnLog) -> Bool {
  a.rate == b.rate &&
  a.cell == b.cell &&
  a.phase == b.phase &&
  knob_pulses(a) == knob_pulses(b) &&
  knob_first_dry_change(a, b) == -1
}

///|
test "sensitivity scales the rearm threshold as well as the fire threshold" {
  let d = AttackDetector(AttackRule(past=0, low=0.003, high=0.006, gap_ms=0))
  assert_false(d.read_with(0.0, 10.0))
  assert_true(d.read_with(0.001, 10.0))
  assert_false(d.read_with(0.001, 10.0))
  // 0.0005 lies between the scaled low 0.0003 and the original 0.003.
  // With both thresholds scaled it cannot rearm; removing low scaling
  // would rearm here and fire on the following read.
  assert_false(d.read_with(0.0005, 10.0))
  assert_false(d.read_with(0.001, 10.0))
}

///|
test "knob scale validation rejects thresholds that collapse after division" {
  let rule = AttackRule(
    past=1.5,
    low=0.003,
    high=0.0030000000000000005,
    gap_ms=50,
  )
  assert_true(valid_knob_scale(rule, 1.0))
  assert_false(valid_knob_scale(rule, 0.58))
}

///|
test "sensitivity knob selects distinct Hinge response plateaus" {
  let score = hinge_score()
  let base = hinge_return(20)
  let frames = 768000
  let fixed = render_return(score, { ..base, gain: 0, }, frames).log
  let stable = render_return(score, { ..base, sensitivity: 0.70, }, frames)
  assert_eq(knob_pulses(stable.log), [])
  assert_eq(knob_moved(score, stable.log, fixed), (0, 0))
  let light = render_return(score, { ..base, sensitivity: 0.90, }, frames)
  assert_eq(knob_pulses(light.log), [9191, 11191])
  assert_eq(knob_moved(score, light.log, fixed), (4, 3022))
  // Neighbouring values stay on the same plateau.
  let light_low = render_return(score, { ..base, sensitivity: 0.85, }, frames)
  let light_high = render_return(score, { ..base, sensitivity: 0.94, }, frames)
  assert_true(knob_same_clock_and_dry(light_low.log, light_high.log))
  assert_true(knob_same_clock_and_dry(light_low.log, light.log))
  let normal = render_return(score, { ..base, sensitivity: 1.0, }, frames)
  assert_eq(knob_pulses(normal.log), [
    191, 4191, 8191, 9191, 10191, 11191, 12191,
  ])
  assert_eq(knob_moved(score, normal.log, fixed), (14, 3022))
  let busy_plan = { ..base, sensitivity: 1.03, }
  let busy = render_return(score, busy_plan, frames)
  assert_eq(knob_pulses(busy.log), [
    191, 4191, 8191, 9191, 10191, 11191, 12191, 14191,
  ])
  assert_eq(knob_moved(score, busy.log, fixed), (16, 3022))
  verify_return_clock(busy_plan, busy.log)
  verify_return_audio(score, busy_plan, busy.log, busy.out)
  let next_low = render_return(score, { ..base, sensitivity: 1.01, }, frames)
  let next_high = render_return(score, { ..base, sensitivity: 1.05, }, frames)
  assert_true(knob_same_clock_and_dry(next_low.log, next_high.log))
  let strong = render_return(score, { ..base, sensitivity: 1.19, }, frames)
  assert_eq(knob_pulses(strong.log).length(), 16)
  assert_eq(knob_moved(score, strong.log, fixed), (31, 3215))
  let strong_high = render_return(score, { ..base, sensitivity: 1.26, }, frames)
  assert_true(knob_same_clock_and_dry(strong.log, strong_high.log))
  // Feedback can reduce the pulse count as sensitivity increases.
  let over_low = render_return(score, { ..base, sensitivity: 1.32, }, frames)
  let over_high = render_return(score, { ..base, sensitivity: 1.33, }, frames)
  assert_eq(knob_pulses(over_low.log).length(), 21)
  assert_eq(knob_pulses(over_high.log).length(), 20)
  assert_eq(knob_moved(score, over_low.log, fixed), (41, 6224))
  assert_eq(knob_moved(score, over_high.log, fixed), (41, 6224))
  let dense = render_return(score, { ..base, sensitivity: 1.50, }, frames)
  assert_eq(knob_pulses(dense.log).length(), 24)
  assert_eq(knob_moved(score, dense.log, fixed), (47, 6224))
  // Away from the default, a one-frame send edit stays on the same plateau.
  let short_light = render_return(
    score,
    { ..hinge_return(19), sensitivity: 0.90, },
    frames,
  )
  assert_true(knob_same_clock_and_dry(short_light.log, light.log))
  let short_busy = render_return(
    score,
    { ..hinge_return(19), sensitivity: 1.03, },
    frames,
  )
  assert_true(knob_same_clock_and_dry(short_busy.log, busy.log))
  let short_normal = render_return(
    score,
    { ..hinge_return(19), sensitivity: 1.0, },
    frames,
  )
  assert_not_eq(knob_pulses(short_normal.log), knob_pulses(normal.log))
  assert_eq(knob_first_rate_change(short_normal.log, normal.log), 393216)
  assert_eq(knob_first_dry_change(short_normal.log, normal.log), 394541)
}

///|
test "sensitivity changes event admission while gain changes depth" {
  let frames = 768000
  let js = joinery_score()
  let jb = joinery_return()
  // Joinery's Tail feature ignores pulse events, so the detector threshold
  // does not move its clock or mix. Admission still changes in the log:
  // 0.5 gives no pulse and 10.0 gives one, with identical output.
  let ja = render_return(js, { ..jb, sensitivity: 0.5, }, frames)
  let jz = render_return(js, { ..jb, sensitivity: 10.0, }, frames)
  assert_eq(knob_pulses(ja.log), [])
  assert_eq(knob_pulses(jz.log), [28])
  assert_eq(ja.log.rate, jz.log.rate)
  assert_eq(ja.log.cell, jz.log.cell)
  assert_eq(ja.log.phase, jz.log.phase)
  assert_eq(knob_first_dry_change(ja.log, jz.log), -1)
  assert_eq(first_stereo_change(ja.out, jz.out), -1)
  let jfixed = render_return(js, { ..jb, gain: 0, }, frames).log
  let jgain = render_return(js, { ..jb, gain: 0.8, }, frames).log
  assert_eq(knob_moved(js, jfixed, jfixed), (0, 0))
  assert_eq(knob_moved(js, jgain, jfixed), (60, 2000))
  // Hinge with fixed detection still changes its bend depth with gain.
  let hs = hinge_score()
  let hb = hinge_return(20)
  let hfixed = render_return(hs, { ..hb, gain: 0, }, frames).log
  let hlow = render_return(hs, { ..hb, gain: 0.2, }, frames).log
  let hhigh = render_return(hs, { ..hb, gain: 0.8, }, frames).log
  assert_eq(knob_moved(hs, hlow, hfixed), (11, 548))
  assert_eq(knob_moved(hs, hhigh, hfixed), (14, 2759))
  // Cistern's attack clock also traverses a stable-to-busy staircase, at
  // a much lower calibration threshold than Hinge.
  let cs = cistern_score()
  let cb = cistern_return()
  let cfixed = render_return(cs, { ..cb, gain: 0, }, frames).log
  let cstable = render_return(cs, { ..cb, sensitivity: 0.05, }, frames)
  assert_eq(knob_pulses(cstable.log), [])
  assert_eq(knob_moved(cs, cstable.log, cfixed), (0, 0))
  let cmid_plan = { ..cb, sensitivity: 0.2, }
  let cmid = render_return(cs, cmid_plan, frames)
  assert_eq(knob_pulses(cmid.log).length(), 33)
  assert_eq(knob_moved(cs, cmid.log, cfixed), (21, 3000))
  verify_return_clock(cmid_plan, cmid.log)
  let cbusy = render_return(cs, cb, frames)
  assert_eq(knob_pulses(cbusy.log).length(), 92)
  assert_eq(knob_moved(cs, cbusy.log, cfixed), (23, 3000))
}

///|
test "live sensitivity knob enters and leaves the responding regime" {
  let score = hinge_score()
  let frames = 500000
  let base = hinge_return(20)
  let stable_plan = { ..base, sensitivity: 0.8, }
  let stable = render_return(score, stable_plan, frames)
  let live_plan = {
    ..base,
    sensitivity: 0.8,
    knob_ms: 8000,
    knob: 1.03,
    restore_ms: 10000,
  }
  let live = render_return(score, live_plan, frames)
  verify_return_clock(live_plan, live.log)
  verify_return_audio(score, live_plan, live.log, live.out)
  assert_eq(knob_pulses(live.log), [8191, 9191])
  assert_eq(knob_first_rate_change(live.log, stable.log), 393216)
  assert_eq(knob_first_dry_change(live.log, stable.log), 394541)
  assert_eq(knob_moved(score, live.log, stable.log), (4, 3022))
  assert_eq(live.log.cell[394540], 66)
  assert_eq(live.log.cell[398978], 67)
  assert_eq(live.log.cell[442540], 74)
  assert_eq(live.log.cell[446978], 75)
  // The dry path rejoins before restoration; restoration prevents later
  // responses. Effect tails still carry the earlier excitation.
  assert_eq(knob_last_dry_change(live.log, stable.log), 461199)
  assert_eq(knob_first_rate_change(live.log, stable.log, start=480000), -1)
  assert_eq(knob_first_dry_change(live.log, stable.log, start=480000), -1)
  assert_eq(live.log.phase[499999], stable.log.phase[499999])
  assert_not_eq(
    live.log.echo.left()[499999].reinterpret_as_uint(),
    stable.log.echo.left()[499999].reinterpret_as_uint(),
  )
  assert_not_eq(
    live.log.room.left()[499999].reinterpret_as_uint(),
    stable.log.room.left()[499999].reinterpret_as_uint(),
  )
}

///|
test "knob schedule is invariant across host blocks and passive monitoring" {
  let score = hinge_score()
  let base = hinge_return(20)
  // Boundary values are on actual pulses: tick 191 enters, tick 4191
  // must be excluded by [knob_ms, restore_ms).
  let plan = {
    ..base,
    sensitivity: 0.70,
    knob_ms: 191,
    knob: 1.03,
    restore_ms: 4191,
  }
  let frames = 230000
  let single = render_return(score, plan, frames, sizes=[1])
  verify_return_clock(plan, single.log)
  verify_return_audio(score, plan, single.log, single.out)
  let uneven = render_return(score, plan, frames, sizes=[
    64, 128, 480, 31, 512, 79, 1, 131,
  ])
  check_return_pair(single, uneven, "knob replay")
  let stable = render_return(score, { ..base, sensitivity: 0.70, }, frames).log
  assert_eq(knob_pulses(single.log), [191])
  assert_true(knob_first_rate_change(single.log, stable) > 0)
  let busy = render_return(score, { ..base, sensitivity: 1.03, }, frames).log
  assert_eq(knob_pulses(busy), [191, 4191])
  assert_eq(knob_first_rate_change(single.log, busy), 201216)
  let muted = render_return(score, plan, frames, sizes=[1], monitor=0)
  check_return_pair(single, muted, "knob monitor", monitor=0)
  // Explicitly bypass the recorder: output and clock state must not change.
  let player = Return64(score, plan)
  let out = @dsp.StereoBuffer::filled(frames, init=@float.not_a_number)
  player.block(out, 0, frames, None)
  for i in 0..<frames {
    guard exact_return(out.left()[i], single.out.left()[i]) &&
      exact_return(out.right()[i], single.out.right()[i]) else {
      fail("unrecorded knob take differs at frame \{i}")
    }
  }
  assert_eq(player.clock.history, single.player.clock.history)
  assert_eq(player.clock.detector.levels, single.player.clock.detector.levels)
  assert_eq(player.clock.rate, single.player.clock.rate)
  assert_eq(player.phase, single.player.phase)
  // A static sensitivity equals a rule with both thresholds divided once.
  let static_plan = { ..base, sensitivity: 1.25, }
  let scaled_plan = {
    ..base,
    rule: AttackRule(past=1.5, low=0.003 / 1.25, high=0.051 / 1.25, gap_ms=50),
  }
  let a = render_return(score, static_plan, 100000).log
  let b = render_return(score, scaled_plan, 100000).log
  assert_true(knob_same_clock_and_dry(a, b))
}
