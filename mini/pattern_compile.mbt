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
fn[W, L] lower_notation_to_pattern_tree(
  syntax : NotationSyntax[W],
  word : (W) -> L,
) -> @score.PatternTree[L] {
  fn layers(items : Array[NotationLayer[W]]) -> @score.PatternTree[L] {
    fn step(s : NotationStep[W]) -> @score.PatternTree[L] {
      fn lower(count : Int32) -> @score.PatternTree[L] {
        if count == 0 {
          return match s.body {
            Rest(_) => Combine(Silence)
            Word(w, _) => Leaf(word(w))
            Group(group, _) => layers(group)
          }
        }
        let modifier = s.modifiers[count - 1]
        match modifier.kind {
          Euclid(Some(rhythm), ..) => Combine(Euclid(lower(count - 1), rhythm))
          Euclid(None, ..) => Combine(Silence)
          Repeat(n) =>
            Combine(Fast(lower(count - 1), @pattern.TimeScale::whole(n)))
          Slow(n) =>
            Combine(Slow(lower(count - 1), @pattern.TimeScale::whole(n)))
          Degrade(draw~) =>
            Combine(Degrade(lower(count - 1), notation_drop, Some(draw)))
        }
      }
      lower(s.modifiers.length())
    }
    let nodes = items.map(layer => {
      match layer.steps {
        EqualSlots([only]) => step(only)
        EqualSlots(steps) =>
          Combine(Sequence(ReadOnlyArray::from_array(steps.map(step))))
        RelativeDurations(slots) => Combine(Weighted(slots.map(step)))
      }
    })
    match nodes {
      [only] => only
      _ => Combine(Stack(ReadOnlyArray::from_array(nodes)))
    }
  }
  layers(syntax.layers)
}

///|
fn[W] lower_notation_to_pattern_expr(
  syntax : NotationSyntax[W],
  word : (W) -> @score.PatternExpr,
) -> @score.PatternExpr {
  lower_notation_to_pattern_tree(syntax, word).fold(leaf=expr => expr, combine=s => {
    @score.PatternExpr(Combine(s))
  })
}

///|
/// Lower resolved Mini expressions directly into the unified `@score.PatternExpr`
/// DAG so parsed patterns and songs keep exact parse-time semantics (modifiers,
/// voiced chords, bindings, and catalog-resolved samples) without re-parsing.
fn lower_to_pattern_expr(
  expressions : Array[ResolvedMiniExpr],
  live : FixedArray[Bool],
) -> Map[Int32, @score.PatternExpr] raise SourceProblem {
  let counters : Map[String, Int32] = Map([])
  let nodes : Map[Int32, @score.PatternExpr] = Map([])
  for i, expr in expressions {
    if !live[i] {
      continue
    }
    let lowered : @score.PatternExpr = match expr.node {
      Silence => @score.PatternExpr(Combine(Silence))
      Sounds(syntax) =>
        lower_notation_to_pattern_expr(syntax, sound => {
          match sound {
            Drum(drum) => @score.PatternExpr(Hit(drum))
            Sample(sample) => @score.PatternExpr(Sample(sample))
          }
        })
      Notes(syntax) =>
        lower_notation_to_pattern_expr(syntax, pitch => {
          @score.PatternExpr(Note(pitch.midi))
        })
      Chords(syntax) =>
        lower_notation_to_pattern_expr(syntax, chord => {
          @score.PatternExpr(Chord(ReadOnlyArray::from_array(chord.notes)))
        })
      Stack(children) =>
        @score.PatternExpr(
          Combine(
            Stack(
              ReadOnlyArray::from_array(children.map(child => nodes[child.0])),
            ),
          ),
        )
      Reference(name, definition) => {
        let id = @identity.PatternNodeId::from_string(
          atom_name(counters, "binding", name),
        ) catch {
          _ => raise Internal("invalid binding node id")
        }
        @score.PatternExpr(Reference(id, nodes[definition.body.0]))
      }
      Instruments(NoteExpr(base), syntax) => {
        let voices : @score.PatternTree[@score.VoiceLeaf] = lower_notation_to_pattern_tree(
          syntax,
          voice => {
            match voice {
              Instrument(inst) => Instrument(inst)
              Sample(sample) => Sample(sample)
            }
          },
        )
        @score.PatternExpr(Instruments(nodes[base.0], voices))
      }
      Apply(id, transform) => {
        let base = nodes[id.0]
        match transform {
          Timing(timing) =>
            match timing {
              Fast(scale) => @score.PatternExpr(Combine(Fast(base, scale)))
              Slow(scale) => @score.PatternExpr(Combine(Slow(base, scale)))
              Rev => @score.PatternExpr(Combine(Reverse(base)))
              Iter(n) => @score.PatternExpr(Combine(Iter(base, n)))
              Ply(n) => @score.PatternExpr(Combine(Ply(base, n)))
            }
          Degrade(p) => @score.PatternExpr(Combine(Degrade(base, p, None)))
          Every(n, changed) =>
            @score.PatternExpr(Combine(Every(base, nodes[changed.0], n)))
          Jux(changed) => @score.PatternExpr(Jux(base, nodes[changed.0]))
          Slice(count, syntax) => {
            let indices = lower_notation_to_pattern_tree(syntax, index => index)
            @score.PatternExpr(Slice(base, indices, count))
          }
          Control(key, Number(value)) => {
            let setting = @pattern.ControlSetting(key, value) catch {
              error => raise Mistake(0, Show::to_string(error))
            }
            @score.PatternExpr(SetControl(base, setting))
          }
          Control(key, Steps(syntax)) => {
            let values : @score.PatternTree[@score.ControlInput] = lower_notation_to_pattern_tree(
              syntax,
              n => Value(n.value),
            )
            @score.PatternExpr(ModulateControl(base, values, key))
          }
          Control(key, Signal(signal)) => {
            let provider : @score.PatternTree[@score.ControlInput] = Leaf(
              Signal(
                signal.shape,
                low=signal.low,
                high=signal.high,
                rate=signal.rate,
              ),
            )
            @score.PatternExpr(ModulateControl(base, provider, key))
          }
        }
      }
    }
    nodes[i] = lowered
  }
  nodes
}

