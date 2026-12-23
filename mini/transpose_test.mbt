///|
fn transpose_query(
  source : String,
  cycles~ : Int32 = 1,
) -> Array[@pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin]] raise {
  draft_snapshot(@mini.Draft(source)).query(
    @pattern.TimeSpan(
      @time.Rational::from_int(0),
      @time.Rational::from_int(cycles),
    ),
  )
}

///|
fn assert_events_equal(
  left : Array[@pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin]],
  right : Array[@pattern.SnapshotEvent[@score.ScoreEvent, @pattern.EventOrigin]],
) -> Unit raise {
  assert_eq(left.length(), right.length())
  for i in 0..<left.length() {
    let a = left[i].event()
    let b = right[i].event()
    assert_eq(a.whole, b.whole)
    assert_eq(a.part, b.part)
    assert_eq(a.value.sound, b.value.sound)
  }
}

///|
test "transpose shifts notes, weights, and rests identically to hand-spelled notes" {
  let transposed = transpose_query(
    "let hook = note(\"B4 D5 A5@4 ~ F#5 G5\"); hook.transpose(3).s(\"pad\")",
  )
  let spelled = transpose_query("note(\"D5 F5 C6@4 ~ A5 Bb5\").s(\"pad\")")
  assert_events_equal(transposed, spelled)
}

///|
test "transpose supports negative, zero, and chained semitone shifts" {
  assert_events_equal(
    transpose_query("note(\"C4 E4 G4\").transpose(-5)"),
    transpose_query("note(\"G3 B3 D4\")"),
  )
  assert_events_equal(
    transpose_query("note(\"C4 E4 G4\").transpose(0)"),
    transpose_query("note(\"C4 E4 G4\")"),
  )
  assert_events_equal(
    transpose_query("note(\"C4 E4 G4\").transpose(5).transpose(-2)"),
    transpose_query("note(\"Eb4 G4 Bb4\")"),
  )
}

///|
test "transpose shifts finished chord voicings and explicit brace voicings in parallel" {
  let harmony = "let h = chord(\"Gmaj7 Aadd9\").range(\"F#3 B4\").voiceLead().slow(2); h"
  let base_events = transpose_query(harmony, cycles=2)
  let shifted_events = transpose_query("\{harmony}.transpose(3)", cycles=2)
  assert_eq(shifted_events.length(), base_events.length())
  for i, ev in base_events {
    let a = ev.event()
    let b = shifted_events[i].event()
    assert_eq(b.whole, a.whole)
    assert_eq(b.part, a.part)
    match (a.value.sound, b.value.sound) {
      (Note(i1, pitch=p1), Note(i2, pitch=p2)) => {
        assert_eq(i1, i2)
        assert_eq(p2, p1 + 3.0)
      }
      _ => fail("expected pitched notes")
    }
  }
  assert_events_equal(
    transpose_query("chord(\"{C4,E4,G4}\").transpose(2)"),
    transpose_query("chord(\"{D4,F#4,A4}\")"),
  )
}

///|
test "transpose shifts pitched samples identically to note().s(sample)" {
  assert_events_equal(
    transpose_query("s(\"piano_c6\").transpose(3)"),
    transpose_query("note(\"87\").s(\"piano_c6\")"),
  )
  assert_events_equal(
    transpose_query("s(\"piano_c6\").transpose(3).transpose(-5)"),
    transpose_query("note(\"82\").s(\"piano_c6\")"),
  )
}

///|
test "transpose works after slow, inside every and jux, and on reused let bindings in songs" {
  assert_events_equal(
    transpose_query("note(\"C4 E4\").slow(2).transpose(4)", cycles=2),
    transpose_query("note(\"E4 G#4\").slow(2)", cycles=2),
  )
  let ev_events = transpose_query(
    "note(\"C4\").every(2, transpose(7))",
    cycles=2,
  )
  assert_eq(ev_events.length(), 2)
  match (ev_events[0].event().value.sound, ev_events[1].event().value.sound) {
    (Note(_, pitch=p0), Note(_, pitch=p1)) => {
      assert_eq(p0, 67.0)
      assert_eq(p1, 60.0)
    }
    _ => fail("expected notes in every")
  }
  let jux_events = transpose_query("note(\"C4\").jux(transpose(12))")
  assert_eq(jux_events.length(), 2)
  let pitches = jux_events.map(e => {
    match e.event().value.sound {
      Note(_, pitch~) => pitch
      _ => -1.0
    }
  })
  assert_eq(pitches, [60.0, 72.0])
  let song_src =
    #|let hook = note("B4 D5 A5@4 F#5 G5");
    #|let harmony = chord("Gmaj7 Aadd9").range("F#3 B4").voiceLead().slow(2);
    #|song(
    #|  section("a", 2, hook.s("piano_c6") + harmony.s("pad")),
    #|  section("b", 2, hook.transpose(3).s("piano_c6") + harmony.transpose(3).s("pad")),
    #|  part("a1", "a"),
    #|  part("b1", "b")
    #|)
  let song = @mini.parse_song(song_src)
  assert_true(song.duration() > @time.Rational::from_int(0))
}

