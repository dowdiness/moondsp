///|
/// Verify `compare_scores` compatibility and `inherit_ticks` bijection /
/// key+period+rank consistency directly from PatternExpr.
fn check_match(before : String, after : String, same : Bool) -> Unit raise {
  let a = finish_score(PlaybackInput::text(before))
  let b = finish_score(PlaybackInput::text(after))
  let result = @build.compare_scores(a.program, b.program)
  assert_eq(@read.is_compatible(result), same)
  let old_image = @layout.ScoreImage(a.words)
  let new_image = @layout.ScoreImage(b.words)
  if old_image.kind() is Pattern && new_image.kind() is Pattern {
    let old_rows = member_rows(old_image)
    let new_rows = member_rows(new_image)
    let old_count = old_rows.length()
    let new_count = new_rows.length()
    let active = FixedArray::makei(old_count, i => i.to_int64() + 1L)
    let rows = FixedArray::make(@build.MEMBER_LIMIT, -1L)
    assert_eq(
      @build.inherit_ticks(
        @build.loop_predecessors(result).unwrap(),
        active,
        rows,
        0L,
      ),
      new_count,
    )
    let ra = rank_score(before)
    let rb = rank_score(after)
    joint_ranks(ra, rb)
    let used = FixedArray::make(old_count, false)
    for i in 0..<new_count {
      let mut expected = -1
      for p in 0..<old_count {
        if used[p] {
          continue
        }
        if compare_member_keys(
            old_image,
            old_rows[p].key(),
            new_image,
            new_rows[i].key(),
          ) ==
          0 &&
          old_rows[p].has_period_of(old_image, new_rows[i], new_image) &&
          ra.loop_rank(p) == rb.loop_rank(i) {
          expected = p
          break
        }
      }
      assert_eq(
        rows[i].to_int(),
        expected + 1,
        msg="\{before} -> \{after} at [\{i}]",
      )
      if expected >= 0 {
        assert_false(used[expected])
        used[expected] = true
      }
      if before == after {
        assert_eq(expected, i)
      }
    }
  } else {
    assert_true(@build.loop_predecessors(result) is None)
  }
}

///|
/// Instruments `a0`, `a1`, … that each declare the followed control `level`.
fn catalog_of_levels(count : Int32) -> @palette.Catalog raise {
  let mut catalog = @palette.Catalog::standard()
  for i in 0..<count {
    let controls = @palette.ControlTableBuilder()
    ignore(controls.add("level", ownership=VoiceFollow))
    catalog = catalog.add_instrument("a\{i}", controls=controls.finish())
  }
  catalog
}

