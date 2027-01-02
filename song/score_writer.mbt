///|
#internal(score_compilation)
pub struct ScoreWriter {
  /// As long as what is written needs, and at most `limit`.
  mut words : FixedArray[Int32]
  priv limit : Int32
  mut used : Int32
  said : Said
  /// The controls that pan to each side of a `.jux`, once they are written.
  priv pans : FixedArray[@layout.Node?]
}

///|
/// Write into `words`, after the first `used` of them. Longer words take their place
/// when there is no more room, up to `limit`.
#internal(score_compilation)
pub fn ScoreWriter::ScoreWriter(
  words : FixedArray[Int32],
  used~ : Int32 = 0,
  limit~ : Int32 = words.length(),
) -> ScoreWriter {
  { words, limit, used, said: Said(), pans: [None, None], }
}

///|
/// Only its place enters the graph. Content composes the musical seed in
/// compiler scratch; it never decides whether two nodes are equal.
priv struct WrittenNode {
  node : @layout.Node
  content : @identity.ContentSeed
  address : Address
  op : Instruction
  summary : MemberSummary
  routes : RoutePlan
  heard : Heard
  has_ramp : Bool
  /// Whether an effect stands in it.
  has_effect : Bool
}

///|
fn ScoreWriter::reserve(
  self : ScoreWriter,
  count : Int32,
  at : Int32,
) -> Int32 raise SongProblem {
  let start = self.used
  guard count <= self.limit - start else {
    raise OverLimit(Exhausted(CompiledSize, at~, limit=self.limit))
  }
  if count > self.words.length() - start {
    let length = (start + count).max(self.words.length() * 2).min(self.limit)
    let longer = FixedArray::make(length, 0)
    self.words.blit_to(longer, len=start)
    self.words = longer
  }
  self.used += count
  start
}

///|
/// Write what a record of the layout says, and give the place of its first word. `at` is
/// where the text is that there is no more room for.
fn ScoreWriter::append(
  self : ScoreWriter,
  words : Array[Int32],
  at : Int32,
) -> Int32 raise SongProblem {
  let start = self.reserve(words.length(), at)
  for i, word in words {
    self.words[start + i] = word
  }
  start
}

///|
fn ScoreWriter::image(self : ScoreWriter) -> @layout.ScoreImage {
  ScoreImage(self.words)
}

///|
fn fraction(value : @time.Rational) -> (Int64, Int64) {
  (value.numerator, value.denominator)
}

///|
priv enum Instruction {
  Silence(String)
  Note(@palette.Note, @identity.SourceAtomId?, String)
  Chord(@palette.Sound, Array[Int32], @identity.SourceAtomId?, String)
  Voice(@palette.Sound, String)
  Number(String, Double)
  Trigger((Int32, Int32, String)?)
  Signal(String, MiniSignal, @identity.SourceAtomId?)
  Frame(WrittenNode, @identity.SourceFrameId)
  Reference(WrittenNode, ReferenceOrigin, String)
  /// With how it is written, if that is a stack of patterns.
  Stack(Array[WrittenNode], WrittenStack?)
  Sequence(Array[WrittenNode])
  Weighted(@pattern.WeightedSlots[WrittenNode])
  Turns(@pattern.Turns[WrittenNode])
  Fast(WrittenNode, @pattern.TimeScale)
  Slow(WrittenNode, @pattern.TimeScale)
  Shift(WrittenNode, @time.Rational)
  Rev(WrittenNode)
  Iter(WrittenNode, @time.CycleCount)
  LoopCycle(WrittenNode, @time.CycleLoop)
  Scramble(WrittenNode, @pattern.Scramble)
  Ply(WrittenNode, @pattern.PlyCount)
  Euclid(WrittenNode, @rhythm.Rhythm)
  Degrade(WrittenNode, @pattern.Probability, Int32?)
  Every(WrittenNode, WrittenNode, @time.CycleCount)
  Jux(WrittenNode, WrittenNode)
  Instruments(WrittenNode, WrittenNode)
  Retrigger(WrittenNode, WrittenNode, Int32?)
  Control(WrittenNode, @score.ScoreControl, ControlSource)
  /// Notes, and what gives a value in the brackets of an effect after them. Only the
  /// effect reads it, on its own clock.
  Given(WrittenNode, WrittenNode)
}

///|
priv enum ControlSource {
  Fixed(Double)
  Provider(WrittenNode)
}

