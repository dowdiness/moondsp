// Shapes in the sounds after a phrase. What comes out of an effect is compared with what goes
// into it, times a shape that is worked out by hand.

///|
let sounds_with_shapes : String =
  #|sound one(pitch) { output 0.2 * sine(2000) * release(0); }
  #|sound low(pitch) { output 0.02 * sine(100) * release(0); }
  #|sound tick(pitch) { output 0.1 * decay(0.01); }
  #|sound pump(signal, time = 0.2) { output signal * attack(time); }
  #|sound open(signal) { output 0 * signal + 0.1 * release(0.1); }
  #|sound struck(signal) { output signal * decay(0.1); }
  #|sound back(signal, time) { output signal + self.ago(time); }
  #|sound past(signal) { output signal.ago(0.5) * decay(0.1); }
  #|sound ring(signal) { output signal.lpf(100, 30); }
  #|sound ringing(signal) { output signal.lpf(100, 30) * decay(0.1); }
  #|

///|
/// What goes into the last filter of the player, which takes away what stands still. 1 is
/// what `open` gives while a note is held.
fn levels(samples : Array[Float]) -> Array[Double] raise {
  let open = heard("\{sounds_with_shapes}note(\"c4\").s(\"one\").open()", 0.1)
  let one = open[0].to_double()
  let pole = open[1].to_double() / one
  let mut before = 0.0
  let mut level = 0.0
  samples.map(y => {
    let y = y.to_double() / one
    level += y - pole * before
    before = y
    level
  })
}

///|
fn levels_of(text : String, seconds : Double) -> Array[Double] raise {
  levels(heard(sounds_with_shapes + text, seconds))
}

///|
/// Fails unless each sample is what `level` says of its number.
fn assert_levels(
  heard : Array[Double],
  level : (Int32) -> Double,
) -> Unit raise {
  assert_true(heard.any(y => y > 0.1))
  for i, y in heard {
    let wanted = level(i)
    guard (y - wanted).abs() < 0.0005 else {
      fail("\{y} at sample \{i}, not \{wanted}")
    }
  }
}

///|
/// An attack of 0.2 seconds, `i` samples after it started.
fn rise(i : Int32) -> Double {
  ((i + 1).to_double() / 1600.0).min(1.0)
}

///|
/// A release of 0.1 seconds, `i` samples after it started, or 1 before that.
fn fall(i : Int32) -> Double {
  (1.0 - (i + 1).max(0).to_double() / 800.0).max(0.0)
}

///|
/// A decay of 0.1 seconds, `i` samples after it started. It falls to a thousandth.
fn strike(i : Int32) -> Double {
  if i < 800 {
    @math.pow(0.001, i.to_double() / 800.0)
  } else {
    0.0
  }
}

///|
test "a shape in an effect starts again from 0 with each note" {
  // A cycle has 16000 samples.
  let phrase = "note(\"c4 ~ c4 c4\").s(\"one\")"
  let dry = levels_of(phrase, 4.0)
  let wanted = i => {
    let at = i % 16000
    dry[i] * rise(if at < 8000 { at } else { at % 4000 })
  }
  assert_levels(levels_of("\{phrase}.pump()", 4.0), wanted)
  // Also those that come through other effects.
  for
    text in [
      "\{phrase}.thru().pump()",
      "\{phrase}.pump().thru()",
      "stack(note(\"c4 ~ ~ c4\").s(\"one\").thru(), note(\"~ ~ c4 ~\").s(\"one\")).pump()",
    ] {
    assert_levels(levels_of(text, 4.0), wanted)
  }
}

