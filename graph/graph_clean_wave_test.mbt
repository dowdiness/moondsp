///|
/// The first samples of a wave of `freq_hz` at 48 kHz, read `phase` turns on.
fn wave_start(
  waveform : @dsp.Waveform,
  freq_hz : Double,
  phase : Double,
) -> Array[Float] raise {
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    p.oscillator(freq_hz, waveform~, phase=p.constant(phase))
  })
  let graph = @graph.PatchRuntime(
    patch,
    DspContext(sample_rate=SampleRate(48000.0), block_size=4),
  )
  graph.process()
  graph.output().left.to_owned()
}

///|
test "a saw and a square pass through the middle of each edge" {
  // A quarter turn a sample: the phases are 0, 1/4, 1/2 and 3/4.
  debug_inspect(wave_start(Saw, 12000.0, 0.0), content="[0, -0.5, 0, 0.5]")
  debug_inspect(wave_start(Square, 12000.0, 0.0), content="[0, 1, 0, -1]")
  debug_inspect(wave_start(Saw, 12000.0, 0.5), content="[0, 0.5, 0, -0.5]")
}

///|
test "a wave that stands still is the function of its phase" {
  debug_inspect(wave_start(Saw, 0.0, 0.75), content="[0.5, 0.5, 0.5, 0.5]")
  debug_inspect(wave_start(Square, 0.0, 0.75), content="[-1, -1, -1, -1]")
}

///|
/// The power of `patch` that is at no multiple of 1760 Hz, as a share of what is. 300 samples
/// at 48 kHz are 11 whole turns.
fn power_off_pitch(patch : @graph.Patch[Unit]) -> Double raise {
  let graph = @graph.PatchRuntime(
    patch,
    DspContext(sample_rate=SampleRate(48000.0), block_size=300),
  )
  graph.process()
  graph.process()
  let samples = graph.output().left.to_owned().map(x => x.to_double())
  let total = samples.fold(init=0.0, (sum, x) => sum + x * x) / 300.0
  let mut on_pitch = 0.0
  for bin in 11..<150 {
    guard bin % 11 == 0 else { continue }
    let mut re = 0.0
    let mut im = 0.0
    for i, x in samples {
      let angle = 2.0 * @math.PI * (bin * i % 300).to_double() / 300.0
      re += x * @math.cos(angle)
      im += x * @math.sin(angle)
    }
    on_pitch += 2.0 * (re * re + im * im) / 90000.0
  }
  (total - on_pitch) / on_pitch
}

///|
test "a high saw and square have few wrong tones, however their pitch is set" {
  for waveform in [@dsp.Waveform::Saw, Square] {
    let ways : Array[@graph.Patch[Unit]] = [
      @graph.Patch::build(p => p.oscillator(1760.0, waveform~)),
      @graph.Patch::build(p => {
        p.oscillator(1760.0, waveform~, phase=p.constant(0.2))
      }),
      @graph.Patch::build(p => {
        // Too little to hear, but computed at every sample.
        let vibrato = p.vibrato(rate=5.0, depth=0.00001)
        p.oscillator(1760.0, waveform~, pitch_mod=vibrato)
      }),
      @graph.Patch::build(p => {
        let pitch = p.sine(1.0).gain(0.0) + p.constant(1760.0)
        p.oscillator(pitch, waveform~)
      }),
      @graph.Patch::build(p => {
        let pitch = p.sine(1.0).gain(0.0) + p.constant(1760.0)
        p.oscillator(pitch, waveform~, phase=p.constant(0.2))
      }),
    ]
    for way in ways {
      // -25 dB. The steps read as they are give -13 dB.
      assert_true(power_off_pitch(way) < 0.00316)
    }
  }
}

///|
test "a high saw and square that another wave bends have few wrong tones" {
  for waveform in [@dsp.Waveform::Saw, Square] {
    let share = power_off_pitch(
      @graph.Patch::build(p => {
        p.oscillator(1760.0, waveform~, phase=p.sine(1760.0).gain(0.3))
      }),
    )
    // -23 dB. With edges as wide as the pitch alone asks for, the saw is at -13 dB.
    assert_true(share < 0.005)
  }
}
