// The edges of a saw, a square and a pulse: rounded over the distance the
// read position moves in a sample.

///|
/// What the tests below play: the two waveforms that jump, and the pulse.
priv enum Jumping {
  Wave(@dsp.Waveform)
  PulseOf(@dsp.PulseWidth)
}

///|
fn Jumping::tick(
  self : Jumping,
  osc : @dsp.Oscillator,
  step : @dsp.PhaseStep,
) -> Float {
  match self {
    Wave(waveform) => osc.tick_waveform(waveform~, step~)
    PulseOf(width) => osc.tick_pulse(step~, width~)
  }
}

///|
/// The value `x` turns into the wave, its edges sharp.
fn Jumping::sharp(self : Jumping, x : Double) -> Double {
  match self {
    Wave(Saw) => 2.0 * x - 1.0
    Wave(_) => if x < 0.5 { 1.0 } else { -1.0 }
    PulseOf(width) => if x < width.value() { 1.0 } else { -1.0 }
  }
}

///|
fn jumping(width : @dsp.PulseWidth) -> Array[Jumping] {
  [Wave(Saw), Wave(Square), PulseOf(width)]
}

///|
test "a pulse half a turn wide is the square" {
  @qc.quick_check_fn((steps : Array[Int32]) => {
    let square = @dsp.Oscillator()
    let pulse = @dsp.Oscillator()
    steps.all(units => {
      let step = units_step(units)
      pulse.tick_pulse(step~, width=@dsp.PulseWidth::center()) ==
      square.tick_waveform(waveform=Square, step~)
    })
  })
}

///|
test "an edge is as wide as the read position moves" {
  let still = units_step(0)
  let read = (osc : @dsp.Oscillator, offset : Float) => {
    osc.tick_waveform_offset(
      waveform=Saw,
      step=still,
      phase_offset_turns=offset,
    )
  }
  // From 1/8 before the edge to 1/8 after it is 1/4: each side is half the
  // width from the edge, where rounding takes 1/4 off the jump.
  let up = @dsp.Oscillator()
  assert_eq(read(up, -0.125), 0.75)
  assert_eq(read(up, 0.125), -0.75 + 0.25)
  let down = @dsp.Oscillator()
  assert_eq(read(down, 0.125), -0.75)
  assert_eq(read(down, -0.125), 0.75 - 0.25)
  // It stands still there: the edge is sharp.
  assert_eq(read(down, -0.125), 0.75)
  // A step that takes back what the offset adds is no movement either.
  let held = @dsp.Oscillator()
  ignore(held.tick_waveform(waveform=Saw, step=units_step(1 << 29)))
  assert_eq(
    held.tick_waveform_offset(
      waveform=Saw,
      step=units_step(1 << 29),
      phase_offset_turns=-0.125,
    ),
    -1.0,
  )
}

///|
test "a sample with no position leaves the edges as they were" {
  let plain = @dsp.Oscillator()
  let spoilt = @dsp.Oscillator()
  let step = units_step(1 << 28)
  for osc in [plain, spoilt] {
    ignore(
      osc.tick_waveform_offset(waveform=Saw, step~, phase_offset_turns=0.25),
    )
  }
  for bad in [@float.not_a_number, @float.infinity, @float.neg_infinity] {
    ignore(
      plain.tick_waveform_offset(waveform=Saw, step~, phase_offset_turns=0.25),
    )
    assert_true(
      spoilt
      .tick_waveform_offset(waveform=Saw, step~, phase_offset_turns=bad)
      .is_nan(),
    )
  }
  for _ in 0..<32 {
    assert_eq(
      spoilt.tick_waveform(waveform=Saw, step~),
      plain.tick_waveform(waveform=Saw, step~),
    )
  }
}

///|
/// Compute the exact DFT power spectrum at bin `k` for a real signal `samples`
/// of length `n`: `|X[k]|^2 / n^2`.
fn dft_bin_power(samples : FixedArray[Float], k : Int32) -> Double {
  let n = samples.length()
  let two_pi_k_over_n = 2.0 * @math.PI * k.to_double() / n.to_double()
  let mut re = 0.0
  let mut im = 0.0
  for i in 0..<n {
    let angle = two_pi_k_over_n * i.to_double()
    let x = samples[i].to_double()
    re = re + x * @math.cos(angle)
    im = im - x * @math.sin(angle)
  }
  let scale = n.to_double() * n.to_double()
  (re * re + im * im) / scale
}

///|
/// The power at no multiple of `k0` turns in `samples`, over the power at one,
/// in decibels. `k0` must have no factor in common with the length, so that no
/// folded harmonic lands on a true one, and whole turns leave no leakage.
fn wrong_tones_db(samples : FixedArray[Float], k0 : Int32) -> Double {
  let n = samples.length()
  let half = n / 2
  let mut harmonic = 0.0
  let mut alias_energy = 0.0
  for k in 1..<=half {
    let power = dft_bin_power(samples, k)
    // Scale non-Nyquist positive-frequency bins by 2 for one-sided power.
    let one_sided = if k == half { power } else { 2.0 * power }
    if k % k0 == 0 {
      harmonic = harmonic + one_sided
    } else {
      alias_energy = alias_energy + one_sided
    }
  }
  10.0 * @math.log10(alias_energy / harmonic)
}

