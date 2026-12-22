///|
fn bus_id(name : String) -> @identity.PatternNodeId {
  @identity.PatternNodeId::from_string("bus-test:" + name) catch {
    _ => abort("bad id")
  }
}

///|
fn bus_r(num : Int64, den : Int64) -> @time.Rational {
  @time.Rational(num, den)
}

///|
/// Continuous control whose value is the absolute time it is sampled at.
fn bus_ramp(name : String) -> @pattern.PatternDoc[@pattern.ControlMap] {
  @pattern.PatternDoc::continuous(
    id=bus_id(name),
    key=Gain,
    f=t => t.to_double(),
    signature="time",
  )
}

///|
/// Discrete gain steps, one per slot.
fn bus_steps(
  name : String,
  values : Array[Double],
) -> @pattern.PatternDoc[@pattern.ControlMap] raise {
  @pattern.PatternDoc::sequence(
    id=bus_id(name),
    docs=values.mapi((i, v) => {
      @pattern.PatternDoc::pure(
        id=bus_id(name + "-" + i.to_string()),
        value=@pattern.ControlMap::single(Gain, v),
      )
    }),
  )
}

///|
fn bus_with(
  source : String,
  name : String,
  right : @pattern.PatternDoc[@pattern.ControlMap],
) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
  @pattern.PatternDoc::merge_control(
    id=bus_id(name),
    left=bus_doc(source, prefix=name),
    right~,
  )
}

///|
fn bus_doc(
  source : String,
  prefix~ : String = "doc",
) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
  let pitches : Array[Double] = match source {
    "note(\"60\")" => [60.0]
    "note(\"60 64\")" => [60.0, 64.0]
    "note(\"64\")" => [64.0]
    "note(\"67\")" => [67.0]
    _ => fail("unexpected bus_doc fixture: \{source}")
  }
  let docs = pitches.mapi((i, pitch) => {
    @pattern.PatternDoc::pure(
      id=bus_id("\{prefix}-n\{i}"),
      value=@score.ScoreEvent(@sound.Note(@sound.Instrument::default(), pitch~)),
    )
  })
  match docs {
    [only] => only
    _ => @pattern.PatternDoc::sequence(id=bus_id("\{prefix}-seq"), docs~)
  }
}

///|
fn bus_with_ramp(
  source : String,
  name : String,
) -> @pattern.PatternDoc[@score.ScoreEvent] raise {
  bus_with(source, name, bus_ramp(name + "-ramp"))
}

///|
/// The first onset of `source` queried over `[0, end)`: its `key`, and its bus
/// read at each of `times`.
fn bus_first_onset(
  source : String,
  key : @control.Control,
  end : @time.Rational,
  times : Array[@time.Rational],
) -> (Double?, Array[Double]) raise {
  let phrase = @mini.parse(source) catch {
    problem => abort(problem.to_string())
  }
  let onset = phrase.snapshot().query(@pattern.TimeSpan(bus_r(0L, 1L), end))[0]
  let read = match onset.controls().trace(key) {
    Some(read) => read
    None => abort("no bus for \{key}")
  }
  (
    onset.event().value.controls.get(key),
    times.map(t => read.value_at(t).get().unwrap()),
  )
}

///|
test "a key set twice falls back to the inner value where the outer one rests" {
  let times = [bus_r(1L, 4L), bus_r(3L, 4L)]
  // The outer "1 ~" rests over [1/2, 1), where saw reads t.
  @debug.assert_eq(
    bus_first_onset(
      "note(\"60\").pan(saw).pan(\"1 ~\")",
      Pan,
      bus_r(1L, 8L),
      times,
    ),
    (Some(1.0), [1.0, 0.75]),
  )
  // Resting at the onset must not bind the voice to the inner bus alone.
  @debug.assert_eq(
    bus_first_onset(
      "note(\"60\").pan(saw).pan(\"~ 1\")",
      Pan,
      bus_r(1L, 8L),
      times,
    ),
    (Some(0.0), [0.25, 1.0]),
  )
}

