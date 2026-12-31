///|
fn semantic_atom_name(kind : String, value : String) -> String {
  "s:\{kind}:\{@identity.encode_name(value)}"
}

///|
fn[L] validate_pattern_tree(
  tree : @score.PatternTree[L],
  validate_leaf : (L) -> Unit raise SongProblem,
  visits : Ref[Int32],
  depth : Int32,
) -> Unit raise SongProblem {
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
/// `catalog` must declare `control`.
fn require_control_declared(
  catalog : @palette.Catalog,
  control : @score.ScoreControl,
) -> Unit raise SongProblem {
  match control {
    Common(key) =>
      if key.is_instrument_param() {
        raise Invalid(None, "no instrument declares the control '\{key}'")
      }
    Declared(declared) =>
      if !catalog.declares(declared) {
        raise Invalid(
          None,
          "this catalog does not declare the same control '\{declared.name}'",
        )
      }
  }
}

///|
/// `control` must admit `value`.
fn require_control_value(
  control : @score.ScoreControl,
  value : Double,
) -> Unit raise SongProblem {
  match control {
    Common(key) =>
      if !key.admits(value) {
        raise Invalid(None, "\{@pattern.InvalidControl(key, value)}")
      }
    Declared(declared) =>
      if declared.refusing(value) is Some((_, spec)) {
        raise Invalid(
          None,
          "control '\{declared.name}' expects a value between \{spec.min} and \{spec.max}, got \{value}",
        )
      }
  }
}

///|
fn require_issued(
  catalog : @palette.Catalog,
  sound : @palette.Sound,
) -> Unit raise SongProblem {
  guard catalog.contains(sound) else {
    raise Invalid(None, "sound '\{sound.name()}' is from another catalog")
  }
}

///|
/// Validate catalog membership, pitch finiteness, and construction limits.
fn validate_pattern_expr(
  expr : @score.PatternExpr,
  catalog : @palette.Catalog,
  visits : Ref[Int32],
  depth : Int32,
) -> Unit raise SongProblem {
  guard depth <= PATTERN_EXPR_MAX_DEPTH else { raise OverLimit(Nesting(0)) }
  visits.val = add_visits(visits.val, 1)
  guard visits.val <= CONSTRUCTION_LIMIT else {
    raise OverLimit(Exhausted(Construction, 0))
  }
  fn visit_child(child : @score.PatternExpr) -> Unit raise SongProblem {
    validate_pattern_expr(child, catalog, visits, depth + 1)
  }
  match expr.kind {
    Chord(sound, _) => require_issued(catalog, sound)
    Play({ sound, pitch, }) => {
      require_issued(catalog, sound)
      guard !pitch.is_nan() && !pitch.is_inf() else {
        raise Invalid(None, "pitch must be finite")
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
    Retrigger(base, Slice(indices, _)) => {
      visit_child(base)
      validate_pattern_tree(indices, _ => (), visits, depth + 1)
    }
    Retrigger(base, Struct(rhythm)) => {
      visit_child(base)
      validate_pattern_tree(rhythm, _ => (), visits, depth + 1)
    }
    Control(base, control, Leaf(Value(value))) => {
      visit_child(base)
      require_control_declared(catalog, control)
      require_control_value(control, value)
    }
    Control(base, control, values) => {
      visit_child(base)
      require_control_declared(catalog, control)
      validate_pattern_tree(
        values,
        input => {
          match input {
            Value(value) => require_control_value(control, value)
            Signal(_, low~, high~, ..) => {
              require_control_value(control, low)
              require_control_value(control, high)
            }
          }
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
/// Shared memoization key for all `Silence` leaves so freshly allocated
/// `Combine(Silence)` nodes reuse a single emitted silence instruction.
let composed_silence_key : @score.PatternExpr = @score.PatternExpr(
  Combine(Silence),
)

///|
fn ScoreWriter::write_shared_silence(
  self : ScoreWriter,
  memo : Map[@score.PatternExpr, WrittenNode],
  at : Int32,
) -> WrittenNode raise SongProblem {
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
) -> WrittenNode raise SongProblem {
  match structure {
    Silence => self.write_shared_silence(memo, at)
    Sequence(children) => self.emit(Sequence(children.iter().collect()), at)
    Stack(children) => self.emit(Stack(children.iter().collect(), None), at)
    Weighted(slots) => self.emit(Weighted(slots), at)
    Turns(turns) => self.emit(Turns(turns), at)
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
  write_leaf : (L) -> WrittenNode raise SongProblem,
) -> WrittenNode raise SongProblem {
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
  signal_at~ : Int32,
  atom~ : @identity.SourceAtomId?,
) -> WrittenNode raise SongProblem {
  self.write_pattern_tree(values, memo, at, leaf => {
    match leaf {
      Value(value) => self.emit(Number(name, value), at)
      Signal(shape, low~, high~, rate~) => {
        let signal : MiniSignal = { shape, low, high, rate, }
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
  call : EffectCall,
  memo : Map[@score.PatternExpr, WrittenNode],
) -> WrittenNode raise SongProblem {
  if child.summary.shape is Empty {
    return child
  }
  let mut node = child
  let readers : Array[Int32?] = []
  for i, given in call.values {
    readers.push(
      if given.as_known.is_fixed() {
        None
      } else {
        let at = given.as_known.at
        let name = "\{call.name}:\{i}"
        let values = given.tree
        let provider = self.write_control_values(
          values,
          memo,
          at,
          name~,
          signal_at=at,
          atom=None,
        )
        node = self.emit(Given(node, provider), at)
        Some(node.node.0)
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
  source? : SourceMap,
) -> WrittenNode raise SongProblem {
  if memo.get(expr) is Some(written) {
    return written
  }
  let at = if source is Some(src) && src.expr_pos.get(expr) is Some(pos) {
    pos
  } else {
    0
  }
  let atom = source.bind(src => src.leaf_atoms.get(expr))
  fn write_child(child : @score.PatternExpr) -> WrittenNode raise SongProblem {
    self.write_pattern_expr(child, memo, source?)
  }
  let raw = match expr.kind {
    Combine(Silence) => self.write_shared_silence(memo, at)
    Combine(Stack(children)) => {
      let written_as = source.bind(src => src.stacks.get(expr))
      let nodes = children.iter().collect().map(write_child)
      self.emit(Stack(nodes, written_as), at)
    }
    Combine(structure) =>
      self.write_pattern_structure(structure.map(write_child), memo, at)
    Reference(id, target, ..) =>
      match source {
        Some(src) if src.effects.get(expr) is Some(effect) =>
          self.write_effect(write_child(target), effect.atom, effect, memo)
        Some(src) => {
          guard src.ref_edges.get(expr) is Some(edge) else {
            raise Internal("missing reference origin")
          }
          self.emit(Reference(write_child(target), edge, id.0), at)
        }
        None => write_child(target)
      }
    Play(note) => {
      self.said.sounds.insert(note.sound.code())
      let name = semantic_atom_name(
        "note",
        "\{note.sound.name()}:\{note.pitch}",
      )
      self.emit(Note(note, atom, name), at)
    }
    Chord(sound, notes) => {
      self.said.sounds.insert(sound.code())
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
        self.said.sounds.insert(sound.code())
        let name = semantic_atom_name("instrument", sound.name())
        self.emit(Voice(sound, name), at)
      })
      self.emit(Instruments(base_node, voices_node), at)
    }
    Retrigger(base, Slice(indices, count)) => {
      let base_node = write_child(base)
      let indices_node = self.write_pattern_tree(indices, memo, at, index => {
        self.emit(
          Trigger(
            Some(
              (count, index, semantic_atom_name("slice", "\{count}:\{index}")),
            ),
          ),
          at,
        )
      })
      self.emit(Retrigger(base_node, indices_node, Some(count)), at)
    }
    Retrigger(base, Struct(rhythm)) => {
      let base_node = write_child(base)
      let rhythm_node = self.write_pattern_tree(rhythm, memo, at, _ => {
        self.emit(Trigger(None), at)
      })
      self.emit(Retrigger(base_node, rhythm_node, None), at)
    }
    Control(base, control, values) => {
      let base_node = write_child(base)
      self.said.add(control, values)
      match values {
        Leaf(Value(value)) =>
          self.emit(Control(base_node, control, Fixed(value)), at)
        _ => {
          let name = control.name()
          let signal = if source is Some(src) &&
            src.signals.get(expr) is Some(origin) {
            origin
          } else {
            { at, atom: None, }
          }
          let values_node = self.write_control_values(
            values,
            memo,
            at,
            name~,
            signal_at=signal.at,
            atom=signal.atom,
          )
          self.emit(Control(base_node, control, Provider(values_node)), at)
        }
      }
    }
  }
  let written = if source is Some(src) &&
    src.frame_atoms.get(expr) is Some(frame) {
    self.emit(Frame(raw, frame), at)
  } else {
    raw
  }
  memo.set(expr, written)
  written
}
