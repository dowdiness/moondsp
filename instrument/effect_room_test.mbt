// A room or a delay before a sound after a phrase: the sound hears it. A sound that only
// adds and scales gives the same before and after a room, which the shared one shows.

///|
/// What the settings of the shared delay and the tempo must reach, neither the usual one.
let mix_of_the_tests : String = "bpm(170); delay(0.5, 0.8, 0.7, 0.2); "

///|
/// Both ears of `text`, one after the other, for four seconds, which are nearly three cycles.
fn both_ears(
  text : String,
  blocks~ : Array[Int32] = [128],
) -> Array[Float] raise {
  let ears = []
  for right in ([0.0, 1.0] : Array[Float]) {
    let (player, cue) = player_of(mix_of_the_tests + text)
    cue.start()
    ears.append(play(player, 4.0, blocks~, right~)[:4 * RATE])
  }
  ears
}

///|
/// That the two are alike, and that a listener would notice if what `without` leaves out
/// were missing.
fn assert_same_sound(a : String, b : String, without~ : String) -> Unit raise {
  let whole = both_ears(a)
  let heard = farthest(whole, both_ears(without))
  let most = farthest(whole, both_ears(b))
  if heard < 0.001 || most > heard / 1000.0 {
    fail("\{a} is not \{b}: \{most} of \{heard}")
  }
}

///|
/// Two notes, at different sides, and then nothing.
let two_notes : String = "song(section(\"a\", 2, note(\"60 67 ~ ~\").s(\"drop\").pan(\"-0.8 0.6\").slow(2)"

///|
fn once(methods : String) -> String {
  "\{two_notes}\{methods}), part(\"1\", \"a\"))"
}

///|
test "an effect hears the room and the delay before it" {
  for send in ["room(0.8)", "delay(0.6)", "room(0.8).delay(0.3)"] {
    let after = once(".more().\{send}")
    let without = once(".more()")
    assert_same_sound(once(".\{send}.more()"), after, without~)
    // What an effect sends goes to the effect that it plays into.
    assert_same_sound(once(".more().\{send}.thru()"), after, without~)
    assert_same_sound(once(".thru().\{send}.thru().more()"), after, without~)
  }
}

///|
test "an effect in a room of its own can stand in another room" {
  let x = once(".room(0.8).more()")
  assert_same_sound(
    once(".room(0.8).more().room(0.8).thru()"),
    once(".room(0.8).more().room(0.8)"),
    without=x,
  )
}

///|
test "a room before an effect is bent, and one after it is not" {
  let bent = both_ears(once(".room(0.8).bend()"))
  let after = both_ears(once(".bend().room(0.8)"))
  assert_true(farthest(bent, after) > 0.0001)
  // Without its room it is the dry sound that is bent.
  assert_true(farthest(bent, both_ears(once(".bend()"))) > 0.0001)
}

///|
test "a room before an effect follows what the score says" {
  let x = "note(\"60 67\").s(\"drop\")"
  for send in ["room(\"0.8 0\")", "every(2, room(0.8))", "delay(sine.slow(2))"] {
    assert_same_sound(
      "\{x}.\{send}.more()",
      "\{x}.gain(2).\{send}",
      without="\{x}.gain(2)",
    )
  }
}

///|
test "a delay before an effect rings out after the score, to its end" {
  let (player, cue) = player_of(
    "bpm(60); delay(1, 1, 0.5, 0); song(section(\"a\", 1/4, note(\"60\").s(\"drop\").delay(1).more()), part(\"1\", \"a\"))",
  )
  cue.start()
  let samples = play(player, 4.4)
  // Once a second, half as loud each time, from ear to ear.
  let level = second => loudest_between(samples, second, second + 0.3)
  assert_true(level(1.0) > 0.01)
  assert_true((level(2.0) / level(1.0) - 0.5).abs() < 0.01)
  assert_true((level(3.0) / level(1.0) - 0.25).abs() < 0.01)
  // It is quiet between two of them, but not over.
  assert_eq(loudest_between(samples, 3.9, 4.0), 0.0)
  assert_true(player.effects_sound())
  // -100 dB is 0.5 to the 17th.
  ignore(play(player, 20.0))
  assert_false(player.effects_sound())
}

///|
test "a room before an effect does not depend on the blocks of a host" {
  let text = once(".room(0.8).delay(0.5).bend().echo(0.1)")
  let whole = both_ears(text)
  for blocks in [[64], [1, 127, 3, 50]] {
    let most = farthest(whole, both_ears(text, blocks~))
    assert_true(most < 0.00002, msg="\{most}")
  }
}

///|
test "playing again starts with nothing in the rooms before effects" {
  let (player, cue) = player_of(
    "bpm(240); song(section(\"a\", 1, note(\"60\").s(\"drop\").room(1).delay(1).more()), part(\"1\", \"a\"))",
  )
  cue.start()
  let first = play(player, 1.2)
  cue.start()
  assert_eq(farthest(first, play(player, 1.2)), 0.0)
}

///|
test "a change of the tempo reaches the delay before an effect" {
  let (_, faster) = player_of("bpm(120); s(\"~\")")
  let heard_faster = methods => {
    let (player, cue) = player_of(
      "bpm(60); delay(0.5, 0.5, 0.5, 0); note(\"60\").s(\"drop\").slow(4)\{methods}",
    )
    cue.start()
    let samples = play(player, 0.256)
    player.set_tempo(faster.score().tempo)
    samples.append(play(player, 1.5))
    samples
  }
  let own = heard_faster(".delay(1).more()")
  assert_true(loudest_between(own, 0.25, 0.4) > 0.01)
  let most = farthest(own, heard_faster(".gain(2).delay(1)"))
  assert_true(most < 0.00002, msg="\{most}")
}

///|
test "a room before an effect sleeps when nothing is left in it" {
  let (player, cue) = player_of(
    "bpm(240); song(section(\"a\", 1, note(\"60\").s(\"drop\").room(1).more()), part(\"1\", \"a\"))",
  )
  cue.start()
  ignore(play(player, 2.0))
  assert_true(player.effects_sound())
  // It falls by 60 dB in 2.4 s.
  ignore(play(player, 4.0))
  assert_false(player.effects_sound())
}
