///|
fn length_line(rendering : Rendering) -> String {
  rendering.to_lines()[0]
}

///|
test "the report says how the score repeats, and how much of it was played" {
  let once = "Played once, it lasts "
  let excerpt = "Only its first 8 cycles were played, which last "
  for
    row in [
      (
        "song(bpm(480), section(\"a\", 3/2, s(\"hh\")), part(\"p\", \"a\"))", "A song of 3/2 cycles at 480 bpm.",
        once,
      ),
      (
        "song(bpm(480), section(\"a\", 2, s(\"hh\")), part(\"p\", \"a\")).repeat()",
        "A song at 480 bpm that repeats every 2 cycles.", once,
      ),
      (
        "bpm(480); s(\"hh\")", "A pattern at 480 bpm that repeats every cycle.",
        once,
      ),
      (
        "bpm(480); s(\"hh\").every(2, rev())", "A pattern at 480 bpm that repeats every 2 cycles.",
        once,
      ),
      (
        "bpm(480); s(\"hh\").fadeIn(4)", "A pattern at 480 bpm that repeats every cycle after 4 cycles of one-shot changes.",
        once,
      ),
      (
        "bpm(480); s(\"hh*2\").degradeBy(0.5)", "A pattern at 480 bpm with no repeat found.",
        excerpt,
      ),
      (
        "bpm(480); s(\"hh\").every(1000, rev())", "A pattern at 480 bpm that repeats every 1000 cycles.",
        excerpt,
      ),
      (
        "bpm(480); s(\"hh\").fadeIn(1000)", "A pattern at 480 bpm that repeats every cycle after 1000 cycles of one-shot changes.",
        excerpt,
      ),
    ] {
    let (text, score, played) = row
    let job = Job(loaded(text))
    assert_eq(job.to_lines()[0], score)
    let rendering = job.play()
    let said = length_line(rendering)
    assert_true(said.has_prefix(played), msg=said)
    assert_false(rendering.cut_ringing)
  }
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
  assert_true(
    length_line(endless).contains(" of ringing that was still not over."),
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
    let r = rendered("bpm(480); let a = \{first}; let b = \{second}; a + b")
    (r.spec.extent, silent_warnings(r).length())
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
  )
  assert_true(r.tail_frames > 0)
  for layer in r.layers {
    assert_eq(layer.level.unwrap().frames, r.stats.level.frames)
    assert_true(layer.level.unwrap().rms <= layer.level.unwrap().peak)
  }
}

///|
/// The largest difference between the samples of a loop and of the pass after
/// it, in dB below the loop's peak.
fn seam(text : String) -> (Rendering, Loop, Double) raise {
  let job = Job(loaded(text))
  let rendering = job.play()
  let loop_ = job.looping().play(rendering)
  let span = job.spec.repeating().unwrap().loop_span(ring=rendering.tail_frames)
  let samples = loop_.sound.samples
  assert_eq(loop_.sound.frames(), span.end - span.start)
  // What a player would hear next, had it played on.
  let next = job.stretch(span.end, span.end + loop_.sound.frames())
  let worst = for i, sample in samples; worst = 0.0 {
    continue worst.max((sample - next[i]).to_double().abs())
  } nobreak {
    worst
  }
  (rendering, loop_, 20.0 * @math.log10(worst.max(1.0e-12) / loop_.sound.peak))
}

///|
/// The samples of a performance from one frame to another.
fn Job::stretch(self : Job, from : Int32, to : Int32) -> Array[Float] raise {
  let player = self.accepted.player
  ignore(self.start_cue(0L))
  let samples = []
  for at = 0; at < to; {
    let size = (to - at).min(BLOCK)
    assert_true(player.process(up_to=size) is None)
    let block = player.output()
    for i in 0..<size {
      if at + i >= from {
        samples.push(block.left[i])
        samples.push(block.right[i])
      }
    }
    continue at + size
  }
  samples
}

