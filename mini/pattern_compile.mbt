///|
/// Maximum recursion depth when lowering a programmatic `@score.Pattern`.
const PATTERN_EXPR_MAX_DEPTH : Int32 = 128

///|
priv enum ComposedBody {
  Pattern(@score.PatternNode)
  Arrangement(@song.Song[@score.PatternNode], Bool)
}

///|
priv struct ComposedScore {
  body : ComposedBody
  info : ScoreInfo
}

///|
fn[W] lower_notation_to_pattern_expr(
  syntax : NotationSyntax[W],
  word : (W) -> @score.PatternExpr,
) -> @score.PatternExpr {
  fn layers(items : Array[NotationLayer[W]]) -> @score.PatternExpr {
    fn step(s : NotationStep[W]) -> @score.PatternExpr {
      fn lower(count : Int32) -> @score.PatternExpr {
        if count == 0 {
          return match s.body {
            Rest(_) => Silence
            Word(w, _) => word(w)
            Group(group, _) => layers(group)
          }
        }
        let modifier = s.modifiers[count - 1]
        match modifier.kind {
          Euclid(Some(rhythm), ..) => Euclid(lower(count - 1), rhythm)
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
        EqualSlots(steps) =>
          Sequence(ReadOnlyArray::from_array(steps.map(step)))
        RelativeDurations(slots) => Weighted(slots.map(step))
      }
    })
    if nodes.length() == 1 {
      nodes[0]
    } else {
      Stack(ReadOnlyArray::from_array(nodes))
    }
  }
  layers(syntax.layers)
}

