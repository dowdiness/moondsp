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
test "GraphBuilder: unary chain" {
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
test "GraphBuilder: a binary op names its left operand's nodes first" {
  // Build a chain: const -> gain -> clip
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let g : @graph.GraphBuilder = DspSym::gain(c, 0.5)
  let clipped : @graph.GraphBuilder = ArithSym::clip(g, 0.8)
  // Build another chain
  let c2 : @graph.GraphBuilder = ArithSym::constant(2.0)
  let g2 : @graph.GraphBuilder = DspSym::gain(c2, 0.3)
  // Multiply them: c2, g2 come after c, g, clip as n3, n4
  let result : @graph.GraphBuilder = ArithSym::mul(clipped, g2)
  let nodes = builder_nodes(result)
  // Names: n0 const(1), n1 gain, n2 clip, n3 const(2), n4 gain, n5 mul(n2, n4)
  @debug.assert_eq(nodes.length(), 6)
  assert_true(nodes[3] == @graph.DspNode::constant(2.0))
  assert_true(nodes[4] == @graph.DspNode::gain("n3", 0.3))
  assert_true(nodes[5] == @graph.DspNode::mul("n2", "n4"))
}

///|
test "GraphBuilder: a sub-builder read twice is one node" {
  let c : @graph.GraphBuilder = ArithSym::constant(1.0)
  let g : @graph.GraphBuilder = DspSym::gain(c, 0.5)
  let result : @graph.GraphBuilder = ArithSym::mul(c, g)
  let nodes = builder_nodes(result)
  @debug.assert_eq(nodes.length(), 3)
  assert_true(nodes[2] == @graph.DspNode::mul("n0", "n1"))
}

///|
test "GraphBuilder: equal but separately built sub-builders are two nodes" {
  let a : @graph.GraphBuilder = ArithSym::constant(1.0)
  let b : @graph.GraphBuilder = ArithSym::constant(1.0)
  let nodes = builder_nodes(ArithSym::mul(a, b))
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
  let compiled_a = @graph.AudioPatch::compile(unbound(template_a), ctx)
  let compiled_b = @graph.AudioPatch::compile(unbound(template_b), ctx)
  compiled_a.process(ctx)
  compiled_b.process(ctx)
  for i in 0..<128 {
    @debug.assert_eq(compiled_a.left().get(i), compiled_b.left().get(i))
  }
}

///|
/// A builder made from earlier ones: the pool positions it reads and its
/// node reading their names.
priv struct BuiltNode {
  builder : @graph.GraphBuilder
  inputs : Array[Int32]
  node : (Array[String]) -> @graph.DspNode
}

///|
/// A source, from a few values so that equal sources recur.
fn built_source(gen : ChannelsGen) -> BuiltNode {
  match gen.next(3) {
    0 => {
      let value = [1.0, 2.0][gen.next(2)]
      {
        builder: @graph.GraphBuilder::constant(value),
        inputs: [],
        node: _ => @graph.DspNode::constant(value),
      }
    }
    1 =>
      {
        builder: @graph.GraphBuilder::noise(7U),
        inputs: [],
        node: _ => @graph.DspNode::noise(7U),
      }
    _ =>
      {
        builder: @graph.GraphBuilder::adsr(0.01, 0.05, 0.7, 0.2),
        inputs: [],
        node: _ => {
          @graph.DspNode::adsr(
            attack=0.01,
            decay=0.05,
            sustain=0.7,
            release=0.2,
          )
        },
      }
  }
}

///|
/// An operation on pool builders `left` and `right`, possibly the same one.
fn built_operation(
  gen : ChannelsGen,
  pool : Array[BuiltNode],
  left : Int32,
  right : Int32,
) -> BuiltNode {
  let a = pool[left].builder
  match gen.next(10) {
    0 =>
      {
        builder: @graph.GraphBuilder::mul(a, pool[right].builder),
        inputs: [left, right],
        node: names => @graph.DspNode::mul(names[0], names[1]),
      }
    1 =>
      {
        builder: @graph.GraphBuilder::mix(a, pool[right].builder),
        inputs: [left, right],
        node: names => @graph.DspNode::mix(names[0], names[1]),
      }
    2 =>
      {
        builder: a.clip(0.5),
        inputs: [left],
        node: names => @graph.DspNode::clip(names[0], 0.5),
      }
    3 =>
      {
        builder: a.gain(0.5),
        inputs: [left],
        node: names => @graph.DspNode::gain(names[0], 0.5),
      }
    4 =>
      {
        builder: a.oscillator(Waveform::Sine),
        inputs: [left],
        node: names => @graph.DspNode::oscillator_from(names[0], Waveform::Sine),
      }
    5 =>
      {
        builder: a.biquad(BiquadMode::LowPass, 1000.0, 0.707),
        inputs: [left],
        node: names => {
          @graph.DspNode::biquad(
            input=names[0],
            mode=BiquadMode::LowPass,
            cutoff_hz=1000.0,
            q=0.707,
          )
        },
      }
    6 =>
      {
        builder: a.delay(1.0, 0.5, 0.5),
        inputs: [left],
        node: names => {
          @graph.DspNode::delay(
            input=names[0],
            max_delay=1.0,
            delay=0.5,
            feedback=0.5,
          )
        },
      }
    7 =>
      {
        builder: a.pan(0.3),
        inputs: [left],
        node: names => @graph.DspNode::pan(names[0], 0.3),
      }
    8 =>
      {
        builder: a.stereo_mixdown(),
        inputs: [left],
        node: names => @graph.DspNode::stereo_mixdown(names[0]),
      }
    _ =>
      {
        builder: a.output(),
        inputs: [left],
        node: names => @graph.DspNode::output(names[0]),
      }
  }
}

///|
/// Append `count` builders to `pool`, each a source or an operation on
/// earlier ones.
fn grow_built(
  gen : ChannelsGen,
  pool : Array[BuiltNode],
  count : Int32,
) -> Unit {
  for _ in 0..<count {
    let built = if pool.is_empty() || gen.next(4) == 0 {
      built_source(gen)
    } else {
      built_operation(
        gen,
        pool,
        gen.next(pool.length()),
        gen.next(pool.length()),
      )
    }
    pool.push(built)
  }
}

///|
/// The document of pool builder `root`: each builder it reaches once, after
/// its inputs, in a depth-first walk reading inputs in order, named `n0`,
/// `n1`, ... in that order.
fn built_entries(
  pool : Array[BuiltNode],
  root : Int32,
) -> Array[(String, @graph.DspNode)] {
  let names : Array[String?] = pool.map(_ => None)
  let entries = []
  fn visit(index : Int32) -> String {
    match names[index] {
      Some(name) => name
      None => {
        let inputs = pool[index].inputs.map(visit)
        let name = "n\{entries.length()}"
        names[index] = Some(name)
        entries.push((name, (pool[index].node)(inputs)))
        name
      }
    }
  }
  ignore(visit(root))
  entries
}

///|
fn builder_document_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let pool = []
  grow_built(gen, pool, 1 + gen.next(16))
  for index, built in pool {
    guard built.builder.document().entries() == built_entries(pool, index) else {
      return false
    }
  }
  true
}

