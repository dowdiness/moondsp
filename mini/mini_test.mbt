///|
test "parse s(\"cp oh\") cross-pool drum sequence" {
  let pat = @mini.parse("s(\"cp oh\")")
  let events = pat.events()
  inspect(events.length(), content="2")
  assert_eq(drum_of(events[0].value), Some("cp"))
  assert_eq(events[0].value.controls.entries(), Map([]))
  assert_eq(drum_of(events[1].value), Some("oh"))
  assert_eq(events[1].value.controls.entries(), Map([]))
}

///|
test "relative durations distribute exact sequence timing" {
  let pat = @mini.parse("note(\"C4@2 Eb4 F4\")")
  let events = pat.events()
  assert_eq(events.length(), 3)
  assert_eq(events[0].whole.unwrap().begin, @time.Rational::from_int(0))
  assert_eq(events[0].whole.unwrap().end_, @time.Rational(1L, 2L))
  assert_eq(events[0].part.begin, @time.Rational::from_int(0))
  assert_eq(events[0].part.end_, @time.Rational(1L, 2L))
  assert_eq(events[1].whole.unwrap().begin, @time.Rational(1L, 2L))
  assert_eq(events[1].whole.unwrap().end_, @time.Rational(3L, 4L))
  assert_eq(events[2].whole.unwrap().begin, @time.Rational(3L, 4L))
  assert_eq(events[2].whole.unwrap().end_, @time.Rational::from_int(1))

  let clipped = pat.events(
    during=@pattern.TimeSpan(@time.Rational(1L, 4L), @time.Rational(3L, 8L)),
  )
  assert_eq(clipped.length(), 1)
  assert_eq(clipped[0].whole.unwrap().begin, @time.Rational::from_int(0))
  assert_eq(clipped[0].whole.unwrap().end_, @time.Rational(1L, 2L))
  assert_eq(clipped[0].part.begin, @time.Rational(1L, 4L))
  assert_eq(clipped[0].part.end_, @time.Rational(3L, 8L))

  let drum_events = @mini.parse("s(\"bd ~@2 sd\")").events()
  assert_eq(drum_events.length(), 2)
  assert_eq(drum_events[0].whole.unwrap().end_, @time.Rational(1L, 4L))
  assert_eq(drum_events[1].whole.unwrap().begin, @time.Rational(3L, 4L))

  let chord_events = @mini.parse("chord(\"C@2 G\")").events()
  assert_eq(chord_events.length(), 6)
  assert_eq(chord_events[0].whole.unwrap().end_, @time.Rational(2L, 3L))
  assert_eq(chord_events[3].whole.unwrap().begin, @time.Rational(2L, 3L))

  let grouped = @mini.parse("note(\"[C4 E4]@2 G4\")").events()
  assert_eq(grouped.length(), 3)
  assert_eq(grouped[0].whole.unwrap().begin, @time.Rational::from_int(0))
  assert_eq(grouped[0].whole.unwrap().end_, @time.Rational(1L, 3L))
  assert_eq(grouped[1].whole.unwrap().begin, @time.Rational(1L, 3L))
  assert_eq(grouped[1].whole.unwrap().end_, @time.Rational(2L, 3L))
  assert_eq(grouped[2].whole.unwrap().begin, @time.Rational(2L, 3L))

  let repeated = @mini.parse("note(\"C4@2*2 Eb4\")").events()
  assert_eq(repeated.length(), 3)
  assert_eq(repeated[0].whole.unwrap().end_, @time.Rational(1L, 3L))
  assert_eq(repeated[1].whole.unwrap().begin, @time.Rational(1L, 3L))
  assert_eq(repeated[1].whole.unwrap().end_, @time.Rational(2L, 3L))
  assert_eq(repeated[2].whole.unwrap().begin, @time.Rational(2L, 3L))
}

///|
test "relative duration weights reject invalid values and excessive sums" {
  for
    source in [
      "note(\"C4@0\")", "note(\"C4@-1\")", "note(\"C4@17\")", "note(\"C4@999999999999999999999999999999999999\")",
    ] {
    assert_true(try_parse(source) is Err(_))
  }
  // The sum is a rule of the language: the step that goes over is a mistake.
  let sixteen_full_steps = "note(\"C4@16 D4@16 E4@16 F4@16 G4@16 A4@16 B4@16 C5@16 D5@16 E5@16 F5@16 G5@16 A5@16 B5@16 C6@16 D6@16 "
  let source = sixteen_full_steps + "E6@16\")"
  guard compile_text(source) is Err(Mistake(at, _)) else {
    fail("expected a mistake")
  }
  assert_eq(at, sixteen_full_steps.length())
  assert_true(try_parse(source) is Err(_))
}

///|
test "unweighted sequence timing remains equal-slot" {
  let events = @mini.parse("note(\"C4 Eb4 F4\")").events()
  assert_eq(events.length(), 3)
  assert_eq(events[0].whole.unwrap().end_, @time.Rational(1L, 3L))
  assert_eq(events[1].whole.unwrap().begin, @time.Rational(1L, 3L))
  assert_eq(events[1].whole.unwrap().end_, @time.Rational(2L, 3L))
  assert_eq(events[2].whole.unwrap().begin, @time.Rational(2L, 3L))
}

///|
test "rest atoms reserve their notation slots without emitting events" {
  let sound_events = @mini.parse("s(\"bd ~ sd ~\")").events()
  assert_eq(sound_events.length(), 2)
  assert_eq(sound_events[0].whole.unwrap().begin, @time.Rational(0L, 1L))
  assert_eq(sound_events[1].whole.unwrap().begin, @time.Rational(1L, 2L))
  let note_events = @mini.parse("note(\"C4 ~ E4 ~\")").events()
  assert_eq(note_events.length(), 2)
  assert_eq(note_events[1].whole.unwrap().begin, @time.Rational(1L, 2L))
  let chord_events = @mini.parse("chord(\"C ~ G\")").events()
  assert_eq(chord_events.length(), 6)
  assert_eq(chord_events[3].whole.unwrap().begin, @time.Rational(2L, 3L))
  let doc = @mini.parse_doc("note(\"C4 ~ E4 ~\")")
  assert_true(doc.contains_node(pid("mini:rest:_x126_:0")))
  assert_true(doc.contains_node(pid("mini:rest:_x126_:1")))
}

///|
test "parse preserves rest timing and source identity" {
  let phrase = @mini.parse("note(\"C4 ~ E4 ~\")")
  assert_true(
    phrase.snapshot().pat().entry_period().map(p => p.cycles()) ==
    Some(@time.Rational::from_int(1)),
  )
  let events = phrase.events()
  assert_eq(events.length(), 2)
  assert_eq(events[1].whole.unwrap().begin, @time.Rational(1L, 2L))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv enum GateNoteSeq {
  One
  Two
  Three
  Four
  Five
}

///|
fn GateNoteSeq::spec(self : GateNoteSeq) -> (String, Int64) {
  match self {
    One => ("C4", 1L)
    Two => ("C4 D4", 2L)
    Three => ("C4 D4 E4", 3L)
    Four => ("C4 D4 E4 G4", 4L)
    Five => ("C4 D4 E4 F4 G4", 5L)
  }
}

///|
#derive(Debug)
priv struct GateRatioVal(Double)

///|
impl @cqc.Arbitrary for GateRatioVal with fn arbitrary(size, rs) {
  @cqc.frequency([
    (1, @cqc.pure(GateRatioVal(0.0))),
    (1, @cqc.pure(GateRatioVal(1.0))),
    (
      6,
      @cqc.int_range(1, 999_999, inclusive=true).map(k => {
        GateRatioVal(k.to_double() / 1_000_000.0)
      }),
    ),
  ]).run(size, rs)
}

///|
impl @cqc.Shrink for GateRatioVal with fn shrink(self) {
  @cqc.Shrink::shrink(self.0)
  .filter(v => v >= 0.0 && v <= 1.0)
  .map(v => GateRatioVal(v))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct GateControlCase {
  seq : GateNoteSeq
  gate1 : GateRatioVal
  gate2 : GateRatioVal
}

///|
test "gate preserves exact decimals, multiplies when chained, and leaves TimeSpan boundaries intact" {
  @cqc.check(
    (c : GateControlCase) => {
      let (seq, note_count) = c.seq.spec()
      let g1 = c.gate1.0
      let g2 = c.gate2.0
      let events = @mini.parse("note(\"\{seq}\").gate(\{g1})").events()
      assert_eq(events.length(), note_count.to_int())
      for i in 0..<note_count.to_int() {
        assert_eq(
          events[i].whole.unwrap().begin,
          @time.Rational(i.to_int64(), note_count),
        )
        assert_eq(
          events[i].whole.unwrap().end_,
          @time.Rational((i + 1).to_int64(), note_count),
        )
        let actual = events[i].value.controls.get(GateRatio).unwrap()
        assert_true((actual - g1).abs() < 1.0e-12)
      }
      let chained = @mini.parse("note(\"\{seq}\").gate(\{g1}).gate(\{g2})").events()
      assert_eq(chained.length(), note_count.to_int())
      for i in 0..<note_count.to_int() {
        let actual_chained = chained[i].value.controls.get(GateRatio).unwrap()
        assert_true((actual_chained - g1 * g2).abs() < 1.0e-12)
      }
      true
    },
    observe=c => {
      [
        @cqc.classify(c.gate1.0 == 0.0 || c.gate2.0 == 0.0, "zero-gate"),
        @cqc.classify(c.gate1.0 == 1.0 || c.gate2.0 == 1.0, "unit-gate"),
        @cqc.classify(c.seq.spec().1 > 1L, "multi-note"),
      ]
    },
    counterexample_context=c => {
      let (seq, _) = c.seq.spec()
      "seq=\{seq}, gate1=\{c.gate1.0}, gate2=\{c.gate2.0}"
    },
    count=60,
  )
}

///|
test "gate rejects fractions outside zero through one" {
  for
    source in [
      "note(\"C4\").gate(-0.01)", "note(\"C4\").gate(1.01)", "note(\"C4\").gate(18446744073709551616)",
    ] {
    match try_parse(source) {
      Ok(_) => abort("expected invalid gate fraction to fail")
      Err(problem) =>
        assert_true(
          problem
          .to_string()
          .contains("gate() expects a fraction between 0 and 1"),
        )
    }
  }
}

///|
fn try_parse(input : String) -> Result[@score.Pattern, @mini.SourceProblem] {
  Ok(@mini.parse(input)) catch {
    problem => Err(problem)
  }
}

///|
fn try_parse_doc(
  input : String,
) -> Result[@pattern.PatternDoc[@score.ScoreEvent], @mini.SourceProblem] {
  Ok(@mini.parse_doc(input)) catch {
    problem => Err(problem)
  }
}

///|
fn pid(value : String) -> @identity.PatternNodeId {
  @identity.PatternNodeId::from_string(value) catch {
    _ => abort("expected valid pattern node id")
  }
}

///|
fn assert_builder_result_error(
  result : Result[@pattern.PatternDoc[@score.ScoreEvent], String],
  expected : String,
) -> Unit {
  match result {
    Err(msg) =>
      if msg != expected {
        abort("expected error '\{expected}', got '\{msg}'")
      }
    Ok(_) => abort("expected MiniDocBuilder operation to fail")
  }
}

///|
test "parse single drum sound" {
  let pat = @mini.parse("s(\"bd\")")
  let events = pat.events()
  inspect(events.length(), content="1")
  assert_eq(drum_of(events[0].value), Some("bd"))
  assert_eq(events[0].value.controls.entries(), Map([]))
}

///|
test "parse lpf and hpf methods merges cutoff and optional resonance controls" {
  let pat = @mini.parse("s(\"bd\").lpf(200, 2).hpf(40, 0.5)")
  let events = pat.events()
  inspect(events.length(), content="1")
  assert_eq(drum_of(events[0].value), Some("bd"))
  assert_eq(
    events[0].value.controls.entries(),
    Map([
      (LowpassCutoff, 200),
      (LowpassResonance, 2),
      (HighpassCutoff, 40),
      (HighpassResonance, 0.5),
    ]),
  )
}

///|
test "filter resonance accepts any finite positive value" {
  let high_q = @mini.parse("note(\"C4\").lpf(800, 64).hpf(80, 128)").events()
  assert_eq(high_q[0].value.controls.get(LowpassResonance), Some(64.0))
  assert_eq(high_q[0].value.controls.get(HighpassResonance), Some(128.0))
  for source in ["note(\"C4\").lpf(800, 0)", "note(\"C4\").hpf(80, -1)"] {
    match try_parse(source) {
      Ok(_) => abort("expected invalid filter resonance to fail")
      Err(problem) =>
        assert_true(
          problem.to_string().contains("expects finite resonance above 0"),
        )
    }
  }
}

///|
test "parse gain and pan methods merge sound controls" {
  let pat = @mini.parse("s(\"bd\").gain(0.5).pan(-0.25)")
  let events = pat.events()
  inspect(events.length(), content="1")
  assert_true(drum_of(events[0].value) == Some("bd"))
  assert_true(events[0].value.controls.get(Gain) == Some(0.5))
  assert_true(events[0].value.controls.get(Pan) == Some(-0.25))
}

///|
test "parse room method adds a shared reverb send" {
  let pat = @mini.parse("s(\"bd\").room(0.625)")
  let events = pat.events()
  inspect(events.length(), content="1")
  assert_true(drum_of(events[0].value) == Some("bd"))
  guard events[0].value.controls.get(ReverbSend) is Some(send) else {
    abort("expected room send")
  }
  assert_true((send - 0.625).abs() < 0.000001)
}

///|
test "room send must stay between zero and one" {
  for source in ["s(\"bd\").room(-0.01)", "s(\"bd\").room(1.01)"] {
    match try_parse(source) {
      Ok(_) => abort("expected invalid room send to fail")
      Err(problem) =>
        assert_true(
          problem.to_string().contains("room() expects a send between 0 and 1"),
        )
    }
  }
}

///|
test "begin, end and speed take numbers, patterns and signals in their domains" {
  for
    source in [
      "s(\"ping\").begin(0.25).end(0.75).speed(-1)", "s(\"ping*4\").begin(\"0 0.25 0.5 0.75\")",
      "note(\"C4\").s(\"ping\").speed(sine.range(0.5, 2))",
    ] {
    assert_true(try_parse(source) is Ok(_), msg=source)
  }
  for
    case in [
      ("s(\"ping\").begin(1.5)", "begin() expects a fraction between 0 and 1"),
      ("s(\"ping\").end(-0.1)", "end() expects a fraction between 0 and 1"),
      (
        "s(\"ping\").begin(sine.range(0, 2))", "begin() expects a fraction between 0 and 1",
      ),
    ] {
    match try_parse(case.0) {
      Ok(_) => fail("expected \{case.0} to fail")
      Err(problem) => {
        let message = problem.to_string()
        assert_true(message.contains(case.1), msg=message)
      }
    }
  }
}

///|
test "parse lowers mini output through PatternDoc" {
  let phrase = @mini.parse("s(\"bd sd\")")
  inspect(
    phrase.snapshot().root().value(),
    content="mini:seq:mini:sound:bd:0:mini:sound:sd:0",
  )
  let events = phrase.events()
  inspect(events.length(), content="2")
}

///|
test "parse lowers filter resonance through PatternDoc" {
  let phrase = @mini.parse("s(\"bd\").lpf(200, 2).hpf(40, 0.5)")
  inspect(
    phrase.snapshot().root().value(),
    content="mini:merge_control:mini:merge_control:mini:merge_control:mini:merge_control:mini:sound:bd:0:lpf:200:lpf_resonance:2:hpf:40:hpf_resonance:0.5",
  )
  let events = phrase.events()
  inspect(events.length(), content="1")
  assert_eq(drum_of(events[0].value), Some("bd"))
  assert_eq(
    events[0].value.controls.entries(),
    Map([
      (LowpassCutoff, 200),
      (LowpassResonance, 2),
      (HighpassCutoff, 40),
      (HighpassResonance, 0.5),
    ]),
  )
}

///|
test "parse lowers gain and pan methods through PatternDoc" {
  let phrase = @mini.parse("s(\"bd\").gain(0.5).pan(-0.25)")
  inspect(
    phrase.snapshot().root().value(),
    content="mini:merge_control:mini:merge_control:mini:sound:bd:0:gain:0.5:pan:-0.25",
  )
  let events = phrase.events()
  inspect(events.length(), content="1")
  assert_true(drum_of(events[0].value) == Some("bd"))
  assert_true(events[0].value.controls.get(Gain) == Some(0.5))
  assert_true(events[0].value.controls.get(Pan) == Some(-0.25))
}

///|
test "parse supports repeated lpf values in PatternDoc" {
  let phrase = @mini.parse("stack(s(\"bd\").lpf(200), s(\"sd\").lpf(200))")
  let events = phrase.events()
  inspect(events.length(), content="2")
  assert_true(events[0].value.controls.get(LowpassCutoff) == Some(200.0))
  assert_true(events[1].value.controls.get(LowpassCutoff) == Some(200.0))
}

///|
test "parse supports repeated hpf chain in PatternDoc" {
  let phrase = @mini.parse("s(\"bd\").hpf(200).hpf(200)")
  let events = phrase.events()
  inspect(events.length(), content="1")
  assert_true(drum_of(events[0].value) == Some("bd"))
  assert_true(events[0].value.controls.get(HighpassCutoff) == Some(200.0))
}

///|
test "parse supports repeated gain and pan values in PatternDoc" {
  let phrase = @mini.parse(
    "stack(s(\"bd\").gain(0.5).pan(-0.25), s(\"sd\").gain(0.5).pan(-0.25))",
  )
  let events = phrase.events()
  inspect(events.length(), content="2")
  for event in events {
    assert_true(event.value.controls.get(Gain) == Some(0.5))
    assert_true(event.value.controls.get(Pan) == Some(-0.25))
  }
}

///|
test "parse pan method is overridden by jux outer pan" {
  let pat = @mini.parse("s(\"bd\").pan(0.5).jux(rev())")
  let events = pat.events()
  inspect(events.length(), content="2")
  let mut pan_neg1 = 0
  let mut pan_pos1 = 0
  for event in events {
    match event.value.controls.get(Pan) {
      Some(-1.0) => pan_neg1 += 1
      Some(1.0) => pan_pos1 += 1
      _ => ()
    }
  }
  inspect(pan_neg1, content="1")
  inspect(pan_pos1, content="1")
}

///|
test "MiniDocBuilder::note_atom rejects invalid note text" {
  let builder = @mini.MiniDocBuilder()
  assert_builder_result_error(
    builder.note_atom(pid("mini:note:bad:0"), ""),
    "invalid note: '' is not a number or note name",
  )
  assert_builder_result_error(
    builder.note_atom(pid("mini:note:bad:1"), "-"),
    "invalid note: '-' is not a number or note name",
  )
  assert_builder_result_error(
    builder.note_atom(pid("mini:note:bad:2"), "60abc"),
    "invalid note: '60abc' is not a number or note name",
  )
}

///|
#derive(Debug)
priv struct MiniDocTransformCase {
  scale : Int32
  prob : Double
}

///|
impl @feat.Enumerable for MiniDocTransformCase with fn enumerate() {
  let cases : Array[MiniDocTransformCase] = []
  for scale in 1..<=4 {
    for p in 0..<10 {
      cases.push(MiniDocTransformCase::{ scale, prob: p.to_double() / 10.0, })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
test "MiniDocBuilder transforms documents it did not build" {
  @feat.small_check_error(
    (c : MiniDocTransformCase) => {
      let builder = @mini.MiniDocBuilder()
      let parsed = @mini.parse_doc("note(\"60 62\")")
      let own = builder.note_atom(pid("mini:note:64:0"), "64").unwrap()
      let fast = builder
        .fast(parsed, TimeScale(@time.Rational::from_int(c.scale)))
        .unwrap()
      let dropped = builder.degrade(fast, Probability(c.prob)).unwrap()
      let doc = builder.sequence([dropped, own]).unwrap()
      assert_true(doc.lower().pat().entries().length() > 0)
    },
    max_size=40,
  )
}

///|
test "reparsing preserves ids across whitespace edits" {
  let doc = @mini.parse_doc("s(\"bd sd\")")
  let edited = @mini.parse_doc("s(\"  bd   sd  \")")
  @debug.assert_eq(doc.root().value(), edited.root().value())
  assert_true(edited.contains_node(pid("mini:sound:bd:0")))
  assert_true(edited.contains_node(pid("mini:sound:sd:0")))
}

///|
test "reparsing lpf edit preserves sound atom id" {
  let edited = @mini.parse_doc("s(\"bd\").lpf(300)")
  assert_true(edited.contains_node(pid("mini:sound:bd:0")))
  assert_true(
    edited.contains_node(pid("mini:merge_control:mini:sound:bd:0:lpf:300")),
  )
  assert_true(
    !edited.contains_node(pid("mini:merge_control:mini:sound:bd:0:lpf:200")),
  )
  let snapshot = edited.lower()
  let events = snapshot
    .pat()
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(1),
      ),
    )
  inspect(events.length(), content="1")
  assert_true(drum_of(events[0].value) == Some("bd"))
  assert_true(events[0].value.controls.get(LowpassCutoff) == Some(300.0))
}

///|
test "reparsing gain edit preserves sound atom id" {
  let edited = @mini.parse_doc("s(\"bd\").gain(2)")
  assert_true(edited.contains_node(pid("mini:sound:bd:0")))
  assert_true(
    edited.contains_node(pid("mini:merge_control:mini:sound:bd:0:gain:2")),
  )
  assert_true(
    !edited.contains_node(pid("mini:merge_control:mini:sound:bd:0:gain:1")),
  )
  let events = edited
    .lower()
    .pat()
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(1),
      ),
    )
  inspect(events.length(), content="1")
  assert_true(drum_of(events[0].value) == Some("bd"))
  assert_true(events[0].value.controls.get(Gain) == Some(2.0))
}

///|
test "reparsing pan edit preserves sound atom id" {
  let edited = @mini.parse_doc("s(\"bd\").pan(0)")
  assert_true(edited.contains_node(pid("mini:sound:bd:0")))
  assert_true(
    edited.contains_node(pid("mini:merge_control:mini:sound:bd:0:pan:0")),
  )
  assert_true(
    !edited.contains_node(pid("mini:merge_control:mini:sound:bd:0:pan:-1")),
  )
  let events = edited
    .lower()
    .pat()
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(1),
      ),
    )
  inspect(events.length(), content="1")
  assert_true(drum_of(events[0].value) == Some("bd"))
  assert_true(events[0].value.controls.get(Pan) == Some(0.0))
}

