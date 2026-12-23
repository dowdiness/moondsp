///|
fn loop_cycle_query(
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
fn is_onset(ev : @pattern.Event[@score.ScoreEvent]) -> Bool {
  ev.whole is Some(w) && w.begin == ev.part.begin
}

///|
fn event_pitches(
  events : Array[
    @pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin],
  ],
) -> Array[Double] {
  [
    for e in events if e.event().value.sound is Note(_, pitch~) => pitch
  ]
}

///|
test "degradeBy(0.5).loopCycle(3) keeps the same hits as cycle 3 on every cycle" {
  let base_cycle_3 = loop_cycle_query(
    "s(\"bd sd hh cp bd hh sd cp\").degradeBy(0.5)",
    start=3,
    end=4,
  )
  let looped = @mini.Draft(
    "s(\"bd sd hh cp bd hh sd cp\").degradeBy(0.5).loopCycle(3)",
  )
  let snap = draft_snapshot(looped)
  for c in 0..<6 {
    let evs = snap.query(
      @pattern.TimeSpan(
        @time.Rational::from_int(c),
        @time.Rational::from_int(c + 1),
      ),
    )
    assert_eq(evs.length(), base_cycle_3.length())
    for i in 0..<base_cycle_3.length() {
      let a = evs[i].event()
      let b = base_cycle_3[i].event()
      let shift = @time.Rational::from_int(c - 3)
      assert_eq(a.whole, b.whole.map(w => w.shift(shift)))
      assert_eq(a.part, b.part.shift(shift))
      assert_eq(a.value.sound, b.value.sound)
    }
  }
}

///|
test "loopCycle(5, 2) queried from cycle 37 plays source cycles 6, 5, 6" {
  let src = "note(\"C4 D4 E4 F4 G4 A4 B4 C5\").slow(8)"
  let looped = loop_cycle_query("\{src}.loopCycle(5, 2)", start=37, end=40)
  let c5 = loop_cycle_query(src, start=5, end=6)
  let c6 = loop_cycle_query(src, start=6, end=7)
  assert_eq(looped.length(), 3)
  let expected : Array[
    (
      Int32,
      Int32,
      @pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin],
    ),
  ] = [(37, 6, c6[0]), (38, 5, c5[0]), (39, 6, c6[0])]
  for i, entry in expected {
    let (out_c, src_c, ref_ev) = entry
    let a = looped[i].event()
    let b = ref_ev.event()
    let shift = @time.Rational::from_int(out_c - src_c)
    assert_eq(a.value.sound, b.value.sound)
    assert_eq(a.whole, b.whole.map(w => w.shift(shift)))
    assert_eq(a.part, b.part.shift(shift))
  }
}

///|
test "two-cycle note with loopCycle(0) attacks every cycle and loopCycle(1) has no onset" {
  let loop0 = loop_cycle_query(
    "note(\"C4\").slow(2).loopCycle(0)",
    start=0,
    end=3,
  )
  assert_eq(loop0.length(), 3)
  for c in 0..<3 {
    let ev = loop0[c].event()
    // Each pass attacks at integer cycle c with a 2-cycle whole (overlapping c+1).
    let expected_whole = @pattern.TimeSpan(
      @time.Rational::from_int(c),
      @time.Rational::from_int(c + 2),
    )
    assert_eq(ev.whole, Some(expected_whole))
    assert_eq(
      ev.part,
      @pattern.TimeSpan(
        @time.Rational::from_int(c),
        @time.Rational::from_int(c + 1),
      ),
    )
    assert_true(is_onset(ev))
  }

  let loop1 = loop_cycle_query(
    "note(\"C4\").slow(2).loopCycle(1)",
    start=0,
    end=3,
  )
  // Every cycle maps to the second half of the 2-cycle note, so no event has an onset.
  for ev in loop1 {
    assert_false(is_onset(ev.event()))
  }
}

