///|
/// Maximum recursion depth when lowering a programmatic `@score.Pattern`.
const PATTERN_EXPR_MAX_DEPTH : Int32 = 128

///|
priv enum DirectBody {
  Pattern(@score.PatternNode)
  Arrangement(@song.Song[@score.PatternNode], Bool)
}

///|
priv struct DirectScore {
  body : DirectBody
  info : ScoreInfo
}

///|
fn mini_shape_to_signal_shape(shape : MiniShape) -> @score.SignalShape {
  match shape {
    Ramp => Ramp
    Sine => Sine
    Cosine => Cosine
    Saw => Saw
    Isaw => Isaw
    Tri => Tri
    Square => Square
  }
}

///|
fn signal_shape_to_mini_shape(shape : @score.SignalShape) -> MiniShape {
  match shape {
    Ramp => Ramp
    Sine => Sine
    Cosine => Cosine
    Saw => Saw
    Isaw => Isaw
    Tri => Tri
    Square => Square
  }
}

///|
fn[W] lower_notation_to_compiled_expr(
  syntax : NotationSyntax[W],
  word : (W) -> @score.CompiledExpr,
) -> @score.CompiledExpr {
  fn layers(items : Array[NotationLayer[W]]) -> @score.CompiledExpr {
    fn step(s : NotationStep[W]) -> @score.CompiledExpr {
      fn lower(count : Int32) -> @score.CompiledExpr {
        if count == 0 {
          return match s.body {
            Rest(_) => Silence
            Word(w, _) => word(w)
            Group(group, _) => layers(group)
          }
        }
        let modifier = s.modifiers[count - 1]
        match modifier.kind {
          Euclid(Some(_), written~) =>
            Euclid(
              lower(count - 1),
              written.pulses,
              written.steps,
              written.rotation,
            )
          Euclid(None, ..) => Silence
          Repeat(n) => Fast(lower(count - 1), @pattern.TimeScale::whole(n))
          Slow(n) => Slow(lower(count - 1), @pattern.TimeScale::whole(n))
          Degrade(draw~) => Degrade(lower(count - 1), notation_drop, Some(draw))
        }
      }
      lower(s.modifiers.length())
    }
    let nodes = items.map(layer => {
      match layer.steps {
        EqualSlots([only]) => step(only)
        EqualSlots(steps) => Sequence(steps.map(step)[:])
        RelativeDurations(slots) => Weighted(slots.map(step))
      }
    })
    if nodes.length() == 1 {
      nodes[0]
    } else {
      Stack(nodes[:])
    }
  }
  layers(syntax.layers)
}

