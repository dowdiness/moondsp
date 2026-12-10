///|
test "MasterDynamicsConfig defaults are transparent and validates with specific errors" {
  let def = @dsp.MasterDynamicsConfig::default()
  assert_true(def.is_transparent())
  assert_eq(def.drive(), 0.0)
  assert_eq(def.threshold_db(), 0.0)
  assert_eq(def.ratio(), 1.0)
  assert_eq(def.makeup_db(), 0.0)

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
    (Err(@dsp.MasterDynamicsConfig(makeup_db=-1.0)) catch { e => Ok(e) })
    is Ok(InvalidMakeupDb(_)),
  )
  assert_true(
    (Err(@dsp.MasterDynamicsConfig(makeup_db=13.0)) catch { e => Ok(e) })
    is Ok(InvalidMakeupDb(_)),
  )

  // Macro constructor validation and transparency
  assert_true(@dsp.MasterDynamicsConfig::glue().is_transparent())
  assert_true(
    (Err(@dsp.MasterDynamicsConfig::glue(comp=1.5)) catch { e => Ok(e) })
    is Ok(InvalidCompAmount(_)),
  )
  let glued = @dsp.MasterDynamicsConfig::glue(drive=0.4, comp=0.5)
  assert_true(!glued.is_transparent())
  assert_eq(glued.drive(), 0.4)
  assert_true(glued.ratio() > 1.0 && glued.threshold_db() < 0.0)
}

///|
test "MasterDynamics transparent default leaves stereo buffer bit-identical" {
  let sr = @dsp.SampleRate(48000.0)
  let ctx = @dsp.DspContext(sample_rate=sr, block_size=8)
  let dynamics = @dsp.MasterDynamics(sr)
  let buf = @dsp.StereoBuffer::filled(8)
  for i in 0..<8 {
    let x = Float::from_double((i - 3).to_double() * 0.4)
    buf.left().set(i, x)
    buf.right().set(i, -x * 0.75)
  }
  dynamics.process(ctx, buf)
  for i in 0..<8 {
    let x = Float::from_double((i - 3).to_double() * 0.4)
    assert_eq(buf.left().get(i), x)
    assert_eq(buf.right().get(i), -x * 0.75)
  }
}

///|
test "MasterDynamics soft clipper preserves unity gain below knee and bounds peaks under 1.0" {
  let sr = @dsp.SampleRate(48000.0)
  let ctx = @dsp.DspContext(sample_rate=sr, block_size=4)
  let cfg = @dsp.MasterDynamicsConfig(drive=0.5)
  let dynamics = @dsp.MasterDynamics(sr, config=cfg)
  let buf = @dsp.StereoBuffer::filled(4)
  // Quiet signal below knee (1 - 0.5*0.65 = 0.675) stays bit-identical unity gain
  buf.left().set(0, 0.25)
  buf.right().set(0, -0.25)
  // Hot peak above knee is smoothly clipped strictly under 1.0
  buf.left().set(1, 2.5)
  buf.right().set(1, -2.5)
  dynamics.process(ctx, buf)
  assert_eq(buf.left().get(0), (0.25 : Float))
  assert_eq(buf.right().get(0), (-0.25 : Float))
  assert_true((buf.left().get(1) + buf.right().get(1)).abs() < 1.0e-6)
  assert_true(buf.left().get(1) > 0.9 && buf.left().get(1) < 1.0)
}

///|
test "MasterDynamics stereo-linked compressor reduces gain identically on L and R" {
  let sr = @dsp.SampleRate(48000.0)
  let ctx = @dsp.DspContext(sample_rate=sr, block_size=256)
  let cfg = @dsp.MasterDynamicsConfig(
    threshold_db=-12.0,
    ratio=4.0,
    attack=0.001,
    release=0.050,
  )
  let dynamics = @dsp.MasterDynamics(sr, config=cfg)
  let buf = @dsp.StereoBuffer::filled(256)
  // Left is hot (0.8), Right is half of Left (0.4): stereo link preserves 2:1 ratio
  for i in 0..<256 {
    buf.left().set(i, 0.8)
    buf.right().set(i, 0.4)
  }
  dynamics.process(ctx, buf)
  let l_end = buf.left().get(255)
  let r_end = buf.right().get(255)
  assert_true(l_end < 0.6)
  assert_true((l_end / r_end - 2.0).abs() < 1.0e-4)
}

///|
test "MasterDynamics sanitizes non-finite input without poisoning envelope state" {
  let sr = @dsp.SampleRate(48000.0)
  let ctx = @dsp.DspContext(sample_rate=sr, block_size=4)
  let cfg = @dsp.MasterDynamicsConfig(
    drive=0.4,
    threshold_db=-12.0,
    ratio=4.0,
    makeup_db=2.0,
  )
  let dynamics = @dsp.MasterDynamics(sr, config=cfg)
  let buf = @dsp.StereoBuffer::filled(4)
  let nan = Float::from_double(0.0 / 0.0)
  let inf = Float::from_double(1.0 / 0.0)
  buf.left().set(0, nan)
  buf.right().set(0, inf)
  buf.left().set(1, 0.25)
  buf.right().set(1, 0.25)
  dynamics.process(ctx, buf)
  assert_eq(buf.left().get(0), (0.0 : Float))
  assert_eq(buf.right().get(0), (0.0 : Float))
  assert_true(!buf.left().get(1).is_nan() && !buf.left().get(1).is_inf())
  assert_true(buf.left().get(1) > 0.0)
}
