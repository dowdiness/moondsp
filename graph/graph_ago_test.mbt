///|
/// 1 at the first sample, then 0.
fn click_of(p : @graph.PatchBuilder[Ctl]) -> @graph.Signal[Ctl] {
  let on = p.constant(1.0)
  on - on.ago(0.001, longest_s=0.001)
}

///|
fn render_ago(
  patch : @graph.Patch[Ctl],
  frames : Int32,
  slices~ : Array[Int32] = [64],
  hz~ : Double = 1000.0,
  before~ : (Int32, @graph.PatchRuntime[Ctl]) -> Unit raise = (_, _) => (),
) -> Array[Float] raise {
  let ctx = DspContext(sample_rate=SampleRate(hz), block_size=64)
  let dsp = @graph.PatchRuntime(patch, ctx)
  let heard = []
  let mut turn = 0
  while heard.length() < frames {
    before(turn, dsp)
    let n = slices[turn % slices.length()].min(frames - heard.length())
    turn += 1
    assert_true(dsp.process_frames(n))
    for i in 0..<n {
      heard.push(dsp.output().left[i])
    }
  }
  heard
}

///|
fn clicks(heard : Array[Float]) -> Array[(Int32, Float)] {
  [
    for i, sample in heard if sample != 0.0 => (i, sample)
  ]
}

///|
test "an echo in a graph comes back at exact samples" {
  let patch = @graph.Patch::build(p => {
    p.feedback(past => click_of(p) + past.ago(0.01, longest_s=0.01).gain(0.5))
  })
  debug_inspect(
    clicks(render_ago(patch, 35)),
    content="[(0, 1), (10, 0.5), (20, 0.25), (30, 0.125)]",
  )
}

///|
test "a loop is found from wherever the graph is read" {
  // The output is the past itself, not the sum that closes the loop.
  let patch = @graph.Patch::build(p => {
    let mut past = None
    let _ = p.feedback(sum => {
      let heard = sum.ago(0.01, longest_s=0.01)
      past = Some(heard)
      click_of(p) + heard.gain(0.5)
    })
    past.unwrap().gain(1.0)
  })
  debug_inspect(
    clicks(render_ago(patch, 35)),
    content="[(10, 1), (20, 0.5), (30, 0.25)]",
  )
}

///|
/// Loops in and after each other, with times that stand, move, and depend on a loop.
fn loops_in_loops(kind : Int32) -> @graph.Patch[Ctl] raise {
  @graph.Patch::build(p => {
    let noise = p.noise(seed=3)
    let slow = p.sine(3.0)
    match kind {
      0 =>
        p.feedback(outer => {
          let inner = p.feedback(inner => {
            noise + inner.ago(0.007, longest_s=0.1).gain(0.4)
          })
          inner +
          outer.ago(0.01, longest_s=0.1).lowpass(cutoff_hz=100.0).gain(0.5)
        })
      1 =>
        p.feedback(past => {
          noise +
          past
          .ago(p.constant(0.02) + slow.gain(0.0195), longest_s=0.1)
          .gain(0.7)
        })
      2 =>
        // The time is what the loop gives.
        p.feedback(past => {
          noise +
          past
          .ago(
            p.constant(0.01) + past.ago(0.03, longest_s=0.1).gain(0.004),
            longest_s=0.1,
          )
          .gain(0.5)
        })
      3 =>
        // With a loop of the other kind, one sample long, in it.
        p.feedback(past => {
          let smooth = p.feedback(last => noise.gain(0.5) + last.gain(0.5))
          smooth + past.ago(0.012, longest_s=0.1).gain(0.6)
        })
      _ =>
        p.feedback(past => {
          noise +
          past.ago(slow.gain(0.03) + p.constant(0.02), longest_s=0.1).gain(0.5) +
          past.ago(0.005, longest_s=0.1).gain(0.3)
        })
    }
  })
}

///|
test "slices do not change what loops give" {
  for kind in 0..<5 {
    let patch = loops_in_loops(kind)
    let one_by_one = render_ago(patch, 900, slices=[1])
    assert_true(one_by_one[800:].any(sample => sample.abs() > 0.1))
    for slices in [[3], [7], [10], [11], [64], [64, 1, 5, 30]] {
      assert_eq(render_ago(patch, 900, slices~), one_by_one)
    }
  }
}

