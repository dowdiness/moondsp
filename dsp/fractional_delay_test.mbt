///|
fn fractional_delay_line(
  capacity : Int32,
  delay_samples : Double,
  feedback~ : Double = 0.0,
) -> @dsp.FractionalDelayLine raise {
  @dsp.FractionalDelayLine(
    @dsp.FractionalDelaySamples(samples=delay_samples, capacity~),
    feedback=@dsp.FeedbackAmount(feedback),
  )
}

///|
fn assert_invalid_fractional_delay(
  samples : Double,
  capacity : Int32,
) -> Unit raise {
  let rejected = try {
    ignore(@dsp.FractionalDelaySamples(samples~, capacity~))
    false
  } catch {
    @dsp.DspValueError::InvalidFractionalDelaySamples(_, cap) => cap == capacity
    _ => false
  }
  assert_true(rejected)
}

///|
test "fractional delay impulse response at fractional offsets" {
  // d = 2.5 splits an impulse equally across n = 2 and n = 3.
  let half = fractional_delay_line(8, 2.5)
  assert_eq(half.tick(1.0), 0.0)
  assert_eq(half.tick(0.0), 0.0)
  assert_true((half.tick(0.0) - 0.5).abs() < 1.0e-12)
  assert_true((half.tick(0.0) - 0.5).abs() < 1.0e-12)
  assert_eq(half.tick(0.0), 0.0)

  // d = 2.25 puts 0.75 at n = 2 and 0.25 at n = 3.
  let quarter = fractional_delay_line(8, 2.25)
  assert_eq(quarter.tick(1.0), 0.0)
  assert_eq(quarter.tick(0.0), 0.0)
  assert_true((quarter.tick(0.0) - 0.75).abs() < 1.0e-12)
  assert_true((quarter.tick(0.0) - 0.25).abs() < 1.0e-12)
  assert_eq(quarter.tick(0.0), 0.0)
}

///|
test "fractional delay sub-sample impulse response between 0 and 1" {
  // d = 0.25 interpolates 0.75 * x[n] + 0.25 * x[n - 1].
  let delay = fractional_delay_line(4, 0.25)
  assert_true((delay.tick(1.0) - 0.75).abs() < 1.0e-12)
  assert_true((delay.tick(0.0) - 0.25).abs() < 1.0e-12)
  assert_eq(delay.tick(0.0), 0.0)
}

///|
test "fractional delay zero delay is passthrough matching DelayLine" {
  let frac = fractional_delay_line(8, 0.0, feedback=0.5)
  let int_line = delay_line(8, 0, feedback=0.5)
  for sample in [0.5F, -0.75, 0.25, 1.0, 0.0] {
    assert_eq(frac.tick(sample), int_line.tick(sample))
  }
}

///|
test "fractional delay integer offsets match DelayLine for exactly representable echoes" {
  for delay_len in [0, 1, 2, 4, 8] {
    let frac = fractional_delay_line(8, delay_len.to_double(), feedback=0.5)
    let int_line = delay_line(8, delay_len, feedback=0.5)
    for i in 0..<16 {
      let input : Float = if i % 7 == 0 {
        1.0
      } else if i % 5 == 0 {
        -0.5
      } else {
        0.0
      }
      assert_eq(frac.tick(input), int_line.tick(input))
    }
  }
}

///|
test "property: rounding the public tap before feedback loses a residual" {
  @qc.quick_check_fn_error((seed : UInt32) => {
    let ulp = 1.0F / 8388608.0
    let lower = 1.0F +
      Float::from_int((seed % 8192U).reinterpret_as_int()) * ulp
    let upper = lower + ulp
    let wide = (lower.to_double() + upper.to_double()) * 0.5
    let rounded = Float::from_double(wide)
    let input = rounded * -0.5
    let early = input + rounded * 0.5
    let late = Float::from_double(input.to_double() + wide * 0.5)
    assert_not_eq(early, late)
    let delay = fractional_delay_line(2, 1.5, feedback=0.5)
    delay.write(lower)
    delay.write(upper)
    assert_eq(delay.read(1.5), rounded)
    assert_eq(delay.tick(input), rounded)
    assert_eq(delay.read(1.0), late)
  })
}

