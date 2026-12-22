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
  word : (W, MiniSpan) -> @score.PatternExpr raise?,
) -> @score.PatternExpr raise? {
  lower_notation_to_pattern_tree(syntax, word).fold(leaf=expr => expr, combine=s => {
    @score.PatternExpr(Combine(s))
  })
}

///|
fn authored_node_id(
  counters : Map[String, Int32],
  kind : String,
  value : String,
  scope~ : String = "",
) -> @identity.PatternNodeId raise SourceProblem {
  let raw = atom_name(counters, kind, value, scope~)
  @identity.PatternNodeId::from_string(raw) catch {
    _ => raise Internal("invalid authored node id for \{kind}:\{value}")
  }
}

///|
fn seed_to_scope(seed : @identity.ContentSeed) -> String {
  seed.rng_seed().reinterpret_as_uint().to_string(radix=36).pad_start(7, '0')
}

///|
fn structure_seed(
  structure : @score.PatternStructure[@identity.ContentSeed],
) -> @identity.ContentSeed {
  match structure {
    Silence => @identity.ContentSeed::from_text("silence")
    Sequence(items) =>
      @identity.ContentSeed::compose("seq", items.iter().collect(), x => x)
    Stack(items) =>
      @identity.ContentSeed::compose("stack", items.iter().collect(), x => x)
    Weighted(slots) =>
      @identity.ContentSeed::compose(
        "weighted_seq",
        slots.members(),
        x => x,
        params=slots.weights().map(w => "\{w}").join(":"),
      )
    Reverse(item) => @identity.ContentSeed::compose("rev", [item], x => x)
    Fast(item, scale) => {
      let f = scale.factor()
      @identity.ContentSeed::compose(
        "fast",
        [item],
        x => x,
        params="\{f.num}:\{f.den}",
      )
    }
    Slow(item, scale) => {
      let f = scale.factor()
      @identity.ContentSeed::compose(
        "slow",
        [item],
        x => x,
        params="\{f.num}:\{f.den}",
      )
    }
    Iter(item, cycles) =>
      if cycles.count() == 1 {
        item
      } else {
        @identity.ContentSeed::compose(
          "iter",
          [item],
          x => x,
          params="\{cycles.count()}",
        )
      }
    Ply(item, count) =>
      if count.value() == 1 {
        item
      } else {
        @identity.ContentSeed::compose(
          "ply",
          [item],
          x => x,
          params="\{count.value()}",
        )
      }
    Euclid(item, rhythm) =>
      @identity.ContentSeed::compose(
        "euclid",
        [item],
        x => x,
        params="\{rhythm}",
      )
    Degrade(item, probability, step) => {
      let salt = match step {
        Some(draw) => ":step:\{draw}"
        None => ""
      }
      @identity.ContentSeed::compose(
        "degrade",
        [item],
        x => x,
        params="\{probability.value()}\{salt}",
      )
    }
    Every(left, right, cycles) =>
      @identity.ContentSeed::compose(
        "every",
        [left, right],
        x => x,
        params="\{cycles.count()}",
      )
  }
}

///|
fn signal_shape_tag(shape : @score.SignalShape) -> String {
  match shape {
    Sine => "sine"
    Cosine => "cosine"
    Triangle => "tri"
    Saw => "saw"
    InverseSaw => "isaw"
    Ramp => "ramp"
    Square => "square"
  }
}

///|
fn[L] pattern_tree_seed(
  tree : @score.PatternTree[L],
  leaf_text : (L) -> String,
) -> @identity.ContentSeed {
  tree.fold(
    leaf=v => @identity.ContentSeed::from_text(leaf_text(v)),
    combine=structure_seed,
  )
}

///|
priv struct LoweredGraph {
  nodes : Map[Int32, @score.PatternExpr]
  leaf_entries : Array[(@score.PatternExpr, String, String, MiniSpan)]
  leaf_pos : Map[@score.PatternExpr, Int32]
  frame_entries : Array[(@score.PatternExpr, MiniSpan)]
  ref_entries : Array[(@score.PatternExpr, MiniSpan)]
  tree_entries : Array[(@score.PatternExpr, Array[(String, String, Int32)])]
  tree_positions : Map[@score.PatternExpr, Array[Int32]]
  signal_entries : Array[(@score.PatternExpr, String, String, MiniSpan?, Int32)]
  signal_pos : Map[@score.PatternExpr, Int32]
}

