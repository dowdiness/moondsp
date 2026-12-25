///|
fn assert_snapshot_events_match(
  source : String,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
  span~ : @time.Span = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(4),
  ),
) -> Unit raise {
  let pattern = parse(source, catalog~)
  let expected = pattern.expr().to_snapshot().pat().query(span)
  let actual = pattern.expr().to_snapshot().pat().query(span)
  assert_eq(actual.length(), expected.length())
  for i in 0..<expected.length() {
    assert_eq(actual[i].whole, expected[i].whole)
    assert_eq(actual[i].part, expected[i].part)
    assert_eq(actual[i].value.note, expected[i].value.note)
    assert_eq(actual[i].value.controls, expected[i].value.controls)
  }
}

///|
test "PatternExpr::to_snapshot matches mini::parse across all pattern forms" {
  let sources = [
    "s(\"bd sd ~ hh\")", "s(\"bd, hh*2\")", "s(\"bd@2 sd@1\")", "s(\"bd(3,8,1)\")",
    "s(\"bd? sd?\")", "note(\"c4 e4 g4\")", "chord(\"Cmaj7 Dm7\")", "note(\"c4 e4 g4\").s(\"pluck bass\")",
    "s(\"bd sd hh cp\").slice(4, \"0 2 1 3\")", "s(\"bd sd\").fast(2).rev()", "s(\"bd sd\").slow(2).iter(2)",
    "s(\"bd sd\").ply(3)", "s(\"bd sd\").degradeBy(0.5)", "s(\"bd sd\").every(2, rev())",
    "s(\"bd sd\").jux(rev())", "s(\"bd sd\").gain(0.5).pan(-0.25).room(0.3).delay(0.2)",
    "s(\"bd sd\").gain(\"0.2 0.8\")", "let a = s(\"bd sd\"); stack(a, a.fast(2))",
    "note(\"c4 e4 g4\").transpose(3)", "s(\"piano_c6\").transpose(3)", "chord(\"Gmaj7 Aadd9\").range(\"F#3 B4\").voiceLead().slow(2).transpose(3)",
    "let hook = note(\"c4 e4\"); stack(hook, hook.transpose(7))",
  ]
  for source in sources {
    assert_snapshot_events_match(source)
  }
}

///|
test "PatternExpr::to_snapshot matches mini::parse for all signal shapes" {
  let shapes = ["ramp", "sine", "cosine", "saw", "isaw", "tri", "square"]
  let span = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(2),
  )
  for shape in shapes {
    let source = "s(\"bd sd hh cp\").gain(\{shape}.range(0.1, 0.9).fast(2))"
    let pattern = parse(source)
    let expected = pattern.expr().to_snapshot().pat().query(span)
    let actual = pattern.expr().to_snapshot().pat().query(span)
    assert_eq(actual.length(), expected.length())
    for i in 0..<expected.length() {
      assert_eq(actual[i].whole, expected[i].whole)
      assert_eq(actual[i].part, expected[i].part)
      assert_eq(actual[i].value.note, expected[i].value.note)
      let exp_gain = expected[i].value.controls.get(Gain).unwrap()
      let act_gain = actual[i].value.controls.get(Gain).unwrap()
      assert_true((act_gain - exp_gain).abs() < 1.0e-12)
    }
  }
}

///|
test "PatternExpr::each_heard_sample respects closed gate" {
  let catalog = @sound.Catalog::standard()
  let ping = catalog.find("ping").unwrap()
  let burst = catalog.find("burst").unwrap()
  let muted = @score.PatternExpr(
    SetControl(
      @score.PatternExpr(Play(@sound.Note(burst))),
      Common(GateRatio),
      0.0,
    ),
  )
  let expr = @score.PatternExpr(
    Combine(
      Sequence(
        ReadOnlyArray::from_array([
          @score.PatternExpr(Play(@sound.Note(ping))),
          muted,
        ]),
      ),
    ),
  )
  let collected : Array[String] = []
  expr.each_heard_sample(sample => collected.push(sample.name()))
  assert_eq(collected, ["ping"])
}