///|
fn[L] validate_pattern_tree(
  tree : @score.PatternTree[L],
  validate_leaf : (L) -> Unit raise SourceProblem,
  visits : Ref[Int32],
  depth : Int32,
) -> Unit raise SourceProblem {
  guard depth <= PATTERN_EXPR_MAX_DEPTH else { raise OverLimit(Nesting(0)) }
  visits.val = add_visits(visits.val, 1)
  guard visits.val <= CONSTRUCTION_LIMIT else {
    raise OverLimit(ConstructionWork(0))
  }
  match tree {
    Leaf(leaf) => validate_leaf(leaf)
    Combine(structure) =>
      structure.each_child(child => {
        validate_pattern_tree(child, validate_leaf, visits, depth + 1)
      })
  }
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
  match expr.kind {
    Hit(_) | Chord(_) => ()
    Note(pitch) => {
      guard !pitch.is_nan() && !pitch.is_inf() else {
        raise Mistake(0, "pitch must be finite")
      }
    }
    Sample(sample) => {
      guard catalog.sample_at(sample.number()) == Some(sample) else {
        raise Mistake(0, "unknown sample '\{sample.name()}'")
      }
    }
    Combine(structure) => structure.each_child(visit_child)
    Reference(_, child) | SetControl(child, _) => visit_child(child)
    Jux(left, right) => {
      visit_child(left)
      visit_child(right)
    }
    Instruments(base, voices) => {
      visit_child(base)
      validate_pattern_tree(
        voices,
        leaf => {
          match leaf {
            Instrument(instrument) => {
              guard catalog.instrument_at(instrument.number()) ==
                Some(instrument) else {
                raise Mistake(0, "unknown instrument '\{instrument.name()}'")
              }
            }
            Sample(sample) => {
              guard catalog.sample_at(sample.number()) == Some(sample) else {
                raise Mistake(0, "unknown sample '\{sample.name()}'")
              }
            }
          }
        },
        visits,
        depth + 1,
      )
    }
    Slice(base, indices, _) => {
      visit_child(base)
      validate_pattern_tree(indices, _ => (), visits, depth + 1)
    }
    ModulateControl(base, values, _) => {
      visit_child(base)
      validate_pattern_tree(values, _ => (), visits, depth + 1)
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
      sources: Composed(samples),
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
      sources: Composed(samples),
      warnings: [],
    },
  }
}

///|
/// Shared memoization key for all `Silence` leaves in a composed score so
/// freshly allocated `@score.rest()` nodes reuse a single emitted silence node
/// without changing `PatternExpr`'s reference-identity semantics.
let composed_silence_key : @score.PatternExpr = @score.PatternExpr(
  Combine(Silence),
)

///|
fn[N] ScoreWriter::write_pattern_structure(
  self : ScoreWriter,
  structure : @score.PatternStructure[N],
  counters : Map[String, Int32],
  write_child : (N) -> WrittenNode raise SourceProblem,
) -> WrittenNode raise SourceProblem {
  match structure {
    Silence => self.emit(Silence(atom_name(counters, "silence", "~")), 0)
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
    Reverse(child) => self.emit(Rev(write_child(child)), 0)
    Fast(child, scale) => self.emit(Fast(write_child(child), scale), 0)
    Slow(child, scale) => self.emit(Slow(write_child(child), scale), 0)
    Iter(child, cycles) => self.emit(Iter(write_child(child), cycles), 0)
    Ply(child, count) => self.emit(Ply(write_child(child), count), 0)
    Euclid(child, rhythm) => self.emit(Euclid(write_child(child), rhythm), 0)
    Degrade(child, p, draw) =>
      self.emit(Degrade(write_child(child), p, draw), 0)
    Every(base, changed, cycles) =>
      self.emit(Every(write_child(base), write_child(changed), cycles), 0)
  }
}

