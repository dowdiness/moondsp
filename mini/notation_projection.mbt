///|
priv struct NotationProjectionModifier {
  kind : String
  from : Int32
  to : Int32
  value : Double
  args : Array[Int32]
}

///|
priv struct NotationProjectionNode {
  kind : String
  from : Int32
  base_to : Int32
  mut end : Int32
  value : String
  mut parent : Int32?
  children : Array[Int32]
  /// The slots a step takes of its layer.
  mut weight : Int32
  /// How long one slot of a sequence lasts; other nodes have no slots.
  slot : SlotLength?
  modifiers : Array[NotationProjectionModifier]
}

///|
const NOTATION_PROJECTION_NODE_LIMIT : Int32 = 2048

///|
const NOTATION_PROJECTION_EVENT_LIMIT : Int32 = 2048

///|
const NOTATION_PROJECTION_WORK_LIMIT : Double = 28000.0

///|
const NOTATION_PROJECTION_CYCLE_LIMIT : Int32 = 64

///|
/// The source tree the editor draws, children before their parents.
priv struct NotationProjection {
  /// The projected notation, whose spans count from its first code unit.
  content : String
  nodes : Array[NotationProjectionNode]
  /// Maps `(from, base_to)` of each atom node (word or rest) to its node index.
  atom_by_span : Map[(Int32, Int32), Int32]
  mut has_rests : Bool
}

///|
fn NotationProjection::node(
  self : NotationProjection,
  kind : String,
  span : MiniSpan,
  value : String,
  children : Array[Int32],
  slot? : SlotLength,
) -> Int32 raise SourceProblem {
  guard self.nodes.length() < NOTATION_PROJECTION_NODE_LIMIT else {
    raise OverLimit(NotationNodes)
  }
  let index = self.nodes.length()
  for child in children {
    self.nodes[child].parent = Some(index)
  }
  self.nodes.push({
    kind,
    from: span.start,
    base_to: span.end,
    end: span.end,
    value,
    parent: None,
    children,
    weight: 1,
    slot,
    modifiers: [],
  })
  if kind == "atom" {
    self.atom_by_span[(span.start, span.end)] = index
  }
  index
}

///|
/// The node standing for these layers: the only layer, or a parallel node.
fn[W] NotationProjection::layers(
  self : NotationProjection,
  syntax : NotationSyntax[W],
) -> Int32 raise SourceProblem {
  let layers = syntax.layers
  let roots = layers.map(layer => self.layer(layer, syntax.slot))
  guard roots.length() > 1 else { return roots[0] }
  self.node(
    "parallel",
    { start: layers[0].span.start, end: layers[layers.length() - 1].span.end, },
    "",
    roots,
  )
}

///|
/// The node standing for a layer: its only step when a weight could not change
/// how long that lasts, or else a sequence node.
fn[W] NotationProjection::layer(
  self : NotationProjection,
  layer : NotationLayer[W],
  slot : SlotLength,
) -> Int32 raise SourceProblem {
  let steps = layer.steps.members()
  let children = steps.map(step => self.step(step))
  for index, step in steps {
    self.nodes[children[index]].weight = step.slots().value
  }
  if (slot, layer.steps) is (CycleShare, Equal([_])) {
    return children[0]
  }
  self.node("sequence", layer.span, "", children, slot~)
}

///|
fn[W] NotationProjection::step(
  self : NotationProjection,
  step : NotationStep[W],
) -> Int32 raise SourceProblem {
  let index = match step.body {
    Rest(span) => {
      self.has_rests = true
      self.node("atom", span, "~", [])
    }
    Word(_, span) => self.node("atom", span, self.word_text(span), [])
    Group(inner) => self.node("group", inner.span, "", [self.layers(inner)])
  }
  let modifiers : Array[NotationProjectionModifier] = step.modifiers.map(modifier => {
    let (kind, value, args) = match modifier.kind {
      Euclid(_, written~) =>
        (
          "euclid",
          written.pulses.to_double(),
          [written.pulses, written.steps, written.rotation],
        )
      Repeat(n) => ("repeat", n.count.to_double(), [])
      Slow(n) => ("slow", n.count.to_double(), [])
      Degrade(..) => ("degrade", 0.5, [])
    }
    { kind, from: modifier.span.start, to: modifier.span.end, value, args, }
  })
  if step.weight is Some(weight) {
    modifiers.push({
      kind: "weight",
      from: weight.span.start,
      to: weight.span.end,
      value: weight.slots.value.to_double(),
      args: [],
    })
  }
  // The editor reads modifiers in written order.
  modifiers.sort_by_key(modifier => modifier.from)
  let node = self.nodes[index]
  for modifier in modifiers {
    node.modifiers.push(modifier)
    node.end = modifier.to
  }
  index
}

