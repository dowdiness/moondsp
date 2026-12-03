///|
/// The builder's nodes in build order, without their generated names.
fn builder_nodes(builder : @graph.GraphBuilder) -> Array[@graph.DspNode] raise {
  builder.document().entries().map(entry => entry.1)
}

///|
test "GraphBuilder: constant produces one node" {
  let c : @graph.GraphBuilder = ArithSym::constant(440.0)
  @debug.assert_eq(c.document().length(), 1)
}

///|
test "GraphBuilder: mul merges two constants" {
  let a : @graph.GraphBuilder = ArithSym::constant(3.0)
  let b : @graph.GraphBuilder = ArithSym::constant(4.0)
  let product : @graph.GraphBuilder = ArithSym::mul(a, b)
  let nodes = builder_nodes(product)
  @debug.assert_eq(nodes.length(), 3) // const(3), const(4), mul
  assert_true(nodes[0] == @graph.DspNode::constant(3.0))
  assert_true(nodes[1] == @graph.DspNode::constant(4.0))
  assert_true(nodes[2] == @graph.DspNode::mul("n0", "n1"))
}

///|
test "GraphBuilder: mix merges two constants" {
  let a : @graph.GraphBuilder = ArithSym::constant(3.0)
  let b : @graph.GraphBuilder = ArithSym::constant(4.0)
  let result : @graph.GraphBuilder = ArithSym::mix(a, b)
  let nodes = builder_nodes(result)
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2] == @graph.DspNode::mix("n0", "n1"))
}

///|
test "GraphBuilder: unary chain shares array" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let g : @graph.GraphBuilder = DspSym::gain(c, 0.5)
  let o : @graph.GraphBuilder = DspSym::output(g)
  @debug.assert_eq(o.document().length(), 3) // const, gain, output
}

///|
test "GraphBuilder: oscillator with frequency input" {
  let freq : @graph.GraphBuilder = ArithSym::constant(440.0)
  let osc : @graph.GraphBuilder = DspSym::oscillator(freq, Waveform::Sine)
  let nodes = builder_nodes(osc)
  @debug.assert_eq(nodes.length(), 2) // const, oscillator
  assert_true(nodes[1] == @graph.DspNode::oscillator_from("n0", Waveform::Sine))
}

///|
test "GraphBuilder: noise source" {
  let n : @graph.GraphBuilder = DspSym::noise(42U)
  let nodes = builder_nodes(n)
  @debug.assert_eq(nodes.length(), 1)
  assert_true(nodes[0] == @graph.DspNode::noise(42U))
}

///|
test "GraphBuilder: adsr source" {
  let e : @graph.GraphBuilder = DspSym::adsr(0.01, 0.05, 0.7, 0.2)
  let nodes = builder_nodes(e)
  @debug.assert_eq(nodes.length(), 1)
  assert_true(
    nodes[0] ==
    @graph.DspNode::adsr(attack=0.01, decay=0.05, sustain=0.7, release=0.2),
  )
}

///|
test "GraphBuilder: clip" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let clipped : @graph.GraphBuilder = ArithSym::clip(c, 0.5)
  let nodes = builder_nodes(clipped)
  @debug.assert_eq(nodes.length(), 2)
  assert_true(nodes[1] == @graph.DspNode::clip("n0", 0.5))
}

///|
test "GraphBuilder: biquad filter" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let filtered : @graph.GraphBuilder = FilterSym::biquad(
    c,
    BiquadMode::LowPass,
    1000.0,
    0.707,
  )
  let nodes = builder_nodes(filtered)
  @debug.assert_eq(nodes.length(), 2)
  assert_true(
    nodes[1] ==
    @graph.DspNode::biquad(
      input="n0",
      mode=BiquadMode::LowPass,
      cutoff_hz=1000.0,
      q=0.707,
    ),
  )
}

