///|
const PM_CAPACITY : Int32 = 64

///|
fn pm_rate() -> @dsp.SampleRate raise {
  SampleRate(STANDARD_SAMPLE_RATE)
}

///|
fn pm_step(freq_hz : Double) -> @dsp.PhaseStep raise {
  @dsp.PhaseStep::from_hz(Float::from_double(freq_hz).to_double(), pm_rate())
}

///|
fn[K] pm_dsp(patch : @graph.Patch[K]) -> @graph.PatchRuntime[K] raise {
  @graph.PatchRuntime(
    patch,
    DspContext(sample_rate=pm_rate(), block_size=PM_CAPACITY),
  )
}

///|
fn[K] pm_play(
  dsp : @graph.PatchRuntime[K],
  sizes : Array[Int32],
) -> Array[Double]? {
  let samples = []
  for size in sizes {
    ignore(dsp.process_frames(size))
    guard dsp.last_sanitized_count() == 0 else { return None }
    for i in 0..<size {
      samples.push(dsp.output().left[i].to_double())
    }
  }
  Some(samples)
}

///|
/// The oscillator of `dsp` that a graph plays for a waveform.
priv struct DirectWave {
  waveform : @dsp.Waveform
  smooth : @dsp.Oscillator
  stepped : @dsp.BandLimitedOscillator
}

///|
fn DirectWave::DirectWave(waveform : @dsp.Waveform) -> DirectWave {
  { waveform, smooth: Oscillator(), stepped: BandLimitedOscillator(), }
}

///|
fn DirectWave::tick(
  self : DirectWave,
  step : @dsp.PhaseStep,
  phase_offset_turns : Float,
) -> Float {
  let { waveform, smooth, stepped, } = self
  match waveform {
    Sine | Triangle =>
      smooth.tick_waveform_offset(waveform~, step~, phase_offset_turns~)
    Saw =>
      stepped.tick_waveform_offset(waveform=Saw, step~, phase_offset_turns~)
    Square =>
      stepped.tick_waveform_offset(waveform=Square, step~, phase_offset_turns~)
  }
}

///|
fn pm_blocks(gen : ChannelsGen) -> Array[Int32] {
  Array::makei(1 + gen.next(6), _ => 1 + gen.next(PM_CAPACITY))
}

///|
fn pm_waveform(gen : ChannelsGen) -> @dsp.Waveform {
  let waveforms : Array[@dsp.Waveform] = [Sine, Saw, Square, Triangle]
  waveforms[gen.next(4)]
}

///|
fn pm_total(sizes : Array[Int32]) -> Int32 {
  sizes.fold(init=0, (sum, size) => sum + size)
}

///|
/// A 2-operator PM chain (modulator -> depth -> carrier, optionally self-modulated)
/// matches directly ticked oscillators across arbitrary block splits and reset.
fn pm_network_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let mod_hz = gen.between(-30000.0, 30000.0)
  let car_hz = gen.between(-30000.0, 30000.0)
  let mod_wf = pm_waveform(gen)
  let car_wf = pm_waveform(gen)
  let depth = gen.between(-4.0, 4.0)
  let self_mod = gen.next(2) == 0
  let sizes = pm_blocks(gen)
  let total = pm_total(sizes)
  let patch : @graph.Patch[Unit] = if self_mod {
    @graph.Patch::build(p => {
      let hz = p.constant(car_hz)
      p.feedback(fb => p.oscillator(hz, waveform=car_wf, phase=fb.gain(depth)))
    })
  } else {
    @graph.Patch::build(p => {
      let mod_osc = p.oscillator(p.constant(mod_hz), waveform=mod_wf)
      p.oscillator(
        p.constant(car_hz),
        waveform=car_wf,
        phase=mod_osc.gain(depth),
      )
    })
  }
  let wanted = if self_mod {
    let car = DirectWave(car_wf)
    let mut prev = 0.0F
    Array::makei(total, _ => {
      let sample = car.tick(pm_step(car_hz), prev * Float::from_double(depth))
      prev = sample
      sample.to_double()
    })
  } else {
    let mod_osc = DirectWave(mod_wf)
    let car = DirectWave(car_wf)
    Array::makei(total, _ => {
      let offset = mod_osc.tick(pm_step(mod_hz), 0.0) *
        Float::from_double(depth)
      car.tick(pm_step(car_hz), offset).to_double()
    })
  }
  let dsp = pm_dsp(patch)
  guard pm_play(dsp, sizes) == Some(wanted) else { return false }
  dsp.reset()
  let again = pm_blocks(gen)
  let count = pm_total(again).min(wanted.length())
  pm_play(dsp, again).map(samples => samples[:count].to_owned()) ==
  Some(wanted[:count].to_owned())
}