///|
test "fractional delay preserves sub-ULP changes in tap position and feedback" {
  let offset = 1.0 / 33554432.0 // 2^-25: 1 + offset rounds to 1 in binary32.
  let taps = fractional_delay_line(2, 1.0)
  taps.write(1.0)
  taps.write(0.0)
  assert_eq(taps.read(1.0 + offset).to_double(), offset)

  let residual = offset / 2.0
  let echo = fractional_delay_line(1, 1.0, feedback=0.5 + residual)
  echo.write(1.0)
  ignore(echo.tick(-0.5))
  assert_eq(echo.read(1.0).to_double(), residual)
}

///|
test "fractional delay midpoint interpolation on linear ramp" {
  let delay = fractional_delay_line(8, 1.5)
  // Feed 1, 2, 3, 4, 5. At step n >= 2, d=1.5 reads 0.5*x[n-1] + 0.5*x[n-2].
  assert_eq(delay.tick(1.0), 0.0)
  // x[n-1] = 1.0, x[n-2] = 0.0 (unwritten) -> 0.5
  assert_true((delay.tick(2.0) - 0.5).abs() < 1.0e-12)
  // x[n-1] = 2.0, x[n-2] = 1.0 -> 1.5
  assert_true((delay.tick(3.0) - 1.5).abs() < 1.0e-12)
  // x[n-1] = 3.0, x[n-2] = 2.0 -> 2.5
  assert_true((delay.tick(4.0) - 2.5).abs() < 1.0e-12)
  // x[n-1] = 4.0, x[n-2] = 3.0 -> 3.5
  assert_true((delay.tick(5.0) - 3.5).abs() < 1.0e-12)
}

///|
test "fractional delay multi-tap reads do not advance write state" {
  let delay = fractional_delay_line(8, 1.0)
  delay.write(10.0)
  delay.write(20.0)
  delay.write(30.0)
  delay.write(40.0)
  // History from newest to oldest: 40 (d=1), 30 (d=2), 20 (d=3), 10 (d=4).
  assert_true((delay.read(1.0) - 40.0).abs() < 1.0e-12)
  assert_true((delay.read(1.5) - 35.0).abs() < 1.0e-12)
  assert_true((delay.read(2.25) - 27.5).abs() < 1.0e-12)
  assert_true((delay.read(3.75) - 12.5).abs() < 1.0e-12)
  assert_true((delay.read(4.0) - 10.0).abs() < 1.0e-12)
  // Reading again returns identical values because write cursor has not moved.
  assert_true((delay.read(1.5) - 35.0).abs() < 1.0e-12)
  assert_true((delay.read(3.75) - 12.5).abs() < 1.0e-12)
  // Now write a new sample and verify all taps shift by 1.
  delay.write(50.0)
  assert_true((delay.read(1.5) - 45.0).abs() < 1.0e-12)
  assert_true((delay.read(2.5) - 35.0).abs() < 1.0e-12)
}

///|
test "fractional delay wraparound across buffer boundary" {
  let delay = fractional_delay_line(4, 1.25)
  // Fill capacity=4 so buffer = [10, 20, 30, 40], write_pos = 0, has_wrapped = true.
  delay.write(10.0)
  delay.write(20.0)
  delay.write(30.0)
  delay.write(40.0)
  // Write one more so buffer = [50, 20, 30, 40], write_pos = 1.
  // Now x[n-1] = buffer[0] = 50, x[n-2] = buffer[3] = 40 (straddles 0 <-> 3!).
  delay.write(50.0)
  let tapped = delay.read(1.25)
  // 0.75 * 50.0 + 0.25 * 40.0 = 47.5
  assert_true((tapped - 47.5).abs() < 1.0e-12)
  // Max delay d = 4.0 reads x[n-4] = buffer[1] = 20.0.
  assert_true((delay.read(4.0) - 20.0).abs() < 1.0e-12)
  // d = 3.5 reads 0.5 * x[n-3] (30) + 0.5 * x[n-4] (20) = 25.0.
  assert_true((delay.read(3.5) - 25.0).abs() < 1.0e-12)
}