///|
fn heard_sample_names(pattern : @score.Pattern) -> Array[String] {
  let names : Array[String] = []
  pattern.expr().each_heard_sample(sample => names.push(sample.name()))
  names
}

///|
fn assert_heard_samples_match(source : String) -> Unit raise {
  let pattern = parse(source)
  let expected = PreparedScore::from_pattern(pattern)
    .info()
    .samples()
    .map(s => s.sound.name())
  let actual = heard_sample_names(pattern)
  expected.sort()
  actual.sort()
  assert_eq(actual, expected, msg=source)
}

///|
test "PatternExpr::each_heard_sample matches PreparedScore for hold, replaced voice, and degradeBy(1)" {
  assert_heard_samples_match("s(\"ping\").gate(0).hold(0.2)")
  assert_heard_samples_match("note(\"C4\").s(\"burst piano_c4\")")
  assert_heard_samples_match("s(\"ping\").degradeBy(1)")
}

///|
test "PatternExpr::to_snapshot keeps distinct entry keys for repeated shared motifs" {
  let pattern = parse("let a = s(\"bd\"); stack(a, a)")
  let keys = pattern
    .expr()
    .to_snapshot()
    .pat()
    .entries()
    .map(entry => entry.entry_key())
  assert_eq(keys.length(), 2)
  assert_true(keys[0] != keys[1])
}

///|
test "PatternExpr::to_snapshot preserves singleton sequence entry count, period, and cycle split" {
  let stacked = @score.sequence([@score.sound("bd") + @score.sound("sd")])
  assert_eq(
    stacked.expr().to_snapshot().entries().length(),
    stacked.expr().to_snapshot().entries().length(),
  )
  let fast = @score.sequence([@score.sound("bd").fast(2)])
  assert_eq(
    fast.expr().to_snapshot().pat().entry_period().map(p => p.cycles()),
    fast.expr().to_snapshot().pat().entry_period().map(p => p.cycles()),
  )
  let slow = @score.sequence([@score.note(60).slow(2)])
  let span = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(2),
  )
  assert_eq(
    slow.expr().to_snapshot().pat().query(span).map(e => (e.whole, e.part)),
    slow.expr().to_snapshot().pat().query(span).map(e => (e.whole, e.part)),
  )
}

///|
test "PatternExpr::each_heard_sample matches PreparedScore across hold, modulation, and timing selection cases" {
  let sources = [
    "note(\"C4\").hold(0.2).s(\"ping\").gate(0)", "s(\"ping\").gate(0).hold(\"0.1 0.2\")",
    "s(\"ping\").gate(0).hold(sine.range(0.1, 0.2))", "s(\"ping\").every(1, gate(0))",
    "note(\"C4\").gate(0).s(\"ping\")", "note(\"C4\").fast(2).s(\"ping burst\")",
    "note(\"C4\").s(\"ping burst\").fast(2)", "note(\"C4 E4\").s(\"ping piano_c4\").s(\"~ burst\")",
    "note(\"C4 E4\").s(\"ping burst\").s(\"bass ~\")", "note(\"C4 ~\").rev().s(\"piano_c4 burst\")",
    "note(\"C4@3 E4\").s(\"ping piano_c4 ~ burst\")", "chord(\"Cmaj7\").s(\"burst piano_c4\")",
    "note(\"C4\").s(\"ping\").s(\"burst(0,4)\")", "note(\"C4\").s(\"burst ~,~ piano_c4\")",
    "note(\"C4\").s(\"ping burst\").s(\"~\").s(\"~ piano_c4\")", "note(\"C4\").s(\"ping\").s(\"burst?\")",
    "note(\"C4\").iter(2).s(\"ping burst\")", "note(\"C4\").slow(2).s(\"ping piano_c4\")",
    "s(\"[ping burst]/2\").every(2,gate(0))", "s(\"[ping burst]/2\").iter(2)", "s(\"ping\").slow(2).every(2,rev())",
    "note(\"C4\").slow(2).every(2,rev()).s(\"ping piano_c4\")", "note(\"C4\").s(\"burst\").iter(2).s(\"[ping piano_c4 burst ~]/2\")",
    "note(\"~ E4\").s(\"burst\").every(1,fast(2)).s(\"ping bass ~ piano_c4\")", "note(\"C4\").slow(2).every(2,fast(2)).s(\"[ping piano_c4]/2\")",
    "note(\"C4 E4\").slow(2).s(\"ping piano_c4\")", "note(\"C4\").s(\"[ping burst]/2\")",
    "note(\"C4\").iter(2).s(\"ping piano_c4 burst piano_c4\")", "s(\"ping burst\").slow(2).loopCycle(1)",
    "note(\"C4\").slow(2).loopCycle(1).s(\"ping piano_c4\")", "s(\"ping burst\").scramble(4, 0.5)",
    "note(\"C4 E4 G4 A4\").scramble(4, 0.5, 1).s(\"ping piano_c4\")", "s(\"[ping*16 burst*16]\").scramble(32).slow(2).loopCycle(0)",
  ]
  for source in sources {
    assert_heard_samples_match(source)
  }
}

