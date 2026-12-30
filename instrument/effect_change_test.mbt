// What a score changes in a sound after a phrase, by what is heard. Two seconds are a
// cycle, 16,000 samples. Values are read every 128 samples.

///|
/// How far two texts are apart, and how loud the first one is.
fn compare(a : String, b : String, seconds~ : Double = 4.0) -> Double raise {
  let (x, y) = (heard(a, seconds), heard(b, seconds))
  assert_true(loudest_between(x, 0.0, seconds) > 0.001)
  farthest(x, y)
}

///|
fn assert_alike(a : String, b : String) -> Unit raise {
  let most = compare(a, b)
  if most > 0.00002 {
    fail("\{a} is not \{b}: \{most}")
  }
}

///|
/// A note that sounds all the time.
let held : String = "note(\"60\").s(\"triangle\").attack(0).sustain(1)"

///|
test "a gain after an effect goes to a step in a line that ends before it" {
  let dry = heard("\{held}.thru()", 2.0)
  let wet = heard("\{held}.thru().gain(\"1 0.2\")", 2.0)
  // Every 128 samples the score is read for 256 samples later. The step at 8,000 is read
  // at 7,808, as 7,680 still reads 7,936, and the one at 16,000 at 15,744.
  let mut most = 0.0
  for i in 0..<dry.length() {
    let gain = if i < 7808 {
      1.0
    } else if i < 7936 {
      1.0 - 0.8 * (i - 7808 + 1).to_double() / 128.0
    } else if i < 15744 {
      0.2
    } else if i < 15872 {
      0.2 + 0.8 * (i - 15744 + 1).to_double() / 128.0
    } else {
      1.0
    }
    most = most.max((wet[i].to_double() - gain * dry[i].to_double()).abs())
  }
  assert_true(loudest_between(dry, 1.0, 1.9) > 0.05)
  assert_true(most < 0.000001)
}

///|
test "what is about sound is about the whole after an effect, and about each note before it" {
  let x = "note(\"60 64\").s(\"drop\")"
  // Of a square, a gain before it counts twice.
  assert_alike("\{x}.gain(0.5).bend().gain(0.5)", "\{x}.bend().gain(0.125)")
  assert_alike("\{x}.gain(\"1 0.5\").bend()", "\{x}.bend().gain(\"1 0.25\")")
  assert_true(compare("\{x}.gain(0.5).bend()", "\{x}.bend().gain(0.5)") > 0.01)
  // One turns the echo of the first note down, the other does not.
  let first = "note(\"60 ~\").s(\"drop\")"
  let of_each = heard("\{first}.gain(\"1 0.2\").echo(0.9, 0.9)", 2.0)
  let of_all = heard("\{first}.echo(0.9, 0.9).gain(\"1 0.2\")", 2.0)
  let plain = heard("\{first}.echo(0.9, 0.9)", 2.0)
  let level = samples => loudest_between(samples, 1.0, 1.9)
  assert_true(level(plain) > 0.01)
  assert_true((level(of_each) - level(plain)).abs() < 0.00001)
  assert_true((level(of_all) - 0.2 * level(plain)).abs() < 0.00001)
}

///|
test "each method about sound does to the whole what it does to a note" {
  let x = "note(\"60 [64,67]\").s(\"drop\")"
  for
    each in [
      "gain(0.3)", "gain(sine.slow(4))", "room(0.5)", "delay(0.4)", "room(0.3).delay(0.2)",
    ] {
    let most = compare("\{x}.thru().\{each}", "\{x}.\{each}")
    // Notes take a signal in steps.
    let limit = if each.contains("sine") { 0.02 } else { 0.0001 }
    if most > limit {
      fail("\{each}: \{most}")
    }
    assert_true(compare("\{x}.thru().\{each}", x) > 0.003)
  }
  // A note has both filters, wide open. After an effect there are those that are set.
  for each in [("lpf(700, 3)", "lpf(18000)"), ("hpf(900)", "hpf(20)")] {
    let (set, open) = each
    assert_alike("\{x}.thru().\{set}", "\{x}.\{set}.thru().\{open}")
    assert_true(compare("\{x}.thru().\{set}", x) > 0.05)
  }
  // The drum itself is not turned down by a note, but it is as a part of the whole.
  let beat = "s(\"bd*4\")"
  assert_alike(
    "stack(\{beat}, \{x}.thru().duck(0.8))",
    "stack(\{beat}, \{x}.duck(0.8))",
  )
  assert_true(
    compare(
      "stack(\{beat}, \{x}).thru().duck(0.8)",
      "stack(\{beat}, \{x}).duck(0.8)",
    ) >
    0.01,
  )
  // This is the left ear.
  let right = heard("\{x}.thru().pan(1)", 2.0)
  assert_true(loudest_between(right, 0.0, 2.0) < 0.000001)
}

