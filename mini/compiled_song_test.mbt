// A compiled song keeps section boundaries and deterministic thinning.

///|
fn cycle_span(begin : Int32, end : Int32) -> @pattern.TimeSpan {
  @pattern.TimeSpan(
    @time.Rational::from_int(begin),
    @time.Rational::from_int(end),
  )
}

///|
fn compiled_song(
  source : String,
) -> @song.Song[
  @pattern.PatternSnapshot[@score.ScoreEvent, @pattern.EventOrigin],
] raise {
  guard @mini.PlaybackInput::text(source).lower() is Song(song, _) else {
    fail("expected a song")
  }
  song
}

///|
test "compiled song respects section boundaries differing periods and finite end" {
  let song = compiled_song(
    "song(section(\"a\",3,stack(note(\"60\").slow(3),note(\"72 74\").slow(4))),section(\"b\",2,note(\"67\").slow(2)),part(\"a1\",\"a\"),part(\"b1\",\"b\"))",
  )
  let events = snapshot_song_events(song, cycle_span(0, 5))
  assert_eq(events.map(e => pitch_of(e.value)), [
    Some(60.0),
    Some(72.0),
    Some(74.0),
    Some(67.0),
  ])
  assert_eq(events.map(e => e.part.begin), [
    @time.Rational::from_int(0),
    @time.Rational::from_int(0),
    @time.Rational::from_int(2),
    @time.Rational::from_int(3),
  ])
  assert_eq(events[2].part.end_, @time.Rational::from_int(3))
  assert_eq(events[3].part.end_, @time.Rational::from_int(5))
  let clipped = snapshot_song_events(song, song_span(5L, 2L, 10L, 3L))
  assert_eq(clipped.map(e => pitch_of(e.value)), [
    Some(60.0),
    Some(74.0),
    Some(67.0),
  ])
  assert_eq(clipped.map(e => e.whole.unwrap()), [
    cycle_span(0, 3),
    cycle_span(2, 4),
    cycle_span(3, 5),
  ])
  assert_eq(clipped.map(e => e.part), [
    song_span(5L, 2L, 3L, 1L),
    song_span(5L, 2L, 3L, 1L),
    song_span(3L, 1L, 10L, 3L),
  ])
  assert_eq(snapshot_song_events(song, cycle_span(5, 6)).length(), 0)
  assert_eq(song.duration(), @time.Rational::from_int(5))
}

///|
test "song thinning is deterministic across query partitions" {
  let song = compiled_song(
    "song(section(\"a\",4,note(\"60*8\").degradeBy(0.5)),part(\"a1\",\"a\"))",
  )
  let whole = snapshot_song_events(song, cycle_span(0, 4))
  let mut count = 0
  for cycle in 0..<4 {
    for event in snapshot_song_events(song, cycle_span(cycle, cycle + 1)) {
      assert_eq(event.part, whole[count].part)
      assert_eq(event.value, whole[count].value)
      count = count + 1
    }
  }
  assert_eq(count, whole.length())
  assert_true(count > 0 && count < 32)
}

///|
test "parts of one section share its identity in the compiled song" {
  let snapshot = compiled_song(
    "song(section(\"a\",1,note(\"60\")),part(\"a1\",\"a\"),part(\"a2\",\"a\"))",
  )
  let entries = snapshot.entries()
  assert_eq(entries.length(), 2)
  assert_true(entries[0].origin().section() == entries[1].origin().section())
  assert_true(
    entries[0].origin().occurrence() != entries[1].origin().occurrence(),
  )
}

///|
test "a section name outside the identity alphabet compiles and stays distinct" {
  let snapshot = compiled_song(
    "song(section(\"my verse\",1,note(\"60\")),section(\"my.verse\",1,note(\"62\")),part(\"a1\",\"my verse\"),part(\"a2\",\"my.verse\"))",
  )
  let entries = snapshot.entries()
  assert_eq(entries.length(), 2)
  assert_true(entries[0].origin().section() != entries[1].origin().section())
}

///|
test "part names and fill prefixes outside the identity alphabet compile" {
  let song = compiled_song(
    "song(section(\"a\",1,note(\"60\")),section(\"rest\",1,note(\"62\")),part(\"my part\",\"a\"),part(\"my.part\",\"a\",2),fill(\"gap fill\",\"rest\"))",
  )
  let ids = song.occurrences().map(o => o.id().value())
  assert_eq(ids, ["my.20.part", "my.2e.part", "gap.20.fill:0"])
  assert_true(ids[0] != ids[1])
}

///|
test "a part name repeated by another part is reported where it repeats" {
  let source = "song(section(\"a\",1,note(\"60\")),part(\"my part\",\"a\"),part(\"my part\",\"a\",1))"
  let input = @mini.PlaybackInput::text(source)
  let problem = try input.lower() catch {
    problem => Some(problem)
  } noraise {
    _ => None
  }
  guard problem is Some(Mistake(at, "duplicate song part 'my part'")) else {
    fail("expected a duplicate part mistake")
  }
  assert_true(source[at:].to_owned().has_prefix("part(\"my part\",\"a\",1)"))
}

///|
test "a part with an empty name is a mistake at that part" {
  let (message, at) = song_mistake_of(
    "song(section(\"a\",1,note(\"60\")),part(\"\",\"a\"))",
  )
  assert_eq(message, "song part requires a name")
  assert_true(at.has_prefix("part(\"\""))
}

///|
/// The mistake compiling `source` reports, and the source from its position.
fn song_mistake_of(source : String) -> (String, String) raise {
  let input = @mini.PlaybackInput::text(source)
  let problem = try input.lower() catch {
    problem => Some(problem)
  } noraise {
    _ => None
  }
  guard problem is Some(Mistake(at, message)) else {
    fail("expected a mistake")
  }
  (message, source[at:].to_owned())
}

