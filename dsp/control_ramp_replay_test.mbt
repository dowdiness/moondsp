// #395. Indexed reference and replay checks for the mixed-rate ramp.

///|
fn ramp_tick_end(rate : Int32, k : Int32) -> Int32 {
  ((k.to_int64() * rate.to_int64() - 1) / 1000).to_int()
}

///|
fn ramp_control_target(
  rate : Int32,
  power : Double,
  difference : Double,
) -> Float {
  let fs = rate.to_double()
  let hz = if power > 1.0e-12 {
    let ratio = (difference / (4.0 * power + 1.0e-18)).clamp(min=0.0, max=1.0)
    fs / @math.PI * @math.asin(ratio.sqrt())
  } else {
    0.0
  }
  Float::from_double(power.sqrt() * (1.0 + hz / fs))
}

///|
/// Independent reference: index the input by absolute frame, create a
/// complete tick-target sequence, then ramp and filter each segment.
fn ramp_segment(
  x : FixedArray[Float],
  start : Int32,
  end : Int32,
  rate : Int32,
  lag : Int32,
  y : FixedArray[Float],
) -> Unit {
  let length = end - start
  guard length > 0 else { return }
  let fs = rate.to_double()
  let window = 0.008 * fs
  let retain = Float::from_double(@math.exp(-1.0 / (fs * 0.004)))
  let ticks = (length.to_int64() * 1000 / rate.to_int64()).to_int()
  let raw = FixedArray::make(ticks + 1, 0.0F)
  let mut power = 0.0
  let mut difference = 0.0
  let mut previous = 0.0
  let mut k = 0
  for age in 0..<length {
    let a = x[start + age].to_double()
    let change = a - previous
    previous = a
    power += (a * a - power) / window
    difference += (change * change - difference) / window
    let before = (age.to_int64() * 1000 / rate.to_int64()).to_int()
    let after = ((age + 1).to_int64() * 1000 / rate.to_int64()).to_int()
    if after > before {
      k += 1
      raw[k] = ramp_control_target(rate, power, difference)
    }
  }
  if k != ticks {
    abort("ramp reference lost a tick")
  }
  let delayed = FixedArray::make(ticks + 1, 0.0F)
  for i in 1..<=ticks {
    delayed[i] = if i <= lag { 0.0F } else { raw[i - lag] }
  }
  let mut old = 0.0F
  for age in 0..<length {
    let k = (age.to_int64() * 1000 / rate.to_int64()).to_int()
    let value = if k == 0 {
      0.0F
    } else {
      let begin = ramp_tick_end(rate, k)
      let finish = ramp_tick_end(rate, k + 1)
      let span = finish - begin
      let j = age - begin
      let from = if k == 1 { 0.0F } else { delayed[k - 1] }
      let to = delayed[k]
      if j == span {
        to
      } else {
        from +
        (to - from) * Float::from_double(j.to_double() / span.to_double())
      }
    }
    let next = retain * old + (1.0F - retain) * value
    y[start + age] = next
    old = next
  }
}

///|
fn ramp_reference(
  x : FixedArray[Float],
  rate : Int32,
  lag : Int32,
  reset : Int32,
) -> FixedArray[Float] {
  let y = FixedArray::make(x.length(), @float.not_a_number)
  if reset > 0 && reset < x.length() {
    ramp_segment(x, 0, reset, rate, lag, y)
    ramp_segment(x, reset, x.length(), rate, lag, y)
  } else {
    ramp_segment(x, 0, x.length(), rate, lag, y)
  }
  y
}

