///|
fn max_double(a : Double, b : Double) -> Double {
  if a > b {
    a
  } else {
    b
  }
}

///|
fn measure_sine_peak(
  rate : Double,
  freq_hz : Double,
  settle_samples : Int32,
  measure_samples : Int32,
  process : (Float) -> Float,
) -> Double {
  let step = 2.0 * @math.PI * freq_hz / rate
  let mut phase = 0.0
  for _ in 0..<settle_samples {
    let sample = Float::from_double(@math.sin(phase))
    ignore(process(sample))
    phase += step
  }
  let mut peak = 0.0
  for _ in 0..<measure_samples {
    let sample = Float::from_double(@math.sin(phase))
    let out = process(sample).to_double().abs()
    if out > peak {
      peak = out
    }
    phase += step
  }
  peak
}

///|
test "Svf LP, BP, and HP frequency response sanity checks" {
  let rate = @dsp.SampleRate(48000.0)
  let cutoff = @dsp.CutoffFrequency::hz(1000.0, rate)
  let q = @dsp.QFactor(0.70710678)

  // DC response: LP -> 1, BP -> 0, HP -> 0.
  let dc_svf = @dsp.Svf(q~)
  let mut last = dc_svf.tick(1.0, cutoff~)
  for _ in 0..<2048 {
    last = dc_svf.tick(1.0, cutoff~)
  }
  assert_true((last.low.to_double() - 1.0).abs() < 1.0e-4)
  assert_true(last.band.to_double().abs() < 1.0e-4)
  assert_true(last.high.to_double().abs() < 1.0e-4)

  // Nyquist response (alternating +1 / -1): LP -> 0, BP -> 0, HP -> 1.
  let nyq_svf = @dsp.Svf(q~)
  let mut nyq_lp_peak = 0.0
  let mut nyq_bp_peak = 0.0
  let mut nyq_hp_peak = 0.0
  for i in 0..<512 {
    let x : Float = if i % 2 == 0 { 1.0 } else { -1.0 }
    let out = nyq_svf.tick(x, cutoff~)
    if i >= 256 {
      nyq_lp_peak = max_double(nyq_lp_peak, out.low.to_double().abs())
      nyq_bp_peak = max_double(nyq_bp_peak, out.band.to_double().abs())
      nyq_hp_peak = max_double(nyq_hp_peak, out.high.to_double().abs())
    }
  }
  assert_true(nyq_lp_peak < 0.01)
  assert_true(nyq_bp_peak < 0.05)
  assert_true((nyq_hp_peak - 1.0).abs() < 0.02)

  // At the cutoff with Q = 4.0: |LP(fc)| ≈ Q, |BP(fc)| ≈ 1, |HP(fc)| ≈ Q.
  let q_res = @dsp.QFactor(4.0)
  let lp_res = @dsp.Svf(q=q_res)
  let bp_res = @dsp.Svf(q=q_res)
  let hp_res = @dsp.Svf(q=q_res)
  let lp_peak = measure_sine_peak(48000.0, 1000.0, 2000, 480, x => {
    lp_res.tick(x, cutoff~).low
  })
  let bp_peak = measure_sine_peak(48000.0, 1000.0, 2000, 480, x => {
    bp_res.tick(x, cutoff~).band
  })
  let hp_peak = measure_sine_peak(48000.0, 1000.0, 2000, 480, x => {
    hp_res.tick(x, cutoff~).high
  })
  assert_true((lp_peak - 4.0).abs() < 0.1)
  assert_true((bp_peak - 1.0).abs() < 0.03)
  assert_true((hp_peak - 4.0).abs() < 0.1)
}

