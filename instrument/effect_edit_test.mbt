// What becomes of the sounds after a phrase when the text is changed while they play. One
// that nobody touched goes on, which is compared with a text that needs no change. All
// others ring out as the old text says, which is compared with the sum of two texts that
// never change.

///|
let effects_that_change : String =
  #|sound drop(pitch, envelope = decay(0.15)) { output 0.5 * sine(pitch) * envelope; }
  #|sound held(pitch, envelope = attack(0.01).sustain(1).release(0.05).decay(0.1)) { output 0.5 * sine(pitch) * envelope; }
  #|sound echo(signal, time, level = 0.6) { output signal + level * self.ago(time).lpf(1500); }
  #|sound bend(signal) { output signal * signal; }
  #|sound more(signal, amount = 2) { output amount * signal; }
  #|sound hiss(signal) { output signal + 0.2 * noise(); }

///|
/// A text that is written while it plays.
priv struct Performance {
  player : @player.Player
  draft : @mini.Draft
  mut sounds : @sound_bank.Sounds
  samples : Array[Float]
}

///|
fn Performance::Performance(
  score : String,
  sounds~ : String = effects_that_change,
) -> Performance raise {
  let { sounds, .. } = @instrument.read(sounds, @presets.standard())
  {
    player: player_for_changes(),
    draft: @mini.Draft(score, catalog=sounds.catalog()),
    sounds,
    samples: [],
  }
}

///|
/// Change the text to `score` by one edit of all that is different.
fn Performance::write(self : Performance, score : String) -> Unit raise {
  let state = self.draft.state()
  let old = state.text()
  let shorter = old.length().min(score.length())
  let mut from = 0
  while from < shorter && old[from] == score[from] {
    from += 1
  }
  let mut same = 0
  while same < shorter - from &&
        old[old.length() - 1 - same] == score[score.length() - 1 - same] {
    same += 1
  }
  let edit = @mini.TextEdit(
    from~,
    to=old.length() - same,
    inserted=score[from:score.length() - same].to_owned(),
  )
  guard self.draft.edit(
      @mini.EditTransaction(base=state.version(), edits=[edit]),
    )
    is Ok(_) else {
    fail("refused: \{score}")
  }
}

///|
fn Performance::cue(self : Performance) -> @player.Cue raise {
  guard self.draft.prepare_playback() is Ok(input) else {
    fail("not a score: \{self.draft.state().text()}")
  }
  self.player.compile(input.to_song(), sounds=self.sounds)
}

///|
/// Play up to block `block`, counted from the start.
fn Performance::until(self : Performance, block : Int32) -> Unit {
  let left = block * 128 - self.samples.length()
  self.samples.append(
    play_both(self.player, left.to_double() / RATE.to_double()),
  )
}

///|
/// The first text from the start, and each other one from its block on.
fn heard_writing(
  texts : Array[(Int32, String)],
  blocks : Int32,
) -> Array[Float] raise {
  let performance = Performance(texts[0].1)
  performance.cue().start()
  for each in texts[1:] {
    let (block, text) = each
    performance.until(block)
    performance.write(text)
    performance.cue().replace()
  }
  performance.until(blocks)
  performance.samples
}

///|
fn heard_whole(text : String, blocks : Int32) -> Array[Float] raise {
  heard_writing([(0, text)], blocks)
}

///|
/// How far apart two are from block `from` on.
fn apart_from(a : Array[Float], b : Array[Float], from : Int32) -> Double {
  farthest(a[from * 128:].to_owned(), b[from * 128:].to_owned())
}

///|
/// `before` that becomes `after` at block 40 rings out as `old`, beside `new`.
fn assert_rings_out(
  before : String,
  after : String,
  old~ : String,
  new~ : String,
) -> Unit raise {
  let parts = [heard_whole(old, 248), heard_whole(new, 248)]
  let most = off_the_sum(heard_writing([(0, before), (40, after)], 248), parts)
  if most > 0.000001 {
    fail("\{most} from\n\{before}\nto\n\{after}")
  }
  // That can be heard to be wrong: the old part matters after the change.
  assert_true(parts[0][40 * 128:].iter().any(y => y.to_double().abs() > 0.001))
}