///|
test "GraphBuilder: delay" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let delayed : @graph.GraphBuilder = DelaySym::delay(c, 1.0, 0.5, 0.5)
  let nodes = builder_nodes(delayed)
  @debug.assert_eq(nodes.length(), 2)
  assert_true(
    nodes[1] ==
    @graph.DspNode::delay(input="n0", max_delay=1.0, delay=0.5, feedback=0.5),
  )
}

///|
test "GraphBuilder: pan" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let panned : @graph.GraphBuilder = StereoSym::pan(c, 0.3)
  let nodes = builder_nodes(panned)
  @debug.assert_eq(nodes.length(), 2)
  assert_true(nodes[1] == @graph.DspNode::pan("n0", 0.3))
}

///|
test "GraphBuilder: gain on a stereo signal" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, 0.0)
  let sg : @graph.GraphBuilder = DspSym::gain(p, 0.8)
  let nodes = builder_nodes(sg)
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2] == @graph.DspNode::gain("n1", 0.8))
}

///|
test "GraphBuilder: clip on a stereo signal" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, 0.0)
  let sc : @graph.GraphBuilder = ArithSym::clip(p, 0.5)
  let nodes = builder_nodes(sc)
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2] == @graph.DspNode::clip("n1", 0.5))
}

///|
test "GraphBuilder: biquad on a stereo signal" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, 0.0)
  let sb : @graph.GraphBuilder = FilterSym::biquad(
    p,
    BiquadMode::HighPass,
    500.0,
    1.0,
  )
  let nodes = builder_nodes(sb)
  @debug.assert_eq(nodes.length(), 3)
  assert_true(
    nodes[2] ==
    @graph.DspNode::biquad(
      input="n1",
      mode=BiquadMode::HighPass,
      cutoff_hz=500.0,
      q=1.0,
    ),
  )
}

///|
test "GraphBuilder: delay on a stereo signal" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, 0.0)
  let sd : @graph.GraphBuilder = DelaySym::delay(p, 1.0, 0.25, 0.3)
  let nodes = builder_nodes(sd)
  @debug.assert_eq(nodes.length(), 3)
  assert_true(
    nodes[2] ==
    @graph.DspNode::delay(input="n1", max_delay=1.0, delay=0.25, feedback=0.3),
  )
}

///|
test "GraphBuilder: stereo_mixdown unary" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, -1.0)
  let mixed : @graph.GraphBuilder = StereoSym::stereo_mixdown(p)
  let nodes = builder_nodes(mixed)
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2] == @graph.DspNode::stereo_mixdown("n1"))
}

///|
test "GraphBuilder: output of a stereo signal is unary" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, -1.0)
  let out : @graph.GraphBuilder = DspSym::output(p)
  let nodes = builder_nodes(out)
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2] == @graph.DspNode::output("n1"))
}

///|
test "GraphBuilder: remap preserves correct names during merge" {
  // Build a chain: const -> gain -> clip
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let g : @graph.GraphBuilder = DspSym::gain(c, 0.5)
  let clipped : @graph.GraphBuilder = ArithSym::clip(g, 0.8)
  // Build another chain
  let c2 : @graph.GraphBuilder = ArithSym::constant(2.0)
  let g2 : @graph.GraphBuilder = DspSym::gain(c2, 0.3)
  // Multiply them: appends c2, g2 after c, g, clip and renames them n3, n4
  let result : @graph.GraphBuilder = ArithSym::mul(clipped, g2)
  let nodes = builder_nodes(result)
  // Names: n0 const(1), n1 gain, n2 clip, n3 const(2), n4 gain, n5 mul(n2, n4)
  @debug.assert_eq(nodes.length(), 6)
  assert_true(nodes[3] == @graph.DspNode::constant(2.0))
  assert_true(nodes[4] == @graph.DspNode::gain("n3", 0.3))
  assert_true(nodes[5] == @graph.DspNode::mul("n2", "n4"))
}

