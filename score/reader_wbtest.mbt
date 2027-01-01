///|
fn over(from : (Int64, Int64), until : (Int64, Int64)) -> @time.Span {
  @time.Span(@time.Rational(from.0, from.1), @time.Rational(until.0, until.1))
}

///|
fn combined(structure : PatternStructure[PatternExpr]) -> PatternExpr {
  PatternExpr(Combine(structure))
}

///|
fn reversed(expr : PatternExpr) -> PatternExpr {
  combined(Reverse(expr))
}

///|
fn gains(values : Array[Double]) -> PatternTree[ControlInput] {
  Combine(
    Sequence(ReadOnlyArray::from_array(values.map(value => Leaf(Value(value))))),
  )
}

///|
fn gained(
  expr : PatternExpr,
  values : PatternTree[ControlInput],
) -> PatternExpr {
  PatternExpr(Control(expr, Common(Gain), values))
}

///|
/// The gain of each event, in order.
fn gains_read(
  expr : PatternExpr,
  during : @time.Span,
) -> Array[Double?] raise ScoreQueryError {
  ScoreReader::of_expr(expr)
  .events(during~)
  .map(event => event.value.controls.get(Gain))
}

///|
test "an event tells its atom, its references, and its place in a song" {
  let epoch = @identity.SourceEpoch(1L)
  let atom = @identity.SourceAtomId(epoch, 10L)
  let binding = ReferenceBinding(
    definition_id=DefinitionId(epoch, 40L),
    reference=ReferenceId(epoch, 50L),
    binding=ReferenceBindingId(epoch, 60L),
  )
  let chord = PatternExpr(Chord(@palette.default_sound, [60, 64, 67]))
  let site = @identity.PatternNodeId::from_string("ref:lead:0")
  let named = PatternExpr(Reference(site, chord, label=Some("lead")))
  let anchors = SourceAnchors()
  anchors.attach_atom(chord, atom)
  anchors.attach_binding(named, binding)
  let events = ScoreReader::of_expr(reversed(named), anchors~).events()
  assert_eq(events.map(event => event.value.note.pitch), [60.0, 64.0, 67.0])
  for event in events {
    assert_eq(event.atom, Some(atom))
    assert_eq(event.references, [
      { node_id: site, label: Some("lead"), binding: Some(binding), },
    ])
    assert_true(event.reversed)
  }

  let song = ScoreReader::of_song(
    [
      SongSection::from_expr(
        start=@time.Rational::zero(),
        end=@time.Rational::from_int(2),
        root=test_play("bd"),
      ),
      SongSection::from_expr(
        start=@time.Rational::from_int(2),
        end=@time.Rational::from_int(4),
        rate=test_scale(2L, 1L),
        root=test_seq([test_play("sd"), test_play("hh")]),
      ),
    ],
    duration=@time.Rational::from_int(4),
    repeat=true,
  )
  let events = song.events(during=span_cycles(0, 6))
  // Two notes, then two cycles at twice the rate of two notes each, then two notes again.
  assert_eq(events.length(), 12)
  assert_eq(events[2].whole, over((2L, 1L), (9L, 4L)))
  assert_eq(events[10].whole, span_cycles(4, 5))
  assert_eq(events[11].whole, span_cycles(5, 6))
}

///|
test "a control is read where the visible part of an event starts" {
  let half = gained(test_play("bd"), gains([0.25, 0.5]))
  assert_eq(gains_read(half, span_cycles(0, 1)), [Some(0.25)])
  assert_eq(gains_read(half, over((5L, 8L), (1L, 1L))), [Some(0.5)])
  // Mirrored, the steps come from the end, and each holds from its own start on.
  let mirrored = reversed(half)
  assert_eq(gains_read(mirrored, span_cycles(0, 1)), [Some(0.5)])
  assert_eq(gains_read(mirrored, over((1L, 2L), (1L, 1L))), [Some(0.25)])
  // An inner gain multiplies the outer one.
  let twice = gained(half, gains([0.5]))
  assert_eq(gains_read(twice, span_cycles(0, 1)), [Some(0.125)])
}

///|
test "a step plays as if it were alone, also after the step has ended" {
  // The first of four steps has the value 0.25 in its first half and 0.5 in the second. What
  // is struck holds after that step: what played alone would go on at the speed of a step, with
  // its second cycle from 1/4 on and its fourth from 3/4 on.
  let step = gained(test_play("bd"), gains([0.25, 0.5]))
  let silence = combined(Silence)
  let body = test_seq([step, silence, silence, silence])
  let struck = PatternExpr(Retrigger(body, Struct(Leaf(()))))
  let all = ScoreReader::of_expr(struck).events()
  assert_eq(all.map(event => event.whole), [span_cycles(0, 1)])
  assert_eq(gains_read(struck, span_cycles(0, 1)), [Some(0.25)])
  assert_eq(gains_read(struck, over((1L, 8L), (1L, 1L))), [Some(0.5)])
  assert_eq(gains_read(struck, over((3L, 4L), (1L, 1L))), [Some(0.25)])
  assert_eq(gains_read(struck, over((7L, 8L), (1L, 1L))), [Some(0.5)])
}

