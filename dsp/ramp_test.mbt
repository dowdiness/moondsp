// Ramp criteria (ADR-0044 decision 4): a ramp of N samples lands exactly on
// its target on sample N, never moves away from it, never leaves the interval
// between its start and target, also after retargeting, and stays within
// `(2·max(|start|, |end|) + 3·|span|)·2⁻²⁴` of the exact line.

///|
let ramp_rates : Array[Double] = [1.0, 44100.0, 48000.0, 96000.0]

///|
/// A length of 0 to 4 whole samples, up to 4 samples, or up to 2000 samples,
/// at one of `ramp_rates`, and the samples a ramp of it takes.
fn ramp_length(bits : UInt64) -> (@dsp.RampTime, Int32) raise {
  let (seconds, rate) = ramp_seconds(bits)
  (
    @dsp.RampTime::seconds(seconds, rate),
    @math.ceil(seconds * rate.hz()).to_int(),
  )
}

///|
/// The seconds and rate `ramp_length` takes from `bits`.
fn ramp_seconds(bits : UInt64) -> (Double, @dsp.SampleRate) raise {
  let rate = @dsp.SampleRate(ramp_rates[(bits % 4UL).to_int()])
  let samples = match bits / 4UL % 3UL {
    0UL => (bits / 16UL % 5UL).to_double()
    1UL => (bits / 16UL % 4001UL).to_double() / 1000.0
    _ => (bits / 16UL % 2000001UL).to_double() / 1000.0
  }
  (samples / rate.hz(), rate)
}

///|
/// A ramp of exactly `samples` samples.
fn samples_long(samples : Int32) -> @dsp.RampTime {
  @dsp.RampTime::assume_valid_seconds(samples.to_double(), one_hz())
}

///|
fn below(bits : UInt64, ticks : Int32) -> Int32 {
  if ticks == 0 {
    0
  } else {
    (bits % ticks.to_uint64()).to_int()
  }
}

///|
/// A value from -1000 to 1000 in thousandths.
fn ramp_value(bits : UInt64) -> Float {
  Float::from_double(((bits % 2000001UL).to_double() - 1000000.0) / 1000.0)
}

///|
/// A ramp value: usually from -1000 to 1000, sometimes near binary32's
/// limit, where a span overflows and the ramp has no line.
fn ramp_target(bits : UInt64) -> Float {
  match bits % 8UL {
    0UL => 1.7014117e38
    1UL => -1.7014117e38
    2UL => 3.0e38
    3UL => -3.0e38
    _ => ramp_value(bits / 8UL)
  }
}

///|
/// Whether `values`, the samples of a ramp from `start`, move monotonically
/// toward `target`, stay between the two, and end exactly on `target`.
fn lands(values : Array[Float], start : Float, target : Float) -> Bool {
  let low = if start < target { start } else { target }
  let high = if start < target { target } else { start }
  let mut previous = start
  let mut ok = values.last() == Some(target)
  for value in values {
    ok = ok &&
      value >= low &&
      value <= high &&
      (if target >= start { value >= previous } else { value <= previous })
    previous = value
  }
  ok
}

///|
test "prop: a ramp lands on sample N, moves monotonically and stays between start and target, also after retargeting" {
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64, UInt64)) => {
    let (a, b, c, d) = input
    let ticks = (a % 4800UL).to_int() + 1
    let start = ramp_value(b)
    let first = ramp_value(c)
    let second = ramp_value(d)
    let ramp = @dsp.Ramp(start, duration=samples_long(ticks))
    let partway = below(d, ticks)
    ramp.set_target(first)
    let first_values = Array::makei(partway, _ => ramp.tick())
    let from = ramp.current()
    ramp.set_target(second)
    // A retarget starts from the value last played, or the start.
    let retargeted = ramp.current()
    let second_values = Array::makei(ticks, _ => ramp.tick())
    from == first_values.last().unwrap_or(start) &&
    retargeted == from &&
    (first == start || lands([..first_values, first], start, first)) &&
    (second == first || lands(second_values, from, second)) &&
    ramp.tick() == second
  })
}

///|
test "prop: a retarget starts from the present value, or jumps where there is no line; the same target again changes nothing; a ramp lands after its length" {
  @qc.quick_check_fn_error((input : (UInt64, UInt64, Array[(UInt64, UInt64)])) => {
    let length = (input.0 % 300UL).to_int()
    let start = ramp_target(input.1)
    let ramp = @dsp.Ramp(start, duration=samples_long(length))
    // Hears every call but the repeated targets.
    let twin = @dsp.Ramp(start, duration=samples_long(length))
    let mut ok = true
    let mut since = length
    for op in input.2 {
      let (kind, bits) = op
      match kind % 3UL {
        0UL => ramp.set_target(ramp.target())
        1UL => {
          let value = ramp_target(bits)
          let before = ramp.current()
          let moved = value != ramp.target()
          ramp.set_target(value)
          twin.set_target(value)
          let line = length > 0 && (value - before).is_finite()
          if moved {
            since = 0
          }
          ok = ok &&
            ramp.target() == value &&
            ramp.current() == (if !moved || line { before } else { value })
        }
        _ =>
          for _ in 0UL..<(bits % 400UL) {
            let from = ramp.current()
            let target = ramp.target()
            let value = ramp.tick()
            since += 1
            ok = ok &&
              value == twin.tick() &&
              (if from <= target {
                value >= from && value <= target
              } else {
                value <= from && value >= target
              }) &&
              (since < length || value == target)
          }
      }
      ok = ok && ramp.current() == twin.current()
    }
    ok
  })
}

