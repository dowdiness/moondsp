///|
test "GraphBuilder: constant produces one node" {
  let c : @graph.GraphBuilder = ArithSym::constant(440.0)
  @debug.assert_eq(c.nodes().length(), 1)
}

///|
test "GraphBuilder: mul merges two constants" {
  let a : @graph.GraphBuilder = ArithSym::constant(3.0)
  let b : @graph.GraphBuilder = ArithSym::constant(4.0)
  let product : @graph.GraphBuilder = ArithSym::mul(a, b)
  let nodes = product.nodes()
  @debug.assert_eq(nodes.length(), 3) // const(3), const(4), mul(0,1)
  assert_true(nodes[0].kind() is @graph.DspNodeKind::Constant)
  @debug.assert_eq(nodes[0].value0(), 3.0)
  assert_true(nodes[1].kind() is @graph.DspNodeKind::Constant)
  @debug.assert_eq(nodes[1].value0(), 4.0)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::Mul)
  @debug.assert_eq(nodes[2].input0(), 0)
  @debug.assert_eq(nodes[2].input1(), 1)
}

///|
test "GraphBuilder: mix merges two constants" {
  let a : @graph.GraphBuilder = ArithSym::constant(3.0)
  let b : @graph.GraphBuilder = ArithSym::constant(4.0)
  let result : @graph.GraphBuilder = ArithSym::mix(a, b)
  let nodes = result.nodes()
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::Mix)
  @debug.assert_eq(nodes[2].input0(), 0)
  @debug.assert_eq(nodes[2].input1(), 1)
}

///|
test "GraphBuilder: unary chain shares array" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let g : @graph.GraphBuilder = DspSym::gain(c, 0.5)
  let o : @graph.GraphBuilder = DspSym::output(g)
  @debug.assert_eq(o.nodes().length(), 3) // const, gain, output
}

///|
test "GraphBuilder: oscillator with frequency input" {
  let freq : @graph.GraphBuilder = ArithSym::constant(440.0)
  let osc : @graph.GraphBuilder = DspSym::oscillator(freq, Waveform::Sine)
  let nodes = osc.nodes()
  @debug.assert_eq(nodes.length(), 2) // const, oscillator
  assert_true(nodes[1].kind() is @graph.DspNodeKind::Oscillator)
  @debug.assert_eq(nodes[1].input0(), 0)
  assert_true(nodes[1].waveform() is Waveform::Sine)
}

///|
test "GraphBuilder: noise source" {
  let n : @graph.GraphBuilder = DspSym::noise(42U)
  let nodes = n.nodes()
  @debug.assert_eq(nodes.length(), 1)
  assert_true(nodes[0].kind() is @graph.DspNodeKind::Noise)
  @debug.assert_eq(nodes[0].seed(), 42U)
}

///|
test "GraphBuilder: adsr source" {
  let e : @graph.GraphBuilder = DspSym::adsr(10.0, 50.0, 0.7, 200.0)
  let nodes = e.nodes()
  @debug.assert_eq(nodes.length(), 1)
  assert_true(nodes[0].kind() is @graph.DspNodeKind::Adsr)
  @debug.assert_eq(nodes[0].value0(), 10.0)
  @debug.assert_eq(nodes[0].value1(), 50.0)
  @debug.assert_eq(nodes[0].value2(), 0.7)
  @debug.assert_eq(nodes[0].value3(), 200.0)
}

///|
test "GraphBuilder: clip" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let clipped : @graph.GraphBuilder = ArithSym::clip(c, 0.5)
  let nodes = clipped.nodes()
  @debug.assert_eq(nodes.length(), 2)
  assert_true(nodes[1].kind() is @graph.DspNodeKind::Clip)
  @debug.assert_eq(nodes[1].input0(), 0)
  @debug.assert_eq(nodes[1].value0(), 0.5)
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
  let nodes = filtered.nodes()
  @debug.assert_eq(nodes.length(), 2)
  assert_true(nodes[1].kind() is @graph.DspNodeKind::Biquad)
  @debug.assert_eq(nodes[1].input0(), 0)
  @debug.assert_eq(nodes[1].value0(), 1000.0)
  @debug.assert_eq(nodes[1].value1(), 0.707)
  assert_true(nodes[1].filter_mode() is BiquadMode::LowPass)
}

