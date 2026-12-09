///|
fn reverb_test_context() -> @dsp.DspContext raise {
  DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=128)
}

///|
fn render_reverb_block(
  reverb : @dsp.StereoReverb,
  context : @dsp.DspContext,
  left_input : @dsp.AudioBuffer,
  right_input : @dsp.AudioBuffer,
  left_output : @dsp.AudioBuffer,
  right_output : @dsp.AudioBuffer,
) -> (Double, Double) raise {
  reverb.process(
    context,
    input=@dsp.StereoBuffer(left=left_input, right=right_input),
    output=@dsp.StereoBuffer(left=left_output, right=right_output),
  )
  let mut energy = 0.0
  let mut stereo_difference = 0.0
  for i in 0..<context.block_size() {
    let left = left_output.get(i).to_double()
    let right = right_output.get(i).to_double()
    assert_true(@dsp.is_finite(left))
    assert_true(@dsp.is_finite(right))
    energy += left * left + right * right
    stereo_difference += (left - right).abs()
  }
  (energy, stereo_difference)
}

///|
test "stereo reverb keeps a decorrelated tail after input stops" {
  let context = reverb_test_context()
  let reverb = @dsp.StereoReverb::StereoReverb(
    @dsp.SampleRate(48000.0),
    decay_seconds=2.4,
    damping=0.35,
  )
  let left_input = context.make_buffer()
  let right_input = context.make_buffer()
  let left_output = context.make_buffer()
  let right_output = context.make_buffer()
  left_input.set(0, 1.0)
  let mut tail_energy = 0.0
  let mut stereo_difference = 0.0
  for block in 0..<900 {
    let (energy, difference) = render_reverb_block(
      reverb, context, left_input, right_input, left_output, right_output,
    )
    if block > 20 {
      tail_energy += energy
      stereo_difference += difference
    }
    left_input.fill(0.0)
  }
  assert_true(tail_energy > 0.000001)
  assert_true(stereo_difference > 0.000001)
}

///|
test "longer reverb T60 retains more late energy" {
  let context = reverb_test_context()
  let short = @dsp.StereoReverb::StereoReverb(
    @dsp.SampleRate(48000.0),
    decay_seconds=0.4,
    damping=0.35,
  )
  let long = @dsp.StereoReverb::StereoReverb(
    @dsp.SampleRate(48000.0),
    decay_seconds=2.4,
    damping=0.35,
  )
  let short_left_input = context.make_buffer()
  let short_right_input = context.make_buffer()
  let long_left_input = context.make_buffer()
  let long_right_input = context.make_buffer()
  let short_left = context.make_buffer()
  let short_right = context.make_buffer()
  let long_left = context.make_buffer()
  let long_right = context.make_buffer()
  short_left_input.set(0, 1.0)
  long_left_input.set(0, 1.0)
  let mut short_late_energy = 0.0
  let mut long_late_energy = 0.0
  for block in 0..<900 {
    let (short_energy, _) = render_reverb_block(
      short, context, short_left_input, short_right_input, short_left, short_right,
    )
    let (long_energy, _) = render_reverb_block(
      long, context, long_left_input, long_right_input, long_left, long_right,
    )
    if block >= 600 {
      short_late_energy += short_energy
      long_late_energy += long_energy
    }
    short_left_input.fill(0.0)
    long_left_input.fill(0.0)
  }
  assert_true(long_late_energy > short_late_energy * 100.0)
}

///|
test "a non-finite history write comes out non-finite and the reverb goes on from a cleared state" {
  let one = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=1)
  for poison in [@double.not_a_number, @double.infinity, @double.neg_infinity] {
    let reverb = @dsp.StereoReverb::StereoReverb(@dsp.SampleRate(48000.0))
    let fresh = @dsp.StereoReverb::StereoReverb(@dsp.SampleRate(48000.0))
    let left_input = one.make_buffer()
    let right_input = one.make_buffer()
    let left = one.make_buffer()
    let right = one.make_buffer()
    let fresh_left = one.make_buffer()
    let fresh_right = one.make_buffer()
    // A tail in every delay line.
    for i in 0..<2000 {
      left_input.set(0, if i == 0 { 1.0 } else { 0.0 })
      reverb.process(
        one,
        input=@dsp.StereoBuffer(left=left_input, right=right_input),
        output=@dsp.StereoBuffer(left~, right~),
      )
    }
    left_input.set(0, Float::from_double(poison))
    reverb.process(
      one,
      input=@dsp.StereoBuffer(left=left_input, right=right_input),
      output=@dsp.StereoBuffer(left~, right~),
    )
    assert_true(!left.get(0).is_finite(), msg="\{poison}")
    assert_true(!right.get(0).is_finite(), msg="\{poison}")
    let mut energy = 0.0
    for i in 0..<4000 {
      left_input.set(0, if i == 0 { 1.0 } else { 0.0 })
      reverb.process(
        one,
        input=@dsp.StereoBuffer(left=left_input, right=right_input),
        output=@dsp.StereoBuffer(left~, right~),
      )
      fresh.process(
        one,
        input=@dsp.StereoBuffer(left=left_input, right=right_input),
        output=@dsp.StereoBuffer(left=fresh_left, right=fresh_right),
      )
      assert_eq(left.get(0), fresh_left.get(0))
      assert_eq(right.get(0), fresh_right.get(0))
      energy += left.get(0).to_double() * left.get(0).to_double() +
        right.get(0).to_double() * right.get(0).to_double()
    }
    assert_true(energy > 0.0)
  }
}

