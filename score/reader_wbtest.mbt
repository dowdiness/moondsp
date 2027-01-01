///|
/// Makes random scores. Equal seeds make equal ones.
priv struct ScoreDice {
  mut state : UInt64
  /// What an expression can be used twice from.
  made : Array[PatternExpr]
  /// How often each operation came.
  seen : Map[String, Int32]
}

///|
fn ScoreDice::below(self : ScoreDice, n : Int32) -> Int32 {
  let mut x = self.state
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  self.state = x
  ((x >> 11) % n.to_uint64()).to_int()
}

///|
fn[T] ScoreDice::pick(self : ScoreDice, items : ArrayView[T]) -> T {
  items[self.below(items.length())]
}

///|
fn ScoreDice::fraction(self : ScoreDice) -> @time.Rational {
  let (n, d) = self.pick(
    [(1L, 2L), (2L, 1L), (3L, 2L), (2L, 3L), (4L, 1L), (1L, 3L), (5L, 4L)][:],
  )
  @time.Rational(n, d)
}

///|
fn[L] PatternTree::text(self : PatternTree[L], leaf : (L) -> String) -> String {
  self.fold(combine=structure_text, leaf~)
}

///|
fn structure_text(structure : PatternStructure[String]) -> String {
  let parts = []
  structure.each_child(child => parts.push(child))
  let inner = parts.join(", ")
  match structure {
    Silence => "~"
    Sequence(_) => "seq(\{inner})"
    Stack(_) => "stack(\{inner})"
    Weighted(slots) =>
      "weighted[\{slots.weights().map(w => "\{w}").join(",")}](\{inner})"
    Turns(turns) => "cat[\{turns.lengths()}](\{inner})"
    Reverse(_) => "rev(\{inner})"
    Fast(_, scale) => "fast[\{scale.factor}](\{inner})"
    Slow(_, scale) => "slow[\{scale.factor}](\{inner})"
    Shift(_, delta) => "late[\{delta}](\{inner})"
    Iter(_, cycles) => "iter[\{cycles.count}](\{inner})"
    LoopCycle(_, span) => "loop[\{span.start},\{span.cycles.count}](\{inner})"
    Scramble(_, s) =>
      "scramble[\{s.slots},\{s.probability.value},\{s.seed}](\{inner})"
    Ply(_, count) => "ply[\{count.value}](\{inner})"
    Euclid(_, rhythm) => "euclid[\{rhythm}](\{inner})"
    Degrade(_, p, step) => "drop[\{p.value},\{step is Some(_)}](\{inner})"
    Every(_, _, cycles) => "every[\{cycles.count}](\{inner})"
  }
}

///|
fn PatternExpr::text(self : PatternExpr) -> String {
  match self.kind {
    Combine(structure) => structure_text(structure.map(PatternExpr::text))
    Play(note) => "\{note.sound.name()}:\{note.pitch}"
    Chord(_, notes) => "chord[\{notes.iter().map(n => "\{n}").join(",")}]"
    Reference(id, child, ..) => "\{id.0}=(\{child.text()})"
    Jux(base, changed) => "jux(\{base.text()}, \{changed.text()})"
    Instruments(base, voices) =>
      "voices(\{base.text()}, \{voices.text(s => s.name())})"
    Retrigger(base, Struct(rhythm)) =>
      "struct(\{base.text()}, \{rhythm.text(_ => "x")})"
    Retrigger(base, Slice(indices, n)) =>
      "slice[\{n}](\{base.text()}, \{indices.text(i => "\{i}")})"
    Control(base, control, values) => {
      let values = values.text(input => {
        match input {
          Value(value) => "\{value}"
          Signal(shape, low~, high~, rate~) =>
            "\{shape.name()}[\{low},\{high},\{rate.factor}]"
        }
      })
      "\{control.name()}(\{base.text()}, \{values})"
    }
  }
}

