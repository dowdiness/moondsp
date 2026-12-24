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

  // bit_depth=1 mid-tread preserves exact 0.0 and produces 3 levels: {-1.0, 0.0, +1.0}.
  let one_bit = @dsp.Decimator(bit_depth=1)
  @debug.assert_eq(one_bit.tick(-0.6), (-1.0 : Float))
  @debug.assert_eq(one_bit.tick(-0.4), (0.0 : Float))
  @debug.assert_eq(one_bit.tick(0.0), (0.0 : Float))
  @debug.assert_eq(one_bit.tick(0.4), (0.0 : Float))
  @debug.assert_eq(one_bit.tick(0.6), (1.0 : Float))

  // bit_depth=24 preserves exact full-scale and binary32 grid points.
  let full_bits = @dsp.Decimator(bit_depth=24)
  @debug.assert_eq(full_bits.tick(0.0), (0.0 : Float))
  @debug.assert_eq(full_bits.tick(1.0), (1.0 : Float))
  @debug.assert_eq(full_bits.tick(-1.0), (-1.0 : Float))
  let near_one = Float::from_int((1 << 23) - 1) / Float::from_int(1 << 23)
  @debug.assert_eq(full_bits.tick(near_one), near_one)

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

  // Non-finite input resets state safely and outputs 0.0 (both tick and process_in_place).
  let nan = Float::from_double(@double.not_a_number)
  let poisoned = @dsp.Decimator(rate_ratio=0.25)
  ignore(poisoned.tick(0.5))
  @debug.assert_eq(poisoned.tick(nan), (0.0 : Float))
  @debug.assert_eq(poisoned.tick(0.6), (0.6 : Float))

  let blk_poison = @dsp.Decimator(rate_ratio=0.25)
  let buf3 = @dsp.AudioBuffer::copy_of([0.5, 0.1, nan, 0.7, 0.2])
  blk_poison.process_in_place(buf3.mut_view())
  @debug.assert_eq(buf3.get(0), (0.5 : Float))
  @debug.assert_eq(buf3.get(1), (0.5 : Float))
  @debug.assert_eq(buf3.get(2), (0.0 : Float))
  @debug.assert_eq(buf3.get(3), (0.7 : Float))
  @debug.assert_eq(buf3.get(4), (0.7 : Float))

  // Validation rejects invalid/stalling ratios and out-of-range bit depths
  // (including through setters).
  for
    bad_ratio in [
      0.0, -0.25, 1.5, 1.0e-10, @double.not_a_number, @double.infinity,
    ] {
    let res : Result[@dsp.Decimator, @dsp.DspValueError] = Ok(
      @dsp.Decimator(rate_ratio=bad_ratio),
    ) catch {
      e => Err(e)
    }
    assert_true(res is Err(@dsp.InvalidDecimationRatio(_)))
    let set_res : Result[Unit, @dsp.DspValueError] = Ok(
      blk_plain.set_rate_ratio(bad_ratio),
    ) catch {
      e => Err(e)
    }
    assert_true(set_res is Err(@dsp.InvalidDecimationRatio(_)))
  }
  // Smallest binary32 ratio that still advances phase (2^-24) is accepted.
  let min_ratio = 1.0 / 16777216.0
  let slow = @dsp.Decimator(rate_ratio=min_ratio)
  @debug.assert_eq(slow.tick(0.4), (0.4 : Float))

  for bad_bits in [0, -1, 25] {
    let res : Result[@dsp.Decimator, @dsp.DspValueError] = Ok(
      @dsp.Decimator(bit_depth=bad_bits),
    ) catch {
      e => Err(e)
    }
    assert_true(res is Err(@dsp.InvalidBitDepth(_)))
    let set_res : Result[Unit, @dsp.DspValueError] = Ok(
      blk_plain.set_bit_depth(Some(bad_bits)),
    ) catch {
      e => Err(e)
    }
    assert_true(set_res is Err(@dsp.InvalidBitDepth(_)))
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
test "prop: Decimator bit quantization is odd, finite, and bounded in [-1, 1]" {
  @qc.quick_check_fn((input : (Int32, Int32)) => {
    let (raw_bits, raw_sample) = input
    let bits = (raw_bits.to_int64().abs() % 24L).to_int() + 1
    let s_s = (raw_sample.to_int64() % 2001L).to_double()
    let sample = Float::from_double(s_s / 1000.0)
    let dec = @dsp.Decimator(bit_depth=bits) catch { _ => return false }
    if dec.tick(0.0) != 0.0 {
      return false
    }
    let yp = dec.tick(sample)
    let yn = dec.tick(-sample)
    yp.is_finite() &&
    yn.is_finite() &&
    yp >= -1.0 &&
    yp <= 1.0 &&
    yn >= -1.0 &&
    yn <= 1.0 &&
    (yp + yn).abs() < 1.0e-6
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

///|
test "Decimator latches unit reciprocals 1/3, 1/5, 1/7, and 1/48000 on exact sample boundaries" {
  let cases : Array[(Double, Array[Int32], Int32)] = [
    (1.0 / 3.0, [0, 3, 6, 9], 12),
    (0.2, [0, 5, 10, 15], 16),
    (1.0 / 7.0, [0, 7, 14, 21], 22),
  ]
  for entry in cases {
    let (ratio, expected, total) = entry
    let d = @dsp.Decimator(rate_ratio=ratio)
    let latches : Array[Int32] = []
    for i in 0..<total {
      let x = Float::from_int(i)
      if d.tick(x) == x {
        latches.push(i)
      }
    }
    @debug.assert_eq(latches, expected)
  }

  let slow = @dsp.Decimator(rate_ratio=1.0 / 48000.0)
  ignore(slow.tick(0.0))
  let mut next = -1
  for i in 1..<=48000 {
    if slow.tick(1.0) == 1.0 {
      next = i
      break
    }
  }
  @debug.assert_eq(next, 48000)
}

///|
test "Decimator mid-tread quantizer rounds 0.49999997 toward zero at bit_depth=1" {
  let d = @dsp.Decimator(bit_depth=1)
  let x : Float = 0.49999997
  assert_true(x < 0.5)
  @debug.assert_eq(d.tick(x), (0.0 : Float))
  @debug.assert_eq(d.tick(-x), (0.0 : Float))
  @debug.assert_eq(d.tick(0.5), (1.0 : Float))
  @debug.assert_eq(d.tick(-0.5), (-1.0 : Float))
}
