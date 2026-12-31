///|
test "Oscillator::tick_waveform_feedback with 0 matches tick_waveform" {
  let sr = try! @dsp.SampleRate(48000.0)
  let step = @dsp.PhaseStep::assume_valid_hz(440.0, sr)
  let plain = @dsp.Oscillator()
  let fb = @dsp.Oscillator()
  for _ in 0..<256 {
    let a = plain.tick_waveform(waveform=Sine, step~)
    let b = fb.tick_waveform_feedback(waveform=Sine, step~, feedback_turns=0.0)
    assert_eq(a, b)
  }
}

///|
test "Oscillator::tick_waveform_feedback adds harmonics and stays in [-1, 1]" {
  let sr = try! @dsp.SampleRate(48000.0)
  let step = @dsp.PhaseStep::assume_valid_hz(220.0, sr)
  let plain = @dsp.Oscillator()
  let fb = @dsp.Oscillator()
  let mut diff_energy = 0.0
  for _ in 0..<1024 {
    let a = plain.tick_waveform(waveform=Sine, step~)
    let b = fb.tick_waveform_feedback(waveform=Sine, step~, feedback_turns=0.4)
    assert_true(b.is_finite())
    assert_true(b >= -1.0 && b <= 1.0)
    let d = (a - b).to_double()
    diff_energy += d * d
  }
  assert_true(diff_energy > 10.0)
}

///|
test "Oscillator::reset clears feedback history with zero bleed" {
  let sr = try! @dsp.SampleRate(48000.0)
  let step = @dsp.PhaseStep::assume_valid_hz(330.0, sr)
  let osc = @dsp.Oscillator()
  let first : Array[Float] = []
  for _ in 0..<128 {
    first.push(
      osc.tick_waveform_feedback(waveform=Sine, step~, feedback_turns=0.6),
    )
  }
  // Drive with high feedback before reset.
  for _ in 0..<512 {
    ignore(osc.tick_waveform_feedback(waveform=Sine, step~, feedback_turns=1.0))
  }
  osc.reset()
  for i in 0..<128 {
    let again = osc.tick_waveform_feedback(
      waveform=Sine,
      step~,
      feedback_turns=0.6,
    )
    assert_eq(again, first[i])
  }
}

///|
test "Oscillator::tick_waveform_feedback clamps NaN, negative, and >1 feedback" {
  let sr = try! @dsp.SampleRate(48000.0)
  let step = @dsp.PhaseStep::assume_valid_hz(440.0, sr)
  let osc = @dsp.Oscillator()
  for fb in [@float.not_a_number, -0.5, 0.0, 0.5, 1.0, 5.0, @float.infinity] {
    for _ in 0..<32 {
      let s = osc.tick_waveform_feedback(
        waveform=Sine,
        step~,
        feedback_turns=fb,
      )
      assert_true(s.is_finite())
      assert_true(s >= -1.0 && s <= 1.0)
    }
  }
}