///|
/// One of the operations on time, over children from `child`.
fn[N] ScoreDice::structure(
  self : ScoreDice,
  child : () -> N raise,
) -> PatternStructure[N] raise {
  let children = (most : Int32) => {
    ReadOnlyArray::makei(1 + self.below(most), _ => child())
  }
  let probability = @pattern.Probability(self.pick([0.25, 0.5, 0.75, 0.0, 1.0]))
  let cycles = @time.CycleCount(1 + self.below(4))
  let (name, structure) : (String, PatternStructure[N]) = match self.below(18) {
    0 => ("silence", Silence)
    1 | 2 => ("sequence", Sequence(children(4)))
    3 => ("stack", Stack(children(3)))
    4 =>
      (
        "weighted",
        Weighted(
          @pattern.WeightedSlots(
            Array::makei(1 + self.below(3), _ => (child(), 1 + self.below(3))),
          ),
        ),
      )
    5 =>
      (
        "turns",
        Turns(
          @pattern.Turns(
            Array::makei(1 + self.below(3), _ => {
              (child(), @time.CycleCount(1 + self.below(3)))
            }),
          ),
        ),
      )
    6 | 7 => ("reverse", Reverse(child()))
    8 => ("fast", Fast(child(), @pattern.TimeScale(self.fraction())))
    9 => ("slow", Slow(child(), @pattern.TimeScale(self.fraction())))
    10 => {
      let delta = self.pick([(1L, 4L), (-1L, 3L), (5L, 2L), (0L, 1L)])
      ("shift", Shift(child(), @time.Rational(delta.0, delta.1)))
    }
    11 => ("iter", Iter(child(), cycles))
    12 => ("loop", LoopCycle(child(), @time.CycleLoop(self.below(3), cycles~)))
    13 =>
      (
        "scramble",
        Scramble(
          child(),
          @pattern.Scramble(1 + self.below(4), probability~, seed=self.below(5)),
        ),
      )
    14 => ("ply", Ply(child(), @pattern.PlyCount(1 + self.below(3))))
    15 => {
      let rhythm = @rhythm.Rhythm::euclid(
        pulses=self.below(4),
        steps=3 + self.below(3),
      )
      ("euclid", Euclid(child(), rhythm))
    }
    16 => {
      let step = if self.below(2) == 0 { None } else { Some(self.below(3)) }
      ("degrade", Degrade(child(), probability, step))
    }
    _ => ("every", Every(child(), child(), cycles))
  }
  self.seen[name] = self.seen.get(name).unwrap_or(0) + 1
  structure
}

///|
fn[L] ScoreDice::tree(
  self : ScoreDice,
  depth : Int32,
  leaf : () -> L raise,
) -> PatternTree[L] raise {
  if depth == 0 || self.below(3) == 0 {
    Leaf(leaf())
  } else {
    Combine(self.structure(() => self.tree(depth - 1, leaf)))
  }
}

///|
fn ScoreDice::sound(self : ScoreDice) -> @palette.Sound {
  vm_test_sound(self.pick(["bd", "sd", "hh", "cp", "ping"]))
}

