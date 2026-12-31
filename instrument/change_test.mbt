// What is heard when a text is changed while it plays. A note that has started is never
// changed, and one that starts later is played as the new text says. So one player that
// changes has to sound like two that never do: one with the notes of before, and one with
// those of after. A cycle is 16,000 samples, which are 125 blocks.

///|
fn cue_of(player : @player.Player, text : String) -> @player.Cue raise {
  let { score, sounds, .. } = @instrument.read(text, @presets.standard())
  player.compile(@mini.compile(score, catalog=sounds.catalog()), sounds~)
}

///|
/// Both ears in one, so that a difference in either is one of the sum.
fn play_both(
  player : @player.Player,
  seconds : Double,
  blocks~ : Array[Int32] = [128],
) -> Array[Float] {
  play(player, seconds, blocks~, right=0.7)
}

///|
fn player_for_changes() -> @player.Player raise {
  @render.player(sample_rate=RATE, block_size=128, sounds=@presets.standard())
}

///|
/// The first of `texts` from the start, and each other one from its block on.
fn heard_changing(
  texts : Array[(Int32, String)],
  blocks : Int32,
) -> Array[Float] raise {
  let player = player_for_changes()
  let samples = []
  let mut at = 0
  for i, each in texts {
    let (block, text) = each
    while at < block {
      samples.append(play_both(player, 128.0 / RATE.to_double()))
      at += 1
    }
    let cue = cue_of(player, text)
    if i == 0 {
      cue.start()
    } else {
      cue.replace()
    }
  }
  while at < blocks {
    samples.append(play_both(player, 128.0 / RATE.to_double()))
    at += 1
  }
  samples
}

///|
/// How far the first is from the sum of the others, which has to be heard.
fn off_the_sum(
  whole : Array[Float],
  parts : Array[Array[Float]],
) -> Double raise {
  let mut most = 0.0
  for part in parts {
    assert_true(part.iter().any(y => y.to_double().abs() > 0.001))
  }
  for i, y in whole {
    let sum = parts.fold(init=0.0, (sum, part) => sum + part[i].to_double())
    most = most.max((y.to_double() - sum).abs())
  }
  most
}

///|
/// `before` that becomes `after` at `block` is what is left of `before` and what is new in
/// `after`. The change has to matter: without it, or a note too early, it is something else.
fn assert_change(
  before : String,
  after : String,
  block : Int32,
  old~ : String,
  new~ : String,
) -> Unit raise {
  let parts = [heard_changing([(0, old)], 124), heard_changing([(0, new)], 124)]
  let most = off_the_sum(
    heard_changing([(0, before), (block, after)], 124),
    parts,
  )
  if most > 0.000001 {
    fail("changed at block \{block}: \{most} from\n\{before}\nto\n\{after}")
  }
  assert_true(off_the_sum(heard_changing([(0, before)], 124), parts) > 0.001)
}

///|
fn pad(wave : String, cutoff : Int32) -> String {
  "sound pad(pitch, envelope = attack(0.05).sustain(1).release(0.4).decay(0.1)) { output 0.2 * \{wave}(pitch).lpf(\{cutoff}) * envelope + 0.5 * self.ago(0.11).lpf(3000); }\n"
}

///|
test "a sound that changes is heard from its next note, whatever the last one does" {
  let (a, b) = (pad("saw", 900), pad("square", 2500))
  // It rises until block 3, is let go at 31 and is over at about 60.
  for block in [2, 20, 40, 61] {
    assert_change(
      a + "note(\"c4 ~ g4 ~\").s(\"pad\")",
      b + "note(\"c4 ~ g4 ~\").s(\"pad\")",
      block,
      old=a + "note(\"c4 ~ ~ ~\").s(\"pad\")",
      new=b + "note(\"~ ~ g4 ~\").s(\"pad\")",
    )
  }
}

///|
/// A sound with two inputs that a score can move.
fn two(inputs : String, wave~ : String = "saw") -> String {
  "sound two(pitch, \{inputs}, envelope = attack(0.01).sustain(1).release(0.3).decay(0.1)) { output level * \{wave}(pitch).lpf(open) * envelope; }\n"
}

