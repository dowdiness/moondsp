///|
fn lowered(
  text : String,
) -> @pattern.PatternSnapshot[@score.ScoreEvent, @pattern.EventOrigin] raise {
  guard @mini.PlaybackInput::text(text).lower() is Pattern(snapshot) else {
    fail("expected a pattern: \{text}")
  }
  snapshot
}

///|
/// Everything a player reads in `cycle`, as if it were cycle 0: the events, the
/// controls at their onsets, and the signals their voices follow in between.
fn heard_in(
  snapshot : @pattern.PatternSnapshot[@score.ScoreEvent, @pattern.EventOrigin],
  cycle : Int64,
) -> Array[String] raise {
  let from = @time.Rational::from_int64(cycle)
  let back = @pattern.Placement(origin=from.neg_checked())
  let heard = []
  for
    event in snapshot.query(
      @time.Span(from, @time.Rational::from_int64(cycle + 1L)),
    ) {
    let controls = event.controls()
    let moved = event.placed(back).event()
    heard.push(
      "\{@debug.to_string(moved.whole)} \{@debug.to_string(moved.part)} \{name_of(moved.value)} \{pitch_of(moved.value)} \{controls.values()}",
    )
    for key in controls.keys() {
      guard controls.trace(key) is Some(trace) else { continue }
      for step in 0L..<24L {
        let at = @time.Rational(cycle * 24L + step, 24L)
        heard.push(
          "\{@debug.to_string(trace.value_at(at).get())} \{@debug.to_string(trace.value_before(at).get())}",
        )
      }
    }
  }
  heard
}

///|
/// Whether every cycle from `settles` on sounds as it does `period` later.
fn repeats_every(text : String, settles~ : Int64, period : Int64) -> Bool raise {
  let snapshot = lowered(text)
  for cycle in settles..<(settles + @cmp.minimum(period, 24L)) {
    guard heard_in(snapshot, cycle) == heard_in(snapshot, cycle + period) else {
      return false
    }
  }
  true
}

///|
/// Whole cycles to the end of the one-shot changes, and in one full pass.
fn declared(repeat : @pattern.Repeat) -> (Int64, Int64)? {
  let settles = match repeat.settles {
    Already => 0L
    At(end) => @cmp.maximum(0L, end.ceil())
    Never => return None
  }
  match repeat.then {
    Steady => Some((settles, 1L))
    Repeats(period) => Some((settles, period.whole_cycles().numerator))
    Varies => None
  }
}

///|
test "a pattern says when its changes end and how it repeats" {
  for
    (text, expected) in (
      [
        ("s(\"bd sd\")", Some((0, 1))),
        // Combined periods, whole and fractional.
        (
          "stack(s(\"bd\").slow(3), s(\"sd\").slow(4), s(\"hh\").slow(5))",
          Some((0, 60)),
        ),
        ("note(\"C4 E4 G4\").slow(1.5)", Some((0, 3))),
        ("s(\"bd sd\").every(3, rev())", Some((0, 3))),
        ("note(\"C4 E4 G4 A4\").slow(4).loopCycle(1, 3)", Some((0, 3))),
        ("note(\"C4 E4\").slow(2).iter(3)", Some((0, 6))),
        // Continuous signals.
        ("note(\"C4*2\").lpf(saw.range(300, 900).slow(3))", Some((0, 3))),
        ("note(\"C4*2\").lpf(sine.range(300, 900).slow(1.5))", Some((0, 3))),
        ("s(\"bd*4\").gain(\"0.2/3 0.5\")", Some((0, 3))),
        // One-shot signals: only a change of speed or start moves their end.
        ("s(\"bd*4\").fadeIn(4)", Some((4, 1))),
        ("s(\"bd*4\").fadeIn(4).slow(2)", Some((8, 1))),
        ("s(\"bd*4\").fadeIn(2.5).rev()", Some((3, 1))),
        ("s(\"bd*4\").fadeIn(4).loopCycle(1)", Some((4, 1))),
        (
          "stack(s(\"bd*4\"), note(\"C4 E4 G4\").slow(3).fadeIn(4))",
          Some((4, 3)),
        ),
        // Random choice, frozen by loopCycle or by a certain outcome.
        ("s(\"hh*8\").degradeBy(0.5)", None),
        ("note(\"C4 E4 G4 A4\").scramble(4, 0.5)", None),
        ("s(\"hh*8\").degradeBy(0.5).loopCycle(3)", Some((0, 1))),
        ("s(\"hh*8\").degradeBy(0)", Some((0, 1))),
        // Longer than a player loops.
        (
          "stack(s(\"bd\").slow(3), s(\"sd\").slow(5), s(\"hh\").slow(7), s(\"cp\").slow(11))",
          Some((0, 1155)),
        ),
      ] : Array[(String, (Int64, Int64)?)]) {
    let repeat = declared(lowered(text).repeat())
    assert_eq(repeat, expected, msg=text)
    guard repeat is Some((settles, period)) else { continue }
    assert_true(repeats_every(text, settles~, period), msg=text)
  }
}

