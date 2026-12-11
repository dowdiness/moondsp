///|
fn bl_at_48k(freq_hz : Double) -> @dsp.PhaseStep raise {
  @dsp.PhaseStep(freq_hz, @dsp.SampleRate(48000.0))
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
/// Partition non-DC DFT energy into true harmonic bins (`m * k0 < n / 2`) and
/// aliased bins (all other bins in `1..=n/2`). Requires `gcd(k0, n) == 1` so
/// aliased harmonics never collide with true harmonic bins and integer cycles
/// eliminate spectral leakage.
fn harmonic_and_alias_energy(
  samples : FixedArray[Float],
  k0 : Int32,
) -> (Double, Double) {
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
  (harmonic, alias_energy)
}

///|
test "PulseWidth validates bounds and rejects out-of-range or non-finite values" {
  assert_eq(@dsp.min_pulse_width(), 0.01)
  assert_eq(@dsp.max_pulse_width(), 0.99)
  assert_eq(@dsp.PulseWidth::center().value(), 0.5)
  assert_eq(@dsp.PulseWidth(0.01).value(), 0.01)
  assert_eq(@dsp.PulseWidth(0.5).value(), 0.5)
  assert_eq(@dsp.PulseWidth(0.99).value(), 0.99)
  assert_true(@dsp.is_pulse_width(0.5))
  assert_false(@dsp.is_pulse_width(0.0))
  assert_false(@dsp.is_pulse_width(1.0))
  assert_false(@dsp.is_pulse_width(@double.not_a_number))

  for
    bad in [
      0.0, 0.0099, 0.9901, 1.0, -0.5, 2.0, @double.not_a_number, @double.infinity,
      @double.neg_infinity,
    ] {
    let res : Result[@dsp.PulseWidth, Error] = Ok(@dsp.PulseWidth(bad)) catch {
      e => Err(e)
    }
    assert_true(res is Err(@dsp.DspValueError::InvalidPulseWidth(_)))
  }
}

///|
test "PulseWidth::clamped and PulseWidth::from_valid handle edge inputs" {
  assert_eq(@dsp.PulseWidth::from_valid(0.25).value(), 0.25)
  assert_eq(@dsp.PulseWidth::clamped(0.5).value(), 0.5)
  assert_eq(@dsp.PulseWidth::clamped(0.0).value(), @dsp.min_pulse_width())
  assert_eq(@dsp.PulseWidth::clamped(-5.0).value(), @dsp.min_pulse_width())
  assert_eq(
    @dsp.PulseWidth::clamped(@double.neg_infinity).value(),
    @dsp.min_pulse_width(),
  )
  assert_eq(@dsp.PulseWidth::clamped(1.0).value(), @dsp.max_pulse_width())
  assert_eq(@dsp.PulseWidth::clamped(5.0).value(), @dsp.max_pulse_width())
  assert_eq(
    @dsp.PulseWidth::clamped(@double.infinity).value(),
    @dsp.max_pulse_width(),
  )
  assert_eq(@dsp.PulseWidth::clamped(@double.not_a_number).value(), 0.5)
}

///|
test "panic PulseWidth::from_valid aborts on out-of-range value" {
  ignore(@dsp.PulseWidth::from_valid(0.0))
}

///|
test "PulseWidth works with ParamSmoother" {
  let sr = @dsp.SampleRate(48000.0)
  let smoothing = @dsp.SmoothingTime(0.001, sr)
  let smoother = @dsp.ParamSmoother(@dsp.PulseWidth(0.1), smoothing~)
  smoother.set_target(@dsp.PulseWidth(0.9))
  let mut prev = smoother.current().value()
  for _ in 0..<2000 {
    let cur = smoother.tick().value()
    assert_true(cur >= prev)
    assert_true(@dsp.is_pulse_width(cur))
    prev = cur
  }
  assert_eq(smoother.current(), @dsp.PulseWidth(0.9))
}

///|
test "50% pulse is bit-for-bit identical to square across frequencies" {
  let freqs : Array[Double] = [
    0.0, 55.0, 440.0, 3000.0, 12000.0, 23500.0, 24000.0, -440.0, -12000.0,
  ]
  for freq in freqs {
    let step = bl_at_48k(freq)
    let sq = @dsp.BandLimitedOscillator()
    let pl = @dsp.BandLimitedOscillator()
    let wf_sq = @dsp.BandLimitedOscillator()
    let wf_pl = @dsp.BandLimitedOscillator()
    for _ in 0..<128 {
      let a = sq.tick_square(step~)
      let b = pl.tick_pulse(step~, pulse_width=@dsp.PulseWidth::center())
      let c = wf_sq.tick_waveform(
        waveform=@dsp.BandLimitedWaveform::Square,
        step~,
      )
      let d = wf_pl.tick_waveform(
        waveform=@dsp.BandLimitedWaveform::Pulse,
        step~,
        pulse_width=@dsp.PulseWidth::center(),
      )
      assert_eq(a, b)
      assert_eq(a, c)
      assert_eq(a, d)
    }
    assert_eq(sq.phase(), pl.phase())
  }
}

///|
test "reset is deterministic and copy_state_from isolates runtime objects" {
  let step = bl_at_48k(440.0)
  let pw = @dsp.PulseWidth(0.3)
  let osc = @dsp.BandLimitedOscillator()
  let first : FixedArray[Float] = FixedArray::make(64, 0.0)
  for i in 0..<64 {
    first[i] = osc.tick_pulse(step~, pulse_width=pw)
  }
  assert_true(osc.phase() > 0.0)

  // Copy state into a second oscillator before resetting the first.
  let clone = @dsp.BandLimitedOscillator()
  clone.copy_state_from(osc)
  assert_eq(clone.phase(), osc.phase())
  let next_from_orig = osc.tick_saw(step~)
  let next_from_clone = clone.tick_saw(step~)
  assert_eq(next_from_orig, next_from_clone)

  // Resetting the first oscillator must reproduce the exact first run and
  // leave `clone` untouched.
  let clone_phase = clone.phase()
  osc.reset()
  assert_eq(osc.phase(), 0.0)
  assert_eq(clone.phase(), clone_phase)
  for i in 0..<64 {
    assert_eq(osc.tick_pulse(step~, pulse_width=pw), first[i])
  }
}

///|
test "process methods match tick methods and zero-pad beyond block_size" {
  let sr = @dsp.SampleRate(48000.0)
  let ctx = @dsp.DspContext(sample_rate=sr, block_size=16)
  let step = @dsp.PhaseStep(1234.5, sr)
  let pw = @dsp.PulseWidth(0.25)

  let waveforms : Array[@dsp.BandLimitedWaveform] = [
    @dsp.BandLimitedWaveform::Saw,
    @dsp.BandLimitedWaveform::Square,
    @dsp.BandLimitedWaveform::Pulse,
  ]
  for waveform in waveforms {
    let osc_proc = @dsp.BandLimitedOscillator()
    let osc_tick = @dsp.BandLimitedOscillator()
    let buf = @dsp.AudioBuffer::filled(24, init=99.0)
    osc_proc.process_waveform(
      context=ctx,
      output=buf,
      waveform~,
      step~,
      pulse_width=pw,
    )
    for i in 0..<16 {
      let expected = osc_tick.tick_waveform(waveform~, step~, pulse_width=pw)
      assert_eq(buf.get(i), expected)
    }
    for i in 16..<24 {
      assert_eq(buf.get(i), 0.0)
    }
  }
}

///|
test "frequency sweep from 20 Hz to Nyquist and through-zero stays finite and in [-1, 1]" {
  let sr = @dsp.SampleRate(48000.0)
  let waveforms : Array[@dsp.BandLimitedWaveform] = [
    @dsp.BandLimitedWaveform::Saw,
    @dsp.BandLimitedWaveform::Square,
    @dsp.BandLimitedWaveform::Pulse,
  ]
  let pw = @dsp.PulseWidth(0.2)

  for waveform in waveforms {
    // Upward sweep 20 Hz -> 24000 Hz (Nyquist)
    let osc = @dsp.BandLimitedOscillator()
    for i in 0..<2048 {
      let t = i.to_double() / 2047.0
      let freq = 20.0 + t * (24000.0 - 20.0)
      let step = @dsp.PhaseStep(freq, sr)
      let out = osc.tick_waveform(waveform~, step~, pulse_width=pw)
      assert_true(out.is_finite())
      assert_true(out >= -1.0 && out <= 1.0)
    }

    // Through-zero sweep -6000 Hz -> 0 Hz -> +6000 Hz
    osc.reset()
    for i in 0..<1024 {
      let t = i.to_double() / 1023.0
      let freq = -6000.0 + t * 12000.0
      let step = @dsp.PhaseStep(freq, sr)
      let out = osc.tick_waveform(waveform~, step~, pulse_width=pw)
      assert_true(out.is_finite())
      assert_true(out >= -1.0 && out <= 1.0)
    }
  }
}

///|
test "pulse-width sweep including clamped out-of-range LFO stays finite and in [-1, 1]" {
  let step = bl_at_48k(2200.0)
  let osc = @dsp.BandLimitedOscillator()
  for i in 0..<1024 {
    // Deliberately swing past [0.01, 0.99] into [-0.25, 1.25] to exercise clamping.
    let raw_pw = 0.5 + 0.75 * @math.sin(2.0 * @math.PI * i.to_double() / 256.0)
    let pw = @dsp.PulseWidth::clamped(raw_pw)
    let out = osc.tick_pulse(step~, pulse_width=pw)
    assert_true(out.is_finite())
    assert_true(out >= -1.0 && out <= 1.0)
  }
}

///|
test "zero and Nyquist steps stay finite and bounded" {
  let zero = bl_at_48k(0.0)
  let nyquist = bl_at_48k(24000.0)
  assert_eq(nyquist.turns(), -0.5)

  let saw = @dsp.BandLimitedOscillator()
  let sq = @dsp.BandLimitedOscillator()
  for _ in 0..<16 {
    let s0 = saw.tick_saw(step=zero)
    let q0 = sq.tick_square(step=zero)
    assert_true(s0.is_finite() && s0 >= -1.0 && s0 <= 1.0)
    assert_true(q0.is_finite() && q0 >= -1.0 && q0 <= 1.0)
  }
  assert_eq(saw.phase(), 0.0)
  assert_eq(sq.phase(), 0.0)

  // At Nyquist starting from phase 0, both saw and square evaluate to 0.0.
  for _ in 0..<16 {
    assert_eq(saw.tick_saw(step=nyquist), 0.0)
    assert_eq(sq.tick_square(step=nyquist), 0.0)
  }
}

///|
test "phase_offset_turns does not accumulate and non-finite offset spoils only one sample" {
  let step = bl_at_48k(12000.0)
  let plain = @dsp.BandLimitedOscillator()
  let modulated = @dsp.BandLimitedOscillator()
  for i in 0..<64 {
    ignore(plain.tick_saw(step~))
    ignore(
      modulated.tick_saw(
        step~,
        phase_offset_turns=Float::from_double(1.5 * @math.sin(i.to_double())),
      ),
    )
  }
  assert_eq(modulated.phase(), plain.phase())

  for
    waveform in [
      @dsp.BandLimitedWaveform::Saw,
      @dsp.BandLimitedWaveform::Square,
      @dsp.BandLimitedWaveform::Pulse,
    ] {
    let offsets : Array[Float] = [0.0 / 0.0, 1.0 / 0.0, -1.0 / 0.0]
    for bad in offsets {
      let osc = @dsp.BandLimitedOscillator()
      assert_true(
        osc.tick_waveform(waveform~, step~, phase_offset_turns=bad).is_nan(),
      )
      assert_eq(osc.phase(), 0.25)
      let next = osc.tick_waveform(waveform~, step~)
      assert_true(next.is_finite() && next >= -1.0 && next <= 1.0)
    }
  }
}

///|
test "spectral: PolyBLEP saw substantially reduces aliasing compared to naive saw" {
  let sr = @dsp.SampleRate(48000.0)
  let n = 512
  // Test two coprime bins: k0 = 19 (~1781.25 Hz) and k0 = 47 (~4406.25 Hz).
  for k0 in [19, 47] {
    let freq = k0.to_double() * sr.hz() / n.to_double()
    let step = @dsp.PhaseStep(freq, sr)
    let naive_osc = @dsp.Oscillator()
    let blep_osc = @dsp.BandLimitedOscillator()
    let naive_buf : FixedArray[Float] = FixedArray::make(n, 0.0)
    let blep_buf : FixedArray[Float] = FixedArray::make(n, 0.0)
    for i in 0..<n {
      naive_buf[i] = naive_osc.tick_waveform(waveform=@dsp.Waveform::Saw, step~)
      blep_buf[i] = blep_osc.tick_saw(step~)
    }
    let (naive_harm, naive_alias) = harmonic_and_alias_energy(naive_buf, k0)
    let (blep_harm, blep_alias) = harmonic_and_alias_energy(blep_buf, k0)
    let naive_sar_db = 10.0 * @math.log10(naive_harm / naive_alias)
    let blep_sar_db = 10.0 * @math.log10(blep_harm / blep_alias)
    // PolyBLEP should achieve at least 15 dB better signal-to-alias ratio.
    assert_true(blep_alias < naive_alias)
    assert_true(blep_sar_db - naive_sar_db > 15.0)
  }
}

///|
test "spectral: PolyBLEP square substantially reduces aliasing compared to naive square" {
  let sr = @dsp.SampleRate(48000.0)
  let n = 512
  for k0 in [19, 47] {
    let freq = k0.to_double() * sr.hz() / n.to_double()
    let step = @dsp.PhaseStep(freq, sr)
    let naive_osc = @dsp.Oscillator()
    let blep_osc = @dsp.BandLimitedOscillator()
    let naive_buf : FixedArray[Float] = FixedArray::make(n, 0.0)
    let blep_buf : FixedArray[Float] = FixedArray::make(n, 0.0)
    for i in 0..<n {
      naive_buf[i] = naive_osc.tick_waveform(
        waveform=@dsp.Waveform::Square,
        step~,
      )
      blep_buf[i] = blep_osc.tick_square(step~)
    }
    let (naive_harm, naive_alias) = harmonic_and_alias_energy(naive_buf, k0)
    let (blep_harm, blep_alias) = harmonic_and_alias_energy(blep_buf, k0)
    let naive_sar_db = 10.0 * @math.log10(naive_harm / naive_alias)
    let blep_sar_db = 10.0 * @math.log10(blep_harm / blep_alias)
    assert_true(blep_alias < naive_alias)
    assert_true(blep_sar_db - naive_sar_db > 15.0)
  }
}

///|
test "spectral: PolyBLEP 25% pulse reduces aliasing and preserves expected DC offset" {
  let sr = @dsp.SampleRate(48000.0)
  let n = 512
  let k0 = 37
  let freq = k0.to_double() * sr.hz() / n.to_double()
  let step = @dsp.PhaseStep(freq, sr)
  let width = 0.25
  let pw = @dsp.PulseWidth(width)

  let blep_osc = @dsp.BandLimitedOscillator()
  let naive_buf : FixedArray[Float] = FixedArray::make(n, 0.0)
  let blep_buf : FixedArray[Float] = FixedArray::make(n, 0.0)
  let mut phase = 0.0
  let mut dc_sum = 0.0
  for i in 0..<n {
    naive_buf[i] = if phase < width { 1.0 } else { -1.0 }
    phase = phase + step.turns()
    if phase >= 1.0 {
      phase = phase - 1.0
    }
    let s = blep_osc.tick_pulse(step~, pulse_width=pw)
    blep_buf[i] = s
    dc_sum = dc_sum + s.to_double()
  }
  let (naive_harm, naive_alias) = harmonic_and_alias_energy(naive_buf, k0)
  let (blep_harm, blep_alias) = harmonic_and_alias_energy(blep_buf, k0)
  let naive_sar_db = 10.0 * @math.log10(naive_harm / naive_alias)
  let blep_sar_db = 10.0 * @math.log10(blep_harm / blep_alias)
  assert_true(blep_alias < naive_alias)
  assert_true(blep_sar_db - naive_sar_db > 15.0)

  // Uncompensated pulse DC average is 2 * width - 1 = -0.5.
  let dc_mean = dc_sum / n.to_double()
  assert_true((dc_mean - (2.0 * width - 1.0)).abs() < 0.01)
}

///|
test "prop: BandLimitedOscillator outputs are finite and in [-1, 1] for all finite steps and pulse widths" {
  let sr = @dsp.SampleRate(48000.0)
  @qc.quick_check_fn(
    fn(pair : (Double, Double)) {
      let (freq_hz, raw_pw) = pair
      let step = @dsp.PhaseStep(freq_hz, sr) catch { _ => return true }
      let pw = @dsp.PulseWidth::clamped(raw_pw)
      let waveforms : FixedArray[@dsp.BandLimitedWaveform] = [
        @dsp.BandLimitedWaveform::Saw,
        @dsp.BandLimitedWaveform::Square,
        @dsp.BandLimitedWaveform::Pulse,
      ]
      for waveform in waveforms {
        let osc = @dsp.BandLimitedOscillator()
        for _ in 0..<64 {
          let out = osc.tick_waveform(waveform~, step~, pulse_width=pw)
          if !out.is_finite() || out < -1.0 || out > 1.0 {
            return false
          }
        }
      }
      true
    },
    max_success=200,
  )
}

///|
test "pulse and square stay bounded and click-free when phase lands 1 ULP below width" {
  // Frequencies whose accumulated phase at 48 kHz lands at 0.49999999999999994
  // (1 ULP below 0.5), where wrapping `phase - width + 1.0` rounds to 1.0.
  for freq in [800.0, 1600.0, 2400.0, 4000.0, 14400.0] {
    let step = bl_at_48k(freq)
    let osc = @dsp.BandLimitedOscillator()
    for _ in 0..<128 {
      let out = osc.tick_square(step~)
      assert_true(out.is_finite())
      assert_true(out >= -1.0 && out <= 1.0)
    }
  }

  // Direct 1-ULP-below-width probes across square and extreme pulse widths.
  let step = bl_at_48k(440.0)
  let probes : Array[(Double, Double)] = [
    (0.5, 0.49999999999999994),
    (0.25, 0.24999999999999997),
    (0.01, 0.009999999999999998),
    (0.99, 0.9899999999999999),
  ]
  for probe in probes {
    let (width, phase_just_below) = probe
    let pw = @dsp.PulseWidth(width)
    let osc = @dsp.BandLimitedOscillator()
    // The accumulator, not a Float modulation lane, holds this Double phase.
    let half_step = @dsp.PhaseStep(phase_just_below / 2.0, @dsp.SampleRate(1.0))
    ignore(osc.tick_saw(step=half_step))
    ignore(osc.tick_saw(step=half_step))
    assert_eq(osc.phase(), phase_just_below)
    let out = osc.tick_pulse(step~, pulse_width=pw)
    assert_true(out.is_finite())
    assert_true(out >= -1.0 && out <= 1.0)
    // Right before the falling edge, PolyBLEP smoothly crosses near 0.0 (not +2.0).
    assert_true(out.abs() < 0.05)
  }
}

///|
test "spectral: negative PhaseStep achieves equivalent PolyBLEP alias suppression" {
  let sr = @dsp.SampleRate(48000.0)
  let n = 512
  let k0 = 47
  let freq = -k0.to_double() * sr.hz() / n.to_double()
  let step = @dsp.PhaseStep(freq, sr)
  let naive_saw = @dsp.Oscillator()
  let blep_saw = @dsp.BandLimitedOscillator()
  let naive_sq = @dsp.Oscillator()
  let blep_sq = @dsp.BandLimitedOscillator()
  let naive_saw_buf : FixedArray[Float] = FixedArray::make(n, 0.0)
  let blep_saw_buf : FixedArray[Float] = FixedArray::make(n, 0.0)
  let naive_sq_buf : FixedArray[Float] = FixedArray::make(n, 0.0)
  let blep_sq_buf : FixedArray[Float] = FixedArray::make(n, 0.0)
  for i in 0..<n {
    naive_saw_buf[i] = naive_saw.tick_waveform(
      waveform=@dsp.Waveform::Saw,
      step~,
    )
    blep_saw_buf[i] = blep_saw.tick_saw(step~)
    naive_sq_buf[i] = naive_sq.tick_waveform(
      waveform=@dsp.Waveform::Square,
      step~,
    )
    blep_sq_buf[i] = blep_sq.tick_square(step~)
  }
  let (ns_h, ns_a) = harmonic_and_alias_energy(naive_saw_buf, k0)
  let (bs_h, bs_a) = harmonic_and_alias_energy(blep_saw_buf, k0)
  assert_true(
    10.0 * @math.log10(bs_h / bs_a) - 10.0 * @math.log10(ns_h / ns_a) > 15.0,
  )
  let (nq_h, nq_a) = harmonic_and_alias_energy(naive_sq_buf, k0)
  let (bq_h, bq_a) = harmonic_and_alias_energy(blep_sq_buf, k0)
  assert_true(
    10.0 * @math.log10(bq_h / bq_a) - 10.0 * @math.log10(nq_h / nq_a) > 15.0,
  )
}
