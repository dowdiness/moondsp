///|
/// Control-bus compilation on `PatternExpr`, sharing `pattern`'s `BusSignal`
/// algebra.

///|
priv struct BusSummary {
  is_silence : Bool
  buses : Array[@pattern.ControlBus]
}

///|
fn BusSummary::map_buses(
  self : BusSummary,
  f : (@pattern.ControlSignal) -> @pattern.ControlSignal,
) -> BusSummary {
  { ..self, buses: self.buses.map(bus => bus.map_control_signal(f)), }
}

///|
fn control_tree_has_keys(tree : PatternTree[ControlInput]) -> Bool {
  match tree {
    Leaf(_) => true
    Combine(Silence) => false
    Combine(structure) => {
      let mut found = false
      structure.each_child(child => {
        if !found && control_tree_has_keys(child) {
          found = true
        }
      })
      found
    }
  }
}

///|
fn control_tree_has_uniform_signal(tree : PatternTree[ControlInput]) -> Bool {
  match tree {
    Leaf(Signal(_, ..)) => true
    Leaf(Value(_)) => false
    Combine(
      Fast(child, _)
      | Slow(child, _)
      | Reverse(child)
      | Shift(child, _)
      | Iter(child, _)
      | LoopCycle(child, _)
      | Scramble(child, _)
      | Ply(child, _),
    ) => control_tree_has_uniform_signal(child)
    Combine(Stack([first, .. rest])) =>
      control_tree_has_uniform_signal(first) &&
      rest.all(control_tree_has_uniform_signal)
    _ => false
  }
}

///|
fn scaled_signal(
  shape : SignalShape,
  low : Double,
  high : Double,
) -> (@pattern.SignalTime) -> Double {
  time => @control.interpolate(low, high, shape.value_at(time))
}

///|
fn compile_control_input(input : ControlInput) -> @pattern.ControlSignal {
  match input {
    Value(value) => @pattern.ControlSignal::of_value(value)
    Signal(shape, low~, high~, rate~) => {
      let f = scaled_signal(shape, low, high)
      let base = match shape {
        Ramp => @pattern.ControlSignal::once(f)
        _ =>
          @pattern.ControlSignal::continuous(f, period=@pattern.Period::one())
      }
      if rate == @pattern.TimeScale::unit() {
        base
      } else {
        base.fast(rate)
      }
    }
  }
}

///|
fn compile_control_structure(
  structure : PatternStructure[@pattern.ControlSignal],
) -> @pattern.ControlSignal {
  match structure {
    Silence => @pattern.ControlSignal::absent()
    Sequence(children) => @pattern.ControlSignal::sequence(children[:])
    Weighted(slots) =>
      @pattern.ControlSignal::weighted(slots.members(), slots.weights())
    Turns(turns) =>
      compile_control_structure(turns.as_steps(compile_control_structure))
    Stack([only]) => only
    Stack(children) => @pattern.ControlSignal::stack(children[:])
    Fast(child, scale) => child.fast(scale)
    Slow(child, scale) => child.slow(scale)
    Reverse(child) => child.reverse()
    Shift(child, delta) => child.shift(delta)
    Iter(child, cycles) => child.iter(cycles)
    LoopCycle(child, span) => child.loop_cycle(span)
    Scramble(child, scramble) => child.scramble(scramble)
    Ply(child, _) | Degrade(child, _, _) => child
    Euclid(child, rhythm) => child.euclid(rhythm)
    Every(plain, changed, cycles) =>
      @pattern.ControlSignal::every(cycles, plain, changed)
  }
}

///|
fn compile_control_tree(
  tree : PatternTree[ControlInput],
) -> @pattern.ControlSignal {
  tree.fold(combine=compile_control_structure, leaf=compile_control_input)
}

///|
fn structure_is_silence(structure : PatternStructure[Bool]) -> Bool {
  match structure {
    Silence => true
    Sequence(children) => children.is_empty() || children.all(s => s)
    Turns(turns) => turns.parts.all(s => s)
    Weighted(slots) => {
      let members = slots.members()
      members.is_empty() || members.all(s => s)
    }
    Stack(children) => children.all(s => s)
    Fast(child, _)
    | Slow(child, _)
    | Reverse(child)
    | Shift(child, _)
    | Iter(child, _)
    | LoopCycle(child, _)
    | Scramble(child, _)
    | Ply(child, _) => child
    Euclid(child, rhythm) => child || rhythm.is_silent()
    Degrade(child, p, _) => child || p.value >= 1.0
    Every(plain, changed, _) => plain && changed
  }
}