///|
test "fractional delay reset silences stale samples across interpolation boundary" {
  let delay = fractional_delay_line(4, 1.5, feedback=0.8)
  // Fill and wrap with large values so every physical slot is non-zero.
  for v in [10.0F, 20.0, 30.0, 40.0, 50.0, 60.0] {
    ignore(delay.tick(v))
  }
  delay.reset()
  assert_eq(delay.delay_samples(), 1.5)
  assert_eq(delay.feedback(), 0.8)
  // Immediately after reset, all reads must be 0.0.
  assert_eq(delay.read(1.0), 0.0)
  assert_eq(delay.read(1.5), 0.0)
  assert_eq(delay.read(4.0), 0.0)
  // Write 1.0: x[n-1] = 1.0, x[n-2] is unwritten (must read 0.0, not stale 60.0).
  delay.write(1.0)
  assert_true((delay.read(1.5) - 0.5).abs() < 1.0e-12)
  assert_eq(delay.read(2.5), 0.0)
}

///|
test "fractional delay reset blocks feedback from stale samples" {
  let delay = fractional_delay_line(4, 1.5, feedback=0.9)
  ignore(delay.tick(1.0))
  ignore(delay.tick(0.0))
  ignore(delay.tick(0.0))
  delay.reset()
  for _ in 0..<8 {
    assert_eq(delay.tick(0.0), 0.0)
  }
}

///|
test "fractional delay validation rejects NaN, Inf, negative, and out-of-range values" {
  let nan = 0.0 / 0.0
  let pos_inf = 1.0 / 0.0
  let neg_inf = -1.0 / 0.0

  assert_false(@dsp.FractionalDelaySamples::is_valid(samples=nan, capacity=8))
  assert_false(
    @dsp.FractionalDelaySamples::is_valid(samples=pos_inf, capacity=8),
  )
  assert_false(
    @dsp.FractionalDelaySamples::is_valid(samples=neg_inf, capacity=8),
  )
  assert_false(
    @dsp.FractionalDelaySamples::is_valid(samples=-0.001, capacity=8),
  )
  assert_false(@dsp.FractionalDelaySamples::is_valid(samples=8.001, capacity=8))
  assert_false(@dsp.FractionalDelaySamples::is_valid(samples=0.0, capacity=0))
  assert_false(@dsp.FractionalDelaySamples::is_valid(samples=0.0, capacity=-4))

  assert_true(@dsp.FractionalDelaySamples::is_valid(samples=0.0, capacity=1))
  assert_true(@dsp.FractionalDelaySamples::is_valid(samples=1.0, capacity=1))
  assert_true(@dsp.FractionalDelaySamples::is_valid(samples=3.75, capacity=8))
  assert_true(@dsp.FractionalDelaySamples::is_valid(samples=8.0, capacity=8))

  assert_invalid_fractional_delay(nan, 8)
  assert_invalid_fractional_delay(pos_inf, 8)
  assert_invalid_fractional_delay(neg_inf, 8)
  assert_invalid_fractional_delay(-0.5, 8)
  assert_invalid_fractional_delay(9.0, 8)
  assert_invalid_fractional_delay(0.0, 0)
}

