///|
test "GraphDocument rejects duplicate names" {
  try
    @graph.Patch([
      ("dup", @graph.Node::constant(1.0)),
      ("dup", @graph.Node::output("dup")),
    ])
  catch {
    @graph.PatchError::DuplicateNodeId(value) => inspect(value, content="dup")
    _ => fail("expected duplicate node id error")
  } noraise {
    _ => fail("expected duplicate node id error")
  }
}

///|
test "an insert of an invalid name reports its edit's index" {
  let document = @graph.Patch([
    ("src", @graph.Node::constant(1.0)),
    ("out", @graph.Node::output("src")),
  ])
  let refused = try
    document.edit([
      Add("extra", @graph.Node::constant(0.5)),
      Add("", @graph.Node::constant(0.5)),
    ])
  catch {
    error => Some(error)
  } noraise {
    _ => None
  }
  @debug.assert_eq(
    refused,
    Some(@graph.PatchError::Topology(1, InvalidNodeId(""))),
  )
}

///|
test "an edit of an out-of-range parameter reports its edit's index" {
  let document = @graph.Patch([
    ("src", @graph.Node::constant(1.0)),
    ("out", @graph.Node::output("src")),
  ])
  let infinite = 1.0 / 0.0
  let gain = @graph.Node::gain("src", infinite)
  for
    name, edit in Iter2(
      [
        ("extra", @graph.PatchEdit::Add("extra", gain)),
        ("out", Replace("out", gain)),
      ].iter(),
    ) {
    let refused = try
      document.edit([Add("first", @graph.Node::constant(0.5)), edit])
    catch {
      error => Some(error)
    } noraise {
      _ => None
    }
    @debug.assert_eq(
      refused,
      Some(
        @graph.PatchError::Topology(1, InvalidParamValue(name, Gain, infinite)),
      ),
    )
  }
}

///|
test "a delay whose maximum delay exceeds a delay line's capacity at the rate fails to compile" {
  let context = DspContext(
    sample_rate=SampleRate(STANDARD_SAMPLE_RATE),
    block_size=SMALL_BLOCK_SIZE,
  )
  for max_delay in [1.0e300, 1.0e6, 16777217.0 / STANDARD_SAMPLE_RATE] {
    let document = @graph.Patch([
      ("src", @graph.Node::constant(1.0)),
      ("echo", @graph.Node::delay(input="src", max_delay~, delay=0.0)),
      ("out", @graph.Node::output("echo")),
    ])
    let template = unbound(document)
    let refused = try @graph.AudioPatch(template, context) catch {
      error => Some(error)
    } noraise {
      _ => None
    }
    @debug.assert_eq(
      refused,
      Some(
        @graph.PatchCompileError::InvalidParamValue(
          "echo",
          Delay,
          DelayTime,
          0.0,
        ),
      ),
    )
  }
  ignore(
    @graph.AudioPatch(
      unbound(
        @graph.Patch([
          ("src", @graph.Node::constant(1.0)),
          ("echo", @graph.Node::delay(input="src", max_delay=1.0, delay=0.0)),
          ("out", @graph.Node::output("echo")),
        ]),
      ),
      context,
    ),
  )
}