///|
test "reparsing token replacement preserves unaffected token ids" {
  let edited = @mini.parse_doc("s(\"bd cp hh\")")
  assert_true(edited.contains_node(pid("mini:sound:bd:0")))
  assert_true(!edited.contains_node(pid("mini:sound:sd:0")))
  assert_true(edited.contains_node(pid("mini:sound:cp:0")))
  assert_true(edited.contains_node(pid("mini:sound:hh:0")))
  let snapshot = edited.lower()
  let events = snapshot
    .pat()
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(1),
      ),
    )
  let saw_cp = for event in events {
    if drum_of(event.value) == Some("cp") {
      break true
    }
  } nobreak {
    false
  }
  assert_true(saw_cp)
}

///|
test "reparsing insertion and removal keep surviving token ids" {
  let inserted = @mini.parse_doc("s(\"hh bd sd\")")
  assert_true(inserted.contains_node(pid("mini:sound:hh:0")))
  assert_true(inserted.contains_node(pid("mini:sound:bd:0")))
  assert_true(inserted.contains_node(pid("mini:sound:sd:0")))
  let removed = @mini.parse_doc("s(\"bd\")")
  assert_true(removed.contains_node(pid("mini:sound:bd:0")))
  assert_true(!removed.contains_node(pid("mini:sound:hh:0")))
  assert_true(!removed.contains_node(pid("mini:sound:sd:0")))
}

///|
fn draft_snapshot(
  draft : @mini.Draft,
) -> @pattern.PatternSnapshot[@score.ScoreEvent, @pattern.EventOrigin] raise {
  let input = match draft.prepare_playback() {
    Ok(input) => input
    Err(diagnostic) => fail(diagnostic.problem().to_string())
  }
  guard input.lower() is Pattern(snapshot) else {
    fail("expected tracked pattern")
  }
  snapshot
}

///|
fn draft_arc() -> @pattern.TimeSpan {
  @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1))
}

///|
fn apply_draft_edits(
  draft : @mini.Draft,
  edits : Array[@mini.TextEdit],
) -> Unit raise {
  guard draft.edit(
      @mini.EditTransaction::EditTransaction(
        base=draft.state().version(),
        edits~,
      ),
    )
    is Ok(_) else {
    fail("transaction rejected")
  }
}

///|
fn edit_draft(
  draft : @mini.Draft,
  from : Int32,
  to : Int32,
  inserted : String,
) -> Unit raise {
  apply_draft_edits(draft, [@mini.TextEdit::TextEdit(from~, to~, inserted~)])
}

///|
test "Draft prepares notation that is only over a playback limit and refuses it within the window" {
  // Valid notation that no player admits: replication that expands one query
  // too far. Preparing compiles each atom against its tracked source atom, so
  // it fails if a limit cut source recognition short before `e4`.
  let window = @pattern.QueryWindow::from_span(@time.Rational(1, 90)).unwrap()
  let draft = @mini.Draft("note(\"[[c4*40000]*40000] e4\")")
  assert_true(draft.state().diagnostic() is None)
  assert_true(draft.prepare_playback() is Ok(_))
  assert_true(
    match draft.check_playback_within(window) {
      Ok(_) => false
      Err(diagnostic) => diagnostic.problem() is OverLimit(PatternExpansion(_))
    },
  )
  // The player stays known while an edit leaves the text unparsable, so
  // restoring the text refuses it again.
  let end = draft.state().text().length()
  edit_draft(draft, end - 1, end, "")
  assert_true(draft.state().diagnostic() is Some(_))
  edit_draft(draft, end - 1, end - 1, ")")
  assert_true(
    draft.state().diagnostic().map(d => d.problem())
    is Some(OverLimit(PatternExpansion(_))),
  )
  // A Euclidean rhythm over 128 steps breaks a notation rule, so the Draft
  // refuses it before any player is known.
  let euclid = @mini.Draft("note(\"c4(3,200) e4\")")
  assert_eq(
    euclid.state().diagnostic().map(d => d.problem()),
    Some(OverLimit(EuclideanSteps)),
  )
}

///|
test "Draft same-text replacement is causal and frozen input is immutable" {
  let draft = @mini.Draft("note(\"60 60\")")
  let version = draft.state().version()
  guard draft.prepare_playback() is Ok(input) else {
    fail("expected prepared input")
  }
  let old = draft_snapshot(draft).query(draft_arc())
  edit_draft(draft, 6, 8, "60")
  let fresh = draft_snapshot(draft).query(draft_arc())
  assert_true(draft.state().version() != version)
  assert_true(old[0].origin().atom() != fresh[0].origin().atom())
  assert_eq(old[1].origin(), fresh[1].origin())
  assert_true(draft.locate_origin(old[0].origin()) is Unavailable(AtomRetired))
  guard input.lower() is Pattern(retained) else {
    fail("frozen compilation failed")
  }
  assert_eq(retained.query(draft_arc())[0].origin(), old[0].origin())
}

///|
test "Draft preparation preserves weighted timing and note source origin" {
  let draft = @mini.Draft("note(\"C4@2 Eb4 F4\")")
  let events = draft_snapshot(draft).query(draft_arc())
  assert_eq(events.length(), 3)
  assert_eq(events[0].event().whole.unwrap().end_, @time.Rational(1L, 2L))
  assert_eq(events[1].event().whole.unwrap().begin, @time.Rational(1L, 2L))
  assert_eq(events[1].event().whole.unwrap().end_, @time.Rational(3L, 4L))
  assert_eq(events[2].event().whole.unwrap().begin, @time.Rational(3L, 4L))
  match draft.locate_origin(events[0].origin()) {
    @mini.OriginLocation::Located(range, _) => {
      assert_eq(range.start(), 6)
      assert_eq(range.end(), 8)
    }
    _ => fail("weighted note origin should remain locatable")
  }
}

///|
test "Draft lowers explicit chord voices with one brace-token origin" {
  let draft = @mini.Draft("chord(\"{60,63,68}@2\")")
  let events = draft_snapshot(draft).query(draft_arc())
  assert_eq(events.length(), 3)
  assert_eq(events[0].origin(), events[1].origin())
  assert_eq(events[1].origin(), events[2].origin())
  match draft.locate_origin(events[0].origin()) {
    @mini.OriginLocation::Located(range, _) => {
      assert_eq(range.start(), 7)
      assert_eq(range.end(), 17)
    }
    _ => fail("explicit chord origin should point to its full brace atom")
  }
}

///|
test "Draft prepared playback keeps weighted rests silent and in time" {
  let draft = @mini.Draft("note(\"C4@2 ~@2 Eb4\")")
  let events = draft_snapshot(draft).query(draft_arc())
  assert_eq(events.length(), 2)
  assert_eq(events[0].event().whole.unwrap().begin, @time.Rational::from_int(0))
  assert_eq(events[0].event().whole.unwrap().end_, @time.Rational(2L, 5L))
  assert_eq(events[1].event().whole.unwrap().begin, @time.Rational(4L, 5L))
  assert_eq(events[1].event().whole.unwrap().end_, @time.Rational::from_int(1))
  assert_true(
    draft.locate_origin(events[0].origin())
    is @mini.OriginLocation::Located(_, _),
  )
  assert_true(
    draft.locate_origin(events[1].origin())
    is @mini.OriginLocation::Located(_, _),
  )
}

///|
test "Draft separate inverse edits do not resurrect an atom" {
  let draft = @mini.Draft("note(\"60 62\")")
  let old = draft_snapshot(draft).query(draft_arc())
  edit_draft(draft, 7, 7, "1")
  edit_draft(draft, 7, 8, "")
  let fresh = draft_snapshot(draft).query(draft_arc())
  assert_eq(draft.state().text(), "note(\"60 62\")")
  assert_true(old[0].origin().atom() != fresh[0].origin().atom())
  assert_eq(old[1].origin(), fresh[1].origin())
}

///|
test "Draft multi-range transaction preserves the untouched middle atom" {
  let draft = @mini.Draft("note(\"60 62 64\")")
  let old = draft_snapshot(draft).query(draft_arc())
  let edits = [
    @mini.TextEdit::TextEdit(from=6, to=8, inserted="67"),
    @mini.TextEdit::TextEdit(from=12, to=14, inserted="69"),
  ]
  let tx = @mini.EditTransaction::EditTransaction(
    base=draft.state().version(),
    edits~,
  )
  edits[0] = @mini.TextEdit::TextEdit(from=0, to=100, inserted="")
  assert_true(draft.edit(tx) is Ok(_))
  let fresh = draft_snapshot(draft).query(draft_arc())
  assert_eq(draft.state().text(), "note(\"67 62 69\")")
  assert_eq(old[1].origin(), fresh[1].origin())
  assert_true(old[0].origin() != fresh[0].origin())
  assert_true(old[2].origin() != fresh[2].origin())
}

