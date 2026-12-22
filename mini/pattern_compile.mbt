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
priv enum NotationSilence {
  Rest
  ZeroPulseEuclid
}

///|
priv enum ErasedNotationAtom[W] {
  ErasedWord(W)
  ErasedRest
  ErasedEuclid
}

///|
fn[W, L] lower_notation_to_pattern_tree(
  syntax : NotationSyntax[W],
  word : (W, MiniSpan) -> L raise?,
  silence? : (NotationSilence) -> @score.PatternTree[L] raise?,
  on_erased? : (ErasedNotationAtom[W]) -> Unit raise?,
) -> @score.PatternTree[L] raise? {
  // Zero-pulse rhythms erase their operand without shifting the ordinal of
  // later identical atoms (including rests and nested zero-pulse modifiers).
  fn advance_erased_ordinals(
    s : NotationStep[W],
    count : Int32,
  ) -> Unit raise? {
    if on_erased is Some(notify) {
      match s.body {
        Rest(_) => notify(ErasedRest)
        Word(w, _) => notify(ErasedWord(w))
        Group(group, _) =>
          for layer in group {
            for child in layer.steps.all() {
              advance_erased_ordinals(child, child.modifiers.length())
            }
          }
      }
      for i in 0..<count {
        if s.modifiers[i].kind is Euclid(None, ..) {
          notify(ErasedEuclid)
        }
      }
    }
  }
  fn emit_silence(kind : NotationSilence) -> @score.PatternTree[L] raise? {
    match silence {
      Some(make_silence) => make_silence(kind)
      None => Combine(Silence)
    }
  }
  fn layers(items : Array[NotationLayer[W]]) -> @score.PatternTree[L] raise? {
    fn step(s : NotationStep[W]) -> @score.PatternTree[L] raise? {
      fn lower(count : Int32) -> @score.PatternTree[L] raise? {
        if count == 0 {
          return match s.body {
            Rest(_) => emit_silence(Rest)
            Word(w, span) => Leaf(word(w, span))
            Group(group, _) => layers(group)
          }
        }
        let modifier = s.modifiers[count - 1]
        match modifier.kind {
          Euclid(Some(rhythm), ..) => Combine(Euclid(lower(count - 1), rhythm))
          Euclid(None, ..) => {
            advance_erased_ordinals(s, count - 1)
            emit_silence(ZeroPulseEuclid)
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
  silence? : (NotationSilence) -> @score.PatternExpr raise?,
  on_erased? : (ErasedNotationAtom[W]) -> Unit raise?,
) -> @score.PatternExpr raise? {
  let tree = match silence {
    Some(make_silence) =>
      lower_notation_to_pattern_tree(
        syntax,
        word,
        silence=kind => Leaf(make_silence(kind)),
        on_erased?,
      )
    None => lower_notation_to_pattern_tree(syntax, word, on_erased?)
  }
  tree.fold(leaf=expr => expr, combine=s => @score.PatternExpr(Combine(s)))
}

///|
fn advance_counter(
  counters : Map[String, Int32],
  kind : String,
  value : String,
) -> Int32 {
  let key = "\{kind}:\{value}"
  let occurrence = counters.get(key).unwrap_or(0)
  counters[key] = occurrence + 1
  occurrence
}

///|
fn authored_node_id(
  counters : Map[String, Int32],
  kind : String,
  value : String,
) -> @identity.PatternNodeId raise SourceProblem {
  let occurrence = advance_counter(counters, kind, value)
  let encoded = @identity.encode_name(value)
  @identity.PatternNodeId::from_string("s:\{kind}:\{encoded}:\{occurrence}") catch {
    _ => raise Internal("invalid authored node id for \{kind}:\{value}")
  }
}

///|
/// Couples resolved `ScoreOrigins` with the `@score.SourceAnchors` side-table
/// so tracked lowering deterministically assigns all source-order node IDs and
/// validates every atom, frame, signal, and reference edge.
priv struct AnchorRecorder {
  origins : ScoreOrigins
  anchors : @score.SourceAnchors
  counters : Map[String, Int32]
}

///|
fn AnchorRecorder::AnchorRecorder(
  origins : ScoreOrigins,
  counters : Map[String, Int32],
) -> AnchorRecorder {
  { origins, anchors: @score.SourceAnchors(), counters, }
}

///|
fn AnchorRecorder::claim_id(
  self : AnchorRecorder,
  kind : String,
  value : String,
) -> @identity.PatternNodeId raise SourceProblem {
  authored_node_id(self.counters, kind, value)
}

///|
fn AnchorRecorder::claim_silence_id(
  self : AnchorRecorder,
  kind : NotationSilence,
) -> @identity.PatternNodeId raise SourceProblem {
  match kind {
    Rest => self.claim_id("rest", "~")
    ZeroPulseEuclid => self.claim_id("rest", "euclid")
  }
}

///|
fn[W] AnchorRecorder::advance_erased(
  self : AnchorRecorder,
  erased : ErasedNotationAtom[W],
  word_key : (W) -> (String, String),
) -> Unit {
  let (kind, value) = match erased {
    ErasedWord(w) => word_key(w)
    ErasedRest => ("rest", "~")
    ErasedEuclid => ("rest", "euclid")
  }
  ignore(advance_counter(self.counters, kind, value))
}

///|
fn AnchorRecorder::record_atom(
  self : AnchorRecorder,
  expr : @score.PatternExpr,
  span : MiniSpan,
) -> Unit raise SourceProblem {
  guard self.origins.atoms.get(span.start) is Some(atom) else {
    raise Internal("missing source atom at \{span.start}")
  }
  self.anchors.attach_atom(expr, atom)
}

///|
fn AnchorRecorder::record_frame(
  self : AnchorRecorder,
  expr : @score.PatternExpr,
  span : MiniSpan,
) -> Unit raise SourceProblem {
  guard self.origins.frames.get(span.start) is Some(frame) else {
    raise Internal("missing source frame at \{span.start}")
  }
  self.anchors.attach_frame(expr, frame)
}

///|
fn AnchorRecorder::record_leaf_id(
  self : AnchorRecorder,
  expr : @score.PatternExpr,
  kind : String,
  value : String,
) -> Unit raise SourceProblem {
  self.anchors.attach_node_id(expr, self.claim_id(kind, value))
}

///|
fn AnchorRecorder::record_reference(
  self : AnchorRecorder,
  expr : @score.PatternExpr,
  span : MiniSpan,
) -> Unit raise SourceProblem {
  guard self.origins.references.get(span.start) is Some(edge) else {
    raise Internal("missing reference origin at \{span.start}")
  }
  let binding = @score.ReferenceBinding(
    definition_id=edge.definition,
    reference=edge.reference,
    binding=edge.binding,
  ) catch {
    _ => raise Internal("exact reference epoch mismatch at \{span.start}")
  }
  self.anchors.attach_binding(expr, binding)
}

///|
fn AnchorRecorder::record_signal(
  self : AnchorRecorder,
  expr : @score.PatternExpr,
  span : MiniSpan?,
) -> Unit raise SourceProblem {
  if span is Some(span) {
    guard self.origins.atoms.get(span.start) is Some(atom) else {
      raise Internal("missing signal source atom at \{span.start}")
    }
    self.anchors.attach_signal(expr, atom)
  }
}

///|
/// Lower a sub-pattern notation (`Instruments`, `Slice`, `Control(_, Steps)`)
/// while collecting source-ordered leaf and rest IDs in exact `PatternTree::fold` order.
fn[W, L] lower_tracked_tree(
  syntax : NotationSyntax[W],
  recorder : AnchorRecorder?,
  leaf : (W) -> L,
  word_key : (W) -> (String, String),
) -> (@score.PatternTree[L], ReadOnlyArray[@identity.PatternNodeId]?) raise SourceProblem {
  match recorder {
    None => (lower_notation_to_pattern_tree(syntax, (w, _) => leaf(w)), None)
    Some(r) => {
      let ids : Array[@identity.PatternNodeId] = []
      let tree = lower_notation_to_pattern_tree(
        syntax,
        (w, _) => {
          let (kind, value) = word_key(w)
          ids.push(r.claim_id(kind, value))
          leaf(w)
        },
        silence=kind => {
          ids.push(r.claim_silence_id(kind))
          Combine(Silence)
        },
        on_erased=erased => r.advance_erased(erased, word_key),
      )
      (tree, Some(ReadOnlyArray::from_array(ids)))
    }
  }
}

///|
/// Lower resolved Mini expressions directly into the unified `@score.PatternExpr`
/// DAG, optionally populating `@score.SourceAnchors` with exact source atoms,
/// literal frames, signal origins, authored node IDs, and reference bindings.
fn lower_to_pattern_expr(
  expressions : Array[ResolvedMiniExpr],
  live : FixedArray[Bool],
  origins? : ScoreOrigins,
) -> (Map[Int32, @score.PatternExpr], @score.SourceAnchors?) raise SourceProblem {
  let counters : Map[String, Int32] = Map([])
  let nodes : Map[Int32, @score.PatternExpr] = Map([])
  let recorder = origins.map(o => AnchorRecorder(o, counters))

  fn anchor_leaf(
    expr : @score.PatternExpr,
    kind : String,
    value : String,
    span : MiniSpan,
  ) -> @score.PatternExpr raise SourceProblem {
    if recorder is Some(r) {
      r.record_leaf_id(expr, kind, value)
      r.record_atom(expr, span)
    }
    expr
  }

  fn anchor_silence(
    kind : NotationSilence,
  ) -> @score.PatternExpr raise SourceProblem {
    let node = @score.PatternExpr(Combine(Silence))
    if recorder is Some(r) {
      r.anchors.attach_node_id(node, r.claim_silence_id(kind))
    }
    node
  }

  fn anchor_frame(
    expr : @score.PatternExpr,
    span : MiniSpan,
  ) -> @score.PatternExpr raise SourceProblem {
    if recorder is Some(r) {
      r.record_frame(expr, span)
    }
    expr
  }

  for i, expr in expressions {
    if !live[i] {
      continue
    }
    let lowered : @score.PatternExpr = match expr.node {
      Silence => {
        let node = @score.PatternExpr(Combine(Silence))
        if recorder is Some(r) {
          r.record_leaf_id(node, "silence", "~")
        }
        node
      }
      Sounds(syntax) => {
        let literal = lower_notation_to_pattern_expr(
          syntax,
          (sound, span) => {
            let leaf = match sound {
              Drum(drum) => @score.PatternExpr(Hit(drum))
              Sample(sample) => @score.PatternExpr(Sample(sample))
            }
            anchor_leaf(leaf, "sound", sound.name(), span)
          },
          silence=anchor_silence,
          on_erased=erased => {
            if recorder is Some(r) {
              r.advance_erased(erased, sound => ("sound", sound.name()))
            }
          },
        )
        anchor_frame(literal, syntax.content)
      }
      Notes(syntax) => {
        let literal = lower_notation_to_pattern_expr(
          syntax,
          (pitch, span) => {
            anchor_leaf(
              @score.PatternExpr(Note(pitch.midi)),
              "note",
              pitch.text,
              span,
            )
          },
          silence=anchor_silence,
          on_erased=erased => {
            if recorder is Some(r) {
              r.advance_erased(erased, pitch => ("note", pitch.text))
            }
          },
        )
        anchor_frame(literal, syntax.content)
      }
      Chords(syntax) => {
        let literal = lower_notation_to_pattern_expr(
          syntax,
          (chord, span) => {
            anchor_leaf(
              @score.PatternExpr(Chord(ReadOnlyArray::from_array(chord.notes))),
              "chord",
              chord.name,
              span,
            )
          },
          silence=anchor_silence,
          on_erased=erased => {
            if recorder is Some(r) {
              r.advance_erased(erased, chord => ("chord", chord.name))
            }
          },
        )
        anchor_frame(literal, syntax.content)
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
        let id = authored_node_id(counters, "binding", name)
        let node = @score.PatternExpr(
          Reference(id, nodes[definition.body.0], label=Some(name)),
        )
        if recorder is Some(r) {
          r.record_reference(node, expr.span)
        }
        node
      }
      Instruments(NoteExpr(base), syntax) => {
        let (voices, tree_ids) = lower_tracked_tree(
          syntax,
          recorder,
          voice => {
            match voice {
              Instrument(inst) => @score.VoiceLeaf::Instrument(inst)
              Sample(sample) => Sample(sample)
            }
          },
          voice => ("instrument", voice.name()),
        )
        let node = @score.PatternExpr(Instruments(nodes[base.0], voices))
        if (recorder, tree_ids) is (Some(r), Some(ids)) {
          r.anchors.attach_tree_ids(node, ids)
        }
        node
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
            let (indices, tree_ids) = lower_tracked_tree(
              syntax,
              recorder,
              index => index,
              index => ("slice", "\{count}:\{index}"),
            )
            let node = @score.PatternExpr(Slice(base, indices, count))
            if (recorder, tree_ids) is (Some(r), Some(ids)) {
              r.anchors.attach_tree_ids(node, ids)
            }
            node
          }
          Control(key, Number(value)) => {
            let setting = @pattern.ControlSetting(key, value) catch {
              error => raise Mistake(0, Show::to_string(error))
            }
            @score.PatternExpr(SetControl(base, setting))
          }
          Control(key, Steps(syntax)) => {
            let (values, tree_ids) = lower_tracked_tree(
              syntax,
              recorder,
              n => @score.ControlInput::Value(n.value),
              n => ("control", "\{key}:\{n.text}"),
            )
            let node = @score.PatternExpr(ModulateControl(base, values, key))
            if (recorder, tree_ids) is (Some(r), Some(ids)) {
              r.anchors.attach_tree_ids(node, ids)
            }
            node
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
            if recorder is Some(r) {
              let sig_id = r.claim_id("signal", "\{key}:\{signal.signature()}")
              r.anchors.attach_tree_ids(
                node,
                ReadOnlyArray::from_array([sig_id]),
              )
              r.record_signal(node, signal.span)
            }
            node
          }
        }
      }
    }
    nodes[i] = lowered
  }
  (nodes, recorder.map(r => r.anchors))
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