///|
test "a fade after an effect is that of the notes, wherever its section starts" {
  // Notes take a fade in steps of 128 samples, up to 256 later than it says. In 2 cycles of
  // 16,000 samples, 384 are 0.012 of the way. In one ear the note is as loud as the root of a half, and the output
  // gain makes 0.3 of that.
  let flat = "sound flat(pitch) { output sine(pitch); }"
  let x = "note(\"60\").s(\"flat\").slow(2)"
  let alike = (make : (String) -> String, seconds : Double) => {
    let a = heard(flat + make("\{x}.thru()"), seconds)
    let b = heard(flat + make(x), seconds)
    let most = farthest(a, b)
    if most > 0.003 {
      fail("\{make("x")}: \{most}")
    }
    a
  }
  for fade in ["fadeOut(2)", "fadeIn(2)"] {
    let is_out = fade == "fadeOut(2)"
    let alone = alike(
      x => "song(section(\"b\", 2, \{x}.\{fade}), part(\"1\", \"b\"))",
      4.0,
    )
    let level = (a : Array[Float], second : Double) => {
      loudest_between(a, second, second + 0.05) / (0.3 * 0.5.sqrt())
    }
    // Halfway after 2 s.
    assert_true((level(alone, 2.0) - 0.5).abs() < 0.02)
    assert_true(
      (level(alone, 3.0) - (if is_out { 0.25 } else { 0.75 })).abs() < 0.02,
    )
    // The second section, of 2 cycles, starts at 2 s, and the song again at 6 s.
    let song = alike(
      x => {
        "song(section(\"a\", 1, note(\"~\")), section(\"b\", 2, \{x}.\{fade}), part(\"1\", \"a\"), part(\"2\", \"b\")).repeat()"
      },
      11.0,
    )
    for start in [2.0, 8.0] {
      assert_true((level(song, start + 2.0) - 0.5).abs() < 0.02)
      assert_true(
        (level(song, start + 3.0) - (if is_out { 0.25 } else { 0.75 })).abs() <
        0.03,
      )
    }
  }
}

///|
test "what a mix cannot have leaves the whole as it is" {
  // A note does not start with a gain that is no number, but the whole has begun.
  let x = "note(\"60*8\").s(\"drop\").thru()"
  let huge = "1".pad_end(201, '0')
  assert_alike(
    "\{x}.gain(\"0.3 \{huge}\").gain(\"1 \{huge}\")",
    "\{x}.gain(0.3)",
  )
}

///|
test "playing again starts with nothing of the values before" {
  // No mix can have the first gain, so nothing tells the whole to leave the last.
  let huge = "1".pad_end(201, '0')
  for
    each in [
      "gain(\"\{huge} 0.3\").gain(\"\{huge} 1\")",
      "gain(\"0.2 1\").pan(\"0 1\")",
    ] {
    let (player, cue) = player_of("note(\"60*8\").s(\"drop\").thru().\{each}")
    let both = () => {
      let samples : Array[Float] = []
      for _ in 0..<94 {
        ignore(player.process(up_to=128))
        let { left, right, } = player.output()
        for i in 0..<left.length() {
          samples.push(left[i])
          samples.push(right[i])
        }
      }
      samples
    }
    cue.start()
    let first = both()
    cue.start()
    assert_true(both() == first)
  }
}

///|
test "a pan of the whole is a balance, as of a stereo sample" {
  // Halfway to the right, the right ear stays as it is and the left is halved. A note
  // moves instead from one ear to the other, and is louder at the side.
  let (player, cue) = player_of("\{held}.thru().pan(0.5)")
  cue.start()
  let dry = heard("\{held}.thru()", 0.5)
  let mut at = 0
  while at < dry.length() {
    ignore(player.process(up_to=128))
    let { left, right, } = player.output()
    for i in 0..<left.length() {
      if at + i < dry.length() {
        // Both ears of the dry one are the same.
        let y = dry[at + i].to_double()
        assert_true((left[i].to_double() - 0.5 * y).abs() < 0.000001)
        assert_true((right[i].to_double() - y).abs() < 0.000001)
      }
    }
    at += left.length()
  }
}