///|
#derive(Debug)
priv struct DyadicGain(Double)

///|
impl @feat.Enumerable for DyadicGain with fn enumerate() {
  @feat.finite(
    @list.List([DyadicGain(0.125), DyadicGain(0.25), DyadicGain(0.5)]),
  )
}

///|
test "nested gain multiplies and falls back to the inner value where the outer one rests" {
  let times = [bus_r(1L, 4L), bus_r(3L, 4L)]
  @feat.small_check_error(
    (input : ((DyadicGain, DyadicGain), (DyadicGain, Bool))) => {
      let ((g1, g2), (g3, rest_second)) = input
      let p2 = g1.0 * g2.0
      @debug.assert_eq(
        bus_first_onset(
          "note(\"60\").gain(\{g1.0}).gain(\{g2.0})",
          Gain,
          bus_r(1L, 8L),
          times,
        ),
        (Some(p2), [p2, p2]),
      )
      let p3 = p2 * g3.0
      @debug.assert_eq(
        bus_first_onset(
          "note(\"60\").gain(\{g1.0}).gain(\{g2.0}).gain(\{g3.0})",
          Gain,
          bus_r(1L, 8L),
          times,
        ),
        (Some(p3), [p3, p3]),
      )
      if rest_second {
        @debug.assert_eq(
          bus_first_onset(
            "note(\"60\").gain(saw).gain(\"\{g1.0} ~\")",
            Gain,
            bus_r(1L, 8L),
            times,
          ),
          (Some(0.0), [0.25 * g1.0, 0.75]),
        )
      } else {
        @debug.assert_eq(
          bus_first_onset(
            "note(\"60\").gain(saw).gain(\"~ \{g1.0}\")",
            Gain,
            bus_r(1L, 8L),
            times,
          ),
          (Some(0.0), [0.25, 0.75 * g1.0]),
        )
      }
    },
    max_size=54,
  )
}

///|
test "onset values under rev do not depend on the query length" {
  // Reversed, the onset at 0 reads the step just before the note's end.
  let source = "note(\"60\").gain(\"0.1 0.2\").rev()"
  for end in [bus_r(1L, 8L), bus_r(1L, 3L), bus_r(1L, 1L)] {
    @debug.assert_eq(
      bus_first_onset(source, Gain, end, [bus_r(0L, 1L)]),
      (Some(0.2), [0.2]),
    )
  }
}

///|
test "a provider that is itself a merge sets the key wherever its left has an event" {
  // The inner left side sets only lpf; the gain steps still apply.
  let snapshot = bus_with(
    "note(\"60 64\")",
    "a",
    @pattern.PatternDoc::merge_control(
      id=bus_id("inner"),
      left=@pattern.PatternDoc::pure(
        id=bus_id("lpf"),
        value=@pattern.ControlMap::single(LowpassCutoff, 800.0),
      ),
      right=bus_steps("st", [0.3, 0.6, 0.9]),
    ),
  ).lower()
  let events = snapshot.query(@pattern.TimeSpan(bus_r(0L, 1L), bus_r(1L, 1L)))
  @debug.assert_eq(
    events.map(event => {
      (
        event.event().value.controls.get(Gain),
        event.event().value.controls.get(LowpassCutoff),
      )
    }),
    [(Some(0.3), Some(800.0)), (Some(0.6), Some(800.0))],
  )
  let read = events[1].controls().trace(Gain).unwrap()
  @debug.assert_eq(read.value_at(@time.Rational(3L, 4L)).get().unwrap(), 0.9)
}

