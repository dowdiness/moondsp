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
  buses : BusPlan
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
  Hit(@sound.Drum, @identity.SourceAtomId?, String)
  Sample(@sound.Sample, @identity.SourceAtomId?, String)
  Note(Double, @identity.SourceAtomId?, String)
  Chord(Array[Int32], @identity.SourceAtomId?, String)
  Voice(VoiceName, String)
  Number(@control.Control, Double, String)
  SliceIndex(Int32, Int32, String)
  Signal(@control.Control, MiniSignal, @identity.SourceAtomId?, String)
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
  Scramble(WrittenNode, @pattern.Scramble)
  Ply(WrittenNode, @pattern.PlyCount)
  Euclid(WrittenNode, @rhythm.Rhythm)
  Degrade(WrittenNode, @pattern.Probability, Int32?)
  Every(WrittenNode, WrittenNode, @time.CycleCount)
  Jux(WrittenNode, WrittenNode)
  Instruments(WrittenNode, WrittenNode)
  Slice(WrittenNode, WrittenNode, Int32)
  Scalar(WrittenNode, @control.Control, Double)
  Control(WrittenNode, WrittenNode, @control.Control)
}

///|
let score_controls : FixedArray[@control.Control] = @control.Control::all()

///|
let score_drums : Array[@sound.Drum] = @sound.Drum::all()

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
  fn control(key : @control.Control) -> Unit raise SourceProblem {
    word(key.encode())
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
    Hit(drum, _, name) => {
      word(score_drums.search(drum).unwrap())
      (
        @build.TAG_HIT,
        (
          @identity.ContentSeed::from_text(@sound.Sound::Hit(drum).content()),
          Atom(name),
        ),
      )
    }
    Sample(sample, _, name) => {
      word(sample.number())
      let sound = @sound.Sound::Play(sample, pitch=sample.root_pitch().midi())
      (
        @build.TAG_SAMPLE,
        (@identity.ContentSeed::from_text(sound.content()), Atom(name)),
      )
    }
    Note(midi, _, name) => {
      number(midi)
      let sound = @sound.Sound::Note(@sound.Instrument::default(), pitch=midi)
      (
        @build.TAG_NOTE,
        (@identity.ContentSeed::from_text(sound.content()), Atom(name)),
      )
    }
    Chord(notes, _, name) => {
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
    Voice(voice, name) => {
      let code = match voice {
        Instrument(v) => {
          word(v.number())
          @build.TAG_INSTRUMENT
        }
        Sample(s) => {
          word(s.number())
          @build.TAG_SAMPLE_VOICE
        }
      }
      (
        code,
        (
          @identity.ContentSeed::from_text("instrument:\{voice.name()}"),
          Atom(name),
        ),
      )
    }
    Number(key, value, name) => {
      control(key)
      number(value)
      (
        @build.TAG_NUMBER,
        (
          @identity.ContentSeed::from_text("control:\{key}:\{value}"),
          Atom(name),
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
    Signal(key, signal, _, name) => {
      control(key)
      word(signal_shape_code(signal.shape))
      number(signal.low)
      number(signal.high)
      scale(signal.rate)
      let rate = signal.rate.factor()
      let signature = signal.signature()
      let shaped = @identity.ContentSeed::from_text(
        "signal:\{key}:\{signature}",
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
      (@build.TAG_SIGNAL, (seed, Atom(name)))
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
    Scramble(c, scramble) => {
      let seed = branch(
        "scramble",
        [c],
        "\{scramble.slots}:\{scramble.probability.value()}:\{scramble.seed}",
      )
      word(scramble.slots)
      word(scramble.seed)
      self.pair(
        @random.u53_threshold(scramble.probability.value()).reinterpret_as_int64(),
        at,
      )
      (@build.TAG_SCRAMBLE, seed)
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
      self.pair(@random.u53_threshold(p.value()).reinterpret_as_int64(), at)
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
    Scalar(base, key, value) => {
      let seed = branch("merge_control", [base], "\{key}:\{value}")
      control(key)
      number(value)
      (@build.TAG_SCALAR, seed)
    }
    Control(base, provider, key) => {
      let seed = branch("merge_control", [base, provider], key.name())
      control(key)
      (@build.TAG_CONTROL, seed)
    }
  }
  self.words[offset] = tag
  let start = self.used
  self.words[offset + 2] = start - offset - 4 - self.words[offset + 1]
  match op {
    Control(_, _, _) => word(0)
    Hit(_, atom, _)
    | Sample(_, atom, _)
    | Note(_, atom, _)
    | Chord(_, atom, _) =>
      self.pair(atom.map(id => id.serial()).unwrap_or(0L), at)
    Signal(_, _, Some(atom), _) => self.pair(atom.serial(), at)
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
  { offset, content, address, op, summary, buses, }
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