///|
test "querying a span in pieces matches querying it whole" {
  let snap = draft_snapshot(
    @mini.Draft(
      "note(\"C4 D4 E4 F4 G4 A4\").slow(3).gain(\"[0.2 0.8]/2\").loopCycle(1, 2)",
    ),
  )
  let whole = snap.query(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(4)),
  )
  let cuts = [
    @time.Rational(0L, 1L),
    @time.Rational(1L, 3L),
    @time.Rational(1L, 1L),
    @time.Rational(5L, 2L),
    @time.Rational(4L, 1L),
  ]
  let pieces : Array[@pattern.Event[@score.ScoreEvent]] = []
  for i in 0..<(cuts.length() - 1) {
    let sub = snap.query(@pattern.TimeSpan(cuts[i], cuts[i + 1]))
    for ev in sub {
      pieces.push(ev.event())
    }
  }
  // Every piece onset matches whole onsets, and total sound/control coverage matches.
  let piece_onsets = pieces.filter(ev => is_onset(ev))
  let whole_onsets = [ for ev in whole if is_onset(ev.event()) => ev.event() ]
  assert_eq(piece_onsets.length(), whole_onsets.length())
  for i in 0..<whole_onsets.length() {
    assert_eq(piece_onsets[i].whole, whole_onsets[i].whole)
    assert_eq(piece_onsets[i].value.sound, whole_onsets[i].value.sound)
    assert_eq(piece_onsets[i].value.controls, whole_onsets[i].value.controls)
  }
  // Non-onset continuation pieces stay inside the queried cuts with matching sound & controls.
  for piece in pieces {
    let matched = whole
      .iter()
      .any(w => {
        let ev = w.event()
        ev.whole == piece.whole &&
        ev.value.sound == piece.value.sound &&
        ev.value.controls == piece.value.controls &&
        ev.part.begin <= piece.part.begin &&
        piece.part.end_ <= ev.part.end_
      })
    assert_true(matched)
  }
}

///|
test "loopCycle works inside every, jux, and counts from section start in song" {
  let every_evs = loop_cycle_query(
    "note(\"C4 D4 E4 F4\").slow(4).every(2, loopCycle(3))",
    start=0,
    end=4,
  )
  // Cycles 0 and 2 take loopCycle(3) -> F4 (65); cycles 1 and 3 take D4 (62) and F4 (65).
  assert_eq(event_pitches(every_evs), [65.0, 62.0, 65.0, 65.0])

  let jux_evs = loop_cycle_query(
    "note(\"C4 D4\").slow(2).jux(loopCycle(1))",
    start=0,
    end=2,
  )
  assert_eq(jux_evs.length(), 4)

  let song_src =
    #|song(
    #|  section("a", 3, note("C4 D4 E4").slow(3)),
    #|  section("b", 3, note("G4 A4 B4 C5").slow(4).loopCycle(1, 2)),
    #|  part("p1", "a"),
    #|  part("p2", "b")
    #|)
  let song = @mini.parse_song(song_src)
  assert_eq(song.duration(), @time.Rational::from_int(6))
  // Section b is the second entry (starts at song cycle 3); its local cycles
  // 0, 1, 2 map through loopCycle(1, 2) to source cycles 1, 2, 1 -> A4, B4, A4.
  let entries = song.entries_from(@score.Pattern::snapshot)
  assert_eq(entries.length(), 2)
  let part_b_events = entries[1]
    .body()
    .query(
      @pattern.TimeSpan(
        @time.Rational::from_int(0),
        @time.Rational::from_int(3),
      ),
    )
  let b_pitches = [
    for e in part_b_events if e.value.sound is Note(_, pitch~) => pitch
  ]
  assert_eq(b_pitches, [69.0, 71.0, 69.0])
}