///|
test "a loop is a pass like the one after it" {
  // At these tempi a pass is whole blocks, so notes start at the same places
  // in them. The reverb and the delay outlast a pass.
  let cases = [
    ("bpm(468.75); s(\"bd hh sd hh\").room(0.8)", -60.0),
    ("bpm(468.75); s(\"bd ~ sd ~\").delay(0.6)", -60.0),
    ("bpm(468.75); note(\"C4 E4\").s(\"pad\").release(1).fadeIn(2)", -60.0),
    (
      "song(bpm(468.75), section(\"a\", 1, s(\"bd\").room(0.5)), section(\"b\", 1, note(\"C4\").s(\"pad\")), part(\"p\", \"a\"), part(\"q\", \"b\")).repeat()",
      -60.0,
    ),
  ]
  for case in cases {
    let (text, limit) = case
    let (_, loop_, difference) = seam(text)
    assert_true(loop_.sound.peak > 0.01, msg=text)
    assert_true(difference < limit, msg="\{difference} dB: \{text}")
  }
}

///|
test "a loop is settled even when nothing rings" {
  // A silent kick leaves no ring, and still ducks the start of the next pass.
  let (rendering, loop_, difference) = seam(
    (
      #|bpm(937.5);
      #|$: s("~ ~ ~ bd").gain(0)
      #|$: note("c3*8").s("sawtooth").gate(0.3).release(0.005).gain(0.6).duck(0.9)
    ),
  )
  assert_eq((rendering.tail_frames, loop_.settling), (0, 1))
  assert_true(difference < -90.0, msg="\{difference} dB")
}

///|
test "a loop logs the notes that start in it, at their places in it" {
  let job = Job(loaded("bpm(480); note(\"C4 E4\").s(\"pad\").release(1)"))
  let rendering = job.play(log=true)
  let loop_ = job.looping().play(rendering, log=true)
  assert_true(loop_.settling > 1)
  // A pass starts as the score does, so the notes are the same.
  assert_eq(loop_.sound.onsets, rendering.whole.onsets)
  assert_eq(lines_of(loop_.sound.onsets).length(), 2)
}

///|
test "a loop is measured by itself, and a fade-out leaves it silent" {
  let (rendering, loop_, _) = seam(
    "bpm(468.75); note(\"C2*4\").s(\"bass\").delay(0.8).gain(0.5)",
  )
  assert_false(loop_.sound.peak == rendering.whole.peak)
  let faded = Job(loaded("bpm(480); s(\"bd*4\").fadeOut(2)"))
  let rendering = faded.play()
  let loop_ = faded.looping().play(rendering)
  assert_true(loop_.sound.peak < SILENCE)
  assert_true(loop_.to_lines(rendering)[0].contains("It is silent."))
}

///|
test "only a score that repeats has a loop" {
  for
    case in [
      ("bpm(480); s(\"hh\")", true),
      ("bpm(480); s(\"hh\").every(1000, rev())", true),
      ("bpm(480); s(\"hh*2\").degradeBy(0.5)", false),
      (
        "song(bpm(480), section(\"a\", 1, s(\"hh\")), part(\"p\", \"a\"))", false,
      ),
    ] {
    let (text, repeats) = case
    let job = Job(loaded(text))
    let found = try job.looping() catch {
      NothingRepeats => false
      error => raise error
    } noraise {
      _ => true
    }
    assert_eq(found, repeats, msg=text)
  }
}

///|
test "a note rejected in the loop fails it" {
  let source = "bpm(480); s(\"bd\") + note(\"60\").\{too_loud()}"
  let looping = Job(loaded(source)).looping()
  // The report's performance fails first, so this takes that of another score.
  try looping.play(rendered("bpm(480); s(\"bd\")")) catch {
    RejectedNotes(2) => ()
    error => raise error
  } noraise {
    _ => fail("wrote a loop with a missing note")
  }
}
