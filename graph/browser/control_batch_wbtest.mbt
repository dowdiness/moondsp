///|
// Exercise the adapter's bound graphs and the shared lifecycle.
fn mount(
  engine : @lifecycle.Engine[HostGraph],
  context : @moondsp.DspContext,
  nodes : Array[@model.DspNode],
  names : FixedArray[String],
  targets : Array[BrowserTarget],
) -> @lifecycle.Mount[HostGraph] raise {
  engine.check_mount()
  let template = @template.AnalyzedGraph::analyze(nodes, names)
  let graph = @runtime.Dsp::compile(template, context)
  let rows = targets.map(target => {
    Some(ReadOnlyArray::from_array([resolve_target(template, target).unwrap()]))
  })
  engine.register({
    graph,
    table: @runtime.ControlTable(ReadOnlyArray::from_array(rows)),
  })
}

///|
fn update(
  graph : HostGraph,
  batch : @runtime.ControlBatch,
) -> @runtime.ControlRejection? {
  graph.table.update(graph.graph.raw_graph(), batch, graph_host_rejection)
}

///|
/// Whether the last refused update was at `slot`, target `target`.
fn refused_at(slot : Int32, target : Int32) -> Bool {
  graph_host_rejection.slot == slot && graph_host_rejection.target == target
}

///|
test "numeric batches are bounded atomic and mount-local" {
  let ctx = @moondsp.DspContext::DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let engine = @lifecycle.Engine::Engine(ctx, HostGraph::process, capacity=1)
  let nodes = [@model.DspNode::constant(0.25), @model.DspNode::output(0)]
  let names : FixedArray[String] = ["constant", "out"]
  let targets = [BrowserTarget::Param(0, @model.GraphParam::Value)]
  let sound = mount(engine, ctx, nodes, names, targets)
  assert_true(sound.live_graph() is Some(_))
  let batch = @runtime.ControlBatch(2)
  assert_true(batch.push(0, 0.5))
  assert_true(batch.push(1, 0.75))
  assert_false(batch.push(0, 1.0))
  assert_eq(batch.length(), 2)
  for _ in 0..<2 {
    guard update(sound.graph(), batch) is Some(BatchCapacityExceeded) else {
      fail("overflow must poison batch until clear")
    }
  }
  batch.clear()
  assert_true(batch.push(0, 0.5))
  assert_true(batch.push(1, 0.75))
  guard update(sound.graph(), batch) is Some(UnknownSlot) && refused_at(1, -1) else {
    fail("invalid binding")
  }
  sound.unmount()
  assert_true(sound.live_graph() is None)
  let replacement = mount(engine, ctx, nodes, names, targets)
  batch.clear()
  assert_true(batch.push(0, 0.5))
  let stale : Result[HostGraph, @lifecycle.LifecycleError] = Ok(sound.graph()) catch {
    e => Err(e)
  }
  guard stale is Err(InvalidHandle) else { fail("stale update") }
  replacement.play()
  let out = ctx.make_buffer()
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.25))
  assert_true(update(replacement.graph(), batch) is None)
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.5))
  batch.clear()
  assert_true(batch.push(0, 0.75))
  assert_true(batch.push(1, 1.0))
  guard update(replacement.graph(), batch) is Some(UnknownSlot) &&
    refused_at(1, -1) else {
    fail("invalid binding must reject the valid prefix")
  }
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.5))
  assert_false(batch.push(0, 1.0))
  guard update(replacement.graph(), batch) is Some(BatchCapacityExceeded) else {
    fail("overflow must reject the valid prefix")
  }
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.5))
  batch.clear()
  assert_true(batch.push(0, 0.75))
  assert_true(batch.push(0, 0.0 / 0.0))
  guard update(replacement.graph(), batch) is Some(Rejected) &&
    refused_at(0, 0) &&
    replacement.graph().table.row(0) is Some(row) &&
    row[0] is Param({ node: 0, .. }) else {
    fail("invalid value")
  }
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.5))
  let zero = @runtime.ControlBatch(0)
  assert_true(update(replacement.graph(), zero) is None)
  assert_false(zero.push(0, 1.0))
  guard update(replacement.graph(), zero) is Some(BatchCapacityExceeded) else {
    fail("zero capacity overflow")
  }
  zero.clear()
  assert_true(update(replacement.graph(), zero) is None)
  engine.close()
  let closed : Result[HostGraph, @lifecycle.LifecycleError] = Ok(
    replacement.graph(),
  ) catch {
    e => Err(e)
  }
  guard closed is Err(EngineClosed) else { fail("closed update") }
  assert_true(replacement.live_graph() is None)
}

///|
test "numeric gates retain supplied order and reject atomically" {
  let ctx = @moondsp.DspContext::DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let engine = @lifecycle.Engine::Engine(ctx, HostGraph::process)
  let nodes = [
    @model.DspNode::constant(99.0),
    @model.DspNode::adsr(attack=0.0, decay=0.0, sustain=0.25, release=0.0),
    @model.DspNode::output(1),
  ]
  let names : FixedArray[String] = ["constant", "env", "out"]
  let sound = mount(engine, ctx, nodes, names, [
    BrowserTarget::Gate(1),
    BrowserTarget::Param(1, @model.GraphParam::Sustain),
  ])
  let batch = @runtime.ControlBatch(3)
  assert_true(batch.push(0, 1.0))
  assert_true(batch.push(1, 0.75))
  assert_true(batch.push(0, 2.0))
  guard update(sound.graph(), batch) is Some(Rejected) &&
    refused_at(0, 0) &&
    graph_host_rejection.value == 2.0 &&
    sound.graph().table.row(0) is Some(row) &&
    row[0] is Gate(1) else {
    fail("gate diagnostic authoring index")
  }
  sound.play()
  let out = ctx.make_buffer()
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.0))
  batch.clear()
  assert_true(batch.push(0, 0.0))
  assert_true(batch.push(0, 1.0))
  assert_true(update(sound.graph(), batch) is None)
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.25))
  batch.clear()
  assert_true(batch.push(0, 1.0))
  assert_true(batch.push(0, 0.0))
  assert_true(update(sound.graph(), batch) is None)
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.0))
  batch.clear()
  assert_true(batch.push(0, 1.0))
  assert_true(batch.push(1, 0.75))
  assert_true(update(sound.graph(), batch) is None)
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.75))
  engine.close()
}

///|
test "targets resolve before registration and are independent of authoring arrays" {
  let ctx = @moondsp.DspContext::DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
  let engine = @lifecycle.Engine::Engine(ctx, HostGraph::process, capacity=1)
  let nodes = [
    @model.DspNode::constant(99.0),
    @model.DspNode::constant(0.25),
    @model.DspNode::output(1),
  ]
  let names : FixedArray[String] = ["orphan", "constant", "out"]
  let template = @template.AnalyzedGraph::analyze(nodes, names)
  guard resolve_target(template, BrowserTarget::Param(0, Value))
    is Err(OrphanNode("orphan")) else {
    fail("orphan target rejected")
  }
  let targets = [BrowserTarget::Param(1, @model.GraphParam::Value)]
  let sound = mount(engine, ctx, nodes, names, targets)
  targets[0] = BrowserTarget::Gate(0)
  sound.play()
  let out = ctx.make_buffer()
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.25))
  let batch = @runtime.ControlBatch(1)
  assert_true(batch.push(0, 0.75))
  assert_true(update(sound.graph(), batch) is None)
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.75))
}

///|
test "panic negative numeric batch capacity is rejected" {
  let _ = @runtime.ControlBatch(-1)
}