///|
/// `before` that becomes `after` at block 40 sounds as `whole`, which never changes.
fn assert_goes_on(
  before : String,
  after : String,
  whole~ : String,
) -> Unit raise {
  let changed = heard_writing([(0, before), (40, after)], 248)
  let expected = heard_whole(whole, 248)
  let most = farthest(changed, expected)
  if most > 0.000001 {
    fail("\{most} from\n\{before}\nto\n\{after}")
  }
  assert_true(expected[40 * 128:].iter().any(y => y.to_double().abs() > 0.001))
}

///|
/// Notes in the four quarters of a cycle, which are 31 blocks each. 40 is in the second.
fn drops(notes : String) -> String {
  "note(\"\{notes}\").s(\"drop\")"
}

///|
/// The same for two cycles, with eight quarters.
fn drops_of_two(notes : String) -> String {
  "note(\"\{notes}\").slow(2).s(\"drop\")"
}

///|
test "an effect that nobody touched goes on" {
  let (first, next, both) = (
    drops("c4 ~ ~ ~"),
    drops("~ ~ g4 ~"),
    drops_of_two("c4 ~ g4 ~ ~ ~ g4 ~"),
  )
  let once = drops_of_two("c4 ~ ~ ~ ~ ~ ~ ~")
  // `bend` hears the old echoes and the new notes together, so one effect is not two.
  let long = ".echo(0.5, 0.9)"
  let bent = "\{long}.bend()"
  assert_goes_on(first + bent, next + bent, whole=both + bent)
  let two = [heard_whole(once + bent, 248), heard_whole(next + bent, 248)]
  assert_true(off_the_sum(heard_whole(both + bent, 248), two) > 0.01)
  // With another one before it, and one that is taken away.
  assert_goes_on(
    first + bent,
    next + ".more(2)" + bent,
    whole="stack(\{once}, \{next}.more(2))\{bent}",
  )
  assert_goes_on(
    "stack(\{first}.more(2), \{next})\{bent}",
    next + bent,
    whole="stack(\{once}.more(2), \{next})\{bent}",
  )
  // The one that is taken away still rings, into the one that goes on.
  let inner = ".echo(0.3, 0.9)"
  assert_goes_on(
    "stack(\{first}\{inner}, \{next})\{bent}",
    next + bent,
    whole="stack(\{once}\{inner}, \{next})\{bent}",
  )
  // At another level, with what is on its way. The step is over after two blocks.
  let changed = heard_writing(
    [(0, first + long), (40, first + long + ".gain(0.5)")],
    248,
  )
  let half = heard_whole(first + long, 248).map(y => y * 0.5)
  assert_true(apart_from(changed, half, 44) < 0.000001)
  assert_true(apart_from(changed, half, 30) > 0.001)
}

///|
test "others around it do not touch it" {
  let bent = ".echo(0.5, 0.9).bend()"
  let mine = drops("c4 ~ g4 ~") + bent
  let other = drops("e5 ~ ~ e4") + ".echo(0.3).bend()"
  // The other one is there from block 40 on, so its first note is the last of the cycle.
  let late = drops_of_two("~ ~ ~ e4 e5 ~ ~ e4") + ".echo(0.3).bend()"
  for
    pair in [
      ("$: \{mine}", "$: \{other}\n$: \{mine}"),
      ("$: \{mine}", "$: \{mine}\n$: \{other}"),
    ] {
    assert_goes_on(pair.0, pair.1, whole="$: \{mine}\n$: \{late}")
  }
  // Of two that are alike the one goes that is taken away.
  let (a, b) = (drops("c4 ~ g4 ~"), drops("e5 ~ ~ ~"))
  assert_goes_on(
    "$: \{a}\{bent}\n$: \{b}\{bent}",
    "$: \{a}\{bent}",
    whole="$: \{a}\{bent}\n$: \{drops_of_two("e5 ~ ~ ~ ~ ~ ~ ~")}\{bent}",
  )
}

///|
test "a fade goes on when an effect comes after its notes or goes" {
  // Nothing sounds yet at the change, so all is as if the text had been so from the start.
  let fading = drops("~ ~ g4 ~") + ".fadeIn(4)"
  for around in ["", ".jux(transpose(7))", ".every(2, transpose(7))"] {
    let without = fading + around
    let with_effect = "\{fading}.more(1)\{around}"
    assert_goes_on(without, with_effect, whole=with_effect)
    assert_goes_on(with_effect, without, whole=without)
  }
}