///|
test "a slice sets where the sample begins and ends" {
  let sliced = PatternExpr(
    Retrigger(test_play("bd"), Slice(Combine(Sequence([Leaf(3), Leaf(0)])), 4)),
  )
  let cut = (expr : PatternExpr) => {
    ScoreReader::of_expr(expr)
    .events()
    .map(event => {
      (event.value.controls.get(Begin), event.value.controls.get(End))
    })
  }
  assert_eq(cut(sliced), [(Some(0.75), Some(1.0)), (Some(0.0), Some(0.25))])
  let begun = expr => {
    PatternExpr(Control(expr, Common(Begin), Leaf(Value(0.5))))
  }
  // What is set around a slice replaces its own, which replaces what is set inside.
  assert_eq(cut(begun(sliced)), [
    (Some(0.5), Some(1.0)),
    (Some(0.5), Some(0.25)),
  ])
  let inside = PatternExpr(Retrigger(begun(test_play("bd")), Slice(Leaf(3), 4)))
  assert_eq(cut(inside), [(Some(0.75), Some(1.0))])
}

///|
test "a struck note goes the way of its rhythm" {
  let directions = (body, rhythm) => {
    ScoreReader::of_expr(PatternExpr(Retrigger(body, Struct(rhythm))))
    .events()
    .map(event => event.reversed)
  }
  let bd = test_play("bd")
  let pulse = PatternTree::Leaf(())
  assert_eq(directions(reversed(bd), pulse), [false])
  assert_eq(directions(bd, Combine(Reverse(pulse))), [true])
  assert_eq(
    ScoreReader::of_expr(reversed(reversed(bd))).events()[0].reversed,
    false,
  )
}

///|
test "jux puts the plain pattern left and the changed one right" {
  let bd = test_play("bd")
  let events = ScoreReader::of_expr(PatternExpr(Jux(bd, reversed(bd)))).events()
  assert_eq(
    events.map(event => (event.value.controls.get(Pan), event.reversed)),
    [(Some(-1.0), false), (Some(1.0), true)],
  )
}

///|
test "a shared part, fast notes and long ways are read" {
  let line = test_seq(["bd", "sd", "hh", "cp"].map(name => test_play(name)))
  let fast = combined(Fast(line, test_scale(32L, 1L)))
  assert_eq(
    ScoreReader::of_expr(fast).events(during=span_cycles(0, 8)).length(),
    1024,
  )
  let mut long = PatternExpr(
    Retrigger(
      test_stack(Array::make(64, gained(test_play("bd"), gains([0.5, 0.8])))),
      Struct(Leaf(())),
    ),
  )
  for _ in 0..<127 {
    long = reversed(long)
  }
  assert_eq(gains_read(long, span_cycles(0, 1)), Array::make(64, Some(0.8)))
}

///|
fn refused(expr : PatternExpr) -> ScoreQueryError? {
  try ScoreReader::of_expr(expr).events(during=span_cycles(0, 1)) catch {
    error => Some(error)
  } noraise {
    _ => None
  }
}

///|
test "a score that is nested too deep ends in an error" {
  let mut deep = test_play("bd")
  for _ in 0..<10000 {
    deep = reversed(deep)
  }
  assert_eq(refused(deep), Some(TooLarge))
  let mut control = PatternTree::Leaf(Value(0.5))
  let mut rhythm = PatternTree::Leaf(())
  let mut voices = PatternTree::Leaf(test_sound("sd"))
  for _ in 0..<2000 {
    control = Combine(Reverse(control))
    rhythm = Combine(Reverse(rhythm))
    voices = Combine(Reverse(voices))
  }
  let bd = test_play("bd")
  assert_eq(refused(gained(bd, control)), Some(TooLarge))
  assert_eq(refused(PatternExpr(Retrigger(bd, Struct(rhythm)))), Some(TooLarge))
  assert_eq(refused(PatternExpr(Instruments(bd, voices))), Some(TooLarge))
}

///|
test "a score that plays too much ends in an error" {
  let bd = test_play("bd")
  let fast = (speed : Int64) => combined(Fast(bd, test_scale(speed, 1L)))
  assert_eq(refused(fast(65536L)), None)
  assert_eq(refused(fast(65537L)), Some(TooLarge))
  assert_eq(refused(fast(1L << 40)), Some(TooLarge))
  // Nothing plays, but there are 2^40 cycles to look at.
  let dropped = combined(Degrade(bd, @pattern.Probability::one(), None))
  let empty = combined(Fast(dropped, test_scale(1L << 40, 1L)))
  assert_eq(refused(empty), Some(TooLarge))
}

