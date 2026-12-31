///|
/// Measure the fundamental frequency of an impulse-excited `Comb` resonator by
/// maximizing the Hann-windowed DTFT magnitude around `target_hz` via
/// golden-section search (accurate to < 0.05 cents even for pure impulse trains).
fn measure_comb_pitch_hz(
  target_hz : Double,
  sample_rate_hz : Double,
  decay_s~ : Double,
  damp~ : Double,
) -> Double {
  let sr = try! @dsp.SampleRate(sample_rate_hz)
  let comb = @dsp.Comb(sr)
  let p_f = Float::from_double(target_hz)
  let dec_f = Float::from_double(decay_s)
  let damp_f = Float::from_double(damp)
  let expected_period = sample_rate_hz / target_hz
  let warmup = (expected_period * 4.0).ceil().to_int().max(256)
  let window = (expected_period * 16.0).ceil().to_int().max(2048)
  for i in 0..<warmup {
    let exc : Float = if i == 0 { 1.0 } else { 0.0 }
    ignore(comb.tick(exc, pitch_hz=p_f, decay_s=dec_f, damp=damp_f))
  }
  let buf = FixedArray::make(window, 0.0)
  let inv_n = 2.0 * @math.PI / window.to_double()
  for i in 0..<window {
    let w = 0.5 * (1.0 - @math.cos(inv_n * i.to_double()))
    buf[i] = comb
      .tick(0.0, pitch_hz=p_f, decay_s=dec_f, damp=damp_f)
      .to_double() *
      w
  }
  let power_at = (freq_hz : Double) => {
    let step = 2.0 * @math.PI * freq_hz / sample_rate_hz
    let mut re = 0.0
    let mut im = 0.0
    for i in 0..<window {
      let angle = step * i.to_double()
      let s = buf[i]
      re += s * @math.cos(angle)
      im -= s * @math.sin(angle)
    }
    re * re + im * im
  }
  // Golden-section search in [target_hz * 0.98, target_hz * 1.02] (~±35 cents).
  let mut lo = target_hz * 0.98
  let mut hi = target_hz * 1.02
  let phi = 0.6180339887498949
  let mut x1 = hi - phi * (hi - lo)
  let mut x2 = lo + phi * (hi - lo)
  let mut f1 = power_at(x1)
  let mut f2 = power_at(x2)
  for _ in 0..<24 {
    if f1 < f2 {
      lo = x1
      x1 = x2
      f1 = f2
      x2 = lo + phi * (hi - lo)
      f2 = power_at(x2)
    } else {
      hi = x2
      x2 = x1
      f2 = f1
      x1 = hi - phi * (hi - lo)
      f1 = power_at(x1)
    }
  }
  0.5 * (lo + hi)
}

///|
fn cents_error(measured_hz : Double, target_hz : Double) -> Double {
  1200.0 * @math.log2(measured_hz / target_hz)
}

///|
test "Comb tunes within 2 cents across C2 to C6 at 48 kHz and 44.1 kHz" {
  // C2, A2, C3, E3, A3, C4, A4, C5, G5, C6
  let pitches = [
    65.4064, 110.0, 130.8128, 164.8138, 220.0, 261.6256, 440.0, 523.2511, 783.9909,
    1046.5023,
  ]
  for sr in [48000.0, 44100.0] {
    for damp in [0.0, 0.5, 1.0] {
      for target in pitches {
        let measured = measure_comb_pitch_hz(target, sr, decay_s=2.0, damp~)
        let err = cents_error(measured, target).abs()
        assert_true(err < 2.0)
      }
    }
  }
}

///|
test "Comb reset clears delay and filter state with zero bleed" {
  let sr = try! @dsp.SampleRate(48000.0)
  let comb = @dsp.Comb(sr)
  // Ring a loud C2 note into the buffer.
  for i in 0..<2000 {
    let exc : Float = if i < 64 { 0.9 } else { 0.0 }
    ignore(comb.tick(exc, pitch_hz=65.4, decay_s=5.0, damp=0.3))
  }
  assert_false(comb.is_silent())
  // Reset and feed silence: output must be identically 0.0.
  comb.reset()
  assert_true(comb.is_silent())
  for _ in 0..<1024 {
    let out = comb.tick(0.0, pitch_hz=440.0, decay_s=2.0, damp=0.5)
    assert_eq(out, (0.0 : Float))
  }
  assert_true(comb.is_silent())
}

