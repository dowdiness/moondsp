// Sounds that a score writes after a phrase, by what is heard.

///|
const RATE : Int32 = 8000

///|
let sounds_of_the_tests : String =
  #|sound drop(pitch, envelope = decay(0.15)) { output sine(pitch) * envelope; }
  #|sound echo(signal, time, level = 0.6) { output signal + level * self.ago(time).lpf(1500); }
  #|sound bend(signal) { output signal * signal; }
  #|sound thru(signal) { output signal; }
  #|sound more(signal, amount = 2) { output amount * signal; }
  #|sound hiss(signal) { output signal + 0.2 * noise(); }

///|
fn player_of(text : String) -> (@player.Player, @player.Cue) raise {
  let { score, sounds, .. } = @instrument.read(
    sounds_of_the_tests + "\n" + text,
    @presets.standard(),
  )
  let player = @render.player(sample_rate=RATE, sounds~)
  (
    player,
    player.compile(
      @mini.PlaybackInput::text(score, catalog=sounds.catalog()).to_song(),
    ),
  )
}

///|
/// The left ear of the first `seconds`, in blocks of `blocks` samples in turn.
fn heard(
  text : String,
  seconds : Double,
  blocks~ : Array[Int32] = [128],
) -> Array[Float] raise {
  let (player, cue) = player_of(text)
  cue.start()
  play(player, seconds, blocks~)
}

///|
/// The left ear, and as much of the right one as `right` says.
fn play(
  player : @player.Player,
  seconds : Double,
  blocks~ : Array[Int32] = [128],
  right~ : Float = 0.0,
) -> Array[Float] {
  let samples : Array[Float] = []
  let mut block = 0
  while samples.length() < (seconds * RATE.to_double()).to_int() {
    ignore(player.process(up_to=blocks[block % blocks.length()]))
    block += 1
    let output = player.output()
    for i, y in output.left {
      samples.push(y + right * output.right[i])
    }
  }
  samples
}

///|
fn loudest_between(
  samples : Array[Float],
  from : Double,
  to : Double,
) -> Double {
  let rate = RATE.to_double()
  let mut most = 0.0
  for y in samples[(from * rate).to_int():(to * rate).to_int()] {
    most = most.max(y.to_double().abs())
  }
  most
}

///|
fn farthest(a : Array[Float], b : Array[Float]) -> Double {
  let mut most = 0.0
  for i in 0..<a.length().min(b.length()) {
    most = most.max((a[i] - b[i]).to_double().abs())
  }
  most
}

///|
/// The filter of `.lpf(hz)`, from the equations of a state variable filter with
/// trapezoidal integrators.
fn lowpass(hz : Double) -> (Double) -> Double {
  let g = @math.tan(@math.PI * hz / RATE.to_double())
  let k = 1.0 / 0.707
  let mut band = 0.0
  let mut low = 0.0
  input => {
    let high = (input - (k + g) * band - low) / (1.0 + g * (g + k))
    let v1 = g * high + band
    let v2 = g * v1 + low
    band = g * high + v1
    low = g * v1 + v2
    v2
  }
}

///|
test "all notes of a phrase go through one echo" {
  let phrase = "note(\"e4 ~ b4 g4 ~ ~ ~ ~\").s(\"drop\")"
  let dry = heard(phrase, 5.0)
  let wet = heard(phrase + ".echo(0.3)", 5.0)
  let filter = lowpass(1500.0)
  let turn = 2400
  let model : Array[Double] = []
  for i, y in dry {
    let past = if i >= turn { model[i - turn] } else { 0.0 }
    model.push(y.to_double() + 0.6 * filter(past))
  }
  let mut most = 0.0
  let mut loudest = 0.0
  for i, y in wet {
    most = most.max((y.to_double() - model[i]).abs())
    loudest = loudest.max(y.to_double().abs())
  }
  assert_true(loudest > 0.1)
  assert_true(most < 0.000001)
  assert_true(farthest(dry, wet) > 0.1)
}

///|
/// Whether two texts sound alike.
fn alike(a : String, b : String) -> Bool raise {
  let (x, y) = (heard(a, 2.5), heard(b, 2.5))
  assert_true(loudest_between(x, 0.0, 2.5) > 0.001)
  farthest(x, y) < 0.00001
}