///|
fn ScoreDice::expr(self : ScoreDice, depth : Int32) -> PatternExpr raise {
  if depth == 0 {
    return PatternExpr(
      if self.below(5) == 0 {
        Chord(
          self.sound(),
          ReadOnlyArray::makei(self.below(4), i => 60 + 4 * i),
        )
      } else {
        Play(
          @palette.Note(self.sound(), pitch=(40 + self.below(40)).to_double()),
        )
      },
    )
  }
  if !self.made.is_empty() && self.below(12) == 0 {
    return self.pick(self.made)
  }
  let child = () => self.expr(depth - 1)
  let (name, kind) : (String, PatternExprKind) = match self.below(16) {
    0 => {
      let site = @identity.PatternNodeId::from_string("n\{self.below(100)}")
      ("reference", Reference(site, child(), label=None))
    }
    1 => ("jux", Jux(child(), child()))
    2 => ("instruments", Instruments(child(), self.tree(2, () => self.sound())))
    3 => ("struct", Retrigger(child(), Struct(self.tree(2, () => ()))))
    4 =>
      ("slice", Retrigger(child(), Slice(self.tree(2, () => self.below(4)), 4)))
    5 | 6 | 7 => {
      let key = self.pick(
        ([Gain, Gain, Pan, Begin, LowpassCutoff] : Array[@control.Control]),
      )
      let value = () => 0.1 + self.below(9).to_double() / 10.0
      let values = self.tree(2, () => {
        if self.below(2) == 0 {
          Value(value())
        } else {
          Signal(
            self.pick(SignalShape::all()),
            low=value(),
            high=value(),
            rate=@pattern.TimeScale(
              if self.below(2) == 0 {
                @time.Rational::one()
              } else {
                self.fraction()
              },
            ),
          )
        }
      })
      ("control", Control(child(), Common(key), values))
    }
    _ => ("combine", Combine(self.structure(child)))
  }
  self.seen[name] = self.seen.get(name).unwrap_or(0) + 1
  let expr = PatternExpr(kind)
  self.made.push(expr)
  expr
}

///|
/// An event as text, without the order of its controls.
fn event_text(event : EvaluatedEvent) -> String {
  let { whole, part, value, bound_controls, reversed, atom, references, } = event
  let controls = value.controls.entries().iter().collect()
  controls.sort_by_key(entry => entry.0.encode())
  bound_controls.sort_by_key(key => key.encode())
  let controls = controls.map(entry => "\{entry.0.name()}=\{entry.1}").join(" ")
  let bound = bound_controls.map(key => key.name()).join(" ")
  let under = references.map(anchor => anchor.node_id.0).join(">")
  "\{whole.start}..\{whole.end} [\{part.start}..\{part.end}] \{value.note.sound.name()} \{value.note.pitch} {\{controls}} {\{bound}} \{if reversed { "rev" } else { "" }} \{atom.map_or(0L, id => id.serial)} \{under}"
}

///|
/// Whether `ScoreVM` may give the events of this score in an order of its own. It divides the
/// notes of `.ply` last of all, so what strikes or reverses them inside comes in another order.
fn has_own_order(expr : PatternExpr) -> Bool {
  let mut has_ply = false
  let mut has_other = false
  for node in expr.children_first() {
    match node.kind {
      Combine(Ply(_)) => has_ply = true
      Combine(Reverse(_)) | Retrigger(_, _) => has_other = true
      _ => ()
    }
  }
  has_ply && has_other
}

///|
/// A control whose values are mostly operations on time, read by many notes and in a clock
/// that can run backwards.
fn ScoreDice::control_expr(self : ScoreDice) -> PatternExpr raise {
  let note = PatternExpr(Play(@palette.Note(self.sound(), pitch=60.0)))
  let notes = PatternExpr(
    Combine(Fast(note, @pattern.TimeScale(@time.Rational(7L, 2L)))),
  )
  let values = self.tree(2, () => Value(self.below(100).to_double() / 100.0))
  let plied = PatternTree::Combine(
    Ply(values, @pattern.PlyCount(2 + self.below(3))),
  )
  let dropped = PatternTree::Combine(
    Degrade(plied, @pattern.Probability(0.5), None),
  )
  let values = if self.below(2) == 0 {
    dropped
  } else {
    Combine(self.structure(() => dropped))
  }
  PatternExpr(
    Combine(
      self.structure(() => PatternExpr(Control(notes, Common(Gain), values))),
    ),
  )
}

///|
/// What came out of comparing scores.
priv struct Compared {
  mut windows : Int32
  mut events : Int32
  /// Windows with the same events in another order.
  mut reordered : Int32
}