///|
test "held voice follows a stretched sweep through its bus" {
  let doc = bus_with_ramp("note(\"60\")", "held").slow(
    id=bus_id("slow"),
    factor=TimeScale(bus_r(2L, 1L)),
  )
  let snapshot = doc.lower()
  let step = bus_r(1L, 4L)
  let onset = snapshot.query(@pattern.TimeSpan(bus_r(0L, 1L), step))[0]
  guard onset.controls().trace(Gain) is Some(read) else { fail("no gain bus") }
  let values = []
  let mut t = bus_r(0L, 1L)
  // The voice holds for [0, 2); after slow(2) the ramp reads t / 2.
  while t < bus_r(2L, 1L) {
    values.push(read.value_at(t).get().unwrap())
    t = t + step
  }
  @debug.assert_eq(values, [0.0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875])
}

///|
/// The query form of a continuous control is not defined under `rev` (the
/// value depends on the block length) or inside `sequence` (each slot reads
/// its child at the slot start). The signal follows the exact time instead.
test "continuous bus signal is exact under rev and inside sequence" {
  let reversed = bus_with_ramp("note(\"60 64\")", "a")
    .rev(id=bus_id("rev"))
    .lower()
  let in_slot = @pattern.PatternDoc::sequence(id=bus_id("seq"), docs=[
    bus_with_ramp("note(\"60 64\")", "a"),
    bus_doc("note(\"67\")"),
  ]).lower()
  let gain_reader = (
    snapshot : @pattern.PatternSnapshot[@score.ScoreEvent, Unit],
  ) => {
    snapshot.query(@pattern.TimeSpan(bus_r(0L, 1L), bus_r(1L, 8L)))[0]
    .controls()
    .trace(Gain)
    .unwrap()
  }
  let times = [bus_r(1L, 8L), bus_r(3L, 8L), bus_r(17L, 16L)]
  // rev mirrors within the cycle: t -> 2c + 1 - t, and the ramp reads it.
  let read = gain_reader(reversed)
  @debug.assert_eq(times.map(t => read.value_at(t).get().unwrap()), [
    0.875, 0.625, 1.9375,
  ])
  // Slot 0 of 2 maps [c, c + 1/2) onto the child's own cycle [c, c + 1).
  let read = gain_reader(in_slot)
  @debug.assert_eq(times.map(t => read.value_at(t).get().unwrap()), [
    0.25, 0.75, 1.125,
  ])
}

///|
test "filter_map that rewrites a bound value unbinds it" {
  let snapshot = bus_with("note(\"60\")", "m", bus_steps("st", [0.5]))
    .filter_map(id=bus_id("f"), f=event => {
      Some({ ..event, controls: event.controls.set(Gain, 1.0), })
    })
    .lower()
  let onset = snapshot.query(@pattern.TimeSpan(bus_r(0L, 1L), bus_r(1L, 8L)))[0]
  @debug.assert_eq(onset.event().value.controls.get(Gain), Some(1.0))
  @debug.assert_eq(onset.controls().trace(Gain) is None, true)
  // An unchanged value keeps following its bus.
  let kept = bus_with("note(\"60\")", "k", bus_steps("st", [0.5]))
    .filter_map(id=bus_id("f"), f=c => Some(c))
    .lower()
  let onset = kept.query(@pattern.TimeSpan(bus_r(0L, 1L), bus_r(1L, 8L)))[0]
  @debug.assert_eq(onset.controls().trace(Gain) is Some(_), true)
}