///|
test "one effect hears its notes together, two hear them apart" {
  let (x, y) = ("note(\"60\").s(\"drop\")", "note(\"67\").s(\"drop\")")
  // Of a sum, a square is not the sum of the squares.
  assert_true(
    alike("note(\"[60,67]\").s(\"drop\").bend()", "stack(\{x}, \{y}).bend()"),
  )
  assert_true(
    alike(
      "stack(\{x}.bend(), \{y}.bend())",
      "let p = \{y}.bend(); stack(\{x}.bend(), p)",
    ),
  )
  assert_false(
    alike("stack(\{x}, \{y}).bend()", "stack(\{x}.bend(), \{y}.bend())"),
  )
  // An echo of three is the echo of each. One that is too quiet to hear stops.
  let sum = heard(
    "stack(\{x}, \{y}, note(\"72\").s(\"drop\").late(1/16)).echo(0.05)",
    2.0,
  )
  let parts = [
    "\{x}.echo(0.05)",
    "\{y}.echo(0.05)",
    "note(\"72\").s(\"drop\").late(1/16).echo(0.05)",
  ].map(text => heard(text, 2.0))
  for i, sample in sum {
    let apart = parts[0][i] + parts[1][i] + parts[2][i]
    assert_true((sample - apart).abs() < 0.00005)
  }
}

///|
test "what is about notes reaches the notes, and effects are heard in their order" {
  let x = "note(\"60 64\").s(\"drop\")"
  for
    pair in [
      ("\{x}.echo(0.3).transpose(3)", "\{x}.transpose(3).echo(0.3)"),
      ("\{x}.echo(0.3).decay(0.05)", "\{x}.decay(0.05).echo(0.3)"),
      ("\{x}.thru().s(\"triangle\")", "\{x}.s(\"triangle\")"),
      ("\{x}.echo(0.3).fast(2)", "\{x}.fast(2).echo(0.3)"),
      ("\{x}.echo(0.3).late(1/8)", "\{x}.late(1/8).echo(0.3)"),
      (
        "\{x}.echo(0.3).superimpose(transpose(7))",
        "\{x}.superimpose(transpose(7)).echo(0.3)",
      ),
      ("\{x}.echo(0.3, 0.6)", "\{x}.echo(0.3)"),
      ("\{x}.thru().more(0.5)", "\{x}.gain(0.5)"),
      ("\{x}.gain(\"1 0.2\").thru()", "\{x}.gain(\"1 0.2\")"),
    ] {
    if !alike(pair.0, pair.1) {
      fail("\{pair.0} is not \{pair.1}")
    }
  }
  for
    pair in [
      ("\{x}.echo(0.3)", "\{x}.echo(0.31)"),
      ("\{x}.echo(0.3)", "\{x}.echo(0.3, 0.5)"),
      ("\{x}.more(3).bend()", "\{x}.bend().more(3)"),
      (
        "\{x}.echo(0.3).superimpose(transpose(7).bend())",
        "\{x}.superimpose(transpose(7)).echo(0.3).bend()",
      ),
    ] {
    if alike(pair.0, pair.1) {
      fail("\{pair.0} is \{pair.1}")
    }
  }
}

///|
test "an echo rings on through the cycles in which nothing goes into it" {
  // Two seconds are a cycle. Only every other one is echoed.
  let x = "note(\"60 ~ ~ ~\").s(\"drop\")"
  let samples = heard("\{x}.every(2, echo(0.7, 0.9))", 4.0)
  // Of 2 s and 0.7 s later 0.9, and so on.
  assert_true(loudest_between(samples, 2.1, 2.7) > 0.01)
  assert_true(loudest_between(samples, 0.7, 0.8) > 0.01)
}

///|
test "nothing depends on the blocks of a host" {
  let text = "bpm(130); song(section(\"a\", 1, note(\"60 [62,69]\").s(\"drop\").hiss().echo(0.013)), section(\"b\", 1/2, note(\"50\").s(\"drop\").echo(0.3)), part(\"1\", \"a\"), part(\"2\", \"b\"), part(\"3\", \"a\"))"
  let whole = heard(text, 7.0)
  assert_true(loudest_between(whole, 0.0, 7.0) > 0.01)
  for blocks in [[64], [100], [1, 127, 3, 50]] {
    let other = heard(text, 7.0, blocks~)
    // A voice that is silent is given back at the end of a block.
    let most = farthest(whole, other)
    if most > 0.00002 {
      fail("blocks of \{blocks[0]}: \{most}")
    }
  }
}

