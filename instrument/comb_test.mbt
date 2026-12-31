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
test "out-of-range numbers in comb are refused" {
  assert_true(mistake(it("noise().comb(19, 1, 0.5)")).contains("'pitch'"))
  assert_true(mistake(it("noise().comb(pitch, 60, 0.5)")).contains("'decay'"))
  assert_true(mistake(it("noise().comb(pitch, -1, 0.5)")).contains("'decay'"))
  assert_true(mistake(it("noise().comb(pitch, 1, 1.5)")).contains("'damp'"))
  assert_true(mistake(it("noise().comb(pitch, 1, -0.1)")).contains("'damp'"))
}
