///|
#derive(Eq)
priv enum SweepKey {
  Strike
  Time
}

///|
fn sweep_run(
  patch : @graph.Patch[SweepKey],
  frames : Int32,
  block~ : Int32 = 128,
  gate_off_at? : Int32,
) -> Array[Double] raise {
  let runtime = @graph.PatchRuntime(
    patch,
    DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=block),
  )
  if runtime.gate_control(Strike) is Some(_) {
    assert_true(runtime.set_gate(Strike, true) is Applied)
  }
  let out = []
  while out.length() < frames {
    if gate_off_at == Some(out.length()) {
      assert_true(runtime.set_gate(Strike, false) is Applied)
    }
    ignore(runtime.process())
    for i in 0..<block {
      out.push(runtime.output().left()[i].to_double())
    }
  }
  out
}

///|
test "a graph filters as the filter does, at its sample rate" {
  let rate = @dsp.SampleRate(44100.0)
  for mode in [@dsp.FilterMode::LowPass, HighPass, BandPass] {
    for hz in [40.0, 900.0, 9000.0, 20000.0] {
      let runtime = @graph.PatchRuntime(
        (
          @graph.Patch::build(p => {
            p.noise(seed=7U).filter(mode~, cutoff_hz=hz, q=8.0)
          }) : @graph.Patch[SweepKey]),
        DspContext(sample_rate=rate, block_size=512),
      )
      ignore(runtime.process())
      let noise = @dsp.Noise(7U)
      let cutoff = @dsp.CutoffFrequency::hz(hz, rate)
      let filter = @dsp.Svf(q=@dsp.QFactor(8.0))
      for y in runtime.output().left() {
        assert_true(
          (y - filter.tick_mode(noise.tick(), cutoff~, mode~)).abs() < 1.0e-3,
          msg="\{hz} Hz",
        )
      }
    }
  }
}

///|
test "a moving cutoff opens the sound, and impossible cutoffs stay finite" {
  let bright = cutoff => {
    let y = sweep_run(
      @graph.Patch::build(p => p.noise(seed=7U).lowpass(cutoff_hz=cutoff(p))),
      9600,
      block=96,
    )
    let energy = from => {
      let mut sum = 0.0
      for n in from..<(from + 1200) {
        let step = y[n + 1] - y[n]
        sum += step * step
      }
      sum
    }
    assert_true(y.all(x => x.is_finite()))
    (energy(0), energy(7000))
  }
  // A quarter turn of a slow sine: 0 Hz at the start, 8000 Hz at the end.
  let (dark, open) = bright(p => p.sine(1.25).gain(8000.0))
  assert_true(open > 20.0 * dark, msg="\{dark} \{open}")
  ignore(bright(p => p.sine(500.0).gain(1.0e9)))
}

///|
test "a cutoff that is not a frequency plays at an end of the range" {
  let play = cutoff => {
    sweep_run(
      @graph.Patch::build(p => p.noise(seed=7U).lowpass(cutoff_hz=cutoff(p))),
      512,
    )
  }
  let lowest = play(p => p.constant(0.0))
  assert_true(lowest.any(x => x != 0.0))
  assert_eq(play(p => p.constant(-900.0)), lowest)
  assert_eq(play(p => p.constant(1.0e9)), play(p => p.constant(24000.0)))
}

///|
test "each side of a stereo signal goes through its own filter, new after a reset" {
  let runtime = @graph.PatchRuntime(
    @graph.Patch::build_stereo(p => {
      (p.noise(seed=7U).pan(-1.0) + p.noise(seed=9U).pan(1.0)).lowpass(
        cutoff_hz=900.0,
        q=p.bind(Time, default=0.7),
      )
    }),
    DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=512),
  )
  for _ in 0..<2 {
    assert_true(runtime.set(Time, 6.0) is Applied)
    ignore(runtime.process())
    for side in [(runtime.output().left(), 7U), (runtime.output().right(), 9U)] {
      let noise = @dsp.Noise(side.1)
      let cutoff = @dsp.CutoffFrequency::nearest_hz(
        900.0,
        @dsp.SampleRate(48000.0),
      )
      let filter = @dsp.Svf(q=@dsp.QFactor(6.0))
      for y in side.0 {
        assert_true(
          (y - filter.tick_mode(noise.tick(), cutoff~, mode=LowPass)).abs() <
          1.0e-4,
        )
      }
    }
    runtime.reset()
  }
}

