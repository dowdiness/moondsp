///|
fn cycles(start : (Int64, Int64), end : (Int64, Int64)) -> @time.Span {
  @time.Span(@time.Rational(start.0, start.1), @time.Rational(end.0, end.1))
}

///|
fn ranged(
  text : String,
  range : @time.Span,
  log~ : Bool = false,
) -> Rendering raise {
  Job(loaded(text), range~).play(log~)
}

///|
/// Fails unless the range sounds as the same frames of the whole score do, up to 75 dB
/// below its loudest sample.
fn assert_sounds_as_in_whole(
  text : String,
  range : @time.Span,
) -> Rendering raise {
  let whole = Job(loaded(text)).play().whole
  let job = Job(loaded(text), range~)
  // After that, the whole score only rings.
  assert_true(range.end <= job.spec.extent.cycles())
  let from = job.spec.from.to_int()
  let part = job.play()
  let expected = whole.samples[from * 2:(from + part.whole.frames()) * 2]
  let farthest = for i, sample in expected; most = 0.0 {
    continue most.max((sample - part.whole.samples[i]).to_double().abs())
  } nobreak {
    most
  }
  assert_true(whole.peak > 0.01)
  if farthest > whole.peak * inaudible {
    fail("\{range.start}..\{range.end} is off by \{farthest}")
  }
  part
}

///|
test "a range sounds as it does in the whole score" {
  let echo = "sound echo(signal, time, level) { output signal + level * self.ago(time); }"
  for
    text in [
      // What rings: a release, a hold that goes on after its note, the shared bodies,
      // the duck and the master.
      "bpm(480); note(\"c3 e3 ~ ~\").s(\"pad\").release(2).slow(8)",
      "bpm(480); note(\"c3 ~ ~ ~\").s(\"pad\").attack(0.5).hold(2).slow(8)",
      "bpm(480); delay(0.5, 0.75, 0.6); master(0.4, 0.8); s(\"bd ~ ~ ~\").slow(4) + note(\"c3 ~ ~ e3 ~ ~\").s(\"pad\").duck(0.8).room(0.5).delay(0.6).slow(8)",
      // A note that lasts longer than its part, and one longer than its cycle.
      "bpm(480); song(section(\"a\", 2, note(\"c3\").s(\"pad\").slow(8)), section(\"b\", 6, s(\"hh\")), part(\"p\", \"a\"), part(\"q\", \"b\"))",
      "bpm(480); song(section(\"a\", 8, note(\"c3 ~\").s(\"pad\").every(8, slow(16))), part(\"p\", \"a\"))",
      // The echoes of a section that comes back.
      "\{echo} bpm(480); song(section(\"a\", 2, note(\"c4 ~ e4 ~\").s(\"pluck\").echo(0.1, 0.8)), section(\"b\", 2, s(\"hh\")), part(\"p\", \"a\"), part(\"q\", \"b\"), part(\"r\", \"a\"), part(\"s\", \"b\"))",
    ] {
    for
      range in [
        cycles((2, 1), (3, 1)),
        cycles((5, 1), (7, 1)),
        cycles((25, 4), (8, 1)),
      ] {
      ignore(assert_sounds_as_in_whole(text, range)) catch {
        error => fail("\{text}\n\{error}")
      }
    }
  }
}

///|
test "what one loud hit leaves in the room, the delay, the duck and the master is heard" {
  // The hit at cycle 20 is over at once, and little is played before the range.
  let sounds = "sound tick(pitch, envelope = decay(0.02)) { output sine(pitch) * envelope; } sound bd(pitch, envelope = decay(0.02)) { output sine(100) * envelope; } sound thru(signal) { output signal; }"
  let song = (head, quiet, hit) => {
    "\{sounds} bpm(480); \{head} song(section(\"a\", 20, \{quiet}), section(\"b\", 4, stack(\{quiet}, \{hit}.slow(4))), part(\"p\", \"a\"), part(\"q\", \"b\"))"
  }
  let quiet = "note(\"c4*8\").s(\"tick\").gain(0.1)"
  let hit = "note(\"[c4 ~ ~ ~ ~ ~ ~ ~] ~ ~ ~\").s(\"tick\")"
  for
    text in [
      song("", quiet, "\{hit}.room(1)"),
      song("delay(0.5, 0.75, 0.6);", quiet, "\{hit}.delay(1)"),
      song("", quiet, "\{hit}.room(1).thru()"),
      song("delay(0.5, 0.75, 0.6);", quiet, "\{hit}.delay(1).thru()"),
      song("", "\{quiet}.duck(1)", "s(\"[bd ~ ~ ~ ~ ~ ~ ~] ~ ~ ~\")"),
      song("master(0, 1);", "\{quiet}.gain(20)", "\{hit}.gain(20)"),
    ] {
    let part = assert_sounds_as_in_whole(text, cycles((41, 2), (21, 1))) catch {
      error => fail("\{text}\n\{error}")
    }
    assert_true(part.lead.frames < part.spec.from)
  }
}