///|
test "a note goes on reading its signals when its sound loses its inputs" {
  let plain = "sound two(pitch) { output 0.1 * sine(pitch) * decay(0.3); }\n"
  let moved = notes => {
    "note(\"\{notes}\").s(\"two\").level(sine.range(0.05, 0.3))"
  }
  for block in [20, 40] {
    assert_change(
      two("open = 500, level = 0.2") + moved("c4 ~ g4 ~"),
      plain + "note(\"~ ~ g4 ~\").s(\"two\")",
      block,
      old=two("open = 500, level = 0.2") + moved("c4 ~ ~ ~"),
      new=plain + "note(\"~ ~ g4 ~\").s(\"two\")",
    )
  }
}

///|
test "sounds can come and go, move, and get other names under a note" {
  let (a, b) = (pad("saw", 900), pad("square", 2500))
  let other = "sound low(pitch) { output 0.1 * sine(pitch) * decay(0.3); }\n"
  let named = (text : String) => text.replace(old="sound pad", new="sound mat")
  let first = "note(\"c4 ~ ~ ~\").s(\"pad\")"
  let next = "note(\"~ ~ g4 ~\").s(\"pad\")"
  let whole = "note(\"c4 ~ g4 ~\").s(\"pad\")"
  for block in [20, 40] {
    // One is written above it, and one taken away.
    assert_change(
      a + whole,
      other + b + whole,
      block,
      old=a + first,
      new=b + next,
    )
    assert_change(
      other + a + whole,
      b + whole,
      block,
      old=a + first,
      new=b + next,
    )
    // It is gone, or there for the first time.
    assert_change(
      a + whole,
      "note(\"c4 ~ g4 ~\").s(\"triangle\")",
      block,
      old=a + first,
      new="note(\"~ ~ g4 ~\").s(\"triangle\")",
    )
    assert_change(
      "note(\"c4 ~ g4 ~\").s(\"triangle\")",
      a + whole,
      block,
      old="note(\"c4 ~ ~ ~\").s(\"triangle\")",
      new=a + next,
    )
    // It has another name.
    assert_change(
      a + whole,
      named(b) + whole.replace(old="pad", new="mat"),
      block,
      old=a + first,
      new=named(b) + next.replace(old="pad", new="mat"),
    )
    // Two exchange their names.
    let both = "note(\"c4 ~ g4 ~\").s(\"pad ~ mat ~\")"
    assert_change(
      a + named(b) + both,
      b + named(a) + both,
      block,
      old=a + first,
      new=named(a) + next.replace(old="pad", new="mat"),
    )
  }
}

///|
test "a sound with the name of a built-in one takes its place from the next note" {
  let own = "sound bd(pitch = 55) { output 0.5 * saw(pitch) * decay(0.2); }\n"
  for block in [5, 40] {
    assert_change(
      "s(\"bd ~ bd ~\")",
      own + "s(\"bd ~ bd ~\")",
      block,
      old="s(\"bd ~ ~ ~\")",
      new=own + "s(\"~ ~ bd ~\")",
    )
    assert_change(
      own + "s(\"bd ~ bd ~\")",
      "s(\"bd ~ bd ~\")",
      block,
      old=own + "s(\"bd ~ ~ ~\")",
      new="s(\"~ ~ bd ~\")",
    )
  }
}

///|
test "a note goes on with the inputs and the signals that it started with" {
  let score = notes => {
    "note(\"\{notes}\").s(\"two\").open(saw.range(300, 3000).fast(3)).level(0.1)"
  }
  let a = two("open = 500, level = 0.2")
  for
    b in [
      two("level = 0.2, open = 500"),
      two("level = 0.2, open = 500", wave="square"),
      "sound low(pitch, open = 3) { output 0.1 * sine(open * pitch) * decay(0.3); }\n" +
      two("more = 1, level = 0.2, open = 500", wave="square"),
    ] {
    for block in [20, 40] {
      assert_change(
        a + score("c4 ~ g4 ~"),
        b + score("c4 ~ g4 ~").replace(old="0.1", new="0.05"),
        block,
        old=a + score("c4 ~ ~ ~"),
        new=b + score("~ ~ g4 ~").replace(old="0.1", new="0.05"),
      )
    }
  }
}