///|
test "an edit to one layer leaves the declared controls of the others playing" {
  let catalog = catalog_of_levels(4)
  let continued = (before : String, after : String) => {
    let result = @build.compare_scores(
      finish_score(PlaybackInput::text(before, catalog~)).program,
      finish_score(PlaybackInput::text(after, catalog~)).program,
    )
    let rows = FixedArray::make(@build.MEMBER_LIMIT, 0L)
    let count = @build.inherit_ticks(
      @build.loop_predecessors(result).unwrap(),
      [1L, 2L],
      rows,
      0L,
    )
    rows[:count].to_owned()
  }
  let stack = (sounds : Array[String]) => {
    "stack(\{sounds.map(sound => "note(\"60\").s(\"\{sound}\")").join(",")})"
  }
  for value in ["ramp.slow(8)", "0.1", "\"0.1 0.2\""] {
    let param = ".param(\"level\", \{value})"
    let before = stack(["a0", "a1"]) + param
    // Each layer of the new score, by its place in the old one, or 0.
    for
      edit in [
        (["a0", "a1"], [1L, 2L]),
        (["a1", "a0"], [2L, 1L]),
        (["a0", "a2"], [1L, 0L]),
        (["a3", "a0", "a1"], [0L, 1L, 2L]),
      ] {
      let (after, places) = edit
      assert_eq(continued(before, stack(after) + param), places)
    }
    // A step that sets nothing on a layer is no edit to it.
    assert_eq(continued(stack(["a0", "bd"]), stack(["a0", "bd"]) + param), [
      0L, 2L,
    ])
    // A later choice of sound can make the other layer matter.
    let chosen = param + ".s(\"a1 ~\")"
    assert_eq(
      continued(stack(["a0", "a1"]) + chosen, stack(["a0", "a2"]) + chosen),
      [0L, 0L],
    )
    // Not when the layer never plays the sound that the other one has.
    let replaced = [
      "note(\"60\").s(\"a0\").s(\"a1\")", "note(\"60\").s(\"a0\").s(\"a1,~\")", "note(\"60\").s(\"a0 bd\").s(\"a1\").every(2, rev())",
      "note(\"60\").s(\"a0\").s(\"a1\").slice(2, \"1 0\")",
    ]
    for layer in replaced {
      let beside = sound => {
        "stack(\{layer}, note(\"61\").s(\"\{sound}\"))\{param}"
      }
      assert_eq(continued(beside("a0"), beside("a2")), [1L, 0L])
    }
  }
  // Where a later choice has gaps, the earlier sound still plays.
  for later in ["a1 ~", "a1?", "a1(3,8)"] {
    let score = value => {
      "note(\"60 62\").s(\"a0\").param(\"level\", \{value}).s(\"\{later}\")"
    }
    assert_eq(continued(score(0.1), score(0.1)), [1L])
    assert_eq(continued(score(0.1), score(0.9)), [0L])
  }
}

///|
test "a step takes no room for the instruments between those it sets" {
  let catalog = catalog_of_levels(33)
  let steps = ".param(\"level\", 0.5)".repeat(4)
  // Every copy that sounds at another pitch has the steps again.
  let copies = Array::makei(6, i => ".every(\{i + 2}, transpose(\{1 << i}))").join(
    "",
  )
  let used = last => {
    let base = "note(\"60 61\").s(\"a0 a\{last}\")\{steps}"
    let text = "let a = \{base}; let b = a\{copies}; b"
    let score = finish_score(PlaybackInput::text(text, catalog~))
    score.words.length()
  }
  assert_eq(used(32), used(1))
}

///|
test "following a declared control costs the same for the last of many instruments" {
  let count = 33
  let catalog = catalog_of_levels(count)
  let layers = Array::makei(count, i => "note(\"60\").s(\"a\{i}\")").join(",")
  let score = finish_score(
    PlaybackInput::text("stack(\{layers}).param(\"level\", saw)", catalog~),
  )
  let rows = @build.query_buffer()
  let follower = @read.follower()
  let clock = @transport.Clock::at_start(
    @meter.Tempo(120.0),
    @meter.SampleRate(48000),
  )
  for i in 0..<count {
    query_window(rows, score, 0, i, @time.Rational::from_int(0), one_cycle)
    let sound = catalog.sound_at(@read.sound(rows, 0))
    let key = catalog.instrument(sound).unwrap().control("level").unwrap().key.in_bank(
      sound.code(),
    )
    let schema = @read.Schema([key])
    @read.follow_note(follower, rows, 0, [key], schema~)
    let reader = @build.control_reader()
    let followed = @read.Controls()
    assert_true(followed.read_follow(follower, reader, clock.tick()))
    assert_eq(followed[key].get(), Some(0.0))
    assert_eq(@build.control_visits(reader), 2)
    assert_eq(@read.follower_reads(follower), 2)
  }
}

