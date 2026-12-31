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
test "a note keeps its length in beats when the tempo changes" {
  let (player, cue) = player_of(
    sounds_with_shapes + "note(\"c4 ~\").s(\"tick\").open()",
  )
  let (_, slower) = player_of("bpm(60); note(\"c4\")")
  cue.start()
  let samples = play(player, 0.512)
  // From 4096 on it is played at half the speed, so what is left lasts twice as long.
  player.set_tempo(slower.score().tempo)
  samples.append(play(player, 1.5))
  assert_levels(levels(samples), i => fall(i - (4096 + 2 * (8000 - 4096))))
}

///|
test "a shape in an effect ends at the same sample as the note" {
  // Each is a number while it is held, and the end is the one jump down.
  let sounds = "sound flat(pitch) { output 0.1 * release(0); } sound over(signal) { output 0 * signal + 0.1 * release(0); } "
  let end = text => {
    let samples = heard("\{sounds}\{text}", 1.0)
    let mut end = 1
    for i in 1..<samples.length() {
      if samples[i] - samples[i - 1] < samples[end] - samples[end - 1] {
        end = i
      }
    }
    assert_true(samples[end] - samples[end - 1] < -0.01)
    end
  }
  for bpm in [113, 120] {
    // At 120 bpm a step has 4000 samples, and the first two are 400.4 and 400.8.
    for gate in ["0.1001", "0.1002", "0.217", "0.33"] {
      let score = "bpm(\{bpm}); note(\"~ c4 ~ ~\").s(\"flat\").gate(\{gate})"
      assert_eq(end("\{score}.over()"), end(score), msg=score)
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