///|
test "a shape hears a drum, one side of a jux, and the cycles that every gives it" {
  let struck = "s(\"bd bd\")"
  let dry = levels_of(struck, 4.0)
  let pumped = i => dry[i] * rise(i % 8000)
  assert_levels(levels_of("\{struck}.pump()", 4.0), pumped)
  // The first cycle is one of them.
  assert_levels(levels_of("\{struck}.every(2, pump())", 4.0), i => {
    if i < 16000 {
      pumped(i)
    } else {
      dry[i]
    }
  })
  // The left ear hears the plain side only.
  let left = levels_of("\{struck}.jux(pump())", 4.0)
  let plain = levels_of("\{struck}.jux(gain(0))", 4.0)
  assert_levels(left, i => plain[i])
}

///|
test "notes that start together start it once" {
  let dry = levels_of("note(\"c4\").s(\"one\")", 4.0)
  assert_levels(
    levels_of(
      "stack(note(\"[c4,e4]\").s(\"one\"), note(\"g4\").s(\"one\")).pump()", 4.0,
    ),
    i => 3.0 * dry[i] * rise(i % 16000),
  )
}

///|
test "an echo does not start a shape, and one that stays at its level lets it through" {
  let dry = levels_of("note(\"c4 ~ ~ ~\").s(\"one\").back(1)", 1.9)
  assert_levels(
    levels_of("note(\"c4 ~ ~ ~\").s(\"one\").back(1).pump()", 1.9),
    i => dry[i] * rise(i),
  )
  assert_true(dry[9000:9010].iter().any(y => y > 0.1))
}

///|
test "a shape is let go when the last of the notes that go through it ends" {
  for
    phrases in [
      "note(\"c4 ~ ~ ~\").s(\"one\"), note(\"~ c4 c4 c4 ~ ~ ~ ~\").s(\"one\")", "note(\"c4 ~\").s(\"one\"), note(\"~ c4 ~ ~ ~ ~ ~ ~\").s(\"one\")",
      "note(\"c4 ~ ~ ~\").s(\"one\"), note(\"~ c4@3 ~ ~ ~ ~\").s(\"one\")",
    ] {
    assert_levels(levels_of("stack(\{phrases}).open()", 2.0), i => {
      fall(i - 8000)
    })
  }
}

///|
test "a note is as long as it is written, also when it is silent and another has its voice" {
  let other = "note(\"~ c4 ~ ~ ~ ~ ~ ~\").s(\"tick\")"
  let alone = levels_of(other, 2.0)
  assert_levels(
    levels_of("stack(note(\"c4 ~\").s(\"tick\").open(), \{other})", 2.0),
    i => fall(i - 8000) + alone[i],
  )
  // Also after the end of a score, where nothing else plays any more.
  let part = "stack(note(\"c4\").slow(2).s(\"tick\").open(), \{other})"
  assert_levels(
    levels_of("song(section(\"a\", 1, \{part}), part(\"p\", \"a\"))", 4.5),
    i => fall(i - 32000) + (if i < 16000 { alone[i] } else { 0.0 }),
  )
  assert_levels(levels_of("note(\"c4 ~\").s(\"tick\").gate(0.5).open()", 2.0), i => {
    fall(i - 4000)
  })
  // `drop` has an envelope, which takes a hold, and an ADSR takes it in another way.
  for sound in ["drop", "pad"] {
    assert_levels(
      levels_of(
        "note(\"c4 ~\").s(\"\{sound}\").gate(0).attack(0).hold(0.3).open()",
        2.0,
      ),
      i => fall(i - 2400),
    )
  }
  // The hold of the first goes on after that of the second.
  let held = (note, seconds) => {
    "note(\"\{note}\").s(\"drop\").gate(0).attack(0).hold(\{seconds})"
  }
  let (long, short) = (held("c4 ~ ~ ~", 0.7), held("~ c4 ~ ~", 0.1))
  assert_levels(levels_of("stack(\{long}, \{short}).open()", 2.0), i => {
    fall(i - 5600)
  })
}

