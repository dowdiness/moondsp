///|
test "fb_sine produces self-feedback FM and matches PatchBuilder::oscillator" {
  let time = (p : @moondsp.PatchBuilder[@moondsp.PatchControl]) => {
    p.shape(gate=p.gate(Gate), decay=0.05)
  }
  plays_like(it("fb_sine(pitch, 0.4) * decay(0.05)"), p => {
    p.oscillator(pitch(p), waveform=Sine, feedback=0.4) * time(p)
  })
  // Modulated feedback depth with an envelope.
  plays_like(it("fb_sine(pitch, 0.5 * decay(0.05)) * decay(0.05)"), p => {
    p.oscillator(pitch(p), waveform=Sine, feedback=time(p).gain(0.5)) * time(p)
  })
  // Written feedback of 0 matches plain sine to the last bit.
  assert_eq(
    note_of(it("fb_sine(pitch, 0) * decay(0.05)")),
    note_of(it("sine(pitch) * decay(0.05)")),
  )
  // Positive feedback differs from plain sine.
  assert_true(
    note_of(it("fb_sine(pitch, 0.4) * decay(0.05)")) !=
    note_of(it("sine(pitch) * decay(0.05)")),
  )
}

///|
test "comb resonator produces tuned plucked string and matches Signal::comb" {
  let pluck = (p : @moondsp.PatchBuilder[@moondsp.PatchControl]) => {
    p.noise(seed=1U).lowpass(cutoff_hz=4000.0) *
    p.shape(gate=p.gate(Gate), decay=0.01)
  }
  plays_like(it("(noise().lpf(4000) * decay(0.01)).comb(pitch, 1.5, 0.4)"), p => {
    pluck(p).comb(pitch(p), decay=1.5, damp=0.4)
  })
  // Defaults (decay = 1.0, damp = 0.5) work when omitted.
  plays_like(it("(noise().lpf(4000) * decay(0.01)).comb(pitch)"), p => {
    pluck(p).comb(pitch(p), decay=1.0, damp=0.5)
  })
}

///|
test "comb voice reset clears delay and feedback state with zero bleed" {
  let patch = @instrument.read_instruments(
    it("(noise().lpf(4000) * decay(0.01)).comb(pitch, 3.0, 0.3)"),
  )["it"].patch()
  let runtime = @moondsp.PatchRuntime(
    patch,
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
  )
  // Play a loud C2 note (MIDI 36 = 65.41 Hz) for ~40 ms so the comb buffer is full.
  ignore(runtime.set(Note, 36.0))
  ignore(runtime.set_gate(Gate, true))
  let mut energy = 0.0
  for _ in 0..<15 {
    ignore(runtime.process())
    for s in runtime.output().left {
      energy += s.to_double() * s.to_double()
    }
  }
  assert_true(energy > 0.1)
  // Capture a clean A4 (MIDI 69 = 440 Hz) render from a fresh runtime.
  let fresh = @moondsp.PatchRuntime(
    patch,
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
  )
  ignore(fresh.set(Note, 69.0))
  ignore(fresh.set_gate(Gate, true))
  let expected : Array[Float] = []
  for _ in 0..<10 {
    ignore(fresh.process())
    for s in fresh.output().left {
      expected.push(s)
    }
  }
  // Reset (simulating voice steal/retrigger) and play A4: must match fresh bit-for-bit.
  runtime.reset()
  ignore(runtime.set(Note, 69.0))
  ignore(runtime.set_gate(Gate, true))
  let actual : Array[Float] = []
  for _ in 0..<10 {
    ignore(runtime.process())
    for s in runtime.output().left {
      actual.push(s)
    }
  }
  assert_eq(actual, expected)
}

///|
test "comb rings past short exciter and retires cleanly" {
  let patch = @instrument.read_instruments(
    it("(noise().lpf(4000) * decay(0.005)).comb(pitch, 0.06, 0.5)"),
  )["it"].patch()
  let runtime = @moondsp.PatchRuntime(
    patch,
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
  )
  ignore(runtime.set(Note, 69.0))
  ignore(runtime.set_gate(Gate, true))
  // Exciter finishes within ~3 blocks, but comb is still ringing.
  for _ in 0..<10 {
    ignore(runtime.process())
  }
  ignore(runtime.set_gate(Gate, false))
  assert_false(runtime.has_finished())
  // After ~0.25s (94 blocks at 128/48000), the comb tail has decayed and voice retires.
  for _ in 0..<120 {
    ignore(runtime.process())
  }
  assert_true(runtime.has_finished())
}

///|
test "fb_sine and comb work end-to-end in scores" {
  let text =
    #|sound brass(pitch, fb = 0.35) {
    #|  output 0.3 * fb_sine(pitch, fb) * decay(0.08);
    #|}
    #|sound pluck(pitch, ring = 0.4, damp = 0.4) {
    #|  output 0.4 * (noise().lpf(4000) * decay(0.005)).comb(pitch, ring, damp);
    #|}
    #|bpm(240);
    #|stack(
    #|  note("c3 g3").s("brass").fb("0.2 0.5"),
    #|  note("c4 e4 g4 c5").s("pluck")
    #|)
  let audio = render(text)
  assert_true(audio.length() > 0)
  let mut peak : Float = 0.0
  for s in audio {
    assert_true(s.is_finite())
    peak = peak.max(s.abs())
  }
  assert_true(peak > 0.01)
}

///|
test "out-of-range literals in fb_sine and comb are refused" {
  assert_true(mistake(it("fb_sine(pitch, 1.5)")).contains("'feedback'"))
  assert_true(mistake(it("fb_sine(pitch, -0.1)")).contains("'feedback'"))
  assert_true(mistake(it("noise().comb(20, 1, 0.5)")).contains("'pitch'"))
  assert_true(mistake(it("noise().comb(pitch, 60, 0.5)")).contains("'decay'"))
  assert_true(mistake(it("noise().comb(pitch, -1, 0.5)")).contains("'decay'"))
  assert_true(mistake(it("noise().comb(pitch, 1, 1.5)")).contains("'damp'"))
  assert_true(mistake(it("noise().comb(pitch, 1, -0.1)")).contains("'damp'"))
}
