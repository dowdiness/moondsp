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
  reverb.reset()
  assert_eq(impulse_response(reverb, 3000), first)
  reverb.reset()
  let block = @dsp.AudioBuffer::filled(3000)
  block.set(0, 1.0)
  reverb.process_in_place(block.mut_view())
  assert_eq(Array::makei(3000, i => block.get(i).to_double()), first)
}

///|
test "what is not a number leaves a mono reverb silent, not broken" {
  let worst = Float::from_double(3.4e38)
  for
    bad in [
      Float::from_double(@double.not_a_number),
      Float::from_double(@double.infinity),
      worst,
    ] {
    let reverb = @dsp.MonoReverb(
      @dsp.SampleRate(22050.0),
      decay_seconds=20.0,
      damping=0.0,
    )
    let first = impulse_response(reverb, 2000)
    for _ in 0..<5000 {
      assert_true(reverb.tick(bad).is_finite())
    }
    for _ in 0..<5000 {
      assert_true(reverb.tick(0.0).is_finite())
    }
    reverb.reset()
    assert_eq(impulse_response(reverb, 2000), first)
  }
}

///|
test "a mono reverb ends in exact silence" {
  let reverb = @dsp.MonoReverb(@dsp.SampleRate(22050.0), decay_seconds=0.2)
  ignore(impulse_response(reverb, 22050 * 3))
  for _ in 0..<2000 {
    assert_true(reverb.tick(0.0) == 0.0)
  }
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
  assert_true(refused(1.0e8, 1.0, 0.3))
  assert_false(refused(22050.0, 0.2, 0.0) || refused(22050.0, 20.0, 0.95))
}
