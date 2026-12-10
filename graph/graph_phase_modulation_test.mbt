///|
const PM_CAPACITY : Int32 = 64

///|
fn pm_rate() -> @dsp.SampleRate raise {
  SampleRate(STANDARD_SAMPLE_RATE)
}

///|
fn pm_step(freq_hz : Double) -> @dsp.PhaseStep raise {
  @dsp.PhaseStep(Float::from_double(freq_hz).to_double(), pm_rate())
}

///|
fn pm_dsp(document : @graph.Patch[Unit]) -> @graph.AudioPatch[Ctl] raise {
  @graph.AudioPatch(
    controlled(document),
    DspContext(sample_rate=pm_rate(), block_size=PM_CAPACITY),
  )
}

///|
/// Blocks of `sizes` from `dsp`, one after another, or `None` when one
/// needed sanitizing.
fn pm_play(
  dsp : @graph.AudioPatch[Ctl],
  sizes : Array[Int32],
) -> Array[Double]? raise {
  let samples = []
  for size in sizes {
    dsp.process(DspContext(sample_rate=pm_rate(), block_size=size))
    guard dsp.last_sanitized_count() == 0 else { return None }
    for i in 0..<size {
      samples.push(dsp.left().get(i).to_double())
    }
  }
  Some(samples)
}

///|
fn pm_blocks(gen : ChannelsGen) -> Array[Int32] {
  Array::makei(1 + gen.next(6), _ => 1 + gen.next(PM_CAPACITY))
}

///|
fn pm_waveform(gen : ChannelsGen) -> @dsp.Waveform {
  let waveforms : Array[@dsp.Waveform] = [Sine, Saw, Square, Triangle]
  waveforms[gen.next(4)]
}

///|
fn pm_total(sizes : Array[Int32]) -> Int32 {
  sizes.fold(init=0, (sum, size) => sum + size)
}

///|
/// An operator reading its phase offset from `depth` times operator
/// `source`, any of them, itself included, when it has one.
priv struct PmOperator {
  freq_hz : Double
  waveform : @dsp.Waveform
  source : Int32?
  depth : Double
}

///|
fn pm_operators(gen : ChannelsGen) -> Array[PmOperator] {
  let count = 1 + gen.next(4)
  Array::makei(count, _ => {
    freq_hz: gen.between(-30000.0, 30000.0),
    waveform: pm_waveform(gen),
    source: if gen.next(4) == 0 {
      None
    } else {
      Some(gen.next(count))
    },
    depth: gen.between(-4.0, 4.0),
  })
}

///|
/// A node of an operator network, reading other nodes by position.
priv enum PmNode {
  Hz(Double)
  Op(@dsp.Waveform, Int32, Int32?)
  Depth(Int32, Double)
  Sum(Int32, Int32)
  Out(Int32)
}

///|
fn PmNode::inputs(self : PmNode) -> Array[Int32] {
  match self {
    Hz(_) => []
    Op(_, hz, None) => [hz]
    Op(_, hz, Some(phase)) => [hz, phase]
    Depth(input, _) | Out(input) => [input]
    Sum(left, right) => [left, right]
  }
}

///|
/// The operators summed in order: operator `k` is node `4k + 1`, its
/// frequency `4k`, the gain on its source `4k + 2` and the running sum
/// `4k + 3`. Operator `k` reads its phase from the gain of operator
/// `phase(k)`.
fn pm_nodes(
  ops : Array[PmOperator],
  phase~ : (Int32) -> Int32 = k => k,
) -> Array[PmNode] {
  let nodes = []
  for k, op in ops {
    nodes.push(PmNode::Hz(op.freq_hz))
    nodes.push(Op(op.waveform, 4 * k, op.source.map(_ => 4 * phase(k) + 2)))
    nodes.push(Depth(4 * op.source.unwrap_or(k) + 1, op.depth))
    nodes.push(if k == 0 { Depth(1, 1.0) } else { Sum(4 * k - 1, 4 * k + 1) })
  }
  nodes.push(Out(4 * ops.length() - 1))
  nodes
}

