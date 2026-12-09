///|
test "a hot swap takes only a graph of its sample rate and block capacity, and plays on after a refusal" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  for stereo in [false, true] {
    let document = level => {
      let entries = [("source", @graph.DspNode::constant(level))]
      if stereo {
        entries.push(("pan", @graph.DspNode::pan("source", 0.0)))
      }
      entries.push(
        ("out", @graph.DspNode::output(entries[entries.length() - 1].0)),
      )
      @graph.GraphDocument::of(entries)
    }
    for rate in [48000.0, 96000.0] {
      for size in [4, 8] {
        let next_ctx = DspContext(sample_rate=SampleRate(rate), block_size=size)
        let (swap, queued) = swap_rig(
          document(0.25),
          document(1.0),
          stereo,
          0,
          ctx,
          next_ctx,
        )
        let wanted : Result[Unit, @graph.HotSwapQueueError] = if rate != 48000.0 {
          Err(SampleRateMismatch(48000.0, rate))
        } else if size != 4 {
          Err(BlockCapacityMismatch(4, size))
        } else {
          Ok(())
        }
        assert_eq(@debug.to_string(queued), @debug.to_string(wanted))
        let playing = document(if queued is Ok(_) { 1.0 } else { 0.25 })
        assert_eq((swap.block)(), (graph_rig(playing, stereo, ctx).block)())
      }
    }
  }
}

///|
test "a hot swap and a topology controller refuse a negative crossfade" {
  let ctx = DspContext(sample_rate=SampleRate(48000.0), block_size=4)
  let document = @graph.GraphDocument::of([
    ("source", @graph.DspNode::constant(0.25)),
    ("out", @graph.DspNode::output("source")),
  ])
  for crossfade in [-1, -128, -2147483648, 0, 1] {
    let active = @graph.Dsp::compile(controlled(document), ctx, channels=Mono)
    let swap : Result[Unit, @graph.HotSwapError] = Ok(
      ignore(@graph.DspHotSwap::from_graph(active, crossfade_samples=crossfade)),
    ) catch {
      error => Err(error)
    }
    let controller : Result[Unit, @graph.TopologyControllerError] = Ok(
      ignore(
        @graph.DspTopologyController::from_document(
          document,
          no_bindings(),
          ctx,
          crossfade_samples=crossfade,
        ),
      ),
    ) catch {
      error => Err(error)
    }
    if crossfade < 0 {
      assert_true(swap is Err(NegativeCrossfade(c)) && c == crossfade)
      assert_true(
        controller is Err(HotSwap(NegativeCrossfade(c))) && c == crossfade,
      )
    } else {
      assert_true(swap is Ok(_) && controller is Ok(_))
    }
  }
}

///|
/// The gain bringing `2.0e38`, panned to the centre when `stereo`, to
/// `times` that in each channel.
fn loud_gain(times : Double, stereo : Bool) -> @graph.DspNode {
  if stereo {
    @graph.DspNode::gain("pan", times * 2.0.sqrt())
  } else {
    @graph.DspNode::gain("level", times)
  }
}

///|
/// `times` `2.0e38` in each channel, panned to the centre when `stereo`.
fn loud_document(times : Double, stereo : Bool) -> @graph.GraphDocument raise {
  let entries = [("level", @graph.DspNode::constant(2.0e38))]
  if stereo {
    entries.push(("pan", @graph.DspNode::pan("level", 0.0)))
  }
  entries.push(("gain", loud_gain(times, stereo)))
  entries.push(("out", @graph.DspNode::output("gain")))
  @graph.GraphDocument::of(entries)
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
    let swap = @graph.DspHotSwap::from_graph(
      @graph.Dsp::compile(controlled(loud), ctx, channels~),
      crossfade_samples=2,
    )
    swap.process(ctx)
    assert_eq(swap.last_sanitized_count(), 0)
    swap.queue_swap(@graph.Dsp::compile(controlled(loud), ctx, channels~))
    swap.process(ctx)
    assert_eq(swap.last_sanitized_count(), width)
    swap.process(ctx)
    assert_eq(swap.last_sanitized_count(), 0)
    let overflowing = @graph.Dsp::compile(
      controlled(loud_document(1.0e10, stereo)),
      ctx,
      channels~,
    )
    swap.queue_swap(overflowing)
    swap.process(ctx)
    assert_eq(swap.last_sanitized_count(), 4 * width)
    swap.process(ctx)
    assert_eq(swap.last_sanitized_count(), overflowing.last_sanitized_count())
    assert_eq(swap.last_sanitized_count(), 4 * width)
    let controller = @graph.DspTopologyController::from_document(
      loud,
      no_bindings(),
      ctx,
      crossfade_samples=2,
      channels~,
    )
    controller.process(ctx)
    assert_eq(controller.last_sanitized_count(), 0)
    controller.queue_topology_edit(Replace("gain", loud_gain(1.5, stereo)))
    controller.process(ctx)
    assert_eq(controller.last_sanitized_count(), width)
    controller.process(ctx)
    assert_eq(controller.last_sanitized_count(), 0)
  }
}