///|
/// A cached subtree keeps local bus indices; its parent renumbers them. The
/// second child must keep reading its own bus beside a sibling's bus and
/// once that sibling is removed, while its compiled subtree comes from the
/// cache.
test "cached subtree buses follow their new position after an edit" {
  let doc = @pattern.PatternDoc::stack(id=bus_id("stack"), docs=[
    bus_with("note(\"60\")", "a", bus_steps("sa", [0.2, 0.4])),
    bus_with("note(\"64\")", "b", bus_steps("sb", [0.6, 0.8])),
  ])
  fn gain_buses(
    snapshot : @pattern.PatternSnapshot[@score.ScoreEvent, Unit],
  ) -> Array[(Double?, Double)] raise {
    let arc = @pattern.TimeSpan(bus_r(0L, 1L), bus_r(1L, 1L))
    snapshot
    .query(arc)
    .map(event => {
      let value = match event.controls().trace(Gain) {
        Some(read) => read.value_at(@time.Rational(3L, 4L)).get().unwrap()
        None => -1.0
      }
      (pitch_of(event.event().value), value)
    })
  }
  let cache : @pattern.PatternLoweringCache[@score.ScoreEvent] = PatternLoweringCache()
  let original = doc.lower_with_cache(cache)
  @debug.assert_eq(gain_buses(original), [(Some(60.0), 0.4), (Some(64.0), 0.8)])
  let edited = doc.replace_with_silence(id=bus_id("a"))
  cache.reset_stats()
  let cached = edited.lower_with_cache(cache)
  assert_true(cache.hit_count() > 0)
  let fresh = edited.lower()
  @debug.assert_eq(gain_buses(cached), [(Some(64.0), 0.8)])
  @debug.assert_eq(gain_buses(cached), gain_buses(fresh))
}

///|
/// The onset value and the bus reading, at `at`, of `key` on the first onset.
fn mini_control_at(
  source : String,
  key : @control.Control,
  at : @time.Rational,
) -> (Double?, Double) raise {
  let phrase = @mini.parse(source)
  let onset = phrase
    .snapshot()
    .query(@pattern.TimeSpan(bus_r(0L, 1L), bus_r(1L, 64L)))[0]
  guard onset.controls().trace(key) is Some(read) else { fail("no \{key} bus") }
  (onset.event().value.controls.get(key), read.value_at(at).get().unwrap())
}

///|
test "Mini control arguments accept quoted steps and signals" {
  // A held note follows the second step while it sounds.
  @debug.assert_eq(
    mini_control_at("note(\"60\").gain(\"0.2 0.8\")", Gain, bus_r(3L, 4L)),
    (Some(0.2), 0.8),
  )
  // slow(4) stretches the saw: 200 + 800 × t / 4.
  @debug.assert_eq(
    mini_control_at(
      "note(\"60\").slow(8).lpf(saw.range(200, 1000).slow(4))",
      LowpassCutoff,
      bus_r(2L, 1L),
    ),
    (Some(200.0), 600.0),
  )
  // A later range maps the earlier one: 1 + 2 × (0 + 10 × 0.5).
  @debug.assert_eq(
    mini_control_at(
      "note(\"60\").pan(saw.range(0, 10).range(1, 3))",
      Pan,
      bus_r(1L, 2L),
    ),
    (Some(1.0), 11.0),
  )
  // The resonance argument takes the same forms.
  @debug.assert_eq(
    mini_control_at(
      "note(\"60\").lpf(800, \"1 4\")",
      LowpassResonance,
      bus_r(1L, 2L),
    ),
    (Some(1.0), 4.0),
  )
  let shape = (name : String, t : @time.Rational) => {
    mini_control_at("note(\"60\").gain(\{name})", Gain, t).1
  }
  @debug.assert_eq(
    [
      shape("sine", bus_r(1L, 4L)),
      shape("cosine", bus_r(0L, 1L)),
      shape("isaw", bus_r(1L, 4L)),
      shape("tri", bus_r(1L, 4L)),
      shape("tri", bus_r(3L, 4L)),
      shape("square", bus_r(1L, 4L)),
      shape("square", bus_r(3L, 4L)),
    ],
    [1.0, 1.0, 0.75, 0.5, 0.5, 0.0, 1.0],
  )
}

