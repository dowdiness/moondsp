///|
/// Content-addressed seed computation for `ScoreReader` and the compiler of a player,
/// so `Degrade` RNG streams are deterministic and stable across structural edits.

///|
fn signal_signature(
  shape : SignalShape,
  low : Double,
  high : Double,
  rate : @pattern.TimeScale,
) -> String {
  let factor = rate.factor
  "\{shape.name()}:\{low}:\{high}:\{factor.numerator}:\{factor.denominator}"
}

///|
fn degrade_salt(step : Int32?) -> String {
  match step {
    None => ""
    Some(step) => ":step:\{step}"
  }
}

///|
fn seed_silence() -> @identity.ContentSeed {
  @identity.ContentSeed::from_text("silence")
}

///|
fn seed_note(note : @palette.Note) -> @identity.ContentSeed {
  @identity.ContentSeed::from_text(note.content())
}

///|
fn seed_chord(notes : ReadOnlyArray[Int32]) -> @identity.ContentSeed {
  @identity.ContentSeed::from_text(
    "chord:\{notes.map(n => n.to_string()).join(":")}",
  )
}

///|
fn seed_voice_leaf(sound : @palette.Sound) -> @identity.ContentSeed {
  @identity.ContentSeed::from_text("instrument:\{sound.name()}")
}

///|
fn seed_slice_leaf(count : Int32, index : Int32) -> @identity.ContentSeed {
  @identity.ContentSeed::from_text("slice:\{count}:\{index}")
}

///|
fn seed_struct_leaf(_unit : Unit) -> @identity.ContentSeed {
  @identity.ContentSeed::from_text("struct")
}

///|
fn seed_control_value(
  control : ScoreControl,
  value : Double,
) -> @identity.ContentSeed {
  @identity.ContentSeed::from_text("control:\{control.name()}:\{value}")
}

///|
fn seed_signal_leaf(
  control : ScoreControl,
  shape : SignalShape,
  low : Double,
  high : Double,
  rate : @pattern.TimeScale,
) -> @identity.ContentSeed {
  let signature = signal_signature(shape, low, high, rate)
  let base = @identity.ContentSeed::from_text(
    "signal:\{control.name()}:\{signature}",
  )
  if rate == @pattern.TimeScale::unit() {
    base
  } else {
    seed_fast(base, rate)
  }
}

///|
fn seed_fast(
  child : @identity.ContentSeed,
  scale : @pattern.TimeScale,
) -> @identity.ContentSeed {
  let factor = scale.factor
  let params = "\{factor.numerator}:\{factor.denominator}"
  @identity.ContentSeed::compose("fast", [child], s => s, params~)
}

///|
fn seed_jux(
  left : @identity.ContentSeed,
  right : @identity.ContentSeed,
) -> @identity.ContentSeed {
  @identity.ContentSeed::compose("jux", [left, right], s => s)
}

///|
fn seed_instruments(
  left : @identity.ContentSeed,
  right : @identity.ContentSeed,
) -> @identity.ContentSeed {
  @identity.ContentSeed::compose("instruments", [left, right], s => s)
}

///|
fn seed_struct(
  left : @identity.ContentSeed,
  right : @identity.ContentSeed,
) -> @identity.ContentSeed {
  @identity.ContentSeed::compose("struct", [left, right], s => s)
}

///|
fn seed_slice(
  left : @identity.ContentSeed,
  right : @identity.ContentSeed,
  count : Int32,
) -> @identity.ContentSeed {
  @identity.ContentSeed::compose(
    "slice",
    [left, right],
    s => s,
    params="\{count}",
  )
}

///|
fn seed_control(
  left : @identity.ContentSeed,
  right : @identity.ContentSeed,
  control : ScoreControl,
) -> @identity.ContentSeed {
  @identity.ContentSeed::compose(
    "merge_control",
    [left, right],
    s => s,
    params=control.name(),
  )
}

///|
fn degrade_rng_seed(child : @identity.ContentSeed, step : Int32?) -> Int32 {
  let salt = degrade_salt(step)
  child.then(@identity.ContentSeed::from_text(salt)).rng_seed()
}