///|
test "fractional delay read and tick_with_delay guard NaN, Inf, and out-of-range delays" {
  let nan = 0.0 / 0.0
  let pos_inf = 1.0 / 0.0
  let neg_inf = -1.0 / 0.0

  let delay = fractional_delay_line(4, 1.0)
  delay.write(1.0)
  delay.write(2.0)
  delay.write(3.0)
  delay.write(4.0)

  // Non-finite read returns 0.0 safely.
  assert_eq(delay.read(nan), 0.0)
  assert_eq(delay.read(pos_inf), 0.0)
  assert_eq(delay.read(neg_inf), 0.0)

  // Finite out-of-range read clamps to [1.0, capacity].
  assert_eq(delay.read(-10.0), 4.0)
  assert_eq(delay.read(0.0), 4.0)
  assert_eq(delay.read(0.5), 4.0)
  assert_eq(delay.read(10.0), 1.0)

  // Non-finite tick_with_delay returns 0.0 and writes input without corrupting history.
  assert_eq(delay.tick_with_delay(5.0, nan), 0.0)
  assert_eq(delay.read(1.0), 5.0)
  assert_eq(delay.tick_with_delay(6.0, pos_inf), 0.0)
  assert_eq(delay.read(1.0), 6.0)
  assert_eq(delay.tick_with_delay(7.0, neg_inf), 0.0)
  assert_eq(delay.read(1.0), 7.0)

  // Finite <= 0.0 tick_with_delay is zero-delay passthrough.
  assert_eq(delay.tick_with_delay(8.0, -2.5), 8.0)
  assert_eq(delay.read(1.0), 8.0)

  // Finite > capacity tick_with_delay clamps to capacity (x[n-4] = 5.0).
  assert_eq(delay.tick_with_delay(9.0, 99.0), 5.0)
}

///|
test "fractional delay continuous modulation is smooth without integer-step glitches" {
  let sample_rate = @dsp.SampleRate(48000.0)
  let osc = @dsp.Oscillator()
  let lfo = @dsp.Oscillator()
  let tone_step = @dsp.PhaseStep::from_hz(220.0, sample_rate)
  let lfo_step = @dsp.PhaseStep::from_hz(1.5, sample_rate)
  let frac = fractional_delay_line(512, 120.0)
  let int_line = delay_line(512, 120)

  let mut prev_frac = 0.0F
  let mut prev_int = 0.0F
  let mut max_frac_delta = 0.0F
  let mut max_int_delta = 0.0F

  // Warm up so both lines are filled with the sine tone.
  for i in 0..<2048 {
    let x = osc.tick_sine(step=tone_step)
    let mod_delay = 120.0 + 40.0 * lfo.tick_sine(step=lfo_step).to_double()
    let y_frac = frac.tick_with_delay(x, mod_delay)
    int_line.set_delay_samples(
      @dsp.DelaySamples::from_valid(
        samples=mod_delay.floor().to_int(),
        capacity=512,
      ),
    )
    let y_int = int_line.tick(x)
    if i >= 256 {
      let df = (y_frac - prev_frac).abs()
      let di = (y_int - prev_int).abs()
      if df > max_frac_delta {
        max_frac_delta = df
      }
      if di > max_int_delta {
        max_int_delta = di
      }
    }
    prev_frac = y_frac
    prev_int = y_int
  }

  // Smoothly modulated fractional delay has strictly smaller max sample jump
  // than integer-stepped delay, and stays well below 0.05 for a 220 Hz sine at 48 kHz.
  assert_true(max_frac_delta < 0.05)
  assert_true(max_frac_delta < max_int_delta)
}

///|
test "fractional delay bounded feedback remains finite and decays" {
  for fb in [0.99, -0.99, 0.5] {
    for d in [0.5, 1.5, 4.75] {
      let delay = fractional_delay_line(16, d, feedback=fb)
      let mut peak = 0.0F
      let mut tail_peak = 0.0F
      for i in 0..<4000 {
        let input : Float = if i == 0 { 1.0 } else { 0.0 }
        let out = delay.tick(input)
        assert_true(out.is_finite())
        let a = out.abs()
        if a > peak {
          peak = a
        }
        if i >= 3500 && a > tail_peak {
          tail_peak = a
        }
      }
      assert_true(peak <= 1.0 + 1.0e-9)
      assert_true(tail_peak < 0.01)
    }
  }
}