///|
test "ramp, fadeIn, and fadeOut run once and then hold their end value" {
  // Under an 8-cycle note: periodic isaw jumps back to 1 at cycle 4; a
  // 4-cycle fadeOut stays silent from there on, including the boundary.
  let gain = (source : String, t : @time.Rational) => {
    mini_control_at("note(\"60\").slow(8)\{source}", Gain, t).1
  }
  let times = [bus_r(2L, 1L), bus_r(4L, 1L), bus_r(5L, 1L), bus_r(7L, 1L)]
  @debug.assert_eq(times.map(t => gain(".gain(isaw.slow(4))", t)), [
    0.5, 1.0, 0.75, 0.25,
  ])
  @debug.assert_eq(times.map(t => gain(".fadeOut(4)", t)), [0.5, 0.0, 0.0, 0.0])
  @debug.assert_eq(times.map(t => gain(".fadeIn(4)", t)), [0.5, 1.0, 1.0, 1.0])
  @debug.assert_eq(gain(".fadeIn(4)", bus_r(1L, 1L)), 0.25)
  // fadeOut multiplies an inner gain; a decimal length stays exact.
  @debug.assert_eq(gain(".gain(4).fadeOut(2.5)", bus_r(1L, 2L)), 3.2)
  // At 2.25 the rhythm sees 2.75, but the fade has elapsed 2.25 cycles.
  @debug.assert_eq(
    [bus_r(9L, 4L), bus_r(9L, 2L)].map(t => gain(".fadeOut(4).rev()", t)),
    [0.4375, 0.0],
  )
  // ramp keeps its top after range and slow.
  @debug.assert_eq(times.map(t => gain(".gain(ramp.range(2, 6).slow(2))", t)), [
    6.0, 6.0, 6.0, 6.0,
  ])
  @debug.assert_eq(gain(".gain(ramp.slow(4))", bus_r(1L, 1L)), 0.25)
}

///|
test "Mini control arguments are range-checked and syntax-checked" {
  let error = (source : String) => {
    try @mini.parse(source) catch {
      problem => problem.to_string()
    } noraise {
      _ => "ok"
    }
  }
  inspect(
    [
      error("note(\"60\").room(\"0.5 2\")"),
      error("note(\"60\").attack(saw.range(0, 100000))"),
      error("note(\"60\").lpf(800, saw.range(0, 2))"),
      error("note(\"60\").lpf(-5)"),
      error("note(\"60\").hpf(saw.range(0, 800))"),
      error("note(\"60\").gain(sin)"),
      error("note(\"60\").gain(saw.wobble(2))"),
      error("note(\"60\").gain(\"0.3 C4\")"),
      error("note(\"60\").gain(\"0.1 0.2?\")"),
      error("stack(note(\"60\").pan(sine), note(\"64\").pan(sine))"),
    ].join("\n"),
    content=(
      #|position 11: room() expects a send between 0 and 1
      #|position 11: attack() expects seconds between 0 and 86400
      #|position 11: lpf() expects finite resonance above 0
      #|position 11: lpf() expects a finite frequency above 0
      #|position 11: hpf() expects a finite frequency above 0
      #|position 16: expected a number, a quoted pattern, or a signal (ramp, sine, cosine, saw, isaw, tri, square), got 'sin'
      #|position 20: unknown signal method 'wobble'; use range, fast, or slow
      #|position 21: expected number
      #|position 24: random drop ? is not supported in gain patterns
      #|ok
    ),
  )
}

///|
test "step argument spelling does not change identity or degrade drops" {
  fn shape(steps : String) -> (String, Array[@time.Rational]) raise {
    let input = match
      @mini.Draft("s(\"bd sd hh cp\").gain(\"" + steps + "\").degradeBy(0.5)").prepare_playback() {
      Ok(input) => input
      Err(diag) => fail(diag.problem().to_string())
    }
    guard input.lower() is Pattern(snapshot) else { fail("expected pattern") }
    let kept = snapshot
      .pat()
      .query(@pattern.TimeSpan(bus_r(0L, 1L), bus_r(8L, 1L)))
      .map(event => event.part.begin)
    (snapshot.pat().entries()[0].entry_key(), kept)
  }

  @cqc.check(
    (c : StepSpellingCase) => {
      let a = c.a_tenths.0.to_double() / 10.0
      let b = c.b_tenths.0.to_double() / 10.0
      let spaces = " ".repeat(c.spaces.0)
      let (root, kept) = shape("\{a} \{b}")
      @debug.assert_eq(shape("\{a}\{spaces}\{b}"), (root, kept))
      @debug.assert_eq(shape("[\{a} \{b}]").1, kept)
      true
    },
    count=30,
  )
}