///|
test "a wrong period or a change that is not over is told from a repeat" {
  assert_false(
    repeats_every(
      "note(\"C4*2\").lpf(saw.range(300, 900).slow(3))",
      settles=0L,
      2L,
    ),
  )
  assert_false(repeats_every("s(\"bd sd\").every(4, rev())", settles=0L, 2L))
  assert_false(repeats_every("s(\"bd*4\").fadeIn(4)", settles=3L, 1L))
  assert_false(repeats_every("s(\"hh*8\").degradeBy(0.5)", settles=0L, 8L))
}

///|
/// A score drawn from `codes`: a sound or two under a chain of transforms.
fn drawn_score(codes : Array[Int32]) -> String {
  let chain = StringBuilder()
  for code in codes[:codes.length().min(5)] {
    let code = code & 0x7fffffff
    let n = code / 16 % 4 + 2
    chain.write_string(
      match code % 16 {
        0 | 1 => ".slow(\{n})"
        2 => ".slow(\{n}.5)"
        3 => ".fast(\{n})"
        4 => ".rev()"
        5 | 6 => ".every(\{n}, rev())"
        7 => ".every(\{n}, fast(1.5))"
        8 => ".iter(\{n})"
        9 => ".loopCycle(\{n % 3}, \{n})"
        10 => ".jux(slow(\{n}))"
        11 => ".lpf(saw.range(300, 900).slow(\{n}.5))"
        12 => ".pan(sine.fast(\{n}))"
        13 | 14 => ".fadeIn(\{n}.5)"
        _ => ".degradeBy(0.\{n})"
      },
    )
  }
  "stack(note(\"C4 E4 G4\"), s(\"hh(3,8)\").slow(2))\{chain}"
}

///|
test "prop: a pattern repeats as it declares" {
  let mut checked = 0
  @qc.quick_check_fn_error(
    fn(codes : Array[Int32]) raise {
      let text = drawn_score(codes)
      guard declared(lowered(text).repeat()) is Some((settles, period)) else {
        return true
      }
      checked += 1
      repeats_every(text, settles~, period)
    },
    max_success=200,
  )
  assert_true(checked > 100)
}

///|
test "a control pattern's steps move even when each stays the same" {
  let snapshot = lowered("s(\"bd*4\").gain(\"0.2 0.8\").slow(4)")
  guard snapshot.query(@time.Span::cycles(0, 1)) is [event, ..] &&
    event.controls().trace(Gain) is Some(trace) else {
    fail("expected a followed gain")
  }
  assert_true(
    trace.period() is Some(p) && p.cycles() == @time.Rational::from_int(4),
  )
}

///|
test "a score tells the repeat of its pattern, and leaves a song to its layout" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  let info = text => @mini.Draft(text).check_playback_within(window).unwrap()
  let fade = "s(\"bd*4\").slow(3).fadeIn(4)"
  assert_eq(info(fade).repeat(), Some(lowered(fade).repeat()))
  assert_true(
    info("song(section(\"a\", 4, s(\"bd\")), part(\"p\", \"a\"))").repeat()
    is None,
  )
}
