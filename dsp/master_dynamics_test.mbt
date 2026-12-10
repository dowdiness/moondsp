///|
test "MasterDynamicsConfig defaults are transparent and validates with specific errors" {
  let transparent = @dsp.MasterDynamicsConfig::default()
  assert_true(transparent.is_transparent())
  assert_eq(transparent.drive(), 0.0)
  assert_eq(transparent.threshold_db(), 0.0)
  assert_eq(transparent.ratio(), 1.0)
  assert_eq(transparent.makeup_gain_db(), 0.0)

  let nan = 0.0 / 0.0
  let inf = 1.0 / 0.0
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(drive=-0.1)) catch { e => Ok(e) })
    is Ok(InvalidDrive(_)),
  )
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(drive=1.1)) catch { e => Ok(e) })
    is Ok(InvalidDrive(_)),
  )
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(drive=nan)) catch { e => Ok(e) })
    is Ok(InvalidDrive(_)),
  )
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(threshold_db=0.1)) catch { e => Ok(e) })
    is Ok(InvalidThresholdDb(_)),
  )
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(threshold_db=-40.0)) catch { e => Ok(e) })
    is Ok(InvalidThresholdDb(_)),
  )
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(ratio=0.5)) catch { e => Ok(e) })
    is Ok(InvalidCompressorRatio(_)),
  )
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(ratio=25.0)) catch { e => Ok(e) })
    is Ok(InvalidCompressorRatio(_)),
  )
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(attack=0.0)) catch { e => Ok(e) })
    is Ok(InvalidDynamicsTime(_)),
  )
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(release=inf)) catch { e => Ok(e) })
    is Ok(InvalidDynamicsTime(_)),
  )
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(makeup_gain_db=-1.0)) catch { e => Ok(e) })
    is Ok(InvalidMakeupGainDb(_)),
  )
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(makeup_gain_db=13.0)) catch { e => Ok(e) })
    is Ok(InvalidMakeupGainDb(_)),
  )

  assert_true(@dsp.MasterDynamicsConfig::glue().is_transparent())
  assert_true(
    (Err(@dsp.MasterDynamicsConfig::glue(compression=1.5)) catch { e => Ok(e) })
    is Ok(InvalidCompression(_)),
  )
  let glued = @dsp.MasterDynamicsConfig::glue(drive=0.4, compression=0.5)
  assert_true(!glued.is_transparent())
  assert_eq(glued.drive(), 0.4)
  assert_true(glued.ratio() > 1.0 && glued.threshold_db() < 0.0)
}

///|
test "MasterDynamics transparent default leaves stereo buffer bit-identical" {
  let sample_rate = @dsp.SampleRate(48000.0)
  let context = @dsp.DspContext(sample_rate~, block_size=8)
  let dynamics = @dsp.MasterDynamics(sample_rate)
  let stereo_buffer = @dsp.StereoBuffer::filled(8)
  for sample_index in 0..<8 {
    let signal = Float::from_double((sample_index - 3).to_double() * 0.4)
    stereo_buffer.left().set(sample_index, signal)
    stereo_buffer.right().set(sample_index, -signal * 0.75)
  }
  dynamics.process(context, stereo_buffer)
  for sample_index in 0..<8 {
    let signal = Float::from_double((sample_index - 3).to_double() * 0.4)
    assert_eq(stereo_buffer.left().get(sample_index), signal)
    assert_eq(stereo_buffer.right().get(sample_index), -signal * 0.75)
  }
}

///|
test "MasterDynamics soft clipper preserves unity gain below knee and bounds peaks under 1.0" {
  let sample_rate = @dsp.SampleRate(48000.0)
  let context = @dsp.DspContext(sample_rate~, block_size=4)
  let config = @dsp.MasterDynamicsConfig(drive=0.5)
  let dynamics = @dsp.MasterDynamics(sample_rate, config~)
  let stereo_buffer = @dsp.StereoBuffer::filled(4)
  // Quiet signal below knee (1 - 0.5*0.65 = 0.675) stays bit-identical unity gain
  stereo_buffer.left().set(0, 0.25)
  stereo_buffer.right().set(0, -0.25)
  // Hot peak above knee is smoothly clipped strictly under 1.0
  stereo_buffer.left().set(1, 2.5)
  stereo_buffer.right().set(1, -2.5)
  dynamics.process(context, stereo_buffer)
  assert_eq(stereo_buffer.left().get(0), (0.25 : Float))
  assert_eq(stereo_buffer.right().get(0), (-0.25 : Float))
  assert_true(
    (stereo_buffer.left().get(1) + stereo_buffer.right().get(1)).abs() < 1.0e-6,
  )
  assert_true(
    stereo_buffer.left().get(1) > 0.9 && stereo_buffer.left().get(1) < 1.0,
  )
}

///|
test "MasterDynamics stereo-linked compressor reduces gain identically on L and R" {
  let sample_rate = @dsp.SampleRate(48000.0)
  let context = @dsp.DspContext(sample_rate~, block_size=256)
  let config = @dsp.MasterDynamicsConfig(
    threshold_db=-12.0,
    ratio=4.0,
    attack=0.001,
    release=0.050,
  )
  let dynamics = @dsp.MasterDynamics(sample_rate, config~)
  let stereo_buffer = @dsp.StereoBuffer::filled(256)
  // Left is hot (0.8), Right is half of Left (0.4): stereo link preserves 2:1 ratio
  for sample_index in 0..<256 {
    stereo_buffer.left().set(sample_index, 0.8)
    stereo_buffer.right().set(sample_index, 0.4)
  }
  dynamics.process(context, stereo_buffer)
  let final_left = stereo_buffer.left().get(255)
  let final_right = stereo_buffer.right().get(255)
  assert_true(final_left < 0.6)
  assert_true((final_left / final_right - 2.0).abs() < 1.0e-4)
}

///|
test "MasterDynamics sanitizes non-finite input without poisoning envelope state" {
  let sample_rate = @dsp.SampleRate(48000.0)
  let context = @dsp.DspContext(sample_rate~, block_size=4)
  let config = @dsp.MasterDynamicsConfig(
    drive=0.4,
    threshold_db=-12.0,
    ratio=4.0,
    makeup_gain_db=2.0,
  )
  let dynamics = @dsp.MasterDynamics(sample_rate, config~)
  let stereo_buffer = @dsp.StereoBuffer::filled(4)
  let nan = Float::from_double(0.0 / 0.0)
  let inf = Float::from_double(1.0 / 0.0)
  stereo_buffer.left().set(0, nan)
  stereo_buffer.right().set(0, inf)
  stereo_buffer.left().set(1, 0.25)
  stereo_buffer.right().set(1, 0.25)
  dynamics.process(context, stereo_buffer)
  assert_eq(stereo_buffer.left().get(0), (0.0 : Float))
  assert_eq(stereo_buffer.right().get(0), (0.0 : Float))
  assert_true(
    !stereo_buffer.left().get(1).is_nan() &&
    !stereo_buffer.left().get(1).is_inf(),
  )
  assert_true(stereo_buffer.left().get(1) > 0.0)
}