///|
test "a voice ends when the envelope that moves its filter reaches 0" {
  for mode in [@dsp.FilterMode::LowPass, HighPass, BandPass] {
    for note in 0..<12 {
      let runtime = @graph.PatchRuntime(
        @graph.Patch::build(p => {
          let gate = p.gate(Strike)
          (p.saw(110.0 * @math.pow(2.0, note.to_double() / 12.0)) *
          p.adsr(gate~, release=0.05)).filter(
            mode~,
            cutoff_hz=p.decay(gate~, time=0.05).gain(6000.0),
            q=0.7,
          )
        }),
        DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=128),
      )
      assert_true(runtime.set_gate(Strike, true) is Applied)
      for _ in 0..<40 {
        ignore(runtime.process())
      }
      assert_true(runtime.set_gate(Strike, false) is Applied)
      let mut blocks = 0
      while !runtime.has_finished() && blocks < 375 {
        ignore(runtime.process())
        blocks += 1
      }
      assert_true(blocks < 375, msg="\{note} is still held after a second")
    }
  }
}

///|
test "a reset takes a decay back to silence" {
  let runtime = @graph.PatchRuntime(
    @graph.Patch::build(p => p.decay(gate=p.gate(Strike), time=0.05)),
    DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=128),
  )
  assert_true(runtime.set_gate(Strike, true) is Applied)
  ignore(runtime.process())
  runtime.reset()
  ignore(runtime.process())
  assert_true(runtime.output().left().iter().all(x => x == 0.0))
}

///|
test "a decay goes on after the gate closes, where an adsr is released" {
  let decay = @graph.Patch::build(p => p.decay(gate=p.gate(Strike), time=0.05))
  let whole = sweep_run(decay, 2560)
  assert_eq(whole[0], 1.0)
  assert_true(whole[1200] > 0.03 && whole[2500] == 0.0)
  assert_eq(sweep_run(decay, 2560, gate_off_at=128), whole)
}

///|
test "a voice is finished only after its decay" {
  let runtime = @graph.PatchRuntime(
    @graph.Patch::build(p => {
      p.decay(gate=p.gate(Strike), time=0.05).gain(1.0e-6)
    }),
    DspContext(sample_rate=@dsp.SampleRate(48000.0), block_size=128),
  )
  assert_true(runtime.set_gate(Strike, true) is Applied)
  let mut blocks = 0
  while !runtime.has_finished() && blocks < 100 {
    ignore(runtime.process())
    blocks += 1
  }
  // 2,400 samples, rounded up to whole blocks.
  assert_true(blocks >= 19 && blocks <= 20, msg="\{blocks}")
}

///|
test "a decay without a time, and a cutoff from another patch, are refused" {
  let missing = Result::Ok(
    @graph.Patch::build(p => p.decay(gate=p.gate(Strike), time=p.bind(Time))),
  ) catch {
    error => Err(error)
  }
  assert_true(missing is Err(MissingDefault(argument="time")))
  let mut other : @graph.Signal[SweepKey]? = None
  ignore(
    @graph.Patch::build(p => {
      let signal = p.constant(500.0)
      other = Some(signal)
      signal
    }),
  )
  guard other is Some(foreign) else { fail("no signal") }
  let crossed : Result[@graph.Patch[SweepKey], _] = Ok(
    @graph.Patch::build(p => p.noise().lowpass(cutoff_hz=foreign)),
  ) catch {
    error => Err(error)
  }
  assert_true(crossed is Err(CrossBuilderSignal))
}
