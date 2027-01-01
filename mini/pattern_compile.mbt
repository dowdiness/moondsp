///|
let notation_drop : @pattern.Probability = try! Probability(0.5)

///|
/// These one after another. In `<a@3 b>` the step a is stretched over the 3 cycles that it
/// has in each lap.
fn[N] Slots::in_turn(
  self : Slots[N],
  slot : SlotLength,
  combine : (@score.PatternStructure[N]) -> N,
) -> N {
  match (slot, self) {
    (_, Equal([only])) => only
    (CycleShare, Equal(members)) =>
      combine(Sequence(ReadOnlyArray::from_array(members)))
    (CycleShare, Relative(slots)) => combine(Weighted(slots))
    (WholeCycle, Equal(members)) =>
      turns(members.map(each => (each, @time.CycleCount::one())), combine)
    (WholeCycle, Relative(slots)) => {
      let weights = slots.weights()
      let stretched = slots
        .members()
        .mapi((i, each) => {
          let cycles = @time.CycleCount(weights[i]) catch {
            NonPositiveCycleCount => abort("a step has a slot")
          }
          let each = if cycles == @time.CycleCount::one() {
            each
          } else {
            combine(Slow(each, @pattern.TimeScale::whole(cycles)))
          }
          (each, cycles)
        })
      turns(stretched, combine)
    }
  }
}

///|
/// Each for so many cycles of its own. Alone, one has every turn, and so all of its cycles.
fn[N] turns(
  parts : Array[(N, @time.CycleCount)],
  combine : (@score.PatternStructure[N]) -> N,
) -> N {
  match parts {
    [(only, _)] => only
    _ => combine(Turns(@pattern.Turns(parts)))
  }
}

///|
fn[W, N] fold_notation(
  syntax : NotationSyntax[W],
  rest~ : (MiniSpan) -> N,
  word~ : (W, MiniSpan) -> N raise?,
  combine~ : (@score.PatternStructure[N], MiniSpan) -> N,
) -> N raise? {
  fn step(s : NotationStep[W]) -> N raise? {
    fn lower(count : Int32) -> N raise? {
      if count == 0 {
        return match s.body {
          Rest(span) => rest(span)
          Word(w, span) => word(w, span)
          Group(inner) => fold_notation(inner, rest~, word~, combine~)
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

  let nodes = syntax.layers.map(fn(layer) raise? {
    layer.steps
    .map(step)
    .in_turn(syntax.slot, structure => combine(structure, layer.span))
  })
  match nodes {
    [only] => only
    _ => combine(Stack(ReadOnlyArray::from_array(nodes)), syntax.layers[0].span)
  }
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
fn binding_node_id(
  counters : Map[String, Int32],
  binding : String,
) -> @identity.PatternNodeId raise SourceProblem {
  let nth = counters.get(binding).unwrap_or(0)
  counters[binding] = nth + 1
  let raw = "s:binding:\{@identity.encode_name(binding)}:\{nth}"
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
        record_frame(literal, syntax.span)
        literal
      }
      Notes(syntax, ..) => {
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
        record_frame(literal, syntax.span)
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
        record_frame(literal, syntax.span)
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
      Cat(parts) =>
        turns(parts.map(part => (lower(part.0, delta), part.1)), structure => {
          @score.PatternExpr(Combine(structure))
        })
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
            @score.PatternExpr(
              Retrigger(lower(child, delta), Slice(indices, count)),
            )
          }
          Struct(syntax) => {
            let rhythm : @score.PatternTree[Unit] = fold_notation(
              syntax,
              rest=_ => Combine(Silence),
              word=(hit, _) => if hit { Leaf(()) } else { Combine(Silence) },
              combine=(s, _) => Combine(s),
            )
            @score.PatternExpr(Retrigger(lower(child, delta), Struct(rhythm)))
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
