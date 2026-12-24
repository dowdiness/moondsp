///|
fn scramble_query(
  source : String,
  start~ : Int32 = 0,
  end~ : Int32 = 4,
) -> Array[@pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin]] raise {
  draft_snapshot(@mini.Draft(source)).query(
    @pattern.TimeSpan(
      @time.Rational::from_int(start),
      @time.Rational::from_int(end),
    ),
  )
}

///|
fn pitch_names_in_cycle(source : String, cycle : Int32) -> Array[String] raise {
  let events = scramble_query(source, start=cycle, end=cycle + 1)
  let names : Array[String] = []
  for e in events {
    if e.event().value.sound is Note(_, pitch~) {
      let name = if (pitch - 60.0).abs() < 0.01 {
        "C"
      } else if (pitch - 64.0).abs() < 0.01 {
        "E"
      } else if (pitch - 67.0).abs() < 0.01 {
        "G"
      } else if (pitch - 69.0).abs() < 0.01 {
        "A"
      } else {
        "\{pitch}"
      }
      names.push(name)
    }
  }
  names
}

///|
test "scramble(4, p) matches Issue #725 golden table for seed=0" {
  // p = 0.25
  let p25 = "note(\"C4 E4 G4 A4\").scramble(4, 0.25)"
  assert_eq(pitch_names_in_cycle(p25, 4), ["C", "E", "G", "A"])
  assert_eq(pitch_names_in_cycle(p25, 5), ["A", "E", "G", "A"])
  assert_eq(pitch_names_in_cycle(p25, 6), ["C", "E", "G", "A"])
  assert_eq(pitch_names_in_cycle(p25, 7), ["C", "E", "A", "A"])

  // p = 0.5
  let p50 = "note(\"C4 E4 G4 A4\").scramble(4, 0.5)"
  assert_eq(pitch_names_in_cycle(p50, 4), ["A", "G", "G", "A"])
  assert_eq(pitch_names_in_cycle(p50, 5), ["A", "C", "E", "G"])
  assert_eq(pitch_names_in_cycle(p50, 6), ["C", "E", "G", "E"])
  assert_eq(pitch_names_in_cycle(p50, 7), ["C", "E", "A", "A"])

  // p = 1 (and default scramble(4))
  for
    src in [
      "note(\"C4 E4 G4 A4\").scramble(4, 1)", "note(\"C4 E4 G4 A4\").scramble(4)",
      "note(\"C4 E4 G4 A4\").scramble(4, 1, 0)",
    ] {
    assert_eq(pitch_names_in_cycle(src, 4), ["A", "G", "C", "A"], msg=src)
    assert_eq(pitch_names_in_cycle(src, 5), ["A", "C", "E", "G"], msg=src)
    assert_eq(pitch_names_in_cycle(src, 6), ["C", "G", "G", "E"], msg=src)
    assert_eq(pitch_names_in_cycle(src, 7), ["C", "C", "A", "G"], msg=src)
  }
}

///|
test "scramble(4, 0) and scramble(1) leave the pattern unchanged" {
  let plain = scramble_query("note(\"C4 E4 G4 A4\")", start=0, end=4)
  for
    src in [
      "note(\"C4 E4 G4 A4\").scramble(4, 0)", "note(\"C4 E4 G4 A4\").scramble(1)",
      "note(\"C4 E4 G4 A4\").scramble(1, 1, 9)",
    ] {
    let actual = scramble_query(src, start=0, end=4)
    assert_eq(event_pitches(actual), event_pitches(plain), msg=src)
  }
}

///|
test "scramble seed is content-independent so layers jump together and edits preserve jumps" {
  // Editing E4 -> F4 keeps the exact same slot picks on cycle 5: [3, 0, 1, 2] => A C F G.
  let edited = scramble_query(
    "note(\"C4 F4 G4 A4\").scramble(4)",
    start=5,
    end=6,
  )
  assert_eq(event_pitches(edited), [69.0, 60.0, 65.0, 67.0])

  // Different seed produces a different jump sequence over cycles 0..8.
  let s0 = event_pitches(
    scramble_query("note(\"C4 E4 G4 A4\").scramble(4, 1, 0)", start=0, end=8),
  )
  let s7 = event_pitches(
    scramble_query("note(\"C4 E4 G4 A4\").scramble(4, 1, 7)", start=0, end=8),
  )
  assert_true(s0 != s7)
}

///|
test "scramble().loopCycle(4) freezes cycle 4 across every output cycle" {
  let cycle4 = pitch_names_in_cycle("note(\"C4 E4 G4 A4\").scramble(4)", 4)
  assert_eq(cycle4, ["A", "G", "C", "A"])
  let frozen = "note(\"C4 E4 G4 A4\").scramble(4).loopCycle(4)"
  for c in 0..<5 {
    assert_eq(pitch_names_in_cycle(frozen, c), cycle4)
  }
}

