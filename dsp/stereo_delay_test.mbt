///|
test "StereoDelay produces tempo-synced stereo echoes on centered impulse" {
  let sr = @dsp.SampleRate(1000.0)
  // At 120 BPM (0.5 s/beat) and 1000 Hz:
  // left = 0.75 beats = 375 samples, right = 1.0 beat = 500 samples.
  let config = @dsp.StereoDelayConfig(feedback=0.5, damping=0.0)
  let delay = @dsp.StereoDelay(sr, bpm=@dsp.Bpm(120.0), config~)
  assert_eq(delay.bpm(), 120.0)
  assert_eq(delay.config(), config)
  assert_eq(delay.left_delay_samples(), 375.0)
  assert_eq(delay.right_delay_samples(), 500.0)

  let ctx = @dsp.DspContext(sample_rate=sr, block_size=1000)
  let input = ctx.make_stereo_buffer()
  input.left().set(0, 1.0)
  input.right().set(0, 1.0)
  let output = ctx.make_stereo_buffer()
  let out_l = output.left()
  let out_r = output.right()

  delay.process(input=input.view(), output=output.mut_view())

  // Wet-only: dry impulse at sample 0 is silent in delay output.
  assert_eq(out_l.get(0), 0.0)
  assert_eq(out_r.get(0), 0.0)
  // First left echo at 375 samples (dotted eighth), right still silent.
  assert_true((out_l.get(375).to_double() - 1.0).abs() < 1.0e-5)
  assert_eq(out_r.get(375), 0.0)
  // First right echo at 500 samples (quarter note), left silent.
  assert_eq(out_l.get(500), 0.0)
  assert_true((out_r.get(500).to_double() - 1.0).abs() < 1.0e-5)
  // Cross-feedback bounces: R's 500 feeds L -> 500 + 375 = 875; L's 375 feeds R -> 375 + 500 = 875.
  assert_true((out_l.get(875).to_double() - 0.5).abs() < 1.0e-5)
  assert_true((out_r.get(875).to_double() - 0.5).abs() < 1.0e-5)
}

///|
test "StereoDelay preserves panned input and bounces across stereo field" {
  let sr = @dsp.SampleRate(1000.0)
  let config = @dsp.StereoDelayConfig(feedback=0.5, damping=0.0)
  let delay = @dsp.StereoDelay(sr, bpm=@dsp.Bpm(120.0), config~)
  let ctx = @dsp.DspContext(sample_rate=sr, block_size=1000)
  let input = ctx.make_stereo_buffer()
  // Hard-left impulse only
  input.left().set(0, 1.0)
  let output = ctx.make_stereo_buffer()
  let out_l = output.left()
  let out_r = output.right()

  delay.process(input=input.view(), output=output.mut_view())

  // First echo on Left at 375, Right silent at 375 and 500
  assert_true((out_l.get(375).to_double() - 1.0).abs() < 1.0e-5)
  assert_eq(out_r.get(375), 0.0)
  assert_eq(out_r.get(500), 0.0)
  // Cross-feedback bounces Left's echo to Right at 375 + 500 = 875
  assert_eq(out_l.get(875), 0.0)
  assert_true((out_r.get(875).to_double() - 0.5).abs() < 1.0e-5)
}

///|
test "StereoDelay set_bpm retimes delay lines and clamps extreme tempos" {
  let sr = @dsp.SampleRate(1000.0)
  let delay = @dsp.StereoDelay(sr, bpm=@dsp.Bpm(120.0), max_delay_seconds=2.0)
  assert_eq(delay.left_delay_samples(), 375.0)
  assert_eq(delay.right_delay_samples(), 500.0)

  // Double tempo halves delay time.
  delay.set_bpm(@dsp.Bpm(240.0))
  assert_eq(delay.bpm(), 240.0)
  assert_eq(delay.left_delay_samples(), 187.5)
  assert_eq(delay.right_delay_samples(), 250.0)

  // Very slow tempo clamps to buffer capacity (2000 samples).
  delay.set_bpm(@dsp.Bpm(1.0))
  assert_eq(delay.bpm(), 1.0)
  assert_eq(delay.left_delay_samples(), 2000.0)
  assert_eq(delay.right_delay_samples(), 2000.0)
}

///|
test "Bpm smart constructor validates finite positive values" {
  assert_eq(@dsp.Bpm(120.0).value(), 120.0)
  assert_eq(@dsp.Bpm::default().value(), 120.0)
  assert_eq(@dsp.Bpm::assume_valid(96.0).value(), 96.0)
  assert_true((Some(@dsp.Bpm(0.0)) catch { _ => None }) is None)
  assert_true((Some(@dsp.Bpm(-60.0)) catch { _ => None }) is None)
  assert_true((Some(@dsp.Bpm(0.0 / 0.0)) catch { _ => None }) is None)
  assert_true((Some(@dsp.Bpm(1.0 / 0.0)) catch { _ => None }) is None)
}

