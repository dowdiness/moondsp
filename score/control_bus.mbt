///|
/// Control-bus compilation on `PatternExpr`, sharing `pattern`'s `BusSignal`
/// algebra.

///|
priv struct BusSummary {
  is_silence : Bool
  buses : Array[@pattern.ControlBus]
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
      base.through(@pattern.TimeMap::scaled(rate))
    }
  }
}

///|
/// No text drops or repeats the steps of a control. Made by hand, such a step is as if it
/// were not.
fn compile_control_structure(
  structure : PatternStructure[@pattern.ControlSignal],
) -> @pattern.ControlSignal {
  match structure.composition() {
    Layers([]) => @pattern.ControlSignal::absent()
    Layers([only]) => only
    Layers(children) => @pattern.ControlSignal::stack(children)
    Timed(map, children) => @pattern.ControlSignal::mapped(map, children)
    Ply(child, _) | Degrade(child, _, _) => child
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
    Euclid(_, rhythm) if rhythm.is_silent() => true
    Degrade(_, p, _) if p.value >= 1.0 => true
    _ => !structure.any_child(is_silence => !is_silence)
  }
}

///|
fn structure_buses(structure : PatternStructure[BusSummary]) -> BusSummary {
  let is_silence = structure_is_silence(
    structure.map(child => child.is_silence),
  )
  if is_silence && structure is Every(plain, _, _) {
    return plain
  }
  let buses : Array[@pattern.ControlBus] = []
  match structure.composition() {
    Layers(children) =>
      for child in children {
        buses.append(child.buses)
      }
    Timed(map, children) =>
      for index, child in children {
        for bus in child.buses {
          buses.push(
            bus.map_control_signal(signal => signal.of_child(map, index)),
          )
        }
      }
    Ply(child, _) | Degrade(child, _, _) => buses.append(child.buses)
  }
  { is_silence, buses, }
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