///|
test "a note plays into its own effect, also with a voice taken from another one" {
  // Fourteen notes ring at once, two more than there are voices.
  let long = "note(\"60*14\").s(\"drop\").decay(8)"
  let short = "note(\"72 ~ 67 ~\").s(\"drop\")"
  let apart = heard("stack(\{long}.more(0), \{short}.thru())", 4.0)
  let quiet = heard("stack(\{long}.gain(0), \{short})", 4.0)
  assert_true(loudest_between(quiet, 0.0, 4.0) > 0.1)
  assert_true(farthest(apart, quiet) < 0.00002)
}

///|
test "what sounds by itself stops with its section, and comes back with it" {
  let samples = heard(
    "bpm(240); song(section(\"a\", 1, note(\"60\").s(\"drop\").hiss()), section(\"b\", 1, note(\"60\").s(\"drop\")), part(\"1\", \"a\"), part(\"2\", \"b\"), part(\"3\", \"a\"))",
    4.0,
  )
  let is_loud = (from, to) => loudest_between(samples, from, to) > 0.005
  assert_true(is_loud(0.9, 1.0))
  assert_false(is_loud(1.9, 2.0))
  assert_true(is_loud(2.9, 3.0))
  assert_false(is_loud(3.03, 4.0))
}

///|
test "what sounds by itself fades with its section, and does not click" {
  let samples = heard(
    "sound steady(signal) { output 0 * signal + 0.3; } bpm(240); song(section(\"a\", 1, note(\"60\").s(\"drop\").steady()), section(\"b\", 1, note(\"60\").s(\"drop\").gain(0)), part(\"1\", \"a\"), part(\"2\", \"b\"))",
    2.0,
  )
  let most = samples.iter().fold(init=(0.0 : Float), (x, y) => x.max(y))
  assert_true(most > 0.05)
  let mut step : Float = 0.0
  for i in 1..<samples.length() {
    step = step.max((samples[i] - samples[i - 1]).abs())
  }
  // It fades for 5 ms, which are 40 samples.
  assert_true(step < most / 39.0)
  assert_true(samples[samples.length() - 1] == 0.0)
}

///|
test "a loop that would never end fades out after the score, one that ends is left alone" {
  let song = (effect : String) => {
    "bpm(240); song(section(\"a\", 1, note(\"60 ~ ~ ~\").s(\"drop\").\{effect}), part(\"1\", \"a\"))"
  }
  // Two sections are as long as what follows is not silent by itself.
  let growing = heard(song("echo(0.05, 1.3)"), 14.0)
  let per_second = Array::makei(13, i => {
    loudest_between(growing, i.to_double(), i.to_double() + 1.0)
  })
  assert_true(per_second[1] > 0.1)
  // 10 dB a second from a second after the end on.
  for i in 4..<9 {
    let fall = per_second[i] / per_second[i - 1]
    assert_true(fall > 0.29 && fall < 0.34)
  }
  let (player, cue) = player_of(song("echo(0.5)"))
  cue.start()
  let tail = play(player, 5.0)
  let endless = heard(
    "bpm(240); note(\"60 ~ ~ ~\").s(\"drop\").slow(16).fast(4).echo(0.5)", 4.0,
  )
  assert_true(farthest(tail[:32000].to_owned(), endless) < 0.00002)
  assert_true(player.effects_sound())
  ignore(play(player, 10.0))
  assert_false(player.effects_sound())
}

///|
test "playing again starts with nothing of the past" {
  let (player, cue) = player_of("note(\"60 ~ ~ ~\").s(\"drop\").echo(0.3, 0.9)")
  cue.start()
  let first = play(player, 1.0)
  cue.start()
  assert_true(play(player, 1.0) == first)
  let between = player.compile(@mini.compile("note(\"60\")"))
  between.start()
  ignore(play(player, 0.1))
  cue.start()
  assert_true(play(player, 1.0) == first)
  let other = player.compile(@mini.compile("note(\"60\")"))
  other.start()
  let plain = play(player, 1.0)
  assert_false(player.effects_sound())
  let (fresh, cue) = player_of("note(\"60\")")
  cue.start()
  assert_true(play(fresh, 1.0) == plain)
}