///|
test "Draft duplicate insertion uses lexical extents for every atom reader" {
  for
    sample in [
      ("s(\"bd sd bd\")", 9, "bd ", 1),
      ("note(\"60 62 60\")", 12, "60 ", 1),
      ("note(\"C#4 E4 C#4\")", 13, "C#4 ", 1),
      ("note(\"C-1 E4 C-1\")", 13, "C-1 ", 1),
      ("chord(\"F#m7 F#m7\")", 12, "F#m7 ", 4),
      ("chord(\"C+7 C+7\")", 11, "C+7 ", 4),
      ("chord(\"Cø7 Cø7\")", 11, "Cø7 ", 4),
    ] {
    let (text, position, inserted, tones) = sample
    let draft = @mini.Draft(text)
    let old = draft_snapshot(draft).query(draft_arc())
    edit_draft(draft, position, position, inserted)
    let fresh = draft_snapshot(draft).query(draft_arc())
    assert_eq(fresh.length(), old.length() + tones)
    assert_eq(fresh[0].origin(), old[0].origin())
    assert_eq(
      fresh[fresh.length() - 1].origin(),
      old[old.length() - 1].origin(),
    )
    let added = fresh[fresh.length() - tones * 2].origin()
    for event in old {
      assert_true(event.origin().atom() != added.atom())
    }
  }
}

///|
test "Draft endpoint whitespace preserves while lexical merge and split retire" {
  let draft = @mini.Draft("note(\"C4 E4\")")
  let old = draft_snapshot(draft).query(draft_arc())
  edit_draft(draft, 8, 8, " ")
  assert_eq(
    draft_snapshot(draft).query(draft_arc())[0].origin(),
    old[0].origin(),
  )
  edit_draft(draft, 7, 7, " ")
  assert_true(draft.locate_origin(old[0].origin()) is Unavailable(AtomRetired))
  edit_draft(draft, 7, 8, "")
  assert_true(
    draft_snapshot(draft).query(draft_arc())[0].origin() != old[0].origin(),
  )
  assert_true(draft.locate_origin(old[1].origin()) is Located(_, _))
  let merged = draft_snapshot(draft).query(draft_arc())[0].origin()
  edit_draft(draft, 8, 8, "x")
  assert_true(draft.locate_origin(merged) is Unavailable(AtomRetired))
}

///|
test "Draft changing literal role retires an untouched spelling" {
  let draft = @mini.Draft("note(\"E4\")")
  let old = draft_snapshot(draft).query(draft_arc())[0].origin()
  edit_draft(draft, 0, 4, "s")
  assert_true(draft.locate_origin(old) is Unavailable(AtomRetired))
  edit_draft(draft, 0, 1, "note")
  assert_true(draft_snapshot(draft).query(draft_arc())[0].origin() != old)
}

///|
test "Draft missing outer delimiter retains live atoms but not deleted generations" {
  let draft = @mini.Draft("note(\"c3 e3\")")
  let old = draft_snapshot(draft).query(draft_arc())
  edit_draft(draft, 12, 13, "")
  guard draft.prepare_playback() is Err(diagnostic) else {
    fail("expected invalid draft")
  }
  assert_eq(diagnostic.version(), draft.state().version())
  assert_true(draft.locate_origin(old[0].origin()) is Located(_, _))
  edit_draft(draft, 6, 9, "")
  edit_draft(draft, 6, 6, "c3 ")
  edit_draft(draft, 12, 12, ")")
  let fresh = draft_snapshot(draft).query(draft_arc())
  assert_true(old[0].origin() != fresh[0].origin())
  assert_eq(old[1].origin(), fresh[1].origin())
  assert_true(diagnostic.version() != draft.state().version())
}

///|
test "Draft semicolon recovery preserves references across another invalid body" {
  let prefix = "let tone = note(\"60\"); "
  let middle = "let broken = stack(s(\"bd\")); "
  let draft = @mini.Draft(prefix + middle + "tone")
  let origin = draft_snapshot(draft).query(draft_arc())[0].origin()
  let close = prefix.length() + middle.length() - 3
  edit_draft(draft, close, close + 1, "")
  assert_true(draft.prepare_playback() is Err(_))
  assert_true(draft.locate_origin(origin) is Located(_, _))
  edit_draft(draft, close, close, ")")
  assert_eq(draft_snapshot(draft).query(draft_arc())[0].origin(), origin)
}

///|
test "Draft opaque suffix keeps an independent prefix without guessing reference edges" {
  let prefix = "let tone = note(\"60\"); stack(tone,"
  let draft = @mini.Draft(prefix + "tone)")
  let old = draft_snapshot(draft).query(draft_arc())
  edit_draft(draft, prefix.length(), prefix.length(), "/*")
  assert_true(draft.prepare_playback() is Err(_))
  assert_true(draft.locate_origin(old[0].origin()) is Located(_, _))
  assert_true(
    draft.locate_origin(old[1].origin()) is Unavailable(BrokenReference),
  )
  edit_draft(draft, prefix.length(), prefix.length() + 2, "")
  let fresh = draft_snapshot(draft).query(draft_arc())
  assert_eq(old[0].origin(), fresh[0].origin())
  assert_true(old[1].origin() != fresh[1].origin())
}

///|
test "Draft duplicate target and undo end a binding even when endpoints survive" {
  let prefix = "let tone = note(\"60\"); "
  let duplicate = "let tone = note(\"62\"); "
  let draft = @mini.Draft(prefix + "tone")
  let old = draft_snapshot(draft).query(draft_arc())[0].origin()
  edit_draft(draft, prefix.length(), prefix.length(), duplicate)
  assert_true(draft.prepare_playback() is Err(_))
  assert_true(draft.locate_origin(old) is Unavailable(BrokenReference))
  edit_draft(draft, prefix.length(), prefix.length() + duplicate.length(), "")
  let fresh = draft_snapshot(draft).query(draft_arc())[0].origin()
  assert_eq(old.atom(), fresh.atom())
  assert_eq(old.bindings()[0].reference(), fresh.bindings()[0].reference())
  assert_eq(old.bindings()[0].definition(), fresh.bindings()[0].definition())
  assert_true(old.bindings()[0].id() != fresh.bindings()[0].id())
  assert_true(draft.locate_origin(old) is Unavailable(BrokenReference))
}

///|
test "Draft missing terminators cannot hide declarations and revive bindings" {
  for prefix in ["let tone = note(\"60\")", "let tone = note(\"60\"); bpm(120)"] {
    let draft = @mini.Draft(prefix + "; tone")
    let old = draft_snapshot(draft).query(draft_arc())[0].origin()
    let hidden = " let tone = note(\"62\");"
    edit_draft(draft, prefix.length(), prefix.length() + 1, hidden)
    assert_true(draft.prepare_playback() is Err(_))
    assert_true(draft.locate_origin(old) is Unavailable(BrokenReference))
    edit_draft(draft, prefix.length(), prefix.length() + hidden.length(), ";")
    let fresh = draft_snapshot(draft).query(draft_arc())[0].origin()
    assert_eq(old.atom(), fresh.atom())
    assert_eq(old.bindings()[0].reference(), fresh.bindings()[0].reference())
    assert_eq(old.bindings()[0].definition(), fresh.bindings()[0].definition())
    assert_true(old.bindings()[0].id() != fresh.bindings()[0].id())
    assert_true(draft.locate_origin(old) is Unavailable(BrokenReference))
  }
}

///|
test "Draft declaration certainty respects lexical boundaries" {
  let prefix = "let tone = note(\"60\"); "
  for
    body in [
      "s(\"let tone = x;\")", "s(\"bd\") /* let tone = x; */", "s(\"bd\") // let tone = x;\n",
      "palette", "tone. /* member name, not a declaration */ let()",
    ] {
    let draft = @mini.Draft(prefix + "tone")
    let old = draft_snapshot(draft).query(draft_arc())[0].origin()
    edit_draft(
      draft,
      prefix.length(),
      prefix.length(),
      "let other = " + body + "; ",
    )
    assert_true(draft.locate_origin(old) is Located(_, _))
  }
}

///|
test "Draft decimal dots cannot conceal ambiguous declarations" {
  let prefix = "let tone = note(\"60\"); "
  let draft = @mini.Draft(prefix + "tone")
  let old = draft_snapshot(draft).query(draft_arc())[0].origin()
  edit_draft(
    draft,
    prefix.length(),
    prefix.length(),
    "let other = note(\"62\").fast(1. let tone = note(\"64\"); ",
  )
  assert_true(draft.prepare_playback() is Err(_))
  assert_true(draft.locate_origin(old) is Unavailable(BrokenReference))
}

///|
test "Draft undefined target and restoration never revive an old binding" {
  let draft = @mini.Draft("let tone = note(\"60\"); tone")
  let old = draft_snapshot(draft).query(draft_arc())[0].origin()
  edit_draft(draft, 4, 8, "other")
  assert_true(draft.locate_origin(old) is Unavailable(BrokenReference))
  edit_draft(draft, 4, 9, "tone")
  let fresh = draft_snapshot(draft).query(draft_arc())[0].origin()
  assert_eq(old.atom(), fresh.atom())
  assert_true(
    old.bindings()[0].definition() != fresh.bindings()[0].definition(),
  )
  assert_true(old.bindings()[0].id() != fresh.bindings()[0].id())
}

///|
test "Draft nested uses share primary atoms but locate every outer-to-inner reference" {
  let prefix = "let tone = note(\"60\"); let group = tone; "
  let draft = @mini.Draft(prefix + "stack(group,group)")
  let events = draft_snapshot(draft).query(draft_arc())
  assert_eq(events[0].origin().atom(), events[1].origin().atom())
  assert_true(
    events[0].origin().bindings()[0].id() !=
    events[1].origin().bindings()[0].id(),
  )
  guard draft.locate_origin(events[0].origin()) is Located(atom, [outer, inner]) else {
    fail("expected complete two-edge location")
  }
  assert_eq(draft.state().text()[atom.start():atom.end()].to_owned(), "60")
  assert_eq(outer.start(), prefix.length() + 6)
  assert_eq(draft.state().text()[inner.start():inner.end()].to_owned(), "tone")
  edit_draft(draft, inner.start(), inner.end(), "tone")
  assert_true(
    draft.locate_origin(events[0].origin()) is Unavailable(BrokenReference),
  )
  assert_true(
    draft.locate_origin(events[1].origin()) is Unavailable(BrokenReference),
  )
}

///|
test "Draft control changes preserve live source paths including zero gain" {
  let prefix = "let tone = note(\"60\").gain("
  let draft = @mini.Draft(prefix + "1); tone")
  let old = draft_snapshot(draft).query(draft_arc())[0].origin()
  edit_draft(draft, prefix.length(), prefix.length() + 1, "0")
  let event = draft_snapshot(draft).query(draft_arc())[0]
  assert_eq(event.origin(), old)
  assert_eq(event.event().value.controls.get(Gain), Some(0.0))
}

///|
test "Draft and text input lower to the same material, and only the Draft locates its origins" {
  for
    text in [
      "note(\"60 [62 64] ~\").every(2, rev()).jux(fast(2)).gain(0)", "chord(\"C+7 F#m7 Cø7\").rev().slow(2).gate(0.5)",
      "s(\"bd(3,8) sd*2 hh/2?\").degradeBy(0.3).lpf(800).pan(0.2)", "/* 𝄞 */ let tone = note(\"C-1 F#3\"); bpm(120); let group = tone; stack(group,group.rev())",
      "let tone = note(\"60\");\n$: tone\n$: chord(\"C\")", "silence() + s(\"~ bd\")",
    ] {
    let draft = @mini.Draft(text)
    let exact = draft_snapshot(draft)
    guard compile_text(text) is Ok(compiled) else {
      fail("text input did not compile")
    }
    guard compiled is Pattern(general) else { fail("expected pattern") }
    let span = song_span(0L, 1L, 4L, 1L)
    let actual = exact.query(span)
    let expected = general.query(span)
    assert_named_events(
      actual.map(e => e.event()),
      expected.map(e => e.event()),
    )
    let actual_entries = exact.pat().entries()
    let expected_entries = general.pat().entries()
    assert_eq(actual_entries.length(), expected_entries.length())
    for index in 0..<actual.length() {
      assert_eq(
        actual[index].pattern_node_path(),
        expected[index].pattern_node_path(),
      )
      assert_true(draft.locate_origin(actual[index].origin()) is Located(_, _))
      // A text input's origins are its own, which no other Draft locates.
      assert_true(
        draft.locate_origin(expected[index].origin()) is Unavailable(_),
      )
    }
    for index in 0..<actual_entries.length() {
      assert_eq(
        exact.pat().entries()[index].entry_key(),
        general.pat().entries()[index].entry_key(),
      )
      assert_eq(
        actual_entries[index].entry_period().map(p => p.cycles()),
        expected_entries[index].entry_period().map(p => p.cycles()),
      )
      assert_eq(
        actual_entries[index].same_content(expected_entries[index]),
        expected_entries[index].same_content(expected_entries[index]),
      )
    }
  }
}

///|
test "Draft invalid transactions are atomic including UTF-16 boundaries" {
  let draft = @mini.Draft("// 𝄞\nnote(\"60\")")
  let before = draft.state()
  let origin = draft_snapshot(draft).query(draft_arc())[0].origin()
  let edits = [
    @mini.TextEdit::TextEdit(from=0, to=0, inserted=" "),
    @mini.TextEdit::TextEdit(from=4, to=4, inserted="x"),
  ]
  assert_true(
    draft.edit(
      @mini.EditTransaction::EditTransaction(base=before.version(), edits~),
    )
    is Err(InvalidEdit(_)),
  )
  assert_eq(draft.state().text(), before.text())
  assert_eq(draft.state().version(), before.version())
  assert_true(draft.locate_origin(origin) is Located(_, _))
  apply_draft_edits(draft, [])
  assert_eq(draft.state().version(), before.version())
  edit_draft(draft, 0, 0, " ")
  assert_true(
    draft.edit(
      @mini.EditTransaction::EditTransaction(base=before.version(), edits=[]),
    )
    is Err(WrongBase),
  )
  assert_true(
    draft.edit(
      @mini.EditTransaction::EditTransaction(base=draft.state().version(), edits=[
        @mini.TextEdit::TextEdit(from=5, to=7, inserted=""),
        @mini.TextEdit::TextEdit(from=6, to=8, inserted=""),
      ]),
    )
    is Err(InvalidEdit(_)),
  )
}

///|
test "Draft tracking limit and reset each establish fresh source epochs" {
  let draft = @mini.Draft("note(\"60\")")
  let old = draft_snapshot(draft).query(draft_arc())[0].origin()
  let padding = " ".repeat(8192)
  edit_draft(draft, 0, 0, padding)
  assert_true(
    draft.state().diagnostic().map(diagnostic => diagnostic.problem())
    is Some(OverLimit(Length)),
  )
  assert_true(draft.prepare_playback() is Err(_))
  assert_true(draft.locate_origin(old) is Unavailable(SourceReset))
  edit_draft(draft, 0, padding.length(), "")
  let recovered = draft_snapshot(draft).query(draft_arc())[0].origin()
  assert_true(old.atom().epoch() != recovered.atom().epoch())
  assert_true(draft.reset("note(\"60\")") is Ok(_))
  assert_true(draft.locate_origin(recovered) is Unavailable(SourceReset))
}

///|
test "resetting a Draft does not invalidate a separately frozen playback input" {
  let draft = @mini.Draft("note(\"60\")")
  guard draft.prepare_playback() is Ok(input) else { fail("expected input") }
  let origin = draft_snapshot(draft).query(draft_arc())[0].origin()
  assert_true(draft.reset("note(\"62\")") is Ok(_))
  assert_true(draft.locate_origin(origin) is Unavailable(SourceReset))
  guard input.lower() is Pattern(snapshot) else {
    fail("frozen input was invalidated")
  }
  assert_eq(snapshot.query(draft_arc())[0].origin(), origin)
}