///|
/// Lower resolved Mini expressions directly into immutable `@score.CompiledExpr`
/// DAGs so parsed patterns and songs keep exact parse-time semantics (modifiers,
/// voiced chords, bindings, and catalog-resolved samples) without re-parsing.
fn lower_expr_graph_to_compiled(
  expressions : Array[ResolvedMiniExpr],
  live : FixedArray[Bool],
) -> Map[Int32, @score.CompiledExpr] {
  let nodes : Map[Int32, @score.CompiledExpr] = Map([])
  for i, expr in expressions {
    if !live[i] {
      continue
    }
    let lowered : @score.CompiledExpr = match expr.node {
      Silence => Silence
      Sounds(syntax) =>
        lower_notation_to_compiled_expr(syntax, sound => {
          match sound {
            Drum(drum) => Hit(drum)
            Sample(sample) => Sample(sample)
          }
        })
      Notes(syntax) =>
        lower_notation_to_compiled_expr(syntax, pitch => Note(pitch.midi))
      Chords(syntax) =>
        lower_notation_to_compiled_expr(syntax, chord => Chord(chord.notes[:]))
      Stack(children) => Stack(children.map(child => nodes[child.0])[:])
      Reference(_, definition) => nodes[definition.body.0]
      Instruments(NoteExpr(base), syntax) => {
        let voices = lower_notation_to_compiled_expr(syntax, voice => {
          match voice {
            Instrument(inst) => VoiceInstrument(inst)
            Sample(sample) => VoiceSample(sample)
          }
        })
        Instruments(nodes[base.0], voices)
      }
      Apply(id, transform) => {
        let base = nodes[id.0]
        match transform {
          Timing(timing) =>
            match timing {
              Fast(scale) => Fast(base, scale)
              Slow(scale) => Slow(base, scale)
              Rev => Rev(base)
              Iter(n) => Iter(base, n)
              Ply(n) => Ply(base, n)
            }
          Degrade(p) => Degrade(base, p, None)
          Every(n, changed) => Every(base, nodes[changed.0], n)
          Jux(changed) => Jux(base, nodes[changed.0])
          Slice(count, syntax) => {
            let indices = lower_notation_to_compiled_expr(syntax, index => {
              SliceIndex(count, index)
            })
            Slice(base, indices, count)
          }
          Control(key, Number(value)) => Scalar(base, key, value)
          Control(key, Steps(syntax)) => {
            let values = lower_notation_to_compiled_expr(syntax, n => {
              Number(key, n.value)
            })
            ControlPattern(base, values, key)
          }
          Control(key, Signal(signal)) => {
            let provider : @score.CompiledExpr = Signal(
              key,
              mini_shape_to_signal_shape(signal.shape),
              signal.low,
              signal.high,
              signal.rate,
            )
            ControlPattern(base, provider, key)
          }
        }
      }
    }
    nodes[i] = lowered
  }
  nodes
}

///|
fn require_pattern_node(
  pattern : @score.Pattern,
) -> @score.PatternNode raise SourceProblem {
  guard pattern.expr() is Some(node) else {
    raise Mistake(
      0, "pattern built from an opaque snapshot cannot be compiled for live playback",
    )
  }
  node
}

///|
fn validate_compiled_expr(
  expr : @score.CompiledExpr,
  catalog : @sound.Catalog,
  seen : Set[Int32],
  samples : Array[@sound.Sample],
  visits : Ref[Int32],
  depth : Int32,
) -> Unit raise SourceProblem {
  guard depth <= PATTERN_EXPR_MAX_DEPTH else { raise OverLimit(Nesting(0)) }
  visits.val = add_visits(visits.val, 1)
  guard visits.val <= CONSTRUCTION_LIMIT else {
    raise OverLimit(ConstructionWork(0))
  }
  match expr {
    Silence
    | Hit(_)
    | Note(_)
    | Chord(_)
    | Number(_, _)
    | SliceIndex(_, _)
    | Signal(_, _, _, _, _) => ()
    Sample(sample) | VoiceSample(sample) => {
      guard catalog.at(sample.number()) == Some(sample) else {
        raise Mistake(0, "unknown sample '\{sample.name()}'")
      }
      if seen.insert_and_check(sample.number()) {
        samples.push(sample)
      }
    }
    VoiceInstrument(instrument) => {
      guard catalog.instrument_at(instrument.number()) == Some(instrument) else {
        raise Mistake(0, "unknown instrument '\{instrument.name()}'")
      }
    }
    Sequence(children) | Stack(children) =>
      for child in children {
        validate_compiled_expr(child, catalog, seen, samples, visits, depth + 1)
      }
    Weighted(slots) =>
      for child in slots.members() {
        validate_compiled_expr(child, catalog, seen, samples, visits, depth + 1)
      }
    Rev(child)
    | Fast(child, _)
    | Slow(child, _)
    | Iter(child, _)
    | Ply(child, _)
    | Euclid(child, _, _, _)
    | Degrade(child, _, _)
    | Scalar(child, _, _) =>
      validate_compiled_expr(child, catalog, seen, samples, visits, depth + 1)
    Every(left, right, _)
    | Jux(left, right)
    | Instruments(left, right)
    | Slice(left, right, _)
    | ControlPattern(left, right, _) => {
      validate_compiled_expr(left, catalog, seen, samples, visits, depth + 1)
      validate_compiled_expr(right, catalog, seen, samples, visits, depth + 1)
    }
  }
}