///|
test "the note on the last sample before a change is old, and the one after it new" {
  // Block 20 starts at sample 2,560. A note at 2,559.5 sounds from there too, but the old
  // text was asked for it.
  let (a, b) = (two("open = 500, level = 0.2"), two("open = 4000, level = 0.1"))
  let at = late => "note(\"c4\").s(\"two\").late(\{late})"
  let rate = RATE.to_double() * 2.0
  let changed = late => {
    heard_changing([(0, a + at(late)), (20, b + at(late))], 100)
  }
  let alone = (sound, late) => heard_changing([(0, sound + at(late))], 100)
  // One cycle earlier there was such a note too, so the first is at `late` alone.
  for each in [(2559.5, a), (2560.0, b)] {
    let (sample, sound) = each
    let late = sample / rate
    assert_eq(farthest(changed(late), alone(sound, late)), 0.0)
  }
  assert_true(farthest(alone(a, 2560.0 / rate), alone(b, 2560.0 / rate)) > 0.01)
}

///|
test "each of a hundred changes is heard, and nothing is lost" {
  let (a, b) = (two("open = 500, level = 0.2"), two("open = 4000, level = 0.1"))
  // A note every five blocks, and a change before every block.
  let steps = keep => {
    let steps = [ for i in 0..<25 => if keep(i) { "c4" } else { "~" } ]
    "note(\"\{steps.join(" ")}\").s(\"two\")"
  }
  let texts = [
    for i in 0..<124 => (i, (if i % 2 == 0 { a } else { b }) + steps(_ => true))
  ]
  let parts = [
    heard_changing([(0, a + steps(i => i % 2 == 0))], 124),
    heard_changing([(0, b + steps(i => i % 2 == 1))], 124),
  ]
  assert_true(off_the_sum(heard_changing(texts, 124), parts) < 0.000001)
}

///|
test "a duck turns down the old notes and the new ones" {
  let (a, b) = (pad("saw", 900), pad("square", 2500))
  let old = a + "note(\"c4 ~ ~ ~\").s(\"pad\").duck(1)"
  let new = b + "stack(s(\"~ bd ~ ~\"), note(\"~ g4 ~ ~\").s(\"pad\").duck(1))"
  let whole = heard_changing([(0, old), (20, new)], 124)
  let parts = [heard_changing([(0, old)], 124), heard_changing([(0, new)], 124)]
  assert_true(off_the_sum(whole, parts) > 0.01)
  // The note that was there before is not heard for a while.
  let without = heard_changing([(0, new)], 124)
  let at = 32 * 128
  assert_true(
    farthest(whole[at:at + 128].to_owned(), without[at:at + 128].to_owned()) <
    0.017,
  )
}

///|
test "a change that is refused leaves everything as it was" {
  let song = (sound, cycles) => {
    sound +
    "song(section(\"a\", \{cycles}, note(\"c4 ~ g4 ~\").s(\"pad\")), part(\"1\", \"a\"))"
  }
  let (a, b) = (pad("saw", 900), pad("square", 2500))
  let (player, untouched) = (player_for_changes(), player_for_changes())
  for each in [player, untouched] {
    cue_of(each, song(a, 1)).start()
    ignore(play_both(each, 0.4))
  }
  let longer = cue_of(player, song(b, 2))
  let is_refused = try {
    longer.replace()
    false
  } catch {
    @player.ReplaceError::RestartRequired => true
    _ => false
  }
  assert_true(is_refused)
  let rest = play_both(player, 1.6)
  assert_true(rest.iter().any(y => y != 0.0))
  assert_eq(farthest(rest, play_both(untouched, 1.6)), 0.0)
}

