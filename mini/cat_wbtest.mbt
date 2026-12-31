///|
/// The gain of each note that starts in `cycle`, for a pattern that began `entered` cycles
/// after the clock.
fn gains_in(
  score : CompiledScore,
  cycle : Int64,
  entered~ : Int64 = 0L,
) -> Array[Double?] {
  let query = @build.query_buffer()
  let reader = @build.control_reader()
  @fixture.find_member_notes(
    query,
    @build.part_content(score.program, 0),
    0,
    @build.position(cycle, 1L),
    @build.position(cycle + 1L, 1L),
    entered * score.ticks,
  )
  Array::makei(@build.note_count(query), i => {
    test_read_control(query, i, reader, Gain).get()
  })
}

///|
/// The gain at `moment` of the note that starts with `cycle`, and whether it is followed.
fn gain_while_sounding(
  text : String,
  cycle : Int64,
  moment : @time.Rational,
) -> (Bool, Double?) raise {
  let score = finish_score(PlaybackInput::text(text))
  let query = @build.query_buffer()
  let start = @build.position(cycle, 1L)
  @fixture.find_member_notes(
    query,
    @build.part_content(score.program, 0),
    0,
    start,
    start,
    0L,
  )
  let follower = @read.follower()
  @read.follow_note(follower, query, 0, [Gain])
  let controls = @read.Controls()
  let tick = moment.numerator * score.ticks / moment.denominator
  let is_followed = controls.read_follow(
    follower,
    @build.control_reader(),
    tick,
  )
  (is_followed, controls[Gain].get())
}

///|
test "a sequence of the public API keeps the controls of its parts" {
  let song = @song.from_pattern(
    @score.sequence([
      @score.note(60.0).gain(0.1),
      @score.note(62.0),
      @score.note(64.0).gain(@score.saw().slow(2)),
    ]),
  )
  let (score, _) = compile_prepared_to_score(song)
  // The clock of a part goes one cycle in each cycle of the sequence.
  assert_eq(gains_in(score, 0L), [Some(0.1), None, Some(0.0)])
  assert_eq(gains_in(score, 1L), [Some(0.1), None, Some(0.5)])
}

///|
test "a note that sounds after its step is changed as if the step played alone" {
  let alone = "note(\"C4\").gain(saw.slow(4))"
  let first = "cat(\{alone}, note(\"D4\"), note(\"E4\"))"
  let last = "cat(note(\"D4\"), 2, note(\"E4\"), \{alone})"
  for eighths in 0L..<20L {
    let after = @time.Rational(eighths, 8L)
    let later = cycle => after + @time.Rational::from_int(cycle)
    let expected = gain_while_sounding(alone, 0L, after)
    assert_eq(gain_while_sounding(first, 0L, after), expected)
    assert_eq(gain_while_sounding(last, 3L, later(3)), expected)
    // In the next turn the part is in its second cycle.
    let expected = gain_while_sounding(alone, 1L, later(1))
    assert_eq(gain_while_sounding(first, 3L, later(3)), expected)
  }
}

///|
test "a fixed value in a step does not change, and so nothing reads it again" {
  let after = @time.Rational(3L, 2L)
  assert_eq(
    gain_while_sounding("cat(note(\"C4\").gain(0.3), note(\"D4\"))", 0L, after),
    (false, None),
  )
  // A branch of an `.every` has no value for a note that sounds on in the other.
  let every = "note(\"C4\").every(2, gain(0.3))"
  assert_eq(
    gain_while_sounding(every, 0L, @time.Rational(1L, 2L)),
    (true, Some(0.3)),
  )
  assert_eq(gain_while_sounding(every, 0L, after), (true, None))
}

///|
test "a fade in a step lasts for the cycles that the step plays" {
  let score = finish_score(
    PlaybackInput::text("cat(note(\"C4\").fadeIn(4), 2, note(\"D4\"))"),
  )
  for turn in 0L..<6L {
    let cycle = 3L * turn
    let share = (turns : Int64) => {
      Some((turns.to_double() / 4.0).max(0.0).min(1.0))
    }
    assert_eq(gains_in(score, cycle), [share(turn)])
    // When the pattern comes in later, only the turns after that count.
    assert_eq(gains_in(score, cycle, entered=3L), [share(turn - 1L)])
    assert_eq(gains_in(score, cycle, entered=4L), [share(turn - 2L)])
  }
}

