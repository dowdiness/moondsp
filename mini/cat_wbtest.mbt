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
  let nested = Array::make(5, ()).fold(init=beat, (inner, _) => {
    "cat(3, \{inner}, \{fill})"
  })
  ignore(finish_score(PlaybackInput::text(nested)))
}