///|
test "Draft confirmed song mode and explicit text input remain valid runtime sources" {
  let draft = @mini.Draft("note(\"60\")")
  let old = draft_snapshot(draft).query(draft_arc())[0].origin()
  let text = "bpm(72); song(section(\"intro\",1,s(\"bd\")),part(\"intro1\",\"intro\")).repeat()"
  edit_draft(draft, 0, draft.state().text().length(), text)
  guard draft.prepare_playback() is Ok(input) else {
    fail("valid song preparation failed")
  }
  let window = @pattern.QueryWindow::from_span(@time.Rational::from_int(1)).unwrap()
  assert_eq(draft.check_playback_within(window).unwrap().bpm(), 72.0)
  guard input.lower() is Song(song, repeating) else {
    fail("expected tracked song")
  }
  assert_true(repeating)
  let song_origin = song.occurrences()[0].section().layers()[0]
  .content()
  .query(draft_arc())[0].origin()
  assert_true(song_origin.atom().epoch() != old.atom().epoch())
  assert_true(draft.locate_origin(song_origin) is Located(_, _))
  assert_eq(
    drum_of(song.entries()[0].body().query(draft_arc())[0].value),
    Some("bd"),
  )
  assert_true(draft.locate_origin(old) is Unavailable(SourceReset))
  edit_draft(draft, 0, text.length(), "/*")
  // An unparsable edit keeps the current song epoch instead of resetting it.
  assert_true(draft.locate_origin(song_origin) is Unavailable(AtomRetired))
  assert_true(draft.prepare_playback() is Err(_))
  edit_draft(draft, 0, 2, "note(\"60\")")
  assert_true(draft.locate_origin(song_origin) is Unavailable(SourceReset))
  let recovered_epoch = draft_snapshot(draft).query(draft_arc())[0]
    .origin()
    .atom()
    .epoch()
  assert_true(recovered_epoch != old.atom().epoch())
  assert_true(recovered_epoch != song_origin.atom().epoch())
  let text = @mini.PlaybackInput::text("note(\"62\")")
  guard text.lower() is Pattern(snapshot) else {
    fail("text input must compile to a pattern")
  }
  let event = snapshot.query(draft_arc())[0]
  assert_eq(pitch_of(event.event().value), Some(62.0))
  // Its origins are its own, in a source epoch of its own.
  assert_true(event.origin().atom().epoch() != old.atom().epoch())
}

///|
test "Draft opaque preceding scope retires a binding without retiring its endpoints" {
  let prefix = "let tone = note(\"60\"); "
  let draft = @mini.Draft(prefix + "tone")
  let old = draft_snapshot(draft).query(draft_arc())[0].origin()
  edit_draft(draft, prefix.length(), prefix.length(), "unknown(;")
  assert_true(draft.locate_origin(old) is Unavailable(BrokenReference))
  edit_draft(draft, prefix.length(), prefix.length() + 9, "")
  let fresh = draft_snapshot(draft).query(draft_arc())[0].origin()
  assert_eq(old.atom(), fresh.atom())
  assert_eq(old.bindings()[0].reference(), fresh.bindings()[0].reference())
  assert_eq(old.bindings()[0].definition(), fresh.bindings()[0].definition())
  assert_true(old.bindings()[0].id() != fresh.bindings()[0].id())
}

///|
test "Draft local depth failure preserves independent reference proofs" {
  let prefix = "let tone = note(\"60\"); let other = "
  let body = "s(\"bd\")"
  let draft = @mini.Draft(prefix + body + "; tone")
  let old = draft_snapshot(draft).query(draft_arc())[0].origin()
  apply_draft_edits(draft, [
    @mini.TextEdit::TextEdit(
      from=prefix.length(),
      to=prefix.length(),
      inserted="(".repeat(40),
    ),
    @mini.TextEdit::TextEdit(
      from=prefix.length() + body.length(),
      to=prefix.length() + body.length(),
      inserted=")".repeat(40),
    ),
  ])
  assert_true(draft.prepare_playback() is Err(_))
  assert_true(draft.locate_origin(old) is Located(_, _))
  let boundary = draft.state().text().length() - "; tone".length()
  edit_draft(draft, boundary, boundary, " let tone = note(\"62\")")
  assert_true(draft.locate_origin(old) is Unavailable(BrokenReference))
}

///|
test "Draft chord tones share one atom and retain separate voice scopes" {
  let draft = @mini.Draft("chord(\"C\")")
  guard draft_snapshot(draft).query(draft_arc()) is [root, third, fifth] else {
    fail("expected major chord")
  }
  assert_eq(root.origin(), third.origin())
  assert_eq(root.origin(), fifth.origin())
  assert_true(root.pattern_node_path() != third.pattern_node_path())
  assert_true(third.pattern_node_path() != fifth.pattern_node_path())
  guard draft.locate_origin(root.origin()) is Located(atom, []) else {
    fail("expected chord source atom")
  }
  assert_eq(draft.state().text()[atom.start():atom.end()].to_owned(), "C")
}

///|
test "parse_doc stack chord and numeric note has disjoint node ids" {
  let doc = @mini.parse_doc("stack(chord(\"C\"), note(\"60\"))")
  assert_true(doc.contains_node(pid("mini:chord-tone:mini:chord:C:0:0:60")))
  assert_true(doc.contains_node(pid("mini:chord-tone:mini:chord:C:0:1:64")))
  assert_true(doc.contains_node(pid("mini:chord-tone:mini:chord:C:0:2:67")))
  assert_true(doc.contains_node(pid("mini:note:60:0")))
}

///|
test "parse drum sequence" {
  let pat = @mini.parse("s(\"bd sd hh sd\")")
  let events = pat.events()
  inspect(events.length(), content="4")
}

///|
test "parse note sequence" {
  let pat = @mini.parse("note(\"60 64 67\")")
  let events = pat.events()
  inspect(events.length(), content="3")
  assert_eq(pitch_of(events[0].value), Some(60.0))
  assert_eq(pitch_of(events[1].value), Some(64.0))
  assert_eq(pitch_of(events[2].value), Some(67.0))
}

///|
test "parse with fast method" {
  let pat = @mini.parse("s(\"bd sd\").fast(2)")
  let events = pat.events()
  // fast(2) doubles the pattern, so 2 elements * 2 = 4 events
  inspect(events.length(), content="4")
}

///|
test "parse with sub-group brackets" {
  let pat = @mini.parse("s(\"bd [sd hh]\")")
  let events = pat.events()
  // bd takes first half, [sd hh] takes second half (2 events in sub-group)
  inspect(events.length(), content="3")
}

///|
test "parse with stack (comma)" {
  let pat = @mini.parse("s(\"bd sd, hh hh hh\")")
  let events = pat.events()
  // stack of [bd sd] (2 events) and [hh hh hh] (3 events) = 5 events
  inspect(events.length(), content="5")
}

///|
test "parse empty input returns error" {
  match try_parse("") {
    Err(problem) => inspect(problem, content="position 0: empty input")
    Ok(_) => fail("expected Err, got Ok")
  }
}

///|
test "parse unknown primary returns error" {
  match try_parse("foo(\"bar\")") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err, got Ok")
  }
}

///|
test "parse fast(0) returns error" {
  match try_parse("s(\"bd\").fast(0)") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err, got Ok")
  }
}

///|
test "parse fast(-1) returns error" {
  match try_parse("s(\"bd\").fast(-1)") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err, got Ok")
  }
}

///|
test "parse unknown drum name returns error" {
  match try_parse("s(\"snare\")") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err, got Ok")
  }
}

///|
test "parse with slow method" {
  let pat = @mini.parse("s(\"bd sd\").slow(2)")
  // slow(2) halves the speed, querying [0,1) sees only 1 event (first half of pattern)
  let events = pat.events()
  inspect(events.length(), content="1")
}

///|
test "parse euclid bd(3,8) tresillo" {
  let pat = @mini.parse("s(\"bd(3,8)\")")
  let events = pat.events()
  inspect(events.length(), content="3")
  assert_eq(drum_of(events[0].value), Some("bd"))
  assert_eq(events[0].value.controls.entries(), Map([]))
}

///|
test "parse euclid with rotation bd(3,8,2)" {
  let pat = @mini.parse("s(\"bd(3,8,2)\")")
  let events = pat.events()
  // Rotation does not change pulse count
  inspect(events.length(), content="3")
}

///|
test "parse euclid on group [bd sd](5,8)" {
  let pat = @mini.parse("s(\"[bd sd](5,8)\")")
  let events = pat.events()
  // 5 pulse slots, each containing the [bd sd] sub-group (2 events per slot)
  inspect(events.length(), content="10")
}

///|
test "parse euclid alongside other elements" {
  let pat = @mini.parse("s(\"bd(3,8) sd\")")
  let events = pat.events()
  // bd(3,8) takes first half (3 pulses), sd takes second half (1 event) = 4
  inspect(events.length(), content="4")
}

///|
test "parse euclid k=0 produces silence for that element" {
  let pat = @mini.parse("s(\"bd(0,8) sd\")")
  let events = pat.events()
  // bd(0,8) is silent, only sd plays in second half
  inspect(events.length(), content="1")
  assert_eq(drum_of(events[0].value), Some("sd"))
  assert_eq(events[0].value.controls.entries(), Map([]))
}

///|
test "parse euclid missing comma returns error" {
  match try_parse("s(\"bd(3 8)\")") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err for malformed euclid")
  }
}

///|
test "parse euclid unclosed paren returns error" {
  match try_parse("s(\"bd(3,8\")") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err for unclosed euclid")
  }
}

///|
test "parse step replicate bd*4 in single-element layer" {
  let pat = @mini.parse("s(\"bd*4\")")
  let events = pat.events()
  // Single slot, replicated 4× via fast(4) → 4 events
  inspect(events.length(), content="4")
}

///|
test "parse step replicate within sequence" {
  let pat = @mini.parse("s(\"bd sd*3\")")
  let events = pat.events()
  // bd takes first half (1 event), sd*3 takes second half (3 events) = 4
  inspect(events.length(), content="4")
}

///|
test "parse step slow bd/2 in single-element layer" {
  let pat = @mini.parse("s(\"bd/2\")")
  let events = pat.events()
  // slow(2) on a single-cycle pure event: querying [0,1) sees one event
  inspect(events.length(), content="1")
}

///|
test "parse step ops compose with euclid: bd*2(3,8)" {
  let pat = @mini.parse("s(\"bd*2(3,8)\")")
  let events = pat.events()
  // bd*2 fires 2 events per slot, distributed via euclid (3,8) over 8 slots
  // 3 active slots × 2 events each = 6
  inspect(events.length(), content="6")
}

///|
test "parse step replicate on group [bd sd]*2" {
  let pat = @mini.parse("s(\"[bd sd]*2\")")
  let events = pat.events()
  // Group plays 2× via fast(2) → 2 × 2 = 4 events
  inspect(events.length(), content="4")
}

///|
test "parse step replicate with zero returns error" {
  match try_parse("s(\"bd*0\")") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err for bd*0")
  }
}

///|
test "parse step slow with zero returns error" {
  match try_parse("s(\"bd/0\")") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err for bd/0")
  }
}

///|
test "parse step replicate missing number returns error" {
  match try_parse("s(\"bd*\")") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err for bd*")
  }
}

///|
test "parse degrade step bd? drops some events deterministically" {
  // 16-step pattern with `?` — expect strict subset, repeatable.
  let pat = @mini.parse(
    "s(\"bd bd bd bd bd bd bd bd bd bd bd bd bd bd bd bd\").fast(1)",
  )
  let kept_full = pat.events().length()
  inspect(kept_full, content="16")
  let pat_q = @mini.parse(
    "s(\"bd? bd? bd? bd? bd? bd? bd? bd? bd? bd? bd? bd? bd? bd? bd? bd?\")",
  )
  let kept_q = pat_q.events().length()
  // Strictly less than full, strictly more than zero
  inspect(kept_q < 16 && kept_q > 0, content="true")
  // Determinism: querying again yields same count
  inspect(pat_q.events().length() == kept_q, content="true")
}

///|
#derive(Debug)
priv struct SlowedStepCase {
  factor : Int32
  cycle : Int32
}

///|
impl @feat.Enumerable for SlowedStepCase with fn enumerate() {
  let cases : Array[SlowedStepCase] = []
  for factor in 2..<=4 {
    for cycle in 0..<12 {
      cases.push(SlowedStepCase::{ factor, cycle, })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
test "a slowed step inside a sequence keeps playing its later cycles" {
  @feat.small_check_error(
    (c : SlowedStepCase) => {
      let sub_notes = [
        for i in 0..<c.factor => (64 + i * 2).to_string()
      ].join(" ")
      let pat = @mini.parse("note(\"60 [\{sub_notes}]/\{c.factor}\")")
        .snapshot()
        .pat()
      let notes = pat
        .query(
          @pattern.TimeSpan(
            @time.Rational::from_int(c.cycle),
            @time.Rational::from_int(c.cycle + 1),
          ),
        )
        .map(event => pitch_of(event.value))
      let expected_second = (64 + c.cycle % c.factor * 2).to_double()
      @debug.assert_eq(notes, [Some(60.0), Some(expected_second)])
      @debug.assert_eq(
        pat.entry_period().map(p => p.cycles()),
        Some(@time.Rational::from_int(c.factor)),
      )
    },
    max_size=36,
  )
}

///|
test "parse degradeBy method chain" {
  let pat = @mini.parse(
    "s(\"bd bd bd bd bd bd bd bd bd bd bd bd bd bd bd bd\").degradeBy(0.5)",
  )
  let kept = pat.events().length()
  inspect(kept < 16 && kept > 0, content="true")
}

///|
test "degradeBy drops the same events wherever the same expression is written" {
  fn kept_hats(source : String) -> Array[@time.Rational] raise {
    let pat = @mini.parse(source).snapshot().pat()
    pat
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(4),
      ),
    )
    .filter(event => event.value.controls.get(Gain) is None)
    .map(event => event.part.begin)
  }

  @feat.small_check_error(
    (c : DrumRepeatCase) => {
      let alone = kept_hats("s(\"\{c.drum}*\{c.reps}\").degradeBy(0.5)")
      assert_true(alone.length() > 0 && alone.length() < c.reps * 4)
      @debug.assert_eq(
        kept_hats(
          "stack(s(\"\{c.drum}\").gain(0.3), s(\"\{c.drum}*\{c.reps}\").degradeBy(0.5))",
        ),
        alone,
      )
      @debug.assert_eq(
        kept_hats(
          "let hats = s(\"\{c.drum}*\{c.reps}\"); stack(s(\"\{c.drum}\").gain(0.3), hats.degradeBy(0.5))",
        ),
        alone,
      )
    },
    max_size=36,
  )
}

///|
#derive(Debug)
priv struct DrumRepeatCase {
  drum : String
  reps : Int32
}

///|
impl @feat.Enumerable for DrumRepeatCase with fn enumerate() {
  let cases : Array[DrumRepeatCase] = []
  for drum in ["hh", "bd", "sd", "cp"] {
    for reps in 8..<=16 {
      cases.push(DrumRepeatCase::{ drum, reps, })
    }
  }
  @feat.finite(@list.List(cases))
}

///|
test "each ? step of a notation drops independently" {
  @feat.small_check_error(
    (c : DrumRepeatCase) => {
      let n = c.reps + 8
      let steps = Array::make(n, "\{c.drum}?").join(" ")
      let kept = @mini.parse("s(\"\{steps}\")").events().length()
      assert_true(kept > 0 && kept < n)
    },
    max_size=36,
  )
}

///|
test "parse degradeBy(0.0) keeps everything" {
  let pat = @mini.parse("s(\"bd sd hh sd\").degradeBy(0.0)")
  inspect(pat.events().length(), content="4")
}

///|
test "parse every(2, fast(2)) doubles events on cycle 0" {
  let pat = @mini.parse("s(\"bd sd\").every(2, fast(2))")
  let events = pat.events()
  // Cycle 0: every fires → fast(2) on the 2-element pattern → 4 events
  inspect(events.length(), content="4")
}

///|
test "parse every(2, rev) — cycle 0 timing reversed" {
  let pat = @mini.parse("s(\"bd sd hh\").every(2, rev())")
  let events = pat.events()
  // rev mirrors timing, not array order. bd's slot under rev moves from
  // [0, 1/3) to [2/3, 1) on cycle 0.
  inspect(events.length(), content="3")
  inspect(
    events[0].part,
    content=(
      #|{ begin: { num: 2, den: 3 }, end_: { num: 1, den: 1 } }
    ),
  )
}

///|
test "parse every with unknown callback returns error" {
  match try_parse("s(\"bd sd\").every(2, weird)") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err for unknown every() callback")
  }
}