///|
/// Gain steps where `0.0` stands for a rest.
fn bus_gain_or_rest(
  name : String,
  values : Array[Double],
) -> @pattern.PatternDoc[@pattern.ControlMap] raise {
  @pattern.PatternDoc::sequence(
    id=bus_id(name),
    docs=values.mapi((i, v) => {
      let id = bus_id(name + "-" + i.to_string())
      if v == 0.0 {
        @pattern.PatternDoc::silence(id~)
      } else {
        @pattern.PatternDoc::pure(
          id~,
          value=@pattern.ControlMap::single(Gain, v),
        )
      }
    }),
  )
}

///|
/// The first onset's `gain`, and its gain bus read at 1/4 and 3/4.
fn[A : @pattern.WithControls] bus_gain_reads(
  doc : @pattern.PatternDoc[A],
) -> (Double?, Array[Double]) raise {
  let onset = doc.lower().query(@pattern.TimeSpan(bus_r(0L, 1L), bus_r(1L, 8L)))[0]
  let read = onset.controls().trace(Gain).unwrap()
  (
    onset.event().value.controls().get(Gain),
    [
      read.value_at(@time.Rational(1L, 4L)).get().unwrap(),
      read.value_at(@time.Rational(3L, 4L)).get().unwrap(),
    ],
  )
}

///|
test "a gain in the note's own controls multiplies the merged gain" {
  @feat.small_check_error(
    (input : (DyadicGain, (DyadicGain, DyadicGain))) => {
      let (base, (g1, g2)) = input
      let note = @pattern.PatternDoc::pure(
        id=bus_id("unbound-note"),
        value=@pattern.ControlMap::single(Note, 60.0).set(Gain, base.0),
      )
      @debug.assert_eq(
        bus_gain_reads(
          @pattern.PatternDoc::merge_control(
            id=bus_id("unbound"),
            left=note,
            right=bus_gain_or_rest("unbound-g", [g1.0, 0.0]),
          ),
        ),
        (Some(base.0 * g1.0), [base.0 * g1.0, base.0]),
      )
      let prod = base.0 * g1.0 * g2.0
      @debug.assert_eq(
        bus_gain_reads(
          @pattern.PatternDoc::merge_control(
            id=bus_id("unbound-outer"),
            left=@pattern.PatternDoc::merge_control(
              id=bus_id("unbound-inner"),
              left=note,
              right=bus_gain_or_rest("unbound-g1", [g1.0]),
            ),
            right=bus_gain_or_rest("unbound-g2", [g2.0]),
          ),
        ),
        (Some(prod), [prod, prod]),
      )
    },
    max_size=27,
  )
}

///|
test "an overriding key falls back to the note's own value where the outer one rests" {
  let note = @pattern.PatternDoc::pure(
    id=bus_id("own-pan-note"),
    value=@pattern.ControlMap::single(Note, 60.0).set(Pan, 0.5),
  )
  let outer = @pattern.PatternDoc::sequence(id=bus_id("own-pan-outer"), docs=[
    @pattern.PatternDoc::pure(
      id=bus_id("own-pan-outer-0"),
      value=@pattern.ControlMap::single(Pan, -1.0),
    ),
    @pattern.PatternDoc::silence(id=bus_id("own-pan-outer-1")),
  ])
  let onset = @pattern.PatternDoc::merge_control(
      id=bus_id("own-pan"),
      left=note,
      right=outer,
    )
    .lower()
    .query(@pattern.TimeSpan(bus_r(0L, 1L), bus_r(1L, 8L)))[0]
  let read = onset.controls().trace(Pan).unwrap()
  // The same rule as `gain`: where the outer value rests, the inner applies.
  @debug.assert_eq(
    (
      onset.event().value.get(Pan),
      read.value_at(@time.Rational(1L, 4L)).get().unwrap(),
      read.value_at(@time.Rational(3L, 4L)).get().unwrap(),
    ),
    (Some(-1.0), -1.0, 0.5),
  )
}