///|
fn[W, L] lower_tree(
  syntax : NotationSyntax[W],
  leaf : (W) -> L,
  word_key : (W) -> (String, String),
) -> (@score.PatternTree[L], Array[(String, String, Int32)], Array[Int32]) {
  let entries : Array[(String, String, Int32)] = []
  let positions : Array[Int32] = []
  let tree = lower_notation_to_pattern_tree(syntax, (w, span) => {
    let (kind, value) = word_key(w)
    entries.push((kind, value, span.start))
    positions.push(span.start)
    leaf(w)
  })
  (tree, entries, positions)
}

///|
fn build_pattern_expr_graph(
  expressions : Array[ResolvedMiniExpr],
  live : FixedArray[Bool],
) -> LoweredGraph raise SourceProblem {
  let binding_counters : Map[String, Int32] = Map([])
  let nodes : Map[Int32, @score.PatternExpr] = Map([])
  let leaf_entries : Array[(@score.PatternExpr, String, String, MiniSpan)] = []
  let leaf_pos : Map[@score.PatternExpr, Int32] = Map([])
  let frame_entries : Array[(@score.PatternExpr, MiniSpan)] = []
  let ref_entries : Array[(@score.PatternExpr, MiniSpan)] = []
  let tree_entries : Array[(@score.PatternExpr, Array[(String, String, Int32)])] = []
  let tree_positions : Map[@score.PatternExpr, Array[Int32]] = Map([])
  let signal_entries : Array[
    (@score.PatternExpr, String, String, MiniSpan?, Int32),
  ] = []
  let signal_pos : Map[@score.PatternExpr, Int32] = Map([])

  fn record_leaf(
    expr : @score.PatternExpr,
    kind : String,
    value : String,
    span : MiniSpan,
  ) -> @score.PatternExpr {
    leaf_entries.push((expr, kind, value, span))
    leaf_pos[expr] = span.start
    expr
  }

  for i, expr in expressions {
    if !live[i] {
      continue
    }
    let lowered : @score.PatternExpr = match expr.node {
      Silence => @score.PatternExpr(Combine(Silence))
      Sounds(syntax) => {
        let literal = lower_notation_to_pattern_expr(syntax, (sound, span) => {
          let leaf = match sound {
            Drum(drum) => @score.PatternExpr(Hit(drum))
            Sample(sample) => @score.PatternExpr(Sample(sample))
          }
          record_leaf(leaf, "sound", sound.name(), span)
        })
        frame_entries.push((literal, syntax.content))
        literal
      }
      Notes(syntax) => {
        let literal = lower_notation_to_pattern_expr(syntax, (pitch, span) => {
          record_leaf(
            @score.PatternExpr(Note(pitch.midi)),
            "note",
            pitch.midi.to_string(),
            span,
          )
        })
        frame_entries.push((literal, syntax.content))
        literal
      }
      Chords(syntax) => {
        let literal = lower_notation_to_pattern_expr(syntax, (chord, span) => {
          record_leaf(
            @score.PatternExpr(Chord(ReadOnlyArray::from_array(chord.notes))),
            "chord",
            chord.notes.map(n => n.to_string()).join(":"),
            span,
          )
        })
        frame_entries.push((literal, syntax.content))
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
        let id = authored_node_id(binding_counters, "binding", name)
        let node = @score.PatternExpr(
          Reference(id, nodes[definition.body.0], label=Some(name)),
        )
        ref_entries.push((node, expr.span))
        node
      }
      Instruments(NoteExpr(base), syntax) => {
        let (voices, entries, positions) = lower_tree(
          syntax,
          voice => {
            match voice {
              Instrument(inst) => @score.VoiceLeaf::Instrument(inst)
              Sample(sample) => Sample(sample)
            }
          },
          voice => ("instrument", voice.name()),
        )
        let node = @score.PatternExpr(Instruments(nodes[base.0], voices))
        tree_entries.push((node, entries))
        tree_positions[node] = positions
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
          Degrade(p) => @score.PatternExpr(Combine(Degrade(base, p, None)))
          Every(n, changed) =>
            @score.PatternExpr(Combine(Every(base, nodes[changed.0], n)))
          Jux(changed) => @score.PatternExpr(Jux(base, nodes[changed.0]))
          Slice(count, syntax) => {
            let (indices, entries, positions) = lower_tree(
              syntax,
              index => index,
              index => ("slice", "\{count}:\{index}"),
            )
            let node = @score.PatternExpr(Slice(base, indices, count))
            tree_entries.push((node, entries))
            tree_positions[node] = positions
            node
          }
          Control(key, Number(value)) => {
            let setting = @pattern.ControlSetting(key, value) catch {
              error => raise Mistake(0, Show::to_string(error))
            }
            @score.PatternExpr(SetControl(base, setting))
          }
          Control(key, Steps(syntax)) => {
            let (values, entries, positions) = lower_tree(
              syntax,
              n => @score.ControlInput::Value(n.value),
              n => ("control", "\{key}:\{n.value}"),
            )
            let node = @score.PatternExpr(ModulateControl(base, values, key))
            tree_entries.push((node, entries))
            tree_positions[node] = positions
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
            let sig_pos = signal.span
              .map(s => s.start)
              .unwrap_or(expr.span.start)
            signal_entries.push(
              (
                node,
                "signal",
                "\{key}:\{signal.signature()}",
                signal.span,
                sig_pos,
              ),
            )
            signal_pos[node] = sig_pos
            node
          }
        }
      }
    }
    nodes[i] = lowered
  }
  {
    nodes,
    leaf_entries,
    leaf_pos,
    frame_entries,
    ref_entries,
    tree_entries,
    tree_positions,
    signal_entries,
    signal_pos,
  }
}