///|
fn pm_document(nodes : Array[PmNode]) -> @graph.Patch[Unit] raise {
  let name = (i : Int32) => "n\{i}"
  @graph.Patch(
    nodes.mapi((i, node) => {
      let built = match node {
        Hz(hz) => @graph.Node::constant(hz)
        Op(waveform, hz, phase) =>
          @graph.Node::oscillator_from(
            name(hz),
            waveform,
            phase?=phase.map(name),
          )
        Depth(input, amount) => @graph.Node::gain(name(input), amount)
        Sum(left, right) => @graph.Node::mix(name(left), name(right))
        Out(input) => @graph.Node::output(name(input))
      }
      (name(i), built)
    }),
  )
}

///|
/// The network's samples from `@dsp.Oscillator`s ticked directly, as the
/// graph's feedback semantics define them: a depth-first walk from the
/// output, each node's inputs in order, runs every node after its inputs,
/// and an input that closes a cycle reads its source's previous sample,
/// zero at first.
fn pm_direct(nodes : Array[PmNode], count : Int32) -> Array[Double] raise {
  let marks = nodes.map(_ => 0)
  let order : Array[Int32] = []
  let closing = nodes.map(_ => [false, false])
  fn visit(index : Int32) -> Unit {
    marks[index] = 1
    for slot, input in nodes[index].inputs() {
      match marks[input] {
        0 => visit(input)
        1 => closing[index][slot] = true
        _ => ()
      }
    }
    marks[index] = 2
    order.push(index)
  }
  visit(nodes.length() - 1)
  let oscillators = nodes.map(_ => @dsp.Oscillator())
  let current = nodes.map(_ => 0.0F)
  let last = nodes.map(_ => 0.0F)
  Array::makei(count, _ => {
    for index in order {
      let read = slot => {
        let input = nodes[index].inputs()[slot]
        if closing[index][slot] {
          last[input]
        } else {
          current[input]
        }
      }
      let value = match nodes[index] {
        Hz(hz) => Float::from_double(hz)
        Op(waveform, _, phase) =>
          oscillators[index].tick_waveform(
            waveform~,
            step=pm_step(read(0).to_double()),
            phase_offset_turns=if phase is Some(_) { read(1) } else { 0.0 },
          )
        Depth(_, amount) => read(0) * Float::from_double(amount)
        Sum(_) => read(0) + read(1)
        Out(_) => read(0)
      }
      current[index] = value
    }
    for index in order {
      last[index] = current[index]
    }
    current[nodes.length() - 1].to_double()
  })
}

///|
/// Any network of operators, each modulated by any of them, with arbitrary
/// frequencies, depths, waveforms and block splits, plays its direct
/// rendering exactly, from the start again after a reset; replay expresses
/// it only without phase inputs.
fn pm_network_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ops = pm_operators(gen)
  let nodes = pm_nodes(ops)
  let document = pm_document(nodes)
  let sizes = pm_blocks(gen)
  let wanted = pm_direct(nodes, pm_total(sizes))
  let dsp = pm_dsp(document)
  guard pm_play(dsp, sizes) == Some(wanted) else { return false }
  dsp.reset()
  let again = pm_blocks(gen)
  let count = pm_total(again).min(wanted.length())
  guard pm_play(dsp, again).map(samples => samples[:count].to_owned()) ==
    Some(wanted[:count].to_owned()) else {
    return false
  }
  let replayed : PmReplayCheck? = @graph.replay(
    document,
    root="n\{4 * ops.length()}",
  )
  (replayed is Some(_)) == ops.all(op => op.source is None)
}

///|
test "prop: a phase modulation network plays its direct oscillators" {
  @qc.quick_check_fn(
    seed => pm_network_holds(seed) catch { _ => false },
    max_success=500,
  )
}

