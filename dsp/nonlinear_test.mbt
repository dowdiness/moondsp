///|
test "saturate_sample is smooth, unity-slope at zero, odd, and bounded in [-1, 1]" {
  // Exact zero and unity slope near zero.
  @debug.assert_eq(@dsp.saturate_sample(0.0), (0.0 : Float))
  let tiny : Float = 0.001
  assert_true((@dsp.saturate_sample(tiny) - tiny).abs() < 1.0e-7)

  // Odd symmetry and monotonic compression on [-3, 3].
  let mut prev : Float = -1.0
  for step in -30..<=30 {
    let x = Float::from_int(step) * 0.1
    let y = @dsp.saturate_sample(x)
    assert_true(y >= -1.0 && y <= 1.0)
    assert_true(y >= prev)
    assert_true((@dsp.saturate_sample(-x) + y).abs() < 1.0e-6)
    prev = y
  }

  // Exact saturation at and beyond ±3.0, plus non-finite handling.
  @debug.assert_eq(@dsp.saturate_sample(3.0), (1.0 : Float))
  @debug.assert_eq(@dsp.saturate_sample(-3.0), (-1.0 : Float))
  @debug.assert_eq(@dsp.saturate_sample(1000.0), (1.0 : Float))
  @debug.assert_eq(@dsp.saturate_sample(-1000.0), (-1.0 : Float))
  @debug.assert_eq(
    @dsp.saturate_sample(Float::from_double(@double.infinity)),
    (1.0 : Float),
  )
  @debug.assert_eq(
    @dsp.saturate_sample(Float::from_double(@double.neg_infinity)),
    (-1.0 : Float),
  )
  @debug.assert_eq(
    @dsp.saturate_sample(Float::from_double(@double.not_a_number)),
    (0.0 : Float),
  )
}

///|
test "SoftSaturator has unity small-signal gain, strict bounds, asymmetry, and updated" {
  // Default (drive=1.0, asymmetry=0.0): unity small-signal slope and bounded in [-1, 1].
  let unity = @dsp.SoftSaturator()
  @debug.assert_eq(unity.tick(0.0), (0.0 : Float))
  let small : Float = 0.005
  assert_true((unity.tick(small) - small).abs() < 1.0e-6)
  @debug.assert_eq(unity.tick(100.0), (1.0 : Float))
  @debug.assert_eq(unity.tick(-100.0), (-1.0 : Float))

  // Even very gentle drive stays strictly bounded in [-1, 1] for huge inputs.
  let gentle = @dsp.SoftSaturator(drive=0.01)
  assert_true(gentle.tick(1000.0) <= 1.0 && gentle.tick(1000.0) >= -1.0)

  // Stronger drive boosts mid-level signals while bounding peaks at ±1.0.
  let driven = @dsp.SoftSaturator(drive=3.0)
  @debug.assert_eq(driven.tick(0.0), (0.0 : Float))
  assert_true(driven.tick(0.25) > unity.tick(0.25))
  @debug.assert_eq(driven.tick(1.0), (1.0 : Float))
  @debug.assert_eq(driven.tick(-1.0), (-1.0 : Float))
  @debug.assert_eq(driven.tick(50.0), (1.0 : Float))
  @debug.assert_eq(driven.tick(-50.0), (-1.0 : Float))

  // Mild asymmetry keeps silence at 0.0, breaks odd symmetry, and pairs cleanly with DcBlocker.
  let asym = driven.updated(asymmetry=0.25)
  @debug.assert_eq(asym.tick(0.0), (0.0 : Float))
  assert_true((asym.tick(0.4) + asym.tick(-0.4)).abs() > 0.02)

  // Extreme asymmetry shifts output bounds up to ±(1 + |saturate_sample(0.5)|) ≈ ±1.466.
  let asym_pos = @dsp.SoftSaturator(asymmetry=0.5)
  let offset_pos = @dsp.saturate_sample(0.5)
  assert_true((asym_pos.tick(100.0) - (1.0 - offset_pos)).abs() < 1.0e-6)
  assert_true((asym_pos.tick(-100.0) - (-1.0 - offset_pos)).abs() < 1.0e-6)
  assert_true(asym_pos.tick(-100.0) < -1.46 && asym_pos.tick(-100.0) > -1.47)

  let asym_neg = @dsp.SoftSaturator(asymmetry=-0.5)
  assert_true(asym_neg.tick(100.0) > 1.46 && asym_neg.tick(100.0) < 1.47)

  // updated preserves omitted fields (including no-arg call) and matches constructor.
  let via_ctor = @dsp.SoftSaturator(drive=3.0, asymmetry=0.25)
  @debug.assert_eq(asym, via_ctor)
  @debug.assert_eq(asym.updated(), asym)
  let re_driven = asym.updated(drive=5.0)
  @debug.assert_eq(re_driven, @dsp.SoftSaturator(drive=5.0, asymmetry=0.25))

  // Pairing asymmetric saturator with DcBlocker removes induced dynamic DC offset.
  let rate = @dsp.SampleRate(48000.0)
  let dc = @dsp.DcBlocker::default(rate)
  let mut sum = 0.0
  let warmup = 4096
  let measure = 2048
  let omega = 2.0 * @math.PI * 220.0 / 48000.0
  for i in 0..<(warmup + measure) {
    let x = Float::from_double(@math.sin(omega * i.to_double()))
    let y = dc.tick(asym.tick(x))
    if i >= warmup {
      sum = sum + y.to_double()
    }
  }
  assert_true((sum / measure.to_double()).abs() < 1.0e-2)

  // process_in_place matches tick and leaves slice tail untouched.
  let buf = @dsp.AudioBuffer::copy_of([-0.5, 0.0, 0.5, 0.9])
  asym.process_in_place(buf.mut_view(end=3))
  @debug.assert_eq(buf.get(0), asym.tick(-0.5))
  @debug.assert_eq(buf.get(1), asym.tick(0.0))
  @debug.assert_eq(buf.get(2), asym.tick(0.5))
  @debug.assert_eq(buf.get(3), (0.9 : Float))

  // Non-finite inputs map safely to 0.0 even when asymmetry is non-zero.
  let nan = Float::from_double(@double.not_a_number)
  let inf = Float::from_double(@double.infinity)
  @debug.assert_eq(unity.tick(nan), (0.0 : Float))
  @debug.assert_eq(unity.tick(inf), (0.0 : Float))
  @debug.assert_eq(driven.tick(nan), (0.0 : Float))
  @debug.assert_eq(driven.tick(inf), (0.0 : Float))
  @debug.assert_eq(asym_pos.tick(nan), (0.0 : Float))
  @debug.assert_eq(asym_pos.tick(inf), (0.0 : Float))

  // Validation rejects non-positive/non-finite/Float-overflowing/underflowing drive
  // and out-of-range/non-finite asymmetry (including through `updated`).
  for
    bad_d in [
      0.0, -0.1, 1.0e-50, 1.0e40, @double.not_a_number, @double.infinity,
    ] {
    let res : Result[@dsp.SoftSaturator, @dsp.DspValueError] = Ok(
      @dsp.SoftSaturator(drive=bad_d),
    ) catch {
      e => Err(e)
    }
    assert_true(res is Err(@dsp.InvalidSaturationDrive(_)))
    let upd : Result[@dsp.SoftSaturator, @dsp.DspValueError] = Ok(
      unity.updated(drive=bad_d),
    ) catch {
      e => Err(e)
    }
    assert_true(upd is Err(@dsp.InvalidSaturationDrive(_)))
  }
  for bad_a in [-0.51, 0.75, @double.not_a_number, @double.infinity] {
    let res : Result[@dsp.SoftSaturator, @dsp.DspValueError] = Ok(
      @dsp.SoftSaturator(asymmetry=bad_a),
    ) catch {
      e => Err(e)
    }
    assert_true(res is Err(@dsp.InvalidAsymmetry(_)))
    let upd : Result[@dsp.SoftSaturator, @dsp.DspValueError] = Ok(
      unity.updated(asymmetry=bad_a),
    ) catch {
      e => Err(e)
    }
    assert_true(upd is Err(@dsp.InvalidAsymmetry(_)))
  }
}

