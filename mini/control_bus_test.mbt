///|
fn bus_r(num : Int64, den : Int64) -> @time.Rational {
  @time.Rational(num, den)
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
  let prog = (@mini.parse(source) catch {
    problem => abort(problem.to_string())
  }).compile()
  let vm = @score.ScoreVM()
  let onset = vm.events(prog, during=@time.Span(bus_r(0L, 1L), end))[0]
  let eps = bus_r(1L, 10000L)
  let values = times.map(t => {
    vm.events(prog, during=@time.Span(t, t + eps))[0].value.controls
    .get(key)
    .unwrap()
  })
  (onset.value.controls.get(key), values)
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
test "held voice follows a stretched sweep through its bus" {
  let prog = @mini.parse("note(\"60\").gain(saw).slow(2)").compile()
  let vm = @score.ScoreVM()
  let step = bus_r(1L, 4L)
  let eps = bus_r(1L, 10000L)
  let values = []
  let mut t = bus_r(0L, 1L)
  // The voice holds for [0, 2); after slow(2) the ramp reads t / 2.
  while t < bus_r(2L, 1L) {
    let ev = vm.events(prog, during=@time.Span(t, t + eps))[0]
    values.push(ev.value.controls.get(Gain).unwrap())
    t = t + step
  }
  @debug.assert_eq(values, [0.0, 0.125, 0.25, 0.375, 0.5, 0.625, 0.75, 0.875])
}

///|
/// The onset value and the bus reading, at `at`, of `key` on the first onset.
fn mini_control_at(
  source : String,
  key : @control.Control,
  at : @time.Rational,
) -> (Double?, Double) raise {
  let prog = @mini.parse(source).compile()
  let vm = @score.ScoreVM()
  let onset = vm.events(prog, during=@time.Span(bus_r(0L, 1L), bus_r(1L, 64L)))[0]
  let eps = bus_r(1L, 10000L)
  let at_val = vm.events(prog, during=@time.Span(at, at + eps))[0].value.controls
    .get(key)
    .unwrap()
  (onset.value.controls.get(key), at_val)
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
      #|position 11: lpf() expects a resonance between 0.0001 and 1000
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
  fn shape(steps : String) -> Array[@time.Rational] raise {
    let input = match
      @mini.Draft("s(\"bd sd hh cp\").gain(\"" + steps + "\").degradeBy(0.5)").prepare_playback() {
      Ok(input) => input
      Err(diag) => fail(diag.problem().to_string())
    }
    let prog = input.compile_program()
    query_program(prog, @time.Span(bus_r(0L, 1L), bus_r(8L, 1L))).map(event => {
      event.part.start
    })
  }

  @cqc.check(
    (c : StepSpellingCase) => {
      let a = c.a_tenths.0.to_double() / 10.0
      let b = c.b_tenths.0.to_double() / 10.0
      let spaces = " ".repeat(c.spaces.0)
      let kept = shape("\{a} \{b}")
      @debug.assert_eq(shape("\{a}\{spaces}\{b}"), kept)
      @debug.assert_eq(shape("[\{a} \{b}]"), kept)
      true
    },
    count=30,
  )
}

///|
test "a voice follows only the keys whose bus varies" {
  let prog = @mini.parse("note(\"60\").lpf(1200).gain(saw)").compile()
  let vm = @score.ScoreVM()
  let onset = vm.events(prog, during=@time.Span(bus_r(0L, 1L), bus_r(1L, 4L)))[0]
  @debug.assert_eq(onset.bound_controls, [LowpassCutoff, Gain])
  @debug.assert_eq(onset.value.controls.get(LowpassCutoff), Some(1200.0))
  @debug.assert_eq(onset.value.controls.get(Gain), Some(0.0))
  @debug.assert_eq(onset.value.controls.get(Pan), None)
  let mid = vm.events(prog, during=@time.Span(bus_r(1L, 2L), bus_r(3L, 4L)))[0]
  @debug.assert_eq(mid.value.controls.get(LowpassCutoff), Some(1200.0))
  @debug.assert_eq(mid.value.controls.get(Gain), Some(0.5))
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
