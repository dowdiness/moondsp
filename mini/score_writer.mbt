///|
priv struct TrackedScore {
  score : ResolvedScore
  origins : ScoreOrigins
}

///|
fn PlaybackInput::resolve(
  self : PlaybackInput,
) -> TrackedScore raise SourceProblem {
  let score = resolve_score(
    self.input,
    origins=self.sources,
    catalog=self.catalog,
  )
  { score, origins: self.sources.resolve_origins(score.expressions), }
}

///|
priv struct ScoreWriter {
  words : FixedArray[Int32]
  mut used : Int32
}

///|
/// Only offsets enter the graph. Content composes the musical seed in
/// compiler scratch; it never decides whether two nodes are equal.
priv struct WrittenNode {
  offset : Int32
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
) -> Int32 raise SourceProblem {
  let start = self.used
  guard count <= self.words.length() - start else {
    raise OverLimit(Exhausted(CompiledSize, at))
  }
  self.used += count
  start
}

///|
fn ScoreWriter::pair(
  self : ScoreWriter,
  value : Int64,
  at : Int32,
) -> Unit raise SourceProblem {
  let start = self.reserve(2, at)
  self.words[start] = value.to_int()
  self.words[start + 1] = (value >> 32).to_int()
}

///|
fn ScoreWriter::rational(
  self : ScoreWriter,
  value : @time.Rational,
  at : Int32,
) -> Unit raise SourceProblem {
  self.pair(value.numerator, at)
  self.pair(value.denominator, at)
}