///|
test "Svf tick preserves sum identity and matches block band processors" {
  let rate = @dsp.SampleRate(48000.0)
  let cutoff = @dsp.CutoffFrequency::hz(1800.0, rate)
  let q = @dsp.QFactor(2.0)
  let samples : Array[Float] = [0.5, -0.75, 0.25, 1.0, -0.4, 0.0, 0.8, -0.9]
  let n = samples.length()

  let multi = @dsp.Svf(q~)
  let lp_buf = @dsp.AudioBuffer::filled(n)
  let bp_buf = @dsp.AudioBuffer::filled(n)
  let hp_buf = @dsp.AudioBuffer::filled(n)
  for i in 0..<n {
    lp_buf.set(i, samples[i])
    bp_buf.set(i, samples[i])
    hp_buf.set(i, samples[i])
  }

  let lp_svf = @dsp.Svf(q~)
  let bp_svf = @dsp.Svf(q~)
  let hp_svf = @dsp.Svf(q~)
  lp_svf.process_in_place(lp_buf.mut_view(), cutoff~, mode=LowPass)
  bp_svf.process_in_place(bp_buf.mut_view(), cutoff~, mode=BandPass)
  hp_svf.process_in_place(hp_buf.mut_view(), cutoff~, mode=HighPass)

  for i in 0..<n {
    let x = samples[i]
    let out = multi.tick(x, cutoff~)
    assert_eq(out.low, lp_buf.get(i))
    assert_eq(out.band, bp_buf.get(i))
    assert_eq(out.high, hp_buf.get(i))
    // The three outputs are the input.
    let reconstructed = out.low.to_double() +
      out.band.to_double() +
      out.high.to_double()
    assert_true((reconstructed - x.to_double()).abs() < 1.0e-5)
  }
}

///|
test "Svf stays finite and bounded under rapid per-sample cutoff and Q sweeps" {
  let rate = @dsp.SampleRate(48000.0)
  let svf = @dsp.Svf(q=@dsp.QFactor(0.707))
  let mut max_abs = 0.0
  for i in 0..<4096 {
    let t = (i % 64).to_double() / 63.0
    let hz = if i % 2 == 0 { 40.0 + t * 18000.0 } else { 18040.0 - t * 18000.0 }
    let q_val = 0.5 + (i % 37).to_double() / 36.0 * 11.5
    let cutoff = @dsp.CutoffFrequency::hz(hz, rate)
    svf.set_q(@dsp.QFactor(q_val))
    let input = Float::from_double(@math.sin(i.to_double() * 0.13))
    let out = svf.tick(input, cutoff~)
    assert_true(out.low.is_finite())
    assert_true(out.band.is_finite())
    assert_true(out.high.is_finite())
    max_abs = max_double(max_abs, out.low.to_double().abs())
    max_abs = max_double(max_abs, out.band.to_double().abs())
    max_abs = max_double(max_abs, out.high.to_double().abs())
  }
  assert_true(max_abs < 50.0)
}

///|
test "Svf cutoff and Q changes, reset, copy_state_from, and slice bounds" {
  let rate = @dsp.SampleRate(48000.0)
  let c1 = @dsp.CutoffFrequency::hz(900.0, rate)
  let c2 = @dsp.CutoffFrequency::hz(3200.0, rate)
  let q1 = @dsp.QFactor(0.707)
  let q2 = @dsp.QFactor(3.0)

  let moved = @dsp.Svf(q=q1)
  for x in ([0.5, -0.25, 0.75, -0.1] : Array[Float]) {
    ignore(moved.tick(x, cutoff=c1))
  }
  moved.set_q(q2)

  let dest = @dsp.Svf(q=q2)
  dest.copy_state_from(moved)
  @debug.assert_eq(dest.tick(0.6, cutoff=c2), moved.tick(0.6, cutoff=c2))

  dest.reset()
  let fresh = @dsp.Svf(q=q2)
  @debug.assert_eq(dest.tick(0.6, cutoff=c2), fresh.tick(0.6, cutoff=c2))

  let buffer = @dsp.AudioBuffer::filled(4, init=1.0)
  let block_svf = @dsp.Svf(q=q1)
  block_svf.process_in_place(buffer.mut_view(end=2), cutoff=c1, mode=LowPass)
  assert_true(buffer.get(0) > 0.0 && buffer.get(0) < 1.0)
  assert_true(buffer.get(1) > buffer.get(0))
  @debug.assert_eq(buffer.get(2), 1.0)
  @debug.assert_eq(buffer.get(3), 1.0)
}

///|
test "a new resonance takes effect at the cutoff the filter already has" {
  let cutoff = @dsp.CutoffFrequency::hz(900.0, @dsp.SampleRate(48000.0))
  let changed = @dsp.Svf(q=@dsp.QFactor(0.707))
  ignore(changed.tick(0.0, cutoff~))
  changed.set_q(@dsp.QFactor(3.0))
  let fresh = @dsp.Svf(q=@dsp.QFactor(3.0))
  for x in ([0.6, -0.2, 0.1] : Array[Float]) {
    @debug.assert_eq(changed.tick(x, cutoff~), fresh.tick(x, cutoff~))
  }
}