///|
test "a shape is let go in each cycle, and in a part that comes back" {
  let phrase = "note(\"c4 ~\").s(\"tick\").open()"
  let each_cycle = i => {
    if i % 16000 < 8000 {
      1.0
    } else {
      fall(i % 16000 - 8000)
    }
  }
  assert_levels(levels_of(phrase, 7.0), each_cycle)
  assert_levels(
    levels_of(
      "song(section(\"a\", 1, \{phrase}), section(\"b\", 1, s(\"~\")), part(\"p\", \"a\"), part(\"q\", \"b\"), part(\"r\", \"a\"), part(\"s\", \"a\"))",
      8.5,
    ),
    i => if i / 16000 == 1 || i >= 64000 { 0.0 } else { each_cycle(i) },
  )
}

///|
/// Two seconds of `text`, at `bpm` from sample 4096 on.
fn heard_at_another_tempo(text : String, bpm : Int32) -> Array[Float] raise {
  let (player, cue) = player_of(sounds_with_shapes + text)
  let (_, other) = player_of("bpm(\{bpm}); note(\"c4\")")
  cue.start()
  let samples = play(player, 0.512)
  player.set_tempo(other.score().tempo)
  samples.append(play(player, 1.5))
  samples
}

///|
test "a note keeps its length in beats when the tempo changes, and a hold its seconds" {
  // 8000 samples in beats, of which 3904 are left, and 7200 in seconds.
  let in_beats = "note(\"c4 ~\").s(\"tick\")"
  let in_seconds = "note(\"c4 ~\").s(\"drop\").gate(0).attack(0).hold(0.9)"
  let both = "stack(\{in_beats}, \{in_seconds})"
  let slower = 4096 + 2 * 3904
  let faster = 4096 + 3904 / 2
  for
    each in [
      (in_beats, 60, slower),
      (in_beats, 240, faster),
      (in_seconds, 60, 7200),
      (in_seconds, 240, 7200),
      (both, 60, slower),
      (both, 240, 7200),
    ] {
    let (text, bpm, end) = each
    // The next cycle starts after 10048 samples at the faster tempo, and 27904 at the other.
    let length = if bpm == 60 { 16000 } else { 10000 }
    let samples = heard_at_another_tempo("\{text}.open()", bpm)[:length].to_owned()
    assert_levels(levels(samples), i => fall(i - end))
  }
}

///|
test "a voice keeps the same lengths when the tempo changes" {
  let flat = "\{numbers}note(\"c4 ~\").s(\"flat\")"
  for each in [(60, 4096 + 2 * 3904), (240, 4096 + 3904 / 2)] {
    let (bpm, end) = each
    // The jump up at the next note is none down.
    assert_eq(end_of(heard_at_another_tempo(flat, bpm)[:12000].to_owned()), end)
    // Its hold says how long it is.
    let held = "note(\"c4 ~\").s(\"triangle\").hold(0.9).release(0.05)"
    assert_eq(
      heard_at_another_tempo(held, bpm)[:10000],
      heard_at_another_tempo(held, 120)[:10000],
      msg=bpm.to_string(),
    )
  }
}

///|
/// Both are a number while they are held.
let numbers : String = "sound flat(pitch) { output 0.1 * release(0); } sound over(signal) { output 0 * signal + 0.1 * release(0); } "

///|
/// Where such a number ends, which is the one jump down.
fn end_of(samples : Array[Float]) -> Int32 raise {
  let mut end = 1
  for i in 1..<samples.length() {
    if samples[i] - samples[i - 1] < samples[end] - samples[end - 1] {
      end = i
    }
  }
  assert_true(samples[end] - samples[end - 1] < -0.01)
  end
}

///|
test "a shape in an effect ends at the same sample as the note" {
  for bpm in [113, 120] {
    // At 120 bpm a step has 4000 samples, and the first two are 400.4 and 400.8.
    for gate in ["0.1001", "0.1002", "0.217", "0.33"] {
      let score = "\{numbers}bpm(\{bpm}); note(\"~ c4 ~ ~\").s(\"flat\").gate(\{gate})"
      assert_eq(
        end_of(heard("\{score}.over()", 1.0)),
        end_of(heard(score, 1.0)),
        msg=score,
      )
    }
  }
}