///|
test "GraphBuilder: same-array binary op does not duplicate" {
  // When both operands share the same array (from same source chain),
  // no duplication should occur
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let g : @graph.GraphBuilder = DspSym::gain(c, 0.5)
  // g shares the same array as c
  // mul(c, g) should just append without merging
  let result : @graph.GraphBuilder = ArithSym::mul(c, g)
  let nodes = builder_nodes(result)
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2] == @graph.DspNode::mul("n0", "n1"))
}

///|
test "GraphBuilder: full mono pipeline" {
  // const -> osc -> gain -> biquad -> output
  let freq : @graph.GraphBuilder = ArithSym::constant(440.0)
  let osc : @graph.GraphBuilder = DspSym::oscillator(freq, Waveform::Saw)
  let gained : @graph.GraphBuilder = DspSym::gain(osc, 0.7)
  let filtered : @graph.GraphBuilder = FilterSym::biquad(
    gained,
    BiquadMode::LowPass,
    2000.0,
    0.707,
  )
  let out : @graph.GraphBuilder = DspSym::output(filtered)
  let nodes = builder_nodes(out)
  @debug.assert_eq(nodes.length(), 5) // const, osc, gain, biquad, output
  assert_true(nodes[0].kind() is @graph.DspNodeKind::Constant)
  assert_true(nodes[1].kind() is @graph.DspNodeKind::Oscillator)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::Gain)
  assert_true(nodes[3].kind() is @graph.DspNodeKind::Biquad)
  assert_true(nodes[4].kind() is @graph.DspNodeKind::Output)
}

///|
test "GraphBuilder: adsr * osc pipeline" {
  let env : @graph.GraphBuilder = DspSym::adsr(0.01, 0.05, 0.7, 0.2)
  let freq : @graph.GraphBuilder = ArithSym::constant(440.0)
  let osc : @graph.GraphBuilder = DspSym::oscillator(freq, Waveform::Sine)
  let modulated : @graph.GraphBuilder = ArithSym::mul(env, osc)
  let out : @graph.GraphBuilder = DspSym::output(modulated)
  let nodes = builder_nodes(out)
  // Names: n0 adsr, n1 const(440), n2 osc(n1), n3 mul(n0, n2), n4 output(n3)
  @debug.assert_eq(nodes.length(), 5)
  assert_true(nodes[0].kind() is @graph.DspNodeKind::Adsr)
  assert_true(nodes[1].kind() is @graph.DspNodeKind::Constant)
  assert_true(nodes[2] == @graph.DspNode::oscillator_from("n1", Waveform::Sine))
  assert_true(nodes[3] == @graph.DspNode::mul("n0", "n2"))
  assert_true(nodes[4] == @graph.DspNode::output("n3"))
}

///|
/// B8: GraphBuilder::analyze produces a AnalyzedGraph semantically
/// equivalent to AnalyzedGraph::analyze(builder.document()). Verified
/// via downstream Dsp output equivalence.
test "B8: GraphBuilder::analyze ≡ AnalyzedGraph::analyze(builder.document())" {
  let freq : @graph.GraphBuilder = ArithSym::constant(440.0)
  let osc : @graph.GraphBuilder = DspSym::oscillator(freq, Waveform::Sine)
  let builder : @graph.GraphBuilder = DspSym::output(osc)
  let template_a = builder.analyze()
  let template_b = @graph.AnalyzedGraph::analyze(builder.document())
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let compiled_a = @graph.Dsp::compile(unbound(template_a), ctx).unwrap()
  let compiled_b = @graph.Dsp::compile(unbound(template_b), ctx).unwrap()
  let buf_a = @dsp.AudioBuffer::filled(128)
  let buf_b = @dsp.AudioBuffer::filled(128)
  compiled_a.process(ctx, buf_a)
  compiled_b.process(ctx, buf_b)
  for i in 0..<128 {
    @debug.assert_eq(buf_a.get(i), buf_b.get(i))
  }
}
