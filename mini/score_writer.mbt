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
  content : Content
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
  Hit(@sound.Drum, @identity.SourceAtomId, String)
  Sample(@sound.Sample, @identity.SourceAtomId, String)
  Note(Double, @identity.SourceAtomId, String)
  Chord(Array[Int32], @identity.SourceAtomId, String)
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
  Ply(WrittenNode, @pattern.PlyCount)
  Euclid(WrittenNode, @pattern.EuclidRhythm)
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
let score_instruments : Array[@sound.Instrument] = @sound.Instrument::all()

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
    word(score_controls.search(key).unwrap())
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
  ) -> (Content, Address) raise SourceProblem {
    edges(children)
    (
      Content::compose(kind, children, node => node.content, params),
      Branch("\{kind}:\{params}", children),
    )
  }
  self.words[offset + 1] = 0
  let (tag, (content, address)) = match op {
    Silence(name) => (0, (Content::of("silence"), Atom(name)))
    Hit(drum, _, name) => {
      word(score_drums.search(drum).unwrap())
      (1, (Content::of(@sound.Sound::Hit(drum).content()), Atom(name)))
    }
    Sample(sample, _, name) => {
      word(sample.number())
      let sound = @sound.Sound::Play(sample, pitch=sample.root_pitch().midi())
      (2, (Content::of(sound.content()), Atom(name)))
    }
    Note(midi, _, name) => {
      number(midi)
      let sound = @sound.Sound::Note(@sound.Instrument::default(), pitch=midi)
      (3, (Content::of(sound.content()), Atom(name)))
    }
    Chord(notes, _, name) => {
      let start = self.reserve(notes.length(), at)
      for i, midi in notes {
        self.words[start + i] = midi
      }
      (
        4,
        (
          Content::of("chord:\{notes.map(n => n.to_string()).join(":")}"),
          Atom(name),
        ),
      )
    }
    Voice(voice, name) => {
      let code = match voice {
        Instrument(v) => {
          word(score_instruments.search(v).unwrap())
          5
        }
        Sample(s) => {
          word(s.number())
          6
        }
      }
      (code, (Content::of("instrument:\{voice.name()}"), Atom(name)))
    }
    Number(key, value, name) => {
      control(key)
      number(value)
      (7, (Content::of("control:\{key}:\{value}"), Atom(name)))
    }
    SliceIndex(count, index, name) => {
      word(count)
      word(index)
      (8, (Content::of("slice:\{count}:\{index}"), Atom(name)))
    }
    Signal(key, signal, _, name) => {
      control(key)
      word(
        match signal.shape {
          Ramp => @build.RAMP
          Sine => @build.SINE
          Cosine => @build.COSINE
          Saw => @build.SAW
          Isaw => @build.ISAW
          Tri => @build.TRI
          Square => @build.SQUARE
        },
      )
      number(signal.low)
      number(signal.high)
      scale(signal.rate)
      let rate = signal.rate.factor()
      let signature = signal.signature()
      let shaped = Content::of("signal:\{key}:\{signature}")
      let seed = if signal.rate == @pattern.TimeScale::unit() {
        shaped
      } else {
        Content::compose("fast", [shaped], c => c, "\{rate.num}:\{rate.den}")
      }
      (9, (seed, Atom(name)))
    }
    Frame(child, _) => {
      edges([child])
      (10, (child.content, child.address))
    }
    Reference(child, _, name) => {
      edges([child])
      (11, (child.content, Atom(name)))
    }
    Stack(nodes) => (12, branch("stack", nodes, ""))
    Sequence(nodes) => (13, branch("seq", nodes, ""))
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
      (14, seed)
    }
    Fast(child, rate) | Slow(child, rate) => {
      let (code, kind) = if op is Fast(_, _) {
        (15, "fast")
      } else {
        (16, "slow")
      }
      let factor = rate.factor()
      let seed = branch(kind, [child], "\{factor.num}:\{factor.den}")
      scale(rate)
      (code, seed)
    }
    Rev(child) => (17, branch("rev", [child], ""))
    Iter(c, n) => {
      let seed = branch("iter", [c], n.count().to_string())
      word(n.count())
      (26, seed)
    }
    Ply(c, n) => {
      let seed = branch("ply", [c], n.value().to_string())
      word(n.value())
      (27, seed)
    }
    Euclid(child, rhythm) => {
      let seed = branch(
        "euclid",
        [child],
        "\{rhythm.pulses()}:\{rhythm.steps()}:\{rhythm.rotation()}",
      )
      let start = self.reserve(rhythm.steps(), at)
      for i, on in rhythm.onsets() {
        self.words[start + i] = if on { 1 } else { 0 }
      }
      (18, seed)
    }
    Degrade(child, p, step) => {
      let salt = drop_salt(step)
      let seed = branch("degrade", [child], "\{p.value()}\{salt}")
      word(child.content.then(Content::of(salt)).seed.to_int())
      self.pair((p.value() * 9007199254740992.0).ceil().to_int64(), at)
      (19, seed)
    }
    Every(base, changed, n) => {
      let seed = branch("every", [base, changed], n.count().to_string())
      word(n.count())
      (20, seed)
    }
    Jux(base, changed) => (21, branch("jux", [base, changed], ""))
    Instruments(base, provider) =>
      (22, branch("instruments", [base, provider], ""))
    Slice(base, provider, count) => {
      let seed = branch("slice", [base, provider], count.to_string())
      word(count)
      (23, seed)
    }
    Scalar(base, key, value) => {
      let seed = branch("merge_control", [base], "\{key}:\{value}")
      control(key)
      number(value)
      (24, seed)
    }
    Control(base, provider, key) => {
      let seed = branch("merge_control", [base, provider], key.name())
      control(key)
      (25, seed)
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
    | Chord(_, atom, _)
    | Signal(_, _, Some(atom), _) => self.pair(atom.serial(), at)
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