///|
test "parse every with non-positive n returns error" {
  match try_parse("s(\"bd sd\").every(0, rev())") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err for every(0, ...)")
  }
}

///|
test "parse every with non-integer n returns error (no silent truncation)" {
  match try_parse("s(\"bd sd\").every(2.5, rev())") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err for every(2.5, ...)")
  }
}

///|
test "parse every with decimal fast factor preserves exact ratio" {
  let pat = @mini.parse("note(\"60\").every(2, fast(1.5))")
  let c0 = pat.events()
  assert_eq(c0.length(), 2)
  assert_eq(c0[1].whole.unwrap().begin, @time.Rational(2L, 3L))
  let c1 = pat
    .snapshot()
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(1),
        @time.Rational::from_int(2),
      ),
    )
  assert_eq(c1.length(), 1)
}

///|
test "direct fast and slow transforms preserve exact decimal factors" {
  let fast = @mini.parse("note(\"60\").fast(1.5)")
  let fast_events = fast.events()
  assert_eq(fast_events.length(), 2)
  assert_eq(fast_events[1].whole.unwrap().begin, @time.Rational(2L, 3L))
  let slow = @mini.parse("note(\"60\").slow(0.5)")
  let slow_events = slow.events()
  assert_eq(slow_events.length(), 2)
  assert_eq(slow_events[1].whole.unwrap().begin, @time.Rational(1L, 2L))
}

///|
test "notation projection retains nested source spans and postfix order" {
  let projection = @mini.project_notation_nodes("note", "[60 64]*2/3?@2,~")
  guard projection is Object(fields) &&
    fields.get("nodes") is Some(Array(nodes)) else {
    fail("expected notation source projection")
  }
  let groups = nodes.filter(node => {
    node is Object(fields) && fields.get("kind") == Some(Json("group"))
  })
  guard groups is [Object(group)] &&
    group.get("from") == Some(Json::number(0.0)) &&
    group.get("baseTo") == Some(Json::number(7.0)) &&
    group.get("end") == Some(Json::number(14.0)) &&
    group.get("modifiers") is Some(Array(modifiers)) else {
    fail("expected bracket group with postfix span")
  }
  assert_eq(modifiers.length(), 4)
  guard modifiers[0] is Object(first_modifier) &&
    first_modifier.get("kind") == Some(Json("repeat")) &&
    modifiers[1] is Object(second_modifier) &&
    second_modifier.get("kind") == Some(Json("slow")) &&
    modifiers[2] is Object(third_modifier) &&
    third_modifier.get("kind") == Some(Json("degrade")) &&
    modifiers[3] is Object(fourth_modifier) &&
    fourth_modifier.get("kind") == Some(Json("weight")) else {
    fail("expected source modifier order")
  }

  let rests = nodes.filter(node => {
    node is Object(fields) &&
    fields.get("kind") == Some(Json("atom")) &&
    fields.get("value") == Some(Json("~"))
  })
  assert_eq(rests.length(), 1)
}

///|
test "invalid notation reports its content-relative source position" {
  try @mini.project_notation_nodes("note", "60 😀") catch {
    problem => assert_true(problem.to_string().contains("position 3"))
  } noraise {
    _ => fail("expected invalid token after astral character")
  }
}

///|
test "parse chained postfix bd*3*4 stacks replications" {
  let pat = @mini.parse("s(\"bd*3*4\")")
  let events = pat.events()
  // *3 then *4 → fast(3).fast(4) = 12 events in one slot
  inspect(events.length(), content="12")
}

///|
test "parse euclid with negative rotation" {
  let pat = @mini.parse("s(\"bd(3,8,-1)\")")
  let events = pat.events()
  // Negative rotation should still produce 3 pulses (modulo wrap)
  inspect(events.length(), content="3")
}

///|
test "parse with rev method" {
  let pat = @mini.parse("s(\"bd sd hh\").rev()")
  let events = pat.events()
  inspect(events.length(), content="3")
  // Reversed: hh, sd, bd
  assert_eq(drum_of(events[0].value), Some("bd"))
  assert_eq(events[0].value.controls.entries(), Map([]))
  assert_eq(drum_of(events[1].value), Some("sd"))
  assert_eq(events[1].value.controls.entries(), Map([]))
  assert_eq(drum_of(events[2].value), Some("hh"))
  assert_eq(events[2].value.controls.entries(), Map([]))
}

///|
test "parse jux(rev) produces 4 events from 2-element pattern" {
  let pat = @mini.parse("s(\"bd sd\").jux(rev())")
  let events = pat.events()
  // 2 events left + 2 events right = 4
  inspect(events.length(), content="4")
}

///|
test "parse jux(weird) errors with jux() in the message" {
  match try_parse("s(\"bd\").jux(weird)") {
    Err(problem) => {
      // Lock in error-message threading: must say jux(), not every()
      let msg = problem.to_string()
      let has_jux = msg.contains("jux()")
      let has_every = msg.contains("every()")
      assert_true(has_jux)
      assert_true(!has_every)
    }
    Ok(_) => fail("expected Err for jux(weird)")
  }
}

///|
test "parse note(60 64).jux(rev()) parses (non-s primary)" {
  let pat = @mini.parse("note(\"60 64\").jux(rev())")
  let events = pat.events()
  // 2 events left + 2 events right = 4
  inspect(events.length(), content="4")
}

///|
test "parse stack(s, note) combines drum + melodic primaries" {
  let pat = @mini.parse("stack(s(\"bd\"), note(\"60\"))")
  let events = pat.events()
  // 1 sound event + 1 note event = 2
  inspect(events.length(), content="2")
}

///|
test "parse stack with method chain on result" {
  let pat = @mini.parse("stack(s(\"bd sd\"), note(\"60 64\")).fast(2)")
  let events = pat.events()
  // (2 + 2) stacked = 4 events, fast(2) doubles = 8
  inspect(events.length(), content="8")
}

///|
test "parse stack with per-arg method chain" {
  let pat = @mini.parse("stack(s(\"bd\").fast(2), note(\"60\"))")
  let events = pat.events()
  // bd.fast(2) = 2 events, note(60) = 1 event = 3
  inspect(events.length(), content="3")
}

///|
test "parse stack with single argument is a no-op" {
  let pat = @mini.parse("stack(s(\"bd sd\"))")
  let events = pat.events()
  inspect(events.length(), content="2")
}

///|
test "parse stack tolerates whitespace around args" {
  let pat = @mini.parse("stack( s(\"bd\") , note(\"60\") )")
  let events = pat.events()
  inspect(events.length(), content="2")
}

///|
test "parse Strudel-style dollar stack lines" {
  let input =
    #|$: s("bd")
    #|$: note("60")
  let pat = @mini.parse(input)
  let events = pat.events()
  inspect(events.length(), content="2")
}

///|
test "parse Strudel-style dollar stack lines with per-line methods" {
  let input =
    #|$: s("bd").fast(2)
    #|$: s("hh")
  let pat = @mini.parse(input)
  let events = pat.events()
  inspect(events.length(), content="3")
}

///|
test "parse Strudel-style dollar single line is a no-op stack" {
  let pat = @mini.parse("$: s(\"bd sd\")")
  let events = pat.events()
  inspect(events.length(), content="2")
}

///|
test "parse_doc lowers Strudel-style dollar stack lines" {
  let input =
    #|$: s("bd")
    #|$: note("60")
  let phrase = @mini.parse(input)
  let events = phrase.events()
  inspect(
    phrase.snapshot().root().value(),
    content="mini:stack:mini:sound:bd:0:mini:note:60:0",
  )
  inspect(events.length(), content="2")
}

///|
test "Draft accepts dollar stack lines with independent exact origins" {
  let draft = @mini.Draft("$: s(\"bd\")\n$: s(\"hh\")")
  let events = draft_snapshot(draft).query(draft_arc())
  assert_named_events(
    events.map(e => e.event()),
    @mini.parse("stack(s(\"bd\"),s(\"hh\"))").events(),
  )
  assert_true(events[0].origin().atom() != events[1].origin().atom())
}

///|
#derive(Debug, Arbitrary, Shrink)
priv enum BassNoteName {
  C2
  D2
  E2
  G2
}

///|
fn BassNoteName::text(self : BassNoteName) -> String {
  match self {
    C2 => "C2"
    D2 => "D2"
    E2 => "E2"
    G2 => "G2"
  }
}

///|
#derive(Debug)
priv struct LpfCutoff(Int32)

///|
impl @cqc.Arbitrary for LpfCutoff with fn arbitrary(size, rs) {
  @cqc.int_range(600, 2099, inclusive=true).map(n => LpfCutoff(n)).run(size, rs)
}

///|
impl @cqc.Shrink for LpfCutoff with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 600).map(d => LpfCutoff(600 + d))
}

///|
#derive(Debug)
priv struct FastSpeed(Int32)

///|
impl @cqc.Arbitrary for FastSpeed with fn arbitrary(size, rs) {
  @cqc.int_range(2, 4, inclusive=true).map(n => FastSpeed(n)).run(size, rs)
}

///|
impl @cqc.Shrink for FastSpeed with fn shrink(self) {
  @cqc.Shrink::shrink(self.0 - 2).map(d => FastSpeed(2 + d))
}

///|
#derive(Debug, Arbitrary, Shrink)
priv struct DollarStackCase {
  note_name : BassNoteName
  cutoff : LpfCutoff
  speed : FastSpeed
}

///|
test "dollar stack blocks continue across lines and comments until a line starts with $:" {
  @cqc.check(
    (c : DollarStackCase) => {
      let note_name = c.note_name.text()
      let multi = "$: note(\"\{note_name}\")\n  // brighter\n  .lpf(\{c.cutoff.0})\n  + s(\"bd\")\n/*\n$: s(\"hh\")\n*/\n$: s(\"sd\").fast(\n  \{c.speed.0})"
      let one_line = "$: note(\"\{note_name}\").lpf(\{c.cutoff.0}) + s(\"bd\")\n$: s(\"sd\").fast(\{c.speed.0})"
      assert_eq(
        @mini.parse(multi).snapshot().root().value(),
        @mini.parse(one_line).snapshot().root().value(),
      )
      let draft = @mini.Draft(multi)
      let events = draft_snapshot(draft).query(draft_arc())
      assert_named_events(
        events.map(e => e.event()),
        @mini.parse(one_line).events(),
      )
      true
    },
    count=25,
  )
}

///|
test "parse Strudel-style dollar stack rejects same-line layers and empty dollar blocks" {
  for input in ["$: s(\"bd\") $: s(\"hh\")", "$: // empty\n$: s(\"hh\")"] {
    match try_parse(input) {
      Err(_) => ()
      Ok(_) => fail("expected Err for \{input}")
    }
  }
}

///|
test "parse stack() with no args returns error" {
  match try_parse("stack()") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err for stack() with no args")
  }
}

///|
test "parse stack with missing close paren returns error" {
  match try_parse("stack(s(\"bd\"), note(\"60\")") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err for unclosed stack(")
  }
}

///|
test "parse nested stack(stack(...), ...) recurses through parse_expr" {
  let pat = @mini.parse("stack(stack(s(\"bd\"), note(\"60\")), s(\"sd\"))")
  let events = pat.events()
  // Inner stack: 1 sound (bd) + 1 note = 2 events.
  // Outer stack adds s("sd") = 1 sound. Total 3 events.
  inspect(events.length(), content="3")
}

///|
test "parse stack with trailing comma returns error" {
  // Trailing comma forces another parse_expr() call which sees ')' and
  // fails to find a primary. Locks current behavior — if the diagnostic
  // is ever improved (e.g. "expected expression after ','"), update this
  // test to assert the new message.
  match try_parse("stack(s(\"bd\"),)") {
    Err(_) => () // expected
    Ok(_) => fail("expected Err for stack with trailing comma")
  }
}

///|
test "chord(C) parses C major as 3 stacked notes" {
  let pat = @mini.parse("chord(\"C\")")
  let events = pat.events()
  inspect(events.length(), content="3")
  let notes = events.map(ev => pitch_of(ev.value))
  assert_true(notes.contains(Some(60.0)))
  assert_true(notes.contains(Some(64.0)))
  assert_true(notes.contains(Some(67.0)))
}

///|
test "chord(Dm G7) sequences two chords" {
  let pat = @mini.parse("chord(\"Dm G7\")")
  let events = pat.events()
  // Dm = 3 notes, G7 = 4 notes = 7 total (sequenced)
  inspect(events.length(), content="7")
}

///|
test "chord with unknown name returns error" {
  match try_parse("chord(\"X\")") {
    Err(_) => ()
    Ok(_) => fail("expected Err for unknown chord")
  }
}

///|
test "note notation rejects adjacent note names without separator" {
  match try_parse("note(\"C4E4\")") {
    Err(_) => ()
    Ok(_) => fail("expected Err for adjacent note names without separator")
  }
}

///|
test "note notation rejects numeric note followed by letters without separator" {
  match try_parse("note(\"60abc\")") {
    Err(_) => ()
    Ok(_) =>
      fail("expected Err for adjacent number and letters without separator")
  }
}

///|
test "parse_doc rejects adjacent note names without separator" {
  match try_parse_doc("note(\"C4E4\")") {
    Err(_) => ()
    Ok(_) => fail("expected Err for adjacent note names without separator")
  }
}

///|
test "note(C4 E4 G4) parses note names into MIDI numbers" {
  let pat = @mini.parse("note(\"C4 E4 G4\")")
  let events = pat.events()
  inspect(events.length(), content="3")
  assert_eq(pitch_of(events[0].value), Some(60.0))
  assert_eq(pitch_of(events[1].value), Some(64.0))
  assert_eq(pitch_of(events[2].value), Some(67.0))
}

///|
test "note(C D E F G) defaults octave to 4" {
  let pat = @mini.parse("note(\"C D E F G\")")
  let events = pat.events()
  inspect(events.length(), content="5")
  @debug.assert_eq(pitch_of(events[0].value), Some(60.0))
  @debug.assert_eq(pitch_of(events[1].value), Some(62.0))
  @debug.assert_eq(pitch_of(events[2].value), Some(64.0))
  @debug.assert_eq(pitch_of(events[3].value), Some(65.0))
  @debug.assert_eq(pitch_of(events[4].value), Some(67.0))
}

///|
test "note(C-1) parses negative octave note name" {
  let pat = @mini.parse("note(\"C-1\")")
  let events = pat.events()
  inspect(events.length(), content="1")
  @debug.assert_eq(pitch_of(events[0].value), Some(0.0))
}

///|
test "parse_doc note(C-1) preserves full negative octave token" {
  let doc = @mini.parse_doc("note(\"C-1\")")
  assert_true(doc.contains_node(pid("mini:note:C-1:0")))
}

