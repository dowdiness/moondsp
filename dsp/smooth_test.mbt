// Glide criteria (ADR-0044 decision 5): a glide ends exactly on its target,
// moves monotonically between its ends, and stays within 0.1 cent of the
// exact one-pole curve at its share, or within 0.02 Hz near 0 Hz, where
// cents mean nothing; for 20 ms to 10 s its last jump is at most one unit;
// the slowest smoothing accepted neither stalls nor jumps, and a glide keeps
// its time constant within 1 %.

///|
const RATE_HZ : Double = 48000.0

///|
fn rate48() -> @dsp.SampleRate {
  @dsp.SampleRate(RATE_HZ) catch {
    _ => panic()
  }
}

///|
/// The step of `freq_hz` at 48 kHz; 48000 Hz is one turn per sample.
fn step(freq_hz : Double) -> @dsp.PhaseStep {
  @dsp.PhaseStep::assume_valid_hz(freq_hz, rate48())
}

///|
fn smoother(seconds : Double) -> @dsp.StepSmoother {
  @dsp.StepSmoother(
    step(0.0),
    smoothing=@dsp.SmoothingTime::assume_valid_seconds(seconds, rate48()),
  )
}

///|
test "prop: a smoothing time is refused when negative or not finite, and otherwise holds its share, refused below 2^-24" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let rate = @dsp.SampleRate(any_double(input.1)) catch { _ => return true }
      let seconds = any_double(input.0)
      let made = Ok(@dsp.SmoothingTime::seconds(seconds, rate)) catch {
        e => Err(e)
      }
      guard seconds >= 0.0 && seconds < 1.0 / 0.0 else {
        return made is Err(@dsp.InvalidSmoothingTime(_))
      }
      // `1 − exp(−x)` in `Double`: within about 2⁻⁵³ of the exact share,
      // absolutely, so within 2⁻²⁹ of it relatively from 2⁻²⁴ up.
      let share = if seconds == 0.0 {
        1.0
      } else {
        1.0 - @math.exp(-1.0 / (seconds * rate.hz()))
      }
      match made {
        // The share rounded to binary32, from `expm1`.
        Ok(time) => {
          let held = time.share().to_double()
          held >= 0x1.0p-24 && (held - share).abs() <= share * 0x1.0p-23
        }
        Err(@dsp.InvalidSmoothingTime(rejected)) =>
          rejected.to_string() == seconds.to_string() &&
          share < 0x1.0p-24 * (1.0 + 0x1.0p-20)
        Err(_) => false
      }
    },
    max_success=2000,
  )
}

///|
test "the longest smoothing time accepted at 48 kHz is about 349.5 s" {
  let rate = rate48()
  ignore(@dsp.SmoothingTime::seconds(349.0, rate))
  let past = Ok(@dsp.SmoothingTime::seconds(350.0, rate)) catch { e => Err(e) }
  assert_true(past is Err(@dsp.InvalidSmoothingTime(_)))
}

///|
test "prop: SmoothingTime::assume_valid_seconds builds what SmoothingTime builds" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let rate = @dsp.SampleRate(any_double(input.1)) catch { _ => return true }
      let seconds = any_double(input.0)
      let time = @dsp.SmoothingTime::seconds(seconds, rate) catch {
        _ => return true
      }
      @dsp.SmoothingTime::assume_valid_seconds(seconds, rate).share() ==
      time.share()
    },
    max_success=1000,
  )
}

///|
test "panic SmoothingTime::assume_valid_seconds aborts on a negative time" {
  ignore(@dsp.SmoothingTime::assume_valid_seconds(-1.0, rate48()))
}

///|
test "panic SmoothingTime::assume_valid_seconds aborts on a non-finite time" {
  ignore(@dsp.SmoothingTime::assume_valid_seconds(0.0 / 0.0, rate48()))
}

///|
test "panic SmoothingTime::assume_valid_seconds aborts on a time whose share is below 2^-24" {
  ignore(@dsp.SmoothingTime::assume_valid_seconds(1.0e300, rate48()))
}

///|
test "prop: a smoothing time of 0 or -0 reaches any target on the first tick" {
  @qc.quick_check_fn((input : (Bool, Int32, Int32)) => {
    let zero = if input.0 { 0.0 } else { -0.0 }
    let to = units_step(input.2)
    let glide = @dsp.StepSmoother(
      units_step(input.1),
      smoothing=@dsp.SmoothingTime::assume_valid_seconds(zero, rate48()),
    )
    glide.set_target(to)
    glide.tick() == to
  })
}

