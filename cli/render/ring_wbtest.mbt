///|
fn length_line(rendering : Rendering) -> String {
  rendering.to_lines(path="test.mini", wav=None)[1]
}

///|
test "the text and JSON reports say how much was played, why, and how long it rang" {
  let reported = (text, cycles : Int32?, line, choice : Json) => {
    let r = rendered(text, cycles?)
    let said = length_line(r)
    assert_true(said.has_prefix(line), msg=said)
    guard r.to_json(path="test.mini", wav=None)
      is { "length": length, "cut_ringing": False, .. } else {
      fail("expected the choice in the JSON report")
    }
    assert_eq(length, choice)
  }
  reported("bpm(480); s(\"hh\")", Some(2), "exactly 2 cycles", {
    "cycles": 2,
    "choice": "requested",
  })
  reported(
    "song(bpm(480), section(\"a\", 3/2, s(\"hh\")), part(\"p\", \"a\"))",
    None,
    "the whole song, 3/2 cycles; rings ",
    { "cycles": 1.5, "choice": "whole-song" },
  )
  reported(
    "bpm(480); s(\"hh\").every(2, rev())",
    None,
    "one pass of the loop, 2 cycles; rings ",
    { "cycles": 2, "lead_in": 0, "pass": 2, "choice": "one-pass" },
  )
  reported(
    "bpm(480); s(\"hh\").fadeIn(4)",
    None,
    "4 cycles of one-shot changes, then one pass of the loop, 1 cycle; rings ",
    { "cycles": 5, "lead_in": 4, "pass": 1, "choice": "one-pass" },
  )
  reported(
    "bpm(480); s(\"hh*2\").degradeBy(0.5)",
    None,
    "the first 8 cycles: no repeat was found; rings ",
    { "cycles": 8, "choice": "no-repeat" },
  )
  reported(
    "bpm(480); s(\"hh\").every(1000, rev())",
    None,
    "the first 8 cycles: one full pass takes 1000 cycles; rings ",
    { "cycles": 8, "settles": 0, "pass": 1000, "choice": "long-pass" },
  )
  reported(
    "bpm(480); s(\"hh\").fadeIn(1000)",
    None,
    "the first 8 cycles: one-shot changes take 1000 cycles, and one full pass 1 cycle; rings ",
    { "cycles": 8, "settles": 1000, "pass": 1, "choice": "long-pass" },
  )
}

///|
test "a chosen length starts with exactly what the same length requested gives" {
  @qc.quick_check(
    @qc.forall(gen_pattern().zip(gen_bpm()), t => {
      let (pattern, bpm) = t
      let text = "bpm(\{bpm});\n\{pattern}"
      let chosen = rendered(text) catch { _ => return false }
      guard chosen.extent.cycles() is { numerator, denominator: 1L, } else {
        return false
      }
      let exact = rendered(text, cycles=numerator.to_int()) catch {
        _ => return false
      }
      let body = chosen.stats.level.frames - chosen.tail_frames
      exact.stats.level.frames == body &&
      chosen.samples[:body * 2] == exact.samples &&
      chosen.stats.level.onsets == exact.stats.level.onsets
    }),
    max_success=3,
  )
}

///|
test "a pause between echoes is not the end" {
  // The echoes come 1.9 s apart, each about a third as loud as the last.
  let echoes = rendered(
    "bpm(120); delay(3.8, 3.8, 0.35, 0); s(\"bd\").delay(1)",
  )
  assert_false(echoes.cut_ringing)
  // The eighth echo, 15.2 s after the first note, is the last above -75 dB.
  let after = echoes.tail_frames
  assert_true(after > 29 * RATE / 2 && after < 31 * RATE / 2)
}

///|
test "the sound stops ringing at an upper bound, and the report says so" {
  let endless = rendered("bpm(120); delay(4, 4, 0.95, 0); s(\"bd\").delay(1)")
  assert_true(endless.cut_ringing)
  assert_true(endless.tail_frames <= 60 * RATE)
  assert_true(endless.tail_frames > 58 * RATE)
  assert_true(length_line(endless).contains(", not over after 60 s"))
  assert_true(
    endless.to_json(path="test.mini", wav=None) is { "cut_ringing": True, .. },
  )
}

///|
test "a voice silenced for a while is not the end" {
  // The gain is off for 3 s at a time. The last note starts at 5.5 s and is
  // held for 8 s, into the third stretch that sounds.
  let text = hold => {
    "bpm(480); note(\"C4\").s(\"pad\").hold(\{hold}).gain(square.range(1, 0).slow(12))"
  }
  let gated = rendered(text(8))
  assert_false(gated.cut_ringing)
  assert_true(gated.tail_frames > 7 * RATE)
  // Held past the longest ring, it could still sound again.
  assert_true(rendered(text(100)).cut_ringing)
}

///|
test "a voice that makes no sound is waited for, and leaves no silence behind" {
  let silent = rendered("bpm(480); note(\"C4\").s(\"pad\").gain(0).hold(10)")
  assert_false(silent.cut_ringing)
  assert_eq((silent.stats.level.frames, silent.tail_frames), (RATE / 2, 0))
}

///|
test "the ring is judged by the score's own peak, so a quiet score keeps it" {
  let text = gain => "bpm(480); s(\"bd\").gain(\{gain}).room(0.5)"
  let loud = rendered(text("0.1"))
  let quiet = rendered(text("0.001"))
  assert_true(loud.tail_frames > RATE / 10)
  assert_true((loud.tail_frames - quiet.tail_frames).abs() < RATE / 100)
}

///|
test "an excerpt does not blame a layer whose turn may still come" {
  let warned = (first, second) => {
    let r = rendered(
      "bpm(480); let a = \{first}; let b = \{second}; a + b",
      layers=true,
    )
    (r.extent, silent_warnings(r).length())
  }
  // Too long to play in full: the gain opens in cycle 500, after the excerpt.
  let slow = "s(\"bd\").gain(square.range(0, 1).slow(1000))"
  assert_true(warned(slow, "s(\"hh\")") is (LongPass(..), 0))
  // No repeat: only a layer that has started a note is judged.
  let random = "s(\"hh*2\").degradeBy(0.5)"
  assert_true(warned("s(\"~ bd\").slow(1000)", random) is (NoRepeat, 0))
  assert_true(warned("s(\"bd\").gain(0)", random) is (NoRepeat, 1))
}

///|
test "a layer is measured over the score, not over a ring the file may not keep" {
  // `late` swells in the ring, too quiet beside `loud` to keep the ring going.
  let r = rendered(
    (
      #|bpm(480);
      #|let loud = stack(s("bd"), s("bd"), s("bd"), s("bd")).room(0.01);
      #|let late = note("C4").s("pad").attack(1.5).hold(5).gain(0.002);
      #|loud + late
    ),
    layers=true,
  )
  assert_true(r.tail_frames > 0)
  for layer in r.layers {
    assert_eq(layer.level.frames, r.stats.level.frames - r.tail_frames)
    assert_true(layer.level.rms <= layer.level.peak)
  }
}