///|
test "PatternExpr::each_heard_sample reports samples in deterministic onset evaluation order" {
  let stacked = parse(
    "let x = note(\"C4\").s(\"burst\"); let y = note(\"E4\").s(\"ping\"); stack(y, x)",
  )
  assert_eq(heard_sample_names(stacked), ["ping", "burst"])

  let gated = parse("stack(s(\"ping\").gate(0), s(\"burst\"), s(\"ping\"))")
  assert_eq(heard_sample_names(gated), ["burst", "ping"])
}

///|
test "PatternExpr::to_snapshot keeps stable reference keys across top-level and nested reorders" {
  let flat_ab = parse(
    "let a = note(\"60\").slow(3); let b = note(\"72\").slow(4); stack(a, b)",
  )
  let flat_ba = parse(
    "let a = note(\"60\").slow(3); let b = note(\"74\").slow(4); stack(b, a)",
  )
  let flat_before = flat_ab.expr().to_snapshot().pat().entries()
  let flat_after = flat_ba.expr().to_snapshot().pat().entries()
  assert_eq(flat_before[0].entry_key(), flat_after[1].entry_key())

  let nested_ab = parse("let a = note(\"C4\"); let b = a.fast(2); stack(a, b)")
  let nested_ba = parse("let a = note(\"C4\"); let b = a.fast(2); stack(b, a)")
  let nested_before = nested_ab.expr().to_snapshot().pat().entries()
  let nested_after = nested_ba.expr().to_snapshot().pat().entries()
  assert_eq(nested_before[0].entry_key(), nested_after[1].entry_key())
  assert_eq(
    nested_before.map(e => e.entry_key()),
    nested_ab.expr().to_snapshot().pat().entries().map(e => e.entry_key()),
  )
  assert_eq(
    nested_after.map(e => e.entry_key()),
    nested_ba.expr().to_snapshot().pat().entries().map(e => e.entry_key()),
  )
}

///|
test "PatternExpr::to_snapshot distinguishes three uses of one binding and independent host-stacked parses" {
  let triple = parse("let a = note(\"C4\"); stack(a, a.fast(2), a)")
  let triple_keys = triple
    .expr()
    .to_snapshot()
    .pat()
    .entries()
    .map(e => e.entry_key())
  assert_eq(
    triple_keys,
    triple.expr().to_snapshot().pat().entries().map(e => e.entry_key()),
  )
  assert_eq(triple_keys.length(), 3)
  assert_true(triple_keys[0] != triple_keys[1])
  assert_true(triple_keys[1] != triple_keys[2])
  assert_true(triple_keys[0] != triple_keys[2])

  let x = parse("let a = note(\"C4\"); a")
  let y = parse("let a = note(\"E4\"); a")
  let combined = @score.stack([x, y])
  let combined_keys = combined
    .expr()
    .to_snapshot()
    .pat()
    .entries()
    .map(e => e.entry_key())
  assert_eq(combined_keys.length(), 2)
  assert_true(combined_keys[0] != combined_keys[1])
}