///|
/// Validate catalog membership, finiteness, and construction limits while
/// collecting distinct samples in traversal order.
fn validate_and_collect_samples(
  node : @score.PatternNode,
  catalog : @sound.Catalog,
  seen : Set[Int32],
  samples : Array[@sound.Sample],
  visits : Ref[Int32],
  depth : Int32,
) -> Unit raise SourceProblem {
  guard depth <= PATTERN_EXPR_MAX_DEPTH else { raise OverLimit(Nesting(0)) }
  visits.val = add_visits(visits.val, 1)
  guard visits.val <= CONSTRUCTION_LIMIT else {
    raise OverLimit(ConstructionWork(0))
  }
  match node.expr {
    Silence | Sound(Hit(_)) => ()
    Sound(Play(sample, pitch~)) => {
      guard catalog.at(sample.number()) == Some(sample) else {
        raise Mistake(0, "unknown sample '\{sample.name()}'")
      }
      guard !pitch.is_nan() && !pitch.is_inf() else {
        raise Mistake(0, "pitch must be finite")
      }
      if seen.insert_and_check(sample.number()) {
        samples.push(sample)
      }
    }
    Sound(Note(instrument, pitch~)) => {
      guard catalog.instrument_at(instrument.number()) == Some(instrument) else {
        raise Mistake(0, "unknown instrument '\{instrument.name()}'")
      }
      guard !pitch.is_nan() && !pitch.is_inf() else {
        raise Mistake(0, "pitch must be finite")
      }
    }
    Sequence(children) | Stack(children) =>
      for child in children {
        validate_and_collect_samples(
          child,
          catalog,
          seen,
          samples,
          visits,
          depth + 1,
        )
      }
    Rev(child) | Fast(child, _) | Slow(child, _) | Control(child, _, _) =>
      validate_and_collect_samples(
        child,
        catalog,
        seen,
        samples,
        visits,
        depth + 1,
      )
    Compiled(expr, _) =>
      validate_compiled_expr(expr, catalog, seen, samples, visits, depth + 1)
  }
}

///|
fn prepare_direct_pattern(
  pattern : @score.Pattern,
  catalog : @sound.Catalog,
) -> DirectScore raise SourceProblem {
  let node = require_pattern_node(pattern)
  let seen : Set[Int32] = Set([])
  let samples : Array[@sound.Sample] = []
  let visits = Ref(0)
  validate_and_collect_samples(node, catalog, seen, samples, visits, 0)
  {
    body: Pattern(node),
    info: {
      layout: Loop,
      bpm: DEFAULT_BPM,
      delay: DelayConfig::default(),
      master: MasterConfig::default(),
      outline: [],
      sources: Direct(samples),
      warnings: [],
    },
  }
}

///|
fn prepare_direct_song(
  song : @song.Song[@score.Pattern],
  repeat : Bool,
  catalog : @sound.Catalog,
) -> DirectScore raise SourceProblem {
  let expr_song = song.map(require_pattern_node)
  let seen : Set[Int32] = Set([])
  let samples : Array[@sound.Sample] = []
  let visits = Ref(0)
  let visited_sections : Array[@song.Section[@score.PatternNode]] = []
  let outline : Array[PartOutline] = []
  for occurrence in expr_song.occurrences() {
    let section = occurrence.section()
    if !visited_sections.iter().any(s => same_section_body(s, section)) {
      visited_sections.push(section)
      for layer in section.layers() {
        validate_and_collect_samples(
          layer.content(),
          catalog,
          seen,
          samples,
          visits,
          0,
        )
      }
    }
    outline.push({
      id: occurrence.id(),
      name: occurrence.id().value(),
      section: section.id().value(),
      span: occurrence.span(),
    })
  }
  {
    body: Arrangement(expr_song, repeat),
    info: {
      layout: Song(expr_song.duration(), repeat~),
      bpm: expr_song.bpm().unwrap_or(DEFAULT_BPM),
      delay: DelayConfig::default(),
      master: MasterConfig::default(),
      outline,
      sources: Direct(samples),
      warnings: [],
    },
  }
}