///|
/// Map each child's embedded `ControlSignal`s into the parent structure's
/// coordinate frame. Shared by `control_buses` and `each_heard_sample`.
fn[A] map_structure_signals(
  structure : PatternStructure[A],
  map_signal : (A, (@pattern.ControlSignal) -> @pattern.ControlSignal) -> A,
) -> PatternStructure[A] {
  match structure {
    Silence | Stack(_) | Ply(_, _) | Degrade(_, _, _) => structure
    Sequence(children) => {
      let count = children.length()
      Sequence(
        ReadOnlyArray::makei(count, index => {
          map_signal(children[index], s => {
            @pattern.ControlSignal::sequence_slot(count, index, s)
          })
        }),
      )
    }
    Weighted(slots) => {
      let weights = slots.weights()
      let mut idx = 0
      Weighted(
        slots.map(item => {
          let slot_index = idx
          idx = idx + 1
          map_signal(item, s => {
            @pattern.ControlSignal::weighted_slot(weights, slot_index, s)
          })
        }),
      )
    }
    Turns(turns) => {
      let { cycles, lap, .. } = turns
      let weights = cycles.iter().map(cycles => cycles.count).collect()
      let mut i = 0
      Turns(
        turns.map(part => {
          let turn = i
          i += 1
          map_signal(part, s => {
            let faster = s.fast(@pattern.TimeScale::whole(cycles[turn]))
            let step = @pattern.ControlSignal::weighted_slot(
              weights, turn, faster,
            )
            step.slow(@pattern.TimeScale::whole(lap))
          })
        }),
      )
    }
    Fast(child, scale) => Fast(map_signal(child, s => s.fast(scale)), scale)
    Slow(child, scale) => Slow(map_signal(child, s => s.slow(scale)), scale)
    Reverse(child) => Reverse(map_signal(child, s => s.reverse()))
    Shift(child, delta) => Shift(map_signal(child, s => s.shift(delta)), delta)
    Iter(child, cycles) => Iter(map_signal(child, s => s.iter(cycles)), cycles)
    LoopCycle(child, span) =>
      LoopCycle(map_signal(child, s => s.loop_cycle(span)), span)
    Scramble(child, scramble) =>
      Scramble(map_signal(child, s => s.scramble(scramble)), scramble)
    Euclid(child, rhythm) =>
      Euclid(map_signal(child, s => s.euclid(rhythm)), rhythm)
    Every(plain, changed, cycles) => {
      let absent = @pattern.ControlSignal::absent()
      Every(
        map_signal(plain, s => @pattern.ControlSignal::every(cycles, s, absent)),
        map_signal(changed, s => {
          @pattern.ControlSignal::every(cycles, absent, s)
        }),
        cycles,
      )
    }
  }
}

///|
fn merge_bus_summaries(children : ArrayView[BusSummary]) -> BusSummary {
  let buses : Array[@pattern.ControlBus] = []
  let mut all_silent = true
  for child in children {
    if !child.is_silence {
      all_silent = false
    }
    for bus in child.buses {
      buses.push(bus)
    }
  }
  { is_silence: all_silent, buses, }
}

///|
fn structure_buses(structure : PatternStructure[BusSummary]) -> BusSummary {
  if structure is Every(plain, changed, _) &&
    plain.is_silence &&
    changed.is_silence {
    return { is_silence: true, buses: plain.buses, }
  }
  match map_structure_signals(structure, (child, f) => child.map_buses(f)) {
    Silence => { is_silence: true, buses: [], }
    Sequence(children) => merge_bus_summaries(children[:])
    Weighted(slots) => merge_bus_summaries(slots.members())
    Turns(turns) => merge_bus_summaries(turns.parts[:])
    Stack([only]) => only
    Stack(children) => merge_bus_summaries(children[:])
    Fast(child, _)
    | Slow(child, _)
    | Reverse(child)
    | Shift(child, _)
    | Iter(child, _)
    | LoopCycle(child, _)
    | Scramble(child, _)
    | Ply(child, _) => child
    Euclid(child, rhythm) =>
      { ..child, is_silence: child.is_silence || rhythm.is_silent(), }
    Degrade(child, p, _) =>
      { ..child, is_silence: child.is_silence || p.value >= 1.0, }
    Every(plain, changed, _) => merge_bus_summaries([plain, changed][:])
  }
}

///|
/// Compile all control buses of this `PatternExpr` in root time.
#internal(score_compilation)
pub fn PatternExpr::control_buses(
  self : PatternExpr,
  anchors? : SourceAnchors,
) -> Array[@pattern.ControlBus] {
  self.fold_memo((expr, eval) => {
    match expr.kind {
      Play(_) => { is_silence: false, buses: [], }
      Chord(_, notes) => { is_silence: notes.is_empty(), buses: [], }
      Reference(_, target, ..) => eval(target)
      Combine(structure) => structure_buses(structure.map(eval))
      Jux(base, changed) => {
        let left = eval(base)
        let right = eval(changed)
        let buses = left.buses.copy()
        for bus in right.buses {
          buses.push(bus)
        }
        { is_silence: left.is_silence && right.is_silence, buses, }
      }
      Instruments(base, _) => eval(base)
      Retrigger(base, Slice(indices, _)) =>
        retriggered_buses(eval(base), indices)
      Retrigger(base, Struct(rhythm)) => retriggered_buses(eval(base), rhythm)
      Control(base, control, values) => {
        let inner = eval(base)
        if !control_tree_has_keys(values) {
          return inner
        }
        let source = if control_tree_has_uniform_signal(values) {
          anchors.bind(a => a.signal_for(expr))
        } else {
          None
        }
        let signal = compile_control_tree(values)
        let outer = control
          .keys()
          .map(key => @pattern.ControlBus(key~, signal~, source?))
        {
          is_silence: inner.is_silence,
          buses: @pattern.ControlBus::merge(inner.buses[:], outer[:]),
        }
      }
    }
  }).buses
}

///|
/// The control traces authored by `source` in this `PatternExpr`, in root time.
#internal(score_compilation)
pub fn PatternExpr::control_traces(
  self : PatternExpr,
  source : @identity.SourceAtomId,
  anchors? : SourceAnchors,
) -> Array[@pattern.ControlTrace] {
  @pattern.ControlBus::traces_for(self.control_buses(anchors?)[:], source)
}

///|
fn[T] retriggered_buses(
  left : BusSummary,
  selector : PatternTree[T],
) -> BusSummary {
  let selector_silent = selector.fold(combine=structure_is_silence, leaf=_ => {
    false
  })
  { is_silence: left.is_silence || selector_silent, buses: left.buses, }
}
