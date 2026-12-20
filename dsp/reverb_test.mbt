///|
fn reverb_test_context() -> @dsp.DspContext raise {
  DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=128)
}

///|
fn render_reverb_block(
  reverb : @dsp.StereoReverb,
  context : @dsp.DspContext,
  input : @dsp.StereoBuffer,
  output : @dsp.StereoBuffer,
) -> (Double, Double) raise {
  reverb.process(input=input.view(), output=output.mut_view())
  let mut energy = 0.0
  let mut stereo_difference = 0.0
  for i in 0..<context.block_size() {
    let left = output.left().get(i).to_double()
    let right = output.right().get(i).to_double()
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
  let input = context.make_stereo_buffer()
  let output = context.make_stereo_buffer()
  input.left().set(0, 1.0)
  let mut tail_energy = 0.0
  let mut stereo_difference = 0.0
  for block in 0..<900 {
    let (energy, difference) = render_reverb_block(
      reverb, context, input, output,
    )
    if block > 20 {
      tail_energy += energy
      stereo_difference += difference
    }
    input.fill(0.0)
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
  let short_input = context.make_stereo_buffer()
  let long_input = context.make_stereo_buffer()
  let short_output = context.make_stereo_buffer()
  let long_output = context.make_stereo_buffer()
  short_input.left().set(0, 1.0)
  long_input.left().set(0, 1.0)
  let mut short_late_energy = 0.0
  let mut long_late_energy = 0.0
  for block in 0..<900 {
    let (short_energy, _) = render_reverb_block(
      short, context, short_input, short_output,
    )
    let (long_energy, _) = render_reverb_block(
      long, context, long_input, long_output,
    )
    if block >= 600 {
      short_late_energy += short_energy
      long_late_energy += long_energy
    }
    short_input.fill(0.0)
    long_input.fill(0.0)
  }
  assert_true(long_late_energy > short_late_energy * 100.0)
}

///|
test "a non-finite history write comes out non-finite and the reverb goes on from a cleared state" {
  let one = @dsp.DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=1)
  for poison in [@double.not_a_number, @double.infinity, @double.neg_infinity] {
    let reverb = @dsp.StereoReverb::StereoReverb(@dsp.SampleRate(48000.0))
    let fresh = @dsp.StereoReverb::StereoReverb(@dsp.SampleRate(48000.0))
    let input = one.make_stereo_buffer()
    let output = one.make_stereo_buffer()
    let fresh_output = one.make_stereo_buffer()
    // A tail in every delay line.
    for i in 0..<2000 {
      input.left().set(0, if i == 0 { 1.0 } else { 0.0 })
      reverb.process(input=input.view(), output=output.mut_view())
    }
    input.left().set(0, Float::from_double(poison))
    reverb.process(input=input.view(), output=output.mut_view())
    assert_true(!output.left().get(0).is_finite(), msg="\{poison}")
    assert_true(!output.right().get(0).is_finite(), msg="\{poison}")
    let mut energy = 0.0
    for i in 0..<4000 {
      input.left().set(0, if i == 0 { 1.0 } else { 0.0 })
      reverb.process(input=input.view(), output=output.mut_view())
      fresh.process(input=input.view(), output=fresh_output.mut_view())
      assert_eq(output.left().get(0), fresh_output.left().get(0))
      assert_eq(output.right().get(0), fresh_output.right().get(0))
      energy += output.left().get(0).to_double() *
        output.left().get(0).to_double() +
        output.right().get(0).to_double() * output.right().get(0).to_double()
    }
    assert_true(energy > 0.0)
  }
}

///|
test "reset clears a reverb's tail" {
  let context = reverb_test_context()
  let reverb = @dsp.StereoReverb::StereoReverb(@dsp.SampleRate(48000.0))
  let input = context.make_stereo_buffer()
  let output = context.make_stereo_buffer()
  input.left().set(0, 1.0)
  for _ in 0..<20 {
    ignore(render_reverb_block(reverb, context, input, output))
    input.fill(0.0)
  }
  reverb.reset()
  let (energy, _) = render_reverb_block(reverb, context, input, output)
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
  @cqc.check(
    (hz : ExtremeSampleRate) => {
      let rate = @dsp.SampleRate(hz.0)
      let result : Result[@dsp.StereoReverb, Error] = Ok(
        @dsp.StereoReverb(rate),
      ) catch {
        e => Err(e)
      }
      assert_true(result is Err(@dsp.InvalidSampleRate(_)))
      true
    },
    observe=hz => {
      [
        @cqc.classify(hz.0 < 1.0e9, "just above max"),
        @cqc.classify(hz.0 >= 1.0e300, "near f64 max"),
      ]
    },
    count=60,
  )
}

///|
#derive(Debug)
priv struct ExtremeSampleRate(Double)

///|
impl @cqc.Arbitrary for ExtremeSampleRate with fn arbitrary(size, rs) {
  @cqc.frequency([
    (
      2,
      @cqc.int_range(0, 1_000_000, inclusive=false).map(d => {
        28_196_469.0 + d.to_double()
      }),
    ),
    (
      1,
      @cqc.int_range(1, 1001, inclusive=false).map(k => 1.0e9 * k.to_double()),
    ),
    (
      1,
      @cqc.int_range(1, 1001, inclusive=false).map(k => 1.0e12 * k.to_double()),
    ),
    (
      1,
      @cqc.int_range(1, 1001, inclusive=false).map(k => 1.0e308 / k.to_double()),
    ),
  ])
  .map(hz => ExtremeSampleRate(hz))
  .run(size, rs)
}

///|
impl @cqc.Shrink for ExtremeSampleRate with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 28_196_469.0)
  .filter(d => d >= 0.0)
  .map(d => ExtremeSampleRate(28_196_469.0 + d))
}
