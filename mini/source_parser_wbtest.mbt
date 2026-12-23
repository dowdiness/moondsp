///|
fn play_source_song() -> String {
  "song(section(\"a\",1,s(\"bd\")),part(\"a1\",\"a\"))"
}

///|
test "play source parses a pattern with comments" {
  let edited = parse_play_source("// header\ns(\"sd\") // tail").unwrap()
  assert_eq(edited.bpm(), 120.0)
  match edited.body() {
    Pattern(_) => ()
    _ => fail("expected pattern")
  }
}

///|
test "play source parses bindings and default bpm" {
  let pattern = parse_play_source("let beat = s(\"bd\"); beat").unwrap()
  assert_eq(pattern.bpm(), 120.0)
  match pattern.body() {
    Pattern(_) => ()
    _ => fail("expected pattern")
  }
}

///|
test "play source accepts silence pattern" {
  let parsed = parse_play_source("silence()").unwrap()
  match parsed.body() {
    Pattern(_) => ()
    _ => fail("expected pattern")
  }
}

///|
test "play source parses arrangement declaration and repeat marker" {
  let source = "bpm(96); // authored tempo\n" + play_source_song() + ".repeat()"
  let parsed = parse_play_source(source).unwrap()
  assert_eq(parsed.bpm(), 96.0)
  match parsed.body() {
    Arrangement(_, repeats) => assert_true(repeats)
    _ => fail("expected arrangement")
  }
  let finite = parse_play_source(play_source_song()).unwrap()
  match finite.body() {
    Arrangement(_, repeats) => assert_false(repeats)
    _ => fail("expected arrangement")
  }
}

///|
test "play source rejects empty and duplicate tempo declarations" {
  assert_true(parse_play_source("") is Err(_))
  assert_true(
    parse_play_source(
      "bpm(90); song(bpm(120),section(\"a\",1,s(\"bd\")),part(\"a1\",\"a\"))",
    )
    is Err(_),
  )
  assert_true(
    parse_play_source(
      "song(bpm(90),bpm(120),section(\"a\",1,s(\"bd\")),part(\"a1\",\"a\"))",
    )
    is Err(_),
  )
}

///|
test "play source problems say whether the author made a mistake or exceeded a limit" {
  let problem = (source : String) => {
    match parse_play_source(source) {
      Ok(_) => None
      Err(problem) => Some(problem)
    }
  }
  // Inside quoted notation, a mistake is still located in the whole source.
  guard problem("note(\"c4 ?? e4\")") is Some(Mistake(9, _)) else {
    fail("expected a mistake at the unknown note")
  }
  let song = "song(section(\"a\",4,s(\"bd\")),part(\"p\",\"b\",0))"
  guard problem(song) is Some(Mistake(at, _)) else {
    fail("expected a mistake at the unknown section")
  }
  assert_eq(song[at:at + 3].to_owned(), "\"b\"")
  // A repeated part is reported where it first repeats, not where the song
  // begins.
  let repeated = "song(section(\"a\",4,s(\"bd\")),part(\"p\",\"a\",0),part(\"p\",\"a\",4),part(\"p\",\"a\",8))"
  guard problem(repeated) is Some(Mistake(at, "duplicate song part 'p'")) else {
    fail("expected a mistake at the repeated part")
  }
  assert_true(repeated[at:].to_owned().has_prefix("part(\"p\",\"a\",4)"))
  // Valid but too deep for playback: a limit, with no position to blame.
  let nested = "note(\"" + "[".repeat(40) + "60" + "]".repeat(40) + "\")"
  assert_true(
    parse_play_source(nested, query_window=calibrated_window())
    is Err(OverLimit(Nesting(32))),
  )
}

///|
test "bounded play source preserves ordinary musical output" {
  let source = "let beat = note(\"60 64\"); beat.fast(2)"
  let bounded = parse_play_source(source, query_window=calibrated_window()).unwrap()
  guard bounded.body() is Pattern(doc) else { fail("expected pattern") }
  let snapshot = doc.lower()
  let events = snapshot
    .pat()
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(1),
      ),
    )
  assert_eq(events.length(), 4)
  assert_eq(pitch_of(events[0].value), Some(60.0))
  assert_eq(pitch_of(events[1].value), Some(64.0))
}

///|
test "bounded play source rejects amplification before querying future branches" {
  let sources = [
    "note(\"60\").fast(100000)", "note(\"60*100000\")", "let dense = note(\"60\").fast(1000); dense.fast(1000)",
    "note(\"60\").every(1000000,fast(100000))", "note(\"60\").jux(fast(100000))",
    "song(section(\"a\",1,note(\"60\").fast(100000)),part(\"a1\",\"a\"))",
  ]
  for source in sources {
    assert_true(
      parse_play_source(source, query_window=calibrated_window()) is Err(_),
    )
  }
  // A thousand notes in half a cycle cost a block query about 60 events.
  assert_true(
    parse_play_source("note(\"60*1000 ~\")", query_window=calibrated_window())
    is Ok(_),
  )
}