///|
test "controls before loopCycle loop with notes; controls after do not" {
  let before = loop_cycle_query(
    "note(\"C4 D4\").slow(2).gain(\"[0.2 0.8]/2\").loopCycle(1)",
    start=0,
    end=2,
  )
  assert_eq(before.length(), 2)
  assert_eq(before[0].event().value.controls.get(Gain), Some(0.8))
  assert_eq(before[1].event().value.controls.get(Gain), Some(0.8))

  let after = loop_cycle_query(
    "note(\"C4 D4\").slow(2).loopCycle(1).gain(\"[0.2 0.8]/2\")",
    start=0,
    end=2,
  )
  assert_eq(after.length(), 2)
  assert_eq(after[0].event().value.controls.get(Gain), Some(0.2))
  assert_eq(after[1].event().value.controls.get(Gain), Some(0.8))
}

///|
test "loopCycle preserves source highlighting origins on sounding notes" {
  let src = "note(\"C4 D4 E4 F4\").slow(4).loopCycle(2)"
  let draft = @mini.Draft(src)
  let events = draft_snapshot(draft).query(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(2)),
  )
  assert_eq(events.length(), 2)
  for ev in events {
    let loc = draft.locate_origin(ev.origin())
    guard loc is Located(atom, _) else { fail("expected Located origin") }
    assert_eq(src[atom.start():atom.end()].to_owned(), "E4")
  }
}

///|
test "loopCycle emits positioned diagnostics for invalid arguments" {
  let cases : Array[(String, String)] = [
    (
      "s(\"bd\").loopCycle(-1)", "loopCycle() requires a non-negative start cycle, got -1",
    ),
    (
      "s(\"bd\").loopCycle(0, 0)", "loopCycle() requires a positive cycle count, got 0",
    ),
    ("s(\"bd\").loopCycle(1.5)", "requires an integer"),
  ]
  for item in cases {
    let (src, expected_msg) = item
    try @mini.parse(src) catch {
      Mistake(pos, msg) => {
        assert_true(pos > 0, msg="expected positioned error for \{src}")
        assert_true(
          msg.contains(expected_msg),
          msg="expected '\{expected_msg}' in '\{msg}' for \{src}",
        )
      }
      other => fail("expected positioned Mistake for \{src}, got \{other}")
    } noraise {
      _ => fail("expected positioned Mistake for \{src}")
    }
  }
}

///|
#derive(Debug, Shrink)
priv struct LoopLawInput {
  start : Int32
  cycles : Int32
  query_cycle : Int32
}

///|
impl @cqc.Arbitrary for LoopLawInput with fn arbitrary(size, rs) {
  let start = @cqc.int_range(0, 7, inclusive=true).run(size, rs)
  let cycles = @cqc.int_range(1, 4, inclusive=true).run(size, rs)
  let query_cycle = @cqc.int_range(0, 40, inclusive=true).run(size, rs)
  { start, cycles, query_cycle, }
}

///|
test "QuickCheck: loopCycle(start, cycles) at cycle c matches source cycle start + c % cycles" {
  @qc.quick_check_fn(
    fn(input : LoopLawInput) {
      let base = "note(\"C4 D4 E4 F4 G4 A4 B4 C5\").slow(8)"
      let prop = try {
        let looped = loop_cycle_query(
          "\{base}.loopCycle(\{input.start}, \{input.cycles})",
          start=input.query_cycle,
          end=input.query_cycle + 1,
        )
        let src_cycle = input.start + input.query_cycle % input.cycles
        let expected = loop_cycle_query(
          base,
          start=src_cycle,
          end=src_cycle + 1,
        )
        let shift = @time.Rational::from_int(input.query_cycle - src_cycle)
        let mut ok = looped.length() == expected.length()
        if ok {
          for i in 0..<expected.length() {
            let a = looped[i].event()
            let b = expected[i].event()
            if a.whole != b.whole.map(w => w.shift(shift)) ||
              a.part != b.part.shift(shift) ||
              a.value.sound != b.value.sound {
              ok = false
            }
          }
        }
        ok
      } catch {
        _ => false
      }
      prop
      |> @qc.classify(input.cycles == 1, "single-cycle")
      |> @qc.classify(input.cycles > 1, "multi-cycle")
    },
    max_success=60,
  )
}