///|
test "with a time near zero a glide lands on its target on the first tick, across any two steps" {
  let smoothing = @dsp.SmoothingTime::assume_valid_seconds(1.0e-9, rate48())
  for
    pair in [
      (0, 2147483647),
      (2147483647, -2147483648),
      (-2147483648, 2147483647),
      (100, 16777217),
      (-16777217, 3),
      (0, 16777217),
      (0, -16777217),
    ] {
    let glide = @dsp.StepSmoother(units_step(pair.0), smoothing~)
    let target = units_step(pair.1)
    glide.set_target(target)
    assert_eq(glide.tick(), target)
  }
}

///|
test "prop: between any two steps a glide moves monotonically, stays between them and ends on the target" {
  @qc.quick_check_fn((input : (Int32, Int32, UInt32)) => {
    let (from, to, time_bits) = input
    // 1 µs to 0.2 ms: every glide ends within the ticks below.
    let seconds = (time_bits % 200U + 1U).to_double() / 1000000.0
    let smoothing = @dsp.SmoothingTime::assume_valid_seconds(seconds, rate48())
    let glide = @dsp.StepSmoother(units_step(from), smoothing~)
    let target = units_step(to)
    glide.set_target(target)
    let start = glide.current()
    // The first move is the share of the exact distance, which may exceed
    // 2³¹ units: within the binary32 roundings of the distance (three for a
    // wrapped one, `Float(to) − Float(from)`, each up to 2⁻²⁴ of it) and of
    // the product, so 2⁻²² of it, and the truncation (one unit).
    let distance = to.to_int64().to_double() - from.to_int64().to_double()
    let first = glide.tick()
    let moved = (first.turns() - start.turns()) * 0x1.0p32
    let expected = smoothing.share().to_double() * distance
    guard first == target ||
      (moved - expected).abs() <= expected.abs() * 0x1.0p-22 + 1.0 else {
      return false
    }
    let mut previous = start
    for i in 0..<4000 {
      let next = if i == 0 { first } else { glide.tick() }
      let toward = if start <= target {
        previous <= next && next <= target
      } else {
        target <= next && next <= previous
      }
      guard toward else { return false }
      previous = next
    }
    previous == target
  })
}

///|
/// A glide of `seconds` from `from` Hz to `to` Hz at 48 kHz beside the exact
/// one-pole curve at its share, `to − (to − from)·(1 − share)ⁿ` in `Double`:
/// whether it ends on its target, moves monotonically, and stays within 0.1
/// cent or 0.02 Hz of the curve.
fn glide_matches(from : Double, to : Double, seconds : Double) -> Bool {
  let smoothing = @dsp.SmoothingTime::assume_valid_seconds(seconds, rate48())
  let glide = @dsp.StepSmoother(step(from), smoothing~)
  let target = step(to)
  glide.set_target(target)
  let start = glide.current().turns()
  let end = target.turns()
  let keep = 1.0 - smoothing.share().to_double()
  let rising = target > glide.current()
  let mut previous = glide.current()
  let mut remaining = end - start
  let mut ok = true
  // 40 time constants: about 22 to cover 2³² units, then the last units.
  for _ in 0..<(40.0 * seconds * RATE_HZ).to_int() {
    remaining = remaining * keep
    let exact = end - remaining
    let step = glide.tick()
    let gap = (step.turns() - exact).abs()
    ok = ok &&
      (if rising { step >= previous } else { step <= previous }) &&
      (gap <= exact.abs() * 5.777e-5 || gap * RATE_HZ <= 0.02)
    previous = step
  }
  ok && glide.current() == target
}

///|
test "a glide ends on its target, moves monotonically, and stays within 0.1 cent of the exact curve" {
  @qc.quick_check_fn((input : (UInt32, UInt32)) => {
    let hz = (bits : UInt32) => {
      ((bits % 4800001U).reinterpret_as_int() - 2400000).to_double() / 100.0
    }
    glide_matches(hz(input.0), hz(input.1), 0.02)
  })
  assert_true(glide_matches(220.0, 440.0, 0.02))
  assert_true(glide_matches(20.0, 18000.0, 0.1))
  assert_true(glide_matches(-23999.0, 23999.0, 0.02))
}

