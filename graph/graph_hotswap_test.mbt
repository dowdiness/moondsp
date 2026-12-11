///|
test "a hot swap refuses an uncompilable replacement and plays on after a refusal" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  for stereo in [false, true] {
    let make_patch : (Double) -> @graph.Patch[Ctl] raise = level => {
      if stereo {
        @graph.Patch::build_stereo(p => p.constant(level).pan(0.0))
      } else {
        @graph.Patch::build(p => p.constant(level))
      }
    }
    // Cutoff 30000 Hz exceeds Nyquist at 48 kHz so compile rejects it.
    let uncompilable : @graph.Patch[Ctl] = if stereo {
      @graph.Patch::build_stereo(p => {
        p.constant(1.0).pan(0.0).lowpass(cutoff_hz=30000.0, q=0.707)
      })
    } else {
      @graph.Patch::build(p => {
        p.constant(1.0).lowpass(cutoff_hz=30000.0, q=0.707)
      })
    }
    let live = @graph.LivePatch(
      make_patch(0.25),
      ctx,
      crossfade_samples=0,
      channels=rig_channels(stereo),
    )
    let queued : Result[Unit, @graph.LivePatchSwapError] = Ok(
      live.swap(uncompilable),
    ) catch {
      err => Err(err)
    }
    assert_true(
      queued is Err(RecompileRejected(InvalidParamValue(_, _, Cutoff, _))),
    )
    let ref_dsp = @graph.AudioPatch(
      make_patch(0.25),
      ctx,
      channels=rig_channels(stereo),
    )
    live.process()
    ref_dsp.process()
    assert_eq(live.left().to_owned(), ref_dsp.left().to_owned())
    if stereo {
      assert_eq(live.right().to_owned(), ref_dsp.right().to_owned())
    }
  }
}

///|
test "a hot swap refuses a negative crossfade" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => p.constant(0.25))
  for crossfade in [-1, -128, -2147483648, 0, 1] {
    let controller : Result[Unit, @graph.LivePatchError] = Ok(
      ignore(
        @graph.LivePatch(patch, ctx, crossfade_samples=crossfade, channels=Mono),
      ),
    ) catch {
      error => Err(error)
    }
    if crossfade < 0 {
      assert_true(controller is Err(NegativeCrossfade(c)) && c == crossfade)
    } else {
      assert_true(controller is Ok(_))
    }
  }
}

///|
/// `times` `2.0e38` in each channel, panned to the centre when `stereo`.
fn loud_patch(times : Double, stereo : Bool) -> @graph.Patch[Unit] raise {
  if stereo {
    @graph.Patch::build_stereo(p => {
      p.constant(2.0e38).pan(0.0).gain(times * 2.0.sqrt())
    })
  } else {
    @graph.Patch::build(p => p.constant(2.0e38).gain(times))
  }
}

///|
test "a hot swap counts the samples a crossfade and the graphs it plays replace" {
  // A fade of two samples over a block of four: progress 0, 0.5, 1 and 1.
  // The two 3.0e38 samples overflow the Float mix only at the midpoint,
  // where both gains are 1/sqrt 2.
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  for stereo in [false, true] {
    let width = if stereo { 2 } else { 1 }
    let channels = rig_channels(stereo)
    let loud = loud_patch(1.5, stereo)
    let swap = @graph.LivePatch(loud, ctx, crossfade_samples=2, channels~)
    swap.process()
    assert_eq(swap.last_sanitized_count(), 0)
    swap.swap(loud)
    swap.process()
    assert_eq(swap.last_sanitized_count(), width)
    swap.process()
    assert_eq(swap.last_sanitized_count(), 0)
    let overflowing_patch = loud_patch(1.0e10, stereo)
    swap.swap(overflowing_patch)
    swap.process()
    assert_eq(swap.last_sanitized_count(), 4 * width)
    swap.process()
    assert_eq(swap.last_sanitized_count(), 4 * width)
    assert_eq(swap.last_sanitized_count(), 4 * width)
  }
}