///|
test "an effect that slept wakes as if it had not" {
  // The bar is two seconds, and the echo is over long before.
  let x = "note(\"60 ~ ~ ~\").s(\"drop\").echo(0.03, 0.5)"
  let samples = heard(x, 4.0)
  let (first, second) = (samples[:16000].to_owned(), samples[16000:].to_owned())
  assert_true(farthest(first, second) < 0.00002)
}

///|
fn problem(text : String) -> String {
  try player_of(text) catch {
    @instrument.Mistake(at, message) => "position \{at}: \{message}"
    error => "\{error}"
  } noraise {
    _ => "plays"
  }
}

///|
test "why a sound cannot stand after a phrase" {
  let x = "note(\"60\").s(\"drop\")"
  let sounds_length = sounds_of_the_tests.length() + 1
  inspect(
    [
      "sound late(signal) { output signal; } \{x}.late(0.1)",
      "sound a(signal, time) { output signal.ago(time); } \{x}.a(-1)",
      "sound a(signal, envelope) { output signal * envelope; } \{x}.a()",
      "sound a(signal, pitch) { output signal * sine(pitch); } \{x}.a()",
      "sound a(signal, time) { output signal.ago(0.1 + signal); } \{x}.a(1)",
      "\{x}.echo(200)",
      "\{x}.echo(174)",
      "\{x}.delay(0.5).echo(173)",
      "\{x}.echo(173.8)",
      "\{x}.room(0.5).echo(173.8)",
      "sound a(pitch, echo = 1) { output echo * sine(pitch) * decay(1); } note(\"60\").s(\"a\").echo(0.3)",
      "sound a(signal, b, c = 2) { output c * signal * b; } \{x}.a(1).a(1, 2).a()",
      "\{x}.echo(1, 2, 3)",
      "\{x}.s(\"echo\")",
      "\{x}.ecko(0.1)",
      "\{x}.drop()",
    ]
    .map(text => {
      let why = problem(text)
      // Places are counted from the start of the text of each.
      match why {
        [.. "position ", .. rest] => {
          let end = rest.find(":").unwrap()
          let at = @string.parse_int(rest[:end]) - sounds_length
          "\{at}\{rest[end:]} | \{text[at:(at + 8).min(text.length())]}"
        }
        _ => why
      }
    })
    .join("\n"),
    content=(
      #|59: 'late' is a method of Mini, and also a sound of this text; give the sound another name | late(0.1
      #|74: in 'a': a time ago is 0 seconds or more, not -1 | -1)
      #|77: 'a' needs a value for 'envelope' | a()
      #|77: 'a' cannot follow a pattern: it has a 'pitch', and the notes before it can have several | a()
      #|42: in 'a': nothing says how long this time can get; limit it, as in min(x, 0.5) | 0.1 + si
      #|21: with 'echo', the times ago of the text add up to more than 348 seconds; those of a note count once for each of its voices, and those of a sound after a phrase twice, for two ears, with 4 seconds for a .delay before it and 0.6 for a .room | echo(200
      #|plays
      #|32: with 'echo', the times ago of the text add up to more than 348 seconds; those of a note count once for each of its voices, and those of a sound after a phrase twice, for two ears, with 4 seconds for a .delay before it and 0.6 for a .room | echo(173
      #|plays
      #|31: with 'echo', the times ago of the text add up to more than 348 seconds; those of a note count once for each of its voices, and those of a sound after a phrase twice, for two ears, with 4 seconds for a .delay before it and 0.6 for a .room | echo(173
      #|85: 'echo' is an input of 'a' and also a sound that can follow it; give one of them another name | echo(0.3
      #|87: 'a' needs a value for 'b' | a()
      #|32: 'echo' takes 2 values: time, level | 3)
      #|24: a note cannot play 'echo': it works on what stands before it, as in note("c4").echo() | echo")
      #|21: unknown method 'ecko'; did you mean '.echo'? | ecko(0.1
      #|21: unknown method 'drop'; did you mean '.degradeBy'? | drop()
    ),
  )
}