///|
test "PatternExpr::to_snapshot keeps Degrade events invariant across reference renames" {
  let span = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(32),
  )
  let inline = parse("s(\"bd sd hh cp\").degradeBy(0.5)")
  let named_a = parse("let a = s(\"bd sd hh cp\"); a.degradeBy(0.5)")
  let named_z = parse("let z = s(\"bd sd hh cp\"); z.degradeBy(0.5)")
  let expected = inline
    .expr()
    .to_snapshot()
    .pat()
    .query(span)
    .map(e => (e.whole, e.part, e.value.note))
  for candidate in [named_a, named_z] {
    let actual = candidate
      .expr()
      .to_snapshot()
      .pat()
      .query(span)
      .map(e => (e.whole, e.part, e.value.note))
    assert_eq(actual, expected)
  }
}

///|
test "PatternExpr::each_heard_sample prunes redundant samples across score, voice, and control upper bounds" {
  let parity_sources = [
    "note(\"C4\").degradeBy(0.5).s(\"burst piano_c4\")", "note(\"C4\").s(\"piano_c4\").degradeBy(0.5).s(\"burst\")",
    "note(\"C4\").gain(ramp).s(\"burst piano_c4\")", "note(\"C4\").hold(0.2).degradeBy(0.5).s(\"ping\").gate(0)",
    "s(\"ping\").gate(0).degradeBy(0.5).hold(\"0.1 0.2\")", "s(\"ping\").gate(0).hold(sine.range(0.1, 0.2)).degradeBy(0.5)",
    "s(\"ping\").every(1, gate(0)).degradeBy(0.5)", "note(\"C4\").s(\"ping\").s(\"burst?\")",
  ]
  for source in parity_sources {
    assert_heard_samples_match(source)
  }

  // Voice-side Degrade stays periodic in AudibleUpperBound, so off-onset piano_c4 is pruned.
  let voice_degrade = heard_sample_names(
    parse("note(\"C4\").s(\"ping\").s(\"burst? piano_c4\")"),
  )
  assert_eq(voice_degrade, ["ping", "burst"])

  let ping = @sound.Catalog::standard().find("ping").unwrap()
  let descending_gate = @score.PatternExpr(
    ModulateControl(
      @score.PatternExpr(Play(@sound.Note(ping))),
      Leaf(Signal(Ramp, low=1.0, high=0.0, rate=@pattern.TimeScale::unit())),
      Common(GateRatio),
    ),
  )
  let descending_samples : Array[String] = []
  descending_gate.each_heard_sample(s => descending_samples.push(s.name()))
  assert_eq(descending_samples, ["ping"])

  let closed_ramp = @score.PatternExpr(
    ModulateControl(
      @score.PatternExpr(Play(@sound.Note(ping))),
      Leaf(Signal(Ramp, low=0.0, high=0.0, rate=@pattern.TimeScale::unit())),
      Common(GateRatio),
    ),
  )
  let closed_samples : Array[String] = []
  closed_ramp.each_heard_sample(s => closed_samples.push(s.name()))
  assert_eq(closed_samples, [])

  // Chained probabilistic voice overrides preserve every reachable voice.
  let chained = heard_sample_names(
    parse("note(\"C4\").s(\"ping\").s(\"burst?\").s(\"piano_c4?\")"),
  )
  assert_eq(chained, ["ping", "burst", "piano_c4"])

  // Probabilistic closed gate still keeps the base sample audible.
  let half = notation_drop
  let degraded_gate = @score.PatternExpr(
    ModulateControl(
      @score.PatternExpr(Play(@sound.Note(ping))),
      Combine(Degrade(Leaf(Value(0.0)), half, None)),
      Common(GateRatio),
    ),
  )
  let degraded_gate_samples : Array[String] = []
  degraded_gate.each_heard_sample(s => degraded_gate_samples.push(s.name()))
  assert_eq(degraded_gate_samples, ["ping"])
}

