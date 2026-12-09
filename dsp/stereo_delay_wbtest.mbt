///|
test "compute_delay_tap_samples scales beat taps by tempo and sample rate" {
  let default_cfg = StereoDelayConfig::default()
  let t1 = compute_delay_tap_samples(default_cfg, Bpm(120.0), 1000.0, 2000.0)
  assert_eq(t1.left, 375.0)
  assert_eq(t1.right, 500.0)

  // Doubling BPM halves both tap lengths.
  let t2 = compute_delay_tap_samples(default_cfg, Bpm(240.0), 1000.0, 2000.0)
  assert_eq(t2.left, 187.5)
  assert_eq(t2.right, 250.0)

  // Independent left/right beat ratios at 48 kHz.
  let custom = StereoDelayConfig(left_beats=0.5, right_beats=0.25)
  let t3 = compute_delay_tap_samples(custom, Bpm(60.0), 48000.0, 96000.0)
  assert_eq(t3.left, 24000.0)
  assert_eq(t3.right, 12000.0)
}

///|
test "compute_delay_tap_samples clamps taps to [1.0, max_delay]" {
  let default_cfg = StereoDelayConfig::default()
  // Slow tempo exceeds buffer capacity on both channels -> clamped to max_delay.
  let slow = compute_delay_tap_samples(default_cfg, Bpm(1.0), 1000.0, 2000.0)
  assert_eq(slow.left, 2000.0)
  assert_eq(slow.right, 2000.0)

  // Asymmetric beats where only right channel exceeds max_delay.
  let asymmetric = StereoDelayConfig(left_beats=0.5, right_beats=2.0)
  let partial = compute_delay_tap_samples(asymmetric, Bpm(60.0), 1000.0, 1000.0)
  assert_eq(partial.left, 500.0)
  assert_eq(partial.right, 1000.0)

  // Sub-sample tap lengths clamp up to 1.0 sample.
  let tiny = StereoDelayConfig(left_beats=0.001, right_beats=0.002)
  let fast = compute_delay_tap_samples(tiny, Bpm(1200.0), 1000.0, 2000.0)
  assert_eq(fast.left, 1.0)
  assert_eq(fast.right, 1.0)
}

///|
test "compute_delay_tap_samples handles non-finite arithmetic safely" {
  let cfg = StereoDelayConfig(left_beats=1.0, right_beats=2.0)
  let nan = 0.0 / 0.0
  let pos_inf = 1.0 / 0.0
  let neg_inf = -1.0 / 0.0

  // Overflow to +Inf falls back to max_delay.
  let overflow = compute_delay_tap_samples(cfg, Bpm(1.0), 1.0e308, 2000.0)
  assert_eq(overflow.left, 2000.0)
  assert_eq(overflow.right, 2000.0)

  // Non-finite sample rate falls back to max_delay.
  let from_nan = compute_delay_tap_samples(cfg, Bpm(120.0), nan, 2000.0)
  assert_eq(from_nan.left, 2000.0)
  assert_eq(from_nan.right, 2000.0)

  let from_pos_inf = compute_delay_tap_samples(cfg, Bpm(120.0), pos_inf, 2000.0)
  assert_eq(from_pos_inf.left, 2000.0)
  assert_eq(from_pos_inf.right, 2000.0)

  let from_neg_inf = compute_delay_tap_samples(cfg, Bpm(120.0), neg_inf, 2000.0)
  assert_eq(from_neg_inf.left, 2000.0)
  assert_eq(from_neg_inf.right, 2000.0)

  // Direct helper edge checks.
  assert_eq(clamp_stereo_delay_samples(nan, 512.0), 512.0)
  assert_eq(clamp_stereo_delay_samples(pos_inf, 512.0), 512.0)
  assert_eq(clamp_stereo_delay_samples(neg_inf, 512.0), 512.0)
  assert_eq(clamp_stereo_delay_samples(0.0, 512.0), 1.0)
  assert_eq(clamp_stereo_delay_samples(-10.0, 512.0), 1.0)
}