///|
test "what a cat costs covers what its controls read" {
  let texts = [
    "cat(note(\"c4 e4\").gain(sine), note(\"g4\").pan(saw.slow(3)))", "cat(3, note(\"c4 e4 g4\").gain(\"<1 0.5> 0.2\").rev(), note(\"g4\").lpf(sine.range(200, 900)))",
    "cat(note(\"c4*4\").every(2, gain(tri)), 2, cat(note(\"g4\").gain(saw), note(\"a4\").jux(gain(sine)))).fast(2)",
    "cat(note(\"c4\").fadeIn(4), note(\"d4\") + note(\"e4\").pan(sine)).rev().gain(cosine)",
    "cat(note(\"c4 e4\").iter(2).gain(sine), s(\"bd sd\").gain(isaw)).scramble(4).late(1/8)",
    "cat(note(\"c4*3\").fadeIn(4).fast(1.37), 2, note(\"d4\").pan(sine)).loopCycle(1, 5).late(1/3)",
  ]
  for text in texts {
    let (_, visits, followed) = verify_score_cost_invariants(text, cycles=8)
    assert_true(visits > 0 && followed > 0, msg=text)
  }
}

///|
test "the parts of a cat have effects of their own, and one that comes again has one" {
  let effects = text => compile_with_effects(text).effects.written.length()
  let phrase = "let a = note(\"c4\").echo(0.3); "
  assert_eq(effects("\{phrase}cat(a, note(\"d4\"), 2, a)"), 1)
  assert_eq(effects("\{phrase}cat(a, a.crunch(2))"), 3)
  assert_eq(effects("\{phrase}cat(a, note(\"d4\")).every(2, transpose(7))"), 1)
}

///|
test "a cat without a pattern, or with a number that has none, is a mistake" {
  for
    row in [
      ("cat()", "requires at least one pattern"),
      ("cat(3)", "lasts; write a comma and that pattern after 3"),
      ("cat(note(\"c4\"), 2)", "write a comma and that pattern after 2"),
      ("cat(0, note(\"c4\"))", "lasts one cycle or more, got 0"),
      ("cat(1.5, note(\"c4\"))", "requires an integer, got 1.5"),
      (
        "cat(9000000, note(\"c4\"), 9000000, note(\"d4\"))", "more than 10000000 cycles",
      ),
    ] {
    let (text, message) = row
    try finish_score(PlaybackInput::text(text)) catch {
      problem =>
        assert_true(problem.to_string().contains(message), msg="\{problem}")
    } noraise {
      _ => fail("no mistake: \{text}")
    }
  }
}

///|
test "phrases, their fills and the parts of a song fit in one another" {
  let beat = "(s(\"bd ~ sd ~\") + s(\"hh*8\") + note(\"c2*4 g2*4\"))"
  let fill = "(s(\"bd sd sd*2 sd*4\") + s(\"hh*16\"))"
  let phrase = "cat(3, \{beat}, \{fill})"
  let verse = "cat(7, \{phrase}, \{fill})"
  let song = "cat(16, \{verse}, 16, \{phrase}, 8, \{beat})"
  // Each level doubled the notes that were expected, and multiplied the parts of a cycle.
  let (reads, _, _) = verify_score_cost_invariants(
    "\{song}.gain(sine)",
    cycles=44,
  )
  assert_true(reads > 0)
}

///|
test "a score that repeats in turns of turns can be played live" {
  let beat = "(s(\"bd ~ sd ~\") + s(\"hh*8\") + note(\"c2*4 g2*4\"))"
  let fill = "(s(\"bd sd sd*2 sd*4\") + s(\"hh*16\"))"
  let in_turns = (levels : Int32, start : String, step : (String) -> String) => {
    Array::make(levels, ()).fold(init=start, (inner, _) => step(inner))
  }
  let quoted = in_turns(10, "c4", inner => "<\{inner} d4>")
  let texts = [
    in_turns(5, beat, inner => "cat(3, \{inner}, \{fill})"),
    in_turns(3, "note(\"c4\")", inner => "cat(8, \{inner}, note(\"d4\"))"),
    "song(section(\"s\", 16, note(\"\{quoted}\")), part(\"p\", \"s\"))",
    "note(\"c4\").gain(\"\{in_turns(10, "1", inner => "<\{inner} .5>")}\")",
  ]
  for text in texts {
    if parse_play_source(text, query_window=calibrated_window()) is Err(problem) {
      fail("\{problem}: \{text}")
    }
    ignore(finish_score(PlaybackInput::text(text)))
  }
  // The parts still count: too much in one of them is too much.
  let crowd = Array::make(60, "s(\"hh*4096\")").join(" + ")
  for text in [crowd, "cat(note(\"c4\"), \{crowd})"] {
    let answer = parse_play_source(text, query_window=calibrated_window())
    assert_true(answer is Err(OverLimit(_)))
  }
}