///|
test "GraphBuilder: delay" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let delayed : @graph.GraphBuilder = DelaySym::delay(c, 48000, 24000, 0.5)
  let nodes = delayed.nodes()
  @debug.assert_eq(nodes.length(), 2)
  assert_true(nodes[1].kind() is @graph.DspNodeKind::Delay)
  @debug.assert_eq(nodes[1].input0(), 0)
  @debug.assert_eq(nodes[1].delay_max_samples(), 48000)
  @debug.assert_eq(nodes[1].delay_samples(), 24000)
  @debug.assert_eq(nodes[1].value0(), 0.5)
}

///|
test "GraphBuilder: pan" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let panned : @graph.GraphBuilder = StereoSym::pan(c, 0.3)
  let nodes = panned.nodes()
  @debug.assert_eq(nodes.length(), 2)
  assert_true(nodes[1].kind() is @graph.DspNodeKind::Pan)
  @debug.assert_eq(nodes[1].input0(), 0)
  @debug.assert_eq(nodes[1].value0(), 0.3)
}

///|
test "GraphBuilder: stereo_gain" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, 0.0)
  let sg : @graph.GraphBuilder = StereoSym::stereo_gain(p, 0.8)
  let nodes = sg.nodes()
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::StereoGain)
  @debug.assert_eq(nodes[2].input0(), 1)
  @debug.assert_eq(nodes[2].value0(), 0.8)
}

///|
test "GraphBuilder: stereo_clip" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, 0.0)
  let sc : @graph.GraphBuilder = StereoSym::stereo_clip(p, 0.5)
  let nodes = sc.nodes()
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::StereoClip)
  @debug.assert_eq(nodes[2].input0(), 1)
  @debug.assert_eq(nodes[2].value0(), 0.5)
}

///|
test "GraphBuilder: stereo_biquad" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, 0.0)
  let sb : @graph.GraphBuilder = StereoFilterSym::stereo_biquad(
    p,
    BiquadMode::HighPass,
    500.0,
    1.0,
  )
  let nodes = sb.nodes()
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::StereoBiquad)
  @debug.assert_eq(nodes[2].input0(), 1)
  @debug.assert_eq(nodes[2].value0(), 500.0)
  @debug.assert_eq(nodes[2].value1(), 1.0)
  assert_true(nodes[2].filter_mode() is BiquadMode::HighPass)
}

///|
test "GraphBuilder: stereo_delay" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, 0.0)
  let sd : @graph.GraphBuilder = StereoDelaySym::stereo_delay(
    p, 48000, 12000, 0.3,
  )
  let nodes = sd.nodes()
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::StereoDelay)
  @debug.assert_eq(nodes[2].input0(), 1)
  @debug.assert_eq(nodes[2].delay_max_samples(), 48000)
  @debug.assert_eq(nodes[2].delay_samples(), 12000)
  @debug.assert_eq(nodes[2].value0(), 0.3)
}

///|
test "GraphBuilder: stereo_mixdown unary" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, -1.0)
  let mixed : @graph.GraphBuilder = StereoSym::stereo_mixdown(p)
  let nodes = mixed.nodes()
  // const(1.0)=0, pan(0)=1, stereo_mixdown(1)=2
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::StereoMixDown)
  @debug.assert_eq(nodes[2].input0(), 1)
  @debug.assert_eq(nodes[2].input1(), -1)
}

///|
test "GraphBuilder: stereo_output unary" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let p : @graph.GraphBuilder = StereoSym::pan(c, -1.0)
  let out : @graph.GraphBuilder = StereoSym::stereo_output(p)
  let nodes = out.nodes()
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::StereoOutput)
  @debug.assert_eq(nodes[2].input0(), 1)
  @debug.assert_eq(nodes[2].input1(), -1)
}

