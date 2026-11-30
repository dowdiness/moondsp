///|
test "phase modulation with a zero offset matches tick" {
  for freq in [0.0, 440.0, 12000.0, 23999.0, -440.0] {
    let plain = @dsp.Oscillator()
    let modulated = @dsp.Oscillator()
    for _ in 0..<1000 {
      let expected = plain.tick(freq_hz=freq, sample_rate=48000.0)
      let actual = modulated.tick_phase_modulated(
        freq_hz=freq,
        sample_rate=48000.0,
        phase_offset_turns=0.0,
      )
      assert_eq(actual, expected)
      assert_eq(modulated.phase(), plain.phase())
    }
  }
}

///|
test "the phase offset moves the read position and wraps" {
  // At 0 Hz the phase stays at 0, so the offset alone sets the read position.
  let read = (offset : Double) => {
    @dsp.Oscillator().tick_phase_modulated(
      freq_hz=0.0,
      sample_rate=48000.0,
      phase_offset_turns=offset,
    )
  }
  assert_true((read(0.25) - 1.0).abs() < 1.0e-12)
  assert_true((read(-0.25) + 1.0).abs() < 1.0e-12)
  assert_true((read(0.125) - @math.sin(0.25 * @math.PI)).abs() < 1.0e-12)
  // Offsets a whole number of turns apart read the same position.
  assert_eq(read(1.25), read(0.25))
  assert_eq(read(-0.75), read(0.25))
  assert_eq(read(-2.75), read(0.25))
}

///|
test "modulation does not accumulate in the phase" {
  let plain = @dsp.Oscillator()
  let modulated = @dsp.Oscillator()
  for i in 0..<500 {
    ignore(plain.tick(freq_hz=330.0, sample_rate=48000.0))
    ignore(
      modulated.tick_phase_modulated(
        freq_hz=330.0,
        sample_rate=48000.0,
        phase_offset_turns=3.0 * @math.sin(i.to_double()),
      ),
    )
  }
  assert_eq(modulated.phase(), plain.phase())
}

///|
test "a modulator driving the offset gives sin(2π·carrier + index·sin(2π·modulator))" {
  let sample_rate = 48000.0
  let freq = 252.7
  let index = 2.7
  let carrier = @dsp.Oscillator()
  let modulator = @dsp.Oscillator()
  for n in 0..<512 {
    let modulation = modulator.tick(freq_hz=2.0 * freq, sample_rate~)
    let actual = carrier.tick_phase_modulated(
      freq_hz=freq,
      sample_rate~,
      phase_offset_turns=index * modulation / (2.0 * @math.PI),
    )
    let t = n.to_double() / sample_rate
    let expected = @math.sin(
      2.0 * @math.PI * freq * t +
      index * @math.sin(2.0 * @math.PI * 2.0 * freq * t),
    )
    assert_true((actual - expected).abs() < 1.0e-9)
  }
}

///|
test "non-finite inputs return zero and keep the phase" {
  let osc = @dsp.Oscillator()
  ignore(osc.tick(freq_hz=1000.0, sample_rate=48000.0))
  let phase = osc.phase()
  let inf = @double.infinity
  let nan = @double.not_a_number
  let cases : Array[(Double, Double, Double)] = [
    (440.0, 48000.0, nan),
    (440.0, 48000.0, inf),
    (nan, 48000.0, 0.0),
    (inf, 48000.0, 0.0),
    (440.0, nan, 0.0),
    (440.0, 0.0, 0.0),
    (440.0, -48000.0, 0.0),
  ]
  for case in cases {
    let (freq, rate, offset) = case
    assert_eq(
      osc.tick_phase_modulated(
        freq_hz=freq,
        sample_rate=rate,
        phase_offset_turns=offset,
      ),
      0.0,
    )
    assert_eq(osc.phase(), phase)
  }
}

///|
test "prop: phase modulated output stays in [-1, 1]" {
  @qc.quick_check_fn(
    fn(raw : Double) {
      let freq = raw.abs() * 19999.0 + 1.0
      let osc = @dsp.Oscillator()
      for i = 0; i < 128; i = i + 1 {
        let out = osc.tick_phase_modulated(
          freq_hz=freq,
          sample_rate=48000.0,
          phase_offset_turns=raw * 37.0 + i.to_double() * 0.37,
        )
        if out < -1.0 || out > 1.0 {
          return false
        }
      }
      true
    },
    max_success=100,
  )
}