///|
test "a fade in a part goes forward, whatever is done to the order of time around it" {
  let fading = "cat(note(\"C4\").fadeIn(4), note(\"D4\"))"
  let gains = change => {
    let score = finish_score(PlaybackInput::text(fading + change))
    Array::makei(6, cycle => gains_in(score, cycle.to_int64()))
  }
  let quarters = (n : Int32) => [Some(n.to_double() / 4.0)]
  let forward = [quarters(0), [None], quarters(1), [None], quarters(2), [None]]
  assert_eq(gains(""), forward)
  assert_eq(gains(".loopCycle(0, 2)"), forward)
  assert_eq(gains(".rev()"), forward)
  let late = [quarters(0), [None], quarters(0), [None], quarters(1), [None]]
  assert_eq(gains(".late(2)"), late)
  let score = finish_score(
    PlaybackInput::text(
      "cat(note(\"C4 E4 G4 B4\").fadeIn(1), note(\"D4\")).rev()",
    ),
  )
  // In the order of the text. The last one is heard first.
  assert_eq(gains_in(score, 0L), [Some(0.75), Some(0.5), Some(0.25), Some(0.0)])
}

///|
/// The gains of the notes that start in each of the first `cycles`, as they are played, after
/// a check that the capture of the same score has the same ones.
fn gains_played_and_captured(
  text : String,
  score : CompiledScore,
  program : @score.ScoreProgram,
  cycles : Int32,
) -> Array[Array[Double?]] raise {
  let vm = @score.ScoreVM()
  Array::makei(cycles, cycle => {
    let cycle = cycle.to_int64()
    let start = @time.Rational::from_int64(cycle)
    let captured = vm
      .events(program, during=@time.Span(start, start + @time.Rational::one()))
      .map(event => event.value.controls.get(Gain))
    let played = gains_in(score, cycle)
    // They come in the same order only if nothing is mirrored.
    captured.sort()
    let sorted = played.copy()
    sorted.sort()
    assert_eq(
      captured,
      sorted,
      msg="\{text} in \{cycle}: \{Repr(captured)} \{Repr(sorted)}",
    )
    for i, gain in captured {
      let near = match (gain, sorted[i]) {
        (Some(a), Some(b)) => (a - b).abs() < 1.0e-9
        (a, b) => a == b
      }
      assert_true(
        near,
        msg="\{text} in \{cycle}: \{Repr(captured)}, \{Repr(sorted)}",
      )
    }
    played
  })
}

///|
test "capture hears the controls of parts and steps as the player does" {
  let texts = [
    "cat(note(\"C4*4\").fadeIn(3), 2, note(\"D4*2\").gain(saw.slow(3)))", "cat(note(\"C4*4\").fadeIn(3), note(\"D4*2\").fadeOut(2)).late(1)",
    "cat(note(\"C4*4\").fadeIn(3), note(\"D4*3\").gain(saw.slow(4))).rev()", "cat(3, note(\"C4 E4\").fadeIn(5), note(\"D4*2\")).loopCycle(1, 3)",
    "cat(2, note(\"C4\").gain(saw.slow(4)), note(\"D4\").fadeIn(2)).rev().struct(\"x x\")",
    "cat(cat(note(\"C4*2\").fadeIn(3), note(\"E4\")), note(\"D4\")).fast(3)", "note(\"C4*2\").gain(\"<0.1 0.2 [0.3 0.4]>\")",
    "cat(note(\"C4*2\").fadeIn(3), 2, note(\"D4*2\").fadeOut(2)).iter(3)", "cat(note(\"C4*8\").fadeIn(3), note(\"D4\")).scramble(4)",
    "cat(note(\"C4*4\").fadeIn(3), note(\"D4*2\")).every(3, rev())", "cat(s(\"ping\").slice(4, \"0 [1 2] 3\").fadeIn(3), 2, note(\"D4*2\")).rev()",
  ]
  for text in texts {
    let score = finish_score(PlaybackInput::text(text))
    let program = PlaybackInput::text(text).compile_program()
    ignore(gains_played_and_captured(text, score, program, 12))
  }
}

///|
test "a fade in a part goes forward where a turn is not in one piece" {
  // The clock around the parts is not whole where they are mirrored, moved or looped.
  let texts = [
    "cat(2, note(\"C4\").gain(ramp.slow(4)), 2, note(\"D4\")).fast(5).rev()", "cat(2, note(\"C4\").gain(ramp.slow(4)), note(\"D4\")).fast(4).rev()",
    "cat(note(\"C4*4\").gain(ramp.slow(2)), note(\"D4\")).early(1/4).rev()", "cat(note(\"C4*4\").gain(ramp.slow(2)), note(\"D4\")).late(1/8).rev()",
    "cat(note(\"C4*2\").gain(ramp.slow(3)), 2, note(\"D4*2\")).iter(3)", "cat(note(\"C4*2\").gain(ramp.slow(3)), 2, note(\"D4*2\")).loopCycle(1, 2)",
    "cat(2, note(\"C4*4\").gain(ramp.slow(3)), note(\"D4\")).scramble(4)",
  ]
  for text in texts {
    let score = finish_score(PlaybackInput::text(text))
    let program = PlaybackInput::text(text).compile_program()
    // The player is asked for the notes of a cycle in the order of the text, and so only
    // what is heard in whole cycles is compared.
    let mut before = 0.0
    for gains in gains_played_and_captured(text, score, program, 12) {
      let gains = gains.filter_map(gain => gain)
      gains.sort()
      for gain in gains[:1] {
        assert_true(gain >= before, msg="\{text}: \{gain} after \{before}")
      }
      if gains.last() is Some(gain) {
        before = gain
      }
    }
  }
}