///|
test "Svf resets safely on non-finite input and does not poison subsequent samples" {
  let rate = @dsp.SampleRate(48000.0)
  let cutoff = @dsp.CutoffFrequency::hz(1200.0, rate)
  let q = @dsp.QFactor(2.0)
  let poisons : Array[Float] = [
    Float::from_double(@double.not_a_number),
    Float::from_double(@double.infinity),
    Float::from_double(@double.neg_infinity),
  ]
  for poison in poisons {
    let svf = @dsp.Svf(q~)
    ignore(svf.tick(0.5, cutoff~))
    ignore(svf.tick(-0.3, cutoff~))
    let out = svf.tick(poison, cutoff~)
    assert_eq(out.low, (0.0 : Float))
    assert_eq(out.band, (0.0 : Float))
    assert_eq(out.high, (0.0 : Float))
    let fresh = @dsp.Svf(q~)
    for x in ([0.25, -0.5, 0.75] : Array[Float]) {
      @debug.assert_eq(svf.tick(x, cutoff~), fresh.tick(x, cutoff~))
    }
  }
}

///|
test "OnePoleLowPass and OnePoleHighPass step, frequency, set_rate, reset, and copy_state_from" {
  let rate = @dsp.SampleRate(48000.0)
  let cutoff = @dsp.CutoffFrequency::hz(1000.0, rate)
  let lp = @dsp.OnePoleLowPass(cutoff)
  let hp = @dsp.OnePoleHighPass(cutoff)

  // Step response: LP rises monotonically toward 1.0, HP decays toward 0.0,
  // and LP + HP == input at every sample.
  let mut prev_lp : Float = 0.0
  let mut last_hp : Float = 1.0
  for _ in 0..<512 {
    let y_lp = lp.tick(1.0)
    let y_hp = hp.tick(1.0)
    assert_true(y_lp >= prev_lp)
    assert_true(((y_lp + y_hp).to_double() - 1.0).abs() < 1.0e-6)
    prev_lp = y_lp
    last_hp = y_hp
  }
  assert_true((prev_lp.to_double() - 1.0).abs() < 1.0e-5)
  assert_true(last_hp.to_double().abs() < 1.0e-5)

  // Frequency response sanity: LP attenuates Nyquist, HP passes Nyquist.
  let nyq_lp = @dsp.OnePoleLowPass(@dsp.CutoffFrequency::hz(500.0, rate))
  let nyq_hp = @dsp.OnePoleHighPass(@dsp.CutoffFrequency::hz(500.0, rate))
  let mut lp_nyq_peak = 0.0
  let mut hp_nyq_peak = 0.0
  for i in 0..<256 {
    let x : Float = if i % 2 == 0 { 1.0 } else { -1.0 }
    let yl = nyq_lp.tick(x)
    let yh = nyq_hp.tick(x)
    if i >= 128 {
      lp_nyq_peak = max_double(lp_nyq_peak, yl.to_double().abs())
      hp_nyq_peak = max_double(hp_nyq_peak, yh.to_double().abs())
    }
  }
  assert_true(lp_nyq_peak < 0.05)
  assert_true(hp_nyq_peak > 0.95)

  // Unified OnePoleRate constructor and set_rate with both SmoothingTime and CutoffFrequency.
  let smooth = @dsp.SmoothingTime::seconds(0.005, rate)
  let sm_lp = @dsp.OnePoleLowPass(smooth)
  let first = sm_lp.tick(1.0)
  assert_eq(first, smooth.share())

  let sm_hp = @dsp.OnePoleHighPass(smooth)
  assert_true((sm_hp.tick(1.0) - (1.0 - smooth.share())).abs() < 1.0e-6)

  // copy_state_from retains destination step share while copying state.
  let fast_smooth = @dsp.SmoothingTime::seconds(0.001, rate)
  let fast = @dsp.OnePoleLowPass(fast_smooth)
  fast.copy_state_from(sm_lp)
  let expected_next = first + fast_smooth.share() * (1.0 - first)
  assert_true((fast.tick(1.0) - expected_next).abs() < 1.0e-6)

  // reset clears state and set_rate accepts both SmoothingTime and CutoffFrequency.
  fast.reset()
  fast.set_rate(smooth)
  assert_eq(fast.tick(1.0), smooth.share())
  fast.set_rate(cutoff)
  fast.reset()
  let fresh_lp = @dsp.OnePoleLowPass(cutoff)
  assert_eq(fast.tick(0.5), fresh_lp.tick(0.5))

  // process_in_place leaves tail untouched for both OnePoleLowPass and OnePoleHighPass.
  let buf = @dsp.AudioBuffer::filled(4, init=1.0)
  let blk = @dsp.OnePoleLowPass(cutoff)
  blk.process_in_place(buf.mut_view(end=2))
  assert_true(buf.get(0) > 0.0 && buf.get(0) < 1.0)
  assert_true(buf.get(1) > buf.get(0))
  @debug.assert_eq(buf.get(2), 1.0)
  @debug.assert_eq(buf.get(3), 1.0)

  let hp_buf = @dsp.AudioBuffer::filled(4, init=1.0)
  let hp_blk = @dsp.OnePoleHighPass(cutoff)
  hp_blk.process_in_place(hp_buf.mut_view(end=2))
  assert_true(hp_buf.get(0) > 0.0 && hp_buf.get(0) < 1.0)
  assert_true(hp_buf.get(1) < hp_buf.get(0))
  @debug.assert_eq(hp_buf.get(2), 1.0)
  @debug.assert_eq(hp_buf.get(3), 1.0)

  // Non-finite input resets state safely.
  let nan = Float::from_double(@double.not_a_number)
  assert_eq(blk.tick(nan), (0.0 : Float))
  let fresh = @dsp.OnePoleLowPass(cutoff)
  assert_eq(blk.tick(0.5), fresh.tick(0.5))
}