///|
fn ScoreWriter::write_compiled_expr(
  self : ScoreWriter,
  expr : @score.CompiledExpr,
  counters : Map[String, Int32],
  memo : Array[(@score.CompiledExpr, WrittenNode)],
) -> WrittenNode raise SourceProblem {
  if memo.search_by(entry => physical_equal(entry.0, expr)) is Some(index) {
    return memo[index].1
  }
  fn name(kind : String, value : String) -> String {
    atom_name(counters, kind, value)
  }
  fn write_child(
    child : @score.CompiledExpr,
  ) -> WrittenNode raise SourceProblem {
    self.write_compiled_expr(child, counters, memo)
  }
  let written = match expr {
    Silence => self.emit(Silence(name("silence", "~")), 0)
    Hit(drum) => self.emit(Hit(drum, None, name("sound", drum.name())), 0)
    Sample(sample) =>
      self.emit(Sample(sample, None, name("sound", sample.name())), 0)
    Note(pitch) => self.emit(Note(pitch, None, name("note", "\{pitch}")), 0)
    Chord(notes) => {
      let arr = notes.to_owned()
      self.emit(
        Chord(arr, None, name("chord", arr.map(n => n.to_string()).join(":"))),
        0,
      )
    }
    VoiceInstrument(instrument) =>
      self.emit(
        Voice(Instrument(instrument), name("instrument", instrument.name())),
        0,
      )
    VoiceSample(sample) =>
      self.emit(Voice(Sample(sample), name("instrument", sample.name())), 0)
    Number(key, value) =>
      self.emit(Number(key, value, name("control", "\{key}:\{value}")), 0)
    SliceIndex(count, index) =>
      self.emit(SliceIndex(count, index, name("slice", "\{count}:\{index}")), 0)
    Signal(key, shape, low, high, rate) => {
      let signal : MiniSignal = {
        shape: signal_shape_to_mini_shape(shape),
        low,
        high,
        rate,
        span: None,
      }
      self.emit(
        Signal(
          key,
          signal,
          None,
          name("signal", "\{key}:\{signal.signature()}"),
        ),
        0,
      )
    }
    Sequence(children) => self.emit(Sequence(children.map(write_child)), 0)
    Stack(children) => self.emit(Stack(children.map(write_child)), 0)
    Weighted(slots) => self.emit(Weighted(slots.map(write_child)), 0)
    Rev(child) => self.emit(Rev(write_child(child)), 0)
    Fast(child, scale) => self.emit(Fast(write_child(child), scale), 0)
    Slow(child, scale) => self.emit(Slow(write_child(child), scale), 0)
    Iter(child, cycles) => self.emit(Iter(write_child(child), cycles), 0)
    Ply(child, count) => self.emit(Ply(write_child(child), count), 0)
    Euclid(child, pulses, steps, rotation) => {
      let rhythm = @rhythm.Rhythm::euclid(pulses~, steps~, rotation~) catch {
        _ => abort("validated euclidean rhythm")
      }
      self.emit(Euclid(write_child(child), rhythm), 0)
    }
    Degrade(child, p, draw) =>
      self.emit(Degrade(write_child(child), p, draw), 0)
    Every(base, changed, cycles) =>
      self.emit(Every(write_child(base), write_child(changed), cycles), 0)
    Jux(base, changed) =>
      self.emit(Jux(write_child(base), write_child(changed)), 0)
    Instruments(base, voices) =>
      self.emit(Instruments(write_child(base), write_child(voices)), 0)
    Slice(base, indices, count) =>
      self.emit(Slice(write_child(base), write_child(indices), count), 0)
    Scalar(child, key, value) =>
      self.emit(Scalar(write_child(child), key, value), 0)
    ControlPattern(base, values, key) =>
      self.emit(Control(write_child(base), write_child(values), key), 0)
  }
  memo.push((expr, written))
  written
}