///|
test "a delay before an effect and the one after it ring longer than one of them" {
  // A turn is 1/16 s. After 52 turns a single one is at -99 dB, and both at -63 dB.
  let text = "sound thru(signal) { output signal; } sound tick(pitch, envelope = decay(0.02)) { output sine(pitch) * envelope; } bpm(480); delay(0.5, 0.5, 0.8, 0); song(section(\"a\", 20, s(\"~\")), section(\"b\", 8, note(\"[c4 ~ ~ ~ ~ ~ ~ ~] ~ ~ ~ ~ ~ ~ ~\").s(\"tick\").slow(8).gain(4).delay(1).thru().delay(1)), part(\"p\", \"a\"), part(\"q\", \"b\"))"
  let part = assert_sounds_as_in_whole(text, cycles((53, 2), (27, 1)))
  assert_true(part.lead.frames < part.spec.from)
}

///|
test "a start that falls between two blocks is not missed" {
  // Each starts within the last sample of a block, and so sounds in the next one.
  let effects = "sound grow(signal) { output signal + 1.2 * self.ago(0.25); } sound hum(signal) { output signal + 0.1 * sine(110); }"
  let late = effect => {
    "\{effects} bpm(377); song(section(\"a\", 11, s(\"hh\")), section(\"b\", 14, note(\"c4 ~\").s(\"pluck\").\{effect}), part(\"p\", \"a\"), part(\"q\", \"b\"))"
  }
  for
    text in [
      "bpm(491); song(section(\"a\", 20, note(\"c3\").s(\"organ\").slow(10)), part(\"p\", \"a\"))",
      late("grow()"),
      late("hum()"),
    ] {
    let part = assert_sounds_as_in_whole(text, cycles((18, 1), (19, 1))) catch {
      error => fail("\{text}\n\{error}")
    }
    assert_true(part.lead.frames < part.spec.from)
  }
}

///|
test "only as much is played before a range as still sounds in it" {
  let text = "bpm(480); song(section(\"a\", 100, s(\"bd hh\")), part(\"p\", \"a\"))"
  let part = assert_sounds_as_in_whole(text, cycles((90, 1), (91, 1)))
  assert_eq(part.lead.endless, [])
  assert_true(part.lead.frames < 5L * RATE.to_int64())
  // Nothing comes before the beginning.
  assert_eq(ranged(text, cycles((0, 1), (1, 1))).lead.frames, 0L)
}

///|
test "an effect that never comes to rest is played from the start of its section" {
  let text = "sound sway(signal) { output signal.ago(0.004 + 0.003 * sine(0.3)); } bpm(480); song(section(\"a\", 20, s(\"hh\")), section(\"b\", 20, note(\"c4*2\").s(\"pluck\").sway()), part(\"p\", \"a\"), part(\"q\", \"b\"))"
  let part = assert_sounds_as_in_whole(text, cycles((38, 1), (39, 1)))
  assert_eq(part.lead.endless, ["sway"])
  assert_eq(part.lead.frames, 9L * RATE.to_int64())
  // Nothing of the section is heard yet.
  let before = assert_sounds_as_in_whole(text, cycles((18, 1), (19, 1)))
  assert_eq(before.lead.endless, [])
}

///|
test "a range hears the notes before it that an effect brings back" {
  // The range starts with a note, which lets one be heard that is half a second old.
  for
    output in [
      "signal.ago(0.53) * signal", "signal * (1 - signal).ago(0.3)", "signal * (1 - signal).ago(0.3).crush(6).ago(0.2)",
    ] {
    let part = assert_sounds_as_in_whole(
      "sound one(pitch) { output 0.2 * sine(pitch) * release(0); } sound x(signal) { output \{output}; } bpm(480); song(section(\"a\", 20, s(\"hh\")), section(\"b\", 20, note(\"c4*8\").s(\"one\").gate(0.9).x()), part(\"p\", \"a\"), part(\"q\", \"b\"))",
      cycles((30, 1), (31, 1)),
    ) catch {
      error => fail("\{output}\n\{error}")
    }
    assert_eq(part.lead.endless, [])
    assert_true(part.lead.frames < 48000L)
  }
}

