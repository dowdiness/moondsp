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
fn[W, N] fold_notation(
  syntax : NotationSyntax[W],
  rest~ : (MiniSpan) -> N,
  word~ : (W, MiniSpan) -> N raise?,
  combine~ : (@score.PatternStructure[N], MiniSpan) -> N,
) -> N raise? {
  fn layers(items : Array[NotationLayer[W]]) -> N raise? {
    fn step(s : NotationStep[W]) -> N raise? {
      fn lower(count : Int32) -> N raise? {
        if count == 0 {
          return match s.body {
            Rest(span) => rest(span)
            Word(w, span) => word(w, span)
            Group(group, _) => layers(group)
          }
        }
        let modifier = s.modifiers[count - 1]
        let structure : @score.PatternStructure[N] = match modifier.kind {
          Euclid(Some(rhythm), ..) => Euclid(lower(count - 1), rhythm)
          Euclid(None, ..) => Silence
          Repeat(n) => Fast(lower(count - 1), @pattern.TimeScale::whole(n))
          Slow(n) => Slow(lower(count - 1), @pattern.TimeScale::whole(n))
          Degrade(draw~) => Degrade(lower(count - 1), notation_drop, Some(draw))
        }
        combine(structure, modifier.span)
      }
      lower(s.modifiers.length())
    }
    let nodes = items.map(layer => {
      match layer.steps {
        EqualSlots([only]) => step(only)
        EqualSlots(steps) =>
          combine(
            Sequence(ReadOnlyArray::from_array(steps.map(step))),
            layer.span,
          )
        RelativeDurations(slots) =>
          combine(Weighted(slots.map(step)), layer.span)
      }
    })
    match nodes {
      [only] => only
      _ => combine(Stack(ReadOnlyArray::from_array(nodes)), items[0].span)
    }
  }
  layers(syntax.layers)
}

///|
fn[W, L] lower_notation_to_pattern_tree(
  syntax : NotationSyntax[W],
  word : (W, MiniSpan) -> L raise?,
) -> @score.PatternTree[L] raise? {
  fold_notation(
    syntax,
    rest=_ => Combine(Silence),
    word=fn(w, span) raise? { Leaf(word(w, span)) },
    combine=(s, _) => Combine(s),
  )
}

///|
fn[W] lower_notation_to_pattern_expr(
  syntax : NotationSyntax[W],
  word : (W, MiniSpan) -> @score.PatternExpr raise?,
) -> @score.PatternExpr raise? {
  fold_notation(syntax, rest=_ => @score.PatternExpr(Combine(Silence)), word~, combine=(
    s,
    _,
  ) => @score.PatternExpr(Combine(s)))
}

///|
fn semantic_atom_name(kind : String, value : String) -> String {
  "s:\{kind}:\{@identity.encode_name(value)}"
}

///|
fn binding_node_id(
  counters : Map[String, Int32],
  binding : String,
) -> @identity.PatternNodeId raise SourceProblem {
  let occurrence = counters.get(binding).unwrap_or(0)
  counters[binding] = occurrence + 1
  let raw = "s:binding:\{@identity.encode_name(binding)}:\{occurrence}"
  @identity.PatternNodeId::from_string(raw) catch {
    _ => raise Internal("invalid binding node id for \{binding}")
  }
}

///|
priv struct LoweredGraph {
  nodes : Map[Int32, @score.PatternExpr]
  expr_pos : Map[@score.PatternExpr, Int32]
  leaf_spans : Map[@score.PatternExpr, MiniSpan]
  frame_spans : Map[@score.PatternExpr, MiniSpan]
  ref_spans : Map[@score.PatternExpr, MiniSpan]
  signal_spans : Map[@score.PatternExpr, (MiniSpan?, Int32)]
}

///|
fn[W] lower_notation_with_positions(
  syntax : NotationSyntax[W],
  expr_pos : Map[@score.PatternExpr, Int32],
  word : (W, MiniSpan) -> @score.PatternExpr raise?,
) -> @score.PatternExpr raise? {
  fold_notation(
    syntax,
    rest=span => {
      let node = @score.PatternExpr(Combine(Silence))
      expr_pos[node] = span.start
      node
    },
    word=fn(w, span) raise? {
      let node = word(w, span)
      expr_pos[node] = span.start
      node
    },
    combine=(s, span) => {
      let node = @score.PatternExpr(Combine(s))
      expr_pos[node] = span.start
      node
    },
  )
}

