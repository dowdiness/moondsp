///|
test "Rhythm satisfies cyclic rotation, inversion, and fail-closed validation" {
  let kick = @groove.Rhythm::euclid(pulses=5, steps=16)
  assert_eq(kick.steps(), 16)
  assert_eq(kick.pulses(), 5)
  assert_eq(Show::to_string(kick), "x...x..x..x..x..")

  assert_eq(kick.rotate(4).rotate(-4), kick)
  assert_eq(kick.rotate(16), kick)
  assert_eq(kick.invert().invert(), kick)
  assert_eq(kick.invert().pulses(), 11)

  let bad_pulses = try {
    let _ = @groove.Rhythm::euclid(pulses=20, steps=16)
    false
  } catch {
    @groove.InvalidPulses(pulses=20, steps=16) => true
    _ => false
  }
  assert_true(bad_pulses)

  let shaker = @groove.Rhythm::euclid(pulses=7, steps=12)
  let mismatched = try {
    let _ = kick.merge(shaker)
    false
  } catch {
    @groove.LengthMismatch(16, 12) => true
    _ => false
  }
  assert_true(mismatched)
}

///|
test "Pocket enforces causality at construction and StepFrame fails closed on negative delay" {
  let rejected_pocket = try {
    let _ = @groove.Pocket(
      offset=-@groove.Ms(15.0F),
      sway=@groove.Ms(10.0F),
      jitter=@groove.Ms(5.0F),
      lookahead=@groove.Ms(20.0F),
    )
    false
  } catch {
    @groove.InsufficientLookahead(_) => true
    _ => false
  }
  assert_true(rejected_pocket)

  let f0 : @groove.StepFrame = { step: 0, sample: 0L, sample_rate: 48000.0F, }
  let rejected_delay = try {
    let _ = f0.delay(-@groove.Ms(1.0F))
    false
  } catch {
    @groove.NegativeDelay(_) => true
    _ => false
  }
  assert_true(rejected_delay)

  let shaker_pocket = @groove.Pocket(
    offset=-@groove.Ms(5.0F),
    sway=@groove.Ms(7.0F),
    sway_steps=48,
    jitter=@groove.Ms(1.5F),
    lookahead=@groove.Ms(25.0F),
  )
  let snare_pocket = @groove.Pocket(
    offset=@groove.Ms(13.0F),
    sway=@groove.Ms(7.0F),
    sway_steps=48,
    lookahead=@groove.Ms(25.0F),
  )

  for step in -16..<96 {
    let frame : @groove.StepFrame = {
      step,
      sample: (step + 16).to_int64() * 6667L,
      sample_rate: 48000.0F,
    }
    let sh_at = shaker_pocket.schedule(frame, jitter=-1.0F)
    let sn_at = snare_pocket.schedule(frame, jitter=0.0F)
    assert_true(sh_at >= frame.sample)
    assert_true(sn_at > sh_at)
  }
}