///|
/// A carrier reading a constant phase offset of `turns`: zero plays the
/// carrier without a phase input exactly; any other offset reads every saw
/// sample that many turns ahead, however long it plays.
fn pm_offset_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let freq_hz = gen.between(-30000.0, 30000.0)
  let waveform = pm_waveform(gen)
  let turns = if gen.next(3) == 0 { 0.0 } else { gen.between(-8.0, 8.0) }
  let sizes = pm_blocks(gen)
  let carrier = (waveform : @dsp.Waveform, phase : String?) => {
    pm_play(
      pm_dsp(
        @graph.Patch([
          ("hz", @graph.Node::constant(freq_hz)),
          ("offset", @graph.Node::constant(turns)),
          ("car", @graph.Node::oscillator_from("hz", waveform, phase?)),
          ("out", @graph.Node::output("car")),
        ]),
      ),
      sizes,
    ).unwrap()
  }
  if turns == 0.0 {
    return carrier(waveform, Some("offset")) == carrier(waveform, None)
  }
  let plain = carrier(Saw, None)
  let ahead = carrier(Saw, Some("offset"))
  let wrap = (phase : Double) => {
    let remainder = phase - phase.floor()
    if remainder == 1.0 {
      0.0
    } else {
      remainder
    }
  }
  let offset = Float::from_double(turns).to_double()
  let step = pm_step(freq_hz).turns()
  let mut phase = 0.0
  for i, sample in plain {
    guard sample == Float::from_double(2.0 * phase - 1.0).to_double() &&
      ahead[i] ==
      Float::from_double(2.0 * wrap(phase + offset) - 1.0).to_double() else {
      return false
    }
    phase = wrap(phase + step)
  }
  true
}

///|
test "prop: a phase offset reads the oscillator that many turns ahead and never moves it" {
  @qc.quick_check_fn(
    seed => pm_offset_holds(seed) catch { _ => false },
    max_success=500,
  )
}

///|
/// A carrier whose offset, `a * 1e30 + b * 1e30`, overflows to an
/// infinity or NaN in some blocks plays 0.0 there and its direct samples
/// elsewhere, its phase moving all the while.
fn pm_invalid_offset_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let freq_hz = gen.between(-30000.0, 30000.0)
  let waveform = pm_waveform(gen)
  let dsp = pm_dsp(
    @graph.Patch([
      ("a", @graph.Node::constant(0.0)),
      ("b", @graph.Node::constant(0.0)),
      ("big_a", @graph.Node::gain("a", 1.0e30)),
      ("big_b", @graph.Node::gain("b", 1.0e30)),
      ("offset", @graph.Node::mix("big_a", "big_b")),
      ("hz", @graph.Node::constant(freq_hz)),
      ("car", @graph.Node::oscillator_from("hz", waveform, phase="offset")),
      ("out", @graph.Node::output("car")),
    ]),
  )
  let level = () => {
    [0.0, gen.between(-1.0e-30, 1.0e-30), 1.0e10, -1.0e10][gen.next(4)]
  }
  let reference = @dsp.Oscillator()
  for size in pm_blocks(gen) {
    let (a, b) = (level(), level())
    guard dsp.set(Ctl::Param("a", Value), a) is Applied &&
      dsp.set(Ctl::Param("b", Value), b) is Applied else {
      return false
    }
    let offset = Float::from_double(a) * 1.0e30F +
      Float::from_double(b) * 1.0e30F
    let wanted = Array::makei(size, _ => {
      let sample = reference.tick_waveform(
        waveform~,
        step=pm_step(freq_hz),
        phase_offset_turns=offset,
      )
      if offset.is_finite() {
        sample.to_double()
      } else {
        0.0
      }
    })
    guard pm_play(dsp, [size]) == Some(wanted) else { return false }
  }
  true
}

///|
test "prop: a non-finite phase offset silences its samples and the phase keeps moving" {
  @qc.quick_check_fn(
    seed => pm_invalid_offset_holds(seed) catch { _ => false },
    max_success=300,
  )
}