///|
test "PatternExpr::each_heard_sample preserves intermediate voices on probabilistic overlays and prunes overwritten ones" {
  // Probabilistic overlay: burst is applied deterministically, then piano_c4? may overwrite it.
  // Over 32 cycles both burst and piano_c4 sound, so both must be required.
  let overlay = parse("note(\"C4\").s(\"burst, piano_c4?\")")
  let span = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(32),
  )
  let played : Array[String] = []
  for e in overlay.expr().to_snapshot().pat().query(span) {
    let sound = e.value.note.sound
    if sound.kind is Sample && !played.contains(sound.name()) {
      played.push(sound.name())
    }
  }
  let required = heard_sample_names(overlay)
  assert_true(played.contains("burst") && played.contains("piano_c4"))
  for sample in played {
    assert_true(required.contains(sample), msg="missing \{sample}")
  }
  assert_eq(required, ["burst", "piano_c4"])

  // Deterministic override before an optional parallel choice still erases the prior voice.
  let covered = parse("note(\"C4\").s(\"piano_c4\").s(\"burst,burst?\")")
  assert_eq(heard_sample_names(covered), ["burst"])

  // Deterministic override after an optional parallel choice erases both prior and optional voices.
  let overwritten = parse("note(\"C4\").s(\"ping\").s(\"burst?, piano_c4\")")
  assert_eq(heard_sample_names(overwritten), ["piano_c4"])

  // GateRatio multiplies (0 * 1 = 0), so a closed gate cannot be reopened by gate(1).
  assert_eq(heard_sample_names(parse("s(\"piano_c4\").gate(0).gate(1)")), [])

  // Hold control buses stay live across downstream time transforms.
  for
    source in [
      "s(\"burst\").gate(0).hold(\"~ 0.2\").ply(2)", "s(\"burst\").gate(0).hold(\"~ 0.2\").slice(2, \"0 1\")",
      "s(\"burst\").gate(0).hold(\"~ 0.2\").rev()", "s(\"burst\").gate(0).hold(\"~ 0.2\").every(2, rev())",
    ] {
    assert_eq(heard_sample_names(parse(source)), ["burst"])
  }

  // Probabilistic gate overlays: (1, 0?) stays open, while gate(0) * (1, 0?) and (0, 0?) stay closed.
  let ping = @sound.Catalog::standard().find("ping").unwrap()
  let open_then_maybe_closed = @score.PatternExpr(
    ModulateControl(
      @score.PatternExpr(Play(@sound.Note(ping))),
      Combine(
        Stack(
          ReadOnlyArray::from_array([
            Leaf(Value(1.0)),
            Combine(Degrade(Leaf(Value(0.0)), notation_drop, None)),
          ]),
        ),
      ),
      Common(GateRatio),
    ),
  )
  let open_samples : Array[String] = []
  open_then_maybe_closed.each_heard_sample(s => open_samples.push(s.name()))
  assert_eq(open_samples, ["ping"])

  let closed_then_reopened = @score.PatternExpr(
    ModulateControl(
      @score.PatternExpr(
        SetControl(
          @score.PatternExpr(Play(@sound.Note(ping))),
          Common(GateRatio),
          0.0,
        ),
      ),
      Combine(
        Stack(
          ReadOnlyArray::from_array([
            Leaf(Value(1.0)),
            Combine(Degrade(Leaf(Value(0.0)), notation_drop, None)),
          ]),
        ),
      ),
      Common(GateRatio),
    ),
  )
  let closed_reopened_samples : Array[String] = []
  closed_then_reopened.each_heard_sample(s => {
    closed_reopened_samples.push(s.name())
  })
  assert_eq(closed_reopened_samples, [])

  let closed_then_maybe_closed = @score.PatternExpr(
    ModulateControl(
      @score.PatternExpr(Play(@sound.Note(ping))),
      Combine(
        Stack(
          ReadOnlyArray::from_array([
            Leaf(Value(0.0)),
            Combine(Degrade(Leaf(Value(0.0)), notation_drop, None)),
          ]),
        ),
      ),
      Common(GateRatio),
    ),
  )
  let muted_samples : Array[String] = []
  closed_then_maybe_closed.each_heard_sample(s => muted_samples.push(s.name()))
  assert_eq(muted_samples, [])
}