///|
test "member reconciliation separates identity, clock and content in candidate order" {
  check_match("let a=s(\"bd(2,4)\");a", "let a=s(\"bd ~ bd ~\");a", true)
  check_match("silence()", "note(\"60\")", true)
  let motif = "let a=note(\"60 61\");a"
  check_match(motif, motif + ".iter(1).ply(1)", true)
  check_match(motif + ".iter(3)", motif + ".iter(4)", true)
  check_match(motif + ".ply(2)", motif + ".ply(3)", true)
  check_match(motif + ".iter(2).ply(3)", motif + ".iter(2).ply(3)", true)
  @qc.quick_check_fn_error(
    fn(pair : (Byte, Byte)) raise {
      let n = 1 + pair.0.to_int() % 8
      let m = 1 + pair.1.to_int() % 8
      let old = Array::make(n, "a").join(",")
      let new = Array::make(m, "a").join(",")
      let x = "let a=note(\"60,64,67\");stack(\{old},s(\"hh\"),s(\"bd\").slow(2))"
      let y = "let a=note(\"60,65,67\");stack(s(\"bd\"),s(\"hh\"),\{new})"
      check_match(x, y, true)
      check_match(y, x, true)
      true
    },
    max_success=25,
  )
}

///|
test "occurrence spans and IDs count even for silent sections; repeats are arrangement only" {
  fn song(
    name : String,
    id : String,
    duration : Int32,
    body : String,
  ) -> String {
    "song(section(\"\{name}\",\{duration},\{body}),section(\"empty\",1,silence()),part(\"z\",\"\{name}\"),part(\"\{id}\",\"empty\"),part(\"a\",\"\{name}\"))"
  }
  let body = "stack(s(\"hh\"),chord(\"C\"))"
  let a = song("v", "é", 2, body)
  check_match(a, song("w", "é", 2, body), true)
  check_match(a, song("v", "é", 2, "stack(s(\"sd\"),chord(\"C\"))"), true)
  check_match(a, song("v", "🎵", 2, body), false)
  check_match(a, song("v", "é", 3, body), false)
  check_match(a, a + ".repeat()", false)
  check_match(a, body, false)
  check_match(body, a, false)
  let shared = "song(section(\"v\",1,s(\"bd\")),part(\"z\",\"v\"),part(\"a\",\"v\"))"
  let split = "song(section(\"v\",1,s(\"bd\")),section(\"w\",1,s(\"hh\")),part(\"z\",\"w\"),part(\"a\",\"v\"))"
  check_match(split, shared, true)
  check_match(shared, split, true)
}

///|
test "reordering at the query limit preserves each duplicate's predecessor" {
  // A window straddling a cycle boundary can return two rows per voice.
  let count = MAX_EVENTS_PER_QUERY / 2
  let voices = Array::make(count - 1, "60").join(",")
  let source = "note(\"\{voices},64\")"
  let a = finish_score(PlaybackInput::text(source))
  let b = finish_score(PlaybackInput::text("note(\"64,\{voices}\")"))
  let result = @build.compare_scores(a.program, b.program)
  assert_eq(a.cost.notes, MAX_EVENTS_PER_QUERY)
  let active = FixedArray::makei(count, i => i.to_int64() + 1L)
  let rows = FixedArray::make(count, -1L)
  assert_eq(
    @build.inherit_ticks(
      @build.loop_predecessors(result).unwrap(),
      active,
      rows,
      0L,
    ),
    count,
  )
  for i in 0..<count {
    assert_eq(rows[i].to_int(), if i == 0 { count } else { i })
  }
}