///|
test "DcBlocker rejects DC offset while preserving audio-band sine amplitude" {
  let rate = @dsp.SampleRate(48000.0)
  let dc = @dsp.DcBlocker::default(rate)

  // Constant DC offset of 0.75 converges near 0.
  let mut last : Float = 1.0
  for _ in 0..<8192 {
    last = dc.tick(0.75)
  }
  assert_true(last.to_double().abs() < 1.0e-4)

  // 440 Hz sine wave amplitude is preserved (> 0.99).
  let sine_dc = @dsp.DcBlocker::default(rate)
  let peak_440 = measure_sine_peak(48000.0, 440.0, 4096, 1024, x => {
    sine_dc.tick(x)
  })
  assert_true((peak_440 - 1.0).abs() < 0.01)

  // Explicit cutoff constructor, set_cutoff, copy_state_from, reset, process_in_place.
  let custom = @dsp.DcBlocker(@dsp.CutoffFrequency::hz(20.0, rate))
  for _ in 0..<64 {
    ignore(custom.tick(0.5))
  }
  let cloned = @dsp.DcBlocker(@dsp.CutoffFrequency::hz(20.0, rate))
  cloned.copy_state_from(custom)
  assert_eq(cloned.tick(0.25), custom.tick(0.25))

  cloned.reset()
  let fresh = @dsp.DcBlocker(@dsp.CutoffFrequency::hz(20.0, rate))
  assert_eq(cloned.tick(0.25), fresh.tick(0.25))

  cloned.set_cutoff(@dsp.CutoffFrequency::hz(10.0, rate))
  let buf = @dsp.AudioBuffer::filled(4, init=1.0)
  cloned.process_in_place(buf.mut_view(end=2))
  assert_true(buf.get(0).is_finite())
  assert_true(buf.get(1).is_finite())
  @debug.assert_eq(buf.get(2), 1.0)
  @debug.assert_eq(buf.get(3), 1.0)

  // Non-finite input resets state safely and low sample rate stays finite.
  let nan = Float::from_double(@double.not_a_number)
  assert_eq(cloned.tick(nan), (0.0 : Float))
  let low_rate_dc = @dsp.DcBlocker::default(@dsp.SampleRate(1.0))
  assert_true(low_rate_dc.tick(1.0).is_finite())
}