///|
test "a time that a host sets goes there in a line of a block" {
  // What is read is when it was.
  let patch = @graph.Patch::build(p => {
    let clock = p.feedback(count => count + p.constant(1.0))
    clock.ago(p.param(Ctl::Param("time", Value), default=0.1), longest_s=0.5)
  })
  let heard = render_ago(patch, 640, before=(turn, dsp) => {
    if turn == 5 {
      // 64 samples more in 64: the clock stands still.
      assert_true(dsp.set(Ctl::Param("time", Value), 0.164) is Applied)
    }
  })
  assert_eq(heard[319], 220.0)
  for at in 320..<384 {
    assert_true((heard[at] - 220.0).abs() < 0.001)
  }
  assert_eq(heard[384], 221.0)
}

///|
test "a time that jumps does so at once, and one that nobody can judge goes in a line" {
  // At 1,000 Hz, 64 samples can take a time 0.95 * 2 * 64 = 121.6 samples farther. What
  // is multiplied by 2 can go half as far, 60.8.
  let heard = (
    make : (@graph.PatchBuilder[Ctl], @graph.Signal[Ctl]) -> @graph.Signal[Ctl],
    to : Double,
  ) => {
    let patch = @graph.Patch::build(p => {
      let clock = p.feedback(count => count + p.constant(1.0))
      let time = p.param(Ctl::Param("time", Value), default=0.05)
      clock.ago(make(p, time), longest_s=0.5)
    })
    render_ago(patch, 640, before=(turn, dsp) => {
      if turn == 5 {
        assert_true(dsp.set(Ctl::Param("time", Value), to) is Applied)
      }
    })
  }
  // Read are 319 - 100 and before that. After 10 samples a jump is over.
  let twice = heard((p, time) => time * p.constant(2.0), 0.112)
  assert_true((twice[319] - 220.0).abs() < 0.001)
  assert_true((twice[330] - (331.0 - 224.0)).abs() < 0.001)
  // In a line, 60 * 2 samples more in 64.
  let line = heard((p, time) => time * p.constant(2.0), 0.11)
  assert_true((line[351] - (352.0 - 160.0)).abs() < 0.001)
  let unknown = heard(
    (p, time) => time * p.param(Ctl::Param("times", Value), default=2.0),
    0.06,
  )
  assert_true((unknown[351] - (352.0 - 110.0)).abs() < 0.001)
}

///|
test "with glides, everything that a host sets goes there in a line" {
  let patch = @graph.Patch::build(p => {
    p.constant(1.0) * p.param(Ctl::Param("level", Value), default=0.0)
  })
  let heard = (glides : Bool) => {
    let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=64)
    let dsp = @graph.PatchRuntime(patch, ctx, glides~)
    let heard = []
    for value in [1.0, 0.0, 0.0] {
      ignore(dsp.set(Ctl::Param("level", Value), value))
      // The line does not end with a slice.
      for n in [40, 24] {
        assert_true(dsp.process_frames(n))
        for i in 0..<n {
          heard.push(dsp.output().left[i])
        }
      }
    }
    heard
  }
  let steps = heard(false)
  let lines = heard(true)
  for i in 0..<192 {
    assert_eq(steps[i], if i < 64 { 1.0 } else { 0.0 })
    // The first value holds at once.
    let expected : Float = if i < 64 {
      1.0
    } else {
      Float::from_double((1.0 - (i - 63).to_double() / 64.0).max(0.0))
    }
    assert_true((lines[i] - expected).abs() < 0.00001)
  }
}

///|
test "a voice is not finished between two echoes, and is after the last" {
  let patch = @graph.Patch::build(p => {
    p.feedback(past => click_of(p) + past.ago(0.5, longest_s=0.5).gain(0.01))
  })
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=64)
  let dsp = @graph.PatchRuntime(patch, ctx)
  // Silent since the first sample. The echo comes in the 8th block.
  for _ in 0..<7 {
    dsp.process()
  }
  assert_false(dsp.has_finished())
  // 1, 0.01, 0.0001, 0.000001: the last is not audible.
  for _ in 0..<30 {
    dsp.process()
  }
  assert_true(dsp.has_finished())
}

