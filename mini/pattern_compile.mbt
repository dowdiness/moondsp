///|
/// Maximum recursion depth when lowering a programmatic `@score.Pattern`.
const PATTERN_EXPR_MAX_DEPTH : Int32 = 128

///|
priv enum ComposedBody {
  Pattern(@score.PatternExpr)
  Arrangement(@song.Song[@score.PatternExpr], Bool)
}

///|
priv struct ComposedScore {
  body : ComposedBody
  info : ScoreInfo
}

///|
fn[W, L] lower_notation_to_pattern_tree(
  syntax : NotationSyntax[W],
  word : (W, MiniSpan) -> L raise?,
) -> @score.PatternTree[L] raise? {
  // Zero-pulse rhythms erase their operand without shifting the ordinal of
  // later identical atoms.
  fn discard(s : NotationStep[W]) -> Unit raise? {
    match s.body {
      Rest(_) => ()
      Word(w, span) => ignore(word(w, span))
      Group(group, _) =>
        for layer in group {
          for child in layer.steps.all() {
            discard(child)
          }
        }
    }
  }
  fn layers(items : Array[NotationLayer[W]]) -> @score.PatternTree[L] raise? {
    fn step(s : NotationStep[W]) -> @score.PatternTree[L] raise? {
      fn lower(count : Int32) -> @score.PatternTree[L] raise? {
        if count == 0 {
          return match s.body {
            Rest(_) => Combine(Silence)
            Word(w, span) => Leaf(word(w, span))
            Group(group, _) => layers(group)
          }
        }
        let modifier = s.modifiers[count - 1]
        match modifier.kind {
          Euclid(Some(rhythm), ..) => Combine(Euclid(lower(count - 1), rhythm))
          Euclid(None, ..) => {
            discard(s)
            Combine(Silence)
          }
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
  word : (W, MiniSpan) -> @score.PatternExpr raise?,
) -> @score.PatternExpr raise? {
  lower_notation_to_pattern_tree(syntax, word).fold(leaf=expr => expr, combine=s => {
    @score.PatternExpr(Combine(s))
  })
}

///|
/// Lower resolved Mini expressions directly into the unified `@score.PatternExpr`
/// DAG, optionally populating `@score.SourceAnchors` with exact source atoms,
/// literal frames, signal origins, and reference bindings for tracked lowering.
fn lower_to_pattern_expr(
  expressions : Array[ResolvedMiniExpr],
  live : FixedArray[Bool],
  origins? : ScoreOrigins,
) -> (Map[Int32, @score.PatternExpr], @score.SourceAnchors?) raise SourceProblem {
  let counters : Map[String, Int32] = Map([])
  let nodes : Map[Int32, @score.PatternExpr] = Map([])
  let anchors = origins.map(_ => @score.SourceAnchors())

  fn attach_atom(
    expr : @score.PatternExpr,
    span : MiniSpan,
  ) -> @score.PatternExpr {
    if (origins, anchors) is (Some(origins), Some(anchors)) {
      if origins.atoms.get(span.start) is Some(atom) {
        anchors.attach_atom(expr, atom)
      }
    }
    expr
  }

  fn attach_frame(
    expr : @score.PatternExpr,
    span : MiniSpan,
  ) -> @score.PatternExpr {
    if (origins, anchors) is (Some(origins), Some(anchors)) {
      if origins.frames.get(span.start) is Some(frame) {
        anchors.attach_frame(expr, frame)
      }
    }
    expr
  }

  fn attach_leaf_id(
    expr : @score.PatternExpr,
    kind : String,
    value : String,
  ) -> @score.PatternExpr raise SourceProblem {
    if anchors is Some(anchors) {
      let id = @identity.PatternNodeId::from_string(
        atom_name(counters, kind, value),
      ) catch {
        _ => raise Internal("invalid leaf node id")
      }
      anchors.attach_node_id(expr, id)
    }
    expr
  }

  for i, expr in expressions {
    if !live[i] {
      continue
    }
    let lowered : @score.PatternExpr = match expr.node {
      Silence =>
        attach_leaf_id(@score.PatternExpr(Combine(Silence)), "rest", "silence")
      Sounds(syntax) => {
        let literal = lower_notation_to_pattern_expr(syntax, (sound, span) => {
          let leaf = match sound {
            Drum(drum) => @score.PatternExpr(Hit(drum))
            Sample(sample) => @score.PatternExpr(Sample(sample))
          }
          attach_atom(attach_leaf_id(leaf, "sound", sound.name()), span)
        })
        attach_frame(literal, syntax.content)
      }
      Notes(syntax) => {
        let literal = lower_notation_to_pattern_expr(syntax, (pitch, span) => {
          attach_atom(
            attach_leaf_id(
              @score.PatternExpr(Note(pitch.midi)),
              "note",
              pitch.text,
            ),
            span,
          )
        })
        attach_frame(literal, syntax.content)
      }
      Chords(syntax) => {
        let literal = lower_notation_to_pattern_expr(syntax, (chord, span) => {
          attach_atom(
            attach_leaf_id(
              @score.PatternExpr(Chord(ReadOnlyArray::from_array(chord.notes))),
              "chord",
              chord.name,
            ),
            span,
          )
        })
        attach_frame(literal, syntax.content)
      }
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
        let node = @score.PatternExpr(
          Reference(id, nodes[definition.body.0], label=Some(name)),
        )
        if (origins, anchors) is (Some(origins), Some(anchors)) {
          let edge = origins.references[expr.span.start]
          let binding = @score.ReferenceBinding(
            definition_id=edge.definition,
            reference=edge.reference,
            binding=edge.binding,
          ) catch {
            _ =>
              raise Internal(
                "exact reference epoch mismatch at \{expr.span.start}",
              )
          }
          anchors.attach_binding(node, binding)
        }
        node
      }
      Instruments(NoteExpr(base), syntax) => {
        let voices : @score.PatternTree[@score.VoiceLeaf] = lower_notation_to_pattern_tree(
          syntax,
          (voice, _) => {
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
            let indices = lower_notation_to_pattern_tree(syntax, (index, _) =>
              index)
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
              (n, _) => Value(n.value),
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
            let node = @score.PatternExpr(ModulateControl(base, provider, key))
            if (origins, anchors) is (Some(origins), Some(anchors)) {
              if signal.span.bind(span => origins.atoms.get(span.start))
                is Some(atom) {
                anchors.attach_signal(node, atom)
              }
            }
            node
          }
        }
      }
    }
    nodes[i] = lowered
  }
  (nodes, anchors)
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
    Reference(_, child, ..) | SetControl(child, _) => visit_child(child)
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
  expr : @score.PatternExpr,
  seen : Set[Int32],
  samples : Array[@sound.Sample],
) -> Unit {
  expr.each_heard_sample(sample => {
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
  let expr = pattern.expr()
  let seen : Set[Int32] = Set([])
  let samples : Array[@sound.Sample] = []
  let visits = Ref(0)
  validate_pattern_expr(expr, catalog, visits, 0)
  collect_heard_samples(expr, seen, samples)
  {
    body: Pattern(expr),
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
  let expr_song = song.map(@score.Pattern::expr)
  let seen : Set[Int32] = Set([])
  let samples : Array[@sound.Sample] = []
  let visits = Ref(0)
  let visited_sections : Array[@song.Section[@score.PatternExpr]] = []
  let outline : Array[PartOutline] = []
  for occurrence in expr_song.occurrences() {
    let section = occurrence.section()
    if !visited_sections.iter().any(s => same_section_body(s, section)) {
      visited_sections.push(section)
      for layer in section.layers() {
        let expr = layer.content()
        validate_pattern_expr(expr, catalog, visits, 0)
        collect_heard_samples(expr, seen, samples)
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
fn ScoreWriter::write_pattern_structure(
  self : ScoreWriter,
  structure : @score.PatternStructure[WrittenNode],
  counters : Map[String, Int32],
) -> WrittenNode raise SourceProblem {
  match structure {
    Silence => self.emit(Silence(atom_name(counters, "silence", "~")), 0)
    Sequence(children) => self.emit(Sequence(children.iter().collect()), 0)
    Stack(children) => self.emit(Stack(children.iter().collect()), 0)
    Weighted(slots) => self.emit(Weighted(slots), 0)
    Reverse(child) => self.emit(Rev(child), 0)
    Fast(child, scale) => self.emit(Fast(child, scale), 0)
    Slow(child, scale) => self.emit(Slow(child, scale), 0)
    Iter(child, cycles) => self.emit(Iter(child, cycles), 0)
    Ply(child, count) => self.emit(Ply(child, count), 0)
    Euclid(child, rhythm) => self.emit(Euclid(child, rhythm), 0)
    Degrade(child, p, draw) => self.emit(Degrade(child, p, draw), 0)
    Every(base, changed, cycles) => self.emit(Every(base, changed, cycles), 0)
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
      self.write_pattern_structure(
        structure.map(child => {
          self.write_pattern_tree(child, counters, memo, write_leaf)
        }),
        counters,
      )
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
      self.write_pattern_structure(structure.map(write_child), counters)
    Reference(_, target, ..) => write_child(target)
    Hit(drum) => self.emit(Hit(drum, None, name("sound", drum.name())), 0)
    Sample(sample) =>
      self.emit(Sample(sample, None, name("sound", sample.name())), 0)
    Note(pitch) => self.emit(Note(pitch, None, name("note", "\{pitch}")), 0)
    Chord(notes) => {
      let arr = notes.iter().collect()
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
    Pattern(expr) => Loop(self.write_pattern_expr(expr, counters, memo), 0)
    Arrangement(song, repeat) =>
      Arrangement(
        collect_written_arrangement(song, repeat, section => {
          let layers = section.layers()
          let root = if layers.length() == 1 {
            self.write_pattern_expr(layers[0].content(), counters, memo)
          } else {
            self.emit(
              Stack(
                layers.map(layer => {
                  self.write_pattern_expr(layer.content(), counters, memo)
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