///|
fn NotationProjection::word_text(
  self : NotationProjection,
  span : MiniSpan,
) -> String {
  self.content[span.start:span.end].to_owned()
}

///|
fn projection_modifier_json(modifier : NotationProjectionModifier) -> Json {
  {
    "kind": Json(modifier.kind),
    "from": Json(modifier.from),
    "to": Json(modifier.to),
    "value": Json(modifier.value),
    "args": Json::array(modifier.args.map(value => Json(value))),
  }
}

///|
fn projection_node_json(node : NotationProjectionNode) -> Json {
  {
    "kind": Json(node.kind),
    "from": Json(node.from),
    "baseTo": Json(node.base_to),
    "end": Json(node.end),
    "value": Json(node.value),
    "parent": match node.parent {
      Some(parent) => Json(parent)
      None => Json::null()
    },
    "children": Json::array(node.children.map(child => Json(child))),
    "weight": Json(node.weight),
    "slot": match node.slot {
      Some(CycleShare) => "share"
      Some(WholeCycle) => "cycle"
      None => Json::null()
    },
    "modifiers": Json::array(node.modifiers.map(projection_modifier_json)),
  }
}

///|
fn projection_atom_id(
  epoch : @identity.SourceEpoch,
  node_index : Int32,
) -> @identity.SourceAtomId raise SourceProblem {
  @identity.SourceAtomId(epoch, (node_index + 1).to_int64()) catch {
    _ => raise Internal("invalid projection node index \{node_index}")
  }
}

///|
fn query_projected_events(
  expr : @score.PatternExpr,
  anchors : @score.SourceAnchors,
  span : Int32,
  rests_only~ : Bool,
) -> Array[Json] raise SourceProblem {
  let reader = @score.ScoreReader::of_expr(expr, anchors~)
  let arc = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(span),
  )
  let queried = reader.events(during=arc) catch {
    TimeOverflow =>
      raise Mistake(0, "notation projection exceeds the exact time range")
    TooLarge => raise Mistake(0, "\{@score.ScoreQueryError::TooLarge}")
  }
  guard queried.length() <= NOTATION_PROJECTION_EVENT_LIMIT else {
    raise Mistake(
      0,
      "notation projection exceeds \{NOTATION_PROJECTION_EVENT_LIMIT} emitted events",
    )
  }
  let span_end = span.to_double()
  let projected : Array[Json] = []
  for event in queried {
    let start = event.whole.start.to_double()
    if start >= 0.0 && start < span_end {
      match event.atom {
        Some(atom) => {
          let node = atom.serial.to_int() - 1
          let pitch : Json = if rests_only {
            Json::null()
          } else {
            Json(event.value.note.pitch)
          }
          projected.push({
            "node": Json(node),
            "start": Json(start),
            "end": Json(event.whole.end.to_double()),
            "pitch": pitch,
          })
        }
        None =>
          if !rests_only {
            raise Internal("compiled projection event is missing source atom")
          }
      }
    }
  }
  projected
}

///|
/// Parse notation once and project its source tree, timed events, and (for
/// `note` notation) timed rests directly via `ScoreReader`.
pub fn project_notation(
  kind : String,
  content : String,
  catalog~ : @palette.Catalog = @palette.Catalog::standard(),
) -> Json raise SourceProblem {
  check_length(content)
  match kind {
    "sound" =>
      project_notation_full(
        content,
        sounds_of(catalog),
        (sound, _) => @score.PatternExpr(Play(@palette.Note(sound))),
        project_rests=false,
      )
    "note" =>
      project_notation_full(
        content,
        pitches(),
        (pitch, _) => {
          @score.PatternExpr(
            Play({ sound: @palette.default_sound, pitch: pitch.midi, }),
          )
        },
        project_rests=true,
      )
    "chord" =>
      project_notation_full(
        content,
        chord_names(),
        (chord, span) => {
          @score.PatternExpr(
            Chord(
              @palette.default_sound,
              ReadOnlyArray::from_array(chord.default_voiced(span).notes),
            ),
          )
        },
        project_rests=false,
      )
    _ => raise Mistake(0, "kind must be note, sound, or chord")
  }
}