///|
test "an effect is not finished when a sound just went into it after a long silence" {
  let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    p.input().ago(0.3, longest_s=0.3)
  })
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=50)
  let dsp = @graph.PatchRuntime(patch, ctx)
  let input = AudioBuffer::filled(50)
  let feed = () => ignore(dsp.feed_buffers(input, input, 50))
  // The past is 0.3 seconds long, 6 blocks.
  for _ in 0..<20 {
    feed()
  }
  assert_true(dsp.has_finished())
  input.set(40, 1.0)
  feed()
  assert_false(dsp.has_finished())
  input.set(40, 0.0)
  for _ in 0..<5 {
    feed()
    assert_false(dsp.has_finished())
  }
  feed()
  assert_eq(dsp.output().left[40], 1.0)
}

///|
test "a voice is finished though a wave goes on in the past" {
  let patch = @graph.Patch::build(p => {
    let env = p.shape(gate=p.gate(Ctl::Gate("gate")), decay=1.0)
    p.saw(50.0).ago(0.3, longest_s=0.3).shaped_by(env)
  })
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=50)
  let dsp = @graph.PatchRuntime(patch, ctx)
  assert_true(dsp.set_gate(Ctl::Gate("gate"), true) is Applied)
  let mut blocks = 0
  while !dsp.has_finished() {
    dsp.process()
    blocks += 1
    assert_true(blocks < 60)
  }
  // It falls below 0.0001 after 1.33 s.
  assert_true(blocks > 26)
}

///|
test "a loop that would not end does so after the note" {
  let patch = @graph.Patch::build(p => {
    let env = p.adsr(
      gate=p.gate(Ctl::Gate("gate")),
      attack=0.001,
      decay=0.001,
      sustain=0.5,
      release=0.001,
    )
    p.feedback(past => {
      p.sine(50.0).shaped_by(env) + past.ago(0.1, longest_s=0.1).gain(1.1)
    })
  })
  let ctx = DspContext(sample_rate=SampleRate(1000.0), block_size=50)
  let dsp = @graph.PatchRuntime(patch, ctx)
  let blocks = count => {
    for _ in 0..<count {
      dsp.process()
    }
  }
  assert_true(dsp.set_gate(Ctl::Gate("gate"), true) is Applied)
  blocks(600)
  assert_true(dsp.output().left.iter().any(sample => sample.abs() > 1.0))
  assert_true(dsp.set_gate(Ctl::Gate("gate"), false) is Applied)
  blocks(4)
  assert_true(dsp.output().left.iter().any(sample => sample.abs() > 1.0))
  blocks(200)
  assert_true(dsp.has_finished())
}

///|
test "a longest time has to be one" {
  for longest_s in [0.0, -1.0, 1.0 / 0.0, 0.0 / 0.0] {
    let made = try {
      ignore(
        @graph.Patch::build((p : @graph.PatchBuilder[Ctl]) => {
          p.constant(1.0).ago(0.0, longest_s~)
        }),
      )
      true
    } catch {
      InvalidParamValue(param=DelayTime, ..) => false
      _ => true
    }
    assert_false(made)
  }
  // Fits a low rate only.
  let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
    p.constant(1.0).ago(0.0, longest_s=1000.0)
  })
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=64)
  let made = try {
    ignore(@graph.PatchRuntime(patch, ctx))
    true
  } catch {
    _ => false
  }
  assert_false(made)
}

///|
test "a loop of the other kind in a graph leaves the time of an echo alone" {
  // The sample before, twice halved, beside the echo and not in it, then in it.
  let beside = @graph.Patch::build(p => {
    let on = click_of(p)
    let smooth = p.feedback(last => on.gain(0.0) + last.gain(0.5))
    p.feedback(past => on + past.ago(0.01, longest_s=0.01).gain(0.5)) + smooth
  })
  debug_inspect(
    clicks(render_ago(beside, 35)),
    content="[(0, 1), (10, 0.5), (20, 0.25), (30, 0.125)]",
  )
  let within = @graph.Patch::build(p => {
    p.feedback(past => {
      let sum = click_of(p) + past.ago(0.01, longest_s=0.01).gain(0.5)
      p.feedback(last => sum + last.gain(0.0))
    })
  })
  debug_inspect(
    clicks(render_ago(within, 35)),
    content="[(0, 1), (10, 0.5), (20, 0.25), (30, 0.125)]",
  )
}
