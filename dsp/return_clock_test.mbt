// RETURN 64. One millisecond at one milli-cell/s advances the clock by
// one millionth of a cell. The sample loop accumulates integer units in
// Double (48,000,000 per cell) so a quarter can land exactly on a frame.

///|
priv enum ReturnTap {
  Disconnected
  Dry
  Echo
  Room
  Wet
  Mix
}

///|
priv enum ReturnFeature {
  Loudness
  Brightness
  Both
  Attack
  Spacing
  Blend
  Tail
}

///|
priv enum ReturnMotion {
  Free
  Legacy
  Corrected
  Anchored
  Paired
}

///|
priv struct ReturnPlan {
  tap : ReturnTap
  feature : ReturnFeature
  motion : ReturnMotion
  lag : Int32
  gain : Double
  base : Int32
  rule : AttackRule
  cut_ms : Int32
  send : Float
  change_at : Int32
  changed : Float
  restore_at : Int32
  sensitivity : Double
  knob_ms : Int32
  knob : Double
  restore_ms : Int32
}

///|
fn ReturnPlan::ReturnPlan(
  tap~ : ReturnTap = Mix,
  feature~ : ReturnFeature = Both,
  motion~ : ReturnMotion = Free,
  lag~ : Int32 = 63,
  gain~ : Double = 2.0,
) -> ReturnPlan {
  {
    tap,
    feature,
    motion,
    lag,
    gain,
    base: 8000,
    rule: relative_rise(),
    cut_ms: -1,
    send: 0.46,
    change_at: -1,
    changed: 0.83,
    restore_at: -1,
    sensitivity: 1.0,
    knob_ms: -1,
    knob: 1.0,
    restore_ms: -1,
  }
}

///|
priv struct ReturnClock {
  plan : ReturnPlan
  meter : StereoMeter
  detector : AttackDetector
  history : FixedArray[Double]
  mut ms : Int32
  mut rate : Int32
  mut offset : Int32
  mut level : Double
  mut colour : Double
  mut centre : Double
  mut smoothed : Double
  mut drive : Double
}

///|
fn valid_knob_scale(rule : AttackRule, scale : Double) -> Bool {
  let low = rule.low / scale
  let high = rule.high / scale
  scale.is_finite() &&
  scale > 0 &&
  low.is_finite() &&
  low > 0 &&
  high.is_finite() &&
  high > low
}

///|
fn ReturnClock::ReturnClock(plan : ReturnPlan) -> ReturnClock {
  guard plan.lag >= 0 &&
    plan.lag < 64 &&
    plan.gain.is_finite() &&
    plan.base >= 2000 &&
    plan.base <= 24000 &&
    plan.cut_ms >= -1 &&
    valid_knob_scale(plan.rule, plan.sensitivity) &&
    (plan.knob_ms < 0 || valid_knob_scale(plan.rule, plan.knob)) &&
    plan.knob_ms >= -1 &&
    (
      plan.restore_ms == -1 ||
      (plan.knob_ms >= 0 && plan.restore_ms > plan.knob_ms)
    ) else {
    abort("invalid clock setting")
  }
  {
    plan,
    meter: StereoMeter(48000),
    detector: AttackDetector(plan.rule),
    history: FixedArray::make(64, 0.0),
    ms: 0,
    rate: plan.base,
    offset: 0,
    level: 0,
    colour: 0,
    centre: 0,
    smoothed: 0,
    drive: 0,
  }
}

///|
fn ReturnClock::reset(c : ReturnClock) -> Unit {
  c.meter.reset()
  c.detector.reset()
  c.history.fill(0)
  c.ms = 0
  c.rate = c.plan.base
  c.offset = 0
  c.level = 0
  c.colour = 0
  c.centre = 0
  c.smoothed = 0
  c.drive = 0
}

///|
/// Saturation, DC correction and the beat constraint are distinct.
/// Reserve enough room to repay the *actual* offset on remaining ticks.
fn return_rate(
  motion : ReturnMotion,
  base : Int32,
  ms : Int32,
  offset : Int32,
  delta : Int32,
) -> Int32 {
  match motion {
    Free | Legacy => (base + delta).clamp(min=2000, max=24000)
    Corrected => (base + delta - offset / 215).clamp(min=2000, max=24000)
    Paired => {
      // Bend the first half of an eighth, then pay back that exact
      // displacement. Leave enough speed in both directions.
      let left = 250 - ms % 250
      if left > 125 {
        let cap = (base / 2).min(base - 2000).min(24000 - base)
        base + delta.clamp(min=-cap, max=cap)
      } else {
        base - offset / left
      }
    }
    Anchored => {
      let remaining = 500 - ms % 500
      let target = if remaining > 200 {
        base + delta
      } else {
        base - offset / remaining + (remaining - 1) * delta / 200
      }
      let budget = remaining * base - offset
      let low = (budget - (remaining - 1) * 24000).max(2000)
      let high = (budget - (remaining - 1) * 2000).min(24000)
      target.clamp(min=low, max=high)
    }
  }
}

///|
fn knob_sensitivity(p : ReturnPlan, ms : Int32) -> Double {
  if p.knob_ms >= 0 &&
    ms >= p.knob_ms &&
    (p.restore_ms < 0 || ms < p.restore_ms) {
    p.knob
  } else {
    p.sensitivity
  }
}

///|
/// Commit after the observation. An age of zero includes the current pulse.
/// The 20 ms intervention changes gain after the tap. It never gates audio,
/// the detector, history writes or the smoothing state.
fn ReturnClock::commit(c : ReturnClock, rms : Double, hz : Double) -> Bool {
  let p = c.plan
  let sensitivity = knob_sensitivity(p, c.ms)
  let pulse = c.detector.read_with(rms, sensitivity)
  let amp = rms / (0.13 + rms)
  let power = c.meter.power
  let bright = (hz - 270.0) / (hz + 270.0) * power / (power + 0.00035)
  let a = amp - c.level
  let b = bright - c.colour
  c.level += a / 420.0
  c.colour += b / 420.0
  let age = c.detector.age_ms
  let gap = c.detector.interval_ms
  let strike = if age >= 0 && age < 42 { 1.0 } else { 0.0 }
  let value = match p.feature {
    Loudness => a
    Brightness => b
    Both => a + b
    Attack => strike
    Spacing => if gap > 0 { (250.0 - gap.to_double()) / 250.0 } else { 0.0 }
    Blend => 0.5 * (a + b) + 0.6 * strike
    Tail => power / (power + 0.00035)
  }
  let i = c.ms % 64
  c.history[i] = value
  let heard = c.history[(i + 64 - p.lag) % 64]
  c.ms += 1
  let cut = p.cut_ms >= 0 && c.ms >= p.cut_ms && c.ms - p.cut_ms < 20
  c.drive = if cut { 0.0 } else { @math.tanh(p.gain * heard) }
  let change = match p.motion {
    Legacy => {
      let residual = c.drive - c.centre
      c.centre += residual / 215.0
      0.47 * residual
    }
    _ => @math.exp(1.38 * c.drive) - 1.0
  }
  c.smoothed += (p.base.to_double() * change - c.smoothed) / 10.0
  match p.motion {
    Anchored | Corrected | Paired => c.offset += c.rate - p.base
    _ => ()
  }
  c.rate = return_rate(
    p.motion,
    p.base,
    c.ms,
    c.offset,
    c.smoothed.round().to_int(),
  )
  pulse
}
