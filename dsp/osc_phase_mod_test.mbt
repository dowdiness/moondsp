///|
test "the phase offset moves the read position and wraps" {
  // At 0 Hz the phase stays at 0, so the offset alone sets the read position.
  let read = (offset : Double) => {
    @dsp.Oscillator().tick(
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
test "the phase offset works for every waveform" {
  let read = (waveform : @dsp.Waveform) => {
    @dsp.Oscillator().tick_waveform(
      waveform~,
      freq_hz=0.0,
      sample_rate=48000.0,
      phase_offset_turns=0.25,
    )
  }
  assert_eq(read(@dsp.Waveform::Saw), -0.5)
  assert_eq(read(@dsp.Waveform::Square), 1.0)
  assert_eq(read(@dsp.Waveform::Triangle), 0.0)
}

///|
test "modulation does not accumulate in the phase" {
  let plain = @dsp.Oscillator()
  let modulated = @dsp.Oscillator()
  for i in 0..<500 {
    ignore(plain.tick(freq_hz=330.0, sample_rate=48000.0))
    ignore(
      modulated.tick(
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
    let actual = carrier.tick(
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
test "a non-finite offset returns zero and keeps the phase" {
  let osc = @dsp.Oscillator()
  ignore(osc.tick(freq_hz=12000.0, sample_rate=48000.0))
  for offset in [@double.not_a_number, @double.infinity, -@double.infinity] {
    assert_eq(
      osc.tick(freq_hz=440.0, sample_rate=48000.0, phase_offset_turns=offset),
      0.0,
    )
    assert_eq(osc.phase(), 0.25)
  }
}

///|
test "prop: phase modulated output stays in [-1, 1]" {
  @qc.quick_check_fn(
    fn(raw : Double) {
      let freq = raw.abs() * 19999.0 + 1.0
      let waveforms : FixedArray[@dsp.Waveform] = [
        @dsp.Waveform::Sine,
        @dsp.Waveform::Saw,
        @dsp.Waveform::Square,
        @dsp.Waveform::Triangle,
      ]
      for waveform in waveforms {
        let osc = @dsp.Oscillator()
        for i = 0; i < 128; i = i + 1 {
          let out = osc.tick_waveform(
            waveform~,
            freq_hz=freq,
            sample_rate=48000.0,
            phase_offset_turns=raw * 37.0 + i.to_double() * 0.37,
          )
          if out < -1.0 || out > 1.0 {
            return false
          }
        }
      }
      true
    },
    max_success=100,
  )
}