///|
test "prop: a builder's document holds each distinct sub-builder once, after its inputs" {
  @qc.quick_check_fn(
    seed => builder_document_holds(seed) catch { _ => false },
    max_success=500,
  )
}

///|
fn builder_reuse_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let pool = []
  grow_built(gen, pool, 1 + gen.next(8))
  let before = pool.map(built => built.builder.document().entries())
  grow_built(gen, pool, 1 + gen.next(8))
  for index, entries in before {
    guard pool[index].builder.document().entries() == entries else {
      return false
    }
  }
  true
}

///|
test "prop: a builder's document is unchanged after the builder is reused" {
  @qc.quick_check_fn(
    seed => builder_reuse_holds(seed) catch { _ => false },
    max_success=500,
  )
}

///|
fn replay_root_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let pool = []
  grow_built(gen, pool, 1 + gen.next(12))
  let entries = built_entries(pool, gen.next(pool.length()))
  let root = entries[entries.length() - 1].0
  let padded = entries.copy()
  padded.insert(
    gen.next(padded.length() + 1),
    ("spare", @graph.DspNode::noise(9U)),
  )
  padded.push(("dead", @graph.DspNode::constant(3.0)))
  let document = @graph.GraphDocument::of(padded)
  let replayed : @graph.GraphBuilder? = @graph.replay(document, root~)
  guard replayed is Some(builder) else { return false }
  let missing : @graph.GraphBuilder? = @graph.replay(document, root="missing")
  builder.document().entries() == entries && missing is None
}

///|
test "prop: replay rebuilds the named root, whatever entries follow it" {
  @qc.quick_check_fn(
    seed => replay_root_holds(seed) catch { _ => false },
    max_success=500,
  )
}

///|
test "replay gives None for an envelope gain, which the tagless API does not express" {
  let document = @graph.GraphDocument::of([
    ("tone", @graph.DspNode::oscillator(Sine, 220.0)),
    (
      "env",
      @graph.DspNode::adsr(attack=0.01, decay=0.1, sustain=0.5, release=0.2),
    ),
    (
      "shaped",
      @graph.DspNode::envelope_gain(input="tone", envelope="env", amount=0.5),
    ),
    ("out", @graph.DspNode::output("shaped")),
  ])
  let shaped : @graph.GraphBuilder? = @graph.replay(document, root="shaped")
  let out : @graph.GraphBuilder? = @graph.replay(document, root="out")
  assert_true(shaped is None)
  assert_true(out is None)
}