///|
test "with shares from 1 - 2^-17 to 1 - 2^-24 a glide across the extremes lands monotonically" {
  // A share near 1 leaves a move just short of a distance near 2³², where
  // binary32 steps are 256 units: the landing rule must neither overshoot
  // nor stall there.
  @cqc.check(
    (c : ExtremeGlideCase) => {
      let seconds = 1.0 / (RATE_HZ * c.shift_k.0.to_double() * @math.ln(2.0))
      let smoothing = @dsp.SmoothingTime::assume_valid_seconds(
        seconds,
        rate48(),
      )
      let (from, to) = if c.rising {
        (-2147483648, 2147483647 - c.offset.0)
      } else {
        (2147483647, -2147483648 + c.offset.0)
      }
      let glide = @dsp.StepSmoother(units_step(from), smoothing~)
      let target = units_step(to)
      glide.set_target(target)
      let mut previous = glide.current()
      for _ in 0..<64 {
        let next = glide.tick()
        assert_true(
          if from <= to {
            previous <= next && next <= target
          } else {
            target <= next && next <= previous
          },
        )
        previous = next
      }
      assert_eq(previous, target)
      true
    },
    observe=c => {
      [
        @cqc.classify(c.rising, "rising extreme"),
        @cqc.classify(!c.rising, "falling extreme"),
      ]
    },
    count=60,
  )
}

///|
test "a glide given its target again every block still lands" {
  // Each sample of the last units moves less than one; the carried
  // fraction brings them, so a repeated target must keep it.
  @cqc.check(
    (c : RepeatedTargetGlideCase) => {
      let from_hz = c.from_hz.0
      let to_hz = c.to_hz.0
      let block_size = c.block_size.0
      let glide = @dsp.StepSmoother(
        step(from_hz),
        smoothing=@dsp.SmoothingTime::assume_valid_seconds(0.25, rate48()),
      )
      let target = step(to_hz)
      let mut ticks = 0
      while glide.current() != target && ticks < 25 * 48000 {
        if ticks % block_size == 0 {
          glide.set_target(target)
        }
        ignore(glide.tick())
        ticks += 1
      }
      assert_eq(glide.current(), target)
      true
    },
    observe=c => {
      [
        @cqc.classify(c.to_hz.0 > c.from_hz.0, "gliding up"),
        @cqc.classify(c.to_hz.0 < c.from_hz.0, "gliding down"),
      ]
    },
    count=8,
  )
}

///|
test "the slowest smoothing accepted still lands a glide of one unit" {
  @cqc.check(
    (input : (Bool, Int32)) => {
      let start = input.1
      let target_units = if input.0 {
        if start == 2147483647 {
          start - 1
        } else {
          start + 1
        }
      } else if start == -2147483648 {
        start + 1
      } else {
        start - 1
      }
      let glide = @dsp.StepSmoother(
        units_step(start),
        smoothing=@dsp.SmoothingTime::assume_valid_seconds(349.0, rate48()),
      )
      let target = units_step(target_units)
      glide.set_target(target)
      let mut ticks = 0
      while glide.current() != target && ticks < 40_000_000 {
        ignore(glide.tick())
        ticks += 1
      }
      assert_eq(glide.current(), target)
      true
    },
    count=3,
  )
}

///|
/// A glide of `seconds` from 220 to 440 Hz: the ticks until 1/e of the
/// distance remains, over the ideal `seconds · rate`, and its last jump in
/// units; `None` if it has not landed after 40 time constants.
fn slow_glide(seconds : Double) -> (Double, Double)? {
  let glide = @dsp.StepSmoother(
    step(220.0),
    smoothing=@dsp.SmoothingTime::assume_valid_seconds(seconds, rate48()),
  )
  let target = step(440.0)
  glide.set_target(target)
  let start = target.turns() - glide.current().turns()
  let mut ticks = 0
  let mut constant = 0.0
  let mut previous = glide.current()
  let limit = (40.0 * seconds * RATE_HZ).to_int()
  while glide.current() != target {
    guard ticks < limit else { return None }
    previous = glide.current()
    ignore(glide.tick())
    ticks += 1
    let left = target.turns() - glide.current().turns()
    if constant == 0.0 && left <= start * @math.exp(-1.0) {
      constant = ticks.to_double() / (seconds * RATE_HZ)
    }
  }
  Some((constant, (target.turns() - previous.turns()) * 0x1.0p32))
}

///|
test "glides of 20 ms, 1 s and 10 s keep their time constant within 1 % and end with a jump of at most one unit" {
  @cqc.check(
    (c : SlowGlideDuration) => {
      guard slow_glide(c.seconds) is Some((constant, jump)) else {
        fail("stalled")
      }
      assert_true((constant - 1.0).abs() <= 0.01)
      assert_true(jump.abs() <= 1.0)
      true
    },
    observe=c => [@cqc.classify(c.is_anchor, "anchor duration")],
    count=8,
  )
}

///|
test "shorter smoothing times move faster than longer ones" {
  let fast = smoother(0.001)
  let slow = smoother(0.02)
  fast.set_target(step(12000.0))
  slow.set_target(step(12000.0))
  for _ in 0..<64 {
    ignore(fast.tick())
    ignore(slow.tick())
  }
  assert_true(fast.current().turns() > slow.current().turns())
  assert_true(slow.current().turns() > 0.0)
}