///|
/// Lower resolved Mini expressions directly into the unified `@score.PatternExpr`
/// DAG so parsed patterns and songs keep exact parse-time semantics (modifiers,
/// voiced chords, bindings, and catalog-resolved samples) without re-parsing.
fn lower_to_pattern_expr(
  expressions : Array[ResolvedMiniExpr],
  live : FixedArray[Bool],
) -> Map[Int32, @score.PatternExpr] raise SourceProblem {
  let nodes : Map[Int32, @score.PatternExpr] = Map([])
  for i, expr in expressions {
    if !live[i] {
      continue
    }
    let lowered : @score.PatternExpr = match expr.node {
      Silence => Silence
      Sounds(syntax) =>
        lower_notation_to_pattern_expr(syntax, sound => {
          match sound {
            Drum(drum) => Hit(drum)
            Sample(sample) => Sample(sample)
          }
        })
      Notes(syntax) =>
        lower_notation_to_pattern_expr(syntax, pitch => Note(pitch.midi))
      Chords(syntax) =>
        lower_notation_to_pattern_expr(syntax, chord => {
          Chord(ReadOnlyArray::from_array(chord.notes))
        })
      Stack(children) =>
        Stack(ReadOnlyArray::from_array(children.map(child => nodes[child.0])))
      Reference(_, definition) => nodes[definition.body.0]
      Instruments(NoteExpr(base), syntax) => {
        let voices = lower_notation_to_pattern_expr(syntax, voice => {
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
            let indices = lower_notation_to_pattern_expr(syntax, index => {
              SliceIndex(count, index)
            })
            Slice(base, indices, count)
          }
          Control(key, Number(value)) => {
            let setting = @pattern.ControlSetting(key, value) catch {
              error => raise Mistake(0, Show::to_string(error))
            }
            Scalar(base, setting)
          }
          Control(key, Steps(syntax)) => {
            let values = lower_notation_to_pattern_expr(syntax, n => {
              Number(key, n.value)
            })
            ControlPattern(base, values, key)
          }
          Control(key, Signal(signal)) => {
            let provider : @score.PatternExpr = Signal(
              key,
              signal.shape,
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
/// Validate catalog membership, pitch finiteness, and construction limits.
fn validate_pattern_expr(
  expr : @score.PatternExpr,
  catalog : @sound.Catalog,
  visits : Ref[Int32],
  depth : Int32,
) -> Unit raise SourceProblem {
  guard depth <= PATTERN_EXPR_MAX_DEPTH else { raise OverLimit(Nesting(0)) }
  visits.val = add_visits(visits.val, 1)
  guard visits.val <= CONSTRUCTION_LIMIT else {
    raise OverLimit(ConstructionWork(0))
  }
  fn visit_child(child : @score.PatternExpr) -> Unit raise SourceProblem {
    validate_pattern_expr(child, catalog, visits, depth + 1)
  }
  match expr {
    Silence
    | Hit(_)
    | Chord(_)
    | Number(_, _)
    | SliceIndex(_, _)
    | Signal(_, _, _, _, _) => ()
    Note(pitch) => {
      guard !pitch.is_nan() && !pitch.is_inf() else {
        raise Mistake(0, "pitch must be finite")
      }
    }
    Sample(sample) | VoiceSample(sample) => {
      guard catalog.at(sample.number()) == Some(sample) else {
        raise Mistake(0, "unknown sample '\{sample.name()}'")
      }
    }
    VoiceInstrument(instrument) => {
      guard catalog.instrument_at(instrument.number()) == Some(instrument) else {
        raise Mistake(0, "unknown instrument '\{instrument.name()}'")
      }
    }
    Sequence(children) | Stack(children) =>
      for child in children {
        visit_child(child)
      }
    Weighted(slots) =>
      for child in slots.members() {
        visit_child(child)
      }
    Rev(child)
    | Fast(child, _)
    | Slow(child, _)
    | Iter(child, _)
    | Ply(child, _)
    | Euclid(child, _)
    | Degrade(child, _, _)
    | Scalar(child, _) => visit_child(child)
    Every(left, right, _)
    | Jux(left, right)
    | Instruments(left, right)
    | Slice(left, right, _)
    | ControlPattern(left, right, _) => {
      visit_child(left)
      visit_child(right)
    }
  }
}

///|
fn collect_heard_samples(
  node : @score.PatternNode,
  seen : Set[Int32],
  samples : Array[@sound.Sample],
) -> Unit {
  node.each_heard_sample(sample => {
    if seen.insert_and_check(sample.number()) {
      samples.push(sample)
    }
  })
}

///|
fn prepare_pattern(
  pattern : @score.Pattern,
  catalog : @sound.Catalog,
) -> ComposedScore raise SourceProblem {
  let node = pattern.node()
  let seen : Set[Int32] = Set([])
  let samples : Array[@sound.Sample] = []
  let visits = Ref(0)
  validate_pattern_expr(node.expr, catalog, visits, 0)
  collect_heard_samples(node, seen, samples)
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
fn prepare_song(
  song : @song.Song[@score.Pattern],
  repeat : Bool,
  catalog : @sound.Catalog,
) -> ComposedScore raise SourceProblem {
  let node_song = song.map(@score.Pattern::node)
  let seen : Set[Int32] = Set([])
  let samples : Array[@sound.Sample] = []
  let visits = Ref(0)
  let visited_sections : Array[@song.Section[@score.PatternNode]] = []
  let outline : Array[PartOutline] = []
  for occurrence in node_song.occurrences() {
    let section = occurrence.section()
    if !visited_sections.iter().any(s => same_section_body(s, section)) {
      visited_sections.push(section)
      for layer in section.layers() {
        let node = layer.content()
        validate_pattern_expr(node.expr, catalog, visits, 0)
        collect_heard_samples(node, seen, samples)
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
    body: Arrangement(node_song, repeat),
    info: {
      layout: Song(node_song.duration(), repeat~),
      bpm: node_song.bpm().unwrap_or(DEFAULT_BPM),
      delay: DelayConfig::default(),
      master: MasterConfig::default(),
      outline,
      sources: Direct(samples),
      warnings: [],
    },
  }
}

///|
fn ScoreWriter::write_pattern_expr(
  self : ScoreWriter,
  expr : @score.PatternExpr,
  counters : Map[String, Int32],
  memo : Array[(@score.PatternExpr, WrittenNode)],
) -> WrittenNode raise SourceProblem {
  if memo.search_by(entry => physical_equal(entry.0, expr)) is Some(index) {
    return memo[index].1
  }
  fn name(kind : String, value : String) -> String {
    atom_name(counters, kind, value)
  }
  fn write_child(
    child : @score.PatternExpr,
  ) -> WrittenNode raise SourceProblem {
    self.write_pattern_expr(child, counters, memo)
  }
  let written = match expr {
    Silence => self.emit(Silence(name("silence", "~")), 0)
    Hit(drum) => self.emit(Hit(drum, None, name("sound", drum.name())), 0)
    Sample(sample) =>
      self.emit(Sample(sample, None, name("sound", sample.name())), 0)
    Note(pitch) => self.emit(Note(pitch, None, name("note", "\{pitch}")), 0)
    Chord(notes) => {
      let arr = Array::makei(notes.length(), i => notes[i])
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
      let signal : MiniSignal = { shape, low, high, rate, span: None, }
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
    Sequence(children) =>
      self.emit(
        Sequence(Array::makei(children.length(), i => write_child(children[i]))),
        0,
      )
    Stack(children) =>
      self.emit(
        Stack(Array::makei(children.length(), i => write_child(children[i]))),
        0,
      )
    Weighted(slots) => self.emit(Weighted(slots.map(write_child)), 0)
    Rev(child) => self.emit(Rev(write_child(child)), 0)
    Fast(child, scale) => self.emit(Fast(write_child(child), scale), 0)
    Slow(child, scale) => self.emit(Slow(write_child(child), scale), 0)
    Iter(child, cycles) => self.emit(Iter(write_child(child), cycles), 0)
    Ply(child, count) => self.emit(Ply(write_child(child), count), 0)
    Euclid(child, rhythm) => self.emit(Euclid(write_child(child), rhythm), 0)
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
    Scalar(child, setting) =>
      self.emit(Scalar(write_child(child), setting.key(), setting.value()), 0)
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
  node_memo : Map[@score.PatternNodeId, WrittenNode],
  expr_memo : Array[(@score.PatternExpr, WrittenNode)],
) -> WrittenNode raise SourceProblem {
  if node_memo.get(node.id) is Some(written) {
    return written
  }
  let written = self.write_pattern_expr(node.expr, counters, expr_memo)
  node_memo.set(node.id, written)
  written
}

///|
fn ScoreWriter::write_composed(
  self : ScoreWriter,
  composed : ComposedScore,
  live~ : Bool = true,
) -> MusicGraph? raise SourceProblem {
  self.write_header(composed.info, 0, live~)
  // No text source epoch for programmatic scores.
  self.pair(0L, 0)
  let counters : Map[String, Int32] = Map([])
  let node_memo : Map[@score.PatternNodeId, WrittenNode] = Map([])
  let expr_memo : Array[(@score.PatternExpr, WrittenNode)] = []
  let remaining = Ref(SLOT_MEMBER_LIMIT)
  match composed.body {
    Pattern(node) => {
      let root = self.write_pattern_node(node, counters, node_memo, expr_memo)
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
              node_memo,
              expr_memo,
            )
          } else {
            self.emit(
              Stack(
                layers.map(layer => {
                  self.write_pattern_node(
                    layer.content(),
                    counters,
                    node_memo,
                    expr_memo,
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
