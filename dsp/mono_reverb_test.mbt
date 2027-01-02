///|
/// What comes back of one sample of 1, for so many samples.
fn impulse_response(reverb : @dsp.MonoReverb, count : Int32) -> Array[Double] {
  Array::makei(count, i => {
    reverb.tick(if i == 0 { 1.0 } else { 0.0 }).to_double()
  })
}

///|
fn energy(samples : ArrayView[Double]) -> Double {
  samples.iter().fold(init=0.0, (sum, x) => sum + x * x)
}

///|
test "the first echo of a mono reverb comes after its shortest line" {
  let heard = impulse_response(
    @dsp.MonoReverb(@dsp.SampleRate(22050.0), damping=0.0),
    600,
  )
  // 1116 samples at 44,100 Hz are 558 here. Lines of 558, 639 (638.5), 711 and 809 (808.5).
  assert_true(heard[:558].all(x => x == 0.0))
  // Each allpass lets −1/2 of it through at once, and noise comes out as loud as it goes in.
  let energy = [558.0, 639.0, 711.0, 809.0]
    .iter()
    .map(size => 1.0 / (1.0 - @math.pow(0.001, 2.0 * size / 22050.0 / 1.2)))
    .fold(init=0.0, (sum, x) => sum + x)
  assert_true((heard[558] - 0.25 / energy.sqrt()).abs() < 1.0e-6)
  // Damping does not touch the first echo, only what goes round again.
  let damped = impulse_response(
    @dsp.MonoReverb(@dsp.SampleRate(22050.0), damping=0.8),
    600,
  )
  assert_eq(damped[558], heard[558])
}

///|
test "a mono reverb falls by 60 dB in its decay, at each rate" {
  for hz in [22050.0, 48000.0] {
    for decay in [0.5, 2.0] {
      let rate = @dsp.SampleRate(hz)
      let second = hz.to_int()
      let reverb = @dsp.MonoReverb(rate, decay_seconds=decay, damping=0.0)
      let heard = impulse_response(reverb, second * 2)
      // A stretch of 0.3 s, and another that starts half a decay later.
      let length = second * 3 / 10
      let from = second / 5
      let to = from + (decay * 0.5 * hz).to_int()
      let fallen = 10.0 *
        @math.log10(
          energy(heard[from:from + length]) / energy(heard[to:to + length]),
        )
      assert_true((fallen - 30.0).abs() < 1.5)
    }
  }
}

///|
test "noise is about as loud after a mono reverb as before, whatever the decay" {
  for hz in [22050.0, 48000.0] {
    for decay in [0.2, 1.2, 3.0] {
      let reverb = @dsp.MonoReverb(
        @dsp.SampleRate(hz),
        decay_seconds=decay,
        damping=0.0,
      )
      let noise = @dsp.Noise(3)
      let mut before = 0.0
      let mut after = 0.0
      for i in 0..<(hz.to_int() * 6) {
        let sample = noise.tick()
        let wet = reverb.tick(sample).to_double()
        if i >= hz.to_int() * 3 {
          before += sample.to_double() * sample.to_double()
          after += wet * wet
        }
      }
      let change = 10.0 * @math.log10(after / before)
      assert_true(change.abs() < 1.0)
    }
  }
}

///|
/// How much of the sound of one sample is high, from 0 to 1.
fn brightness(hz : Double, damping : Double) -> Double raise {
  let reverb = @dsp.MonoReverb(@dsp.SampleRate(hz), damping~)
  // Low-passed, so that both rates get the same.
  let lowpass = @dsp.OnePoleLowPass(
    @dsp.CutoffFrequency::hz(2000.0, @dsp.SampleRate(hz)),
  )
  let low = @dsp.OnePoleLowPass(
    @dsp.CutoffFrequency::hz(800.0, @dsp.SampleRate(hz)),
  )
  let mut all = 0.0
  let mut high = 0.0
  for i in 0..<(hz * 0.6).to_int() {
    let wet = reverb.tick(lowpass.tick(if i == 0 { 1.0 } else { 0.0 }))
    let rest = (wet - low.tick(wet)).to_double()
    if i >= (hz * 0.3).to_int() {
      all += wet.to_double() * wet.to_double()
      high += rest * rest
    }
  }
  high / all
}

