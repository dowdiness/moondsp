///|
const HOT_SWAP_SAMPLE_RATE : Double = 48000.0

///|
const HOT_SWAP_BLOCK_SIZE : Int32 = 4

///|
const HOT_SWAP_EPSILON : Double = 0.000000001

///|
const HOT_SWAP_CROSSFADE_SAMPLES : Int32 = 8

///|
const HOT_SWAP_CENTER_GAIN : Double = 0.7071067811865476

///|
test "compiled dsp hot swap crossfades equal-power between graphs" {
  let context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let old_graph = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(0.0),
      @graph.DspNode::output(0),
    ]),
    context,
  ).unwrap()
  let new_graph = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::output(0),
    ]),
    context,
  ).unwrap()
  let hot_swap = @graph.DspHotSwap::from_graph(
    old_graph,
    crossfade_samples=HOT_SWAP_CROSSFADE_SAMPLES,
  )
  let first_block = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let second_block = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let settled_block = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)

  assert_true(hot_swap.queue_swap(new_graph) is Ok(_))
  hot_swap.process(context, first_block)
  hot_swap.process(context, second_block)
  hot_swap.process(context, settled_block)

  assert_true((first_block.get(0) - 0.0).abs() < HOT_SWAP_EPSILON)
  assert_true(
    (first_block.get(1) - 0.19509032201612825).abs() < HOT_SWAP_EPSILON,
  )
  assert_true(
    (first_block.get(2) - 0.3826834323650898).abs() < HOT_SWAP_EPSILON,
  )
  assert_true(
    (first_block.get(3) - 0.5555702330196022).abs() < HOT_SWAP_EPSILON,
  )
  assert_true(
    (second_block.get(0) - 0.7071067811865475).abs() < HOT_SWAP_EPSILON,
  )
  assert_true(
    (second_block.get(1) - 0.8314696123025452).abs() < HOT_SWAP_EPSILON,
  )
  assert_true(
    (second_block.get(2) - 0.9238795325112867).abs() < HOT_SWAP_EPSILON,
  )
  assert_true(
    (second_block.get(3) - 0.9807852804032304).abs() < HOT_SWAP_EPSILON,
  )
  assert_true(settled_block.every(sample => sample == 1.0))
}

///|
test "compiled dsp hot swap can replace instantly" {
  let context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let old_graph = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(0.25),
      @graph.DspNode::output(0),
    ]),
    context,
  ).unwrap()
  let new_graph = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(0.75),
      @graph.DspNode::output(0),
    ]),
    context,
  ).unwrap()
  let hot_swap = @graph.DspHotSwap::from_graph(old_graph)
  let output = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)

  assert_true(hot_swap.queue_swap(new_graph) is Ok(_))
  hot_swap.process(context, output)

  assert_true(output.every(sample => sample == 0.75))
}

///|
test "compiled dsp hot swap rejects incompatible replacement graph" {
  let active_context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let incompatible_context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=8,
  )
  let active = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(0.0),
      @graph.DspNode::output(0),
    ]),
    active_context,
  ).unwrap()
  let incompatible = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::output(0),
    ]),
    incompatible_context,
  ).unwrap()
  let hot_swap = @graph.DspHotSwap::from_graph(active)
  let output = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)

  assert_true(hot_swap.queue_swap(incompatible) is Err(_))
  hot_swap.process(active_context, output)

  assert_true(output.every(sample => sample == 0.0))
}

///|
test "compiled dsp hot swap result reports sample rate mismatch" {
  let active_context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let incompatible_context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE * 2.0),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let active = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(0.0),
      @graph.DspNode::output(0),
    ]),
    active_context,
  ).unwrap()
  let incompatible = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::output(0),
    ]),
    incompatible_context,
  ).unwrap()
  let hot_swap = @graph.DspHotSwap::from_graph(active)

  match hot_swap.queue_swap(incompatible) {
    Err(@graph.HotSwapQueueError::SampleRateMismatch(active_rate, next_rate)) => {
      @debug.assert_eq(active_rate, HOT_SWAP_SAMPLE_RATE)
      @debug.assert_eq(next_rate, HOT_SWAP_SAMPLE_RATE * 2.0)
    }
    other => fail("expected SampleRateMismatch, got \{@debug.to_string(other)}")
  }
}

///|
test "compiled dsp hot swap result reports block capacity mismatch" {
  let active_context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let incompatible_context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE * 2,
  )
  let active = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(0.0),
      @graph.DspNode::output(0),
    ]),
    active_context,
  ).unwrap()
  let incompatible = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::output(0),
    ]),
    incompatible_context,
  ).unwrap()
  let hot_swap = @graph.DspHotSwap::from_graph(active)

  match hot_swap.queue_swap(incompatible) {
    Err(
      @graph.HotSwapQueueError::BlockCapacityMismatch(
        active_capacity,
        next_capacity,
      ),
    ) => {
      @debug.assert_eq(active_capacity, HOT_SWAP_BLOCK_SIZE)
      @debug.assert_eq(next_capacity, HOT_SWAP_BLOCK_SIZE * 2)
    }
    other =>
      fail("expected BlockCapacityMismatch, got \{@debug.to_string(other)}")
  }
}