///|
test "a rounded edge has wrong tones at least 13 dB below a sharp one" {
  let n = 512
  for k0 in [19, 37, 47, -47] {
    let step = @dsp.PhaseStep::from_hz(
      k0.to_double(),
      @dsp.SampleRate(n.to_double()),
    )
    for wave in jumping(@dsp.PulseWidth(0.25)) {
      let osc = @dsp.Oscillator()
      let rounded = FixedArray::makei(n, _ => wave.tick(osc, step))
      let sharp = FixedArray::makei(n, i => {
        let turned = (k0 * i % n + n) % n
        Float::from_double(wave.sharp(turned.to_double() / n.to_double()))
      })
      assert_true(
        wrong_tones_db(rounded, k0.abs()) <
        wrong_tones_db(sharp, k0.abs()) - 13.0,
      )
      // Rounding keeps the average.
      guard wave is PulseOf(width) else { continue }
      let mean = rounded.iter().fold(init=0.0, (sum, x) => sum + x.to_double()) /
        n.to_double()
      assert_true((mean - (2.0 * width.value() - 1.0)).abs() < 0.01)
    }
  }
}

///|
/// The two-sample PolyBLEP residual of a rising unit step, `t` turns past
/// it (in [0, 1)), for a step of `dt` turns, in `Double`.
fn reference_residual(t : Double, dt : Double) -> Double {
  if t < dt {
    let u = t / dt
    2.0 * u - u * u - 1.0
  } else if t > 1.0 - dt {
    let u = (1.0 - t) / dt
    (1.0 - u) * (1.0 - u)
  } else {
    0.0
  }
}

///|
/// The wave in `Double` at phase `x`, its edges rounded for a movement of
/// `dt`, all whole units of 2⁻³² turn, so every difference here is exact.
fn Jumping::reference(self : Jumping, x : Double, dt : Double) -> Double {
  let past = (edge : Double) => {
    let t = x - edge
    if t < 0.0 {
      t + 1.0
    } else {
      t
    }
  }
  let pulse = (edge : Double) => {
    self.sharp(x) +
    reference_residual(x, dt) -
    reference_residual(past(edge), dt)
  }
  match self {
    Wave(Saw) => self.sharp(x) - reference_residual(x, dt)
    Wave(_) => pulse(0.5)
    PulseOf(width) => pulse(width.value())
  }
}

///|
/// Whether every waveform read at phase `x` with step `step` and width `pw`
/// is in [-1, 1] and within its rounding bound of the `Double` reference.
/// Each residual rounds its two distances and their ratio (relative 2⁻²⁴
/// each), through a slope of at most 2, then three operations of values at
/// most 1: within 10·2⁻²⁴. A saw adds its ramp (2⁻²⁵) and one
/// subtraction; a pulse adds two more residual sums of values at most 2.
/// So every waveform is within 26·2⁻²⁴.
fn reads_edges(x : UInt32, step : Int32, pw : @dsp.PulseWidth) -> Bool {
  let dt = step.abs().to_double() * 0x1.0p-32
  let dt = if step == -2147483648 { 0.5 } else { dt }
  jumping(pw).all(wave => {
    let osc = at_phase(x)
    let out = wave.tick(osc, units_step(step))
    let expected = wave.reference(x.to_double() * 0x1.0p-32, dt)
    out >= -1.0 &&
    out <= 1.0 &&
    (out.to_double() - expected).abs() <= 26.0 * 0x1.0p-24
  })
}

///|
test "prop: every rounded edge is within its bound of the Double reference" {
  @qc.quick_check_fn(
    (input : (UInt32, Int32, UInt32, UInt32)) => {
      let (bits, step, width_bits, near) = input
      let pw = @dsp.PulseWidth::clamped(
        0.01 + (width_bits % 98001U).to_double() / 100000.0,
      )
      let w = (pw.value() * 0x1.0p32).to_int64().to_int().reinterpret_as_uint()
      let dt = if step == -2147483648 {
        2147483648U
      } else {
        step.abs().reinterpret_as_uint()
      }
      // Phases within a step of an edge, where the residuals act.
      let offset = if dt == 0U { 0U } else { near % (dt + 1U) }
      let x = match bits % 5U {
        0U => bits
        1U => offset
        2U => 0U - offset
        3U => w + offset
        _ => w - offset
      }
      reads_edges(x, step, pw)
    },
    max_success=5000,
  )
}

///|
test "every edge is within its bound at the extreme steps" {
  let widths = [
    @dsp.PulseWidth(@dsp.PulseWidth::min()),
    @dsp.PulseWidth::center(),
    @dsp.PulseWidth(@dsp.PulseWidth::max()),
  ]
  for step in [0, 1, -1, 2147483647, -2147483648, 4800000, -4800000] {
    for pw in widths {
      let w = (pw.value() * 0x1.0p32).to_int64().to_int().reinterpret_as_uint()
      for x in [0U, 1U, 0U - 1U, w, w - 1U, w + 1U, 2147483648U] {
        assert_true(reads_edges(x, step, pw))
      }
    }
  }
}

///|
test "prop: the same offset at every sample is that phase" {
  @qc.quick_check_fn((input : (UInt32, Array[Int32], Int32)) => {
    let (x, steps, k) = input
    // k · 2⁻²⁴ turn, |k| < 2²³, converts to exactly k · 2⁸ units.
    let k = k % 8388608
    let phase_offset_turns = Float::from_int(k) * 0x1.0p-24
    [@dsp.Waveform::Saw, Square].all(waveform => {
      let offset = @dsp.Oscillator()
      ignore(
        offset.tick_waveform_offset(
          waveform~,
          step=units_step(x.reinterpret_as_int()),
          phase_offset_turns~,
        ),
      )
      let moved = at_phase(x + (k.reinterpret_as_uint() << 8))
      steps.all(units => {
        let step = units_step(units)
        offset.tick_waveform_offset(waveform~, step~, phase_offset_turns~) ==
        moved.tick_waveform(waveform~, step~)
      })
    })
  })
}