///|
fn build_pattern_expr_graph(
  expressions : Array[ResolvedMiniExpr],
  live : FixedArray[Bool],
) -> LoweredGraph raise SourceProblem {
  let binding_counters : Map[String, Int32] = Map([])
  let nodes : Map[Int32, @score.PatternExpr] = Map([])
  let expr_pos : Map[@score.PatternExpr, Int32] = Map([])
  let leaf_spans : Map[@score.PatternExpr, MiniSpan] = Map([])
  let frame_spans : Map[@score.PatternExpr, MiniSpan] = Map([])
  let ref_spans : Map[@score.PatternExpr, MiniSpan] = Map([])
  let signal_spans : Map[@score.PatternExpr, (MiniSpan?, Int32)] = Map([])

  fn record_leaf(
    expr : @score.PatternExpr,
    span : MiniSpan,
  ) -> @score.PatternExpr {
    leaf_spans[expr] = span
    expr
  }

  fn record_frame(expr : @score.PatternExpr, span : MiniSpan) -> Unit {
    frame_spans[expr] = span
  }

  for i, expr in expressions {
    if !live[i] {
      continue
    }
    let at = expr.span.start
    let lowered : @score.PatternExpr = match expr.node {
      Silence => @score.PatternExpr(Combine(Silence))
      Sounds(syntax) => {
        let literal = lower_notation_with_positions(syntax, expr_pos, (
          sound,
          span,
        ) => {
          let leaf = match sound {
            Drum(drum) => @score.PatternExpr(Hit(drum))
            Sample(sample) => @score.PatternExpr(Sample(sample))
          }
          record_leaf(leaf, span)
        })
        record_frame(literal, syntax.content)
        literal
      }
      Notes(syntax) => {
        let literal = lower_notation_with_positions(syntax, expr_pos, (
          pitch,
          span,
        ) => record_leaf(@score.PatternExpr(Note(pitch.midi)), span))
        record_frame(literal, syntax.content)
        literal
      }
      Chords(syntax) => {
        let literal = lower_notation_with_positions(syntax, expr_pos, (
          chord,
          span,
        ) => {
          record_leaf(
            @score.PatternExpr(Chord(ReadOnlyArray::from_array(chord.notes))),
            span,
          )
        })
        record_frame(literal, syntax.content)
        literal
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
        let id = binding_node_id(binding_counters, name)
        let node = @score.PatternExpr(
          Reference(id, nodes[definition.body.0], label=Some(name)),
        )
        ref_spans[node] = expr.span
        node
      }
      Instruments(NoteExpr(base), syntax) => {
        let voices = lower_notation_to_pattern_tree(syntax, (voice, _) => {
          match voice {
            Instrument(inst) => @score.VoiceLeaf::Instrument(inst)
            Sample(sample) => Sample(sample)
          }
        })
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
              Iter(n) =>
                if n.count() == 1 {
                  base
                } else {
                  @score.PatternExpr(Combine(Iter(base, n)))
                }
              Ply(n) =>
                if n.value() == 1 {
                  base
                } else {
                  @score.PatternExpr(Combine(Ply(base, n)))
                }
            }
          Transpose(semitones) =>
            if semitones == 0 {
              base
            } else {
              let shifted_memo : Map[@score.PatternExpr, @score.PatternExpr] = Map([],
              )
              fn shift(
                node : @score.PatternExpr,
              ) -> @score.PatternExpr raise SourceProblem {
                if shifted_memo.get(node) is Some(cached) {
                  return cached
                }
                let result : @score.PatternExpr = match node.kind {
                  Note(midi) =>
                    @score.PatternExpr(Note(midi + semitones.to_double()))
                  Chord(notes) =>
                    @score.PatternExpr(
                      Chord(
                        ReadOnlyArray::makei(notes.length(), i => {
                          notes[i] + semitones
                        }),
                      ),
                    )
                  Sample(sample) => {
                    let note = @score.PatternExpr(
                      Note(sample.root_pitch().midi() + semitones.to_double()),
                    )
                    if leaf_spans.get(node) is Some(span) {
                      leaf_spans[note] = span
                    }
                    if expr_pos.get(node) is Some(pos) {
                      expr_pos[note] = pos
                    }
                    @score.PatternExpr(Instruments(note, Leaf(Sample(sample))))
                  }
                  Hit(drum) =>
                    raise Internal(
                      "unvalidated transpose reached drum \"\{drum.name()}\"",
                    )
                  Combine(structure) =>
                    @score.PatternExpr(Combine(structure.map(shift)))
                  Reference(site, target, label~) =>
                    @score.PatternExpr(Reference(site, shift(target), label~))
                  Jux(left, right) =>
                    @score.PatternExpr(Jux(shift(left), shift(right)))
                  Instruments(inner, voices) =>
                    @score.PatternExpr(Instruments(shift(inner), voices))
                  Slice(inner, indices, count) =>
                    @score.PatternExpr(Slice(shift(inner), indices, count))
                  SetControl(inner, setting) =>
                    @score.PatternExpr(SetControl(shift(inner), setting))
                  ModulateControl(inner, provider, key) =>
                    @score.PatternExpr(
                      ModulateControl(shift(inner), provider, key),
                    )
                }
                if !(node.kind is Sample(_)) {
                  if leaf_spans.get(node) is Some(span) {
                    leaf_spans[result] = span
                  }
                }
                if frame_spans.get(node) is Some(span) {
                  frame_spans[result] = span
                }
                if ref_spans.get(node) is Some(span) {
                  ref_spans[result] = span
                }
                if signal_spans.get(node) is Some(entry) {
                  signal_spans[result] = entry
                }
                if expr_pos.get(node) is Some(pos) {
                  expr_pos[result] = pos
                }
                shifted_memo[node] = result
                result
              }
              shift(base)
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
            let values = lower_notation_to_pattern_tree(syntax, (n, _) => {
              @score.ControlInput::Value(n.value)
            })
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
            let sig_pos = signal.span.map(s => s.start).unwrap_or(at)
            signal_spans[node] = (signal.span, sig_pos)
            node
          }
        }
      }
    }
    if !expr_pos.contains(lowered) {
      expr_pos[lowered] = at
    }
    nodes[i] = lowered
  }
  { nodes, expr_pos, leaf_spans, frame_spans, ref_spans, signal_spans, }
}