///|
/// What the seeds of an operation are drawn from, and what an edited score finds it by.
fn Instruction::identity(
  self : Instruction,
) -> (@identity.ContentSeed, Address) {
  fn branch(
    kind : String,
    children : Array[WrittenNode],
    params : String,
  ) -> (@identity.ContentSeed, Address) {
    (
      @identity.ContentSeed::compose(
        kind,
        children,
        node => node.content,
        params~,
      ),
      Branch("\{kind}:\{params}", children),
    )
  }
  fn atom(content : String, name : String) -> (@identity.ContentSeed, Address) {
    (@identity.ContentSeed::from_text(content), Atom(name))
  }
  fn ratio(value : @time.Rational) -> String {
    "\{value.numerator}:\{value.denominator}"
  }
  match self {
    Silence(name) => atom("silence", name)
    Note(note, _, name) => atom(note.content(), name)
    Chord(_, notes, _, name) =>
      atom("chord:\{notes.map(n => n.to_string()).join(":")}", name)
    Voice(sound, name) => atom("instrument:\{sound.name()}", name)
    Number(control, value) =>
      atom(
        "control:\{control}:\{value}",
        semantic_atom_name("control", "\{control}:\{value}"),
      )
    Trigger(Some((count, index, name))) => atom("slice:\{count}:\{index}", name)
    Trigger(None) => atom("struct", semantic_atom_name("struct", "pulse"))
    Signal(control, signal, _) => {
      let signature = signal.signature()
      let shaped = @identity.ContentSeed::from_text(
        "signal:\{control}:\{signature}",
      )
      let seed = if signal.rate == @pattern.TimeScale::unit() {
        shaped
      } else {
        @identity.ContentSeed::compose(
          "fast",
          [shaped],
          c => c,
          params=ratio(signal.rate.factor),
        )
      }
      (seed, Atom(semantic_atom_name("signal", "\{control}:\{signature}")))
    }
    Frame(child, _) => (child.content, child.address)
    Reference(child, _, name) => (child.content, Atom(name))
    Stack(nodes, _) => branch("stack", nodes, "")
    Sequence(nodes) => branch("seq", nodes, "")
    Weighted(slots) =>
      branch(
        "weighted_seq",
        slots.members(),
        slots.weights().map(w => w.to_string()).join(":"),
      )
    Turns(turns) =>
      branch("turns", turns.parts.iter().collect(), turns.lengths())
    Fast(child, rate) => branch("fast", [child], ratio(rate.factor))
    Slow(child, rate) => branch("slow", [child], ratio(rate.factor))
    Shift(child, delta) => branch("shift", [child], ratio(delta))
    Rev(child) => branch("rev", [child], "")
    Iter(child, n) => branch("iter", [child], n.count.to_string())
    LoopCycle(child, span) =>
      branch("loopCycle", [child], "\{span.start}:\{span.cycles.count}")
    Scramble(child, { slots, probability, seed, }) =>
      branch("scramble", [child], "\{slots}:\{probability.value}:\{seed}")
    Ply(child, n) => branch("ply", [child], n.value.to_string())
    Euclid(child, rhythm) => branch("euclid", [child], "\{rhythm}")
    Degrade(child, p, step) =>
      branch("degrade", [child], "\{p.value}\{drop_salt(step)}")
    Every(base, changed, n) =>
      branch("every", [base, changed], n.count.to_string())
    Jux(base, changed) => branch("jux", [base, changed], "")
    Instruments(base, provider) => branch("instruments", [base, provider], "")
    Retrigger(base, provider, Some(count)) =>
      branch("slice", [base, provider], count.to_string())
    Retrigger(base, provider, None) => branch("struct", [base, provider], "")
    Control(base, control, Fixed(value)) => {
      let name = control.name()
      let value_seed = @identity.ContentSeed::from_text(
        "control:\{name}:\{value}",
      )
      (
        @identity.ContentSeed::compose(
          "merge_control",
          [base.content, value_seed],
          s => s,
          params=name,
        ),
        Branch("merge_control:\{name}:\{value}", [base]),
      )
    }
    Control(base, control, Provider(provider)) =>
      branch("merge_control", [base, provider], control.name())
    Given(base, _) => (base.content, base.address)
  }
}

///|
fn control_keys(control : @score.ScoreControl) -> @layout.ControlKeys {
  match control {
    Common(key) => One(key.encode())
    Declared({ owners, .. }) =>
      ForInstruments(
        Array::from_iter(
          owners
          .iter()
          .map(owner => {
            let slot = owner.0.code()
            (slot, owner.1.key.in_bank(slot).encode())
          }),
        ),
      )
  }
}