///|
test "an effect that gives no numbers harms nothing beside or behind it" {
  let x = "note(\"60 ~ ~ ~\").s(\"drop\")"
  let y = "note(\"~ ~ 72 ~\").s(\"drop\")"
  let text = "stack(\{x}.more(1000000000000000000000000000000).more(1000000000000000000000000000000).more(1000000000000000000000000000000), \{y}).echo(0.05).thru()"
  let samples = heard(text, 2.0)
  let alone = heard("\{y}.echo(0.05).thru()", 2.0)
  assert_true(samples.all(y => y.is_finite()))
  // What is no number is left out, and the other notes and their echoes are heard.
  let late = samples[8000:].to_owned()
  assert_true(loudest_between(late, 0.0, 0.5) > 0.1)
  let most = farthest(late, alone[8000:].to_owned())
  if most > 0.00002 {
    fail("\{most}")
  }
}

///|
test "a loop that faded out after the score is whole when it is played again" {
  let (player, cue) = player_of(
    "bpm(240); song(section(\"a\", 2, note(\"60 ~ ~ ~\").s(\"drop\").echo(0.05, 1.3)), part(\"1\", \"a\"))",
  )
  cue.start()
  let first = play(player, 2.0)
  ignore(play(player, 16.0))
  assert_false(player.effects_sound())
  cue.start()
  assert_true(play(player, 2.0) == first)
  // Also while it still fades.
  ignore(play(player, 3.0))
  cue.start()
  assert_true(play(player, 2.0) == first)
}

///|
test "the end of a section turns nothing down in the next one" {
  let song = (last : String) => {
    "bpm(240); song(section(\"a\", 1, note(\"60 ~ 67 ~\").s(\"drop\").echo(0.3, 0.9)), section(\"b\", 3, note(\"~\")), part(\"1\", \"a\"), part(\"2\", \"b\"), part(\"3\", \"\{last}\"))"
  }
  // What the section adds to what still rings is what it sounds like alone.
  let again = heard(song("a"), 5.0)
  let tail = heard(song("b"), 5.0)
  let alone = heard(song("b"), 1.0)
  let start = 4 * RATE
  let added = Array::makei(RATE, i => again[start + i] - tail[start + i])
  assert_true(loudest_between(alone, 0.0, 1.0) > 0.1)
  let most = farthest(added, alone)
  if most > 0.00002 {
    fail("\{most}")
  }
}

///|
test "an effect is not over while its section is silent" {
  // One short note, then more than ten seconds without any.
  let x = "note(\"60 ~ ~ ~\").s(\"drop\").slow(8)"
  let growing = heard("\{x}.echo(0.05, 1.3)", 14.0)
  let level = second => loudest_between(growing, second, second + 1.0)
  assert_true(level(3.0) > 0.1)
  assert_true(level(13.0) > 0.9 * level(3.0))
  let seldom = heard(
    "note(\"60 ~ ~ ~\").s(\"drop\").every(6, echo(0.05, 1.3))", 11.9,
  )
  assert_true(loudest_between(seldom, 11.0, 11.8) > 0.1)
  let hiss = heard("\{x}.hiss()", 14.0)
  assert_true(loudest_between(hiss, 13.0, 14.0) > 0.05)
}

///|
test "a score has at most 256 effects" {
  let of = count => {
    let phrases = Array::make(count, "note(\"60\").thru()").join(", ")
    "stack(\{phrases})"
  }
  inspect(problem(of(256)), content="plays")
  inspect(
    problem(of(257)).contains("a score can have 256 sounds after patterns"),
    content="true",
  )
}

///|
test "a sound of the text with the name of a method" {
  let x = "note(\"60\").s(\"triangle\")"
  // Half as loud as the method makes it.
  let gain = "sound gain(signal, amount) { output 0.5 * amount * signal; }"
  let own = heard("\{gain} \{x}.gain(0.5)", 1.0)
  assert_true(farthest(own, heard("\{x}.gain(0.25)", 1.0)) < 0.00002)
  let problems = [
    "\{gain} \{x}.gain(0.5)",
    "\{gain} \{x}.gain(0.5).pan(0.3)",
    "sound late(signal) { output signal; } sound a(pitch) { output sine(pitch).late() * decay(1); } note(\"60\").s(\"a\").late(1/8)",
  ].map(problem)
  inspect(
    problems.join("\n"),
    content=(
      #|plays
      #|plays
      #|position 480: 'late' is a method of Mini, and also a sound of this text; give the sound another name
    ),
  )
}