///|
fn[W] project_notation_full(
  content : String,
  vocabulary : NotationVocabulary[W],
  word_expr : (W, MiniSpan) -> @score.PatternExpr raise SourceProblem,
  project_rests~ : Bool,
) -> Json raise SourceProblem {
  let syntax = NotationSyntax::parse(content, vocabulary, at=0)
  let projection = NotationProjection::{
    content,
    nodes: [],
    atom_by_span: Map([]),
    has_rests: false,
  }
  let root = projection.layers(syntax)
  let epoch = @identity.SourceEpoch::SourceEpoch(1L) catch {
    _ => raise Internal("invalid projection epoch")
  }
  let atom_ids : Map[(Int32, Int32), @identity.SourceAtomId] = Map([])
  for key, node_index in projection.atom_by_span {
    atom_ids[key] = projection_atom_id(epoch, node_index)
  }
  let anchors = @score.SourceAnchors()
  let expr = fold_notation(
    syntax,
    rest=_ => @score.PatternExpr(Combine(Silence)),
    word=fn(w, span) raise SourceProblem {
      let leaf = word_expr(w, span)
      if atom_ids.get((span.start, span.end)) is Some(atom_id) {
        anchors.attach_atom(leaf, atom_id)
      }
      leaf
    },
    combine=(s, _) => @score.PatternExpr(Combine(s)),
  )
  guard expr.entry_period() is Some(period) else {
    raise OverLimit(Song(EntryPeriod))
  }
  let span_value = period.cycles.numerator.to_double().max(1.0)
  guard span_value <= NOTATION_PROJECTION_CYCLE_LIMIT.to_double() else {
    raise Mistake(
      0,
      "The visual editor shows patterns of up to \{NOTATION_PROJECTION_CYCLE_LIMIT} cycles; this one repeats after \{span_value.to_int()}. Edit it as text.",
    )
  }
  @song.check_expr_limits(
    expr,
    span_value,
    work_limit=NOTATION_PROJECTION_WORK_LIMIT,
    from_cycle_start=true,
  ) catch {
    err => raise SourceProblem::from_song(err)
  }
  let span = span_value.to_int()
  let events = query_projected_events(expr, anchors, span, rests_only=false)
  let rests = if project_rests && projection.has_rests {
    let rest_anchors = @score.SourceAnchors()
    let rest_expr = fold_notation(
      syntax,
      rest=span => {
        let leaf = @score.PatternExpr(
          Play({ sound: @palette.default_sound, pitch: 0.0, }),
        )
        if atom_ids.get((span.start, span.end)) is Some(atom_id) {
          rest_anchors.attach_atom(leaf, atom_id)
        }
        leaf
      },
      word=word_expr,
      combine=(s, _) => @score.PatternExpr(Combine(s)),
    )
    @song.check_expr_limits(
      rest_expr,
      span_value,
      work_limit=NOTATION_PROJECTION_WORK_LIMIT,
      from_cycle_start=true,
    ) catch {
      err => raise SourceProblem::from_song(err)
    }
    let rest_result = query_projected_events(
      rest_expr,
      rest_anchors,
      span,
      rests_only=true,
    )
    guard events.length() + rest_result.length() <=
      NOTATION_PROJECTION_EVENT_LIMIT else {
      raise Mistake(
        0,
        "notation projection exceeds \{NOTATION_PROJECTION_EVENT_LIMIT} emitted events",
      )
    }
    rest_result
  } else {
    []
  }
  {
    "roots": Json::array([Json(root)]),
    "nodes": Json::array(projection.nodes.map(projection_node_json)),
    "events": Json::array(events),
    "rests": Json::array(rests),
    "span": Json(span_value),
  }
}