///|
/// An oscillator whose frequency is an audio-rate signal, a swept LFO,
/// with or without a constant phase offset: every sample, its step is the
/// `Float` frequency times the `Float` sample period, converted by
/// `PhaseStep::from_float_turns`.
fn audio_rate_frequency_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let lfo_hz = gen.between(-200.0, 200.0)
  let centre = gen.between(-30000.0, 30000.0)
  let span = gen.between(0.0, 5000.0)
  let waveform = pm_waveform(gen)
  let turns = if gen.next(2) == 0 { None } else { Some(gen.between(-8.0, 8.0)) }
  let sizes = pm_blocks(gen)
  let total = pm_total(sizes)
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    let freq = p.sine(p.constant(lfo_hz)).gain(span) + p.constant(centre)
    match turns {
      None => p.oscillator(freq, waveform~)
      Some(turns) => p.oscillator(freq, waveform~, phase=p.constant(turns))
    }
  })
  let period = Float::from_double(1.0 / pm_rate().hz)
  let lfo = @dsp.Oscillator()
  let osc = DirectWave(waveform)
  let wanted = Array::makei(total, _ => {
    let freq = lfo.tick_sine(step=pm_step(lfo_hz)) * Float::from_double(span) +
      Float::from_double(centre)
    let step = @dsp.PhaseStep::from_float_turns(freq * period)
    osc.tick(step, Float::from_double(turns.unwrap_or(0.0))).to_double()
  })
  pm_play(pm_dsp(patch), sizes) == Some(wanted)
}

///|
test "prop: an audio-rate frequency converts to a step in Float every sample" {
  @qc.quick_check_fn(
    seed => audio_rate_frequency_holds(seed) catch { _ => false },
    max_success=300,
  )
}

///|
test "prop: a phase modulation network plays its direct oscillators" {
  @qc.quick_check_fn(
    seed => pm_network_holds(seed) catch { _ => false },
    max_success=300,
  )
}

///|
/// A carrier reading a constant phase offset of `turns`: zero plays the
/// carrier without a phase input exactly; any other offset reads every triangle
/// sample that many turns ahead, however long it plays.
fn pm_offset_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let freq_hz = gen.between(-30000.0, 30000.0)
  let waveform = pm_waveform(gen)
  let turns = if gen.next(3) == 0 { 0.0 } else { gen.between(-8.0, 8.0) }
  let sizes = pm_blocks(gen)
  let carrier = (waveform : @dsp.Waveform, with_phase : Bool) => {
    let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
      let hz = p.constant(freq_hz)
      if with_phase {
        p.oscillator(hz, waveform~, phase=p.constant(turns))
      } else {
        p.oscillator(hz, waveform~)
      }
    })
    pm_play(pm_dsp(patch), sizes).unwrap()
  }
  if turns == 0.0 {
    return carrier(waveform, true) == carrier(waveform, false)
  }
  let plain = carrier(Triangle, false)
  let ahead = carrier(Triangle, true)
  let wrap = (phase : Double) => {
    let remainder = phase - phase.floor()
    if remainder == 1.0 {
      0.0
    } else {
      remainder
    }
  }
  let triangle = (phase : Double) => {
    let level = if phase < 0.5 { 4.0 * phase - 1.0 } else { 3.0 - 4.0 * phase }
    Float::from_double(level).to_double()
  }
  let offset = Float::from_double(turns).to_double()
  let step = pm_step(freq_hz).turns()
  let mut phase = 0.0
  for i, sample in plain {
    guard sample == triangle(phase) &&
      ahead[i] == triangle(wrap(phase + offset)) else {
      return false
    }
    phase = wrap(phase + step)
  }
  true
}

///|
test "prop: a phase offset reads the oscillator that many turns ahead and never moves it" {
  @qc.quick_check_fn(
    seed => pm_offset_holds(seed) catch { _ => false },
    max_success=300,
  )
}

