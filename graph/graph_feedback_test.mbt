///|
/// A level or gain: mostly in [-1, 1], else zero or so large that sums and
/// products of it overflow.
fn loop_value(
  gen : ChannelsGen,
  peak~ : Double = 3.4028234663852886e38,
) -> Double {
  match gen.next(8) {
    0 => 0.0
    1 | 2 => gen.between(-1.0, 1.0) * peak
    _ => gen.between(-1.0, 1.0)
  }
}

///|
/// A clip threshold: mostly in [0.1, 1.5], else one an overflowing input
/// still clips to.
fn loop_threshold(gen : ChannelsGen) -> Double {
  if gen.next(6) == 0 {
    3.4e38
  } else {
    gen.between(0.1, 1.5)
  }
}

///|
/// A feedback loop built with `PatchBuilder::feedback` interprets sample-by-sample
/// with a 1-sample delay on the back-edge, sanitizes non-finite outputs to 0,
/// and applies runtime retunes on the next block.
fn feedback_loop_interprets(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let input_level = loop_value(gen, peak=1.0e38)
  let mut fb_gain = loop_value(gen, peak=2.0)
  let mut threshold = loop_threshold(gen)
  let stereo_out = gen.next(2) == 0
  let pan_pos = gen.between(-1.0, 1.0)
  let size = 1 + gen.next(16)
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=size)
  let patch : @graph.Patch[Ctl] = if stereo_out {
    @graph.Patch::build_stereo(p => {
      let src = p.constant(input_level)
      p
      .feedback(prev => {
        (src + prev)
        .gain(p.bind(Ctl::Param("fb", Gain), default=fb_gain))
        .clip(p.bind(Ctl::Param("clip", Threshold), default=threshold))
      })
      .pan(pan_pos)
    })
  } else {
    @graph.Patch::build(p => {
      let src = p.constant(input_level)
      p.feedback(prev => {
        (src + prev)
        .gain(p.bind(Ctl::Param("fb", Gain), default=fb_gain))
        .clip(p.bind(Ctl::Param("clip", Threshold), default=threshold))
      })
    })
  }
  let dsp = @graph.PatchRuntime(patch, ctx, channels=rig_channels(stereo_out))
  let play = dsp_rig(dsp, ctx).block
  let clean = (value : Double) => {
    if @dsp.is_finite(value) {
      value
    } else {
      0.0
    }
  }
  let pan = @dsp.PanPosition::assume_valid(pan_pos)
  let pan_gains = pan.gains()
  let pan_l = pan_gains.left.to_double()
  let pan_r = pan_gains.right.to_double()
  let mut prev_sample = 0.0
  let src_f = Float::from_double(input_level).to_double()
  for _ in 0..<4 {
    let wanted_left = []
    let wanted_right = []
    let gain_f = Float::from_double(fb_gain).to_double()
    for _ in 0..<size {
      let sum = Float::from_double(src_f + prev_sample).to_double()
      let scaled = Float::from_double(sum * gain_f).to_double()
      let clipped = Float::from_double(
        scaled.clamp(min=-threshold, max=threshold),
      ).to_double()
      prev_sample = clipped
      if stereo_out {
        wanted_left.push(Float::from_double(clipped * pan_l).to_double())
        wanted_right.push(Float::from_double(clipped * pan_r).to_double())
      } else {
        wanted_left.push(clipped)
      }
    }
    let got = play()
    let mut replaced = 0
    for i, want in wanted_left {
      guard got[i] == clean(want) &&
        (!stereo_out || got[size + i] == clean(wanted_right[i])) else {
        return false
      }
      if !@dsp.is_finite(want) {
        replaced += 1
      }
      if stereo_out && !@dsp.is_finite(wanted_right[i]) {
        replaced += 1
      }
    }
    guard dsp.last_sanitized_count() == replaced else { return false }
    if gen.next(2) == 0 {
      fb_gain = loop_value(gen, peak=2.0)
      guard dsp.set(Ctl::Param("fb", Gain), fb_gain) is Applied else {
        return false
      }
    } else {
      threshold = loop_threshold(gen)
      guard dsp.set(Ctl::Param("clip", Threshold), threshold) is Applied else {
        return false
      }
    }
  }
  true
}

///|
test "prop: a feedback graph plays as a per-sample interpreter whose cycles read the previous sample" {
  @qc.quick_check_fn(
    seed => feedback_loop_interprets(seed) catch { _ => false },
    max_success=300,
  )
}

///|
test "feedback contributes one sample in addition to an explicit delay on the return path" {
  let rate = @dsp.SampleRate(48000.0)
  for (extra, lag) in [(None, 1), (Some(0), 1), (Some(1), 2), (Some(2), 3)] {
    // Index the output history directly, independent of graph lanes and blocks.
    let expected = FixedArray::make(16, 0.0F)
    for n in 0..<expected.length() {
      let old = if n < lag { 0.0F } else { expected[n - lag] }
      expected[n] = 1.0F + old * 0.5F
    }
    let patch : @graph.Patch[Ctl] = @graph.Patch::build(p => {
      let src = p.constant(1.0)
      p.feedback(prev => {
        let tap = match extra {
          None => prev
          Some(d) =>
            prev.delay(
              max_delay_s=2.0 / 48000.0,
              delay_s=d.to_double() / 48000.0,
              feedback=0.0,
            )
        }
        src + tap.gain(0.5)
      })
    })
    for size in [1, 2, 8] {
      let ctx = DspContext(sample_rate=rate, block_size=size)
      let runtime = @graph.PatchRuntime(patch, ctx)
      for block in 0..<(expected.length() / size) {
        runtime.process()
        let output = runtime.output().left()
        for i in 0..<size {
          let n = block * size + i
          guard output[i].reinterpret_as_uint() ==
            expected[n].reinterpret_as_uint() else {
            fail(
              "extra \{repr(extra)}, block size \{size}, frame \{n}: expected \{expected[n]}, got \{output[i]}",
            )
          }
        }
        assert_eq(runtime.last_sanitized_count(), 0)
      }
    }
  }
}

///|
test "a chain longer than a stack is deep compiles" {
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
    let mut signal = p.sine(220.0)
    for _ in 0..<20000 {
      signal = signal.gain(1.0)
    }
    signal
  })
  let context = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=4,
  )
  ignore(@graph.PatchRuntime(patch, context))
}