///|
test "the sounds of a cue are there when it plays, in whatever state it is taken" {
  let (a, b) = (pad("saw", 900), pad("square", 2500))
  let score = "note(\"c4 ~ g4 ~\").s(\"pad\")"
  let expected = heard_changing([(0, b + score)], 124)
  // Before anything was played.
  let ready = player_for_changes()
  cue_of(ready, a + score).replace()
  cue_of(ready, b + score).replace()
  ready.play()
  assert_eq(
    farthest(play_both(ready, 124.0 * 128.0 / RATE.to_double()), expected),
    0.0,
  )
  // While it is paused.
  let paused = player_for_changes()
  cue_of(paused, a + score).start()
  let samples = play_both(paused, 0.32)
  paused.pause()
  cue_of(paused, b + score).replace()
  assert_true(play_both(paused, 0.32).iter().all(y => y == 0.0))
  paused.play()
  samples.append(play_both(paused, 104.0 * 128.0 / RATE.to_double()))
  assert_eq(
    farthest(samples, heard_changing([(0, a + score), (20, b + score)], 124)),
    0.0,
  )
  // After the end, while the last note still sounds, and by a start in the middle.
  let song = sound => {
    sound +
    "song(section(\"a\", 1, note(\"c4 ~ ~ g4\").s(\"pad\")), part(\"1\", \"a\"))"
  }
  let ended = player_for_changes()
  cue_of(ended, song(a)).start()
  ignore(play_both(ended, 2.048))
  assert_true(ended.state() is Ended)
  let tail = play_both(ended, 0.128)
  let untouched = player_for_changes()
  cue_of(untouched, song(a)).start()
  ignore(play_both(untouched, 2.176))
  cue_of(ended, song(b)).replace()
  let rest = play_both(ended, 0.3)
  assert_true(tail.iter().any(y => y != 0.0) && rest.iter().any(y => y != 0.0))
  assert_eq(farthest(rest, play_both(untouched, 0.3)), 0.0)
  ended.play()
  let again = play_both(ended, 1.9)
  let fresh = player_for_changes()
  cue_of(fresh, song(b)).start()
  assert_eq(farthest(again, play_both(fresh, 1.9)), 0.0)
  cue_of(ended, a + score).start()
  assert_eq(
    farthest(play_both(ended, 0.5), heard_changing([(0, a + score)], 124)),
    0.0,
  )
}

///|
test "voices of new sounds are observed too" {
  let player = player_for_changes()
  let seen : Map[String, Int32] = Map([])
  player.observe_voices(
    Some((_, onset, _) => {
      let name = onset.sound().name()
      seen[name] = seen.get(name).unwrap_or(0) + 1
    }),
  )
  let score = name => {
    pad("saw", 900).replace(old="pad", new=name) +
    "note(\"c4*4\").s(\"\{name}\")"
  }
  cue_of(player, score("one")).start()
  ignore(play_both(player, 0.32))
  assert_eq(seen.keys().collect(), ["one"])
  cue_of(player, score("two")).replace()
  ignore(play_both(player, 0.7))
  assert_eq(seen.keys().collect(), ["one", "two"])
}

///|
test "the sounds of a cue are those of the player with more of them" {
  let player = player_for_changes()
  let host = @presets.standard()
  let { score, sounds, .. } = @instrument.read(
    pad("saw", 900) + "note(\"c4\").s(\"pad\")",
    host,
  )
  // A player made with more than the cue brings.
  let larger = @render.player(sample_rate=RATE, block_size=128, sounds~)
  let is_refused = try {
    ignore(larger.compile(@mini.compile("note(\"c4\")"), sounds=host))
    false
  } catch {
    @player.CompileError::Refused(IncompatibleCatalog) => true
    _ => false
  }
  assert_true(is_refused)
  // The score was read with the sounds, but the player is not told of them.
  let input = @mini.PlaybackInput::text(score, catalog=sounds.catalog())
  let is_refused = try {
    ignore(player.compile(input.to_song()))
    false
  } catch {
    @player.CompileError::Refused(IncompatibleCatalog) => true
    _ => false
  }
  assert_true(is_refused)
}

///|
test "sounds that only ring out cost what their notes read" {
  // Each of 5 sounds could play 12 notes that read 25 signals. A block can take that of the
  // new ones, but not that of the old ones too. Only one note of each sounds.
  let text = name => {
    let sounds = Array::makei(5, i => {
      "sound \{name}\{i}(pitch) { output 0.01 * sine(pitch) * decay(0.5); }\n"
    })
    let notes = Array::makei(5, i => {
      "note(\"c4\").s(\"\{name}\{i}\")" +
      Array::make(25, ".gain(sine)").join("")
    })
    "\{sounds.join("")}stack(\{notes.join(", ")})"
  }
  let player = player_for_changes()
  cue_of(player, text("first")).start()
  ignore(play_both(player, 0.1))
  cue_of(player, text("old")).replace()
  ignore(play_both(player, 2.0))
  cue_of(player, text("new")).replace()
}