///|
/// What a score has of an operation.
fn Instruction::record(self : Instruction) -> @layout.NodeRecord {
  fn serial(atom : @identity.SourceAtomId?) -> Int64 {
    atom.map(id => id.serial).unwrap_or(0L)
  }
  match self {
    Silence(_) => Silence
    Note({ sound, pitch, }, atom, _) =>
      Note(sound=sound.code(), pitch~, atom=serial(atom))
    Chord(sound, pitches, atom, _) =>
      Chord(sound=sound.code(), pitches~, atom=serial(atom))
    Voice(sound, _) => Voice(sound=sound.code())
    Number(_, value) => Number(value)
    Trigger(Some((count, index, _))) => Trigger(slice=Some((count, index)))
    Trigger(None) => Trigger(slice=None)
    Signal(_, { shape, low, high, rate, }, atom) =>
      Signal(
        shape=signal_shape_code(shape),
        low~,
        high~,
        rate=fraction(rate.factor),
        atom=atom.map(id => id.serial),
      )
    Frame(child, frame) =>
      // Source positions wrap on the entire literal, before member selection.
      // With no representable period there is no wrap.
      Frame(
        child.node,
        frame=frame.serial,
        period=child.summary.whole.map(period => period.numerator),
      )
    Reference(child, { reference, binding, definition, }, _) =>
      Reference(
        child.node,
        serials=(reference.serial, binding.serial, definition.serial),
      )
    Stack(children, _) => Stack(children.map(child => child.node))
    Sequence(children) => Sequence(children.map(child => child.node))
    Weighted(slots) =>
      Weighted(
        slots.members().map(child => child.node),
        weights=slots.weights(),
      )
    Turns({ parts, cycles, .. }) =>
      Turns(
        parts.iter().map(part => part.node).collect(),
        cycles=cycles.iter().map(cycles => cycles.count).collect(),
      )
    Fast(child, rate) => Fast(child.node, rate=fraction(rate.factor))
    Slow(child, rate) => Fast(child.node, rate=fraction(rate.inverse().factor))
    Shift(child, delta) => Shift(child.node, cycles=fraction(delta))
    Rev(child) => Rev(child.node)
    Iter(child, n) => Iter(child.node, pieces=n.count)
    LoopCycle(child, { start, cycles, }) =>
      LoopCycle(child.node, start~, length=cycles.count)
    Scramble(child, { slots, probability, seed, }) =>
      Scramble(child.node, slots~, seed~, threshold=probability.u53_threshold())
    Ply(child, n) => Ply(child.node, copies=n.value)
    Euclid(child, rhythm) =>
      Euclid(child.node, steps=Array::makei(rhythm.steps(), i => rhythm[i]))
    Degrade(child, p, step) =>
      Degrade(
        child.node,
        seed=child.content
          .then(@identity.ContentSeed::from_text(drop_salt(step)))
          .rng_seed(),
        threshold=p.u53_threshold(),
      )
    Every(base, changed, n) => Every(base.node, changed.node, period=n.count)
    Jux(base, changed) => Jux(base.node, changed.node)
    Instruments(base, provider) => Instruments(base.node, provider.node)
    Retrigger(base, provider, _) => Retrigger(base.node, provider.node)
    Control(base, control, Fixed(value)) =>
      Control(base.node, setting=Fixed(value), keys=control_keys(control))
    Control(base, control, Provider(provider)) =>
      Control(
        base.node,
        setting=Provider(provider.node, is_one_shot=provider.has_ramp),
        keys=control_keys(control),
      )
    Given(base, provider) =>
      Control(
        base.node,
        setting=Provider(provider.node, is_one_shot=provider.has_ramp),
        keys=OfNoNote,
      )
  }
}

///|
/// Write an operation, unless it does nothing.
fn ScoreWriter::emit(
  self : ScoreWriter,
  op : Instruction,
  at : Int32,
) -> WrittenNode raise SongProblem {
  match op {
    Iter(child, cycles) if cycles.count == 1 => return child
    Ply(child, count) if count.value == 1 => return child
    Shift(child, delta) if delta.is_zero() => return child
    _ => ()
  }
  let node = @layout.Node(self.append(op.record().to_words(), at))
  let (content, address) = op.identity()
  let summary = op.summary()
  let routes = if summary.shape is Empty { Plain } else { op.route_plan(node) }
  let has_ramp = match op {
    Signal(_, signal, _) => signal.shape is Ramp
    Fast(c, _) | Slow(c, _) | Rev(c) | Euclid(c, _) => c.has_ramp
    Stack(cs, _) | Sequence(cs) => cs.iter().any(c => c.has_ramp)
    Weighted(slots) => slots.members().iter().any(c => c.has_ramp)
    Turns(turns) => turns.parts.any(part => part.has_ramp)
    _ => false
  }
  let has_effect = routes.has_effect()
  {
    node,
    content,
    address,
    op,
    summary,
    routes,
    heard: op.heard(),
    has_ramp,
    has_effect,
  }
}

///|
/// By which the draws of one `?` differ from those of another.
fn drop_salt(step : Int32?) -> String {
  // Seed by content so a named pattern drops the events its inline form does.
  // Like Strudel, each `?` of a notation string draws its own seed; the seed
  // never depends on `p`, so a higher probability drops a superset.
  match step {
    None => ""
    Some(step) => ":step:\{step}"
  }
}