///|
test "a shape goes on to the end of its note when the text changes" {
  let other = "note(\"~ c4 ~ ~ ~ ~ ~ ~\").s(\"tick\").gain(0)"
  let open = "note(\"c4 ~\").s(\"tick\").open()"
  let song = phrase => {
    "song(section(\"a\", 1, stack(\{phrase}, \{other})), part(\"p\", \"a\"))"
  }
  for
    each in [
      // One that nobody touched, and one that is not there any more.
      (
        "stack(\{open}, \{other})",
        "stack(\{open}, \{other}.gain(0))",
        8000,
        120,
      ),
      ("stack(\{open}, \{other})", "stack(note(\"~\"), \{other})", 8000, 120),
      // At half the speed from 2560 on.
      (
        "stack(\{open}, \{other})",
        "bpm(60); stack(note(\"~\"), \{other})",
        2560 + 2 * (8000 - 2560),
        120,
      ),
      // Its note is longer than the score, and its voice plays another one.
      (
        song("note(\"c4\").slow(2).s(\"tick\").open()"),
        song("note(\"~\")"),
        32000,
        270,
      ),
    ] {
    let (before, after, end, blocks) = each
    let performance = Performance(before, sounds=sounds_with_shapes)
    performance.cue().start()
    performance.until(20)
    performance.write(after)
    performance.cue().replace()
    performance.until(blocks)
    // The left ear and 0.7 of the right one.
    assert_levels(levels(performance.samples.map(y => y / 1.7)), i => {
      fall(i - end)
    })
  }
}

///|
test "what goes into a closed shape goes on, and is heard when the next note opens it" {
  // The first note lasts until 6000, and is heard 4000 later. The second starts at 8000.
  let phrase = "note(\"[c4@3 ~] [c4 ~ ~ ~]\")"
  let dry = levels_of("\{phrase}.s(\"one\")", 1.4)
  assert_levels(levels_of("\{phrase}.s(\"one\").past()", 1.4), i => {
    if i < 8000 {
      0.0
    } else {
      dry[i - 4000] * strike(i - 8000)
    }
  })
  let ring = levels_of("\{phrase}.s(\"low\").ring()", 1.4)
  assert_true(ring[7990:8010].iter().any(y => y.abs() > 0.1))
  assert_levels(levels_of("\{phrase}.s(\"low\").ringing()", 1.4), i => {
    ring[i] * strike(i % 8000)
  })
}

///|
test "a shape takes its parts from the brackets" {
  let phrase = "note(\"c4 c4\").s(\"one\")"
  let dry = levels_of(phrase, 4.0)
  assert_levels(levels_of("\{phrase}.pump(\"0.2 0.1\")", 4.0), i => {
    let i = i % 16000
    dry[i] * (if i < 8000 { rise(i) } else { rise(2 * (i - 8000) + 1) })
  })
}

///|
test "shapes in effects do not depend on the blocks of a host" {
  let text = "\{sounds_with_shapes}stack(note(\"c4 e4 g4\").s(\"one\"), note(\"c4 ~ ~ e4 ~\").s(\"tick\").thru()).pump(\"0.1 0.3\").open()"
  let whole = heard(text, 3.0)
  assert_true(loudest_between(whole, 0.0, 3.0) > 0.005)
  for blocks in ([[1], [64], [100], [7, 128, 31]] : Array[Array[Int32]]) {
    assert_true(heard(text, 3.0, blocks~)[:24000] == whole[:24000])
  }
}

///|
test "a silent note starts a shape, as in the documentation" {
  let (chord, silent) = (
    "note(\"c4\").s(\"one\")", "note(\"c4*4\").s(\"one\").gain(0)",
  )
  let dip = "sound dip(signal) { output signal * (1 - attack(0.005).decay(0.3)); } "
  let dry = levels_of(chord, 2.0)
  assert_levels(levels_of("\{dip}stack(\{chord}, \{silent}).dip()", 2.0), i => {
    // 0.005 seconds up, and 0.3 down.
    let at = i % 4000
    let level = if at < 40 {
      (at + 1).to_double() / 40.0
    } else if at < 40 + 2400 {
      @math.pow(0.001, (at - 40).to_double() / 2400.0)
    } else {
      0.0
    }
    dry[i] * (1.0 - level)
  })
}