///|
test "compiled dsp hot swap mirrors runtime param changes into pending graph" {
  let context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let active = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::gain(0, 0.25),
      @graph.DspNode::output(1),
    ]),
    context,
  ).unwrap()
  let replacement = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::gain(0, 0.75),
      @graph.DspNode::output(1),
    ]),
    context,
  ).unwrap()
  let hot_swap = @graph.DspHotSwap::from_graph(
    active,
    crossfade_samples=HOT_SWAP_CROSSFADE_SAMPLES,
  )
  let first_block = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let second_block = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let settled_block = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)

  assert_true(hot_swap.queue_swap(replacement) is Ok(_))
  assert_true(
    hot_swap.apply_control(
      @graph.GraphControl::set_param(1, @graph.GraphParamSlot::Value0, 0.5),
    )
    is Ok(_),
  )
  hot_swap.process(context, first_block)
  hot_swap.process(context, second_block)
  hot_swap.process(context, settled_block)

  assert_true(
    first_block.every(sample => {
      !sample.is_nan() && !sample.is_inf() && sample >= 0.5
    }),
  )
  assert_true(
    second_block.every(sample => {
      !sample.is_nan() && !sample.is_inf() && sample >= 0.5
    }),
  )
  assert_true(settled_block.every(sample => sample == 0.5))
}

///|
test "compiled dsp hot swap result reports pending graph control rejection" {
  let context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let active = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::gain(0, 0.25),
      @graph.DspNode::output(1),
    ]),
    context,
  ).unwrap()
  let replacement = @graph.Dsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::output(0),
    ]),
    context,
  ).unwrap()
  let hot_swap = @graph.DspHotSwap::from_graph(
    active,
    crossfade_samples=HOT_SWAP_CROSSFADE_SAMPLES,
  )
  let first_block = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)

  assert_true(hot_swap.queue_swap(replacement) is Ok(_))
  match hot_swap.set_param(1, @graph.GraphParamSlot::Value0, 0.5) {
    Err(
      @graph.GraphControlError::InvalidSlotForNode(
        1,
        @graph.DspNodeKind::Output,
        @graph.GraphParamSlot::Value0,
      ),
    ) => ()
    other =>
      fail(
        "expected pending InvalidSlotForNode, got \{@debug.to_string(other)}",
      )
  }
  hot_swap.process(context, first_block)

  assert_true((first_block.get(0) - 0.25).abs() < HOT_SWAP_EPSILON)
}

///|
test "compiled stereo dsp hot swap crossfades equal-power between graphs" {
  let context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let old_graph = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(0.0),
      @graph.DspNode::pan(0, 0.0),
      @graph.DspNode::stereo_output(1),
    ]),
    context,
  ).unwrap()
  let new_graph = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::pan(0, 0.0),
      @graph.DspNode::stereo_output(1),
    ]),
    context,
  ).unwrap()
  let hot_swap = @graph.StereoDspHotSwap::from_graph(
    old_graph,
    crossfade_samples=HOT_SWAP_CROSSFADE_SAMPLES,
  )
  let first_left = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let first_right = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let second_left = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let second_right = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let settled_left = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let settled_right = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)

  assert_true(hot_swap.queue_swap(new_graph) is Ok(_))
  hot_swap.process(context, first_left, first_right)
  hot_swap.process(context, second_left, second_right)
  hot_swap.process(context, settled_left, settled_right)

  assert_true((first_left.get(0) - 0.0).abs() < HOT_SWAP_EPSILON)
  assert_true(
    (first_left.get(1) - 0.19509032201612825 * HOT_SWAP_CENTER_GAIN).abs() <
    HOT_SWAP_EPSILON,
  )
  assert_true(
    (first_left.get(2) - 0.3826834323650898 * HOT_SWAP_CENTER_GAIN).abs() <
    HOT_SWAP_EPSILON,
  )
  assert_true(
    (first_left.get(3) - 0.5555702330196022 * HOT_SWAP_CENTER_GAIN).abs() <
    HOT_SWAP_EPSILON,
  )
  assert_true(
    (second_left.get(0) - 0.7071067811865475 * HOT_SWAP_CENTER_GAIN).abs() <
    HOT_SWAP_EPSILON,
  )
  assert_true(
    (second_left.get(1) - 0.8314696123025452 * HOT_SWAP_CENTER_GAIN).abs() <
    HOT_SWAP_EPSILON,
  )
  assert_true(
    (second_left.get(2) - 0.9238795325112867 * HOT_SWAP_CENTER_GAIN).abs() <
    HOT_SWAP_EPSILON,
  )
  assert_true(
    (second_left.get(3) - 0.9807852804032304 * HOT_SWAP_CENTER_GAIN).abs() <
    HOT_SWAP_EPSILON,
  )
  assert_true(
    first_left.all(sample => sample >= 0.0 && sample <= HOT_SWAP_CENTER_GAIN),
  )
  assert_true(
    second_left.all(sample => sample >= 0.0 && sample <= HOT_SWAP_CENTER_GAIN),
  )
  assert_true(
    settled_left.every(sample => {
      (sample - HOT_SWAP_CENTER_GAIN).abs() < HOT_SWAP_EPSILON
    }),
  )
  assert_true(
    settled_right.every(sample => {
      (sample - HOT_SWAP_CENTER_GAIN).abs() < HOT_SWAP_EPSILON
    }),
  )
  assert_true(hot_swap_buffers_equal(first_left, first_right, HOT_SWAP_EPSILON))
  assert_true(
    hot_swap_buffers_equal(second_left, second_right, HOT_SWAP_EPSILON),
  )
}