///|
fn ScoreWriter::write_pattern_node(
  self : ScoreWriter,
  node : @score.PatternNode,
  counters : Map[String, Int32],
  compiled_memo : Array[(@score.CompiledExpr, WrittenNode)],
) -> WrittenNode raise SourceProblem {
  fn name(kind : String, value : String) -> String {
    atom_name(counters, kind, value)
  }
  fn write_child(
    child : @score.PatternNode,
  ) -> WrittenNode raise SourceProblem {
    self.write_pattern_node(child, counters, compiled_memo)
  }
  match node.expr {
    Silence => self.emit(Silence(name("silence", "~")), 0)
    Sound(Hit(drum)) =>
      self.emit(Hit(drum, None, name("sound", drum.name())), 0)
    Sound(Play(sample, pitch~)) =>
      if pitch == sample.root_pitch().midi() {
        self.emit(Sample(sample, None, name("sound", sample.name())), 0)
      } else {
        let note = self.emit(Note(pitch, None, name("note", "\{pitch}")), 0)
        let voice = self.emit(
          Voice(Sample(sample), name("instrument", sample.name())),
          0,
        )
        self.emit(Instruments(note, voice), 0)
      }
    Sound(Note(instrument, pitch~)) => {
      let note = self.emit(Note(pitch, None, name("note", "\{pitch}")), 0)
      if instrument == @sound.Instrument::default() {
        note
      } else {
        let voice = self.emit(
          Voice(Instrument(instrument), name("instrument", instrument.name())),
          0,
        )
        self.emit(Instruments(note, voice), 0)
      }
    }
    Sequence(children) => self.emit(Sequence(children.map(write_child)), 0)
    Stack(children) => self.emit(Stack(children.map(write_child)), 0)
    Rev(child) => self.emit(Rev(write_child(child)), 0)
    Fast(child, scale) => self.emit(Fast(write_child(child), scale), 0)
    Slow(child, scale) => self.emit(Slow(write_child(child), scale), 0)
    Control(child, key, value) =>
      self.emit(Scalar(write_child(child), key, value), 0)
    Compiled(expr, _) => self.write_compiled_expr(expr, counters, compiled_memo)
  }
}

///|
fn ScoreWriter::write_direct(
  self : ScoreWriter,
  direct : DirectScore,
  live~ : Bool = true,
) -> MusicGraph? raise SourceProblem {
  self.write_header(direct.info, 0, live~)
  // No text source epoch for programmatic scores.
  self.pair(0L, 0)
  let counters : Map[String, Int32] = Map([])
  let compiled_memo : Array[(@score.CompiledExpr, WrittenNode)] = []
  let remaining = Ref(SLOT_MEMBER_LIMIT)
  match direct.body {
    Pattern(node) => {
      let root = self.write_pattern_node(node, counters, compiled_memo)
      check_projection_node(root, 0, 0, remaining)
      Some(self.project_loop(root, 0, live~))
    }
    Arrangement(song, repeat) => {
      self.project_arrangement_with(
        song,
        repeat,
        section => {
          let layers = section.layers()
          if layers.length() == 1 {
            self.write_pattern_node(
              layers[0].content(),
              counters,
              compiled_memo,
            )
          } else {
            self.emit(
              Stack(
                layers.map(layer => {
                  self.write_pattern_node(
                    layer.content(),
                    counters,
                    compiled_memo,
                  )
                }),
              ),
              0,
            )
          }
        },
        root => check_projection_node(root, 1, 0, remaining),
        0,
      )
      None
    }
  }
}