///|
test "bounded play source prevents eager Euclidean allocation" {
  assert_true(
    parse_play_source("s(\"bd(1,128)\")", query_window=calibrated_window())
    is Ok(_),
  )
  assert_true(
    parse_play_source("s(\"bd(1,129)\")", query_window=calibrated_window())
    is Err(_),
  )
  assert_true(
    parse_play_source(
      "song(section(\"a\",1,s(\"bd(1,100000)\")),part(\"a1\",\"a\"))",
      query_window=calibrated_window(),
    )
    is Err(_),
  )
}

///|
test "bounded play source accounts for cumulative layers and repeated occurrences" {
  let layer = "note(\"60\").fast(1000)"
  assert_true(
    parse_play_source(layer, query_window=calibrated_window()) is Ok(_),
  )
  let layers = Array::make(6, layer).join(" + ")
  assert_true(
    parse_play_source(layers, query_window=calibrated_window()) is Err(_),
  )
  // Three sequential 1-cycle occurrences at width 2/45 overlap at most two
  // occurrences per block, even when repeating across the loop boundary.
  let song = "song(section(\"a\",1," +
    layer +
    "),part(\"a1\",\"a\"),part(\"a2\",\"a\"),part(\"a3\",\"a\"))"
  assert_true(
    parse_play_source(song, query_window=calibrated_window()) is Ok(_),
  )
  assert_true(
    parse_play_source(song + ".repeat()", query_window=calibrated_window())
    is Ok(_),
  )
  // A single 1-cycle occurrence of ~135 events/block fits on its own, but
  // repeating it allows a block crossing the loop boundary to query it twice
  // (~270 > 256 events) and is refused.
  let single_heavy = "song(section(\"a\",1,note(\"60\").fast(3000)),part(\"a1\",\"a\"))"
  assert_true(
    parse_play_source(single_heavy, query_window=calibrated_window()) is Ok(_),
  )
  assert_true(
    parse_play_source(
      single_heavy + ".repeat()",
      query_window=calibrated_window(),
    )
    is Err(OverLimit(PlaybackBudget(_))),
  )
}

///|
test "bounded play source rejects source size and recursive depth before parsing" {
  let window = calibrated_window()
  let oversized = "note(\"60\")" + Array::make(8192, " ").join("")
  assert_true(parse_play_source(oversized, query_window=window) is Err(_))
  let nested = Array::make(40, "(").join("") +
    "note(\"60\")" +
    Array::make(40, ")").join("")
  assert_true(parse_play_source(nested, query_window=window) is Err(_))
  let misleading_comment = "// " + Array::make(40, ")").join("") + "\n"
  assert_true(
    parse_play_source(misleading_comment + nested, query_window=window)
    is Err(_),
  )
  assert_true(
    parse_play_source("// ((( ignored\nnote(\"60\")", query_window=window)
    is Ok(_),
  )
}

///|
/// The pitch `event` plays, if it is a note.
fn pitch_of(event : @score.ScoreEvent) -> Double? {
  match event.sound {
    Note(instrument, ..) if !instrument.is_pitched() => None
    Note(_, pitch~) | Play(_, pitch~) => Some(pitch)
  }
}

///|
/// `input` parsed as its text input would be, as a result.
fn parse_play_source(
  input : String,
  query_window? : @pattern.QueryWindow,
) -> Result[ParsedSource, SourceProblem] {
  let (_, _, sources) = fresh_sources(
    input,
    next_text_epoch(),
    @sound.Catalog::standard(),
  ) catch {
    _ => abort("draft identities exhausted")
  }
  try {
    let source = parse_source(
      input,
      origins=sources,
      catalog=@sound.Catalog::standard(),
    )
    if query_window is Some(window) {
      ignore(source.admit(window))
    }
    source
  } catch {
    problem => Err(problem)
  } noraise {
    source => Ok(source)
  }
}