///|
test "a written part id and an encoded part name do not collide" {
  let snapshot = compiled_song(
    "song(section(\"s\",1,note(\"60\")),part(\"a.b\",\"s\"),part_id(\"a.2e.b\",\"X\",\"s\",1))",
  )
  assert_eq(snapshot.occurrences().length(), 2)
}

///|
test "repeated part identities name what the author repeated, where" {
  let (message, at) = song_mistake_of(
    "song(section(\"s\",1,note(\"60\")),part_id(\"a\",\"X\",\"s\"),part(\"a\",\"s\",1))",
  )
  assert_eq(message, "duplicate song part id 'a'")
  assert_true(at.has_prefix("part(\"a\""))
  let (message, at) = song_mistake_of(
    "song(section(\"s\",1,note(\"60\")),part(\"my fill:0\",\"s\",2),fill(\"my fill\",\"s\"))",
  )
  assert_eq(message, "duplicate song part 'my fill:0'")
  assert_true(at.has_prefix("fill("))
  let (message, _) = song_mistake_of(
    "song(section(\"s\",1,note(\"60\")),part_id(\"\",\"X\",\"s\"))",
  )
  assert_eq(message, "song part id cannot be empty")
}

///|
#derive(Debug)
priv struct PosNum(Int32)

///|
impl @cqc.Arbitrary for PosNum with fn arbitrary(size, rs) {
  @cqc.int_range(1, 50, inclusive=true).map(n => PosNum(n)).run(size, rs)
}

///|
impl @cqc.Shrink for PosNum with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 1).map(d => PosNum(1 + d))
}

///|
#derive(Debug)
priv struct PosDen(Int32)

///|
impl @cqc.Arbitrary for PosDen with fn arbitrary(size, rs) {
  @cqc.int_range(1, 12, inclusive=true).map(d => PosDen(d)).run(size, rs)
}

///|
impl @cqc.Shrink for PosDen with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 1).map(d => PosDen(1 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv enum NegativePartStart {
  NegInt(PosNum)
  NegNumerator(PosNum, PosDen)
  NegDenominator(PosNum, PosDen)
}

///|
fn NegativePartStart::text(self : NegativePartStart) -> String {
  match self {
    NegInt(n) => "-\{n.0}"
    NegNumerator(n, d) => "-\{n.0}/\{d.0}"
    NegDenominator(n, d) => "\{n.0}/-\{d.0}"
  }
}

///|
test "a part start before zero is a mistake where it is written" {
  @cqc.check(
    (expr : NegativePartStart) => {
      let start = expr.text()
      let (message, at) = song_mistake_of(
        "song(section(\"a\",4,note(\"60\")),part(\"p\",\"a\",\{start}))",
      )
      assert_eq(message, "part start cannot be negative")
      assert_true(at.has_prefix(start), msg=start)
      true
    },
    observe=expr => {
      [
        @cqc.classify(expr is NegInt(_), "neg-int"),
        @cqc.classify(expr is NegNumerator(_, _), "neg-num"),
        @cqc.classify(expr is NegDenominator(_, _), "neg-den"),
      ]
    },
    counterexample_context=expr => "start=\{expr.text()}",
    count=40,
  )
  ignore(
    compiled_song("song(section(\"a\",4,note(\"60\")),part(\"p\",\"a\",0))"),
  )
}

///|
/// Integers one past either 32-bit end, values that wrap to a small number at
/// 32 or 64 bits, and one far past both.
let unfit_integers : ReadOnlyArray[String] = [
  "2147483648", "-2147483649", "4294967297", "-4294967295", "5000000000", "11520000000",
  "18446744073709551617", "100000000000000000000000000000",
]

///|
test "a song integer past 32 bits is a mistake where its rational is written" {
  for n in unfit_integers {
    for text in [n, "\{n}/1", "1/\{n}"] {
      let (message, at) = song_mistake_of(
        "song(section(\"a\",\{text},s(\"bd\")),part(\"p\",\"a\"))",
      )
      assert_eq(
        message, "section length requires integers from -2147483648 to 2147483647",
      )
      assert_true(at.has_prefix("\{text},s("), msg=text)
      let (message, at) = song_mistake_of(
        "song(section(\"a\",4,s(\"bd\")),part(\"p\",\"a\",\{text}))",
      )
      assert_eq(
        message, "part start requires integers from -2147483648 to 2147483647",
      )
      assert_true(at.has_prefix("\{text})"), msg=text)
    }
  }
}

///|
test "a mini-notation count past 32 bits is a mistake at its operator" {
  for n in unfit_integers {
    for op in ["*", "/"] {
      let (found, at) = song_mistake_of("s(\"bd\{op}\{n}\")")
      assert_eq(found, "'\{op}' requires an integer from 1 to 2147483647")
      assert_true(at.has_prefix("\{op}\{n}"), msg=n)
    }
    for args in ["(\{n},8)", "(3,\{n})", "(3,8,\{n})"] {
      let (found, at) = song_mistake_of("s(\"bd\{args}\")")
      assert_eq(
        found, "euclid (k,n) requires integers from -2147483648 to 2147483647",
      )
      assert_true(at.has_prefix(args), msg=args)
    }
  }
}

///|
test "the other integer arguments refuse values past 32 bits" {
  for n in unfit_integers {
    for
      source in [
        "s(\"bd@\{n} sd\")",
        "s(\"bd sd\").every(\{n},rev)",
        "s(\"bd sd\").iter(\{n})",
        "s(\"bd sd\").ply(\{n})",
      ] {
      ignore(song_mistake_of(source))
    }
  }
}