///|
test "ramp preserves each tick endpoint and changes first on the following frame" {
  for rate in [48000, 44100] {
    let frames = rate + 113
    let x = FixedArray::makei(frames, n => {
      let t = n.to_double() / rate.to_double()
      Float::from_double(0.4 * @math.sin(2.0 * @math.PI * 440.0 * t))
    })
    let ramp = RampMeter(rate, 0)
    let hold = ControlMeter(rate, 0)
    let yr = FixedArray::make(frames, 0.0F)
    let yh = FixedArray::make(frames, 0.0F)
    for n, sample in x {
      yr[n] = ramp.tick(sample)
      yh[n] = hold.tick(sample)
    }
    let first = (rate + 999) / 1000
    for n in 0..<first {
      assert_eq(yr[n], 0.0F)
      assert_eq(yh[n], 0.0F)
    }
    assert_true(yr[first] > 0.0F && yh[first] > 0.0F)
    assert_true(yr[first] < yh[first])
    let mut tick_frames = 0
    let mut changed = 0
    let mut max_ramp_step = 0.0F
    let mut max_hold_step = 0.0F
    for n in 1..<frames {
      let tick = n.to_int64() * 1000 / rate.to_int64() >
        (n - 1).to_int64() * 1000 / rate.to_int64()
      if tick {
        tick_frames += 1
        assert_eq(yr[n - 1], yh[n - 1])
      }
      if yr[n] != yh[n] {
        changed += 1
      }
      max_ramp_step = max_ramp_step.max((yr[n] - yr[n - 1]).abs())
      max_hold_step = max_hold_step.max((yh[n] - yh[n - 1]).abs())
    }
    assert_true(tick_frames >= 1000)
    assert_true(changed > 0)
    assert_true(max_ramp_step < max_hold_step)
  }
}

///|
test "ramp direct and chain forms match the indexed reference through mixed-rate replays" {
  let reset = 317
  for rate in [48000, 44100] {
    let x = trial_input(reset + rate + 113)
    for lag in [0, 1, 3] {
      let expected = ramp_reference(x, rate, lag, reset)
      let first = ((lag + 1) * rate + 999) / 1000
      for origin in [0, reset] {
        for n in 0..<first {
          assert_eq(expected[origin + n], 0.0F)
        }
        assert_true(expected[origin + first] > 0.0F)
      }
      for sizes in [[1], [64], [128], [256], [31, 512, 79, 0, 1, 131]] {
        let a = RampMeter(rate, lag)
        check_meter(
          DirectRampMeter::{ detector: a, smoother: meter_smoother(rate), },
          a.meter,
          x,
          expected,
          reset,
          sizes,
        )
        let b = RampMeter(rate, lag)
        check_meter(
          Chain(b, meter_smoother(rate)),
          b.meter,
          x,
          expected,
          reset,
          sizes,
        )
      }
    }
  }
}

///|
test "hold and ramp differ mainly at control transitions under the same pole" {
  for rate in [48000, 44100] {
    let frames = rate + 113
    let x = FixedArray::makei(frames, n => {
      let t = n.to_double() / rate.to_double()
      let window = if n < rate / 4 || (n >= rate / 2 && n < 3 * rate / 4) {
        1.0
      } else {
        0.0
      }
      Float::from_double(0.4 * window * @math.sin(2.0 * @math.PI * 440.0 * t))
    })
    let hold_meter = ControlMeter(rate, 0)
    let ramp_meter = RampMeter(rate, 0)
    let hold = DirectMeter::{
      detector: hold_meter,
      smoother: meter_smoother(rate),
    }
    let ramp = DirectRampMeter::{
      detector: ramp_meter,
      smoother: meter_smoother(rate),
    }
    let yh = FixedArray::make(frames, 0.0F)
    let yr = FixedArray::make(frames, 0.0F)
    for n, sample in x {
      yh[n] = TrialStage::tick(hold, sample)
      yr[n] = TrialStage::tick(ramp, sample)
    }
    let first = (rate + 999) / 1000
    for n in 0..<first {
      assert_eq(yh[n], yr[n])
      assert_eq(yr[n], 0.0F)
    }
    assert_true(yh[first] > yr[first] && yr[first] > 0.0F)
    let mut peak = 0.0F
    let mut peak_at = 0
    for n in 0..<frames {
      assert_true(yh[n].is_finite() && yr[n].is_finite())
      let difference = (yh[n] - yr[n]).abs()
      if difference > peak {
        peak = difference
        peak_at = n
      }
    }
    assert_true(peak > 0.0F)
    assert_true(peak_at >= first)
    assert_true(peak < 0.2F)
  }
}