///|
test "a provider that merges gain into gain multiplies them" {
  @feat.small_check_error(
    (input : (DyadicGain, DyadicGain)) => {
      let (inner, outer_val) = input
      let provider = (outer : Array[Double]) => {
        @pattern.PatternDoc::merge_control(
          id=bus_id("gp"),
          left=@pattern.PatternDoc::pure(
            id=bus_id("gp-inner"),
            value=@pattern.ControlMap::single(Gain, inner.0),
          ),
          right=bus_gain_or_rest("gp-outer", outer),
        )
      }
      let prod = inner.0 * outer_val.0
      @debug.assert_eq(
        bus_gain_reads(
          bus_with("note(\"60\")", "gp-a", provider([outer_val.0])),
        ),
        (Some(prod), [prod, prod]),
      )
      @debug.assert_eq(
        bus_gain_reads(
          bus_with("note(\"60\")", "gp-b", provider([outer_val.0, 0.0])),
        ),
        (Some(prod), [prod, inner.0]),
      )
    },
    max_size=9,
  )
}

///|
test "a voice follows only the keys whose bus varies" {
  let phrase = @mini.parse("note(\"60\").lpf(1200).gain(saw)")
  let onset = phrase
    .snapshot()
    .query(@pattern.TimeSpan(bus_r(0L, 1L), bus_r(1L, 4L)))[0]
  let controls = onset.controls()
  let keys : Array[@control.Control] = [LowpassCutoff, Gain, Pan]
  let followed = keys.filter_map(key => {
    controls
    .trace(key)
    .map(read => "\{key} \{read.value_at(@time.Rational(1L, 2L))}")
  })
  @debug.assert_eq(followed, ["gain 0.5"])
  @debug.assert_eq(keys.map(key => "\{controls.value(key)}"), [
    "1200", "0", "absent",
  ])
}

///|
test "delay rejects out-of-range values in control patterns and signals" {
  for
    source in [
      "note(\"60\").delay(\"0.5 2\")", "note(\"60\").delay(\"-0.1 0.5\")", "note(\"60\").delay(sine.range(0, 1.5))",
    ] {
    try @mini.parse(source) catch {
      problem => {
        let message = problem.to_string()
        assert_true(
          message.contains("delay() expects a send between 0 and 1"),
          msg=message,
        )
      }
    } noraise {
      _ => abort("expected invalid delay pattern/signal to fail")
    }
  }
}

///|
#derive(Debug)
priv struct StepTenths(Int32)

///|
impl @cqc.Arbitrary for StepTenths with fn arbitrary(size, rs) {
  @cqc.int_range(1, 9, inclusive=true).map(n => StepTenths(n)).run(size, rs)
}

///|
impl @cqc.Shrink for StepTenths with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 1).map(d => StepTenths(1 + d))
}

///|
#derive(Debug)
priv struct ExtraSpaces(Int32)

///|
impl @cqc.Arbitrary for ExtraSpaces with fn arbitrary(size, rs) {
  @cqc.int_range(2, 6, inclusive=true).map(n => ExtraSpaces(n)).run(size, rs)
}

///|
impl @cqc.Shrink for ExtraSpaces with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 2).map(d => ExtraSpaces(2 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct StepSpellingCase {
  a_tenths : StepTenths
  b_tenths : StepTenths
  spaces : ExtraSpaces
}