///|
/// The graph of the one signal in `text` for the first 7 cycles, sampled once for each eighth
/// of a cycle.
fn graphed(text : String) -> Array[Double?] raise {
  let draft = Draft(text)
  let window = draft.signal_graphs(buckets=8)[0].window()
  let eighths = window * @time.Rational::from_int(8)
  assert_eq(eighths.denominator, 1L, msg=text)
  assert_true(eighths.numerator >= 56L, msg=text)
  let graph = draft.signal_graphs(buckets=eighths.numerator.to_int())[0]
  graph.curves()[0].lows().iter().map(value => value.get()).take(56).collect()
}

///|
test "the graph of a fade in a part shows what is played" {
  let texts = [
    "cat(note(\"C4*8\").gain(ramp.slow(4)), 2, note(\"D4*8\"))", "cat(note(\"C4*8\").gain(ramp.slow(4)), 2, note(\"D4*8\")).rev()",
    "cat(note(\"C4*8\").gain(ramp.slow(4)), note(\"D4*8\")).early(1/4).rev()", "cat(note(\"C4*8\").gain(ramp.slow(4)), note(\"D4*8\")).iter(4)",
  ]
  // The notes come in the order of the text, and a fade goes forward.
  let in_order = (gains : Iter[Double?]) => {
    let gains = gains.filter_map(gain => gain).collect()
    gains.sort()
    gains
  }
  for text in texts {
    let score = finish_score(PlaybackInput::text(text))
    let played = Array::makei(7, cycle => gains_in(score, cycle.to_int64()))
      .iter()
      .flat_map(gains => gains.iter())
    assert_eq(in_order(graphed(text).iter()), in_order(played), msg=text)
  }
}

///|
test "a fade in a step goes forward when the steps are mirrored" {
  let gains = (pattern : @score.Pattern) => {
    let (score, _) = compile_prepared_to_score(@song.from_pattern(pattern))
    let program = pattern.compile()
    let vm = @score.ScoreVM()
    Array::makei(3, cycle => {
      let cycle = cycle.to_int64()
      let start = @time.Rational::from_int64(cycle)
      let span = @time.Span(start, start + @time.Rational::one())
      let captured = vm
        .events(program, during=span)
        .map(event => event.value.controls.get(Gain))
      let played = gains_in(score, cycle)
      let sorted = (gains : Array[Double?]) => {
        let gains = gains.filter_map(gain => gain)
        gains.sort()
        gains
      }
      assert_eq(sorted(captured), sorted(played))
      sorted(played)
    })
  }
  let fading = @score.note(60.0).gain(@score.ramp().slow(2))
  let pair = @score.sequence([fading, @score.note(62.0)])
  assert_eq(gains(pair), [[0.0], [0.5], [1.0]])
  assert_eq(gains(pair.reverse()), [[0.0], [0.5], [1.0]])
  let other = @score.sequence([@score.note(62.0), fading])
  assert_eq(gains(other.reverse()), [[0.0], [0.5], [1.0]])
  // Two notes in the step: the later one is further on, also in the mirror.
  let two = @score.sequence([@score.note(60.0), @score.note(64.0)]).gain(
    @score.ramp().slow(2),
  )
  let pair = @score.sequence([two, @score.note(62.0)])
  assert_eq(gains(pair), gains(pair.reverse()))
}

///|
test "a fade starts as much later as its pattern does, at any speed" {
  let gains = text => {
    let score = finish_score(PlaybackInput::text(text))
    Array::makei(4, cycle => gains_in(score, cycle.to_int64()))
  }
  // Twice as fast, half a cycle late: at 1.5 the pattern is in its cycle 2.
  assert_eq(gains("note(\"C4\").fadeIn(8).late(1).fast(2)"), [
    [Some(0.0), Some(0.0)],
    [Some(0.125), Some(0.25)],
    [Some(0.375), Some(0.5)],
    [Some(0.625), Some(0.75)],
  ])
}