///|
test "scramble() diagnostics match exact Issue #725 messages and positions" {
  let cases : Array[(String, String)] = [
    (
      "note(\"C4\").scramble(0)", "scramble() requires a positive integer slot count, got 0",
    ),
    (
      "note(\"C4\").scramble(4, 1.2)", "scramble() expects a probability between 0 and 1",
    ),
    (
      "note(\"C4\").scramble(4, 0.5, -1)", "scramble() requires a non-negative integer seed, got -1",
    ),
    ("note(\"C4\").scramble(2.5)", "requires an integer"),
    ("note(\"C4\").scramble(4, 0.5, 1.5)", "requires an integer"),
  ]
  for entry in cases {
    let (source, expected) = entry
    try @mini.parse(source) catch {
      Mistake(pos, msg) => {
        assert_true(pos > 0, msg="expected positioned error for \{source}")
        assert_true(
          msg.contains(expected),
          msg="expected '\{expected}' in '\{msg}' for \{source}",
        )
      }
      other => fail("expected positioned Mistake for \{source}, got \{other}")
    } noraise {
      _ => fail("expected positioned Mistake for \{source}")
    }
  }
}

///|
test "scramble completion metadata matches Issue #725 description" {
  let found = @mini.methods_after("note(\"C4\")").filter(m => {
    m.name == "scramble"
  })
  assert_eq(found.length(), 1)
  assert_eq(
    found[0].description,
    "replace each of n slots with a random one, with probability p (default 1)",
  )
}

///|
test "scramble works inside every() and jux()" {
  // every(4, scramble(4)) applies scramble on cycles 0, 4, 8... and leaves cycles 1, 2, 3 untouched.
  let every_src = "note(\"C4 E4 G4 A4\").every(4, scramble(4))"
  assert_eq(pitch_names_in_cycle(every_src, 1), ["C", "E", "G", "A"])
  assert_eq(pitch_names_in_cycle(every_src, 4), ["A", "G", "C", "A"])

  // jux(scramble(4)) stacks original (pan -1) with scrambled (pan +1).
  let jux_events = scramble_query(
    "note(\"C4 E4 G4 A4\").jux(scramble(4))",
    start=4,
    end=5,
  )
  let left : Array[Double] = []
  let right : Array[Double] = []
  for e in jux_events {
    guard e.event().value.sound is Note(_, pitch~) else { continue }
    let pan = e.event().value.controls.get(Pan).unwrap_or(0.0)
    if pan < 0.0 {
      left.push(pitch)
    } else if pan > 0.0 {
      right.push(pitch)
    }
  }
  assert_eq(left, [60.0, 64.0, 67.0, 69.0])
  assert_eq(right, [69.0, 67.0, 60.0, 69.0])
}

///|
test "scramble split-arc queries match whole-cycle query onsets and preserve EventOrigin" {
  let is_onset = (
    e : @pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin],
  ) => {
    match e.event().whole {
      Some(whole) => whole.begin == e.event().part.begin
      None => false
    }
  }
  let src = "note(\"C4 E4 G4 A4\").scramble(4, 0.5, 2)"
  let snap = draft_snapshot(@mini.Draft(src))
  let whole = snap
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(4),
      ),
    )
    .filter(is_onset)
  // Query in non-aligned 1/3-cycle chunks across [0, 4).
  let split : Array[
    @pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin],
  ] = []
  for i in 0..<12 {
    let a = @time.Rational(i.to_int64(), 3L)
    let b = @time.Rational((i + 1).to_int64(), 3L)
    for e in snap.query(@pattern.TimeSpan(a, b)) {
      if is_onset(e) {
        split.push(e)
      }
    }
  }
  assert_eq(split.length(), whole.length())
  for i in 0..<whole.length() {
    assert_eq(split[i].event().whole, whole[i].event().whole)
    assert_eq(split[i].event().value.sound, whole[i].event().value.sound)
    assert_eq(split[i].origin(), whole[i].origin())
  }

  // Highlight/origin check: cycle 4 of scramble(4) plays [A, G, C, A], whose
  // pattern_nodes must match the corresponding atoms in the unscrambled pattern.
  let plain = scramble_query("note(\"C4 E4 G4 A4\")", start=4, end=5)
  let scrambled = scramble_query(
    "note(\"C4 E4 G4 A4\").scramble(4)",
    start=4,
    end=5,
  )
  assert_eq(scrambled.length(), 4)
  let leaf = (
    e : @pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin],
  ) => e.pattern_nodes().last()
  assert_eq(leaf(scrambled[0]), leaf(plain[3])) // A
  assert_eq(leaf(scrambled[1]), leaf(plain[2])) // G
  assert_eq(leaf(scrambled[2]), leaf(plain[0])) // C
  assert_eq(leaf(scrambled[3]), leaf(plain[3])) // A
}