///|
/// A playing carrier given a phase input by a topology edit continues its
/// phase under a modulator that starts from zero.
fn pm_edit_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let carrier_hz = gen.between(-30000.0, 30000.0)
  let modulator_hz = gen.between(-30000.0, 30000.0)
  let depth = gen.between(-4.0, 4.0)
  let waveform = pm_waveform(gen)
  let size = 1 + gen.next(PM_CAPACITY)
  let ctx = DspContext(sample_rate=pm_rate(), block_size=size)
  let (rig, edit) = controller_rig(
    @graph.Patch([
      ("hz", @graph.Node::constant(carrier_hz)),
      ("car", @graph.Node::oscillator_from("hz", waveform)),
      ("out", @graph.Node::output("car")),
    ]),
    [],
    false,
    0,
    ctx,
  )
  let carrier = @dsp.Oscillator()
  let modulator = @dsp.Oscillator()
  let before = 1 + gen.next(3)
  let wanted = Array::makei(before * size, _ => {
    carrier.tick_waveform(waveform~, step=pm_step(carrier_hz)).to_double()
  })
  guard blocks_of(rig.block, before) == wanted else { return false }
  guard edit([
      Add("mod_hz", @graph.Node::constant(modulator_hz)),
      Add("mod", @graph.Node::oscillator_from("mod_hz", Sine)),
      Add("index", @graph.Node::gain("mod", depth)),
      Replace(
        "car",
        @graph.Node::oscillator_from("hz", waveform, phase="index"),
      ),
    ])
    is Ok(_) else {
    return false
  }
  let after = Array::makei(2 * size, _ => {
    let offset = modulator.tick_sine(step=pm_step(modulator_hz)) *
      Float::from_double(depth)
    carrier
    .tick_waveform(
      waveform~,
      step=pm_step(carrier_hz),
      phase_offset_turns=offset,
    )
    .to_double()
  })
  blocks_of(rig.block, 2) == after
}

///|
test "prop: adding a phase input to a playing carrier keeps its phase" {
  @qc.quick_check_fn(
    seed => pm_edit_holds(seed) catch { _ => false },
    max_success=200,
  )
}

///|
/// Swapping two operators' phase inputs changes the analysis, though every
/// node keeps its name, parameters and readers.
fn pm_rewire_holds(seed : Int32) -> Bool raise {
  let gen = ChannelsGen(seed)
  let ops = pm_operators(gen)
  let readers = Array::makei(ops.length(), k => k).filter(k => {
    ops[k].source is Some(_)
  })
  guard readers.length() >= 2 else { return true }
  let k = readers[gen.next(readers.length())]
  let others = readers.filter(m => m != k)
  let m = others[gen.next(others.length())]
  let analyzed = (nodes : Array[PmNode]) => pm_document(nodes)
  analyzed(pm_nodes(ops)).same_topology(analyzed(pm_nodes(ops))) &&
  !analyzed(pm_nodes(ops)).same_topology(
    analyzed(
      pm_nodes(ops, phase=reader => {
        if reader == k {
          m
        } else if reader == m {
          k
        } else {
          reader
        }
      }),
    ),
  )
}

///|
test "prop: which node an oscillator's phase reads is part of its analysis" {
  @qc.quick_check_fn(
    seed => pm_rewire_holds(seed) catch { _ => false },
    max_success=300,
  )
}

///|
priv enum PmReplayCheck {
  Replayed
}

///|
impl @dsp.ArithSym for PmReplayCheck with fn constant(_) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.ArithSym for PmReplayCheck with fn mul(_, _) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.ArithSym for PmReplayCheck with fn mix(_, _) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.ArithSym for PmReplayCheck with fn clip(_, _) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.DspSym for PmReplayCheck with fn oscillator(_, _) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.DspSym for PmReplayCheck with fn noise(_) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.DspSym for PmReplayCheck with fn adsr(_, _, _, _) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.DspSym for PmReplayCheck with fn gain(_, _) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.DspSym for PmReplayCheck with fn output(_) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.FilterSym for PmReplayCheck with fn biquad(_, _, _, _) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.DelaySym for PmReplayCheck with fn delay(_, _, _, _) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.StereoSym for PmReplayCheck with fn pan(_, _) {
  PmReplayCheck::Replayed
}

///|
impl @dsp.StereoSym for PmReplayCheck with fn stereo_mixdown(_) {
  PmReplayCheck::Replayed
}