///|
test "a player source lowers to the same material tracked and untracked" {
  for
    text in [
      "note(\"60 [62 64] ~\").every(2, rev()).jux(fast(2)).gain(0)", "chord(\"C+7 F#m7 Cø7\").rev().slow(2).gate(0.5)",
      "s(\"bd(3,8) sd*2 hh/2?\").degradeBy(0.3).lpf(800).pan(0.2)", "/* 𝄞 */ let tone = note(\"C-1 F#3\"); bpm(120); let group = tone; stack(group,group.rev())",
      "let tone = note(\"60\");\n$: tone\n$: chord(\"C\")", "silence() + s(\"~ bd\")",
    ] {
    guard parse_play_source(text) is Ok({ body: Pattern(doc), .. }) else {
      fail("expected a pattern: \{text}")
    }
    let tracked = doc.lower_tracked()
    let untracked = doc.lower()
    let span = @pattern.TimeSpan(
      @time.Rational::from_int(0),
      @time.Rational::from_int(4),
    )
    let exact = tracked.query(span)
    let general = untracked.query(span)
    // The audible event, without the source identities only tracked events carry.
    let audible = (event : @pattern.Event[@score.ScoreEvent]) => {
      (event.whole, event.part, event.value.controls.entries())
    }
    @debug.assert_eq(
      exact.map(e => audible(e.event())),
      general.map(e => audible(e.event())),
    )
    assert_eq(
      exact.map(e => e.pattern_node_path()),
      general.map(e => e.pattern_node_path()),
    )
    let exact_entries = tracked.pat().entries()
    let general_entries = untracked.pat().entries()
    assert_eq(
      exact_entries.map(e => {
        (e.entry_key(), e.entry_period().map(p => p.cycles()))
      }),
      general_entries.map(e => {
        (e.entry_key(), e.entry_period().map(p => p.cycles()))
      }),
    )
    for index, entry in exact_entries {
      assert_true(entry.same_content(general_entries[index]))
    }
  }
}

///|
test "unclosed parenthesis is reported where it opens" {
  @feat.small_check_error(
    (c : UnclosedParenCase) => {
      let pad = " ".repeat(c.leading_spaces)
      let source = pad + c.body
      let expected_at = pad.length() + c.base_at
      assert_eq(source[expected_at], '('.to_int().to_uint16())
      guard parse_play_source(source) is Err(Mistake(at, "unclosed '('")) else {
        fail("expected unclosed '(' for: \{source}")
      }
      assert_eq(at, expected_at)
      let draft = Draft(source)
      guard draft.check_playback_within(calibrated_window()) is Err(diagnostic) else {
        fail("expected draft diagnostic for: \{source}")
      }
      assert_eq(diagnostic.problem(), Mistake(expected_at, "unclosed '('"))
    },
    max_size=52,
  )
  let bad = "note(\"c4\").lpf(400 x)"
  guard parse_play_source(bad) is Err(Mistake(at, _)) else {
    fail("expected mismatch error")
  }
  assert_eq(bad[at], 'x'.to_int().to_uint16())
}

///|
#derive(Debug)
priv struct UnclosedParenCase {
  body : String
  base_at : Int32
  leading_spaces : Int32
}

///|
impl @feat.Enumerable for UnclosedParenCase with fn enumerate() {
  let templates = [
    ("note(\"D5 F5 A5 G5\").s(\"piano_c4\").lpf(sine.range(400, 2000)\n", 37),
    ("note(\"D5 F5 A5 G5\").s(\"piano_c4\").lpf(sine.range(400, 2000", 48),
    ("note(\"c4\"\n", 4),
    ("note(\"c4\").fast(2", 15),
    ("((note(\"c4\"))", 0),
    ("((note(\"c4\")", 1),
    ("stack(note(\"c4\"), s(\"bd\")", 5),
    ("stack(note(\"c4\"), (s(\"bd\")", 18),
    ("note(\"c4\").every(2, fast(2)", 16),
    ("note(\"c4\").every(2, fast(2", 24),
    ("song(section(\"a\", 4, note(\"c4\")), part(\"p\", \"a\")", 4),
    ("s(\"bd(3,8\")", 5),
    ("$: note(\"c4\").lpf(400\n$: s(\"bd\")", 17),
  ]
  let cases : Array[UnclosedParenCase] = []
  for pair in templates {
    let (body, base_at) = pair
    for leading_spaces in [0, 1, 2, 4] {
      cases.push(UnclosedParenCase::{ body, base_at, leading_spaces, })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
test "parse_source shares let definitions across arrangement sections with intact origins" {
  let input = "let kick = s(\"bd\"); song(section(\"a\",1,kick),section(\"b\",1,kick.fast(2)),part(\"p1\",\"a\",0),part(\"p2\",\"b\",1))"
  let parsed = match parse_play_source(input) {
    Ok(source) => source
    Err(problem) => fail("unexpected parse error: \{problem}")
  }
  guard parsed.body() is Arrangement(song, _) else {
    fail("expected arrangement")
  }
  let sections = song.occurrences().map(o => o.section().layers())
  assert_eq(sections.length(), 2)
  let cycle = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let snap_a = sections[0][0].content().lower_tracked()
  let snap_b = sections[1][0].content().lower_tracked()
  let events_a = snap_a.query(cycle)
  let events_b = snap_b.query(cycle)
  assert_eq(events_a.length(), 1)
  assert_eq(events_b.length(), 2)
  assert_eq(events_a[0].origin().atom(), events_b[0].origin().atom())
  assert_eq(events_a[0].source_frame(), events_b[0].source_frame())
  assert_eq(
    events_a[0].origin().bindings()[0].definition(),
    events_b[0].origin().bindings()[0].definition(),
  )
}
