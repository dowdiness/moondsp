///|
fn channels_context() -> DspContext raise {
  DspContext(sample_rate=SampleRate(48000.0), block_size=64)
}

///|
priv struct ChannelsGen {
  mut state : UInt32
}

///|
fn ChannelsGen::ChannelsGen(seed : Int32) -> ChannelsGen {
  { state: seed.reinterpret_as_uint() * 2654435761U + 1U, }
}

///|
fn ChannelsGen::next(self : ChannelsGen, bound : Int32) -> Int32 {
  self.state = self.state * 1664525U + 1013904223U
  ((self.state >> 8) % bound.reinterpret_as_uint()).reinterpret_as_int()
}

///|
fn ChannelsGen::between(
  self : ChannelsGen,
  low : Double,
  high : Double,
) -> Double {
  low + (high - low) * self.next(10001).to_double() / 10000.0
}

///|
fn apply_mono_stage(
  gen : ChannelsGen,
  sig : @graph.Signal[Unit],
) -> @graph.Signal[Unit] {
  match gen.next(4) {
    0 => sig.gain(gen.between(0.1, 2.0))
    1 =>
      sig.biquad(
        mode=match gen.next(3) {
          0 => LowPass
          1 => HighPass
          _ => BandPass
        },
        cutoff_hz=gen.between(100.0, 8000.0),
        q=gen.between(0.5, 2.0),
      )
    2 =>
      sig.delay(max_delay_s=0.01, delay_s=gen.next(481).to_double() / 48000.0)
    _ => sig.clip(gen.between(0.05, 1.0))
  }
}

///|
fn apply_stereo_stage(
  gen : ChannelsGen,
  sig : @graph.StereoSignal[Unit],
) -> @graph.StereoSignal[Unit] {
  match gen.next(4) {
    0 => sig.gain(gen.between(0.1, 2.0))
    1 =>
      sig.biquad(
        mode=match gen.next(3) {
          0 => LowPass
          1 => HighPass
          _ => BandPass
        },
        cutoff_hz=gen.between(100.0, 8000.0),
        q=gen.between(0.5, 2.0),
      )
    2 =>
      sig.delay(max_delay_s=0.01, delay_s=gen.next(481).to_double() / 48000.0)
    _ => sig.clip(gen.between(0.05, 1.0))
  }
}

///|
/// Each channel after a pan sounds as the mono chain fed the oscillator
/// scaled by that channel's pan gain, and a mixdown of the channels as their
/// mean on both `left` and `right`.
fn channel_keeping_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let position = gen.between(-1.0, 1.0)
  let stages = Array::makei(gen.next(7), _ => gen.next(1 << 30))
  let mixed_down = gen.next(2) == 0
  let ctx = channels_context()
  let mono_channel = (gain : Double) => {
    let patch : @graph.Patch[Unit] = @graph.Patch::build(p => {
      let mut sig = p.oscillator(p.constant(220.0), waveform=Saw).gain(gain)
      for stage in stages {
        sig = apply_mono_stage(ChannelsGen(stage), sig)
      }
      sig
    })
    @graph.PatchRuntime(patch, ctx)
  }
  let pan = @dsp.PanPosition(position)
  let pan_gains = pan.gains()
  let left_mono = mono_channel(pan_gains.left.to_double())
  let right_mono = mono_channel(pan_gains.right.to_double())
  let panned : @graph.Patch[Unit] = if mixed_down {
    @graph.Patch::build(p => {
      let mut sig = p.oscillator(p.constant(220.0), waveform=Saw).pan(position)
      for stage in stages {
        sig = apply_stereo_stage(ChannelsGen(stage), sig)
      }
      sig.mixdown()
    })
  } else {
    @graph.Patch::build_stereo(p => {
      let mut sig = p.oscillator(p.constant(220.0), waveform=Saw).pan(position)
      for stage in stages {
        sig = apply_stereo_stage(ChannelsGen(stage), sig)
      }
      sig
    })
  }
  let dsp = @graph.PatchRuntime(panned, ctx)
  let left = dsp.output().left()
  let right = dsp.output().right()
  let left_ref = left_mono.output().left()
  let right_ref = right_mono.output().left()
  for _ in 0..<12 {
    left_mono.process()
    right_mono.process()
    dsp.process()
    for i in 0..<64 {
      let (want_left, want_right) = if mixed_down {
        let mean = (left_ref[i] + right_ref[i]) * 0.5
        (mean, mean)
      } else {
        (left_ref[i], right_ref[i])
      }
      if (left[i] - want_left).abs() > 0.000000001 * (1.0 + want_left.abs()) ||
        (right[i] - want_right).abs() > 0.000000001 * (1.0 + want_right.abs()) {
        return false
      }
    }
  }
  true
}

///|
test "prop: each channel after a pan sounds as its own mono chain, and a mixdown as their mean" {
  @qc.quick_check_fn(
    seed => channel_keeping_holds(seed) catch { _ => false },
    max_success=100,
  )
}

///|
test "PatchRuntime rejects explicit channel count mismatch with WrongChannels" {
  let ctx = channels_context()
  let mono : @graph.Patch[Unit] = @graph.Patch::build(p => p.constant(0.5))
  let stereo : @graph.Patch[Unit] = @graph.Patch::build_stereo(p => {
    p.constant(0.5).pan(0.0)
  })
  let mono_as_stereo : Result[Unit, @graph.PatchCompileError] = try {
    ignore(@graph.PatchRuntime(mono, ctx, channels=Stereo))
    Ok(())
  } catch {
    err => Err(err)
  }
  assert_true(
    mono_as_stereo is Err(WrongChannels(expected=Stereo, actual=Mono, ..)),
  )
  let stereo_as_mono : Result[Unit, @graph.PatchCompileError] = try {
    ignore(@graph.PatchRuntime(stereo, ctx, channels=Mono))
    Ok(())
  } catch {
    err => Err(err)
  }
  assert_true(
    stereo_as_mono is Err(WrongChannels(expected=Mono, actual=Stereo, ..)),
  )
}
