///|
priv enum Coverage {
  Silent
  Partial
  Continuous
}

///|
fn Coverage::in_turn(self : Coverage, other : Coverage) -> Coverage {
  match (self, other) {
    (Continuous, Continuous) => Continuous
    (Silent, Silent) => Silent
    _ => Partial
  }
}

///|
fn Coverage::with_gaps(self : Coverage) -> Coverage {
  match self {
    Continuous | Partial => Partial
    Silent => Silent
  }
}

///|
fn Coverage::together(self : Coverage, other : Coverage) -> Coverage {
  match (self, other) {
    (Continuous, _) | (_, Continuous) => Continuous
    (Silent, Silent) => Silent
    _ => Partial
  }
}

///|
/// Instruments of a catalog, a bit for each slot.
priv struct InstrumentSet(UInt64)

///|
let no_instrument : InstrumentSet = InstrumentSet(0UL)

///|
let every_instrument : InstrumentSet = InstrumentSet(0UL.lnot())

///|
fn InstrumentSet::of(sound : @palette.Sound) -> InstrumentSet {
  match sound.kind {
    Instrument => InstrumentSet(1UL << sound.slot)
    Sample => no_instrument
  }
}

///|
fn InstrumentSet::union(
  self : InstrumentSet,
  other : InstrumentSet,
) -> InstrumentSet {
  InstrumentSet(self.0 | other.0)
}

///|
fn InstrumentSet::contains(
  self : InstrumentSet,
  sound : @palette.Sound,
) -> Bool {
  sound.kind is Instrument && (self.0 & (1UL << sound.slot)) != 0UL
}

///|
/// The instruments that a pattern can play, and whether it leaves gaps.
#valtype
priv struct Heard {
  instruments : InstrumentSet
  coverage : Coverage
}

///|
/// This pattern after `.s` with the sounds of `later`. It goes by the rule
/// that `.param` has for written sounds.
fn Heard::replaced_by(self : Heard, later : Heard) -> Heard {
  match later.coverage {
    Continuous => { ..self, instruments: later.instruments, }
    Partial | Silent =>
      { ..self, instruments: self.instruments.union(later.instruments), }
  }
}

///|
fn Instruction::heard(self : Instruction) -> Heard {
  fn both(
    a : WrittenNode,
    b : WrittenNode,
    combine : (Coverage, Coverage) -> Coverage,
  ) -> Heard {
    {
      instruments: a.heard.instruments.union(b.heard.instruments),
      coverage: combine(a.heard.coverage, b.heard.coverage),
    }
  }
  fn all(
    nodes : Array[WrittenNode],
    empty : Coverage,
    combine : (Coverage, Coverage) -> Coverage,
  ) -> Heard {
    if nodes.is_empty() {
      return { instruments: no_instrument, coverage: empty, }
    }
    let mut instruments = nodes[0].heard.instruments
    let mut coverage = nodes[0].heard.coverage
    for i in 1..<nodes.length() {
      let heard = nodes[i].heard
      instruments = instruments.union(heard.instruments)
      coverage = combine(coverage, heard.coverage)
    }
    { instruments, coverage, }
  }
  match self {
    Silence(_) => { instruments: no_instrument, coverage: Silent, }
    Note({ sound, .. }, _, _) | Chord(sound, _, _, _) | Voice(sound, _) =>
      { instruments: InstrumentSet::of(sound), coverage: Continuous, }
    Number(_, _) | Trigger(_) | Signal(_, _, _) =>
      { instruments: no_instrument, coverage: Continuous, }
    Stack(nodes, _) => all(nodes, Silent, Coverage::together)
    Jux(base, changed) => both(base, changed, Coverage::together)
    Sequence(nodes) => all(nodes, Continuous, Coverage::in_turn)
    Weighted(slots) => all(slots.members(), Continuous, Coverage::in_turn)
    Turns(turns) =>
      all(turns.parts.iter().collect(), Continuous, Coverage::in_turn)
    Every(base, changed, _) => both(base, changed, Coverage::in_turn)
    Euclid(child, rhythm) =>
      if rhythm.pulses() < rhythm.steps() {
        { ..child.heard, coverage: child.heard.coverage.with_gaps(), }
      } else {
        child.heard
      }
    Degrade(child, _, _) | Retrigger(child, _, _) | Scramble(child, _) =>
      { ..child.heard, coverage: child.heard.coverage.with_gaps(), }
    Instruments(base, later) => base.heard.replaced_by(later.heard)
    Frame(child, _)
    | Reference(child, _, _)
    | Fast(child, _)
    | Slow(child, _)
    | Shift(child, _)
    | Rev(child)
    | Iter(child, _)
    | LoopCycle(child, _)
    | Ply(child, _)
    | Control(child, _, _)
    | Given(child, _) => child.heard
  }
}