///|
priv enum OuterScopeOp {
  Unary(String, String)
  Binary(String, @identity.ContentSeed, String)
}

///|
fn apply_outer_ops(
  base : @identity.ContentSeed,
  ops : Array[OuterScopeOp],
) -> @identity.ContentSeed {
  let mut acc = base
  for i = ops.length() - 1; i >= 0; i = i - 1 {
    acc = match ops[i] {
      Unary(kind, params) =>
        @identity.ContentSeed::compose(kind, [acc], x => x, params~)
      Binary(kind, side, params) =>
        @identity.ContentSeed::compose(kind, [acc, side], x => x, params~)
    }
  }
  acc
}

///|
/// Derive per-member scope hashes directly from the normalized `PatternExpr`
/// DAG. Transparent wrappers (`Fast`/`Slow`/`Reverse`/`Iter`/`Ply`/`Degrade`/
/// `SetControl`/`ModulateControl`/`Instruments`) distribute across `Stack`
/// boundaries (both explicit `stack(...)` and comma-separated overlays), while
/// `Reference` boundaries keep each `let` definition's body independent.
fn compute_expr_scopes(
  expressions : Array[ResolvedMiniExpr],
  live : FixedArray[Bool],
  graph : LoweredGraph,
) -> Map[Int32, String] {
  let seed_memo : Map[@score.PatternExpr, @identity.ContentSeed] = Map([])
  fn expr_seed(expr : @score.PatternExpr) -> @identity.ContentSeed {
    if seed_memo.get(expr) is Some(cached) {
      return cached
    }
    let seed = match expr.kind {
      Combine(structure) => structure_seed(structure.map(expr_seed))
      Hit(drum) =>
        @identity.ContentSeed::from_text(@sound.Sound::Hit(drum).content())
      Sample(sample) =>
        @identity.ContentSeed::from_text(
          @sound.Sound::Play(sample, pitch=sample.root_pitch().midi()).content(),
        )
      Note(midi) =>
        @identity.ContentSeed::from_text(
          @sound.Sound::Note(@sound.Instrument::default(), pitch=midi).content(),
        )
      Chord(notes) =>
        @identity.ContentSeed::from_text(
          "chord:\{notes.iter().map(n => n.to_string()).collect().join(":")}",
        )
      Reference(_, _, label~) =>
        @identity.ContentSeed::from_text("ref:\{label.unwrap_or("")}")
      Jux(base, changed) =>
        @identity.ContentSeed::compose("jux", [base, changed], expr_seed)
      Instruments(base, voices) => {
        let side = pattern_tree_seed(voices, v => {
          match v {
            Instrument(inst) => "instrument:\{inst.name()}"
            Sample(sample) => "instrument:\{sample.name()}"
          }
        })
        @identity.ContentSeed::compose("instruments", [expr_seed(base), side], x =>
          x)
      }
      Slice(base, indices, count) => {
        let side = pattern_tree_seed(indices, idx => "slice:\{count}:\{idx}")
        @identity.ContentSeed::compose(
          "slice",
          [expr_seed(base), side],
          x => x,
          params="\{count}",
        )
      }
      SetControl(base, setting) =>
        @identity.ContentSeed::compose(
          "set_control",
          [expr_seed(base)],
          x => x,
          params="\{setting.key()}:\{setting.value()}",
        )
      ModulateControl(base, values, key) => {
        let side = pattern_tree_seed(values, input => {
          match input {
            Value(v) => "control:\{key}:\{v}"
            Signal(shape, low~, high~, rate~) => {
              let f = rate.factor()
              "signal:\{key}:\{signal_shape_tag(shape)}:\{low}:\{high}:\{f.num}:\{f.den}"
            }
          }
        })
        @identity.ContentSeed::compose(
          "modulate_control",
          [expr_seed(base), side],
          x => x,
          params="\{key}",
        )
      }
    }
    seed_memo[expr] = seed
    seed
  }

  let scopes : Map[Int32, String] = Map([])
  let visited_defs : Map[@score.PatternExpr, Unit] = Map([])
  let pending_defs : Array[@score.PatternExpr] = []
  fn enqueue_def(target : @score.PatternExpr) -> Unit {
    if !visited_defs.contains(target) {
      visited_defs[target] = ()
      pending_defs.push(target)
    }
  }

  fn assign_subtree(
    expr : @score.PatternExpr,
    scope : String,
    seen : Map[@score.PatternExpr, Unit],
  ) -> Unit {
    if seen.contains(expr) {
      return
    }
    seen[expr] = ()
    if graph.leaf_pos.get(expr) is Some(pos) && !scopes.contains(pos) {
      scopes[pos] = scope
    }
    if graph.tree_positions.get(expr) is Some(positions) {
      for pos in positions {
        if !scopes.contains(pos) {
          scopes[pos] = scope
        }
      }
    }
    if graph.signal_pos.get(expr) is Some(pos) && !scopes.contains(pos) {
      scopes[pos] = scope
    }
    match expr.kind {
      Combine(structure) =>
        structure.each_child(child => assign_subtree(child, scope, seen))
      Reference(_, target, ..) => enqueue_def(target)
      Jux(base, changed) => {
        assign_subtree(base, scope, seen)
        assign_subtree(changed, scope, seen)
      }
      Instruments(base, _)
      | Slice(base, _, _)
      | SetControl(base, _)
      | ModulateControl(base, _, _) => assign_subtree(base, scope, seen)
      Hit(_) | Sample(_) | Note(_) | Chord(_) => ()
    }
  }

  fn walk(expr : @score.PatternExpr, outer : Array[OuterScopeOp]) -> Unit {
    match expr.kind {
      Combine(Silence) => ()
      Combine(Stack(children)) =>
        for child in children {
          walk(child, outer)
        }
      Combine(Fast(child, scale)) => {
        let f = scale.factor()
        outer.push(Unary("fast", "\{f.num}:\{f.den}"))
        walk(child, outer)
        ignore(outer.pop())
      }
      Combine(Slow(child, scale)) => {
        let f = scale.factor()
        outer.push(Unary("slow", "\{f.num}:\{f.den}"))
        walk(child, outer)
        ignore(outer.pop())
      }
      Combine(Reverse(child)) => {
        outer.push(Unary("rev", ""))
        walk(child, outer)
        ignore(outer.pop())
      }
      Combine(Iter(child, cycles)) =>
        if cycles.count() == 1 {
          walk(child, outer)
        } else {
          outer.push(Unary("iter", "\{cycles.count()}"))
          walk(child, outer)
          ignore(outer.pop())
        }
      Combine(Ply(child, count)) =>
        if count.value() == 1 {
          walk(child, outer)
        } else {
          outer.push(Unary("ply", "\{count.value()}"))
          walk(child, outer)
          ignore(outer.pop())
        }
      Combine(Degrade(child, probability, step)) => {
        let salt = match step {
          Some(draw) => ":step:\{draw}"
          None => ""
        }
        outer.push(Unary("degrade", "\{probability.value()}\{salt}"))
        walk(child, outer)
        ignore(outer.pop())
      }
      SetControl(child, setting) => {
        outer.push(Unary("set_control", "\{setting.key()}:\{setting.value()}"))
        walk(child, outer)
        ignore(outer.pop())
      }
      ModulateControl(child, values, key) => {
        let wrapper_scope = seed_to_scope(
          apply_outer_ops(expr_seed(expr), outer),
        )
        if graph.tree_positions.get(expr) is Some(positions) {
          for pos in positions {
            if !scopes.contains(pos) {
              scopes[pos] = wrapper_scope
            }
          }
        }
        if graph.signal_pos.get(expr) is Some(pos) && !scopes.contains(pos) {
          scopes[pos] = wrapper_scope
        }
        let side = pattern_tree_seed(values, input => {
          match input {
            Value(v) => "control:\{key}:\{v}"
            Signal(shape, low~, high~, rate~) => {
              let f = rate.factor()
              "signal:\{key}:\{signal_shape_tag(shape)}:\{low}:\{high}:\{f.num}:\{f.den}"
            }
          }
        })
        outer.push(Binary("modulate_control", side, "\{key}"))
        walk(child, outer)
        ignore(outer.pop())
      }
      Instruments(child, voices) => {
        let wrapper_scope = seed_to_scope(
          apply_outer_ops(expr_seed(expr), outer),
        )
        if graph.tree_positions.get(expr) is Some(positions) {
          for pos in positions {
            if !scopes.contains(pos) {
              scopes[pos] = wrapper_scope
            }
          }
        }
        let side = pattern_tree_seed(voices, v => {
          match v {
            Instrument(inst) => "instrument:\{inst.name()}"
            Sample(sample) => "instrument:\{sample.name()}"
          }
        })
        outer.push(Binary("instruments", side, ""))
        walk(child, outer)
        ignore(outer.pop())
      }
      Reference(_, target, ..) => enqueue_def(target)
      Hit(_)
      | Sample(_)
      | Note(_)
      | Chord(_)
      | Combine(Sequence(_))
      | Combine(Weighted(_))
      | Combine(Euclid(_, _))
      | Combine(Every(_, _, _))
      | Jux(_, _)
      | Slice(_, _, _) => {
        let member_scope = seed_to_scope(
          apply_outer_ops(expr_seed(expr), outer),
        )
        assign_subtree(expr, member_scope, Map([]))
      }
    }
  }

  let has_parent : FixedArray[Bool] = FixedArray::make(
    expressions.length(),
    false,
  )
  for i, expr in expressions {
    if !live[i] {
      continue
    }
    match expr.node {
      Stack(children) =>
        for child in children {
          has_parent[child.0] = true
        }
      Reference(_, def) => has_parent[def.body.0] = true
      Instruments(NoteExpr(base), _) => has_parent[base.0] = true
      Apply(base, transform) => {
        has_parent[base.0] = true
        match transform {
          Every(_, changed) | Jux(changed) => has_parent[changed.0] = true
          _ => ()
        }
      }
      _ => ()
    }
  }
  for i = expressions.length() - 1; i >= 0; i = i - 1 {
    if !live[i] || has_parent[i] {
      continue
    }
    if graph.nodes.get(i) is Some(root) {
      walk(root, [])
    }
  }
  while pending_defs.pop() is Some(target) {
    walk(target, [])
  }
  scopes
}