///|
priv enum Instruction {
  Silence(String)
  Note(@palette.Note, @identity.SourceAtomId?, String)
  Chord(@palette.Sound, Array[Int32], @identity.SourceAtomId?, String)
  Voice(@palette.Sound, String)
  Number(String, Double)
  SliceIndex(Int32, Int32, String)
  Signal(String, MiniSignal, @identity.SourceAtomId?)
  Frame(WrittenNode, @identity.SourceFrameId)
  Reference(WrittenNode, ReferenceOrigin, String)
  /// With how it is written, if that is a stack of patterns.
  Stack(Array[WrittenNode], WrittenStack?)
  Sequence(Array[WrittenNode])
  Weighted(@pattern.WeightedSlots[WrittenNode])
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
  Slice(WrittenNode, WrittenNode, Int32)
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
let score_controls : ReadOnlyArray[@control.Control] = @control.Control::all()

///|
/// Header: operation, arity, value words, metadata words. Ordered backward
/// edges and musical values precede source serials or the provider cost.
fn ScoreWriter::emit(
  self : ScoreWriter,
  op : Instruction,
  at : Int32,
) -> WrittenNode raise SourceProblem {
  match op {
    Iter(child, cycles) if cycles.count == 1 => return child
    Ply(child, count) if count.value == 1 => return child
    Shift(child, delta) if delta.is_zero() => return child
    _ => ()
  }
  let offset = self.reserve(4, at)
  fn word(value : Int32) -> Unit raise SourceProblem {
    let i = self.reserve(1, at)
    self.words[i] = value
  }
  fn number(value : Double) -> Unit raise SourceProblem {
    self.pair(value.reinterpret_as_int64(), at)
  }
  fn keys(control : @score.ScoreControl) -> Unit raise SourceProblem {
    match control {
      Common(key) => word(key.encode())
      Declared({ owners, .. }) => {
        if owners.length() > 1 {
          let set = owners.fold(init=no_instrument, (set, owner) => {
            set.union(InstrumentSet::of(owner.0))
          })
          self.pair(set.0.reinterpret_as_int64(), at)
        }
        for owner in owners {
          word(owner.1.key.in_bank(owner.0.code()).encode())
        }
      }
    }
  }
  fn scale(rate : @pattern.TimeScale) -> Unit raise SourceProblem {
    self.rational(rate.factor, at)
  }
  fn edges(children : Array[WrittenNode]) -> Unit raise SourceProblem {
    let start = self.reserve(children.length(), at)
    for i, child in children {
      self.words[start + i] = child.offset
    }
    self.words[offset + 1] = children.length()
  }
  fn branch(
    kind : String,
    children : Array[WrittenNode],
    params : String,
  ) -> (@identity.ContentSeed, Address) raise SourceProblem {
    edges(children)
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
  self.words[offset + 1] = 0
  let (tag, (content, address)) = match op {
    Silence(name) =>
      (
        @build.TAG_SILENCE,
        (@identity.ContentSeed::from_text("silence"), Atom(name)),
      )
    Note(note, _, name) => {
      word(note.sound.code())
      number(note.pitch)
      (
        @build.TAG_NOTE,
        (@identity.ContentSeed::from_text(note.content()), Atom(name)),
      )
    }
    Chord(sound, notes, _, name) => {
      word(sound.code())
      let start = self.reserve(notes.length(), at)
      for i, midi in notes {
        self.words[start + i] = midi
      }
      (
        @build.TAG_CHORD,
        (
          @identity.ContentSeed::from_text(
            "chord:\{notes.map(n => n.to_string()).join(":")}",
          ),
          Atom(name),
        ),
      )
    }
    Voice(sound, name) => {
      word(sound.code())
      (
        @build.TAG_VOICE,
        (
          @identity.ContentSeed::from_text("instrument:\{sound.name()}"),
          Atom(name),
        ),
      )
    }
    Number(control, value) => {
      number(value)
      (
        @build.TAG_NUMBER,
        (
          @identity.ContentSeed::from_text("control:\{control}:\{value}"),
          Atom(semantic_atom_name("control", "\{control}:\{value}")),
        ),
      )
    }
    SliceIndex(count, index, name) => {
      word(count)
      word(index)
      (
        @build.TAG_SLICE_INDEX,
        (
          @identity.ContentSeed::from_text("slice:\{count}:\{index}"),
          Atom(name),
        ),
      )
    }
    Signal(control, signal, _) => {
      word(signal_shape_code(signal.shape))
      number(signal.low)
      number(signal.high)
      scale(signal.rate)
      let rate = signal.rate.factor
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
          params="\{rate.numerator}:\{rate.denominator}",
        )
      }
      (
        @build.TAG_SIGNAL,
        (seed, Atom(semantic_atom_name("signal", "\{control}:\{signature}"))),
      )
    }
    Frame(child, _) => {
      edges([child])
      (@build.TAG_FRAME, (child.content, child.address))
    }
    Reference(child, _, name) => {
      edges([child])
      (@build.TAG_REFERENCE, (child.content, Atom(name)))
    }
    Stack(nodes, _) => (@build.TAG_STACK, branch("stack", nodes, ""))
    Sequence(nodes) => (@build.TAG_SEQUENCE, branch("seq", nodes, ""))
    Weighted(slots) => {
      let nodes = slots.members()
      let weights = slots.weights()
      let seed = branch(
        "weighted_seq",
        nodes,
        weights.map(w => w.to_string()).join(":"),
      )
      let mut end = 0
      for weight in weights {
        end += weight
        word(end)
      }
      (@build.TAG_WEIGHTED, seed)
    }
    Fast(child, rate) | Slow(child, rate) => {
      let (code, kind) = if op is Fast(_, _) {
        (@build.TAG_FAST, "fast")
      } else {
        (@build.TAG_SLOW, "slow")
      }
      let factor = rate.factor
      let seed = branch(
        kind,
        [child],
        "\{factor.numerator}:\{factor.denominator}",
      )
      scale(rate)
      (code, seed)
    }
    Shift(child, delta) => {
      let seed = branch(
        "shift",
        [child],
        "\{delta.numerator}:\{delta.denominator}",
      )
      self.rational(delta, at)
      (@build.TAG_SHIFT, seed)
    }
    Rev(child) => (@build.TAG_REV, branch("rev", [child], ""))
    Iter(c, n) => {
      let seed = branch("iter", [c], n.count.to_string())
      word(n.count)
      (@build.TAG_ITER, seed)
    }
    LoopCycle(c, span) => {
      let seed = branch("loopCycle", [c], "\{span.start}:\{span.cycles.count}")
      word(span.start)
      word(span.cycles.count)
      (@build.TAG_LOOP_CYCLE, seed)
    }
    Scramble(c, scramble) => {
      let seed = branch(
        "scramble",
        [c],
        "\{scramble.slots}:\{scramble.probability.value}:\{scramble.seed}",
      )
      word(scramble.slots)
      word(scramble.seed)
      self.pair(scramble.probability.u53_threshold().reinterpret_as_int64(), at)
      (@build.TAG_SCRAMBLE, seed)
    }
    Ply(c, n) => {
      let seed = branch("ply", [c], n.value.to_string())
      word(n.value)
      (@build.TAG_PLY, seed)
    }
    Euclid(child, rhythm) => {
      let seed = branch("euclid", [child], "\{rhythm}")
      let steps = rhythm.steps()
      let start = self.reserve(steps, at)
      for i in 0..<steps {
        self.words[start + i] = if rhythm[i] { 1 } else { 0 }
      }
      (@build.TAG_EUCLID, seed)
    }
    Degrade(child, p, step) => {
      let salt = drop_salt(step)
      let seed = branch("degrade", [child], "\{p.value}\{salt}")
      word(
        child.content.then(@identity.ContentSeed::from_text(salt)).rng_seed(),
      )
      self.pair(p.u53_threshold().reinterpret_as_int64(), at)
      (@build.TAG_DEGRADE, seed)
    }
    Every(base, changed, n) => {
      let seed = branch("every", [base, changed], n.count.to_string())
      word(n.count)
      (@build.TAG_EVERY, seed)
    }
    Jux(base, changed) => {
      let seed = branch("jux", [base, changed], "")
      // The routes of effects say which side they are on.
      if base.has_effect || changed.has_effect {
        word(@build.JUX_ON_ROUTES)
      }
      (@build.TAG_JUX, seed)
    }
    Instruments(base, provider) =>
      (@build.TAG_INSTRUMENTS, branch("instruments", [base, provider], ""))
    Slice(base, provider, count) => {
      let seed = branch("slice", [base, provider], count.to_string())
      word(count)
      (@build.TAG_SLICE, seed)
    }
    Control(base, control, Fixed(value)) => {
      let name = control.name()
      edges([base])
      number(value)
      keys(control)
      let value_seed = @identity.ContentSeed::from_text(
        "control:\{name}:\{value}",
      )
      let seed = (
        @identity.ContentSeed::compose(
          "merge_control",
          [base.content, value_seed],
          s => s,
          params=name,
        ),
        Address::Branch("merge_control:\{name}:\{value}", [base]),
      )
      (@build.TAG_CONTROL, seed)
    }
    Control(base, control, Provider(provider)) => {
      let seed = branch("merge_control", [base, provider], control.name())
      keys(control)
      (@build.TAG_CONTROL, seed)
    }
    Given(base, provider) => {
      edges([base, provider])
      (@build.TAG_CONTROL, (base.content, base.address))
    }
  }
  self.words[offset] = tag
  let start = self.used
  self.words[offset + 2] = start - offset - 4 - self.words[offset + 1]
  match op {
    Control(_, _, Provider(provider)) | Given(_, provider) =>
      word(@build.provider_word(0, is_one_shot=provider.has_ramp))
    Note(_, atom, _) | Chord(_, _, atom, _) =>
      self.pair(atom.map(id => id.serial).unwrap_or(0L), at)
    Signal(_, _, Some(atom)) => self.pair(atom.serial, at)
    Frame(child, frame) => {
      self.pair(frame.serial, at)
      // Source positions wrap on the entire literal, before member selection.
      // With no representable period there is no wrap.
      if child.summary.whole is Some(period) {
        self.pair(period.numerator, at)
      }
    }
    Reference(_, edge, _) => {
      self.pair(edge.reference.serial, at)
      self.pair(edge.binding.serial, at)
      self.pair(edge.definition.serial, at)
    }
    _ => ()
  }
  self.words[offset + 3] = self.used - start
  let summary = op.summary()
  let routes = if summary.shape is Empty {
    Plain
  } else {
    op.route_plan(offset)
  }
  let has_ramp = match op {
    Signal(_, signal, _) => signal.shape is Ramp
    Fast(c, _) | Slow(c, _) | Rev(c) | Euclid(c, _) => c.has_ramp
    Stack(cs, _) | Sequence(cs) => cs.iter().any(c => c.has_ramp)
    Weighted(slots) => slots.members().iter().any(c => c.has_ramp)
    _ => false
  }
  let has_effect = routes.has_effect()
  {
    offset,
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
/// The chance a notation `?` drops each event.
let notation_drop : @pattern.Probability = try! Probability(0.5)

///|
fn drop_salt(step : Int32?) -> String {
  // Seed by content so a named pattern drops the events its inline form does.
  // Like Strudel, each `?` of a notation string draws its own seed; the seed
  // never depends on `p`, so a higher probability drops a superset.
  match step {
    None => ""
    Some(step) => ":step:\{step}"
  }
}