///|
fn Compared::score(
  self : Compared,
  expr : PatternExpr,
  name~ : String,
) -> Unit raise {
  let anchors = SourceAnchors()
  for i, node in expr.children_first() {
    anchors.attach_atom(
      node,
      @identity.SourceAtomId(@identity.SourceEpoch(1L), i.to_int64() + 1L),
    )
  }
  let program = ScoreProgram::compile_expr(expr, anchors~)
  let reader = ScoreReader::of_expr(expr, anchors~)
  let vm = ScoreVM()
  for
    window in [
      (0L, 1L, 4L, 1L),
      (1L, 3L, 5L, 7L),
      (-5L, 2L, -1L, 4L),
      (4001L, 4L, 1002L, 1L),
    ] {
    let (a, b, c, d) = window
    let during = @time.Span(@time.Rational(a, b), @time.Rational(c, d))
    let old = vm.events(program, during~).map(event_text)
    let new = reader.events(during~).map(event_text)
    if old != new && has_own_order(expr) {
      self.reordered += 1
      old.sort()
      new.sort()
    }
    assert_eq(
      new.join("\n"),
      old.join("\n"),
      msg="\{name}, \{during.start}..\{during.end}: \{expr.text()}",
    )
    self.windows += 1
    self.events += new.length()
  }
}

///|
fn ScoreDice::seeded(seed : Int32) -> ScoreDice {
  { state: seed.to_uint64() * 0x9E3779B97F4A7C15UL, made: [], seen: Map([]), }
}

///|
test "events are those of ScoreVM for random scores" {
  let compared = { windows: 0, events: 0, reordered: 0, }
  let seen : Map[String, Int32] = Map([])
  for seed in 1..<=3000 {
    let dice = { ..ScoreDice::seeded(seed), seen, }
    compared.score(dice.expr(1 + seed % 5), name="seed \{seed}")
  }
  // Every operation comes often, and most of the windows have events.
  inspect(seen.length(), content="23")
  assert_true(seen.values().all(count => count > 500))
  inspect(
    "\{compared.windows} \{compared.events} \{compared.reordered}",
    content="12000 66600 21",
  )
}

///|
test "events are those of ScoreVM where the steps of a control are dropped" {
  let compared = { windows: 0, events: 0, reordered: 0, }
  for seed in 1..<=1000 {
    let dice = ScoreDice::seeded(seed)
    compared.score(dice.control_expr(), name="seed \{seed}")
  }
  inspect(
    "\{compared.windows} \{compared.events} \{compared.reordered}",
    content=(
      #|4000 43252 0
    ),
  )
}

///|
test "events are those of ScoreVM for random songs" {
  let mut events = 0
  for seed in 1..<=300 {
    let dice = ScoreDice::seeded(seed)
    let mut at = @time.Rational::zero()
    let sections = []
    for _ in 0..<(1 + dice.below(4)) {
      let start = at
      let end = start + dice.fraction()
      let rate = @pattern.TimeScale(dice.fraction())
      sections.push(
        SongSection::from_expr(start~, end~, rate~, root=dice.expr(3)),
      )
      // Some start before the one before them ends, and some after a gap.
      at = at + dice.fraction()
    }
    let repeat = dice.below(2) == 0
    let program = ScoreProgram::compile_song(sections, duration=at, repeat~)
    let reader = ScoreReader::of_song(sections, duration=at, repeat~)
    for
      during in [
        @time.Span(@time.Rational(0L, 1L), @time.Rational(9L, 1L)),
        @time.Span(@time.Rational(-7L, 3L), @time.Rational(12L, 5L)),
      ] {
      let old = ScoreVM().events(program, during~).map(event_text)
      let new = reader.events(during~).map(event_text)
      // An order of its own is for random scores to tell.
      old.sort()
      new.sort()
      assert_eq(new.join("\n"), old.join("\n"), msg="seed \{seed}")
      events += new.length()
    }
  }
  assert_true(events > 3000, msg="\{events}")
}