///|
test "a change that changes nothing is not heard" {
  let x = drops("c4 ~ g4 ~")
  for
    text in [
      "\{x}.echo(0.5, 0.9).bend()",
      "\{x}.echo(0.7, 0.9).jux(transpose(7))",
      "\{x}.echo(0.7, 0.9).jux(transpose(7).lpf(900))",
      "\{x}.every(2, echo(0.7, 0.9))",
      "let p = \{x}.echo(0.5, 0.9).bend(); stack(p, p.fast(2))",
      "\{x}.echo(\"0.7 0.3\", 0.9).gain(\"1 0 0.5 1\").lpf(sine.range(300, 3000))",
      "\{x}.hiss()",
      "bpm(240); song(section(\"a\", 1, \{x}.echo(0.7, 0.9)), section(\"b\", 1, \{x}.hiss()), part(\"1\", \"a\"), part(\"2\", \"b\"), part(\"3\", \"a\"))",
    ] {
    let expected = heard_whole(text, 248)
    let changed = heard_writing(
      [
        for block in [0, 1, 40, 41, 100, 130] => {
          (block, text + " ".repeat(block))
        }
      ],
      248,
    )
    assert_true(expected.iter().any(y => y.to_double().abs() > 0.001))
    if farthest(changed, expected) != 0.0 {
      fail("\{farthest(changed, expected)}: \{text}")
    }
  }
}

///|
test "an effect that is touched, or gone, rings out as it was" {
  let (first, next, both) = (
    drops_of_two("c4 ~ ~ ~ ~ ~ ~ ~"),
    drops_of_two("~ ~ g4 ~ c4 ~ g4 ~"),
    drops("c4 ~ g4 ~"),
  )
  for
    pair in [
      (".echo(0.7, 0.9)", ".echo(0.3)"),
      // It goes on reading its old score: the values in its brackets, and its levels.
      (".echo(\"0.3 0.7 0.5 0.2\", 0.9)", ".echo(\"0.3 0.7 0.5 0.1\", 0.9)"),
      (".echo(0.7, 0.9).gain(\"1 0 0.5 1\")", ".echo(0.2)"),
      (".echo(0.7, 0.9).lpf(sine.range(300, 3000))", ".gain(\"0.3 0.7\")"),
      // What follows would change the sound of what is on its way.
      (".echo(0.7, 0.9)", ".echo(0.7, 0.9).more(2)"),
      (".echo(0.7, 0.9)", ".echo(0.7, 0.9).lpf(800)"),
      (".echo(0.7, 0.9).more(2)", ".echo(0.7, 0.9)"),
      // The second one is silent between two echoes when it is changed.
      (".echo(0.9).more(2)", ".echo(0.9).more(3)"),
      (".every(1, echo(0.7, 0.9))", ".every(1, echo(0.7, 0.8))"),
      ("", ".echo(0.3)"),
      (".echo(0.7, 0.9)", ""),
    ] {
    let (old, new) = pair
    // Without an effect nothing of the first note is left.
    guard !old.is_empty() else {
      let changed = heard_writing([(0, both), (40, both + new)], 248)
      let expected = [heard_whole(first, 248), heard_whole(next + new, 248)]
      assert_true(off_the_sum(changed, expected) < 0.000001)
      continue
    }
    assert_rings_out(both + old, both + new, old=first + old, new=next + new)
  }
}

///|
test "a text without a history has other effects, even if it is the same" {
  let x = drops("c4 ~ g4 ~") + ".echo(0.5, 0.9).bend()"
  let { sounds, .. } = @instrument.read(
    effects_that_change,
    @presets.standard(),
  )
  let player = player_for_changes()
  let input = () => @mini.PlaybackInput::text(x, catalog=sounds.catalog())
  player.compile(input().to_song(), sounds~).start()
  let samples = play_both(player, 40.0 * 128.0 / RATE.to_double())
  player.compile(input().to_song(), sounds~).replace()
  samples.append(play_both(player, 208.0 * 128.0 / RATE.to_double()))
  let slow = notes => drops_of_two(notes) + ".echo(0.5, 0.9).bend()"
  let parts = [
    heard_whole(slow("c4 ~ ~ ~ ~ ~ ~ ~"), 248),
    heard_whole(slow("~ ~ g4 ~ c4 ~ g4 ~"), 248),
  ]
  assert_true(off_the_sum(samples, parts) < 0.000001)
}