///|
test "reset clears a reverb's tail" {
  let context = reverb_test_context()
  let reverb = @dsp.StereoReverb::StereoReverb(@dsp.SampleRate(48000.0))
  let left_input = context.make_buffer()
  let right_input = context.make_buffer()
  let left_output = context.make_buffer()
  let right_output = context.make_buffer()
  left_input.set(0, 1.0)
  for _ in 0..<20 {
    ignore(
      render_reverb_block(
        reverb, context, left_input, right_input, left_output, right_output,
      ),
    )
    left_input.fill(0.0)
  }
  reverb.reset()
  let (energy, _) = render_reverb_block(
    reverb, context, left_input, right_input, left_output, right_output,
  )
  assert_true(energy == 0.0)
}

///|
/// `x` (positive) one ulp up.
fn ulp_above(x : Double) -> Double {
  (x.reinterpret_as_uint64() + 1UL).reinterpret_as_double()
}

///|
/// `x` (positive) one ulp down.
fn ulp_below(x : Double) -> Double {
  (x.reinterpret_as_uint64() - 1UL).reinterpret_as_double()
}

///|
/// A reverb parameter candidate for the accepted range `low` to `high`
/// (positive): mostly its ends and their neighbours one ulp away, signed
/// zeros and non-finite values, then values around the range, then any
/// double.
fn reverb_candidate(bits : UInt64, low : Double, high : Double) -> Double {
  let edges : FixedArray[Double] = [
    low,
    high,
    ulp_above(low),
    ulp_below(high),
    ulp_above(high),
    if low > 0.0 {
      ulp_below(low)
    } else {
      -5.0e-324
    },
    0.0,
    -0.0,
    @double.not_a_number,
    @double.infinity,
    @double.neg_infinity,
  ]
  match bits % 3UL {
    0UL => edges[((bits >> 2) % edges.length().to_uint64()).to_int()]
    1UL =>
      low -
      1.0 +
      ((bits >> 2) % 1000001UL).to_double() / 1000000.0 * (high - low + 2.0)
    _ => bits.reinterpret_as_double()
  }
}

///|
test "prop: StereoReverb raises exactly outside decay 0.2 to 20 s and damping 0 to 0.95" {
  let rate = @dsp.SampleRate(8000.0)
  @qc.quick_check_fn(
    (bits : (UInt64, UInt64)) => {
      let decay_seconds = reverb_candidate(bits.0, 0.2, 20.0)
      let damping = reverb_candidate(bits.1, 0.0, 0.95)
      let decay_valid = @dsp.is_finite(decay_seconds) &&
        0.2 <= decay_seconds &&
        decay_seconds <= 20.0
      let damping_valid = @dsp.is_finite(damping) &&
        0.0 <= damping &&
        damping <= 0.95
      match
        (Ok(@dsp.StereoReverb(rate, decay_seconds~, damping~)) catch {
          e => Err(e)
        }) {
        Ok(_) => decay_valid && damping_valid
        Err(@dsp.InvalidDecayTime(given)) =>
          !decay_valid &&
          given.reinterpret_as_uint64() == decay_seconds.reinterpret_as_uint64()
        Err(@dsp.InvalidDamping(given)) =>
          decay_valid &&
          !damping_valid &&
          given.reinterpret_as_uint64() == damping.reinterpret_as_uint64()
        Err(_) => false
      }
    },
    max_success=2000,
  )
}

///|
test "StereoReverb rejects extreme sample rates without Int32 overflow" {
  let max_accepted : Result[@dsp.StereoReverb, Error] = Ok(
    @dsp.StereoReverb(@dsp.SampleRate(28_196_468.0)),
  ) catch {
    e => Err(e)
  }
  assert_true(max_accepted is Ok(_))
  for hz in [28_196_469.0, 5.8e10, 1.0e12, 1.0e308] {
    let rate = @dsp.SampleRate(hz)
    let result : Result[@dsp.StereoReverb, Error] = Ok(@dsp.StereoReverb(rate)) catch {
      e => Err(e)
    }
    assert_true(result is Err(@dsp.InvalidSampleRate(_)))
  }
}