///|
test "transpose preserves source highlighting origins on original notes" {
  let src = "let hook = note(\"C4 E4\"); hook.transpose(3)"
  let draft = @mini.Draft(src)
  let events = draft_snapshot(draft).query(
    @pattern.TimeSpan(@time.Rational::from_int(0), @time.Rational::from_int(1)),
  )
  assert_eq(events.length(), 2)
  for ev in events {
    let loc = draft.locate_origin(ev.origin())
    guard loc is Located(atom, refs) else { fail("expected Located origin") }
    assert_true(atom.end() > atom.start())
    assert_eq(refs.length(), 1)
  }
}

///|
test "transpose rejects unpitched sounds, out-of-range MIDI, and non-integers with positioned diagnostics" {
  let bad_cases : Array[(String, String)] = [
    ("s(\"bd\").transpose(3)", "unpitched sound \"bd\""),
    ("s(\"bd\").transpose(0)", "unpitched sound \"bd\""),
    ("stack(note(\"C4\"), s(\"bd\")).transpose(3)", "unpitched sound \"bd\""),
    ("let d = s(\"bd\"); d.transpose(3)", "unpitched sound \"bd\""),
    ("note(\"G9\").transpose(1)", "MIDI range 0-127"),
    ("note(\"C-1\").transpose(-1)", "MIDI range 0-127"),
    ("chord(\"{120,124,127}\").transpose(1)", "MIDI range 0-127"),
    ("note(\"C4\").transpose(60).transpose(10)", "MIDI range 0-127"),
    ("s(\"piano_c6\").transpose(50)", "MIDI range 0-127"),
    ("note(\"C4\").transpose(1.5)", "requires an integer"),
  ]
  for case in bad_cases {
    let (src, expected_msg) = case
    try @mini.parse(src) catch {
      Mistake(pos, msg) => {
        assert_true(pos >= 0, msg="expected non-negative pos for \{src}")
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
enum TransposeFixture {
  Melody
  VoicedChords
  BraceChord
  PitchedSample
  SlowEvery
  JuxHook
}

///|
fn TransposeFixture::source(self : TransposeFixture) -> String {
  match self {
    Melody => "note(\"C4 E4@2 ~ G4\").s(\"pad\").gain(0.7)"
    VoicedChords =>
      "chord(\"Gmaj7 Aadd9\").range(\"F#3 B4\").voiceLead().slow(2)"
    BraceChord => "chord(\"{C4,E4,G4}\")"
    PitchedSample => "s(\"piano_c4\")"
    SlowEvery => "note(\"D4 F4\").slow(2).every(2, rev())"
    JuxHook => "let h = note(\"C4 G4\"); h.jux(fast(2))"
  }
}

///|
#derive(Debug, Shrink)
struct TransposeLawCase {
  fixture : TransposeFixture
  a : Int32
  b : Int32
}

///|
impl @cqc.Arbitrary for TransposeLawCase with fn arbitrary(size, rs) {
  let fixtures : Array[TransposeFixture] = [
    Melody,
    VoicedChords,
    BraceChord,
    PitchedSample,
    SlowEvery,
    JuxHook,
  ]
  let idx : Int32 = @cqc.Arbitrary::arbitrary(size, rs)
  let raw_a : Int32 = @cqc.Arbitrary::arbitrary(size, rs)
  let raw_b : Int32 = @cqc.Arbitrary::arbitrary(size, rs)
  let fixture = fixtures[(idx & 0x7fffffff) % fixtures.length()]
  let a = (raw_a & 0x7fffffff) % 25 - 12
  let b = (raw_b & 0x7fffffff) % 25 - 12
  { fixture, a, b, }
}

///|
test "transpose satisfies identity, composition, invertibility, and pitch-shift laws" {
  @qc.quick_check_fn_error(
    fn(case : TransposeLawCase) raise {
      let base_src = case.fixture.source()
      let base = transpose_query(base_src, cycles=2)
      let zero = transpose_query("\{base_src}.transpose(0)", cycles=2)
      let chained = transpose_query(
        "\{base_src}.transpose(\{case.a}).transpose(\{case.b})",
        cycles=2,
      )
      let combined = transpose_query(
        "\{base_src}.transpose(\{case.a + case.b})",
        cycles=2,
      )
      let inverted = transpose_query(
        "\{base_src}.transpose(\{case.a}).transpose(\{-case.a})",
        cycles=2,
      )
      assert_events_equal(zero, base)
      assert_events_equal(chained, combined)
      assert_events_equal(inverted, base)
      let shifted = transpose_query(
        "\{base_src}.transpose(\{case.a})",
        cycles=2,
      )
      assert_eq(shifted.length(), base.length())
      for i, ev in base {
        let orig = ev.event()
        let moved = shifted[i].event()
        assert_eq(moved.whole, orig.whole)
        assert_eq(moved.part, orig.part)
        assert_eq(moved.value.controls, orig.value.controls)
        match (orig.value.sound, moved.value.sound) {
          (Note(i1, pitch=p1), Note(i2, pitch=p2)) => {
            assert_eq(i1, i2)
            assert_eq(p2, p1 + case.a.to_double())
          }
          (Play(s1, pitch=p1), Play(s2, pitch=p2)) => {
            assert_eq(s1, s2)
            assert_eq(p2, p1 + case.a.to_double())
          }
          _ => fail("expected matching pitched sound")
        }
      }
      true
    },
    max_success=100,
  )
}