///|
/// `before` from the start, and `after` made ready from `block` on. If `renders`, a block is
/// played each time that `replace` lets the host do something. Returns also when the change
/// was over.
fn heard_making(
  before : String,
  after : String,
  block : Int32,
  renders~ : Bool,
) -> (Array[Float], Int32) raise {
  let player = player_for_changes()
  let samples = []
  let mut at = 0
  let step = () => {
    samples.append(play_both(player, 128.0 / RATE.to_double()))
    at += 1
  }
  cue_of(player, before).start()
  while at < block {
    step()
  }
  cue_of(player, after).replace(between=if renders { step } else { () => () })
  let changed = at
  while at < 124 {
    step()
  }
  (samples, changed)
}

///|
test "the music goes on while a change is made, and takes all of it at once" {
  let echo = time => {
    "sound echo(signal, time) { output signal + 0.6 * self.ago(time).lpf(\{time}); }\n"
  }
  let two = "sound low(pitch) { output 0.1 * sine(pitch) * decay(0.3); }\n"
  let before = pad("saw", 900) +
    echo(1500) +
    "note(\"c4 e4 g4 ~\").s(\"pad\").echo(0.1)"
  let after = pad("square", 2500) +
    two +
    echo(2500) +
    "stack(note(\"c4 e4 g4 ~\").s(\"pad\").echo(0.1), note(\"c3*8\").s(\"low\"))"
  let (making, changed) = heard_making(before, after, 28, renders=true)
  // Two sounds and an effect are new. A note of `low` starts in the block that follows.
  assert_eq(changed, 31)
  let (whole, _) = heard_making(before, after, changed, renders=false)
  assert_true(making == whole)
  // A block later that note is missing.
  let (late, _) = heard_making(before, after, changed + 1, renders=false)
  assert_true(making != late)
}

///|
test "what a change finds at its end counts, not what was there when it began" {
  let player = player_for_changes()
  let once = "song(section(\"a\", 1, note(\"c4\").s(\"ping\")), part(\"1\", \"a\"))"
  cue_of(player, once).start()
  ignore(play_both(player, 0.9))
  assert_true(player.state() is Playing)
  // The song comes to its end meanwhile, and does not begin to play again.
  cue_of(player, pad("saw", 900) + "note(\"c4\").s(\"pad\")").replace(between=() => {
    ignore(play_both(player, 2.0))
  })
  assert_true(player.state() is Ended)
}

///|
test "a change is given up if another score is taken while it is made" {
  let player = player_for_changes()
  let plain = "note(\"c4 e4\").s(\"ping\")"
  let changed = pad("saw", 900) + "note(\"c4 e4\").s(\"pad\")"
  let other = cue_of(player, plain)
  other.start()
  let take_other = () => {
    other.start() catch {
      _ => abort("it has started before")
    }
  }
  let cue = cue_of(player, changed)
  let replaced = try cue.replace(between=take_other) catch {
    error => error is PlaybackChanged
  } noraise {
    _ => false
  }
  assert_true(replaced)
  let started = try cue.start(between=take_other) catch {
    error => error is PlaybackChanged
  } noraise {
    _ => false
  }
  assert_true(started)
  let expected = player_for_changes()
  cue_of(expected, plain).start()
  assert_true(play_both(player, 1.0) == play_both(expected, 1.0))
}

///|
test "a pause or another tempo while a start is made is not undone" {
  let changes : Array[(@player.Player) -> Unit raise] = [
    player => player.pause(),
    player => {
      player.set_tempo(cue_of(player, "bpm(180); silence()").score().tempo)
    },
  ]
  for change in changes {
    let player = player_for_changes()
    cue_of(player, "note(\"c4 e4\").s(\"ping\")").start()
    ignore(play_both(player, 0.1))
    let cue = cue_of(player, pad("saw", 900) + "note(\"c4\").s(\"pad\")")
    let started = try
      cue.start(between=() => change(player) catch { _ => abort("it plays") })
    catch {
      error => error is PlaybackChanged
    } noraise {
      _ => false
    }
    assert_true(started)
    assert_true(player.state() is Paused || player.bpm() == 180.0)
  }
}