///|
test "StereoDelay reset clears tail immediately" {
  let sr = @dsp.SampleRate(1000.0)
  let delay = @dsp.StereoDelay(sr, bpm=@dsp.Bpm(120.0))
  let ctx = @dsp.DspContext(sample_rate=sr, block_size=200)
  let input = ctx.make_stereo_buffer()
  let output = ctx.make_stereo_buffer()
  let out_l = output.left()
  let out_r = output.right()

  input.left().set(0, 1.0)
  input.right().set(0, 1.0)
  delay.process(input=input.view(), output=output.mut_view())
  delay.reset()

  input.fill(0.0)
  for _ in 0..<5 {
    delay.process(input=input.view(), output=output.mut_view())
    assert_true(out_l.all(x => x == 0.0))
    assert_true(out_r.all(x => x == 0.0))
  }
}

///|
test "StereoDelay clears state when given non-finite input" {
  let sr = @dsp.SampleRate(1000.0)
  let delay = @dsp.StereoDelay(sr, bpm=@dsp.Bpm(120.0))
  let ctx = @dsp.DspContext(sample_rate=sr, block_size=64)
  let input = ctx.make_stereo_buffer()
  let output = ctx.make_stereo_buffer()
  let out_l = output.left()
  let out_r = output.right()

  input.left().set(0, Float::from_double(0.0 / 0.0))
  delay.process(input=input.view(), output=output.mut_view())
  assert_true(!out_l.get(0).is_finite())

  input.fill(0.0)
  for _ in 0..<10 {
    delay.process(input=input.view(), output=output.mut_view())
    assert_true(out_l.all(x => x.is_finite() && x == 0.0))
    assert_true(out_r.all(x => x.is_finite() && x == 0.0))
  }
}

///|
test "StereoDelayConfig validates all fields and StereoDelay validates buffer capacity" {
  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  let def = @dsp.StereoDelayConfig::default()
  assert_eq(def.left_beats, 0.75)
  assert_eq(def.right_beats, 1.0)
  assert_eq(def.feedback, 0.42)
  assert_eq(def.damping, 0.35)

  assert_true(
    (Some(@dsp.StereoDelayConfig(left_beats=0.0)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.StereoDelayConfig(left_beats=nan)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.StereoDelayConfig(left_beats=inf)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.StereoDelayConfig(right_beats=-1.0)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.StereoDelayConfig(right_beats=nan)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.StereoDelayConfig(feedback=-0.1)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.StereoDelayConfig(feedback=1.0)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.StereoDelayConfig(feedback=nan)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.StereoDelayConfig(damping=-0.1)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.StereoDelayConfig(damping=0.96)) catch { _ => None }) is None,
  )
  assert_true(
    (Some(@dsp.StereoDelayConfig(damping=nan)) catch { _ => None }) is None,
  )

  let sr = @dsp.SampleRate(48000.0)
  assert_true(
    (Some(@dsp.StereoDelay(sr, max_delay_seconds=0.0)) catch { _ => None })
    is None,
  )
  let huge_sr = @dsp.SampleRate(1000000.0)
  assert_true(
    (Some(@dsp.StereoDelay(huge_sr, max_delay_seconds=2.0)) catch { _ => None })
    is None,
  )
}

///|
test "StereoDelay::configure updates validated config atomically" {
  let sr = @dsp.SampleRate(48000.0)
  let delay = @dsp.StereoDelay(sr, bpm=@dsp.Bpm(120.0))
  assert_eq(delay.config(), @dsp.StereoDelayConfig::default())
  assert_true((delay.left_beats() - 0.75).abs() < 1.0e-9)
  assert_true((delay.right_beats() - 1.0).abs() < 1.0e-9)
  assert_true((delay.feedback() - 0.42).abs() < 1.0e-9)
  assert_true((delay.damping() - 0.35).abs() < 1.0e-9)

  let custom = @dsp.StereoDelayConfig(
    left_beats=0.5,
    right_beats=0.5,
    feedback=0.75,
    damping=0.6,
  )
  delay.configure(custom)
  assert_eq(delay.config(), custom)
  assert_true((delay.left_beats() - 0.5).abs() < 1.0e-9)
  assert_true((delay.right_beats() - 0.5).abs() < 1.0e-9)
  assert_true((delay.left_delay_samples() - 12000.0).abs() < 1.0e-6)
  assert_true((delay.right_delay_samples() - 12000.0).abs() < 1.0e-6)
  assert_true((delay.feedback() - 0.75).abs() < 1.0e-9)
  assert_true((delay.damping() - 0.6).abs() < 1.0e-9)

  // Restoring defaults via StereoDelayConfig::default().
  delay.configure(@dsp.StereoDelayConfig::default(), bpm=@dsp.Bpm(180.0))
  assert_eq(delay.bpm(), 180.0)
  assert_eq(delay.left_delay_samples(), 12000.0)
  assert_eq(delay.right_delay_samples(), 16000.0)
  assert_eq(delay.config(), @dsp.StereoDelayConfig::default())
  assert_true((delay.left_beats() - 0.75).abs() < 1.0e-9)
  assert_true((delay.right_beats() - 1.0).abs() < 1.0e-9)
  assert_true((delay.feedback() - 0.42).abs() < 1.0e-9)
  assert_true((delay.damping() - 0.35).abs() < 1.0e-9)
}