///|
test "damping takes the high tones first, as much at each rate" {
  let open = brightness(48000.0, 0.0)
  let damped = brightness(48000.0, 0.35)
  let dark = brightness(48000.0, 0.8)
  assert_true(damped < open * 0.8)
  assert_true(dark < damped * 0.8)
  let at_22050 = brightness(22050.0, 0.35)
  assert_true((at_22050 / damped - 1.0).abs() < 0.25)
}

///|
test "a mono reverb after reset is as new, and a block is sample after sample" {
  let reverb = @dsp.MonoReverb(@dsp.SampleRate(22050.0))
  let first = impulse_response(reverb, 3000)
  // Also just after the first echo, when the lowpass still holds it.
  ignore(impulse_response(reverb, 560))
  reverb.reset()
  assert_eq(impulse_response(reverb, 3000), first)
  reverb.reset()
  let block = @dsp.AudioBuffer::filled(3000)
  block.set(0, 1.0)
  reverb.process_in_place(block.mut_view())
  assert_eq(Array::makei(3000, i => block.get(i).to_double()), first)
}

///|
test "a sample that is not a number counts as silence, and the reverb rings on" {
  for bad in [@double.not_a_number, @double.infinity, @double.neg_infinity] {
    let (reverb, silent) = (
      @dsp.MonoReverb(@dsp.SampleRate(22050.0)),
      @dsp.MonoReverb(@dsp.SampleRate(22050.0)),
    )
    assert_eq(impulse_response(reverb, 700), impulse_response(silent, 700))
    for _ in 0..<2000 {
      assert_eq(reverb.tick(Float::from_double(bad)), silent.tick(0.0))
    }
  }
}

///|
test "a reverb that is too loud for a number starts again from silence by itself" {
  let reverb = @dsp.MonoReverb(
    @dsp.SampleRate(22050.0),
    decay_seconds=20.0,
    damping=0.0,
  )
  // The first echo comes after 558 samples. So that many are exactly 0 at the start, and again
  // after the sum was no number any more.
  let zeros = []
  let mut run = 0
  for _ in 0..<20000 {
    let heard = reverb.tick(Float::from_double(3.4e38))
    assert_true(heard.is_finite())
    if heard == 0.0 {
      run += 1
    } else {
      if run > 100 {
        zeros.push(run)
      }
      run = 0
    }
  }
  assert_eq(zeros[0], 558)
  // The sample that led to it is heard as 0 too.
  assert_eq(zeros[1], 559)
}

///|
test "a mono reverb ends in exact silence" {
  // 60 dB in 3 s are 500 dB in 25 s, less than a `Float` can hold.
  let reverb = @dsp.MonoReverb(@dsp.SampleRate(22050.0), decay_seconds=3.0)
  ignore(impulse_response(reverb, 22050 * 25))
  for _ in 0..<2000 {
    assert_true(reverb.tick(0.0) == 0.0)
  }
}

///|
test "without a decay and a damping, a mono reverb has 1.2 s and 0.35" {
  let rate = @dsp.SampleRate(22050.0)
  assert_eq(
    impulse_response(@dsp.MonoReverb(rate), 3000),
    impulse_response(
      @dsp.MonoReverb(rate, decay_seconds=1.2, damping=0.35),
      3000,
    ),
  )
}

///|
test "a mono reverb refuses a decay, a damping and a rate out of range" {
  let refused = (hz : Double, decay_seconds : Double, damping : Double) => {
    try {
      ignore(@dsp.MonoReverb(@dsp.SampleRate(hz), decay_seconds~, damping~))
      false
    } catch {
      _ => true
    }
  }
  for decay in [0.19, 20.1, @double.not_a_number] {
    assert_true(refused(22050.0, decay, 0.3))
  }
  for damping in [-0.1, 0.96, @double.not_a_number] {
    assert_true(refused(22050.0, 1.0, damping))
  }
  // The longest line, 1617 samples at 44,100 Hz, has 1,048,576 at 28.6 MHz.
  assert_true(refused(2.87e7, 1.0, 0.3))
  assert_false(refused(2.85e7, 1.0, 0.3))
  assert_false(refused(22050.0, 0.2, 0.0) || refused(22050.0, 20.0, 0.95))
}