///|
test "a changed sound behind an effect makes it another one" {
  let x = drops("c4 ~ g4 ~") + ".echo(0.7)"
  let performance = Performance(x)
  performance.cue().start()
  performance.until(40)
  let louder = effects_that_change.replace(old="level = 0.6", new="level = 0.8")
  performance.sounds = @instrument.read(louder, @presets.standard()).sounds
  performance.cue().replace()
  performance.until(248)
  let slow = (notes, end) => drops_of_two(notes) + end
  let parts = [
    heard_whole(slow("c4 ~ ~ ~ ~ ~ ~ ~", ".echo(0.7)"), 248),
    heard_whole(slow("~ ~ g4 ~ c4 ~ g4 ~", ".echo(0.7, 0.8)"), 248),
  ]
  assert_true(off_the_sum(performance.samples, parts) < 0.000001)
}

///|
test "what sounds by itself goes on under the last old note and then stops" {
  // The note is held until block 62, and over before 66.
  let long = "note(\"c4 ~\").s(\"held\")"
  let changed = heard_writing(
    [(0, long + ".hiss()"), (40, "note(\"c4 ~\").s(\"held\").gain(0)")],
    124,
  )
  let untouched = heard_whole(long + ".hiss()", 124)
  assert_eq(
    farthest(changed[:62 * 128].to_owned(), untouched[:62 * 128].to_owned()),
    0.0,
  )
  assert_true(changed[70 * 128:].iter().all(y => y == 0.0))
  assert_true(untouched[70 * 128:].iter().any(y => y != 0.0))
  // Without a note it stops at once.
  let changed = heard_writing(
    [(0, drops("c4 ~") + ".hiss()"), (40, drops("c4 ~"))],
    124,
  )
  assert_true(changed[39 * 128:40 * 128].iter().any(y => y != 0.0))
  assert_true(changed[42 * 128:].iter().all(y => y == 0.0))
}

///|
test "a new effect has its level from its first sample" {
  // The host asks for a quarter of a block, so the change is not where levels are read.
  let performance = Performance(drops("c4 ~"))
  performance.cue().start()
  let quarter = 32.0 / RATE.to_double()
  ignore(play_both(performance.player, quarter, blocks=[32]))
  let at = 33.0 / (RATE.to_double() * 2.0)
  performance.write("note(\"c5\").s(\"held\").late(\{at}).more(2).gain(0)")
  performance.cue().replace()
  let changed = play_both(performance.player, 0.1, blocks=[32])
  let plain = Performance(drops("c4 ~"))
  plain.cue().start()
  ignore(play_both(plain.player, quarter, blocks=[32]))
  assert_true(
    farthest(changed, play_both(plain.player, 0.1, blocks=[32])) < 0.000001,
  )
}

///|
test "the note on the last sample before a change goes into the old effect" {
  let at = late => "note(\"c4\").s(\"held\").late(\{late})"
  let rate = RATE.to_double() * 2.0
  let (old, new) = (".more(1)", ".more(2)")
  for each in [(2559.5, old), (2560.0, new)] {
    let (sample, effect) = each
    let late = sample / rate
    assert_eq(
      farthest(
        heard_writing([(0, at(late) + old), (20, at(late) + new)], 100),
        heard_whole(at(late) + effect, 100),
      ),
      0.0,
    )
  }
}

///|
test "effects in whatever state a cue is taken" {
  let (a, b) = (
    drops("c4 ~ g4 ~") + ".echo(0.7, 0.9)",
    drops("e4 ~ e5 ~") + ".echo(0.3)",
  )
  let fresh = heard_whole(b, 124)
  // Before anything was played.
  let ready = Performance(a)
  ready.cue().replace()
  ready.write(b)
  ready.cue().replace()
  ready.player.play()
  ready.until(124)
  assert_eq(farthest(ready.samples, fresh), 0.0)
  // While it is paused.
  let paused = Performance(a)
  paused.cue().start()
  paused.until(40)
  paused.player.pause()
  paused.write(b)
  paused.cue().replace()
  assert_true(play_both(paused.player, 0.32).iter().all(y => y == 0.0))
  paused.player.play()
  paused.until(248)
  assert_eq(
    farthest(paused.samples, heard_writing([(0, a), (40, b)], 248)),
    0.0,
  )
  // Started again while the old one rings out, and once more by the player.
  paused.cue().start()
  assert_eq(farthest(play_both(paused.player, 1.984), fresh), 0.0)
  // After the end, where the echo still sounds.
  let song = x => "song(section(\"a\", 1, \{x}), part(\"1\", \"a\"))"
  let ended = Performance(song(a))
  ended.cue().start()
  ended.until(130)
  assert_true(ended.player.state() is Ended)
  ended.write(song(b))
  ended.cue().replace()
  ended.until(248)
  let untouched = heard_whole(song(a), 248)
  assert_true(untouched[130 * 128:].iter().any(y => y.to_double().abs() > 0.01))
  assert_eq(farthest(ended.samples, untouched), 0.0)
  ended.player.play()
  assert_eq(farthest(play_both(ended.player, 1.984), fresh), 0.0)
}

