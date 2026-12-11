///|
// Exercise the adapter's bound graphs and the shared lifecycle.
fn mount(
  engine : @lifecycle.Engine[HostGraph],
  context : @moondsp.DspContext,
  patch : @graph.Patch[Int32],
  targets : Array[BrowserTarget],
) -> @lifecycle.Mount[HostGraph] raise {
  engine.check_mount()
  engine.register(compile_host_graph(patch, targets, context))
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
  let patch = @graph.Patch::build(b => b.param(0, default=0.25))
  let targets = [BrowserTarget::Param(0)]
  let sound = mount(engine, ctx, patch, targets)
  assert_true(sound.live_graph() is Some(_))
  assert_false(update(sound.graph(), [(0, 0.5), (1, 0.75)]))
  assert_true(refused("Unknown control binding", -1))
  sound.unmount()
  assert_true(sound.live_graph() is None)
  let replacement = mount(engine, ctx, patch, targets)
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
  let patch = @graph.Patch::build(b => {
    let _ = b.constant(99.0)
    b.adsr(
      gate=b.gate(0),
      attack=0.0,
      decay=0.0,
      sustain=0.25,
      release=0.0,
      sustain_bind=@graph.ParamBind(1),
    )
  })
  let sound = mount(engine, ctx, patch, [
    BrowserTarget::Gate(1),
    BrowserTarget::Param(1),
  ])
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
  let orphan_json = "{\"nodes\":[{\"type\":\"oscillator\",\"waveform\":\"sine\",\"frequency\":{\"param\":\"f\"}},{\"type\":\"oscillator\",\"waveform\":\"sine\",\"frequency\":440},{\"type\":\"output\",\"input\":1}],\"params\":{\"f\":220}}"
  let orphan : Result[@graph.Patch[Int32], GraphDecodeError] = Ok(
    decode_browser_graph(orphan_json, bindings=Map([]), gates=Map([]), targets=[]),
  ) catch {
    error => Err(error)
  }
  guard orphan is Err(InvalidDescription(_, Some(0))) else {
    fail("orphan target rejected")
  }
  let patch = @graph.Patch::build(b => b.param(0, default=0.25))
  let targets = [BrowserTarget::Param(1)]
  let sound = mount(engine, ctx, patch, targets)
  targets[0] = BrowserTarget::Gate(0)
  sound.play()
  let out = ctx.make_buffer()
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.25))
  assert_true(update(sound.graph(), [(0, 0.75)]))
  assert_true(engine.process(out) is None)
  assert_true(out.all(x => x == 0.75))
}

///|
test "invalid parameter diagnostic retains JSON authoring index across dead nodes" {
  let json =
    #|{"nodes":[{"type":"oscillator","waveform":"sine","frequency":220},{"type":"adsr","attack":0,"decay":0,"sustain":1.5,"release":0},{"type":"output","input":1}]}
  let result : Result[@graph.Patch[Int32], GraphDecodeError] = Ok(
    decode_browser_graph(json, bindings=Map([]), gates=Map([]), targets=[]),
  ) catch {
    error => Err(error)
  }
  match result {
    Err(InvalidDescription(_, Some(1))) => ()
    _ => fail("expected InvalidDescription naming authoring node index 1")
  }
}