///|
test "note(...) enforces MIDI 0-127 range for note names" {
  let top = @mini.parse("note(\"G9\")")
  let events = top.events()
  inspect(events.length(), content="1")
  @debug.assert_eq(pitch_of(events[0].value), Some(127.0))
  for name in ["C10", "C-2", "C99", "B#9", "G#9", "Cb-1"] {
    assert_true(try_parse("note(\"\{name}\")") is Err(_))
  }
}

///|
test "note(name).jux(rev()) works with note names" {
  let pat = @mini.parse("note(\"C4 E4\").jux(rev())")
  let events = pat.events()
  // 2 events left + 2 events right = 4
  inspect(events.length(), content="4")
}

///|
test "stack(chord, s) combines chord and drum primaries" {
  let pat = @mini.parse("stack(chord(\"C\"), s(\"bd\"))")
  let events = pat.events()
  // 3 chord notes + 1 drum = 4
  inspect(events.length(), content="4")
}

///|
test "chord method chain .gain(0.5).pan(-0.5)" {
  let pat = @mini.parse("chord(\"C\").gain(0.5).pan(-0.5)")
  let events = pat.events()
  inspect(events.length(), content="3")
  for event in events {
    assert_true(event.value.controls.get(Gain) == Some(0.5))
    assert_true(event.value.controls.get(Pan) == Some(-0.5))
  }
}

///|
test "note(F#3) parses single note with sharp" {
  let pat = @mini.parse("note(\"F#3\")")
  let events = pat.events()
  inspect(events.length(), content="1")
  @debug.assert_eq(pitch_of(events[0].value), Some(54.0))
}

///|
test "note(C#4 Bb3 D#5) parses various accidentals" {
  let pat = @mini.parse("note(\"C#4 Bb3 D#5\")")
  let events = pat.events()
  inspect(events.length(), content="3")
  let notes = events.map(ev => pitch_of(ev.value))
  assert_true(notes.contains(Some(61.0))) // C#4
  assert_true(notes.contains(Some(58.0))) // Bb3
  assert_true(notes.contains(Some(75.0))) // D#5
}

///|
test "note notation rejects mixed accidentals" {
  match try_parse("note(\"C#b Cb# C#b4\")") {
    Err(_) => ()
    Ok(_) => fail("expected Err for mixed accidentals")
  }
}

///|
test "parse_doc rejects mixed accidentals" {
  match try_parse_doc("note(\"C#b\")") {
    Err(_) => ()
    Ok(_) => fail("expected Err for mixed accidentals")
  }
}

///|
test "note(C#4) parses note with sharp and octave" {
  let pat = @mini.parse("note(\"C#4\")")
  let events = pat.events()
  inspect(events.length(), content="1")
  @debug.assert_eq(pitch_of(events[0].value), Some(61.0))
}

///|
test "chord(C#) parses C-sharp major" {
  let pat = @mini.parse("chord(\"C#\")")
  let events = pat.events()
  inspect(events.length(), content="3")
  let notes = events.map(ev => pitch_of(ev.value))
  assert_true(notes.contains(Some(61.0))) // C#4
  assert_true(notes.contains(Some(65.0))) // F4
  assert_true(notes.contains(Some(68.0))) // G#4
}

///|
test "chord(F#m7) parses F-sharp minor 7" {
  let pat = @mini.parse("chord(\"F#m7\")")
  let events = pat.events()
  inspect(events.length(), content="4")
  let notes = events.map(ev => pitch_of(ev.value))
  assert_true(notes.contains(Some(66.0))) // F#4
  assert_true(notes.contains(Some(69.0))) // A4
  assert_true(notes.contains(Some(73.0))) // C#5
  assert_true(notes.contains(Some(76.0))) // E5
}

///|
test "chord(Bb) parses B-flat major" {
  let pat = @mini.parse("chord(\"Bb\")")
  let events = pat.events()
  inspect(events.length(), content="3")
  let notes = events.map(ev => pitch_of(ev.value))
  assert_true(notes.contains(Some(70.0))) // Bb4
  assert_true(notes.contains(Some(74.0))) // D5
  assert_true(notes.contains(Some(77.0))) // F5
}

///|
test "chord(C) produces same events each cycle" {
  let pat = @mini.parse("chord(\"C\")")
  let arc1 = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let arc2 = @pattern.TimeSpan(
    @time.Rational::from_int(1),
    @time.Rational::from_int(2),
  )
  let events1 = pat.events(during=arc1)
  let events2 = pat.events(during=arc2)
  inspect(events1.length(), content="3")
  inspect(events2.length(), content="3")
  // Verify events in both cycles have the same note values
  for ev in events1 {
    let note = pitch_of(ev.value)
    assert_true(note == Some(60.0) || note == Some(64.0) || note == Some(67.0))
  }
  for ev in events2 {
    let note = pitch_of(ev.value)
    assert_true(note == Some(60.0) || note == Some(64.0) || note == Some(67.0))
  }
}

///|
test "chord(C) and note(60 64 67) produce identical events" {
  let pat1 = @mini.parse("chord(\"C\")")
  let pat2 = @mini.parse("note(\"60 64 67\")")
  let arc = @pattern.TimeSpan(
    @time.Rational::from_int(0),
    @time.Rational::from_int(1),
  )
  let events1 = pat1.events(during=arc)
  let events2 = pat2.events(during=arc)
  inspect(events1.length(), content="3")
  inspect(events2.length(), content="3")
  // Same notes (order may differ since chord uses stack and note uses sequence)
  let notes1 = events1.map(ev => pitch_of(ev.value))
  let notes2 = events2.map(ev => pitch_of(ev.value))
  for n in [Some(60.0), Some(64.0), Some(67.0)] {
    assert_true(notes1.contains(n))
    assert_true(notes2.contains(n))
  }
}

///|
test "explicit chord notation compiles with named chords weights repeats and rests" {
  let events = @mini.parse("chord(\"[C {60,63,68}@2]*2 ~\")").events()
  assert_true(events.map(event => pitch_of(event.value)).contains(Some(60.0)))
  assert_true(events.map(event => pitch_of(event.value)).contains(Some(63.0)))
  assert_true(events.map(event => pitch_of(event.value)).contains(Some(68.0)))
  assert_true(events.map(event => pitch_of(event.value)).contains(Some(64.0)))
}

///|
test "malformed explicit chord notation is rejected" {
  for
    atom in [
      "{}", "{60,}", "{60,,63}", "{60, 63}", "{60,60}", "{63,60}", "{128}", "{60",
    ] {
    assert_true(try_parse("chord(\"" + atom + "\")") is Err(_))
  }
}

///|
/// Each event's instrument and pitch, or its drum.
fn sound_names(events : Array[@pattern.Event[@score.ScoreEvent]]) -> String {
  events
  .map(event => {
    match event.value.sound {
      Note(instrument, pitch~) => "\{instrument.name()}:\{pitch}"
      Play(sample, pitch~) => "\{sample.name()}:\{pitch}"
      Hit(drum) => drum.name()
    }
  })
  .join(" ")
}

///|
test ".s chooses each note's instrument at its onset" {
  inspect(
    sound_names(@mini.parse("note(\"60 62 64 65\").s(\"bass pad\")").events()),
    content="bass:60 bass:62 pad:64 pad:65",
  )
  inspect(
    sound_names(@mini.parse("note(\"60\")").events()),
    content="triangle:60",
  )
  // The outer `.s` wins; drums beside chosen notes keep their hits.
  inspect(
    sound_names(
      @mini.parse("stack(s(\"bd\"), note(\"60\").s(\"bass\").s(\"pad\"))").events(),
    ),
    content="bd pad:60",
  )
}

///|
test "s plays drums and samples at the sample's root; .s plays notes on samples" {
  inspect(
    sound_names(@mini.parse("s(\"bd ping burst\")").events()),
    content="bd ping:69 burst:60",
  )
  // A sample plays each note's pitch; the outer `.s` still wins.
  inspect(
    sound_names(@mini.parse("note(\"60 72\").s(\"ping bass\")").events()),
    content="ping:60 bass:72",
  )
  inspect(
    sound_names(@mini.parse("note(\"48\").s(\"pad\").s(\"ping\")").events()),
    content="ping:48",
  )
  // Recorded sample names hold an underscore and end in a digit.
  inspect(
    sound_names(@mini.parse("s(\"piano_c2 mbira_fs5 kalimba_cs5\")").events()),
    content="piano_c2:36 mbira_fs5:78 kalimba_cs5:73",
  )
  inspect(
    sound_names(@mini.parse("note(\"62\").s(\"upright_a4\")").events()),
    content="upright_a4:62",
  )
}

///|
test ".s names instruments of notes only" {
  for
    case in [
      ("s(\"bass\")", "position 3: unknown drum or sample name 'bass'"),
      (
        "note(\"60\").s(\"bd\")", "position 14: unknown instrument or sample name 'bd'",
      ),
      (
        "s(\"ping\").s(\"bass\")", "position 13: .s(\"...\") chooses the instrument of notes, and drums have none",
      ),
      // The sample number is set from the sound; no method names it.
      (
        "note(\"60\").sample_number(1)", "position 11: unknown method 'sample_number'",
      ),
      (
        "s(\"bd\").s(\"bass\")", "position 11: .s(\"...\") chooses the instrument of notes, and drums have none",
      ),
      (
        "let beat = stack(s(\"bd\"), note(\"60\")); beat.s(\"bass\")", "position 47: .s(\"...\") chooses the instrument of notes, and drums have none",
      ),
    ] {
    match try_parse(case.0) {
      Err(problem) => assert_eq(problem.to_string(), case.1)
      Ok(_) => fail("expected \{case.0} to be refused")
    }
  }
}

///|
test ".s keeps exact origins; default instruments keep chord tone paths" {
  let draft = @mini.Draft("chord(\"C\").s(\"pluck\")")
  let events = draft_snapshot(draft).query(draft_arc())
  inspect(
    sound_names(events.map(event => event.event())),
    content="pluck:60 pluck:64 pluck:67",
  )
  for event in events {
    assert_true(draft.locate_origin(event.origin()) is Located(_, _))
  }
  // The default instrument is set in each atom, not by a merge.
  let plain = draft_snapshot(@mini.Draft("chord(\"C\")")).query(draft_arc())
  let paths = plain.map(event => event.pattern_node_path())
  assert_true(paths[0] != paths[1] && paths[1] != paths[2])
}

///|
test "methods_after names the methods the compiler accepts after a receiver" {
  let pattern = [
    "fast", "slow", "fadeIn", "fadeOut", "gate", "rev", "iter", "ply", "degradeBy",
    "lpf", "hpf", "attack", "hold", "release", "gain", "pan", "room", "delay", "duck",
    "param", "begin", "end", "speed", "slice", "loopAt", "every", "jux",
  ]
  let notes = [..pattern, "s"]
  let song = "song(section(\"a\", 4, s(\"bd\")), part(\"p\", \"a\"))"
  for
    case in [
      ("note(\"C4\")", notes),
      ("chord(\"C\").fast(2)", notes),
      ("silence()", notes),
      ("let lead = note(\"C4\"); lead.fast(2)", notes),
      ("note(\"C4\").s(\"bass\")", notes),
      ("(note(\"C4\"))", notes),
      ("s(\"bd\")", pattern),
      ("stack(s(\"bd\"), note(\"C4\"))", pattern),
      ("note(\"C4\") + s(\"bd\")", pattern),
      ("let beat = s(\"bd\"); beat", pattern),
      (
        "let beat = s(\"bd\"); let both = stack(beat, note(\"C4\")); both", pattern,
      ),
      // A binding may take a signal's name; at a pattern it is a reference.
      ("let sine = s(\"bd\"); sine", pattern),
      (song, ["repeat"]),
      ("\{song}.repeat()", []),
      // Not a receiver: a signal, an unknown name, unfinished code, a statement.
      ("saw", []),
      ("lead", []),
      ("note(\"C4\"", []),
      ("bpm(120)", []),
    ] {
    let (receiver, expected) = case
    let names = @mini.methods_after(receiver).map(call => call.name)
    assert_eq(names, expected, msg=receiver)
  }
}

///|
/// A score that writes `call` with `arguments` in the call's position.
fn written_in_position(call : @mini.Call, arguments : Array[String]) -> String {
  let written = "\{call.name}(\{arguments.join(", ")})"
  let song = "section(\"a\", 4, s(\"bd\")), part(\"p\", \"a\")"
  match call.position {
    Declaration => "\{written}; s(\"bd\")"
    Arrangement => written
    Pattern => written
    SongItem => "song(\{song}, \{written})"
    AfterSong => "song(\{song}).\{written}"
    AfterPattern => "chord(\"Cm9 Abmaj7#11\").\{written}"
    Callback => "note(\"C4\").jux(\{written})"
    AfterSignal => "note(\"C4\").gain(sine.\{written})"
  }
}

///|
/// A value for `argument` that its call accepts.
fn sample(argument : @mini.Argument) -> String raise {
  match argument.kind {
    Drums => "\"bd\""
    Instruments => "\"bass\""
    Callback => "rev()"
    Control => "sine.range(0.2, 0.8)"
    Pattern => "s(\"bd\")"
    SongItem => "section(\"a\", 4, s(\"bd\")), part(\"p\", \"a\")"
    Number =>
      match argument.name {
        "tempo" | "factor" | "cycles" | "k" | "n" | "length" | "to" => "2"
        "fraction"
        | "p"
        | "from"
        | "left_beats"
        | "right_beats"
        | "feedback"
        | "damping"
        | "drive"
        | "compression" => "0.5"
        "start" => "8"
        name => fail("no sample for number '\{name}'")
      }
    Text =>
      match argument.name {
        "notes" => "\"C4 E4\""
        "chords" => "\"C Am\""
        "name" => "\"x\""
        "section" => "\"a\""
        "prefix" => "\"f\""
        "id" => "\"occ_0123456789abcdef0123456789abcdef\""
        "pattern" => "\"0 1\""
        "bounds" => "\"C3 D5\""
        "spacing" => "\"drop2\""
        "pitch" => "\"D4\""
        "bass" => "\"root\""
        "mode" => "\"nearest\""
        name => fail("no sample for text '\{name}'")
      }
  }
}

///|
test "every vocabulary call parses as it describes its arguments" {
  let param_spec = @sound.ControlSpec::new(
    "x",
    key=OnsetParam(0),
    ownership=VoiceOnset,
    min=0.0,
    max=1.0,
    default=0.5,
  )
  let param_catalog = @sound.Catalog::standard().add_instrument("plate", controls=[
    param_spec,
  ])
  for call in @mini.vocabulary().calls {
    let required = call.required.map(argument => sample(argument))
    let optional = call.optional.map(argument => sample(argument))
    // A second song item, so that the song names its parts once.
    let repeated = match call.repeated {
      Some({ kind: SongItem, .. }) => ["part(\"q\", \"a\")"]
      Some(argument) => [sample(argument)]
      None => []
    }
    for
      arguments in [
        required,
        [..required, ..optional],
        [..required, ..optional, ..repeated],
      ] {
      if call.name == "param" {
        let written = "\{call.name}(\{arguments.join(", ")})"
        let source = match call.position {
          AfterPattern => "note(\"C4\").s(\"plate\").\{written}"
          Callback => "note(\"C4\").s(\"plate\").jux(\{written})"
          _ => written_in_position(call, arguments)
        }
        let input = @mini.PlaybackInput::text(source, catalog=param_catalog)
        let ok = try {
          ignore(input.lower())
          true
        } catch {
          _ => false
        }
        assert_true(ok, msg=source)
      } else {
        let source = written_in_position(call, arguments)
        assert_true(compile_text(source) is Ok(_), msg=source)
      }
    }
  }
}