///|
test "an effect goes on when a room is written before it, and hears that" {
  let x = drops("c4 ~ g4 ~")
  let y = drops("c4 ~ g4 ~") + ".room(0.9).delay(0.4)"
  let changed = heard_writing(
    [(0, "\{x}.echo(0.7, 0.9)"), (40, "\{y}.echo(0.7, 0.9)")],
    400,
  )
  let before = heard_whole("\{x}.echo(0.7, 0.9)", 400)
  let after = heard_whole("\{y}.echo(0.7, 0.9)", 400)
  // The note at the start was in no room, and its echoes go on without one.
  assert_true(apart_from(changed, before, 0) > 0.001)
  assert_true(apart_from(changed, after, 0) > 0.001)
  let first = "\{drops("c4 ~ ~ ~")}.slow(8)"
  let echoes = heard_whole("\{first}.echo(0.7, 0.9)", 400)
  let in_room = heard_whole("\{first}.room(0.9).delay(0.4).echo(0.7, 0.9)", 400)
  let mut most = 0.0
  for i, y in changed {
    let expected = after[i] - in_room[i] + echoes[i]
    most = most.max((y - expected).to_double().abs())
  }
  assert_true(most < 0.000005, msg="\{most}")
  // It rings on when the room is taken away.
  let taken = heard_writing(
    [(0, "\{y}.echo(0.7, 0.9)"), (40, "\{x}.echo(0.7, 0.9)")],
    400,
  )
  assert_true(
    farthest(taken[:60 * 128].to_owned(), after[:60 * 128].to_owned()) <
    0.000005,
  )
}

///|
test "the tempo and the delay of a new text reach the delay before an effect" {
  let score = (settings, methods) => {
    "\{settings}; note(\"c4 ~ ~ ~\").s(\"drop\").slow(8)\{methods}"
  }
  let changing = (first : String, second : (String, String)) => {
    heard_writing(
      [
        (0, score("bpm(120); delay(1, 1, 0.8, 0)", first)),
        (40, score(second.0, second.1)),
      ],
      400,
    )
  }
  let same = (a : Array[Float], b : Array[Float]) => {
    assert_true(a[60 * 128:].iter().any(y => y.to_double().abs() > 0.001))
    let most = farthest(a, b)
    assert_true(most < 0.00002, msg="\{most}")
  }
  // One that goes on, beside the delay that all share.
  for
    settings in [
      "bpm(90); delay(1, 1, 0.8, 0)", "bpm(120); delay(0.5, 0.7, 0.4, 0)",
    ] {
    same(
      changing(".delay(1).more()", (settings, ".delay(1).more()")),
      changing(".gain(2).delay(1)", (settings, ".gain(2).delay(1)")),
    )
  }
  // One that rings out, as nothing plays into it any more, hears of the tempo too.
  let settings = "bpm(90); delay(1, 1, 0.8, 0)"
  same(
    changing(".delay(1).more()", (settings, "")),
    changing(".gain(2).delay(1)", (settings, "")),
  )
}

///|
test "a change of effects that is refused leaves them as they were" {
  let song = (x, cycles) => {
    "song(section(\"a\", \{cycles}, \{x}), part(\"1\", \"a\"))"
  }
  let x = drops("c4 ~ g4 ~") + ".echo(0.7, 0.9)"
  let performance = Performance(song(x, 2))
  performance.cue().start()
  performance.until(40)
  performance.write(song(x + ".more(2)", 1))
  let is_refused = try {
    performance.cue().replace()
    false
  } catch {
    @player.ReplaceError::RestartRequired => true
    _ => false
  }
  assert_true(is_refused)
  performance.until(248)
  assert_eq(farthest(performance.samples, heard_whole(song(x, 2), 248)), 0.0)
}