///|
test "a value in the brackets can be a pattern or a signal" {
  let x = "note(\"60 64 67 72\").s(\"drop\")"
  assert_alike("\{x}.more(\"1 0.2\")", "\{x}.thru().gain(\"1 0.2\")")
  assert_alike(
    "\{x}.more(sine.range(0.1, 1).slow(2))",
    "\{x}.thru().gain(sine.range(0.1, 1).slow(2))",
  )
  // While it rests, the input has its own value, which is 2.
  assert_alike("\{x}.more(\"1 ~\")", "\{x}.thru().gain(\"1 2\")")
  // Time methods do to it what they do to a gain of the notes. These are over before the
  // next step.
  let short = "\{x}.decay(0.03)"
  for
    each in [
      "fast(2)", "slow(2)", "late(1/8)", "rev()", "iter(4)", "every(2, fast(2))",
      "loopCycle(1, 1)", "every(2, rev())",
    ] {
    assert_alike(
      "\{short}.more(\"1 0.2 0.5 0.8\").\{each}",
      "\{short}.gain(\"1 0.2 0.5 0.8\").thru().\{each}",
    )
  }
}

///|
test "a time that jumps goes on with what is there, and one that moves bends it" {
  // Each half has its own echo, and the first is over when the second begins.
  assert_alike(
    "note(\"60 64\").s(\"drop\").decay(0.05).echo(\"0.05 0.1\", 0.2)", "stack(note(\"60 ~\").s(\"drop\").decay(0.05).echo(0.05, 0.2), note(\"~ 64\").s(\"drop\").decay(0.05).echo(0.1, 0.2))",
  )
  // The time gets longer by 0.01 s in 1 s, so a wave of 100 Hz comes out with 99 Hz. In
  // half a second one of 99 Hz turns 49.5 times and one of 100 Hz 50 times.
  let wave = "sound flat(pitch) { output sine(100) * hold(100); } sound past(signal, time) { output signal.ago(time); }"
  let turned = (time : String) => {
    let samples = heard(
      "\{wave} note(\"60\").s(\"flat\").slow(8).past(\{time})",
      4.0,
    )
    let part = (from : Int32) => {
      let mut re = 0.0
      let mut im = 0.0
      for i in from..<(from + 2000) {
        let angle = 2.0 * @math.PI * 100.0 * i.to_double() / 8000.0
        re += samples[i].to_double() * @math.cos(angle)
        im += samples[i].to_double() * @math.sin(angle)
      }
      assert_true(re * re + im * im > 1000.0)
      @math.atan2(im, re)
    }
    let turns = (part(20000) - part(16000)).abs() / (2.0 * @math.PI)
    turns.min(1.0 - turns)
  }
  assert_true((turned("saw.range(0.1, 0.18).slow(4)") - 0.5).abs() < 0.01)
  assert_true(turned("0.1") < 0.01)
}

///|
test "an effect keeps its values while nothing plays that leads to it" {
  let x = "note(\"60 ~ ~ ~\").s(\"drop\")"
  let of = (rest : String) => heard("\{x}.every(2, echo(0.7, 0.9))\{rest}", 4.0)
  let (plain, half) = (of(""), of(".gain(0.5)"))
  let level = samples => loudest_between(samples, 2.6, 3.4)
  assert_true(level(plain) > 0.01)
  assert_true((level(half) - 0.5 * level(plain)).abs() < 0.00002)
  // A branch says what it says and no more.
  assert_alike("\{x}.thru().every(2, gain(0.2))", "\{x}.every(2, gain(0.2))")
}

///|
test "a copy that sounds different has an effect of its own" {
  let x = "note(\"60 ~\").s(\"drop\")"
  assert_alike(
    "\{x}.bend().superimpose(gain(0.2))",
    "stack(\{x}.bend(), \{x}.bend().gain(0.2))",
  )
  assert_alike(
    "\{x}.bend().off(1/4, transpose(7).lpf(900))",
    "stack(\{x}.bend(), \{x}.transpose(7).late(1/4).bend().lpf(900))",
  )
  // Patterns in the brackets go with the copy, and in every effect of several.
  let short = "note(\"60 64 67 72\").s(\"drop\").decay(0.03)"
  assert_alike(
    "\{short}.more(\"1 0.5 0.8 0.3\").off(1/8, gain(0.2))",
    "stack(\{short}.gain(\"1 0.5 0.8 0.3\"), \{short}.gain(\"1 0.5 0.8 0.3\").late(1/8).gain(0.2)).thru()",
  )
  assert_alike(
    "\{short}.more(\"1 0.5\").bend().more(\"1 0.25 0.5 1\").fast(2).rev()",
    "\{short}.gain(\"1 0.5\").bend().gain(\"1 0.25 0.5 1\").fast(2).rev()",
  )
  // The left ear has the pattern as it is.
  assert_alike("\{x}.bend().jux(transpose(7))", "\{x}.bend().pan(-1)")
  assert_alike(
    "\{x}.jux(transpose(7)).thru().jux(transpose(5))",
    "\{x}.jux(transpose(7)).thru().pan(-1)",
  )
}