///|
test "a range hears the notes before it that its shapes let through again" {
  // Each range starts with a note, which lets notes be heard that are half a second old.
  let one = "sound one(pitch) { output 0.2 * sine(pitch) * release(0); }"
  let song = effect => {
    "\{one} \{effect} bpm(480); song(section(\"a\", 20, s(\"hh\")), section(\"b\", 20, note(\"c4*8\").s(\"one\").gate(0.9).x()), part(\"p\", \"a\"), part(\"q\", \"b\"))"
  }
  for
    effect in [
      "sound x(signal) { output signal.ago(0.53) * decay(0.02); }", "sound x(signal) { output signal.lpf(262, 60) * decay(0.02); }",
      "sound x(signal) { output signal * (1 - attack(0.005).decay(0.3)).ago(0.3); }",
    ] {
    let part = assert_sounds_as_in_whole(song(effect), cycles((30, 1), (31, 1))) catch {
      error => fail("\{effect}\n\{error}")
    }
    assert_eq(part.lead.endless, [])
    assert_true(part.lead.frames < 48000L)
  }
  // A shape that stays where the last note left it is as it is because of all of them.
  let part = assert_sounds_as_in_whole(
    song("sound x(signal) { output signal * attack(0.01).ago(0.5); }"),
    cycles((30, 1), (31, 1)),
  )
  assert_eq(part.lead.endless, ["x"])
}

///|
/// Fails unless the cycles from 8 on of `notes`, over 8 cycles each, sound through `effect`
/// as in the whole score. Gives the names of the endless.
fn endless_in(effect : String, notes : String) -> Array[String] raise {
  let text = "sound one(pitch) { output 0.2 * sine(pitch) * release(0); } sound keep(signal) { output signal + self.ago(0.1); } sound x(signal) { output \{effect}; } bpm(480); song(section(\"a\", 8, s(\"hh\")), section(\"b\", 24, note(\"\{notes}\").s(\"one\").gate(0.9).slow(8).x()), part(\"p\", \"a\"), part(\"q\", \"b\"))"
  let part = assert_sounds_as_in_whole(text, cycles((16, 1), (17, 1))) catch {
    error => fail("\{effect} with \{notes}\n\{error}")
  }
  part.lead.endless
}

///|
test "a range hears what a loop, a clock or a moved time made of the notes before it" {
  for
    effect in [
      "signal * signal.keep()", "signal * (1 - signal).keep()", "signal.rate(3)",
      "signal * (1 - attack(0.01).release(0.2)).rate(3)", "0.3 * decay(0.1).ago(min(max(0.1 + 0.05 * signal.ago(0.3), 0), 0.3))",
    ] {
    assert_eq(endless_in(effect, "c4*24 e4*9 g3 ~"), ["x"], msg=effect)
  }
}

///|
test "a range hears a past that is no silence, also after a rest" {
  // The note at the start of the range is the first after 1.5 s or 3 s.
  for
    effect in [
      "signal * (1 - signal).ago(0.3)", "signal * (1 - decay(0.1)).ago(0.3)", "signal * (1 - attack(0.05).release(0.1)).ago(0.3)",
      "signal * (1 - signal).lpf(20)",
    ] {
    for notes in ["c4 ~ ~ ~", "c4 ~ ~ ~ ~ ~ ~ c4"] {
      assert_eq(endless_in(effect, notes), [], msg=effect)
    }
  }
}

///|
test "a range after a short pause hears an effect that did not sleep in it" {
  // A cycle is 0.25 s, and `x` remembers 0.3 s. So it is awake when `a` comes back after one
  // cycle, and sleeps when it comes back after three.
  let song = pause => {
    "sound one(pitch) { output 0.2 * sine(pitch) * release(0); } sound x(signal) { output signal * (1 - signal).ago(0.3); } bpm(960); song(section(\"a\", 8, note(\"c4*8\").s(\"one\").gate(0.9).x()), section(\"b\", \{pause}, s(\"hh\")), part(\"p\", \"a\"), part(\"q\", \"b\"), part(\"r\", \"a\"), part(\"s\", \"b\"), part(\"t\", \"a\"))"
  }
  for start in [9L, 10L, 11L, 18L, 19L] {
    ignore(
      assert_sounds_as_in_whole(song(1), cycles((start, 1), (start + 1, 1))),
    ) catch {
      error => fail("from \{start}\n\{error}")
    }
  }
  for start in [11L, 12L, 13L, 14L] {
    let part = assert_sounds_as_in_whole(
      song(3),
      cycles((start, 1), (start + 1, 1)),
    ) catch {
      error => fail("from \{start}\n\{error}")
    }
    // Nothing of before the pause is played.
    assert_true(part.lead.frames <= 24096L)
  }
}