///|
fn compute_score_scopes(
  expressions : Array[ResolvedMiniExpr],
  live : FixedArray[Bool],
) -> Map[Int32, String] raise SourceProblem {
  let graph = build_pattern_expr_graph(expressions, live)
  compute_expr_scopes(expressions, live, graph)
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
  let graph = build_pattern_expr_graph(expressions, live)
  let anchors : @score.SourceAnchors? = match origins {
    None => None
    Some(o) => {
      let scopes = compute_expr_scopes(expressions, live, graph)
      let counters : Map[String, Int32] = Map([])
      let anchors = @score.SourceAnchors()
      for entry in graph.leaf_entries {
        let (expr, kind, value, span) = entry
        let scope = scopes.get(span.start).unwrap_or("")
        anchors.attach_node_id(
          expr,
          authored_node_id(counters, kind, value, scope~),
        )
        guard o.atoms.get(span.start) is Some(atom) else {
          raise Internal("missing source atom at \{span.start}")
        }
        anchors.attach_atom(expr, atom)
      }
      for entry in graph.frame_entries {
        let (expr, span) = entry
        guard o.frames.get(span.start) is Some(frame) else {
          raise Internal("missing source frame at \{span.start}")
        }
        anchors.attach_frame(expr, frame)
      }
      for entry in graph.ref_entries {
        let (expr, span) = entry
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
      for entry in graph.tree_entries {
        let (expr, items) = entry
        let ids : Array[@identity.PatternNodeId] = []
        for item in items {
          let (kind, value, pos) = item
          let scope = scopes.get(pos).unwrap_or("")
          ids.push(authored_node_id(counters, kind, value, scope~))
        }
        anchors.attach_tree_ids(expr, ReadOnlyArray::from_array(ids))
      }
      for entry in graph.signal_entries {
        let (expr, kind, value, span, sig_pos) = entry
        let scope = scopes.get(sig_pos).unwrap_or("")
        let sig_id = authored_node_id(counters, kind, value, scope~)
        anchors.attach_tree_ids(expr, ReadOnlyArray::from_array([sig_id]))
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