///|
test "reset jumps to a step and rests there" {
  let smoother = smoother(0.01)
  smoother.set_target(step(12000.0))
  ignore(smoother.tick())
  smoother.reset(step(440.0))
  assert_eq(smoother.current(), step(440.0))
  assert_eq(smoother.target(), step(440.0))
  assert_eq(smoother.tick(), step(440.0))
}

///|
test "a new target starts from the present step and drops the carried fraction" {
  let glide = smoother(0.01)
  glide.set_target(step(880.0))
  for _ in 0..<37 {
    ignore(glide.tick())
  }
  let present = glide.current()
  let fresh = @dsp.StepSmoother(
    present,
    smoothing=@dsp.SmoothingTime::assume_valid_seconds(0.01, rate48()),
  )
  glide.set_target(step(110.0))
  fresh.set_target(step(110.0))
  for _ in 0..<480 {
    assert_eq(glide.tick(), fresh.tick())
  }
}

///|
test "a glide toward a step past the Nyquist frequency goes down through 0 Hz" {
  // 30 kHz at 48 kHz is heard as -18 kHz, so the glide from 18 kHz takes
  // the folded way: down through 0, not up across the Nyquist frequency.
  let smoother = smoother(0.001)
  smoother.reset(step(18000.0))
  smoother.set_target(step(30000.0))
  let mut previous = smoother.current().turns()
  let mut crossed_zero = false
  for _ in 0..<4800 {
    let next = smoother.tick().turns()
    assert_true(next <= previous)
    crossed_zero = crossed_zero || next < 0.0
    previous = next
  }
  assert_true(crossed_zero)
  assert_eq(smoother.current(), step(-18000.0))
}

///|
#derive(Debug)
priv struct GlideShiftK(Int32)

///|
impl @cqc.Arbitrary for GlideShiftK with fn arbitrary(size, rs) {
  GlideShiftK(@cqc.int_range(17, 24, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for GlideShiftK with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 17)
  .filter(d => d >= 0)
  .map(d => GlideShiftK(17 + d))
}

///|
#derive(Debug)
priv struct GlideOffset(Int32)

///|
impl @cqc.Arbitrary for GlideOffset with fn arbitrary(size, rs) {
  GlideOffset(@cqc.int_range(0, 255, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for GlideOffset with fn shrink(self) {
  @cqc.Shrink::shrink(self.0).filter(v => v >= 0).map(v => GlideOffset(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct ExtremeGlideCase {
  shift_k : GlideShiftK
  rising : Bool
  offset : GlideOffset
}

///|
#derive(Debug)
priv struct GlideHz(Double)

///|
impl @cqc.Arbitrary for GlideHz with fn arbitrary(size, rs) {
  GlideHz(
    @cqc.int_range(100, 899, inclusive=true)
    .map(hz => hz.to_double())
    .run(size, rs),
  )
}

///|
impl @cqc.Shrink for GlideHz with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 100.0)
  .filter(d => d >= 0.0)
  .map(d => GlideHz(100.0 + d))
}

///|
#derive(Debug)
priv struct GlideBlockSize(Int32)

///|
impl @cqc.Arbitrary for GlideBlockSize with fn arbitrary(size, rs) {
  GlideBlockSize(@cqc.int_range(16, 256, inclusive=true).run(size, rs))
}

///|
impl @cqc.Shrink for GlideBlockSize with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 16)
  .filter(d => d >= 0)
  .map(d => GlideBlockSize(16 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct RepeatedTargetGlideCase {
  from_hz : GlideHz
  to_hz : GlideHz
  block_size : GlideBlockSize
}

///|
#derive(Debug)
priv struct SlowGlideDuration {
  seconds : Double
  is_anchor : Bool
}

///|
impl @cqc.Arbitrary for SlowGlideDuration with fn arbitrary(size, rs) {
  let gen_anchor = @cqc.elements([0.02, 0.25, 1.0, 3.0, 10.0]).map(seconds => SlowGlideDuration::{
    seconds,
    is_anchor: true,
  })
  let gen_cont = @cqc.int_range(0, 199, inclusive=true).map(k => SlowGlideDuration::{
    seconds: 0.02 + k.to_double() * 0.01,
    is_anchor: false,
  })
  @cqc.frequency([(1, gen_anchor), (1, gen_cont)]).run(size, rs)
}

///|
impl @cqc.Shrink for SlowGlideDuration with fn shrink(self) {
  @cqc.Shrink::shrink(self.seconds - 0.02)
  .filter(d => d >= 0.0)
  .map(d => SlowGlideDuration::{ seconds: 0.02 + d, is_anchor: d == 0.0, })
}