///|
test "Comb becomes silent after decay completes" {
  let sr = try! @dsp.SampleRate(48000.0)
  let comb = @dsp.Comb(sr)
  ignore(comb.tick(1.0, pitch_hz=440.0, decay_s=0.05, damp=0.5))
  assert_false(comb.is_silent())
  // 0.2 seconds at 48 kHz = 9600 samples (> 4x T60, well below -100 dB).
  for _ in 0..<9600 {
    ignore(comb.tick(0.0, pitch_hz=440.0, decay_s=0.05, damp=0.5))
  }
  assert_true(comb.is_silent())
}

///|
test "Comb stays finite and bounded under NaN, Inf, and extreme parameters" {
  let sr = try! @dsp.SampleRate(48000.0)
  let comb = @dsp.Comb(sr)
  let nan = @float.not_a_number
  let inf = @float.infinity
  let cases : Array[(Float, Float, Float, Float)] = [
    (1.0, nan, 1.0, 0.5),
    (1.0, inf, 1.0, 0.5),
    (1.0, -100.0, 1.0, 0.5),
    (1.0, 440.0, nan, 0.5),
    (1.0, 440.0, inf, 0.5),
    (1.0, 440.0, -5.0, 0.5),
    (1.0, 440.0, 30.0, nan),
    (1.0, 440.0, 30.0, 10.0),
    (nan, 440.0, 1.0, 0.5),
    (inf, 440.0, 1.0, 0.5),
  ]
  for c in cases {
    let (inp, p, dec, d) = c
    for _ in 0..<64 {
      let out = comb.tick(inp, pitch_hz=p, decay_s=dec, damp=d)
      assert_true(out.is_finite())
    }
  }
}

///|
test "Comb capacity at 48 kHz is compact (~1024 samples)" {
  let sr = try! @dsp.SampleRate(48000.0)
  let comb = @dsp.Comb(sr)
  assert_true(comb.max_delay_samples() <= 1024)
  assert_true(comb.max_delay_samples() >= 960)
}

///|
test "Comb stays finite and strictly bounded under rapid pitch modulation" {
  let sr = try! @dsp.SampleRate(48000.0)
  let pairs : Array[(Float, Float)] = [
    (477.56, 480.0),
    (10643.0, 12000.0),
    (50.0, 12000.0),
  ]
  for pair in pairs {
    let (p0, p1) = pair
    let comb = @dsp.Comb(sr)
    for i in 0..<48000 {
      let p = if i % 2 == 0 { p0 } else { p1 }
      let y = comb.tick(
        if i == 0 {
          1.0
        } else {
          0.0
        },
        pitch_hz=p,
        decay_s=1.0,
        damp=0.0,
      )
      assert_true(y.is_finite())
      // Convex interpolation + damping + gain < 1 guarantees |y| <= 1 for a unit impulse.
      assert_true(y.abs() <= 1.001)
    }
  }
}

///|
test "Comb::is_silent stays false when pitch drops after excitation" {
  let sr = try! @dsp.SampleRate(48000.0)
  let comb = @dsp.Comb(sr)
  let y0 = comb.tick(1.0, pitch_hz=1000.0, decay_s=1.0, damp=0.0)
  assert_true(y0.abs() > 0.9)
  let mut max_echo : Float = 0.0
  for i in 1..<1024 {
    let y = comb.tick(0.0, pitch_hz=50.0, decay_s=1.0, damp=0.0)
    if i == 64 {
      assert_false(comb.is_silent())
    }
    if y.abs() > max_echo {
      max_echo = y.abs()
    }
  }
  assert_true(max_echo > 0.8)
  assert_false(comb.is_silent())
}