///|
test "fractional delay process and process_modulated respect slice length" {
  let buf = @dsp.AudioBuffer::filled(6, init=1.0)
  let delay = fractional_delay_line(8, 1.5)
  delay.process(buf.mut_view(end=4))
  // First 4 samples processed: input=[1,1,1,1] at d=1.5 -> [0.0, 0.5, 1.0, 1.0]
  assert_eq(buf.get(0), 0.0)
  assert_true((buf.get(1) - 0.5).abs() < 1.0e-12)
  assert_true((buf.get(2) - 1.0).abs() < 1.0e-12)
  assert_true((buf.get(3) - 1.0).abs() < 1.0e-12)
  // Tail beyond slice is untouched.
  assert_eq(buf.get(4), 1.0)
  assert_eq(buf.get(5), 1.0)

  // process_modulated with shorter delay buffer uses min length and zeroes tail.
  let mod_delay = fractional_delay_line(8, 1.0)
  let sig = @dsp.AudioBuffer::adopt([1.0, 2.0, 3.0, 4.0, 5.0])
  let delays = @dsp.AudioBuffer::adopt([0.0, 1.0, 1.5])
  mod_delay.process_modulated(sig.mut_view(), delays.as_view())
  // i=0: d=0.0 -> 1.0 (writes 1.0)
  // i=1: d=1.0 -> 1.0 (writes 2.0)
  // i=2: d=1.5 -> 0.5*2.0 + 0.5*1.0 = 1.5 (writes 3.0)
  // i=3,4: zeroed
  assert_eq(sig.get(0), 1.0)
  assert_eq(sig.get(1), 1.0)
  assert_true((sig.get(2) - 1.5).abs() < 1.0e-12)
  assert_eq(sig.get(3), 0.0)
  assert_eq(sig.get(4), 0.0)
}

///|
test "fractional delay copy_state_from preserves destination settings and storage isolation" {
  let old = fractional_delay_line(8, 1.0)
  let next = fractional_delay_line(8, 2.5, feedback=0.5)
  for sample in [1.0F, 2.0, 3.0, 4.0] {
    old.write(sample)
  }
  assert_true(next.copy_state_from(old))
  // Modifying old must not affect next.
  for _ in 0..<16 {
    old.write(99.0)
  }
  assert_eq(next.delay_samples(), 2.5)
  assert_eq(next.feedback(), 0.5)
  // History in next is [1, 2, 3, 4], so d=2.5 reads 0.5*3 + 0.5*2 = 2.5.
  assert_true((next.read(2.5) - 2.5).abs() < 1.0e-12)
  let incompatible = fractional_delay_line(4, 1.0)
  assert_false(incompatible.copy_state_from(next))
  assert_eq(incompatible.read(1.0), 0.0)
}

///|
struct PhysicalFractionalReference {
  mut history : Array[Float]
  capacity : Int32
  feedback : Double
}

///|
fn new_physical_fractional_reference(
  capacity : Int32,
  feedback : Double,
) -> PhysicalFractionalReference {
  { history: [], capacity, feedback, }
}

///|
fn physical_fractional_history_at(
  reference : PhysicalFractionalReference,
  offset : Int32,
) -> Double {
  let len = reference.history.length()
  if len >= offset {
    reference.history[len - offset].to_double()
  } else {
    0.0
  }
}

///|
fn physical_fractional_read(
  reference : PhysicalFractionalReference,
  delay_samples : Double,
) -> Double {
  if !@dsp.is_finite(delay_samples) {
    return 0.0
  }
  let max_delay = reference.capacity.to_double()
  let clamped = if delay_samples < 1.0 {
    1.0
  } else if delay_samples > max_delay {
    max_delay
  } else {
    delay_samples
  }
  let base = clamped.floor().to_int()
  let frac = clamped - base.to_double()
  let s0 = physical_fractional_history_at(reference, base)
  if frac == 0.0 || base >= reference.capacity {
    s0
  } else {
    let s1 = physical_fractional_history_at(reference, base + 1)
    s0 + frac * (s1 - s0)
  }
}

