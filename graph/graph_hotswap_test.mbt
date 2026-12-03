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