///|
test "source-ordered rest, slice, instrument, control, and signal IDs survive layer reordering and zero-pulse erasure" {
  for
    (before, after) in [
      // Reordering layers with rests
      (
        "let a = s(\"bd ~\"); stack(a, s(\"sd ~\").fadeIn(4))", "let a = s(\"bd ~\"); stack(s(\"sd ~\").fadeIn(4), a)",
      ),
      // Explicit silence() vs notation rest ~
      ("s(\"bd ~\").fadeIn(4)", "stack(silence(), s(\"bd ~\").fadeIn(4))"),
      // Zero-pulse Euclid rest vs notation rest and nested erased rests
      (
        "let a = s(\"bd(0,4)\"); stack(a, s(\"sd(0,4) bd ~\").fadeIn(4))", "let a = s(\"bd(0,4)\"); stack(s(\"sd(0,4) bd ~\").fadeIn(4), a)",
      ),
      ("s(\"[bd ~](0,4) sd ~\").fadeIn(4)", "s(\"[hh ~](0,4) sd ~\").fadeIn(4)"),
      (
        "s(\"bd(0,4)(0,4) sd(0,4)\").fadeIn(4)", "s(\"hh(0,4)(0,4) sd(0,4)\").fadeIn(4)",
      ),
      // Reordering layers with slice() and zero-pulse erased slice steps
      (
        "let a = s(\"ping\").slice(4, \"0 1\"); stack(a, s(\"burst\").slice(4, \"0 1\").fadeIn(4))",
        "let a = s(\"ping\").slice(4, \"0 1\"); stack(s(\"burst\").slice(4, \"0 1\").fadeIn(4), a)",
      ),
      (
        "s(\"ping\").slice(4, \"1(0,4) 1\").fadeIn(4)", "s(\"ping\").slice(4, \"2(0,4) 1\").fadeIn(4)",
      ),
      (
        "let a = s(\"ping\").slice(4, \"0 ~ 1\"); stack(a, s(\"burst\").slice(4, \"0 ~ 1\").fadeIn(4))",
        "let a = s(\"ping\").slice(4, \"0 ~ 1\"); stack(s(\"burst\").slice(4, \"0 ~ 1\").fadeIn(4), a)",
      ),
      // Reordering layers with instrument sub-patterns
      (
        "let a = note(\"60\").s(\"pad ~\"); stack(a, note(\"62\").s(\"pad ~\").fadeIn(4))",
        "let a = note(\"60\").s(\"pad ~\"); stack(note(\"62\").s(\"pad ~\").fadeIn(4), a)",
      ),
      // Reordering layers with control step patterns and signals
      (
        "let a = s(\"bd\").gain(\"0.5 ~\"); stack(a, s(\"sd\").gain(\"0.5 ~\").fadeIn(4))",
        "let a = s(\"bd\").gain(\"0.5 ~\"); stack(s(\"sd\").gain(\"0.5 ~\").fadeIn(4), a)",
      ),
      (
        "let a = s(\"bd\").pan(sine); stack(a, s(\"sd\").pan(sine).fadeIn(4))", "let a = s(\"bd\").pan(sine); stack(s(\"sd\").pan(sine).fadeIn(4), a)",
      ),
    ] {
    check_key_edit(before, after)
    check_match(before, after, true)
  }
}

///|
test "semantic keys and shared silence preserve fadeIn inheritance across spelling and erased-step edits" {
  for
    (before, after, expected_predecessor) in [
      ("note(\"60\").fadeIn(4)", "note(\"C4\").fadeIn(4)", 1),
      (
        "s(\"bd\").gain(\"0.5\").fadeIn(4)", "s(\"bd\").gain(\"0.50\").fadeIn(4)",
        1,
      ),
      ("s(\"bd ~\").fadeIn(4)", "stack(silence(), s(\"bd ~\").fadeIn(4))", 1),
      (
        "s(\"ping\").slice(4, \"1(0,4) 1\").fadeIn(4)", "s(\"ping\").slice(4, \"2(0,4) 1\").fadeIn(4)",
        1,
      ),
    ] {
    check_key_edit(before, after)
    check_match(before, after, true)
    let a = finish_score(PlaybackInput::text(before))
    let b = finish_score(PlaybackInput::text(after))
    let result = @build.compare_scores(a.program, b.program)
    let active = FixedArray::make(1, 1L)
    let rows = FixedArray::make(@build.MEMBER_LIMIT, -1L)
    let count = @build.inherit_ticks(
      @build.loop_predecessors(result).unwrap(),
      active,
      rows,
      0L,
    )
    // Last member is always the edited fadeIn layer (index 0 or 1).
    assert_eq(rows[count - 1].to_int(), expected_predecessor)
  }
}
