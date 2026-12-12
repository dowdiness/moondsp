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
    let live = @graph.PatchRuntime(
      make_patch(0.25),
      ctx,
      channels=rig_channels(stereo),
    )
    let queued : Result[Unit, @graph.PatchSwapError] = Ok(
      live.swap(uncompilable),
    ) catch {
      err => Err(err)
    }
    assert_true(
      queued is Err(RecompileRejected(InvalidParamValue(param=Cutoff, ..))),
    )
    let ref_dsp = @graph.PatchRuntime(
      make_patch(0.25),
      ctx,
      channels=rig_channels(stereo),
    )
    live.process()
    ref_dsp.process()
    assert_eq(
      live.output().left().to_owned(),
      ref_dsp.output().left().to_owned(),
    )
    if stereo {
      assert_eq(
        live.output().right().to_owned(),
        ref_dsp.output().right().to_owned(),
      )
    }
  }
}

///|
test "a hot swap refuses a negative crossfade" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let patch : @graph.Patch[Unit] = @graph.Patch::build(p => p.constant(0.25))
  for crossfade in [-1, -128, -2147483648, 0, 1] {
    let runtime = @graph.PatchRuntime(patch, ctx, channels=Mono)
    let queued : Result[Unit, @graph.PatchSwapError] = Ok(
      runtime.swap(patch, crossfade_samples=crossfade),
    ) catch {
      error => Err(error)
    }
    if crossfade < 0 {
      assert_true(queued is Err(NegativeCrossfade(c)) && c == crossfade)
    } else {
      assert_true(queued is Ok(_))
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
    let swap = @graph.PatchRuntime(loud, ctx, channels~)
    swap.process()
    assert_eq(swap.last_sanitized_count(), 0)
    swap.swap(loud, crossfade_samples=2)
    swap.process()
    assert_eq(swap.last_sanitized_count(), width)
    swap.process()
    assert_eq(swap.last_sanitized_count(), 0)
    let overflowing_patch = loud_patch(1.0e10, stereo)
    swap.swap(overflowing_patch, crossfade_samples=2)
    swap.process()
    assert_eq(swap.last_sanitized_count(), 4 * width)
    swap.process()
    assert_eq(swap.last_sanitized_count(), 4 * width)
    assert_eq(swap.last_sanitized_count(), 4 * width)
  }
}

///|
test "PatchRuntime settles lazily without discarding the final crossfade block" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let old_patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.param("level", default=0.25)
  })
  let new_patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.param("level", default=0.75)
  })
  let runtime = @graph.PatchRuntime(old_patch, ctx)
  let level = runtime.control("level").unwrap()
  assert_false(runtime.is_switching())

  runtime.process()
  assert_true(runtime.output().left().all(sample => sample == 0.25))

  // Queuing a swap preserves the last rendered block until the next process().
  runtime.swap(new_patch, crossfade_samples=4)
  assert_true(runtime.is_switching())
  assert_true(runtime.output().left().all(sample => sample == 0.25))

  // One 4-sample block completes the 4-sample crossfade.
  runtime.process()
  assert_false(runtime.is_switching())
  let faded = runtime.output().left().to_owned()
  assert_true((faded[0] - 0.25).abs() < 0.0001)
  assert_true(faded[1] > faded[0])
  assert_true(faded[2] > faded[1])
  assert_true(faded[3] > faded[2])

  // Updating controls after the final crossfade block must not clobber the
  // just-rendered crossfaded output, and must take effect on the settled block.
  assert_true(runtime.set_handle(level, 0.5) is Applied)
  assert_eq(runtime.output().left().to_owned(), faded)

  runtime.process()
  assert_false(runtime.is_switching())
  assert_true(runtime.output().left().all(sample => sample == 0.5))
}

///|
test "PatchRuntime::reset during a pending swap promotes and resets pending" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let old_patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.param("level", default=0.25)
  })
  let new_patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.param("level", default=0.75)
  })
  let runtime = @graph.PatchRuntime(old_patch, ctx)
  runtime.swap(new_patch, crossfade_samples=8)
  assert_true(runtime.is_switching())
  assert_true(runtime.set("level", 0.1) is Applied)

  runtime.reset()
  assert_false(runtime.is_switching())
  runtime.process()
  // Restored to new_patch's compile-time default of 0.75.
  assert_true(runtime.output().left().all(sample => sample == 0.75))
}

///|
test "PatchRuntime::swap with zero crossfade cuts on the next block without clobbering active output" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let old_patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.param("level", default=0.25)
  })
  let new_patch : @graph.Patch[String] = @graph.Patch::build(p => {
    p.param("level", default=0.75)
  })
  let runtime = @graph.PatchRuntime(old_patch, ctx)
  let level = runtime.control("level").unwrap()

  runtime.process()
  assert_true(runtime.output().left().all(sample => sample == 0.25))

  runtime.swap(new_patch)
  assert_true(runtime.is_switching())
  assert_true(runtime.output().left().all(sample => sample == 0.25))
  assert_true(runtime.set_handle(level, 0.6) is Applied)

  // Out-of-range frames clears output to silence without consuming the pending cut.
  assert_false(runtime.process_frames(0))
  assert_true(runtime.is_switching())

  runtime.process()
  assert_false(runtime.is_switching())
  assert_true(runtime.output().left().all(sample => sample == 0.6))
}
