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
/// The instruments written in an expression, a bit for each slot.
priv struct InstrumentSet(UInt64)

///|
let every_instrument : InstrumentSet = InstrumentSet(0UL.lnot())

///|
fn InstrumentSet::of(sound : @sound.Sound) -> InstrumentSet {
  match sound.kind {
    Instrument => InstrumentSet(1UL << sound.slot)
    Sample => InstrumentSet(0UL)
  }
}

///|
fn InstrumentSet::union(
  self : InstrumentSet,
  other : InstrumentSet,
) -> InstrumentSet {
  InstrumentSet(self.0 | other.0)
}

///|
fn InstrumentSet::contains(self : InstrumentSet, sound : @sound.Sound) -> Bool {
  sound.kind is Instrument && (self.0 & (1UL << sound.slot)) != 0UL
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
  buses : BusPlan
  instruments : InstrumentSet
}

///|
fn ScoreWriter::reserve(
  self : ScoreWriter,
  count : Int32,
  at : Int32,
) -> Int32 raise SourceProblem {
  let start = self.used
  guard count <= self.words.length() - start else {
    raise OverLimit(ScoreCapacity(at))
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
  self.pair(value.num, at)
  self.pair(value.den, at)
}

///|
priv enum Instruction {
  Silence(String)
  Note(@sound.Note, @identity.SourceAtomId?, String)
  Chord(@sound.Sound, Array[Int32], @identity.SourceAtomId?, String)
  Voice(@sound.Sound, String)
  Number(String, Double)
  SliceIndex(Int32, Int32, String)
  Signal(String, MiniSignal, @identity.SourceAtomId?)
  Frame(WrittenNode, @identity.SourceFrameId)
  Reference(WrittenNode, ReferenceOrigin, String)
  Stack(Array[WrittenNode])
  Sequence(Array[WrittenNode])
  Weighted(@pattern.WeightedSlots[WrittenNode])
  Fast(WrittenNode, @pattern.TimeScale)
  Slow(WrittenNode, @pattern.TimeScale)
  Rev(WrittenNode)
  Iter(WrittenNode, @time.CycleCount)
  LoopCycle(WrittenNode, @time.CycleLoop)
  Ply(WrittenNode, @pattern.PlyCount)
  Euclid(WrittenNode, @rhythm.Rhythm)
  Degrade(WrittenNode, @pattern.Probability, Int32?)
  Every(WrittenNode, WrittenNode, @time.CycleCount)
  Jux(WrittenNode, WrittenNode)
  Instruments(WrittenNode, WrittenNode)
  Slice(WrittenNode, WrittenNode, Int32)
  Scalar(WrittenNode, @score.ScoreControl, Double)
  Control(WrittenNode, WrittenNode, @score.ScoreControl)
}

///|
let score_controls : FixedArray[@control.Control] = @control.Control::all()

///|
/// Header: operation, arity, value words, metadata words. Ordered backward
/// edges and musical values precede source serials or the provider cost.
fn ScoreWriter::emit(
  self : ScoreWriter,
  op : Instruction,
  at : Int32,
) -> WrittenNode raise SourceProblem {
  match op {
    Iter(child, cycles) if cycles.count() == 1 => return child
    Ply(child, count) if count.value() == 1 => return child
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
        // In slot order, so the table runs from the first to the last.
        let mut next = owners[0].0.slot
        word(@build.key_table(next))
        for owner in owners {
          let (sound, spec) = owner
          for _ in next..<sound.slot {
            word(@build.NO_KEY)
          }
          word(spec.key().encode())
          next = sound.slot + 1
        }
      }
    }
  }
  fn scale(rate : @pattern.TimeScale) -> Unit raise SourceProblem {
    self.rational(rate.factor(), at)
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
      let rate = signal.rate.factor()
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
          params="\{rate.num}:\{rate.den}",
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
    Stack(nodes) => (@build.TAG_STACK, branch("stack", nodes, ""))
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
      let factor = rate.factor()
      let seed = branch(kind, [child], "\{factor.num}:\{factor.den}")
      scale(rate)
      (code, seed)
    }
    Rev(child) => (@build.TAG_REV, branch("rev", [child], ""))
    Iter(c, n) => {
      let seed = branch("iter", [c], n.count().to_string())
      word(n.count())
      (@build.TAG_ITER, seed)
    }
    LoopCycle(c, span) => {
      let seed = branch(
        "loopCycle",
        [c],
        "\{span.start}:\{span.cycles.count()}",
      )
      word(span.start)
      word(span.cycles.count())
      (@build.TAG_LOOP_CYCLE, seed)
    }
    Ply(c, n) => {
      let seed = branch("ply", [c], n.value().to_string())
      word(n.value())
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
      let seed = branch("degrade", [child], "\{p.value()}\{salt}")
      word(
        child.content.then(@identity.ContentSeed::from_text(salt)).rng_seed(),
      )
      self.pair((p.value() * 9007199254740992.0).ceil().to_int64(), at)
      (@build.TAG_DEGRADE, seed)
    }
    Every(base, changed, n) => {
      let seed = branch("every", [base, changed], n.count().to_string())
      word(n.count())
      (@build.TAG_EVERY, seed)
    }
    Jux(base, changed) => (@build.TAG_JUX, branch("jux", [base, changed], ""))
    Instruments(base, provider) =>
      (@build.TAG_INSTRUMENTS, branch("instruments", [base, provider], ""))
    Slice(base, provider, count) => {
      let seed = branch("slice", [base, provider], count.to_string())
      word(count)
      (@build.TAG_SLICE, seed)
    }
    Scalar(base, control, value) => {
      let seed = branch("merge_control", [base], "\{control.name()}:\{value}")
      number(value)
      keys(control)
      (@build.TAG_SCALAR, seed)
    }
    Control(base, provider, control) => {
      let seed = branch("merge_control", [base, provider], control.name())
      keys(control)
      (@build.TAG_CONTROL, seed)
    }
  }
  self.words[offset] = tag
  let start = self.used
  self.words[offset + 2] = start - offset - 4 - self.words[offset + 1]
  match op {
    Control(_, _, _) => word(0)
    Note(_, atom, _) | Chord(_, _, atom, _) =>
      self.pair(atom.map(id => id.serial()).unwrap_or(0L), at)
    Signal(_, _, Some(atom)) => self.pair(atom.serial(), at)
    Frame(child, frame) => {
      self.pair(frame.serial(), at)
      // Source positions wrap on the entire literal, before member selection.
      // With no representable period there is no wrap.
      if child.summary.whole is Some(period) {
        self.pair(period.num, at)
      }
    }
    Reference(_, edge, _) => {
      self.pair(edge.reference.serial(), at)
      self.pair(edge.binding.serial(), at)
      self.pair(edge.definition.serial(), at)
    }
    _ => ()
  }
  self.words[offset + 3] = self.used - start
  let summary = op.summary()
  let buses = if summary.shape is Empty { NoBuses } else { op.bus_plan(offset) }
  let instruments = match (op, address) {
    (Note({ sound, .. }, _, _) | Chord(sound, _, _, _) | Voice(sound, _), _) =>
      InstrumentSet::of(sound)
    (Frame(child, _) | Reference(child, _, _), _) => child.instruments
    (_, Branch(_, children)) =>
      children.fold(init=InstrumentSet(0UL), (all, child) => {
        all.union(child.instruments)
      })
    (_, Atom(_)) => InstrumentSet(0UL)
  }
  { offset, content, address, op, summary, buses, instruments, }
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