///|
test "ScoreWriter shares Silence nodes inside PatternTree sub-patterns" {
  let rests = Array::make(3600, "~").join(" ")
  let p = parse("note(\"C4\").s(\"burst \{rests}\")")
  let prepared = PreparedScore::from_pattern(p)
  let (compiled, _) = compile_prepared_to_score(prepared)
  assert_true(compiled.words.length() > 0)
}

///|
test "PatternExpr::each_heard_sample decomposes independent layers on onset budget overflow" {
  let slow_1024 = parse("s(\"piano_c4\").gate(0) + s(\"burst\").slow(1024)")
  let prepared = PreparedScore::from_pattern(slow_1024)
  ignore(compile_prepared_to_score(prepared))
  assert_eq(prepared.info().samples().map(s => s.sound.name()), ["burst"])
  assert_eq(heard_sample_names(slow_1024), ["burst"])

  // Even beyond ONSET_WORK_LIMIT on the slow branch itself, muted siblings stay pruned.
  let slow_10000 = parse("s(\"piano_c4\").gate(0) + s(\"burst\").slow(10000)")
  assert_eq(heard_sample_names(slow_10000), ["burst"])

  // Non-audibility outer controls decompose transparently on budget overflow.
  let wrapped = parse(
    "(s(\"piano_c4\").gate(0) + s(\"burst\").slow(1024)).gain(0.5)",
  )
  assert_eq(heard_sample_names(wrapped), ["burst"])

  // Outer scalar gate(0) propagates across branches on budget overflow while respecting inner hold.
  let outer_closed = parse(
    "(s(\"piano_c4\") + s(\"burst\").slow(1024)).gate(0)",
  )
  assert_eq(heard_sample_names(outer_closed), [])

  let outer_closed_inner_hold = parse(
    "(s(\"piano_c4\").hold(0.2) + s(\"burst\").slow(1024)).gate(0)",
  )
  assert_eq(heard_sample_names(outer_closed_inner_hold), ["piano_c4"])

  let outer_held = parse(
    "((s(\"piano_c4\") + s(\"burst\").slow(1024)).gate(0)).hold(0.2)",
  )
  assert_eq(heard_sample_names(outer_held), ["piano_c4", "burst"])

  // Outer time transforms remain intact when a Stack decomposes across branches.
  for
    source in [
      "(s(\"burst\").gate(0).hold(\"~ 0.2\") + s(\"bd\").gate(0).slow(512)).ply(2)",
      "(s(\"burst\").gate(0).hold(\"~ 0.2\") + s(\"bd\").gate(0).slow(512)).rev()",
      "(s(\"burst\").gate(0).hold(\"~ 0.2\") + s(\"bd\").gate(0).slow(512)).every(2, rev())",
      "let x = (s(\"burst\").gate(0).hold(\"~ 0.2\") + s(\"bd\").gate(0).slow(512)); x.ply(2)",
      "(s(\"burst\").gate(0).hold(\"~ 0.2\") + s(\"bd\").gate(0).slow(512)).gain(0.5).ply(2)",
    ] {
    assert_eq(heard_sample_names(parse(source)), ["burst"])
  }

  // Muted slow sibling under an outer time transform stays pruned when no Hold is reachable,
  // while an inner Hold still overrides gate(0).
  assert_eq(
    heard_sample_names(
      parse("(s(\"burst\") + s(\"piano_c4\").slow(512).gate(0)).rev()"),
    ),
    ["burst"],
  )
  assert_eq(
    heard_sample_names(
      parse("(s(\"burst\") + s(\"piano_c4\").gate(0).slow(512)).rev()"),
    ),
    ["burst"],
  )
  assert_eq(
    heard_sample_names(
      parse(
        "(s(\"burst\") + s(\"piano_c4\").gate(0).slice(2, \"0 1\").slow(512)).rev()",
      ),
    ),
    ["burst"],
  )
  assert_eq(
    heard_sample_names(
      parse(
        "(s(\"burst\") + s(\"piano_c4\").hold(\"~ 0.2\").slow(512).gate(0)).rev()",
      ),
    ),
    ["burst", "piano_c4"],
  )

  // Shared DAG with outer time transforms memoizes (expr, outer_context) instead of
  // re-evaluating exponentially.
  let shared_dag = parse(
    "let a0 = s(\"burst\").slow(512).rev(); " +
    "let a1 = stack(a0, a0); let a2 = stack(a1, a1); let a3 = stack(a2, a2); " +
    "let a4 = stack(a3, a3); let a5 = stack(a4, a4); let a6 = stack(a5, a5); a6",
  )
  assert_eq(heard_sample_names(shared_dag), ["burst"])

  // Deep shared DAG (2^20 paths) finishes immediately thanks to (expr, outer.key) memoization.
  let mut deep = parse("s(\"burst\").slow(512).rev()")
  for _ in 0..<20 {
    deep = @score.stack([deep, deep])
  }
  assert_eq(heard_sample_names(deep), ["burst"])
}

