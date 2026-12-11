///|
// Exercise the adapter's bound graphs and the shared lifecycle.
fn mount(
  engine : @lifecycle.Engine[HostGraph],
  context : @moondsp.DspContext,
  entries : Array[(String, @graph.Node)],
  targets : Array[BrowserTarget],
) -> @lifecycle.Mount[HostGraph] raise {
  engine.check_mount()
  let names = FixedArray::makei(entries.length(), index => entries[index].0)
  engine.register(
    compile_host_graph(@graph.Patch(entries), names, targets, context),
  )
}

///|
/// Stage `writes` as the JS adapter does and apply them to `graph`.
fn update(graph : HostGraph, writes : Array[(Int32, Double)]) -> Bool {
  graph_host_begin_update()
  for write in writes {
    ignore(graph_host_push_update(write.0, write.1))
  }
  apply_pending(graph)
}

///|
/// Whether the last update was refused with `message`, naming description
/// node `node`.
fn refused(message : String, node : Int32) -> Bool {
  graph_host_error_code() == 7 &&
  graph_host_error.val == message &&
  graph_host_error_node_index() == node
}

///|
fn context() -> @moondsp.DspContext raise {
  @moondsp.DspContext::DspContext(
    sample_rate=@moondsp.SampleRate(48000.0),
    block_size=16,
  )
}

///|
test "numeric batches are bounded atomic and mount-local" {
  let ctx = context()
  let engine = @lifecycle.Engine::Engine(
    block_size=ctx.block_size(),
    HostGraph::process,
    capacity=1,
  )
  let entries = [
    ("n0", @graph.Node::constant(0.25)),
    ("n1", @graph.Node::output("n0")),
  ]
  let targets = [BrowserTarget::Param(0, @graph.NodeParam::Value)]
  let sound = mount(engine, ctx, entries, targets)
  assert_true(sound.live_graph() is Some(_))
  assert_false(update(sound.graph(), [(0, 0.5), (1, 0.75)]))
  assert_true(refused("Unknown control binding", -1))
  sound.unmount()
  assert_true(sound.live_graph() is None)
  let replacement = mount(engine, ctx, entries, targets)
  let stale : Result[HostGraph, @lifecycle.LifecycleError] = Ok(sound.graph()) catch {
    e => Err(e)
  }
  guard stale is Err(InvalidHandle) else { fail("stale update") }
  replacement.play()
  let out = ctx.make_buffer()
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.25))
  assert_true(update(replacement.graph(), [(0, 0.5)]))
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.5))
  assert_false(update(replacement.graph(), [(0, 0.75), (1, 1.0)]))
  assert_true(refused("Unknown control binding", -1))
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.5))
  // A refused value before an unknown binding is the reason.
  assert_false(update(replacement.graph(), [(0, 0.0 / 0.0), (1, 1.0)]))
  assert_true(refused("Parameter value is outside its valid range", 0))
  graph_host_begin_update()
  for _ in 0..<GRAPH_HOST_UPDATE_CAPACITY {
    assert_true(graph_host_push_update(0, 0.75))
  }
  assert_false(graph_host_push_update(0, 1.0))
  for _ in 0..<2 {
    assert_false(apply_pending(replacement.graph()))
    assert_true(refused("Update capacity exceeded", -1))
  }
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.5))
  assert_false(update(replacement.graph(), [(0, 0.75), (0, 0.0 / 0.0)]))
  assert_true(refused("Parameter value is outside its valid range", 0))
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.5))
  assert_true(update(replacement.graph(), []))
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
  let ctx = context()
  let engine = @lifecycle.Engine::Engine(
    block_size=ctx.block_size(),
    HostGraph::process,
  )
  let sound = mount(
    engine,
    ctx,
    [
      ("n0", @graph.Node::constant(99.0)),
      (
        "n1",
        @graph.Node::adsr(attack=0.0, decay=0.0, sustain=0.25, release=0.0),
      ),
      ("n2", @graph.Node::output("n1")),
    ],
    [BrowserTarget::Gate(1), BrowserTarget::Param(1, @graph.NodeParam::Sustain)],
  )
  assert_false(update(sound.graph(), [(0, 1.0), (1, 0.75), (0, 2.0)]))
  assert_true(refused("Gate value must be 0 or 1", 1))
  sound.play()
  let out = ctx.make_buffer()
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.0))
  assert_true(update(sound.graph(), [(0, 0.0), (0, 1.0)]))
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.25))
  assert_true(update(sound.graph(), [(0, 1.0), (0, 0.0)]))
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.0))
  assert_true(update(sound.graph(), [(0, 1.0), (1, 0.75)]))
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.75))
  engine.close()
}

///|
test "targets resolve before registration and are independent of authoring arrays" {
  let ctx = context()
  let engine = @lifecycle.Engine::Engine(
    block_size=ctx.block_size(),
    HostGraph::process,
    capacity=1,
  )
  let entries = [
    ("n0", @graph.Node::constant(99.0)),
    ("n1", @graph.Node::constant(0.25)),
    ("n2", @graph.Node::output("n1")),
  ]
  let names = FixedArray::makei(entries.length(), index => entries[index].0)
  let document = @graph.Patch(entries)
  let orphan : Result[HostGraph, GraphDecodeError] = Ok(
    compile_host_graph(document, names, [BrowserTarget::Param(0, Value)], ctx),
  ) catch {
    error => Err(error)
  }
  guard orphan is Err(InvalidDescription(_, Some(0))) else {
    fail("orphan target rejected")
  }
  let targets = [BrowserTarget::Param(1, @graph.NodeParam::Value)]
  let sound = mount(engine, ctx, entries, targets)
  targets[0] = BrowserTarget::Gate(0)
  sound.play()
  let out = ctx.make_buffer()
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.25))
  assert_true(update(sound.graph(), [(0, 0.75)]))
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.75))
}