///|
test "a voice that is no longer heard keeps an effect awake in a short pause" {
  // Each is silent soon after its note, but its voice stays for a shape that goes on or for
  // what it remembers. `b` comes after 8 cycles of 0.25 s.
  let cases = [
    // Its tone falls for 4 s behind a release of 0.15 s.
    ("", "epiano", 4),
    ("", "epiano", 14),
    (
      "sound own(pitch) { let slow = attack(0.01).release(2); output 0.2 * saw(pitch).lpf(300 + 2000 * slow) * release(0); }",
      "own", 6,
    ),
    (
      "sound own(pitch) { let w = sine(pitch); output 0.2 * (w + 0.5 * w.ago(1.0)) * release(0); }",
      "own", 3,
    ),
  ]
  for each in cases {
    let (sound, name, pause) = each
    let text = "\{sound} sound x(signal) { output signal * (1 - signal).ago(0.3); } bpm(960); song(section(\"a\", 8, note(\"c3*8\").s(\"\{name}\").gate(0.5).gain(0.5).x()), section(\"b\", \{pause}, s(\"hh\")), part(\"p\", \"a\"), part(\"q\", \"b\"), part(\"r\", \"a\"))"
    let back = 8L + pause.to_int64()
    ignore(assert_sounds_as_in_whole(text, cycles((back, 1), (back + 1L, 1)))) catch {
      error => fail("\{name} after \{pause}\n\{error}")
    }
  }
}

///|
test "a lead goes back for a section that is over only if that can come back in time" {
  // A cycle is 0.25 s, so `a` is over at 2 s and comes back at 4.25 s, when `x` sleeps.
  let text = "sound one(pitch) { output sine(pitch) * release(0); } sound x(signal) { output signal * (1 - signal).ago(0.3); } bpm(960); song(section(\"a\", 8, note(\"c4*8\").s(\"one\").x()), section(\"b\", 9, note(\"c4*8\").s(\"one\")), part(\"p\", \"a\"), part(\"q\", \"b\"), part(\"r\", \"a\"))"
  let over = 96000L
  let lead = (at, until : Int64?) => {
    loaded(text).cue.start_at(at, until?).frames
  }
  let soon = over + 128L * 30L
  let usual = lead(soon, Some(soon + 12000L))
  assert_eq(lead(soon, Some(over + 192000L)), usual)
  // Nobody said until when it is heard. Then `a` could come back while `x` is awake,
  assert_true(lead(soon, None) > usual)
  // but not if `x` already sleeps.
  let late = over + 128L * 300L
  assert_eq(lead(late, None), lead(late, Some(late + 12000L)))
}

///|
test "a range has the parts, the layers and the notes that are in it" {
  let text = "let kick = s(\"bd*2\"); let hat = s(\"hh*4\"); bpm(480); song(section(\"a\", 4, kick), section(\"b\", 4, hat), section(\"c\", 4, kick + hat), part(\"p\", \"a\"), part(\"q\", \"b\"), part(\"r\", \"c\"))"
  let part = ranged(text, cycles((9, 2), (6, 1)), log=true)
  assert_eq(part.whole.frames(), 36000)
  assert_eq(part.tail_frames, 0)
  assert_eq(part.layers.map(layer => layer.name), ["hat"])
  guard part.sections is [section] else { fail("only q is in it") }
  assert_eq(section.part, "q")
  assert_eq(section.cycles, cycles((9, 2), (6, 1)))
  assert_eq(section.stats.level.onsets, 6)
  let lines = lines_of(part.whole.onsets)
  assert_eq(lines.length(), 6)
  assert_true(lines[0].contains("\"sample\":0,"))
}

///|
test "a layer is not called silent for what a range leaves out" {
  let text = "bpm(480); let late = s(\"~ ~ ~ bd\").slow(4); song(section(\"a\", 4, late + s(\"hh\")), part(\"p\", \"a\"), part(\"q\", \"a\"))"
  assert_eq(silent_warnings(ranged(text, cycles((0, 1), (1, 1)))), [])
  let mute = text.replace(old="s(\"~ ~ ~ bd\")", new="s(\"~ ~ ~ bd\").gain(0)")
  assert_eq(silent_warnings(ranged(mute, cycles((1, 1), (8, 1)))).length(), 1)
}

///|
test "a range must be in the score, and long enough to hear" {
  let song = "bpm(480); song(section(\"a\", 7/2, s(\"bd\")), part(\"p\", \"a\"))"
  let refusal = (text, range) => {
    try Job(accepted(text), range~) catch {
      error => "\{error}"
    } noraise {
      _ => fail("it was accepted")
    }
  }
  inspect(
    refusal(song, cycles((3, 1), (4, 1))),
    content="the song has only 7/2 cycles",
  )
  inspect(
    refusal("s(\"bd\")", cycles((1, 1000000), (2, 1000000))),
    content="no sample falls into the range",
  )
  // A pattern goes on for ever.
  ignore(Job(accepted("s(\"bd\")"), range=cycles((3, 1), (400, 1))))
}