///|
fn physical_fractional_tick(
  reference : PhysicalFractionalReference,
  input : Double,
  delay_samples : Double,
) -> Double {
  if !@dsp.is_finite(delay_samples) {
    reference.history.push(Float::from_double(input))
    return 0.0
  }
  if delay_samples <= 0.0 {
    reference.history.push(Float::from_double(input))
    return input
  }
  if delay_samples < 1.0 {
    let s1 = physical_fractional_history_at(reference, 1)
    let output = input + delay_samples * (s1 - input)
    reference.history.push(
      Float::from_double(input + delay_samples * s1 * reference.feedback),
    )
    return output
  }
  let output = physical_fractional_read(reference, delay_samples)
  reference.history.push(
    Float::from_double(input + output * reference.feedback),
  )
  output
}

///|
test "property: integer offsets match DelayLine across feedback and reset for audio-range inputs" {
  @qc.quick_check_fn((input : (UInt32, UInt32, UInt32, Array[Int32])) => {
    let (raw_cap, raw_delay, raw_fb, raw_samples) = input
    let capacity = (raw_cap % 16U).reinterpret_as_int() + 1
    let delay_len = (raw_delay % (capacity.reinterpret_as_uint() + 1U)).reinterpret_as_int()
    let fb_step = (raw_fb % 199U).reinterpret_as_int() - 99
    let feedback = fb_step.to_double() / 100.0
    let fb = @dsp.FeedbackAmount::from_valid(feedback)
    let int_line = @dsp.DelayLine(
      @dsp.DelaySamples::from_valid(samples=delay_len, capacity~),
      feedback=fb,
    )
    let frac_line = @dsp.FractionalDelayLine(
      @dsp.FractionalDelaySamples::from_valid(
        samples=delay_len.to_double(),
        capacity~,
      ),
      feedback=fb,
    )
    let int_ref = new_physical_delay_reference(delay_len, feedback)
    let limit = if raw_samples.length() > 48 {
      48
    } else {
      raw_samples.length()
    }
    for i in 0..<limit {
      let x = Float::from_int(raw_samples[i] % 1000) / 1000.0
      let y_int = int_line.tick(x)
      let y_frac = frac_line.tick(x)
      if y_int != physical_reference_tick(int_ref, x) || y_frac != y_int {
        return false
      }
      if i == limit / 2 {
        int_line.reset()
        frac_line.reset()
        physical_reference_reset(int_ref)
      }
    }
    true
  })
}

///|
test "property: fractional delay matches unbounded physical reference across wraps and resets" {
  @qc.quick_check_fn((input : (UInt32, UInt32, Array[(Int32, UInt32)])) => {
    let (raw_cap, raw_fb, ops) = input
    let capacity = (raw_cap % 12U).reinterpret_as_int() + 1
    let fb_step = (raw_fb % 199U).reinterpret_as_int() - 99
    let feedback = fb_step.to_double() / 100.0
    let fb = @dsp.FeedbackAmount::from_valid(feedback)
    let actual = @dsp.FractionalDelayLine(
      @dsp.FractionalDelaySamples::from_valid(samples=0.0, capacity~),
      feedback=fb,
    )
    let reference = new_physical_fractional_reference(capacity, feedback)
    let limit = if ops.length() > 64 { 64 } else { ops.length() }
    for i in 0..<limit {
      let (raw_x, raw_d) = ops[i]
      if raw_d % 17U == 0U {
        actual.reset()
        reference.history = []
      } else {
        let x = Float::from_int(raw_x % 1000) / 1000.0
        // Span from 0.0 up to capacity + 0.5 to exercise sub-sample, interior, and clamp.
        let d = (raw_d % (capacity * 8 + 5).reinterpret_as_uint()).to_double() /
          8.0
        let y_actual = actual.tick_with_delay(x, d)
        let y_ref = physical_fractional_tick(reference, x.to_double(), d)
        if y_actual != Float::from_double(y_ref) {
          return false
        }
        // Also verify standalone read at another tap without advancing write state.
        let tap = (raw_d % (capacity * 4 + 4).reinterpret_as_uint()).to_double() /
          4.0
        let r_actual = actual.read(tap)
        let r_ref = physical_fractional_read(reference, tap)
        if r_actual != Float::from_double(r_ref) {
          return false
        }
      }
    }
    true
  })
}