///|
fn seed_structure(
  structure : PatternStructure[@identity.ContentSeed],
) -> @identity.ContentSeed {
  match structure {
    Silence => seed_silence()
    Sequence(items) =>
      @identity.ContentSeed::compose("seq", items.iter().collect(), s => s)
    Stack([only]) => only
    Stack(items) =>
      @identity.ContentSeed::compose("stack", items.iter().collect(), s => s)
    Weighted(slots) => {
      let params = slots.weights().map(w => "\{w}").join(":")
      @identity.ContentSeed::compose(
        "weighted_seq",
        slots.members(),
        s => s,
        params~,
      )
    }
    Turns(turns) =>
      @identity.ContentSeed::compose(
        "turns",
        turns.parts.iter().collect(),
        s => s,
        params=turns.lengths(),
      )
    Reverse(child) => @identity.ContentSeed::compose("rev", [child], s => s)
    Fast(child, scale) => seed_fast(child, scale)
    Slow(child, scale) => {
      let factor = scale.factor
      let params = "\{factor.numerator}:\{factor.denominator}"
      @identity.ContentSeed::compose("slow", [child], s => s, params~)
    }
    Shift(child, delta) => {
      let params = "\{delta.numerator}:\{delta.denominator}"
      @identity.ContentSeed::compose("shift", [child], s => s, params~)
    }
    Iter(child, cycles) =>
      @identity.ContentSeed::compose(
        "iter",
        [child],
        s => s,
        params="\{cycles.count}",
      )
    LoopCycle(child, span) => {
      let params = "\{span.start}:\{span.cycles.count}"
      @identity.ContentSeed::compose("loopCycle", [child], s => s, params~)
    }
    Scramble(child, scramble) => {
      let params = "\{scramble.slots}:\{scramble.probability.value}:\{scramble.seed}"
      @identity.ContentSeed::compose("scramble", [child], s => s, params~)
    }
    Ply(child, count) =>
      @identity.ContentSeed::compose(
        "ply",
        [child],
        s => s,
        params="\{count.value}",
      )
    Euclid(child, rhythm) =>
      @identity.ContentSeed::compose(
        "euclid",
        [child],
        s => s,
        params="\{rhythm}",
      )
    Degrade(child, probability, step) => {
      let params = "\{probability.value}\{degrade_salt(step)}"
      @identity.ContentSeed::compose("degrade", [child], s => s, params~)
    }
    Every(left, right, cycles) =>
      @identity.ContentSeed::compose(
        "every",
        [left, right],
        s => s,
        params="\{cycles.count}",
      )
  }
}

///|
fn seed_control_input(
  control : ScoreControl,
  input : ControlInput,
) -> @identity.ContentSeed {
  match input {
    Value(val) => seed_control_value(control, val)
    Signal(shape, low~, high~, rate~) =>
      seed_signal_leaf(control, shape, low, high, rate)
  }
}

///|
/// Memoized O(V + E) content seed for a `PatternExpr`, invoked lazily only when
/// compiling an active `Degrade` instruction.
fn PatternExpr::content_seed(
  self : PatternExpr,
  memo : Map[PatternExpr, @identity.ContentSeed],
) -> @identity.ContentSeed {
  if memo.get(self) is Some(cached) {
    return cached
  }
  let seed = match self.kind {
    Combine(structure) =>
      seed_structure(structure.map(child => child.content_seed(memo)))
    Play(note) => seed_note(note)
    Chord(_, notes) => seed_chord(notes)
    Reference(_, child, ..) => child.content_seed(memo)
    Jux(base, changed) =>
      seed_jux(base.content_seed(memo), changed.content_seed(memo))
    Instruments(base, voices) =>
      seed_instruments(
        base.content_seed(memo),
        voices.fold(combine=seed_structure, leaf=seed_voice_leaf),
      )
    Retrigger(base, Slice(indices, slice_count)) =>
      seed_slice(
        base.content_seed(memo),
        indices.fold(combine=seed_structure, leaf=index => {
          seed_slice_leaf(slice_count, index)
        }),
        slice_count,
      )
    Retrigger(base, Struct(rhythm)) =>
      seed_struct(
        base.content_seed(memo),
        rhythm.fold(combine=seed_structure, leaf=seed_struct_leaf),
      )
    Control(base, control, values) =>
      seed_control(
        base.content_seed(memo),
        values.fold(combine=seed_structure, leaf=input => {
          seed_control_input(control, input)
        }),
        control,
      )
  }
  memo[self] = seed
  seed
}

///|
/// Content-addressed seed of a `PatternExpr` (used for deterministic `Degrade`
/// RNG seeding and score serialization verification).
#internal(score_compilation)
pub fn PatternExpr::seed(self : PatternExpr) -> @identity.ContentSeed {
  self.content_seed(Map([]))
}