///|
test "each of many effects rings out, and the oldest gives way" {
  // A note in every block, and another echo in every block, a hundred times. Only the first
  // one is heard.
  let x = "note(\"c4*125\").s(\"drop\")"
  let text = i => {
    "\{x}.echo(0.7, 0.\{900 + i}).gain(\{if i == 0 { 1 } else { 0 }})"
  }
  let changed = heard_writing(
    [
      for i in 0..<100 => (if i == 0 { 0 } else { 20 + i }, text(i))
    ],
    248,
  )
  let alone = heard_writing([(0, text(0)), (21, text(1))], 248)
  // It goes when 64 others have come after it, at block 85, in 50 ms.
  assert_eq(
    farthest(changed[:85 * 128].to_owned(), alone[:85 * 128].to_owned()),
    0.0,
  )
  assert_true(alone[90 * 128:].iter().any(y => y.to_double().abs() > 0.001))
  assert_true(changed[90 * 128:].iter().all(y => y == 0.0))
}

///|
test "effects that remember more than 348 seconds together do not all ring out" {
  // Each hears a note in its block, and remembers 86 seconds for each ear. Only the first
  // is heard.
  let sounds = effects_that_change +
    "\nsound far(signal, level) { output signal + level * self.ago(0.7) + signal.ago(85); }"
  let text = i => {
    "note(\"c4*125\").s(\"drop\").far(0.9\{i}).gain(\{if i == 0 { 1 } else { 0 }})"
  }
  let heard_after = changes => {
    let performance = Performance(text(0), sounds~)
    performance.cue().start()
    for i in 1..<=changes {
      performance.until(20 + i)
      performance.write(text(i))
      performance.cue().replace()
    }
    performance.until(200)
    performance.samples[60 * 128:].iter().any(y => y.to_double().abs() > 0.001)
  }
  assert_true(heard_after(2))
  assert_false(heard_after(3))
}

///|
test "an effect goes on through a text with a mistake" {
  let x = drops("c4 ~ g4 ~")
  let whole = heard_whole(x + ".echo(0.7, 0.9)", 248)
  let performance = Performance(x + ".echo(0.7, 0.9)")
  performance.cue().start()
  performance.until(40)
  performance.write(x + ".mo.echo(0.7, 0.9)")
  assert_true(performance.draft.prepare_playback() is Err(_))
  performance.until(60)
  performance.write(x + ".more(1).echo(0.7, 0.9)")
  performance.cue().replace()
  performance.until(248)
  assert_eq(farthest(performance.samples, whole), 0.0)
}

///|
test "what rings out counts among the reads of a block, and a refusal changes nothing" {
  // 32 effects, and what is said to each is read in each block. One text of them fits.
  let names = Array::makei(5, i => "let p\{i + 1} = stack(p\{i}, p\{i}); ").join(
    "",
  )
  let steps = Array::makei(16, i => "0.\{100 + i}").join(" ")
  let after = ".gain(\"\{steps}\")".repeat(12)
  let text = time => {
    "let p0 = note(\"c4\").s(\"held\").more(\{time})\{after}; \{names}p5"
  }
  let performance = Performance(text("1"))
  performance.cue().start()
  performance.until(20)
  // One that goes on is not counted twice.
  performance.write(text("1") + " ")
  performance.cue().replace()
  performance.until(40)
  let untouched = heard_whole(text("1"), 248)
  performance.write(text("2"))
  let cue = performance.cue()
  let result = try {
    cue.replace()
    "taken"
  } catch {
    error => "\{error}"
  }
  inspect(
    result,
    content="live voices and new score exceed the control evaluation budget",
  )
  performance.until(248)
  assert_eq(farthest(performance.samples, untouched), 0.0)
}

///|
/// The cue of `performance` as it reaches a player elsewhere.
fn Performance::sent(
  self : Performance,
  compiler : @player.Player,
) -> @player.Cue raise {
  guard self.draft.prepare_playback() is Ok(input) else {
    fail("not a score: \{self.draft.state().text()}")
  }
  let words = compiler.compile(input.to_song(), sounds=self.sounds).words()
  self.player.cue_from_words(words, sounds=self.sounds)
}