///|
test "prop: a ramp stays within its rounding bound of the exact line" {
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64)) => {
    let (a, b, c) = input
    let ticks = (a % 4800UL).to_int() + 1
    let start = ramp_value(b)
    let end = ramp_value(c)
    let ramp = @dsp.Ramp(start, duration=samples_long(ticks))
    ramp.set_target(end)
    let from = start.to_double()
    let to = end.to_double()
    // Three roundings of the span (the span, the quotient, the product)
    // and one of each value: up to 2²⁴ samples.
    let bound = (2.0 * from.abs().max(to.abs()) + 3.0 * (to - from).abs()) *
      0x1.0p-24
    let mut ok = true
    for k in 1..<=ticks {
      let exact = from + (to - from) * k.to_double() / ticks.to_double()
      ok = ok && (ramp.tick().to_double() - exact).abs() <= bound
    }
    ok
  })
}

///|
test "a ramp of 10^6 samples stays within 1e-6 of the line" {
  // Not a power of two: over 2^20 samples every value is exact in binary32,
  // so an accumulating ramp would pass too (it is 9.5e-3 off here).
  let ticks = 1000000
  let ramp = @dsp.Ramp(0.0, duration=samples_long(ticks))
  ramp.set_target(1.0)
  let mut worst = 0.0
  for k in 1..<=ticks {
    worst = worst.max(
      (ramp.tick().to_double() - k.to_double() / ticks.to_double()).abs(),
    )
  }
  assert_true(worst <= 1.0e-6)
}

///|
test "prop: reset jumps to a value at once and rests there" {
  @qc.quick_check_fn_error((input : (UInt64, UInt64, UInt64, UInt64)) => {
    let (length_bits, from_bits, to_bits, value_bits) = input
    let (length, ticks) = ramp_length(length_bits)
    let ramp = @dsp.Ramp(ramp_value(from_bits), duration=length)
    ramp.set_target(ramp_value(to_bits))
    for _ in 0..<below(value_bits, ticks) {
      ignore(ramp.tick())
    }
    let value = ramp_value(value_bits)
    ramp.reset(value)
    let rests = Array::makei(ticks + 1, _ => ramp.tick()).all(v => v == value)
    ramp.current() == value && ramp.target() == value && rests
  })
}

///|
test "prop: a ramp time is accepted exactly when at least 0 and at most 2147483647 samples, rounded up" {
  @qc.quick_check_fn(
    (input : (UInt64, UInt64)) => {
      let rate = @dsp.SampleRate(any_double(input.1)) catch { _ => return true }
      let seconds = any_double(input.0)
      let accepted = seconds >= 0.0 &&
        @math.ceil(seconds * rate.hz()) <= 2147483647.0
      match (Ok(@dsp.RampTime::seconds(seconds, rate)) catch { e => Err(e) }) {
        Ok(_) => accepted
        Err(@dsp.InvalidRampTime(rejected)) =>
          !accepted && rejected.to_string() == seconds.to_string()
        Err(_) => false
      }
    },
    max_success=1000,
  )
}

///|
test "prop: a ramp time takes its seconds rounded up to whole samples, and assume_valid builds the same" {
  @qc.quick_check_fn_error((bits : UInt64) => {
    let (length, ticks) = ramp_length(bits)
    let (seconds, rate) = ramp_seconds(bits)
    let built = @dsp.Ramp(0.0, duration=length)
    let aborting = @dsp.Ramp(
      0.0,
      duration=@dsp.RampTime::assume_valid_seconds(seconds, rate),
    )
    built.set_target(1000.0)
    aborting.set_target(1000.0)
    // The line lands after `ticks` samples, not one before.
    let values = Array::makei(ticks, _ => built.tick())
    let same = values.all(v => v == aborting.tick())
    same &&
    values.last().unwrap_or(1000.0) == 1000.0 &&
    (ticks < 2 || values[ticks - 2] != 1000.0)
  })
}

///|
test "a ramp time of 0 or -0 jumps, and 2147483647 samples is the longest" {
  let rate = @dsp.SampleRate(1.0)
  for zero in [0.0, -0.0] {
    let ramp = @dsp.Ramp(0.0, duration=@dsp.RampTime::seconds(zero, rate))
    ramp.set_target(5.0)
    assert_eq(ramp.current(), 5.0)
  }
  ignore(@dsp.RampTime::seconds(2147483647.0, rate))
  let past = Ok(@dsp.RampTime::seconds(2147483648.0, rate)) catch {
    e => Err(e)
  }
  assert_true(past is Err(@dsp.InvalidRampTime(_)))
}

///|
test "panic RampTime::assume_valid_seconds aborts on a negative time" {
  ignore(@dsp.RampTime::assume_valid_seconds(-1.0e-300, rate48()))
}

///|
test "panic RampTime::assume_valid_seconds aborts on a time past 2147483647 samples" {
  ignore(@dsp.RampTime::assume_valid_seconds(2147483648.0 / RATE_HZ, rate48()))
}