///|
test "property: arbitrary delay modulation and NaN/Inf always yield finite outputs" {
  @qc.quick_check_fn((input : (UInt32, Array[(Int32, UInt64)])) => {
    let (raw_cap, pairs) = input
    let capacity = (raw_cap % 16U).reinterpret_as_int() + 1
    let line = @dsp.FractionalDelayLine(
      @dsp.FractionalDelaySamples::from_valid(samples=0.5, capacity~),
      feedback=@dsp.FeedbackAmount::from_valid(0.5),
    )
    let limit = if pairs.length() > 48 { 48 } else { pairs.length() }
    for i in 0..<limit {
      let (raw_x, raw_d_bits) = pairs[i]
      let x = Float::from_int(raw_x % 1000) / 1000.0
      let d = raw_d_bits.reinterpret_as_double()
      let y = line.tick_with_delay(x, d)
      let r = line.read(d)
      if !y.is_finite() || !r.is_finite() {
        return false
      }
    }
    true
  })
}

///|
test "fractional delay guards against NaN/Inf feedback poisoning and extreme interpolation overflow" {
  let nan = 0.0F / 0.0
  let pos_inf = 1.0F / 0.0
  let neg_inf = -1.0F / 0.0

  // Direct write sanitizes non-finite values so subsequent reads stay finite.
  let direct = fractional_delay_line(4, 1.5, feedback=0.9)
  direct.write(1.0)
  direct.write(nan)
  direct.write(pos_inf)
  direct.write(neg_inf)
  assert_eq(direct.read(1.0), 0.0)
  assert_eq(direct.read(1.5), 0.0)
  assert_true((direct.read(3.5) - 0.5).abs() < 1.0e-12)

  // Non-finite input in tick_with_delay across all delay regimes must not poison feedback.
  for poison in [nan, pos_inf, neg_inf] {
    for d in [0.0, 0.5, 1.5, @double.not_a_number] {
      let line = fractional_delay_line(4, 1.5, feedback=0.9)
      ignore(line.tick_with_delay(0.5, 1.5))
      ignore(line.tick_with_delay(poison, d))
      for _ in 0..<16 {
        let y = line.tick_with_delay(0.0, 1.5)
        assert_true(y.is_finite())
      }
      assert_true(line.read(1.5).is_finite())
    }
  }

  // Finite binary32 endpoints have a finite sub-sample interpolation even
  // when their difference cannot be represented in binary32.
  let huge = fractional_delay_line(4, 1.5, feedback=0.9)
  huge.write(3.4e38)
  assert_eq(huge.tick_with_delay(-3.4e38, 0.5), 0.0)
}

///|
test "fractional delay widens large finite taps and sanitizes overflowing feedback writes" {
  let line = fractional_delay_line(2, 1.0, feedback=0.5)
  line.write(2.0e38)
  line.write(-2.0e38)
  // Both taps fit in binary32, but their difference does not.
  assert_eq(line.read(1.5), 0.0)

  line.write(3.0e38)
  assert_eq(line.tick(3.0e38), 3.0e38)
  // Only the feedback sum overflows; zero the new slot, not the output.
  assert_eq(line.read(1.0), 0.0)
}

///|
test "fractional delay copy_state_from preserves reset valid-history state" {
  let source = fractional_delay_line(4, 1.5, feedback=0.5)
  let dest = fractional_delay_line(4, 2.5, feedback=0.25)
  for v in [10.0F, 20.0, 30.0, 40.0, 50.0] {
    source.write(v)
    dest.write(v)
  }
  source.reset()
  assert_true(dest.copy_state_from(source))
  assert_eq(dest.read(1.0), 0.0)
  assert_eq(dest.read(1.5), 0.0)
  assert_eq(dest.read(4.0), 0.0)
  dest.write(2.0)
  assert_true((dest.read(1.5) - 1.0).abs() < 1.0e-12)
}
