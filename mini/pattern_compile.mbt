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
fn ControlValue::as_tree(
  self : ControlValue,
) -> @score.PatternTree[@score.ControlInput] {
  match self {
    Number(value) => Leaf(Value(value))
    Steps(syntax) =>
      lower_notation_to_pattern_tree(syntax, (n, _) => Value(n.value))
    Signal({ shape, low, high, rate, .. }) =>
      Leaf(Signal(shape, low~, high~, rate~))
  }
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
priv struct WrittenStack {
  id : ExprId
  sides : Sides
}

///|
priv struct LoweredGraph {
  nodes : Map[Int32, @score.PatternExpr]
  expr_pos : Map[@score.PatternExpr, Int32]
  leaf_spans : Map[@score.PatternExpr, MiniSpan]
  voice_spans : Map[@score.PatternExpr, Array[Int32]]
  frame_spans : Map[@score.PatternExpr, MiniSpan]
  ref_spans : Map[@score.PatternExpr, MiniSpan]
  signal_spans : Map[@score.PatternExpr, (MiniSpan?, Int32)]
  /// How each stack of patterns is written.
  stacks : Map[@score.PatternExpr, WrittenStack]
  /// The effects that stand after patterns.
  effects : Map[@score.PatternExpr, EffectCall[GivenValue]]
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
  expressions : ArrayView[ResolvedMiniExpr],
  live : FixedArray[Bool],
) -> LoweredGraph raise SourceProblem {
  let binding_counters : Map[String, Int32] = Map([])
  let ref_ids : Map[ExprId, @identity.PatternNodeId] = Map([])
  let memo : Map[(ExprId, Int64), @score.PatternExpr] = Map([])
  let nodes : Map[Int32, @score.PatternExpr] = Map([])
  let expr_pos : Map[@score.PatternExpr, Int32] = Map([])
  let leaf_spans : Map[@score.PatternExpr, MiniSpan] = Map([])
  let voice_spans : Map[@score.PatternExpr, Array[Int32]] = Map([])
  let frame_spans : Map[@score.PatternExpr, MiniSpan] = Map([])
  let ref_spans : Map[@score.PatternExpr, MiniSpan] = Map([])
  let signal_spans : Map[@score.PatternExpr, (MiniSpan?, Int32)] = Map([])
  let stacks : Map[@score.PatternExpr, WrittenStack] = Map([])
  let effects : Map[@score.PatternExpr, EffectCall[GivenValue]] = Map([])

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

  fn lower(
    id : ExprId,
    delta : Int64,
  ) -> @score.PatternExpr raise SourceProblem {
    let key = (id, delta)
    if memo.get(key) is Some(cached) {
      return cached
    }
    let expr = expressions[id.0]
    let at = expr.span.start
    let lowered : @score.PatternExpr = match expr.node {
      Silence => @score.PatternExpr(Combine(Silence))
      Sounds(syntax) => {
        let literal = lower_notation_with_positions(syntax, expr_pos, (
          sound,
          span,
        ) => {
          let pitch = sound.root.midi + delta.to_double()
          record_leaf(@score.PatternExpr(Play({ sound, pitch, })), span)
        })
        record_frame(literal, syntax.content)
        literal
      }
      Notes(syntax) => {
        let literal = lower_notation_with_positions(syntax, expr_pos, (
          pitch,
          span,
        ) => {
          let pitch = pitch.midi + delta.to_double()
          record_leaf(
            @score.PatternExpr(Play({ sound: expr.sounds[0], pitch, })),
            span,
          )
        })
        record_frame(literal, syntax.content)
        literal
      }
      Chords(syntax) => {
        let literal = lower_notation_with_positions(syntax, expr_pos, (
          chord,
          span,
        ) => {
          let notes = if delta == 0L {
            ReadOnlyArray::from_array(chord.notes)
          } else {
            let shift = delta.to_int()
            ReadOnlyArray::makei(chord.notes.length(), j => {
              chord.notes[j] + shift
            })
          }
          record_leaf(@score.PatternExpr(Chord(expr.sounds[0], notes)), span)
        })
        record_frame(literal, syntax.content)
        literal
      }
      Stack([], ..) => @score.PatternExpr(Combine(Silence))
      Stack([only], ..) => lower(only, delta)
      Stack(children, sides~) => {
        let node = @score.PatternExpr(
          Combine(
            Stack(
              ReadOnlyArray::from_array(
                children.map(child => lower(child, delta)),
              ),
            ),
          ),
        )
        stacks[node] = { id, sides, }
        node
      }
      Reference(name, definition) => {
        let site = ref_ids.get_or_init(id, () => {
          binding_node_id(binding_counters, name)
        })
        let node = @score.PatternExpr(
          Reference(site, lower(definition.body, delta), label=Some(name)),
        )
        ref_spans[node] = expr.span
        node
      }
      Instruments(base, syntax) => {
        let leaf_positions : Array[Int32] = []
        let voices = lower_notation_to_pattern_tree(syntax, (sound, span) => {
          leaf_positions.push(span.start)
          sound
        })
        let node = @score.PatternExpr(Instruments(lower(base, delta), voices))
        if !leaf_positions.is_empty() {
          voice_spans[node] = leaf_positions
        }
        node
      }
      Apply(child, transform) =>
        match transform {
          Transpose(semitones) => lower(child, delta + semitones.to_int64())
          Timing(timing) => {
            let base = lower(child, delta)
            match timing {
              Fast(scale) => @score.PatternExpr(Combine(Fast(base, scale)))
              Slow(scale) => @score.PatternExpr(Combine(Slow(base, scale)))
              Shift(delta) =>
                if delta.is_zero() {
                  base
                } else {
                  @score.PatternExpr(Combine(Shift(base, delta)))
                }
              Rev => @score.PatternExpr(Combine(Reverse(base)))
              Iter(n) =>
                if n.count == 1 {
                  base
                } else {
                  @score.PatternExpr(Combine(Iter(base, n)))
                }
              LoopCycle(span) =>
                @score.PatternExpr(Combine(LoopCycle(base, span)))
              Scramble(scramble) =>
                if scramble.is_identity() {
                  base
                } else {
                  @score.PatternExpr(Combine(Scramble(base, scramble)))
                }
              Ply(n) =>
                if n.value == 1 {
                  base
                } else {
                  @score.PatternExpr(Combine(Ply(base, n)))
                }
            }
          }
          Degrade(p) =>
            @score.PatternExpr(Combine(Degrade(lower(child, delta), p, None)))
          Every(n, changed) =>
            @score.PatternExpr(
              Combine(Every(lower(child, delta), lower(changed, delta), n)),
            )
          Jux(changed) =>
            @score.PatternExpr(Jux(lower(child, delta), lower(changed, delta)))
          Slice(count, syntax) => {
            let indices = lower_notation_to_pattern_tree(syntax, (index, _) =>
              index)
            @score.PatternExpr(Slice(lower(child, delta), indices, count))
          }
          Control(control, value) => {
            let node = @score.PatternExpr(
              Control(lower(child, delta), control, value.as_tree()),
            )
            if value is Signal(signal) {
              let sig_pos = signal.span.map(s => s.start).unwrap_or(at)
              signal_spans[node] = (signal.span, sig_pos)
            }
            node
          }
          Effect(call) => {
            // To the notes it is no more than a name for what stands before it.
            let site = binding_node_id(binding_counters, "after:\{call.name}")
            let node = @score.PatternExpr(
              Reference(site, lower(child, delta), label=None),
            )
            effects[node] = call
            node
          }
        }
    }
    if !expr_pos.contains(lowered) {
      expr_pos[lowered] = at
    }
    memo[key] = lowered
    lowered
  }

  for i, _ in expressions {
    if live[i] {
      nodes[i] = lower(ExprId(i), 0L)
    }
  }
  {
    nodes,
    expr_pos,
    leaf_spans,
    voice_spans,
    frame_spans,
    ref_spans,
    signal_spans,
    stacks,
    effects,
  }
}

///|
/// Populate `@score.SourceAnchors` for this lowered graph from resolved source origins.
fn LoweredGraph::attach_origins(
  self : LoweredGraph,
  o : ScoreOrigins,
) -> @score.SourceAnchors raise SourceProblem {
  let anchors = @score.SourceAnchors()
  for expr, span in self.leaf_spans {
    guard o.atoms.get(span.start) is Some(atom) else {
      raise Internal("missing source atom at \{span.start}")
    }
    anchors.attach_atom(expr, atom)
  }
  for expr, span in self.frame_spans {
    guard o.frames.get(span.start) is Some(frame) else {
      raise Internal("missing source frame at \{span.start}")
    }
    anchors.attach_frame(expr, frame)
  }
  for expr, span in self.ref_spans {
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
  for expr, entry in self.signal_spans {
    let (span, _) = entry
    if span is Some(span) {
      guard o.atoms.get(span.start) is Some(atom) else {
        raise Internal("missing signal source atom at \{span.start}")
      }
      anchors.attach_signal(expr, atom)
    }
  }
  anchors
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
    raise OverLimit(Exhausted(Construction, 0))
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
/// `catalog` must have `control`, and it must take every one of `values`.
fn require_control(
  catalog : @palette.Catalog,
  control : @score.ScoreControl,
  values : Array[Double],
) -> Unit raise SourceProblem {
  match control {
    Common(key) => {
      guard !key.is_instrument_param() else {
        raise Mistake(0, "no instrument declares the control '\{key}'")
      }
      for value in values {
        guard key.admits(value) else {
          raise Mistake(0, "\{@pattern.InvalidControl(key, value)}")
        }
      }
    }
    Declared(declared) => {
      guard catalog.declares(declared) else {
        raise Mistake(
          0,
          "this catalog does not declare the same control '\{declared.name}'",
        )
      }
      for value in values {
        if declared.refusing(value) is Some((_, spec)) {
          raise Mistake(
            0,
            "control '\{declared.name}' expects a value between \{spec.min} and \{spec.max}, got \{value}",
          )
        }
      }
    }
  }
}

///|
fn require_issued(
  catalog : @palette.Catalog,
  sound : @palette.Sound,
) -> Unit raise SourceProblem {
  guard catalog.contains(sound) else {
    raise Mistake(0, "sound '\{sound.name()}' is from another catalog")
  }
}

///|
/// Validate catalog membership, pitch finiteness, and construction limits.
fn validate_pattern_expr(
  expr : @score.PatternExpr,
  catalog : @palette.Catalog,
  visits : Ref[Int32],
  depth : Int32,
) -> Unit raise SourceProblem {
  guard depth <= PATTERN_EXPR_MAX_DEPTH else { raise OverLimit(Nesting(0)) }
  visits.val = add_visits(visits.val, 1)
  guard visits.val <= CONSTRUCTION_LIMIT else {
    raise OverLimit(Exhausted(Construction, 0))
  }
  fn visit_child(child : @score.PatternExpr) -> Unit raise SourceProblem {
    validate_pattern_expr(child, catalog, visits, depth + 1)
  }
  match expr.kind {
    Chord(sound, _) => require_issued(catalog, sound)
    Play({ sound, pitch, }) => {
      require_issued(catalog, sound)
      guard !pitch.is_nan() && !pitch.is_inf() else {
        raise Mistake(0, "pitch must be finite")
      }
    }
    Combine(structure) => structure.each_child(visit_child)
    Reference(_, child, ..) => visit_child(child)
    Jux(left, right) => {
      visit_child(left)
      visit_child(right)
    }
    Instruments(base, voices) => {
      visit_child(base)
      validate_pattern_tree(
        voices,
        sound => require_issued(catalog, sound),
        visits,
        depth + 1,
      )
    }
    Slice(base, indices, _) => {
      visit_child(base)
      validate_pattern_tree(indices, _ => (), visits, depth + 1)
    }
    Control(base, control, Leaf(Value(value))) => {
      visit_child(base)
      require_control(catalog, control, [value])
    }
    Control(base, control, values) => {
      visit_child(base)
      require_control(catalog, control, [])
      validate_pattern_tree(
        values,
        input => {
          let reached = match input {
            Value(value) => [value]
            Signal(_, low~, high~, ..) => [low, high]
          }
          require_control(catalog, control, reached)
        },
        visits,
        depth + 1,
      )
    }
  }
}

///|
/// The entry of a sample that a validated score names.
fn own_sample(
  catalog : @palette.Catalog,
  sound : @palette.Sound,
) -> @palette.Sample {
  guard catalog.sample(sound) is Some(sample) else {
    abort("a validated score names only the samples of its catalog")
  }
  sample
}

///|
fn collect_heard_samples(
  expr : @score.PatternExpr,
  catalog : @palette.Catalog,
  seen : Set[Int32],
  samples : Array[@palette.Sample],
) -> Unit {
  expr.each_heard_sample(sound => {
    let sample = own_sample(catalog, sound)
    if seen.insert_and_check(sample.sound.slot) {
      samples.push(sample)
    }
  })
}

///|
fn prepare_pattern(
  pattern : @score.Pattern,
  catalog : @palette.Catalog,
) -> ComposedScore raise SourceProblem {
  let expr = pattern.expr()
  let seen : Set[Int32] = Set([])
  let samples : Array[@palette.Sample] = []
  let visits = Ref(0)
  validate_pattern_expr(expr, catalog, visits, 0)
  collect_heard_samples(expr, catalog, seen, samples)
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
  catalog : @palette.Catalog,
) -> ComposedScore raise SourceProblem {
  let expr_song = song.map(@score.Pattern::expr)
  let seen : Set[Int32] = Set([])
  let samples : Array[@palette.Sample] = []
  let visits = Ref(0)
  let visited_sections : Array[@song.Section[@score.PatternExpr]] = []
  let outline : Array[PartOutline] = []
  for occurrence in expr_song.occurrences() {
    let section = occurrence.section
    if !visited_sections.iter().any(s => same_section_body(s, section)) {
      visited_sections.push(section)
      for layer in section.layers() {
        let expr = layer.content
        validate_pattern_expr(expr, catalog, visits, 0)
        collect_heard_samples(expr, catalog, seen, samples)
      }
    }
    outline.push({
      id: occurrence.id,
      name: occurrence.id.0,
      section: section.id().0,
      span: occurrence.span,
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
    Stack(children) => self.emit(Stack(children.iter().collect(), None), at)
    Weighted(slots) => self.emit(Weighted(slots), at)
    Reverse(child) => self.emit(Rev(child), at)
    Fast(child, scale) => self.emit(Fast(child, scale), at)
    Slow(child, scale) => self.emit(Slow(child, scale), at)
    Shift(child, delta) => self.emit(Shift(child, delta), at)
    Iter(child, cycles) => self.emit(Iter(child, cycles), at)
    LoopCycle(child, span) => self.emit(LoopCycle(child, span), at)
    Scramble(child, scramble) => self.emit(Scramble(child, scramble), at)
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
/// What gives the values of a control called `name`. A signal in it is at `span`.
fn ScoreWriter::write_control_values(
  self : ScoreWriter,
  values : @score.PatternTree[@score.ControlInput],
  memo : Map[@score.PatternExpr, WrittenNode],
  at : Int32,
  name~ : String,
  span~ : MiniSpan?,
  signal_at~ : Int32,
  atom~ : @identity.SourceAtomId?,
) -> WrittenNode raise SourceProblem {
  self.write_pattern_tree(values, memo, at, leaf => {
    match leaf {
      Value(value) => self.emit(Number(name, value), at)
      Signal(shape, low~, high~, rate~) => {
        let signal : MiniSignal = { shape, low, high, rate, span, }
        self.emit(Signal(name, signal, atom), signal_at)
      }
    }
  })
}

///|
/// `child` with the effect of `call` after it. The notes stay the same.
fn ScoreWriter::write_effect(
  self : ScoreWriter,
  child : WrittenNode,
  atom : @identity.SourceAtomId,
  call : EffectCall[GivenValue],
  memo : Map[@score.PatternExpr, WrittenNode],
) -> WrittenNode raise SourceProblem {
  if child.summary.shape is Empty {
    return child
  }
  let mut node = child
  let readers = []
  for i, given in call.values {
    readers.push(
      if given.as_known.is_fixed() {
        0
      } else {
        let at = given.as_known.at
        let name = "\{call.name}:\{i}"
        let values = given.value.as_tree()
        let provider = self.write_control_values(
          values,
          memo,
          at,
          name~,
          span=None,
          signal_at=at,
          atom=None,
        )
        node = self.emit(Given(node, provider), at)
        node.offset
      },
    )
  }
  let readers = ReadOnlyArray::from_array(readers)
  {
    ..node,
    routes: ThroughEffect(atom, call, readers, node),
    has_effect: true,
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
    Combine(Stack(children)) => {
      let written_as = text.bind(ctx => ctx.graph.stacks.get(expr))
      let nodes = children.iter().collect().map(write_child)
      self.emit(Stack(nodes, written_as), at)
    }
    Combine(structure) =>
      self.write_pattern_structure(structure.map(write_child), memo, at)
    Reference(id, target, ..) =>
      match text {
        Some(ctx) if ctx.graph.effects.get(expr) is Some(call) => {
          let atom = ctx.origins.atoms[call.span.start]
          self.write_effect(write_child(target), atom, call, memo)
        }
        Some(ctx) => {
          let edge = match ctx.graph.ref_spans.get(expr) {
            Some(span) => ctx.origins.references[span.start]
            None => raise Internal("missing reference origin")
          }
          self.emit(Reference(write_child(target), edge, id.0), at)
        }
        None => write_child(target)
      }
    Play(note) => {
      let name = semantic_atom_name(
        "note",
        "\{note.sound.name()}:\{note.pitch}",
      )
      self.emit(Note(note, atom, name), at)
    }
    Chord(sound, notes) => {
      let arr = notes.iter().collect()
      let name = semantic_atom_name(
        "chord",
        "\{sound.name()}:\{arr.map(n => n.to_string()).join(":")}",
      )
      self.emit(Chord(sound, arr, atom, name), at)
    }
    Jux(base, changed) =>
      self.emit(Jux(write_child(base), write_child(changed)), at)
    Instruments(base, voices) => {
      let base_node = write_child(base)
      let voices_node = self.write_pattern_tree(voices, memo, at, sound => {
        let name = semantic_atom_name("instrument", sound.name())
        self.emit(Voice(sound, name), at)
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
    Control(base, control, values) => {
      let base_node = write_child(base)
      match values {
        Leaf(Value(value)) =>
          self.emit(Control(base_node, control, Fixed(value)), at)
        _ => {
          let name = control.name()
          let (sig_span, sig_at) = match text {
            Some(ctx) => ctx.graph.signal_spans.get(expr).unwrap_or((None, at))
            None => (None, at)
          }
          let sig_atom = match text {
            Some(ctx) => sig_span.map(span => ctx.origins.atoms[span.start])
            None => None
          }
          let values_node = self.write_control_values(
            values,
            memo,
            at,
            name~,
            span=sig_span,
            signal_at=sig_at,
            atom=sig_atom,
          )
          self.emit(Control(base_node, control, Provider(values_node)), at)
        }
      }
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
  self.pair(origins.epoch.serial, 0)
  let ctx : TextWriteContext = { origins, graph: score.graph, }
  let memo : Map[@score.PatternExpr, WrittenNode] = Map([])
  let nodes : Map[Int32, WrittenNode] = Map([])
  for i, expr in score.graph.nodes {
    nodes[i] = self.write_pattern_expr(expr, memo, text=ctx)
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
            self.write_pattern_expr(layers[0].content, memo)
          } else {
            self.emit(
              Stack(
                layers.map(layer => self.write_pattern_expr(layer.content, memo)),
                None,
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