///|
test "compiled stereo dsp hot swap result queues compatible graph" {
  let context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let old_graph = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(0.0),
      @graph.DspNode::pan(0, 0.0),
      @graph.DspNode::stereo_output(1),
    ]),
    context,
  ).unwrap()
  let new_graph = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::pan(0, 0.0),
      @graph.DspNode::stereo_output(1),
    ]),
    context,
  ).unwrap()
  let hot_swap = @graph.StereoDspHotSwap::from_graph(old_graph)
  let left = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let right = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)

  assert_true(hot_swap.queue_swap(new_graph) is Ok(_))
  hot_swap.process(context, left, right)

  assert_true(
    left.every(sample => {
      (sample - HOT_SWAP_CENTER_GAIN).abs() < HOT_SWAP_EPSILON
    }),
  )
  assert_true(
    right.every(sample => {
      (sample - HOT_SWAP_CENTER_GAIN).abs() < HOT_SWAP_EPSILON
    }),
  )
}

///|
test "compiled stereo dsp hot swap mirrors pan changes into pending graph" {
  let context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let active = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(0.5),
      @graph.DspNode::pan(0, 0.0),
      @graph.DspNode::stereo_output(1),
    ]),
    context,
  ).unwrap()
  let replacement = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::pan(0, 0.0),
      @graph.DspNode::stereo_output(1),
    ]),
    context,
  ).unwrap()
  let hot_swap = @graph.StereoDspHotSwap::from_graph(
    active,
    crossfade_samples=HOT_SWAP_CROSSFADE_SAMPLES,
  )
  let first_left = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let first_right = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let second_left = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let second_right = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let settled_left = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)
  let settled_right = AudioBuffer::filled(HOT_SWAP_BLOCK_SIZE)

  assert_true(hot_swap.queue_swap(replacement) is Ok(_))
  assert_true(
    hot_swap.apply_control(
      @graph.GraphControl::set_param(1, @graph.GraphParamSlot::Value0, 1.0),
    )
    is Ok(_),
  )
  hot_swap.process(context, first_left, first_right)
  hot_swap.process(context, second_left, second_right)
  hot_swap.process(context, settled_left, settled_right)

  assert_true(first_left.every(sample => sample.abs() < HOT_SWAP_EPSILON))
  assert_true(second_left.every(sample => sample.abs() < HOT_SWAP_EPSILON))
  assert_true(settled_left.every(sample => sample.abs() < HOT_SWAP_EPSILON))
  assert_true(
    first_right.every(sample => {
      !sample.is_nan() && !sample.is_inf() && sample >= 0.5
    }),
  )
  assert_true(
    second_right.every(sample => {
      !sample.is_nan() && !sample.is_inf() && sample >= 1.0
    }),
  )
  assert_true(settled_right.every(sample => sample == 1.0))
}

///|
test "compiled stereo dsp hot swap result reports pending graph control rejection" {
  let context = DspContext(
    sample_rate=SampleRate(HOT_SWAP_SAMPLE_RATE),
    block_size=HOT_SWAP_BLOCK_SIZE,
  )
  let active = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::adsr(
        attack_ms=0.01,
        decay_ms=0.1,
        sustain=0.5,
        release_ms=0.2,
      ),
      @graph.DspNode::pan(0, 0.0),
      @graph.DspNode::stereo_output(1),
    ]),
    context,
  ).unwrap()
  let replacement = @graph.StereoDsp::compile(
    @graph.AnalyzedGraph::analyze([
      @graph.DspNode::constant(1.0),
      @graph.DspNode::pan(0, 0.0),
      @graph.DspNode::stereo_output(1),
    ]),
    context,
  ).unwrap()
  let hot_swap = @graph.StereoDspHotSwap::from_graph(
    active,
    crossfade_samples=HOT_SWAP_CROSSFADE_SAMPLES,
  )

  assert_true(hot_swap.queue_swap(replacement) is Ok(_))
  match hot_swap.gate_on(0) {
    Err(
      @graph.GraphControlError::InvalidGateNode(0, @graph.DspNodeKind::Constant),
    ) => ()
    other =>
      fail("expected pending InvalidGateNode, got \{@debug.to_string(other)}")
  }
}

///|
fn hot_swap_buffers_equal(
  left : AudioBuffer,
  right : AudioBuffer,
  epsilon : Double,
) -> Bool {
  if left.length() != right.length() {
    return false
  }
  for index = 0; index < left.length(); index = index + 1 {
    if (left.get(index) - right.get(index)).abs() > epsilon {
      return false
    }
  }
  true
}