///|
test "values are those of the section, from its first sample" {
  let song = (first : String, second : String) => {
    "bpm(240); song(section(\"a\", 1, note(\"60\").s(\"drop\")\{first}), section(\"b\", 1, note(\"64\").s(\"drop\")\{second}), part(\"1\", \"a\"), part(\"2\", \"b\"), part(\"3\", \"a\"))"
  }
  assert_alike(
    song(".thru().gain(0.2)", ".thru().gain(\"0.7 0.1\")"),
    song(".gain(0.2)", ".gain(\"0.7 0.1\")"),
  )
}

///|
test "an effect that slept has the values that were said meanwhile" {
  // It sleeps from about 0.3 s after each note on.
  let x = "note(\"60 64 67 72\").s(\"drop\").decay(0.05)"
  assert_alike(
    "\{x}.more(\"1 1 0.2 [0.2 0.5]\").lpf(\"900 [900 400] 400 700\").gain(\"1 1 0.5 0.5\")",
    "\{x}.gain(\"1 1 0.1 0.1\").lpf(\"900 900 400 700\").thru().lpf(18000)",
  )
}

///|
test "nothing that changes depends on the blocks of a host" {
  let text = "bpm(130); song(section(\"a\", 1, note(\"60 [62,69]\").s(\"drop\").more(\"1 0.4 0.7\").echo(sine.range(0.01, 0.02), \"0.5 0.2\").gain(\"1 0.5\").pan(sine)), section(\"b\", 1, note(\"50\").s(\"drop\").echo(0.3).fadeOut(0.5)), part(\"1\", \"a\"), part(\"2\", \"b\"), part(\"3\", \"a\"))"
  let whole = heard(text, 5.0)
  assert_true(loudest_between(whole, 0.0, 5.0) > 0.01)
  for blocks in [[64], [100], [1, 127, 3, 50]] {
    let most = farthest(whole, heard(text, 5.0, blocks~))
    if most > 0.00002 {
      fail("blocks of \{blocks[0]}: \{most}")
    }
  }
}

///|
test "a loop whose level a score sets is kept at full scale, others are left alone" {
  let x = "note(\"60*8\").s(\"drop\").gain(3)"
  let loud = heard("\{x}.echo(0.25, \"1 1.1\")", 8.0)
  assert_true(loudest_between(loud, 6.0, 8.0) > 1.0)
  assert_true(loudest_between(loud, 0.0, 8.0) < 6.0)
  // One that gets weaker by itself is only louder if its notes are.
  let quiet = heard("note(\"60*8\").s(\"drop\").gain(0.3).echo(0.25, 0.9)", 8.0)
  let sum = heard("\{x}.echo(0.25, 0.9)", 8.0)
  assert_true(loudest_between(sum, 6.0, 8.0) > 1.0)
  for i, y in sum {
    assert_true((y - 10.0 * quiet[i]).abs() < 0.0001)
  }
}

///|
test "why a value cannot be given" {
  let sounds = "sound soften(signal, cutoff, q = 0.7) { output signal.lpf(cutoff, q); } sound sway(signal, depth = decay(0.5)) { output signal * depth; } "
  inspect(
    [
      "echo(\"0.1 -0.2\")", "echo(\"0.1 ~\")", "echo(\"0.1 200\")", "echo(sine)",
      "soften(500, \"1 ~\")", "soften(500, \"0 ~\")", "sway(\"1 ~\")", "sway(\"1 2\")",
    ]
    .map(each => {
      let text = "\{sounds}note(\"60\").s(\"drop\").\{each}"
      match problem(text) {
        [.. "position ", .. rest] =>
          "\{each}: \{rest[rest.find(":").unwrap() + 2:]}"
        why => "\{each}: \{why}"
      }
    })
    .join("\n"),
    content=(
      #|echo("0.1 -0.2"): in 'echo': 'ago' has to be 0 seconds or more, not -0.2
      #|echo("0.1 ~"): 'time' of 'echo' has no value while this pattern rests; give it one in every step, or give 'time' a value of its own
      #|echo("0.1 200"): with 'echo', the times ago of the text add up to more than 348 seconds; those of a note count once for each of its voices, and those of a sound after a phrase twice, for two ears, with 4 seconds for a .delay before it and 0.6 for a .room
      #|echo(sine): plays
      #|soften(500, "1 ~"): plays
      #|soften(500, "0 ~"): in 'soften': 'q' has to be from 0.0001 to 1000, not 0
      #|sway("1 ~"): in 'sway': 'depth' is a shape by itself, which has no number for a pattern that rests; give it one in every step
      #|sway("1 2"): plays
    ),
  )
}