///|
test "many notes from few parts end in an error" {
  // 2^40 notes at one time, from 40 parts.
  let mut doubled = test_play("bd")
  for _ in 0..<40 {
    doubled = test_stack([doubled, doubled])
  }
  assert_eq(refused(doubled), Some(TooLarge))
}

///|
test "a short song over a long time ends in an error" {
  let length = @time.Rational(1L, 1000000L)
  let song = ScoreReader::of_song(
    [
      SongSection::from_expr(
        start=@time.Rational::zero(),
        end=length,
        root=test_play("bd"),
      ),
    ],
    duration=length,
    repeat=true,
  )
  let problem = Ok(song.events(during=span_cycles(0, 1000))) catch {
    error => Err(error)
  }
  assert_true(problem is Err(TooLarge))
}

///|
test "a score of any depth is read or refused" {
  let bd = test_play("bd")
  let cycles = @time.CycleCount(2)
  let once = @pattern.PlyCount(1)
  let steps = PatternTree::Combine(
    Sequence([Leaf(Value(1.0)), Leaf(Value(1.0))]),
  )
  let layers : Array[(PatternExpr) -> PatternExpr] = [
    reversed,
    expr => gained(expr, steps),
    expr => combined(Every(expr, bd, cycles)),
    expr => PatternExpr(Retrigger(expr, Struct(Leaf(())))),
    expr => PatternExpr(Jux(expr, combined(Silence))),
    expr => {
      PatternExpr(Instruments(expr, Combine(Reverse(Leaf(test_sound("sd"))))))
    },
    expr => combined(Ply(expr, once)),
  ]
  for layer in layers {
    // Every score on the way is read, until one is refused.
    let refused_at = for depth in 0..<600; expr = layer(bd) {
      if refused(expr) is Some(problem) {
        assert_eq(problem, TooLarge)
        break depth
      }
      continue layer(expr)
    } nobreak {
      600
    }
    assert_true(refused_at < 600)
  }
}

///|
test "the steps of a control are repeated and dropped as notes are" {
  // Each cycle has the steps 0.25, 0.25, 0.5, 0.5, a quarter each, and half of them are
  // dropped.
  let steps = PatternTree::Combine(
    Degrade(
      Combine(Ply(gains([0.25, 0.5]), @pattern.PlyCount(2))),
      @pattern.Probability(0.5),
      Some(3),
    ),
  )
  let window = span_cycles(-2, 6)
  let kept = steps.play(
    leaf=input => if input is Value(value) { value } else { -1.0 },
    seed=input => seed_control_input(Common(Gain), input),
  )
  let values : Array[Double?] = Array::make(32, None)
  for event in kept.query(window) {
    let quarter = event.part.start * @time.Rational::from_int(4)
    values[quarter.floor().to_int() + 8] = Some(event.value)
  }
  assert_true(values[0:16].contains(None) && values[0:16].contains(Some(0.5)))
  let expr = gained(combined(Fast(test_play("bd"), test_scale(4L, 1L))), steps)
  assert_eq(gains_read(expr, window), values)
  // Mirrored, a note starts where a step ends, and has the value of that step.
  let mirrored = ScoreReader::of_expr(reversed(expr)).events(during=window)
  mirrored.sort_by_key(event => event.whole.start)
  assert_eq(
    mirrored.map(event => event.value.controls.get(Gain)),
    Array::makei(32, i => values[i / 4 * 4 + 3 - i % 4]),
  )
}

///|
test "a control of a pattern that plays by turns is silent in the turn of the other" {
  let by_turns = combined(
    Every(
      gained(test_play("bd"), gains([0.25])),
      gained(test_play("sd"), gains([0.5])),
      @time.CycleCount(2),
    ),
  )
  let long = PatternTree::Combine(Slow(Leaf(()), test_scale(2L, 1L)))
  let struck = PatternExpr(Retrigger(by_turns, Struct(long)))
  assert_eq(gains_read(struck, span_cycles(0, 2)), [Some(0.5)])
  // The same note, read in the cycle in which the other pattern plays.
  assert_eq(gains_read(struck, span_cycles(1, 2)), [None])
}

///|
test "a signal is dropped by whole cycles, at any speed" {
  let saw = PatternTree::Leaf(
    ControlInput::Signal(Saw, low=0.5, high=1.0, rate=test_scale(2L, 1L)),
  )
  let expr = gained(
    combined(Fast(test_play("bd"), test_scale(4L, 1L))),
    Combine(Degrade(saw, @pattern.Probability(0.5), Some(3))),
  )
  let values = gains_read(expr, span_cycles(-4, 12))
  // Two saws in each cycle that is kept.
  let kept : Array[Double?] = [Some(0.5), Some(0.75), Some(0.5), Some(0.75)]
  let dropped : Array[Double?] = [None, None, None, None]
  let cycles = values.chunks(4)
  assert_true(cycles.all(cycle => cycle == kept || cycle == dropped))
  assert_true(cycles.contains(kept) && cycles.contains(dropped))
}