///|
/// A carrier whose offset, `a * 1e30 + b * 1e30`, overflows to an
/// infinity or NaN in some blocks plays 0.0 there and its direct samples
/// elsewhere, its phase moving all the while.
fn pm_invalid_offset_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let freq_hz = gen.between(-30000.0, 30000.0)
  let waveform = pm_waveform(gen)
  let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    let a = p.param(Ctl::Param("a", Value), default=0.0)
    let b = p.param(Ctl::Param("b", Value), default=0.0)
    let offset = a.gain(1.0e30) + b.gain(1.0e30)
    p.oscillator(p.constant(freq_hz), waveform~, phase=offset)
  })
  let dsp = pm_dsp(patch)
  let level = () => {
    [0.0, gen.between(-1.0e-30, 1.0e-30), 1.0e10, -1.0e10][gen.next(4)]
  }
  let reference = DirectWave(waveform)
  for size in pm_blocks(gen) {
    let (a, b) = (level(), level())
    guard dsp.set(Ctl::Param("a", Value), a) is Applied &&
      dsp.set(Ctl::Param("b", Value), b) is Applied else {
      return false
    }
    let offset = Float::from_double(a) * 1.0e30F +
      Float::from_double(b) * 1.0e30F
    let wanted = Array::makei(size, _ => {
      let sample = reference.tick(pm_step(freq_hz), offset)
      if offset.is_finite() {
        sample.to_double()
      } else {
        0.0
      }
    })
    guard pm_play(dsp, [size]) == Some(wanted) else { return false }
  }
  true
}

///|
test "prop: a non-finite phase offset silences its samples and the phase keeps moving" {
  @qc.quick_check_fn(
    seed => pm_invalid_offset_holds(seed) catch { _ => false },
    max_success=300,
  )
}

///|
/// A phase-modulated carrier whose block-rate frequency, `a * 1e30 +
/// b * 1e30`, overflows to an infinity or NaN in some blocks plays 0.0
/// there with its phase held, and its direct samples elsewhere.
fn pm_invalid_frequency_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let turns = gen.between(-8.0, 8.0)
  let waveform = pm_waveform(gen)
  let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    let a = p.param(Ctl::Param("a", Value), default=0.0)
    let b = p.param(Ctl::Param("b", Value), default=0.0)
    let freq = a.gain(1.0e30) + b.gain(1.0e30)
    p.oscillator(freq, waveform~, phase=p.constant(turns))
  })
  let dsp = pm_dsp(patch)
  let level = () => {
    [0.0, gen.between(-3.0e-26, 3.0e-26), 1.0e10, -1.0e10][gen.next(4)]
  }
  let reference = DirectWave(waveform)
  let offset = Float::from_double(turns)
  for size in pm_blocks(gen) {
    let (a, b) = (level(), level())
    guard dsp.set(Ctl::Param("a", Value), a) is Applied &&
      dsp.set(Ctl::Param("b", Value), b) is Applied else {
      return false
    }
    let freq = Float::from_double(a) * 1.0e30F + Float::from_double(b) * 1.0e30F
    let wanted = Array::makei(size, _ => {
      guard freq.is_finite() else { 0.0 }
      reference.tick(pm_step(freq.to_double()), offset).to_double()
    })
    guard pm_play(dsp, [size]) == Some(wanted) else { return false }
  }
  true
}

///|
test "prop: a non-finite block-rate frequency silences a modulated oscillator and holds its phase" {
  @qc.quick_check_fn(
    seed => pm_invalid_frequency_holds(seed) catch { _ => false },
    max_success=300,
  )
}

///|
test "which node an oscillator's phase reads is part of its topology" {
  let a : @graph.Patch[Unit] = @graph.Patch::build(p => {
    let m1 = p.oscillator(p.constant(110.0), waveform=Sine)
    let m2 = p.oscillator(p.constant(220.0), waveform=Sine)
    p.oscillator(p.constant(440.0), waveform=Sine, phase=m1) + m2
  })
  let b : @graph.Patch[Unit] = @graph.Patch::build(p => {
    let m1 = p.oscillator(p.constant(110.0), waveform=Sine)
    let m2 = p.oscillator(p.constant(220.0), waveform=Sine)
    p.oscillator(p.constant(440.0), waveform=Sine, phase=m2) + m1
  })
  assert_true(a.same_topology(a))
  assert_false(a.same_topology(b))
}