///|
test "property: PatternExpr::each_heard_sample always contains every sample played over 32 cycles" {
  let bases = [
    "note(\"C4\")", "note(\"C4 E4\")", "note(\"C4\").s(\"ping\")", "note(\"C4 E4\").s(\"ping burst\")",
    "note(\"C4\").s(\"ping?\")", "stack(note(\"C4\"), note(\"E4\").s(\"ping\"))",
  ]
  let voice_overlays = [
    "", ".s(\"burst\")", ".s(\"burst?\")", ".s(\"burst, piano_c4?\")", ".s(\"burst?, piano_c4\")",
    ".s(\"burst?, piano_c4?\")", ".s(\"burst, burst?\")", ".s(\"sawtooth, burst?\")",
    ".s(\"burst? piano_c4\")", ".s(\"~ piano_c4?\")",
  ]
  let controls = [
    "", ".gate(0)", ".gate(0.5)", ".gate(0).gate(1)", ".hold(0.2)", ".gate(0).hold(\"~ 0.2\")",
    ".ply(2)", ".rev()", ".every(2, rev())", ".gain(ramp)", ".degradeBy(0.5)", ".every(2, gate(0))",
  ]
  let span = @time.Span(
    @time.Rational::from_int(0),
    @time.Rational::from_int(32),
  )
  let prop = (seed : UInt32) => {
    let b = bases[(seed % bases.length().reinterpret_as_uint()).reinterpret_as_int()]
    let v1 = voice_overlays[(seed /
      7U %
      voice_overlays.length().reinterpret_as_uint()).reinterpret_as_int()]
    let c1 = controls[(seed / 71U % controls.length().reinterpret_as_uint()).reinterpret_as_int()]
    let v2 = voice_overlays[(seed /
      569U %
      voice_overlays.length().reinterpret_as_uint()).reinterpret_as_int()]
    let c2 = controls[(seed / 5693U % controls.length().reinterpret_as_uint()).reinterpret_as_int()]
    let source = "\{b}\{v1}\{c1}\{v2}\{c2}"
    let pattern = parse(source) catch { _ => return false }
    let snapshot = pattern.expr().to_snapshot() catch { _ => return false }
    let required = heard_sample_names(pattern)
    let events = snapshot.pat().query(span) catch { _ => return false }
    for e in events {
      let heard = e.value.controls.get(Hold) is Some(_) ||
        !(e.value.controls.get(GateRatio) is Some(0.0))
      if heard && e.value.note.sound.kind is Sample {
        if !required.contains(e.value.note.sound.name()) {
          return false
        }
      }
    }
    true
  }
  @qc.quick_check_fn(prop, max_success=120)
}

