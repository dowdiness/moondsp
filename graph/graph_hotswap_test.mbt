///|
test "a hot swap refuses an uncompilable replacement and plays on after a refusal" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  for stereo in [false, true] {
    let document = level => {
      let entries = [("source", @graph.Node::constant(level))]
      if stereo {
        entries.push(("pan", @graph.Node::pan("source", 0.0)))
      }
      entries.push(
        ("out", @graph.Node::output(entries[entries.length() - 1].0)),
      )
      @graph.Patch(entries)
    }
    let no_output = @graph.Patch([("source", @graph.Node::constant(1.0))])
    let (swap, queued) = swap_rig(document(0.25), no_output, stereo, 0, ctx)
    assert_true(queued is Err(RecompileRejected(MissingOutput)))
    assert_eq((swap.block)(), (graph_rig(document(0.25), stereo, ctx).block)())
  }
}

///|
test "a hot swap and a topology controller refuse a negative crossfade" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let document = @graph.Patch([
    ("source", @graph.Node::constant(0.25)),
    ("out", @graph.Node::output("source")),
  ])
  for crossfade in [-1, -128, -2147483648, 0, 1] {
    let patch = document.with_controls(no_bindings())
    let controller : Result[Unit, @graph.LivePatchError] = Ok(
      ignore(
        @graph.LivePatch(patch, ctx, crossfade_samples=crossfade, channels=Mono),
      ),
    ) catch {
      error => Err(error)
    }
    if crossfade < 0 {
      assert_true(
        controller is Err(HotSwap(NegativeCrossfade(c))) && c == crossfade,
      )
    } else {
      assert_true(controller is Ok(_))
    }
  }
}

///|
/// The gain bringing `2.0e38`, panned to the centre when `stereo`, to
/// `times` that in each channel.
fn loud_gain(times : Double, stereo : Bool) -> @graph.Node {
  if stereo {
    @graph.Node::gain("pan", times * 2.0.sqrt())
  } else {
    @graph.Node::gain("level", times)
  }
}

///|
/// `times` `2.0e38` in each channel, panned to the centre when `stereo`.
fn loud_document(times : Double, stereo : Bool) -> @graph.Patch[Unit] raise {
  let entries = [("level", @graph.Node::constant(2.0e38))]
  if stereo {
    entries.push(("pan", @graph.Node::pan("level", 0.0)))
  }
  entries.push(("gain", loud_gain(times, stereo)))
  entries.push(("out", @graph.Node::output("gain")))
  @graph.Patch(entries)
}

///|
test "a hot swap and a topology controller count the samples a crossfade and the graphs it plays replace" {
  // A fade of two samples over a block of four: progress 0, 0.5, 1 and 1.
  // The two 3.0e38 samples overflow the Float mix only at the midpoint,
  // where both gains are 1/sqrt 2.
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  for stereo in [false, true] {
    let width = if stereo { 2 } else { 1 }
    let channels = rig_channels(stereo)
    let loud = loud_document(1.5, stereo)
    let swap = @graph.LivePatch(
      controlled(loud),
      ctx,
      crossfade_samples=2,
      channels~,
    )
    swap.process(ctx)
    assert_eq(swap.last_sanitized_count(), 0)
    swap.swap(controlled(loud))
    swap.process(ctx)
    assert_eq(swap.last_sanitized_count(), width)
    swap.process(ctx)
    assert_eq(swap.last_sanitized_count(), 0)
    let overflowing_patch = controlled(loud_document(1.0e10, stereo))
    swap.swap(overflowing_patch)
    swap.process(ctx)
    assert_eq(swap.last_sanitized_count(), 4 * width)
    swap.process(ctx)
    assert_eq(swap.last_sanitized_count(), 4 * width)
    assert_eq(swap.last_sanitized_count(), 4 * width)
    let controller = @graph.LivePatch(
      loud.with_controls(no_bindings()),
      ctx,
      crossfade_samples=2,
      channels~,
    )
    controller.process(ctx)
    assert_eq(controller.last_sanitized_count(), 0)
    controller.edit_one(Replace("gain", loud_gain(1.5, stereo)))
    controller.process(ctx)
    assert_eq(controller.last_sanitized_count(), width)
    controller.process(ctx)
    assert_eq(controller.last_sanitized_count(), 0)
  }
}