///|
/// Lower resolved Mini expressions directly into the unified `@score.PatternExpr`
/// DAG, optionally populating `@score.SourceAnchors` with exact source atoms,
/// literal frames, signal origins, and reference bindings.
fn lower_to_pattern_expr(
  expressions : Array[ResolvedMiniExpr],
  live : FixedArray[Bool],
  origins? : ScoreOrigins,
) -> (Map[Int32, @score.PatternExpr], @score.SourceAnchors?) raise SourceProblem {
  let graph = build_pattern_expr_graph(expressions, live)
  let anchors : @score.SourceAnchors? = match origins {
    None => None
    Some(o) => {
      let anchors = @score.SourceAnchors()
      for expr, span in graph.leaf_spans {
        guard o.atoms.get(span.start) is Some(atom) else {
          raise Internal("missing source atom at \{span.start}")
        }
        anchors.attach_atom(expr, atom)
      }
      for expr, span in graph.frame_spans {
        guard o.frames.get(span.start) is Some(frame) else {
          raise Internal("missing source frame at \{span.start}")
        }
        anchors.attach_frame(expr, frame)
      }
      for expr, span in graph.ref_spans {
        guard o.references.get(span.start) is Some(edge) else {
          raise Internal("missing reference origin at \{span.start}")
        }
        let binding = @score.ReferenceBinding(
          definition_id=edge.definition,
          reference=edge.reference,
          binding=edge.binding,
        ) catch {
          _ => raise Internal("exact reference epoch mismatch at \{span.start}")
        }
        anchors.attach_binding(expr, binding)
      }
      for expr, entry in graph.signal_spans {
        let (span, _) = entry
        if span is Some(span) {
          guard o.atoms.get(span.start) is Some(atom) else {
            raise Internal("missing signal source atom at \{span.start}")
          }
          anchors.attach_signal(expr, atom)
        }
      }
      Some(anchors)
    }
  }
  (graph.nodes, anchors)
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
/// An instrument's own control must be one `catalog` declares, taking `values`.
fn require_declared(
  catalog : @sound.Catalog,
  key : @control.Control,
  values : Array[Double],
) -> Unit raise SourceProblem {
  guard key.is_instrument_param() else { return }
  guard catalog.declared_control(key) is Some(spec) else {
    raise Mistake(0, "no instrument declares the control '\{key}'")
  }
  for value in values {
    guard spec.admits(value) else {
      raise Mistake(
        0,
        "control '\{spec.name()}' expects a value between \{spec.min()} and \{spec.max()}, got \{value}",
      )
    }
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
    Reference(_, child, ..) => visit_child(child)
    SetControl(child, setting) => {
      visit_child(child)
      require_declared(catalog, setting.key(), [setting.value()])
    }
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
    ModulateControl(base, values, key) => {
      visit_child(base)
      require_declared(catalog, key, [])
      validate_pattern_tree(
        values,
        input => {
          let reached = match input {
            Value(value) => [value]
            Signal(_, low~, high~, ..) => [low, high]
          }
          require_declared(catalog, key, reached)
        },
        visits,
        depth + 1,
      )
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
/// Shared memoization key for all `Silence` leaves so freshly allocated
/// `Combine(Silence)` nodes reuse a single emitted silence instruction.
let composed_silence_key : @score.PatternExpr = @score.PatternExpr(
  Combine(Silence),
)

///|
priv struct TextWriteContext {
  origins : ScoreOrigins
  graph : LoweredGraph
}

///|
fn ScoreWriter::write_shared_silence(
  self : ScoreWriter,
  memo : Map[@score.PatternExpr, WrittenNode],
  at : Int32,
) -> WrittenNode raise SourceProblem {
  match memo.get(composed_silence_key) {
    Some(node) => node
    None => {
      let node = self.emit(Silence("s:silence"), at)
      memo.set(composed_silence_key, node)
      node
    }
  }
}

///|
fn ScoreWriter::write_pattern_structure(
  self : ScoreWriter,
  structure : @score.PatternStructure[WrittenNode],
  memo : Map[@score.PatternExpr, WrittenNode],
  at : Int32,
) -> WrittenNode raise SourceProblem {
  match structure {
    Silence => self.write_shared_silence(memo, at)
    Sequence(children) => self.emit(Sequence(children.iter().collect()), at)
    Stack(children) => self.emit(Stack(children.iter().collect()), at)
    Weighted(slots) => self.emit(Weighted(slots), at)
    Reverse(child) => self.emit(Rev(child), at)
    Fast(child, scale) => self.emit(Fast(child, scale), at)
    Slow(child, scale) => self.emit(Slow(child, scale), at)
    Iter(child, cycles) => self.emit(Iter(child, cycles), at)
    Ply(child, count) => self.emit(Ply(child, count), at)
    Euclid(child, rhythm) => self.emit(Euclid(child, rhythm), at)
    Degrade(child, p, draw) => self.emit(Degrade(child, p, draw), at)
    Every(base, changed, cycles) => self.emit(Every(base, changed, cycles), at)
  }
}

///|
fn[L] ScoreWriter::write_pattern_tree(
  self : ScoreWriter,
  tree : @score.PatternTree[L],
  memo : Map[@score.PatternExpr, WrittenNode],
  at : Int32,
  write_leaf : (L) -> WrittenNode raise SourceProblem,
) -> WrittenNode raise SourceProblem {
  match tree {
    Leaf(leaf) => write_leaf(leaf)
    Combine(Silence) => self.write_shared_silence(memo, at)
    Combine(structure) =>
      self.write_pattern_structure(
        structure.map(child => {
          self.write_pattern_tree(child, memo, at, write_leaf)
        }),
        memo,
        at,
      )
  }
}

///|
fn ScoreWriter::write_pattern_expr(
  self : ScoreWriter,
  expr : @score.PatternExpr,
  memo : Map[@score.PatternExpr, WrittenNode],
  text? : TextWriteContext,
) -> WrittenNode raise SourceProblem {
  if memo.get(expr) is Some(written) {
    return written
  }
  let at = match text {
    Some(ctx) => ctx.graph.expr_pos.get(expr).unwrap_or(0)
    None => 0
  }
  let atom : @identity.SourceAtomId? = match text {
    Some(ctx) =>
      ctx.graph.leaf_spans.get(expr).map(span => ctx.origins.atoms[span.start])
    None => None
  }
  fn write_child(
    child : @score.PatternExpr,
  ) -> WrittenNode raise SourceProblem {
    self.write_pattern_expr(child, memo, text?)
  }
  let raw = match expr.kind {
    Combine(Silence) => self.write_shared_silence(memo, at)
    Combine(structure) =>
      self.write_pattern_structure(structure.map(write_child), memo, at)
    Reference(id, target, ..) =>
      match text {
        Some(ctx) => {
          let edge = match ctx.graph.ref_spans.get(expr) {
            Some(span) => ctx.origins.references[span.start]
            None => raise Internal("missing reference origin")
          }
          self.emit(Reference(write_child(target), edge, id.value()), at)
        }
        None => write_child(target)
      }
    Hit(drum) =>
      self.emit(Hit(drum, atom, semantic_atom_name("sound", drum.name())), at)
    Sample(sample) =>
      self.emit(
        Sample(sample, atom, semantic_atom_name("sound", sample.name())),
        at,
      )
    Note(pitch) =>
      self.emit(
        Note(pitch, atom, semantic_atom_name("note", pitch.to_string())),
        at,
      )
    Chord(notes) => {
      let arr = notes.iter().collect()
      self.emit(
        Chord(
          arr,
          atom,
          semantic_atom_name("chord", arr.map(n => n.to_string()).join(":")),
        ),
        at,
      )
    }
    Jux(base, changed) =>
      self.emit(Jux(write_child(base), write_child(changed)), at)
    Instruments(base, voices) => {
      let base_node = write_child(base)
      let voices_node = self.write_pattern_tree(voices, memo, at, leaf => {
        match leaf {
          Instrument(instrument) =>
            self.emit(
              Voice(
                Instrument(instrument),
                semantic_atom_name("instrument", instrument.name()),
              ),
              at,
            )
          Sample(sample) =>
            self.emit(
              Voice(
                Sample(sample),
                semantic_atom_name("instrument", sample.name()),
              ),
              at,
            )
        }
      })
      self.emit(Instruments(base_node, voices_node), at)
    }
    Slice(base, indices, count) => {
      let base_node = write_child(base)
      let indices_node = self.write_pattern_tree(indices, memo, at, index => {
        self.emit(
          SliceIndex(
            count,
            index,
            semantic_atom_name("slice", "\{count}:\{index}"),
          ),
          at,
        )
      })
      self.emit(Slice(base_node, indices_node, count), at)
    }
    SetControl(child, setting) =>
      self.emit(Scalar(write_child(child), setting.key(), setting.value()), at)
    ModulateControl(base, values, key) => {
      let base_node = write_child(base)
      let (sig_span, sig_at) = match text {
        Some(ctx) => ctx.graph.signal_spans.get(expr).unwrap_or((None, at))
        None => (None, at)
      }
      let sig_atom = match text {
        Some(ctx) => sig_span.map(span => ctx.origins.atoms[span.start])
        None => None
      }
      let values_node = self.write_pattern_tree(values, memo, at, leaf => {
        match leaf {
          Value(value) =>
            self.emit(
              Number(
                key,
                value,
                semantic_atom_name("control", "\{key}:\{value}"),
              ),
              at,
            )
          Signal(shape, low~, high~, rate~) => {
            let signal : MiniSignal = {
              shape,
              low,
              high,
              rate,
              span: sig_span,
            }
            self.emit(
              Signal(
                key,
                signal,
                sig_atom,
                semantic_atom_name("signal", "\{key}:\{signal.signature()}"),
              ),
              sig_at,
            )
          }
        }
      })
      self.emit(Control(base_node, values_node, key), at)
    }
  }
  let written = match text {
    Some(ctx) =>
      match ctx.graph.frame_spans.get(expr) {
        Some(frame_span) =>
          self.emit(Frame(raw, ctx.origins.frames[frame_span.start]), at)
        None => raw
      }
    None => raw
  }
  memo.set(expr, written)
  written
}

///|
fn ScoreWriter::write_expressions(
  self : ScoreWriter,
  tracked : TrackedScore,
) -> Map[Int32, WrittenNode] raise SourceProblem {
  let { score, origins, } = tracked
  self.pair(origins.epoch.serial(), 0)
  let graph = build_pattern_expr_graph(score.expressions, score.live)
  let ctx : TextWriteContext = { origins, graph, }
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let nodes : Map[Int32, WrittenNode] = Map([])
  for i, _ in score.expressions {
    if !score.live[i] {
      continue
    }
    nodes[i] = self.write_pattern_expr(graph.nodes[i], memo, text=ctx)
  }
  nodes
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
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let body : WrittenBody = match composed.body {
    Pattern(expr) => Loop(self.write_pattern_expr(expr, memo), 0)
    Arrangement(song, repeat) =>
      Arrangement(
        collect_written_arrangement(song, repeat, section => {
          let layers = section.layers()
          let root = if layers.length() == 1 {
            self.write_pattern_expr(layers[0].content(), memo)
          } else {
            self.emit(
              Stack(
                layers.map(layer => {
                  self.write_pattern_expr(layer.content(), memo)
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