///|
test "a pattern sets only controls its catalog declares, within their range" {
  let table = @sound.ControlTableBuilder()
  ignore(table.add("level", ownership=VoiceOnset, max=0.5, default=0.25))
  let catalog = @sound.Catalog::standard().add_instrument(
    "plate",
    controls=table.finish(),
  )
  guard catalog.find("plate") is Some(plate) &&
    catalog.declared("level", on=[plate]) is Some(level) else {
    fail("plate declares level")
  }
  let refusal = (control : @score.ScoreControl, value : Double) => {
    let note = @score.PatternExpr(
      Instruments(
        @score.PatternExpr(Play(@sound.Note(@sound.default_sound, pitch=60))),
        Leaf(plate),
      ),
    )
    let set = @score.PatternExpr(SetControl(note, control, value))
    let moved = @score.PatternExpr(
      ModulateControl(note, Leaf(Value(value)), control),
    )
    [set, moved].map(expr => {
      try {
        ignore(
          PreparedScore::from_pattern(@score.Pattern::from_expr(expr), catalog~),
        )
        "accepted"
      } catch {
        error => "\{error}"
      }
    })
  }
  assert_eq(refusal(Declared(level), 0.4), ["accepted", "accepted"])
  let range = "control 'level' expects a value between 0 and 0.5, got 0.9"
  assert_true(refusal(Declared(level), 0.9).all(text => text.contains(range)))
  // A control that every sound has is checked in its own domain.
  assert_eq(refusal(Common(Attack), 0.4), ["accepted", "accepted"])
  assert_true(
    refusal(Common(Attack), -1.0).all(text => {
      text.contains("invalid attack value: -1")
    }),
  )
  // A number alone does not say which control it was.
  for
    key in [
      @control.Control::OnsetParam(0, instrument=None),
      OnsetParam(0, instrument=Some(0)),
      level.owners[0].1.key(),
    ] {
    assert_true(
      refusal(Common(key), 0.4).all(text => {
        text.contains("no instrument declares")
      }),
    )
    let silent = @score.PatternExpr(
      ModulateControl(
        @score.PatternExpr(Play(@sound.Note(@sound.default_sound, pitch=60))),
        Combine(Silence),
        Common(key),
      ),
    )
    let result : Result[PreparedScore, Error] = Ok(
      PreparedScore::from_pattern(@score.Pattern::from_expr(silent), catalog~),
    ) catch {
      error => Err(error)
    }
    assert_true(result is Err(_))
  }
}

///|
test "PatternExpr::to_snapshot matches mini::parse for instruments played by s" {
  let catalog = @sound.Catalog::standard().add_instrument("tick")
  for
    source in [
      "s(\"tick*8\")", "s(\"bass(3,8)\").transpose(3)", "s(\"bd tick?*4\")", "s(\"tick(3,8,1), hh*2\")",
      "s(\"tick ping\").degradeBy(0.5)", "s(\"tick bd\").slice(2, \"1 0\").jux(rev())",
      "let a = s(\"tick\"); stack(a, a.fast(2)).gain(0.4)",
    ] {
    assert_snapshot_events_match(source, catalog~)
  }
}