///|
test "every vocabulary sample plays through s and .s" {
  let samples = @mini.vocabulary().samples
  assert_true(samples.length() > 0)
  for sample in samples {
    for
      source in ["s(\"\{sample.name}\")", "note(\"C4\").s(\"\{sample.name}\")"] {
      assert_true(compile_text(source) is Ok(_), msg=source)
    }
  }
}

///|
test "every vocabulary instrument preview compiles cleanly" {
  let instruments = @mini.vocabulary().instruments
  for inst in [instruments.default, ..instruments.others] {
    let source = "bpm(120); note(\"\{inst.preview.pitch}\").s(\"\{inst.name}\").gate(\{inst.preview.gate})"
    assert_true(compile_text(source) is Ok(_), msg=source)
  }
}

///|
test "unknown names are errors that list their position's names" {
  for
    case in [
      ("note(\"60\").wobble(1)", "position 11: unknown method 'wobble'"),
      (
        "note(\"60\").jux(spin)", "jux() expects a pattern transform; got 'spin'",
      ),
      (
        "note(\"60\").gain(sine.wobble(2))", "unknown signal method 'wobble'; use range, fast, or slow",
      ),
      (
        "song(verse(\"a\"))", "expected bpm(...), section(...), part(...), part_id(...), or fill(...)",
      ),
      ("+", "expected 's(', 'note(', 'chord(', 'silence()', 'stack(', or '('"),
    ] {
    let (source, message) = case
    match compile_text(source) {
      Err(problem) =>
        assert_true(
          problem.to_string().contains(message),
          msg=problem.to_string(),
        )
      Ok(_) => fail("expected an error: \{source}")
    }
  }
}

///|
/// The first curve of the graph whose signal starts at `needle` in `source`.
fn signal_curve_at(
  source : String,
  needle : String,
) -> (@mini.SignalGraph, @mini.SignalCurve) raise {
  let graphs = (try! @mini.Draft(source)).signal_graphs(buckets=16)
  let start = source.find(needle).unwrap()
  guard graphs.search_by(graph => graph.range().start() == start) is Some(index) else {
    abort("no signal graph at \{needle}")
  }
  (graphs[index], graphs[index].curves()[0])
}

///|
test "signal graphs follow transforms around the control" {
  // The chain's slow(4) applies after the control, so the saw takes 4 cycles.
  let (graph, curve) = signal_curve_at(
    "note(\"C2\").lpf(saw.range(200, 4000)).slow(4)", "saw",
  )
  assert_eq(graph.window(), @time.Rational::from_int(4))
  assert_eq(
    (curve.first().get(), curve.last().get()),
    (Some(200.0), Some(4000.0)),
  )
  // jux plays a reversed copy on the right: a second curve that falls.
  let (graph, _) = signal_curve_at(
    "note(\"C2\").lpf(saw.range(200, 4000)).jux(rev())", "saw",
  )
  let curves = graph.curves()
  assert_eq(curves.length(), 2)
  assert_eq(
    (curves[0].first().get(), curves[0].last().get()),
    (Some(200.0), Some(4000.0)),
  )
  assert_eq(
    (curves[1].first().get(), curves[1].last().get()),
    (Some(4000.0), Some(200.0)),
  )
  // every(3) repeats every 3 cycles; a half-cycle saw still fills whole cycles.
  let (graph, _) = signal_curve_at(
    "note(\"C2\").pan(saw.fast(2)).every(3, fast(2))", "saw",
  )
  assert_eq(graph.window(), @time.Rational::from_int(3))
  // An outer gain multiplies an inner one: C2 follows saw × isaw, C3 isaw.
  let (graph, _) = signal_curve_at(
    "stack(note(\"C2\").gain(saw), note(\"C3\")).gain(isaw)", "isaw",
  )
  @debug.assert_eq(
    graph.curves().map(curve => (curve.first().get(), curve.last().get())),
    [(Some(1.0), Some(0.0)), (Some(0.0), Some(0.0))],
  )
}

///|
test "signal graphs size one-shot signals to where their change ends" {
  // Base ramp ends at 1 cycle.
  let (graph, curve) = signal_curve_at("note(\"C2\").gain(ramp)", "ramp")
  assert_eq(graph.window(), @time.Rational::from_int(1))
  assert_eq((curve.first().get(), curve.last().get()), (Some(0.0), Some(1.0)))

  // ramp.slow(4) rises over 4 cycles rather than the 64-cycle maximum.
  let (graph, curve) = signal_curve_at(
    "note(\"C2\").gain(ramp.slow(4))", "ramp",
  )
  assert_eq(graph.window(), @time.Rational::from_int(4))
  assert_eq((curve.first().get(), curve.last().get()), (Some(0.0), Some(1.0)))

  // ramp.fast(2) finishes at 1/2 cycle.
  let (graph, curve) = signal_curve_at(
    "note(\"C2\").gain(ramp.fast(2))", "ramp",
  )
  assert_eq(graph.window(), @time.Rational(1L, 2L))
  assert_eq((curve.first().get(), curve.last().get()), (Some(0.0), Some(1.0)))

  // range preserves the one-shot window; decimal slow stays exact.
  let (graph, curve) = signal_curve_at(
    "note(\"C2\").gain(ramp.range(2, 6).slow(2))", "ramp",
  )
  assert_eq(graph.window(), @time.Rational::from_int(2))
  assert_eq((curve.first().get(), curve.last().get()), (Some(2.0), Some(6.0)))

  let (graph, _) = signal_curve_at("note(\"C2\").gain(ramp.slow(2.5))", "ramp")
  assert_eq(graph.window(), @time.Rational(5L, 2L))

  // Outer slow, rev, and jux transforms propagate cleanly.
  let (graph, _) = signal_curve_at("note(\"C2\").gain(ramp).slow(4)", "ramp")
  assert_eq(graph.window(), @time.Rational::from_int(4))

  let (graph, _) = signal_curve_at(
    "note(\"C2\").gain(ramp.slow(4)).rev()", "ramp",
  )
  assert_eq(graph.window(), @time.Rational::from_int(4))

  // rev mirrors whole cycles, so ramp.fast(2).rev() falls in [1/2, 1).
  let (graph, _) = signal_curve_at(
    "note(\"C2\").gain(ramp.fast(2)).rev()", "ramp",
  )
  assert_eq(graph.window(), @time.Rational::from_int(1))

  // jux copies with a slower right channel: window covers the longer curve.
  let (graph, _) = signal_curve_at(
    "note(\"C2\").gain(ramp.slow(2)).jux(slow(2))", "ramp",
  )
  assert_eq(graph.curves().length(), 2)
  assert_eq(graph.window(), @time.Rational::from_int(4))

  // Constant inner gain does not force a 1-cycle floor on a fast ramp.
  let (graph, _) = signal_curve_at(
    "note(\"C2\").gain(0.5).gain(ramp.fast(2))", "ramp",
  )
  assert_eq(graph.window(), @time.Rational(1L, 2L))

  // Combined with periodic signals: covers both the change end and the period.
  let (graph, _) = signal_curve_at(
    "stack(note(\"C2\").gain(saw.slow(2)), note(\"C3\")).gain(ramp.slow(4))", "ramp",
  )
  assert_eq(graph.window(), @time.Rational::from_int(4))

  let (graph, _) = signal_curve_at(
    "stack(note(\"C2\").gain(saw.slow(4)), note(\"C3\")).gain(ramp.slow(2))", "ramp",
  )
  assert_eq(graph.window(), @time.Rational::from_int(4))

  let (graph, _) = signal_curve_at(
    "note(\"C2\").gain(saw).gain(ramp.fast(2))", "ramp",
  )
  assert_eq(graph.window(), @time.Rational::from_int(1))

  let (graph, _) = signal_curve_at(
    "note(\"C2\").gain(ramp.slow(4)).every(3, fast(2))", "ramp",
  )
  assert_eq(graph.window(), @time.Rational::from_int(4))

  let (graph, _) = signal_curve_at(
    "note(\"C2\").gain(ramp.slow(2)).every(3, fast(2))", "ramp",
  )
  assert_eq(graph.window(), @time.Rational::from_int(3))

  // Periodic signals keep their existing windows unchanged.
  let (graph, _) = signal_curve_at("note(\"C2\").gain(saw)", "saw")
  assert_eq(graph.window(), @time.Rational::from_int(1))
  let (graph, _) = signal_curve_at("note(\"C2\").gain(saw.slow(4))", "saw")
  assert_eq(graph.window(), @time.Rational::from_int(4))
  let (graph, _) = signal_curve_at("note(\"C2\").gain(saw.fast(2))", "saw")
  assert_eq(graph.window(), @time.Rational::from_int(1))
  let (graph, _) = signal_curve_at("note(\"C2\").gain(saw.slow(100))", "saw")
  assert_eq(graph.window(), @time.Rational::from_int(64))

  // One-shot signals exceeding 64 cycles clamp to 64.
  let (graph, curve) = signal_curve_at(
    "note(\"C2\").gain(ramp.slow(100))", "ramp",
  )
  assert_eq(graph.window(), @time.Rational::from_int(64))
  assert_eq((curve.first().get(), curve.last().get()), (Some(0.0), Some(0.64)))
}

///|
test "signal graphs place song sections on the song timeline" {
  // Section b starts at cycle 4 and lasts 4 cycles, so a fade over 8 cycles
  // only reaches halfway before the section ends.
  let source =
    #|song(section("a", 4, note("C2")),
    #|  section("b", 4, note("C2").gain(saw.range(1, 0).slow(8))),
    #|  part("p1", "a"), part("p2", "b"))
  let (graph, curve) = signal_curve_at(source, "saw")
  assert_true(graph.is_song())
  assert_eq(graph.window(), @time.Rational::from_int(8))
  assert_eq(curve.spans(), [
    @pattern.TimeSpan(@time.Rational::from_int(4), @time.Rational::from_int(8)),
  ])
  assert_eq((curve.first().get(), curve.last().get()), (Some(1.0), Some(0.5)))
  // No value while section a plays, then the fade's top in b's first bucket.
  assert_true(curve.highs()[0].is_absent())
  assert_eq(curve.highs()[8].get(), Some(1.0))
}

///|
test "signal previews distinguish a valid empty graph from invalid input" {
  let draft = @mini.Draft("note(\"C2\")")
  assert_eq(draft.signal_graphs(buckets=16).length(), 0)
  for buckets in [0, -1, 2147483647] {
    let result = Ok(draft.signal_graphs(buckets~)) catch { e => Err(e) }
    assert_true(result is Err(InvalidBucketCount))
  }
  let invalid = @mini.Draft("note(\"C2\").lpf(saw.range(1, 0)")
  let result = Ok(invalid.signal_graphs(buckets=16)) catch { e => Err(e) }
  assert_true(result is Err(Source(Mistake(_, _))))
}

///|
test "a signal keeps its identity across unrelated edits and loses it when its own text changes" {
  let source = "note(\"C2\").lpf(saw.range(200, 4000))"
  let draft = try! @mini.Draft(source)
  // Every signal identity the draft holds is found by scanning small serials.
  let epoch = draft.state().version().to_json()
  guard epoch is Array([Number(epoch, ..), _]) else { fail("no epoch") }
  let epoch = epoch.to_int64()
  let find = () => {
    for serial in 1L..<64L {
      if draft.wire_lookup().locate_signal(epoch, serial) is Some(range) {
        return Some((serial, range.start(), range.end()))
      }
    }
    None
  }
  guard find() is Some((serial, start, end)) else { fail("no signal") }
  assert_eq((start, end), (15, 35))
  // Inserting a note before the signal moves it but keeps its identity.
  ignore(
    draft.edit(
      @mini.EditTransaction::EditTransaction(base=draft.state().version(), edits=[
        @mini.TextEdit::TextEdit(from=8, to=8, inserted=" E2"),
      ]),
    ),
  )
  guard draft.wire_lookup().locate_signal(epoch, serial) is Some(moved) else {
    fail("signal identity lost after an unrelated edit")
  }
  assert_eq((moved.start(), moved.end()), (18, 38))
  // Editing the signal's own range retires it.
  ignore(
    draft.edit(
      @mini.EditTransaction::EditTransaction(base=draft.state().version(), edits=[
        @mini.TextEdit::TextEdit(from=28, to=32, inserted="8000"),
      ]),
    ),
  )
  assert_true(draft.wire_lookup().locate_signal(epoch, serial) is None)
}

///|
/// `source` compiled as text input.
fn compile_text(
  source : String,
) -> Result[@mini.CompiledMaterial[@pattern.EventOrigin], @mini.SourceProblem] {
  let input = @mini.PlaybackInput::text(source) catch {
    _ => abort("draft identities exhausted")
  }
  try input.lower() catch {
    problem => Err(problem)
  } noraise {
    compiled => Ok(compiled)
  }
}

///|
/// Which events `?` and `degradeBy` drop follows the content they apply to,
/// however deeply it nests and through bindings. It must not change, or saved
/// scores play differently.
test "degrade seeds follow nested content and stay fixed" {
  let sources = [
    "note(\"[60 64 67 72]*4?\").fast(2)", "let m = note(\"[60 62]*8\").rev(); stack(m.degradeBy(0.5), m.fast(2).jux(rev()).degradeBy(0.5))",
    "note(\"60 [62 64]? 65(3,8)?\").every(2, fast(2)).gain(\"0.2 0.4\").degradeBy(0.3)",
  ]
  let kept = sources.map(source => {
    (@mini.parse(source) catch { e => abort(e.to_string()) })
    .events()
    .filter_map(event => {
      event.whole.map(whole => "\{whole.begin.num}/\{whole.begin.den}")
    })
    .join(" ")
  })
  assert_eq(kept, [
    "1/32 1/16 5/32 3/16 1/4 9/32 11/32 15/32 17/32 9/16 19/32 11/16 3/4 27/32 15/16",
    "15/16 7/8 13/16 11/16 9/16 1/2 7/16 3/8 5/16 3/16 1/8 1/16 15/32 1/4 3/16 1/8 3/32 1/16 31/32 7/8 13/16 25/32 3/4 23/32 11/16 19/32 9/16 9/16 19/32 11/16 23/32 3/4 25/32 13/16 7/8 31/32 1/16 3/32 1/8 3/16 1/4 15/32",
    "11/24 1/2 2/3 3/4 23/24",
  ])
}

///|
/// A binding used twice doubles the layers it plays at every level, but
/// building the document stays proportional to the source.
test "documents of deeply shared bindings build without copying them" {
  let defs = ["let a0 = note(\"60 64\")"]
  for i in 1..<=24 {
    defs.push("let a\{i} = a\{i - 1} + a\{i - 1}.fast(2)")
  }
  assert_true(try_parse_doc(defs.join("; ") + "; a24") is Ok(_))
}

///|
test "parse delay method adds a shared stereo delay send" {
  let pat = @mini.parse("s(\"bd\").delay(0.625)")
  let events = pat.events()
  inspect(events.length(), content="1")
  assert_true(drum_of(events[0].value) == Some("bd"))
  guard events[0].value.controls.get(DelaySend) is Some(send) else {
    abort("expected delay send")
  }
  assert_true((send - 0.625).abs() < 0.000001)
}

///|
test "delay send must stay between zero and one" {
  for source in ["s(\"bd\").delay(-0.01)", "s(\"bd\").delay(1.01)"] {
    match try_parse(source) {
      Ok(_) => abort("expected invalid delay send to fail")
      Err(problem) =>
        assert_true(
          problem.to_string().contains("delay() expects a send between 0 and 1"),
        )
    }
  }
}