///|
test "a score that was compiled elsewhere plays as one compiled here" {
  let x = "note(\"c5 ~ e5 ~\").s(\"drop\")"
  let texts = [
    // Notes of two sounds, signals, numbers from patterns, a chance.
    [
      "stack(note(\"c4 [e4 g4]*2\").s(\"held\").gain(\"0.3 0.6\").pan(sine.slow(2)), note(\"c2*4\").s(\"bd\"), note(\"g5*8\").s(\"drop\").degradeBy(0.4))",
      "stack(note(\"c4 [e4 g4]*2\").s(\"held\").gain(\"0.6 0.3\").pan(sine.slow(2)), note(\"c2*4\").s(\"bd\"), note(\"g5*8\").s(\"drop\").degradeBy(0.2))",
    ],
    // The tempo, the sends and the master.
    [
      "bpm(140); delay(0.5, 0.75, 0.4, 0.3); master(0.4, 0.6); \{x}.room(0.3).delay(0.4)",
      "bpm(90); delay(0.25, 0.75, 0.6, 0.3); master(0.8, 0.2); \{x}.room(0.5).delay(0.4)",
    ],
    // Effects with values that change, in each ear and at times.
    [
      "\{x}.echo(\"0.3 0.2\", sine.range(0.3, 0.7)).lpf(\"900 4000\").jux(more(1.5))",
      "\{x}.fast(2).echo(\"0.3 0.2\", sine.range(0.3, 0.7)).lpf(\"900 2000\").jux(more(1.5))",
    ],
    // A room and a delay before one.
    [
      "bpm(140); delay(0.5, 0.75, 0.4, 0.3); \{x}.room(0.6).more(3).delay(0.5).bend()",
      "bpm(90); delay(0.25, 0.75, 0.6, 0.3); \{x}.room(0.9).more(3).delay(0.5).bend()",
    ],
    // A value that is left out at times.
    ["\{x}.echo(0.3, \"0.2 ~\")", "\{x}.echo(0.3, \"~ 0.2\")"],
    // One that is there only in some cycles, which can be reached in two ways.
    [
      "\{x}.every(2, echo(0.11)).gain(0.5)",
      "\{x}.every(2, echo(0.12)).gain(\"0.5 0.7\")",
    ],
    // Sections, one with an effect.
    [
      "bpm(240); song(section(\"a\", 1, \{x}), section(\"b\", 1, \{x}.hiss().echo(0.3)), part(\"1\", \"a\"), part(\"2\", \"b\"), part(\"3\", \"a\"))",
      "bpm(240); song(section(\"a\", 1, \{x}), section(\"b\", 1, \{x}.hiss().echo(0.2)), part(\"1\", \"a\"), part(\"2\", \"b\"), part(\"3\", \"a\"))",
    ],
    [
      "bpm(240); song(section(\"a\", 1, \{x}), part(\"1\", \"a\")).repeat()",
      "bpm(240); song(section(\"a\", 1, \{x}.hiss()), part(\"1\", \"a\")).repeat()",
    ],
  ]
  for each in texts {
    let compiler = player_for_changes()
    let played = is_sent => {
      let performance = Performance(each[0])
      let cue = () => {
        if is_sent {
          performance.sent(compiler)
        } else {
          performance.cue()
        }
      }
      cue().start()
      performance.until(100)
      performance.write(each[1])
      cue().replace()
      performance.until(400)
      let { player, samples, .. } = performance
      (samples, player.state(), player.score_kind(), player.tempo())
    }
    let (here, there) = (played(false), played(true))
    assert_true(here.0.iter().any(y => y.to_double().abs() > 0.001))
    assert_true(here.0 == there.0)
    assert_true((here.1, here.2, here.3) == (there.1, there.2, there.3))
  }
}

///|
test "a score that was compiled elsewhere names its samples" {
  let compiler = player_for_changes()
  let cue = cue_of(compiler, "stack(s(\"mbira_b4\"), s(\"bd piano_c4\"))")
  let names = (cue : @player.Cue) => {
    cue.samples().map(sample => sample.sound.name())
  }
  let sent = player_for_changes().cue_from_words(cue.words())
  assert_eq(names(cue).length(), 2)
  assert_eq(names(sent), names(cue))
}