///|
test "prop: SoftSaturator output is finite, preserves silence, and respects offset bounds" {
  @qc.quick_check_fn((input : (Int32, Int32, Int32)) => {
    let (raw_drive, raw_asym, raw_sample) = input
    // Map integers deterministically into drive in [0.01, 20.0], asymmetry in [-0.5, 0.5],
    // and sample in [-10.0, 10.0].
    let d_u = (raw_drive.to_int64().abs() % 2000L).to_double()
    let drive = 0.01 + d_u * 0.01
    let a_s = (raw_asym.to_int64() % 1001L).to_double()
    let asymmetry = a_s / 2000.0
    let s_s = (raw_sample.to_int64() % 20001L).to_double()
    let sample = Float::from_double(s_s / 2000.0)
    let sat = @dsp.SoftSaturator(drive~, asymmetry~) catch { _ => return false }
    if sat.tick(0.0) != 0.0 {
      return false
    }
    let y = sat.tick(sample)
    if !y.is_finite() {
      return false
    }
    let offset = @dsp.saturate_sample(Float::from_double(asymmetry))
    let lo : Float = -1.0 - offset - 1.0e-5
    let hi : Float = 1.0 - offset + 1.0e-5
    if y < lo || y > hi {
      return false
    }
    // Symmetric case (asymmetry = 0.0) must be strictly odd and bounded in [-1, 1].
    let sym = @dsp.SoftSaturator(drive~) catch { _ => return false }
    let yp = sym.tick(sample)
    let yn = sym.tick(-sample)
    yp >= -1.0 && yp <= 1.0 && (yp + yn).abs() < 1.0e-5
  })
}

///|
test "saturate_sample and SoftSaturator stay strictly <= 1.0 at 2.983661" {
  let x : Float = 2.983661
  let y = @dsp.saturate_sample(x)
  let sat = @dsp.SoftSaturator()
  assert_true(y <= 1.0 && sat.tick(x) <= 1.0)
  assert_true(@dsp.saturate_sample(-x) >= -1.0 && sat.tick(-x) >= -1.0)
}