///|
test "a method for the envelope reaches the notes, and not a shape of an effect" {
  let sounds = "sound swell(signal, envelope = attack(0.2)) { output signal * envelope; } sound swelling(signal) { output signal * attack(0.2); } "
  let phrase = "note(\"c4 e4\").s(\"drop\")"
  let a = heard("\{sounds}\{phrase}.swell().attack(0.1)", 2.0)
  let b = heard("\{sounds}\{phrase}.attack(0.1).swelling()", 2.0)
  assert_true(loudest_between(a, 0.0, 2.0) > 0.01)
  assert_true(a == b)
  assert_true(farthest(a, heard("\{sounds}\{phrase}.swell()", 2.0)) > 0.01)
}

///|
test "a value goes to the same input after a phrase as in a sound" {
  // The first is `envelope`, as for each other name.
  for name in ["envelope", "other"] {
    let sounds = "sound swell(signal, \{name} = attack(0.2), level = 1) { output level * signal * \{name}; } "
    let phrase = "\{sounds}note(\"c4 e4\").s(\"drop\")"
    assert_eq(
      heard("\{phrase}.swell(0.5)", 1.0),
      heard("\{phrase}.swell(0.5, 1)", 1.0),
      msg=name,
    )
    assert_true(
      farthest(
        heard("\{phrase}.swell(0.5)", 1.0),
        heard("\{phrase}.swell()", 1.0),
      ) >
      0.01,
      msg=name,
    )
  }
}

///|
test "playing again starts with every shape at rest, and a score with shapes comes to an end" {
  let text = "song(section(\"a\", 2, stack(note(\"c4 ~\").s(\"tick\"), note(\"~ c4@2 ~\").s(\"one\").thru()).pump().open()), part(\"p\", \"a\"))"
  let (player, cue) = player_of(sounds_with_shapes + text)
  cue.start()
  let first = play(player, 3.0)
  assert_true(player.effects_sound())
  cue.start()
  assert_true(play(player, 3.0) == first)
  // The section ends at 4 s, and nothing sounds any more.
  ignore(play(player, 0.9))
  assert_true(player.effects_sound())
  ignore(play(player, 0.2))
  assert_false(player.effects_sound())
}

///|
test "playing again forgets how long the last note was held" {
  // Nothing but its hold says how long a note is: the second ends after 1.2 s.
  let text = "note(\"c4 c4\").s(\"drop\").hold(\"0.1 0.2\").gate(0).open()"
  let (player, cue) = player_of(sounds_with_shapes + text)
  cue.start()
  let first = play(player, 1.1)
  cue.start()
  assert_eq(play(player, 1.1), first)
}

///|
test "how long nothing was played does not change what an effect does to a note" {
  // What it multiplies is 1 from 0.25 s after its section began.
  for effect in ["1 - signal", "1 - 0 * decay(0.1)"] {
    let sounds = "sound one(pitch) { output 0.2 * sine(pitch) * release(0); } sound after(signal) { output signal * (\{effect}).ago(0.25); } "
    for rests in ["~", "~@3", "~@11"] {
      let phrase = "bpm(120); note(\"[\{rests} c5 ~ ~ ~ ~]/4\").s(\"one\").gate(0.1)"
      let dry = heard("\{sounds}\{phrase}", 8.0)
      assert_true(loudest_between(dry, 0.0, 8.0) > 0.01)
      assert_true(
        farthest(heard("\{sounds}\{phrase}.after()", 8.0), dry) < 0.00001,
        msg="\{effect} \{rests}",
      )
    }
  }
}
