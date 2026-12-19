///|
/// A direct calculation indexes every completed readout since reset.
/// It has no circular tap, carried remainder or block cursor.
fn meter_reference(
  x : FixedArray[Float],
  rate : Int32,
  lag : Int32,
  reset : Int32,
) -> FixedArray[Float] {
  let fs = rate.to_double()
  let retain = Float::from_double(@math.exp(-1.0 / (fs * 0.004)))
  let ticks = FixedArray::make(x.length() * 1000 / rate + 1, 0.0F)
  let y = FixedArray::make(x.length(), @float.not_a_number)
  let mut p = 0.0
  let mut d = 0.0
  for n, sample in x {
    let age = if n < reset { n } else { n - reset }
    if age == 0 {
      p = 0.0
      d = 0.0
    }
    let completed = age * 1000 / rate
    let target = if completed <= lag { 0.0F } else { ticks[completed - lag] }
    let old = if age == 0 { 0.0F } else { y[n - 1] }
    y[n] = retain * old + (1.0F - retain) * target
    let a = sample.to_double()
    let change = a - (if age == 0 { 0.0 } else { x[n - 1].to_double() })
    p += (a * a - p) / (fs * 0.008)
    d += (change * change - d) / (fs * 0.008)
    if (age + 1) * 1000 / rate > completed {
      let b = if p > 1.0e-12 {
        let ratio = (d / (4.0 * p + 1.0e-18)).max(0.0).min(1.0)
        fs / @math.PI * @math.asin(ratio.sqrt())
      } else {
        0.0
      }
      ticks[completed + 1] = Float::from_double(p.sqrt() * (1.0 + b / fs))
    }
  }
  y
}

///|
fn[T : TrialStage] check_meter(
  processor : T,
  meter : ControlMeter,
  x : FixedArray[Float],
  expected : FixedArray[Float],
  reset : Int32,
  sizes : Array[Int32],
) -> Unit raise {
  let rate = meter.rate
  let context = "trial_input(\{x.length()}) at \{rate}, lag \{meter.lag}, reset \{reset}, blocks \{repr(sizes)}"
  let actual = FixedArray::make(x.length(), @float.not_a_number)
  let mut count = 0
  let mut last = 0
  let mut long = 0
  let mut start = 0
  for i = 0; start < x.length(); i = (i + 1) % sizes.length() {
    let end = (start + sizes[i]).min(x.length())
    for n in start..<end {
      if n == reset {
        processor.reset()
        count = 0
        last = 0
        long = 0
      }
      let frames = if n < reset { n + 1 } else { n + 1 - reset }
      let before = meter.write
      actual[n] = processor.tick(x[n])
      if meter.write != before {
        count += 1
        let gap = frames - last
        guard (rate == 48000 && gap == 48) ||
          (rate == 44100 && (gap == 44 || gap == 45)) else {
          fail("\{context} frame \{n}: unexpected gap \{gap}")
        }
        if gap == 45 {
          long += 1
        }
        last = frames
      }
      guard count == frames * 1000 / rate &&
        meter.write == count % 4 &&
        meter.remainder == frames * 1000 % rate else {
        fail(
          "\{context} frame \{n}: expected \{frames * 1000 / rate} ticks and remainder \{frames * 1000 % rate}, got \{count} and \{meter.remainder}, write \{meter.write}",
        )
      }
      if frames == rate {
        assert_eq(count, 1000)
        assert_eq(long, if rate == 44100 { 100 } else { 0 })
      }
    }
    start = end
  }
  check_clock_audio(expected[:], actual[:], context)
}

///|
test "a 1 kHz held target survives fractional periods, ring wrap and a partial-window reset" {
  let reset = 317
  for rate in [48000, 44100] {
    let x = trial_input(reset + rate + 113)
    for lag in [0, 1, 3] {
      let expected = meter_reference(x, rate, lag, reset)
      let first = ((lag + 1) * rate + 999) / 1000
      for origin in [0, reset] {
        for n in 0..<first {
          assert_eq(expected[origin + n], 0.0F)
        }
        assert_true(expected[origin + first] > 0.0F)
      }
      for sizes in [[1], [64], [128], [256], [31, 512, 79, 0, 1, 131]] {
        let a = ControlMeter(rate, lag)
        let b = ControlMeter(rate, lag)
        check_meter(
          DirectMeter::{ detector: a, smoother: meter_smoother(rate), },
          a,
          x,
          expected,
          reset,
          sizes,
        )
        check_meter(
          Chain(b, meter_smoother(rate)),
          b,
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
test "brightness vanishes below the power floor and separates equal-power inputs above it" {
  let dc = ControlMeter(48000, 0)
  let alternating = ControlMeter(48000, 0)
  for level in [0.0F, 0.0000001F, 0.5F] {
    dc.reset()
    alternating.reset()
    let mut power = 0.0
    for n in 0..<48 {
      assert_eq(dc.tick(level), 0.0F)
      assert_eq(alternating.tick(if n % 2 == 0 { level } else { -level }), 0.0F)
      power += (level.to_double() * level.to_double() - power) / 384.0
    }
    let flat = dc.tick(0.0F)
    let bright = alternating.tick(0.0F)
    if level < 0.5F {
      assert_eq(flat, Float::from_double(power.sqrt()))
      assert_eq(bright, flat)
    } else {
      assert_true(bright > flat && flat > 0.0F)
    }
  }
}