///|
test "GraphBuilder: remap preserves correct indices during merge" {
  // Build a chain: const -> gain -> clip
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let g : @graph.GraphBuilder = DspSym::gain(c, 0.5)
  let clipped : @graph.GraphBuilder = ArithSym::clip(g, 0.8)
  // Build another chain
  let c2 : @graph.GraphBuilder = ArithSym::constant(2.0)
  let g2 : @graph.GraphBuilder = DspSym::gain(c2, 0.3)
  // Multiply them: merges c2,g2 into c,g,clip array with offset 3
  let result : @graph.GraphBuilder = ArithSym::mul(clipped, g2)
  let nodes = result.nodes()
  // Original: const(1)=0, gain(0)=1, clip(1)=2
  // Merged:   const(2)=3, gain(3)=4
  // Mul(2,4)=5
  @debug.assert_eq(nodes.length(), 6)
  assert_true(nodes[3].kind() is @graph.DspNodeKind::Constant)
  @debug.assert_eq(nodes[3].value0(), 2.0)
  assert_true(nodes[4].kind() is @graph.DspNodeKind::Gain)
  @debug.assert_eq(nodes[4].input0(), 3) // remapped from 0 to 0+3=3
  assert_true(nodes[5].kind() is @graph.DspNodeKind::Mul)
  @debug.assert_eq(nodes[5].input0(), 2)
  @debug.assert_eq(nodes[5].input1(), 4)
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
  let nodes = result.nodes()
  // const=0, gain(0)=1, mul(0,1)=2
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::Mul)
  @debug.assert_eq(nodes[2].input0(), 0)
  @debug.assert_eq(nodes[2].input1(), 1)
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
  let nodes = out.nodes()
  @debug.assert_eq(nodes.length(), 5) // const, osc, gain, biquad, output
  assert_true(nodes[0].kind() is @graph.DspNodeKind::Constant)
  assert_true(nodes[1].kind() is @graph.DspNodeKind::Oscillator)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::Gain)
  assert_true(nodes[3].kind() is @graph.DspNodeKind::Biquad)
  assert_true(nodes[4].kind() is @graph.DspNodeKind::Output)
}

///|
test "GraphBuilder: adsr * osc pipeline" {
  let env : @graph.GraphBuilder = DspSym::adsr(10.0, 50.0, 0.7, 200.0)
  let freq : @graph.GraphBuilder = ArithSym::constant(440.0)
  let osc : @graph.GraphBuilder = DspSym::oscillator(freq, Waveform::Sine)
  let modulated : @graph.GraphBuilder = ArithSym::mul(env, osc)
  let out : @graph.GraphBuilder = DspSym::output(modulated)
  let nodes = out.nodes()
  // adsr=0 | const(440)=0, osc(0)=1 -> merged at offset 1
  // result: adsr=0, const(440)=1, osc(1)=2, mul(0,2)=3, output(3)=4
  @debug.assert_eq(nodes.length(), 5)
  assert_true(nodes[0].kind() is @graph.DspNodeKind::Adsr)
  assert_true(nodes[1].kind() is @graph.DspNodeKind::Constant)
  assert_true(nodes[2].kind() is @graph.DspNodeKind::Oscillator)
  @debug.assert_eq(nodes[2].input0(), 1) // remapped: was 0, offset 1, so 1
  assert_true(nodes[3].kind() is @graph.DspNodeKind::Mul)
  @debug.assert_eq(nodes[3].input0(), 0)
  @debug.assert_eq(nodes[3].input1(), 2)
  assert_true(nodes[4].kind() is @graph.DspNodeKind::Output)
  @debug.assert_eq(nodes[4].input0(), 3)
}

///|
/// B8: GraphBuilder::analyze produces a AnalyzedGraph semantically
/// equivalent to AnalyzedGraph::analyze(builder.nodes()). Verified
/// via downstream Dsp output equivalence.
test "B8: GraphBuilder::analyze ≡ AnalyzedGraph::analyze(builder.nodes())" {
  let freq : @graph.GraphBuilder = ArithSym::constant(440.0)
  let osc : @graph.GraphBuilder = DspSym::oscillator(freq, Waveform::Sine)
  let builder : @graph.GraphBuilder = DspSym::output(osc)
  let template_a = builder.analyze()
  let template_b = @graph.AnalyzedGraph::analyze(builder.nodes())
  let ctx = @dsp.DspContext(
    sample_rate=@dsp.SampleRate(48000.0),
    block_size=128,
  )
  let compiled_a = @graph.Dsp::compile(template_a, ctx).unwrap()
  let compiled_b = @graph.Dsp::compile(template_b, ctx).unwrap()
  let buf_a = @dsp.AudioBuffer::filled(128)
  let buf_b = @dsp.AudioBuffer::filled(128)
  compiled_a.process(ctx, buf_a)
  compiled_b.process(ctx, buf_b)
  for i in 0..<128 {
    @debug.assert_eq(buf_a.get(i), buf_b.get(i))
  }
}
