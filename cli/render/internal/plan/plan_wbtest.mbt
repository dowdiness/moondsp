///|
/// 48000 Hz, so a cycle at 480 bpm is 24000 frames.
fn spec(text : String, bpm~ : Double = 480) -> RenderSpec raise {
  let block = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  let info = @mini.Draft(text).check_playback_within(block).unwrap().info
  RenderSpec(info, @transport.Tempo(bpm), @transport.SampleRate(48000))
}

///|
test "a part covers its frames, and one shorter than a frame has none" {
  let spec = spec(
    (
      #|song(
      #|  section("a", 1/4, s("bd")), section("short", 1/96000, s("bd")),
      #|  section("b", 1/2, s("bd")),
      #|  part("head", "a"), part("none", "short", 24001/96000),
      #|  part("tail", "b", 1/4)
      #|).repeat()
    ),
  )
  assert_eq(spec.window.onsets_until, 18000)
  assert_eq(
    spec.parts.map(run => (run.part_index, run.part.name, run.start, run.end)),
    [(0, "head", 0, 6000), (2, "tail", 6000, 18000)],
  )
  assert_eq(spec.part_count, 3)
}

///|
test "the plan distinguishes a time past the transport from an oversized recording" {
  let song = cycles => {
    spec(
      "song(section(\"a\", \{cycles}, silence()), part(\"p\", \"a\"))",
      bpm=120,
    )
  }
  // An array of samples holds 11184 cycles of two seconds, less the ring.
  assert_eq(song(11150).window.tail_frames(), 60 * 48000)
  try song(11160) catch {
    TooLong => ()
    e => raise e
  } noraise {
    _ => fail("no room is left for the ring")
  }
  try song(2147483647) catch {
    PastTransport(value) =>
      assert_eq(value, @time.Rational::from_int(2147483647))
    e => raise e
  } noraise {
    _ => fail("duration exceeds the transport horizon")
  }
}

///|
test "a loop is the pass after what rings from before it is over" {
  let cases : Array[(String, Int32, (Int32, Int32, Int32))] = [
    // Even without a ring, a pass comes first.
    ("s(\"bd\")", 0, (24000, 48000, 1)),
    ("s(\"bd\")", 24000, (24000, 48000, 1)),
    ("s(\"bd\")", 24001, (48000, 72000, 2)),
    // The lead-in is one pass of three cycles, and 72001 frames are two more.
    ("s(\"bd sd\").slow(3).fadeIn(2)", 72001, (216000, 288000, 2)),
    (
      "song(section(\"a\", 3/2, s(\"bd\")), part(\"p\", \"a\")).repeat()",
      1,
      (36000, 72000, 1),
    ),
    // An excerpt says nothing of the ring, so the longest one is taken: two
    // passes of 1000 half-seconds would be one more than needed.
    ("s(\"bd\").slow(1000)", 5, (24000000, 48000000, 1)),
    // The lead-in of 1000 cycles is followed by 120 half-seconds.
    ("s(\"bd\").fadeIn(1000)", 5, (26880000, 26904000, 120)),
  ]
  for case in cases {
    let (text, ring, expected) = case
    let { start, end, settling, } = spec(text)
      .repeating()
      .unwrap()
      .loop_span(ring~)
    assert_eq((start, end, settling), expected, msg=text)
  }
}

///|
test "a pass of a fraction of a frame leaves no frame out, and has none twice" {
  // 94426.229... frames: the passes start at 94427, 188853 and 283279.
  let spec = spec("s(\"bd\")", bpm=122).repeating().unwrap()
  let first = spec.loop_span(ring=0)
  let second = spec.loop_span(ring=94428)
  assert_eq((first.start, first.end), (94427, 188853))
  assert_eq((second.start, second.end), (188853, 283279))
}

///|
test "a score without a repeat has no loop, and a loop must fit one array" {
  for
    text in [
      "s(\"hh*8\").degradeBy(0.5)", "song(section(\"a\", 1, s(\"bd\")), part(\"p\", \"a\"))",
    ] {
    assert_true(spec(text).repeating() is None, msg=text)
  }
  let repeating = spec("s(\"bd\").slow(1000)", bpm=20).repeating().unwrap()
  try repeating.loop_span(ring=0) catch {
    LoopTooLong => ()
  } noraise {
    _ => fail("no array holds the frames before the loop's end")
  }
}

///|
fn planned(text : String, bpm : Double) -> Extent raise {
  let block = @pattern.QueryWindow::from_span(@time.Rational(1L, 90L)).unwrap()
  let info = @mini.Draft(text).check_playback_within(block).unwrap().info
  Extent(info, @transport.Tempo(bpm))
}

///|
test "a score is played for as long as it takes to hear it once" {
  let n = @time.Rational::from_int
  let zero = n(0)
  let part = "section(\"a\", 3/2, s(\"bd\")), part(\"p\", \"a\")"
  for
    (text, expected) in (
      [
        ("song(\{part})", WholeSong(@time.Rational(3L, 2L))),
        (
          "song(\{part}).repeat()",
          OnePass(lead_in=zero, pass=@time.Rational(3L, 2L)),
        ),
        ("silence()", OnePass(lead_in=zero, pass=n(1))),
        ("s(\"bd\").slow(1.5)", OnePass(lead_in=zero, pass=n(3))),
        (
          "stack(s(\"bd\").slow(3), s(\"sd\").slow(4))",
          OnePass(lead_in=zero, pass=n(12)),
        ),
        // The lead-in is whole passes, so the last one starts where they do.
        ("s(\"bd sd\").slow(3).fadeIn(4)", OnePass(lead_in=n(6), pass=n(3))),
        ("s(\"bd\").fadeIn(2.5)", OnePass(lead_in=n(3), pass=n(1))),
        ("s(\"hh*8\").degradeBy(0.5)", NoRepeat),
        // 180 seconds are 90 cycles at 120 bpm.
        ("s(\"bd\").slow(90)", OnePass(lead_in=zero, pass=n(90))),
        ("s(\"bd\").slow(91)", LongPass(settles=zero, pass=n(91))),
        ("s(\"bd\").fadeIn(200)", LongPass(settles=n(200), pass=n(1))),
      ] : Array[(String, Extent)]) {
    @debug.assert_eq(planned(text, 120), expected, msg=text)
  }
  assert_true(planned("s(\"bd\").slow(91)", 240) is OnePass(..))
  // At a slow tempo, 8 cycles would take longer than the pass they replace.
  assert_true(planned("s(\"bd\").slow(8)", 8) is OnePass(..))
  assert_true(planned("s(\"bd\").slow(9)", 8) is LongPass(..))
  assert_true(planned("s(\"bd\").slow(90)", 60) is LongPass(..))
  assert_eq(planned("s(\"bd\").slow(91)", 120).cycles(), n(8))
}

///|
test "a pass that no longer fits an exact time is only too long" {
  // Each period holds, and twice the common one passes what Int64 holds.
  let layers = [61, 59, 53, 47, 43, 41, 37, 31, 29, 23, 19, 25]
    .map(n => "s(\"hh\").every(\{n}, fast(2))")
    .join(", ")
  let extent = planned("stack(s(\"bd\").fadeIn(4), \{layers})", 120)
  assert_true(
    extent is LongPass(settles~, ..) && settles == @time.Rational::from_int(4),
  )
}
