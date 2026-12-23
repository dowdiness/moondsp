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

  // updated preserves omitted fields and returns an equal value when matching constructor.
  let via_ctor = @dsp.SoftSaturator(drive=3.0, asymmetry=0.25)
  @debug.assert_eq(asym, via_ctor)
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

  // Non-finite inputs map safely to 0.0.
  let nan = Float::from_double(@double.not_a_number)
  let inf = Float::from_double(@double.infinity)
  @debug.assert_eq(unity.tick(nan), (0.0 : Float))
  @debug.assert_eq(unity.tick(inf), (0.0 : Float))
  @debug.assert_eq(driven.tick(nan), (0.0 : Float))
  @debug.assert_eq(driven.tick(inf), (0.0 : Float))

  // Validation rejects non-positive/non-finite drive and out-of-range asymmetry.
  let zero_drive : Result[@dsp.SoftSaturator, @dsp.DspValueError] = Ok(
    @dsp.SoftSaturator(drive=0.0),
  ) catch {
    e => Err(e)
  }
  assert_true(zero_drive is Err(@dsp.InvalidSaturationDrive(_)))
  let bad_drive : Result[@dsp.SoftSaturator, @dsp.DspValueError] = Ok(
    @dsp.SoftSaturator(drive=-0.1),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_drive is Err(@dsp.InvalidSaturationDrive(_)))
  let bad_asym : Result[@dsp.SoftSaturator, @dsp.DspValueError] = Ok(
    @dsp.SoftSaturator(asymmetry=0.75),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_asym is Err(@dsp.InvalidAsymmetry(_)))
}

///|
test "Decimator performs deterministic fractional downsampling, bit quantization, and reset" {
  // Default (rate_ratio=1.0, bit_depth=None) is transparent pass-through.
  let bypass = @dsp.Decimator()
  for sample in [(-0.75 : Float), -0.25, 0.0, 0.33, 0.9] {
    @debug.assert_eq(bypass.tick(sample), sample)
  }

  // Exact 2x downsampling (rate_ratio=0.5): [x0, x0, x2, x2, x4, x4].
  let half = @dsp.Decimator(rate_ratio=0.5)
  let input : FixedArray[Float] = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]
  let expected : FixedArray[Float] = [0.1, 0.1, 0.3, 0.3, 0.5, 0.5]
  for i in 0..<input.length() {
    @debug.assert_eq(half.tick(input[i]), expected[i])
  }

  // Fractional ratio (rate_ratio=0.4) latches on deterministic sample indices (0, 3, 5, 8...).
  let frac = @dsp.Decimator(rate_ratio=0.4)
  let frac_out : Array[Float] = []
  for i in 0..<10 {
    frac_out.push(frac.tick(Float::from_int(i) * 0.1))
  }
  @debug.assert_eq(frac_out[0], (0.0 : Float))
  @debug.assert_eq(frac_out[1], (0.0 : Float))
  @debug.assert_eq(frac_out[2], (0.0 : Float))
  @debug.assert_eq(frac_out[3], (0.3 : Float))
  @debug.assert_eq(frac_out[4], (0.3 : Float))
  @debug.assert_eq(frac_out[5], (0.5 : Float))
  @debug.assert_eq(frac_out[6], (0.5 : Float))
  @debug.assert_eq(frac_out[7], (0.5 : Float))
  @debug.assert_eq(frac_out[8], (0.8 : Float))
  @debug.assert_eq(frac_out[9], (0.8 : Float))

  // Bit-depth quantization alone (rate_ratio=1.0, bit_depth=2 -> levels = 2.0, step = 0.5).
  let crush = @dsp.Decimator(bit_depth=2)
  @debug.assert_eq(crush.tick(0.0), (0.0 : Float))
  @debug.assert_eq(crush.tick(0.1), (0.0 : Float))
  @debug.assert_eq(crush.tick(0.3), (0.5 : Float))
  @debug.assert_eq(crush.tick(-0.3), (-0.5 : Float))
  @debug.assert_eq(crush.tick(1.5), (1.0 : Float))
  @debug.assert_eq(crush.tick(-1.5), (-1.0 : Float))

  // copy_state_from and reset.
  let a = @dsp.Decimator(rate_ratio=0.25, bit_depth=4)
  ignore(a.tick(0.75))
  ignore(a.tick(0.1))
  let b = @dsp.Decimator(rate_ratio=0.25, bit_depth=4)
  b.copy_state_from(a)
  @debug.assert_eq(b.tick(0.2), a.tick(0.2))
  b.reset()
  let fresh = @dsp.Decimator(rate_ratio=0.25, bit_depth=4)
  @debug.assert_eq(b.tick(0.6), fresh.tick(0.6))

  // set_rate_ratio / set_bit_depth and process_in_place (both quantized and unquantized).
  let blk_plain = @dsp.Decimator(rate_ratio=0.5)
  let buf1 = @dsp.AudioBuffer::copy_of([0.2, 0.9, 0.4, 0.8])
  blk_plain.process_in_place(buf1.mut_view(end=3))
  @debug.assert_eq(buf1.get(0), (0.2 : Float))
  @debug.assert_eq(buf1.get(1), (0.2 : Float))
  @debug.assert_eq(buf1.get(2), (0.4 : Float))
  @debug.assert_eq(buf1.get(3), (0.8 : Float))

  blk_plain.set_bit_depth(Some(2))
  blk_plain.set_rate_ratio(1.0)
  blk_plain.reset()
  let buf2 = @dsp.AudioBuffer::copy_of([0.3, -0.3, 0.8])
  blk_plain.process_in_place(buf2.mut_view(end=2))
  @debug.assert_eq(buf2.get(0), (0.5 : Float))
  @debug.assert_eq(buf2.get(1), (-0.5 : Float))
  @debug.assert_eq(buf2.get(2), (0.8 : Float))

  // Disabling bit depth returns to unquantized pass-through.
  blk_plain.set_bit_depth(None)
  @debug.assert_eq(blk_plain.tick(0.37), (0.37 : Float))

  // Non-finite input resets state safely and outputs 0.0.
  let nan = Float::from_double(@double.not_a_number)
  let poisoned = @dsp.Decimator(rate_ratio=0.25)
  ignore(poisoned.tick(0.5))
  @debug.assert_eq(poisoned.tick(nan), (0.0 : Float))
  @debug.assert_eq(poisoned.tick(0.6), (0.6 : Float))

  // Validation rejects invalid ratios and bit depths.
  let bad_ratio : Result[@dsp.Decimator, @dsp.DspValueError] = Ok(
    @dsp.Decimator(rate_ratio=0.0),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_ratio is Err(@dsp.InvalidDecimationRatio(_)))
  let bad_ratio_hi : Result[@dsp.Decimator, @dsp.DspValueError] = Ok(
    @dsp.Decimator(rate_ratio=1.5),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_ratio_hi is Err(@dsp.InvalidDecimationRatio(_)))
  let bad_bits : Result[@dsp.Decimator, @dsp.DspValueError] = Ok(
    @dsp.Decimator(bit_depth=0),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_bits is Err(@dsp.InvalidBitDepth(_)))
  let bad_bits_hi : Result[@dsp.Decimator, @dsp.DspValueError] = Ok(
    @dsp.Decimator(bit_depth=25),
  ) catch {
    e => Err(e)
  }
  assert_true(bad_bits_hi is Err(@dsp.InvalidBitDepth(_)))
}