///|
test "delay send accepts constants, patterns, and signals in range, and rejects extra args" {
  for
    source in [
      "note(\"C4 E4\").delay(\"0.2 0.6\")", "chord(\"Am G\").s(\"pluck\").delay(sine.range(0, 0.5))",
      "s(\"bd sd\").room(0.3).delay(0.4)",
    ] {
    assert_true(try_parse(source) is Ok(_), msg=source)
  }
  let one = @mini.parse("note(\"C4\").delay(0.4)").events()
  assert_eq(one[0].value.controls.get(DelaySend), Some(0.4))
  assert_true(try_parse("note(\"C4\").delay(0.4, 0.5)") is Err(_))
}

///|
fn check_declaration(
  text : String,
  window : @pattern.QueryWindow,
) -> @mini.ScoreInfo raise {
  match @mini.Draft(text).check_playback_within(window) {
    Ok(playable) => playable
    Err(diagnostic) => raise diagnostic.problem()
  }
}

///|
test "top-level delay() declaration configures shared delay bus" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 16L)).unwrap()

  // Default when omitted: (0.75, 1.0, 0.42, 0.35)
  let default_cfg = check_declaration("note(\"C4\").delay(0.4)", window).delay()
  assert_eq(default_cfg, @mini.DelayConfig::default())
  assert_eq(default_cfg.left_beats(), 0.75)
  assert_eq(default_cfg.right_beats(), 1.0)
  assert_eq(default_cfg.feedback(), 0.42)
  assert_eq(default_cfg.damping(), 0.35)

  // Single arg: right_beats defaults to left_beats (no hidden 4/3 multiplier)
  let one_arg = check_declaration("delay(0.5); note(\"C4\").delay(0.4)", window).delay()
  assert_eq(one_arg.left_beats(), 0.5)
  assert_eq(one_arg.right_beats(), 0.5)
  assert_eq(one_arg.feedback(), 0.42)
  assert_eq(one_arg.damping(), 0.35)

  // Two args: explicit left and right beats
  let two_args = check_declaration(
    "delay(0.75, 1); note(\"C4\").delay(0.4)", window,
  ).delay()
  assert_true((two_args.left_beats() - 0.75).abs() < 1.0e-9)
  assert_eq(two_args.right_beats(), 1.0)
  assert_eq(two_args.feedback(), 0.42)
  assert_eq(two_args.damping(), 0.35)

  // Four args alongside bpm() in either order
  let four_args = check_declaration(
    "bpm(108); delay(0.75, 1, 0.65, 0.5); note(\"C4\").delay(0.4)", window,
  )
  assert_eq(four_args.bpm(), 108.0)
  assert_true((four_args.delay().left_beats() - 0.75).abs() < 1.0e-9)
  assert_eq(four_args.delay().right_beats(), 1.0)
  assert_true((four_args.delay().feedback() - 0.65).abs() < 1.0e-9)
  assert_eq(four_args.delay().damping(), 0.5)

  let reversed_order = check_declaration(
    "delay(0.5, 0.75, 0.6); bpm(96); s(\"bd\").delay(0.3)", window,
  )
  assert_eq(reversed_order.bpm(), 96.0)
  assert_eq(reversed_order.delay().left_beats(), 0.5)
  assert_true((reversed_order.delay().right_beats() - 0.75).abs() < 1.0e-9)
  assert_true((reversed_order.delay().feedback() - 0.6).abs() < 1.0e-9)
  assert_eq(reversed_order.delay().damping(), 0.35)

  // Top-level delay() before song(...)
  let song_src = "delay(0.75, 1, 0.65, 0.5); song(bpm(108), section(\"a\", 1, s(\"bd\").delay(0.4)), part(\"a1\", \"a\"))"
  let playable_song = check_declaration(song_src, window)
  assert_eq(playable_song.bpm(), 108.0)
  assert_true((playable_song.delay().left_beats() - 0.75).abs() < 1.0e-9)
  assert_eq(playable_song.delay().right_beats(), 1.0)
  assert_true((playable_song.delay().feedback() - 0.65).abs() < 1.0e-9)
  assert_eq(playable_song.delay().damping(), 0.5)
}

///|
test "delay() declaration rejects duplicates, out-of-range values, and extra args" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 16L)).unwrap()
  let cases = [
    ("delay(0); note(\"C4\")", "delay() requires a finite positive left_beats"),
    (
      "delay(-0.5); note(\"C4\")", "delay() requires a finite positive left_beats",
    ),
    (
      "delay(0.5, 0); note(\"C4\")", "delay() requires a finite positive right_beats",
    ),
    (
      "delay(0.5, -1); note(\"C4\")", "delay() requires a finite positive right_beats",
    ),
    (
      "delay(0.5, 0.5, -0.1); note(\"C4\")", "delay() requires feedback between 0 and 0.95",
    ),
    (
      "delay(0.5, 0.5, 0.96); note(\"C4\")", "delay() requires feedback between 0 and 0.95",
    ),
    (
      "delay(0.5, 0.5, 0.5, -0.1); note(\"C4\")", "delay() requires damping between 0 and 0.95",
    ),
    (
      "delay(0.5, 0.5, 0.5, 0.96); note(\"C4\")", "delay() requires damping between 0 and 0.95",
    ),
    ("delay(0.5); delay(0.75); note(\"C4\")", "duplicate delay(...)"),
    (
      "song(delay(0.75), section(\"a\", 1, s(\"bd\")), part(\"a1\", \"a\"))", "expected bpm(...), section(...), part(...), part_id(...), or fill(...)",
    ),
    (
      "delay(0.5); song(delay(0.75), section(\"a\", 1, s(\"bd\")), part(\"a1\", \"a\"))",
      "expected bpm(...), section(...), part(...), part_id(...), or fill(...)",
    ),
    ("delay(0.5, 0.5, 0.5, 0.5, 0.5); note(\"C4\")", "expected ')'"),
  ]
  for (source, expected) in cases {
    let res : Result[@mini.ScoreInfo, String] = Ok(
      check_declaration(source, window),
    ) catch {
      err => Err(err.to_string())
    }
    match res {
      Ok(_) => abort("expected invalid delay declaration to fail: " + source)
      Err(message) => assert_true(message.contains(expected), msg=message)
    }
  }
}

///|
test "master() declaration parses drive and optional compression with transparent default" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 16L)).unwrap()
  let default_cfg = check_declaration("note(\"C4\")", window).master()
  assert_eq(default_cfg, @mini.MasterConfig::default())
  assert_true(default_cfg.is_transparent())
  assert_eq(default_cfg.drive(), 0.0)
  assert_eq(default_cfg.compression(), 0.0)

  let drive_only = check_declaration("master(0.35); note(\"C4\")", window).master()
  assert_true(!drive_only.is_transparent())
  assert_true((drive_only.drive() - 0.35).abs() < 1.0e-9)
  assert_eq(drive_only.compression(), 0.0)

  let full = check_declaration(
    "bpm(124); delay(0.75, 1); master(0.4, 0.5); note(\"C4\")", window,
  )
  assert_eq(full.bpm(), 124.0)
  assert_true((full.master().drive() - 0.4).abs() < 1.0e-9)
  assert_true((full.master().compression() - 0.5).abs() < 1.0e-9)

  let song_src = "master(0.25, 0.6); song(bpm(110), section(\"a\", 1, s(\"bd\")), part(\"a1\", \"a\"))"
  let playable_song = check_declaration(song_src, window)
  assert_eq(playable_song.bpm(), 110.0)
  assert_true((playable_song.master().drive() - 0.25).abs() < 1.0e-9)
  assert_true((playable_song.master().compression() - 0.6).abs() < 1.0e-9)
}

///|
test "master() declaration rejects duplicates, out-of-range values, and extra args" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 16L)).unwrap()
  let cases = [
    ("master(-0.1); note(\"C4\")", "master() requires drive between 0 and 1"),
    ("master(1.1); note(\"C4\")", "master() requires drive between 0 and 1"),
    (
      "master(0.3, -0.1); note(\"C4\")", "master() requires compression between 0 and 1",
    ),
    (
      "master(0.3, 1.5); note(\"C4\")", "master() requires compression between 0 and 1",
    ),
    ("master(0.2); master(0.4); note(\"C4\")", "duplicate master(...)"),
    ("master(0.2, 0.3, 0.4); note(\"C4\")", "expected ')'"),
  ]
  for (source, expected) in cases {
    let res : Result[@mini.ScoreInfo, String] = Ok(
      check_declaration(source, window),
    ) catch {
      err => Err(err.to_string())
    }
    match res {
      Ok(_) => abort("expected invalid master declaration to fail: " + source)
      Err(message) => assert_true(message.contains(expected), msg=message)
    }
  }
}

///|
test ".duck() parses constant depth, modulated signals, and rejects out-of-range values" {
  let draft = @mini.Draft("note(\"C3\").s(\"pad\").duck(0.6)")
  let events = draft_snapshot(draft).query(draft_arc())
  assert_eq(events.length(), 1)
  let duck_depth = events[0].controls().value(Duck).unwrap_or(-1.0)
  assert_true((duck_depth - 0.6).abs() < 1.0e-9)

  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 16L)).unwrap()
  // Continuous signal modulation works like other 0..1 controls.
  ignore(check_declaration("note(\"C3\").duck(sine.range(0, 0.8))", window))

  for invalid in ["note(\"C3\").duck(-0.1)", "note(\"C3\").duck(1.1)"] {
    let result : Result[@mini.ScoreInfo, String] = Ok(
      check_declaration(invalid, window),
    ) catch {
      err => Err(err.to_string())
    }
    match result {
      Ok(_) => abort("expected invalid duck depth to fail: " + invalid)
      Err(message) =>
        assert_true(
          message.contains("duck() expects a depth between 0 and 1"),
          msg=message,
        )
    }
  }
}

///|
test ".every() accepts general transforms, dot-chains, and bare rev" {
  // Control transform inside every()
  let lpf_every = @mini.Draft("note(\"60\").every(4, lpf(800))")
  let lpf_snap = draft_snapshot(lpf_every)
  let c0 = lpf_snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  let c1 = lpf_snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(1), @time.Rational::from_int(2)),
  )
  assert_eq(c0[0].controls().value(LowpassCutoff).get(), Some(800.0))
  assert_eq(c1[0].controls().value(LowpassCutoff).get(), None)

  // Dot-chained transform inside every()
  let chained = @mini.Draft("note(\"60\").every(4, fast(2).gain(0.5))")
  let ch_snap = draft_snapshot(chained)
  let ch_c0 = ch_snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  let ch_c1 = ch_snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(1), @time.Rational::from_int(2)),
  )
  assert_eq(ch_c0.length(), 2)
  assert_eq(ch_c0[0].controls().value(Gain).get(), Some(0.5))
  assert_eq(ch_c1.length(), 1)
  assert_eq(ch_c1[0].controls().value(Gain).get(), None)

  // degradeBy inside every()
  assert_true(compile_text("s(\"bd sd\").every(4, degradeBy(0.5))") is Ok(_))
  // Uniform rev() works inside every() and jux(); bare rev without parens is rejected
  assert_true(compile_text("s(\"bd sd\").every(2, rev())") is Ok(_))
  assert_true(compile_text("s(\"bd sd\").every(2, rev)") is Err(_))
  // General transform and dot-chain inside jux()
  let jux_lpf = @mini.Draft("note(\"60\").jux(lpf(600))")
  let jux_events = draft_snapshot(jux_lpf).query(draft_arc())
  assert_eq(jux_events.length(), 2)
  assert_eq(jux_events[0].controls().value(LowpassCutoff).get(), None)
  assert_eq(jux_events[1].controls().value(LowpassCutoff).get(), Some(600.0))
  assert_true(compile_text("note(\"60\").jux(fast(2).gain(0.5))") is Ok(_))
}

///|
test ".slice() computes exact slice bounds, preserves rests and LFO buses, and rejects invalid arguments" {
  let sliced = @mini.Draft("s(\"ping\").slice(8, \"0 3 [1 2] 7\")")
  let events = draft_snapshot(sliced).query(draft_arc())
  assert_eq(events.length(), 5)
  let expected_bounds : Array[(Double, Double)] = [
    (0.0, 0.125),
    (0.375, 0.5),
    (0.125, 0.25),
    (0.25, 0.375),
    (0.875, 1.0),
  ]
  for i, bounds in expected_bounds {
    let (exp_begin, exp_end) = bounds
    assert_eq(events[i].controls().value(Begin).get(), Some(exp_begin))
    assert_eq(events[i].controls().value(End).get(), Some(exp_end))
  }

  // Right-driven structure retriggers pitched notes across the cycle
  let pitched = @mini.Draft("note(\"C4 E4\").s(\"ping\").slice(4, \"0 1 2 3\")")
  let pitched_events = draft_snapshot(pitched).query(draft_arc())
  assert_eq(pitched_events.length(), 4)
  assert_eq(
    pitched_events.map(e => {
      match e.event().value.sound {
        Play(_, pitch~) => pitch.to_int()
        _ => -1
      }
    }),
    [60, 60, 64, 64],
  )

  // Rests in slice index pattern produce silence
  let gapped = @mini.Draft("s(\"ping\").slice(4, \"0 ~ 2 ~\")")
  let gapped_events = draft_snapshot(gapped).query(draft_arc())
  assert_eq(gapped_events.length(), 2)

  // Continuous LFO bus on left is preserved without time-squeezing
  let lfo_sliced = @mini.Draft(
    "s(\"ping\").lpf(sine.range(200, 2000)).slice(4, \"0 1 2 3\")",
  )
  let lfo_events = draft_snapshot(lfo_sliced).query(draft_arc())
  assert_eq(lfo_events.length(), 4)
  assert_true(lfo_events[0].controls().trace(LowpassCutoff) is Some(_))

  // Invalid slice arguments
  for
    invalid in [
      "s(\"ping\").slice(0, \"0\")", "s(\"ping\").slice(-2, \"0\")", "s(\"ping\").slice(4, \"0 4\")",
      "s(\"ping\").slice(4, \"-1\")", "s(\"ping\").slice(4, \"1.5\")",
    ] {
    assert_true(compile_text(invalid) is Err(_), msg=invalid)
  }
}

///|
test ".loopAt() slows pattern, sets LoopCycles, composes with .slice(), and rejects non-positive cycles" {
  let looped = @mini.Draft("s(\"ping\").loopAt(2)")
  let snap = draft_snapshot(looped)
  let c0 = snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(2)),
  )
  assert_eq(c0.length(), 1)
  assert_eq(c0[0].event().whole.unwrap().begin, @time.Rational(0L, 1L))
  assert_eq(c0[0].event().whole.unwrap().end_, @time.Rational(2L, 1L))
  assert_eq(c0[0].controls().value(LoopCycles).get(), Some(2.0))

  // Composing .loopAt(2).slice(8, "0 3 [1 2] 7") preserves LoopCycles and sets slice bounds
  let combo = @mini.Draft("s(\"ping\").loopAt(2).slice(8, \"0 3 [1 2] 7\")")
  let combo_events = draft_snapshot(combo).query(draft_arc())
  assert_eq(combo_events.length(), 5)
  assert_eq(combo_events[0].controls().value(LoopCycles).get(), Some(2.0))
  assert_eq(combo_events[0].controls().value(Begin).get(), Some(0.0))
  assert_eq(combo_events[0].controls().value(End).get(), Some(0.125))

  // Non-positive loopAt values fail
  for invalid in ["s(\"ping\").loopAt(0)", "s(\"ping\").loopAt(-2)"] {
    assert_true(compile_text(invalid) is Err(_), msg=invalid)
  }
}

///|
test "playback admission still enforces query cost limits on nested general .every()" {
  let window = @pattern.QueryWindow::from_span(@time.Rational(1L, 16L)).unwrap()
  let excessive = "s(\"bd sd\").every(2, fast(16).every(2, fast(16).every(2, fast(16))))"
  let result : Result[@mini.ScoreInfo, String] = Ok(
    check_declaration(excessive, window),
  ) catch {
    err => Err(err.to_string())
  }
  assert_true(result is Err(_))
}
