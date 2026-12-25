///|
/// Shared content-addressed seed computation used by both `PatternDoc`
/// lowering (`eval.mbt`) and `TransformVM` compilation (`vm_compile.mbt`) so
/// `Degrade` RNG streams are guaranteed to agree across evaluators.

///|
fn seed_silence() -> @identity.ContentSeed {
  @identity.ContentSeed::from_text("silence")
}

///|
fn seed_note(note : @sound.Note) -> @identity.ContentSeed {
  @identity.ContentSeed::from_text(note.content())
}

///|
fn seed_chord(notes : ReadOnlyArray[Int32]) -> @identity.ContentSeed {
  @identity.ContentSeed::from_text(
    "chord:\{notes.map(n => n.to_string()).join(":")}",
  )
}

///|
fn seed_voice_leaf(sound : @sound.Sound) -> @identity.ContentSeed {
  @identity.ContentSeed::from_text("instrument:\{sound.name()}")
}

///|
fn seed_slice_leaf(count : Int32, index : Int32) -> @identity.ContentSeed {
  @identity.ContentSeed::from_text("slice:\{count}:\{index}")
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
  let factor = scale.factor()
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
fn seed_set_control(
  left : @identity.ContentSeed,
  control : ScoreControl,
  value : Double,
) -> @identity.ContentSeed {
  let params = "\{control.name()}:\{value}"
  @identity.ContentSeed::compose("merge_control", [left], s => s, params~)
}

///|
fn seed_modulate_control(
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
    Reverse(child) => @identity.ContentSeed::compose("rev", [child], s => s)
    Fast(child, scale) => seed_fast(child, scale)
    Slow(child, scale) => {
      let factor = scale.factor()
      let params = "\{factor.numerator}:\{factor.denominator}"
      @identity.ContentSeed::compose("slow", [child], s => s, params~)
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
      let params = "\{scramble.slots}:\{scramble.probability.value()}:\{scramble.seed}"
      @identity.ContentSeed::compose("scramble", [child], s => s, params~)
    }
    Ply(child, count) =>
      @identity.ContentSeed::compose(
        "ply",
        [child],
        s => s,
        params="\{count.value()}",
      )
    Euclid(child, rhythm) =>
      @identity.ContentSeed::compose(
        "euclid",
        [child],
        s => s,
        params="\{rhythm}",
      )
    Degrade(child, probability, step) => {
      let params = "\{probability.value()}\{degrade_salt(step)}"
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