///|
fn[L] ScoreWriter::write_pattern_tree(
  self : ScoreWriter,
  tree : @score.PatternTree[L],
  counters : Map[String, Int32],
  memo : Map[@score.PatternExpr, WrittenNode],
  write_leaf : (L) -> WrittenNode raise SourceProblem,
) -> WrittenNode raise SourceProblem {
  match tree {
    Leaf(leaf) => write_leaf(leaf)
    Combine(Silence) =>
      self.write_pattern_expr(composed_silence_key, counters, memo)
    Combine(structure) =>
      self.write_pattern_structure(structure, counters, child => {
        self.write_pattern_tree(child, counters, memo, write_leaf)
      })
  }
}

///|
fn ScoreWriter::write_pattern_expr(
  self : ScoreWriter,
  expr : @score.PatternExpr,
  counters : Map[String, Int32],
  memo : Map[@score.PatternExpr, WrittenNode],
) -> WrittenNode raise SourceProblem {
  let key = if expr.kind is Combine(Silence) {
    composed_silence_key
  } else {
    expr
  }
  if memo.get(key) is Some(written) {
    return written
  }
  fn name(kind : String, value : String) -> String {
    atom_name(counters, kind, value)
  }
  fn write_child(
    child : @score.PatternExpr,
  ) -> WrittenNode raise SourceProblem {
    self.write_pattern_expr(child, counters, memo)
  }
  let written = match expr.kind {
    Combine(structure) =>
      self.write_pattern_structure(structure, counters, write_child)
    Reference(_, target) => write_child(target)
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
    Jux(base, changed) =>
      self.emit(Jux(write_child(base), write_child(changed)), 0)
    Instruments(base, voices) => {
      let base_node = write_child(base)
      let voices_node = self.write_pattern_tree(voices, counters, memo, leaf => {
        match leaf {
          Instrument(instrument) =>
            self.emit(
              Voice(
                Instrument(instrument),
                name("instrument", instrument.name()),
              ),
              0,
            )
          Sample(sample) =>
            self.emit(
              Voice(Sample(sample), name("instrument", sample.name())),
              0,
            )
        }
      })
      self.emit(Instruments(base_node, voices_node), 0)
    }
    Slice(base, indices, count) => {
      let base_node = write_child(base)
      let indices_node = self.write_pattern_tree(indices, counters, memo, index => {
        self.emit(
          SliceIndex(count, index, name("slice", "\{count}:\{index}")),
          0,
        )
      })
      self.emit(Slice(base_node, indices_node, count), 0)
    }
    SetControl(child, setting) =>
      self.emit(Scalar(write_child(child), setting.key(), setting.value()), 0)
    ModulateControl(base, values, key) => {
      let base_node = write_child(base)
      let values_node = self.write_pattern_tree(values, counters, memo, leaf => {
        match leaf {
          Value(value) =>
            self.emit(Number(key, value, name("control", "\{key}:\{value}")), 0)
          Signal(shape, low~, high~, rate~) => {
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
        }
      })
      self.emit(Control(base_node, values_node, key), 0)
    }
  }
  memo.set(key, written)
  written
}

///|
fn ScoreWriter::write_composed(
  self : ScoreWriter,
  composed : ComposedScore,
  live~ : Bool = true,
) -> WrittenScore raise SourceProblem {
  self.write_header(composed.info, 0, live~)
  // No text source epoch for programmatic scores.
  self.pair(0L, 0)
  let counters : Map[String, Int32] = Map([])
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let body : WrittenBody = match composed.body {
    Pattern(node) => Loop(self.write_pattern_expr(node.expr, counters, memo), 0)
    Arrangement(song, repeat) =>
      Arrangement(
        collect_written_arrangement(song, repeat, section => {
          let layers = section.layers()
          let root = if layers.length() == 1 {
            self.write_pattern_expr(layers[0].content().expr, counters, memo)
          } else {
            self.emit(
              Stack(
                layers.map(layer => {
                  self.write_pattern_expr(layer.content().expr, counters, memo)
                }),
              ),
              0,
            )
          }
          (root, 0)
        }),
      )
  }
  let written : WrittenScore = { body, at: 0, }
  written.check_projection_size()
  written
}
