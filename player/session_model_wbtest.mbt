///|
/// Each finite song here ends 1/8 cycle in, at 1000 BPM: 1/8 × 4 beats ×
/// 60/1000 s × 48000 Hz = 1440 samples, so within the 12th 128-frame block.
const MODEL_END_BLOCKS : Int32 = 12

///|
/// Scores with the same arrangement can replace each other even when their combined size exceeds one slot.
priv struct ModelScore {
  text : String
  arrangement : Int32
  finite : Bool
}

///|
fn heavy_song(note : String) -> String {
  let parts = [ for i in 0..<80 => "part(\"p\{i}\",\"a\")" ]
  "bpm(1000); song(section(\"a\",1000,stack(note(\"\{note}\"),note(\"\{note}\")))," +
  parts.join(",") +
  ")"
}

///|
fn model_score(
  text : String,
  arrangement : Int32,
  finite~ : Bool = false,
) -> ModelScore {
  { text, arrangement, finite, }
}

///|
fn model_scores() -> Array[ModelScore] {
  let score = (text, arrangement) => model_score(text, arrangement)
  [
    score("bpm(1000); note(\"60\")", 0),
    score("bpm(1000); s(\"bd\")", 0),
    model_score(
      "bpm(1000); song(section(\"a\",1/8,note(\"60\")),part(\"p\",\"a\"))",
      1,
      finite=true,
    ),
    model_score(
      "bpm(1000); song(section(\"a\",1/8,note(\"64\")),part(\"p\",\"a\"))",
      1,
      finite=true,
    ),
    score(
      "bpm(1000); song(section(\"a\",1/8,note(\"60\")),part(\"p\",\"a\")).repeat()",
      2,
    ),
    model_score(heavy_song("60"), 3),
    model_score(heavy_song("62"), 3),
  ]
}

///|
#derive(Debug)
priv enum CueSource {
  Fresh
  Held
}

///|
#derive(Debug)
priv enum Command {
  Start(Int32, CueSource)
  Replace(Int32, CueSource)
  Play
  Pause
  Process(Int32)
}

///|
#derive(Eq)
priv enum Refusal {
  Restart
  NoSong
}

///|
priv struct Model {
  scores : Array[ModelScore]
  mut state : PlayState
  mut score : Int32
  mut blocks : Int32
}

///|
/// What the model expects `command` to refuse, applying it when it does not.
fn Model::step(self : Model, command : Command) -> Refusal? {
  match command {
    Start(next, _) => {
      self.state = Playing
      self.score = next
      self.blocks = 0
    }
    Replace(next, _) => {
      let incoming = self.scores[next]
      match self.state {
        Empty | Ready => {
          self.state = Ready
          self.score = next
          self.blocks = 0
        }
        Playing | Paused => {
          let current = self.scores[self.score]
          if current.arrangement != incoming.arrangement {
            return Some(Restart)
          }
          self.score = next
        }
        Ended => self.score = next
        Fault => ()
      }
    }
    Play =>
      match self.state {
        Empty => return Some(NoSong)
        Paused => self.state = Playing
        Ready | Ended => {
          self.state = Playing
          self.blocks = 0
        }
        Playing | Fault => ()
      }
    Pause =>
      match self.state {
        Empty => return Some(NoSong)
        Playing => self.state = Paused
        _ => ()
      }
    Process(blocks) =>
      for _ in 0..<blocks {
        if self.state is Playing {
          self.blocks += 1
          if self.scores[self.score].finite && self.blocks >= MODEL_END_BLOCKS {
            self.state = Ended
          }
        }
      }
  }
  None
}

///|
/// Apply `command` to the player and return what it refused. A held cue was
/// made before any command ran.
fn model_apply(
  player : Player,
  scores : Array[ModelScore],
  held : Array[Cue],
  selected : Array[Cue],
  command : Command,
) -> Refusal? raise {
  let cue = (next : Int32, source : CueSource) => {
    match source {
      Fresh => {
        let c = tracked(player, scores[next].text)
        selected[next] = c
        c
      }
      Held => {
        selected[next] = held[next]
        held[next]
      }
    }
  }
  try {
    match command {
      Start(next, source) => ignore(cue(next, source).start())
      Replace(next, source) => cue(next, source).replace()
      Play => player.play()
      Pause => player.pause()
      Process(blocks) =>
        for _ in 0..<blocks {
          guard player.process() is None else { fail("unexpected fault") }
        }
    }
    None
  } catch {
    ReplaceError::RestartRequired => Some(Restart)
    PlayError::NoSong => Some(NoSong)
    error => raise error
  }
}

///|
test "prop: a player follows the session model through any sequence of commands" {
  let scores = model_scores()
  let count = scores.length()
  let gen_source = @cqc.frequency([
    (1, @cqc.pure(CueSource::Fresh)),
    (1, @cqc.pure(CueSource::Held)),
  ])
  let gen_cue = @cqc.int_range(0, count, inclusive=false).flat_map(next => {
    gen_source.map(source => (next, source))
  })
  let gen_command = @cqc.frequency([
    (3, gen_cue.map(cue => Command::Start(cue.0, cue.1))),
    (3, gen_cue.map(cue => Command::Replace(cue.0, cue.1))),
    (2, @cqc.pure(Command::Play)),
    (2, @cqc.pure(Command::Pause)),
    (
      4,
      @cqc.int_range(1, 17, inclusive=false).map(blocks => {
        Command::Process(blocks)
      }),
    ),
  ])
  let gen = @cqc.int_range(1, 30, inclusive=false).flat_map(n => {
    gen_command.array_with_size(n)
  })
  @qc.quick_check(
    @qc.forall(gen, commands => {
      let player = test_player() catch { _ => return false }
      let held = scores.map(s => tracked(player, s.text)) catch {
        _ => return false
      }
      let selected = held.copy()
      let model : Model = { scores, state: Empty, score: -1, blocks: 0, }
      commands.all(command => {
        let refused = model_apply(player, scores, held, selected, command) catch {
          _ => return false
        }
        refused == model.step(command) &&
        player.state() == model.state &&
        (match (player.score(), model.score) {
          (None, -1) => true
          (Some(accepted), expected) =>
            expected >= 0 &&
            physical_equal(accepted, selected[expected].score())
          _ => false
        })
      })
    }),
    max_success=200,
  )
}

///|
test "accepted cuts partition onset ownership independently of block size" {
  @qc.quick_check_fn_error(
    fn(seed : (Byte, Byte, Byte)) raise {
      let old = 1 + seed.0.to_int() % 23
      let next = 1 + seed.1.to_int() % 23
      let cut = (1 + seed.2.to_int() % 89) * 128
      let expected : Array[(Int64, Int32)] = []
      // At 1000 BPM a cycle is 11520 frames. Compare before rounding.
      for (n, pitch) in [(old, 60), (next, 67)] {
        for i in 0..<n {
          if (i * 11520 < cut * n) == (pitch == 60) {
            expected.push((((i * 11520 + n - 1) / n).to_int64(), pitch))
          }
        }
      }
      for size in [64, 128] {
        let p = test_player(block_size=size)
        let actual : Array[(Int64, Int32)] = []
        p.observe_onsets(
          Some((at, onset) => actual.push((at, onset.pitch().to_int()))),
        )
        ignore(tracked(p, "bpm(1000);note(\"60*\{old}\")").start())
        render_blocks(p, cut / size)
        tracked(p, "bpm(1000);note(\"67*\{next}\")").replace()
        render_blocks(p, (11520 - cut) / size)
        assert_eq(actual, expected)
      }
      true
    },
    max_success=30,
  )
}

///|
test "carry precedes fresh onsets across paused supersession and drains only once" {
  let p = test_player()
  let seen : Array[(Int64, Int32)] = []
  p.observe_onsets(Some((at, onset) => seen.push((at, onset.pitch().to_int()))))
  // 16 * 11520/131 = 1407.023... rounds onto the cut at sample 1408.
  ignore(tracked(p, "bpm(1000);note(\"60*131\").gain(sine)").start())
  render_blocks(p, 11)
  assert_eq(seen.length(), 16)
  seen.clear()
  p.pause()
  tracked(p, "bpm(80);note(\"65*90\")").replace()
  tracked(p, "bpm(500);note(\"67*90\")").replace()
  assert_eq(p.process(), None)
  assert_true(seen.is_empty())
  p.play()
  render_blocks(p, 2)
  assert_eq(seen, [(1408L, 60), (1408L, 67)])
}

///|
test "live evaluation refusal preserves the old render and the same cue can restart" {
  let p = test_player()
  let reference = test_player()
  let source = "bpm(1000);note(\"60*12\")" +
    Array::make(24, ".gain(sine)").join("")
  for player in [p, reference] {
    ignore(tracked(player, source).start())
    render_blocks(player, 90)
  }
  // 29 × 280 = 8120 onset reads fit alone. Two old routes at 48
  // reads each already exceed the remaining 72, even during release.
  let layer = "note(\"67\")" + Array::make(5, ".gain(0.9)").join("")
  let candidate = "bpm(120);delay(0.5);stack(" +
    Array::make(29, layer).join(",") +
    ")"
  let cue = tracked(p, candidate)
  assert_true(
    raised(() => cue.replace()) is Some(ReplaceError::EvaluationLimit),
  )
  assert_eq(p.bpm(), 1000.0)
  assert_true(render_pcm_blocks(p, 20) == render_pcm_blocks(reference, 20))
  ignore(cue.start())
  assert_eq(p.sample_position(), 0.0)
  assert_eq(p.bpm(), 120.0)
}

///|
test "prop: distinct releasing scores put a replacement one read either side of the limit" {
  @qc.quick_check_fn_error(
    fn(seed : (Array[Byte], Byte, Bool, Bool)) raise {
      // At 1000 BPM, fast(90) gives one onset per block. Each old image
      // costs one release link plus three visits per gain. Moving one
      // control from depth six to seven costs two more onset reads (one
      // per possible cycle), so use two fewer old images in that case.
      let shift = seed.1.to_int() / 3 % 2
      let n = 5 + seed.1.to_int() % 3 - 2 * shift
      let gains = Array::make(n, 1)
      for i in n..<22 {
        let j = if seed.0.is_empty() {
          i % n
        } else {
          seed.0[i % seed.0.length()].to_int() % n
        }
        gains[j] += 1
      }
      let p = test_player()
      let images : Array[@local.Score] = []
      for i, count in gains {
        let text = "bpm(1000);note(\"\{48+i}\")" +
          Array::make(count, ".gain(saw)").join("") +
          ".release(2).fast(90)"
        let cue = tracked(p, text)
        guard cue.score().source is Admitted(m) else { fail("missing score") }
        images.push(m)
        if i == 0 {
          ignore(cue.start())
        } else {
          cue.replace()
        }
        render_blocks(p, 1)
      }
      for image in images {
        assert_eq(@local.reader_count(image), 1)
      }
      if seed.2 {
        p.pause()
      }
      let layers = Array::makei(29, i => {
        let count = match i {
          0 => 5 - shift
          1 => 5 + shift
          _ => 5
        }
        "note(\"67\")" + Array::make(count, ".gain(0.9)").join("")
      })
      let next = tracked(p, "bpm(120);stack(" + layers.join(",") + ")")
      if seed.3 {
        ignore(next.start())
        assert_position(p, 0)
      } else {
        let refused = try {
          next.replace()
          false
        } catch {
          ReplaceError::EvaluationLimit => true
          error => raise error
        }
        assert_eq(refused, 8120 + 2 * shift + 3 * 22 + n > 8192)
        assert_eq(p.bpm(), if refused { 1000.0 } else { 120.0 })
        assert_position(p, n * 128)
        if seed.2 {
          p.play()
        }
      }
      for image in images {
        assert_eq(@local.reader_count(image), if seed.3 { 0 } else { 1 })
      }
      render_blocks(p, 2)
      true
    },
    seed=570UL,
    max_success=60,
  )
}

///|
test "each voice pins only its own generation through release, replacement and steal" {
  let p = test_player()
  let images : Array[@local.Score] = []
  // One onset per cycle, a release longer than the 12-voice pool turnover.
  for i in 0..<24 {
    let gain = if i < 12 { "saw" } else { "0.75" }
    let score = tracked(
      p,
      "bpm(1000);note(\"\{48+i}\").gain(\{gain}).release(10)",
    )
    guard score.score().source is Admitted(m) else {
      fail("expected compiled score")
    }
    images.push(m)
    let cue = score
    if i == 0 {
      ignore(cue.start())
    } else {
      cue.replace()
    }
    assert_eq(@local.reader_count(m), 0)
    render_blocks(p, 90)
    let mut dynamic = 0
    for j, image in images {
      let count = @local.reader_count(image)
      assert_true(count == 0 || (j < 12 && count == 1))
      dynamic += count
    }
    assert_eq(dynamic, if i < 12 { i + 1 } else { 23 - i })
  }
}

///|
test "a last fractional onset survives Ended and replacement but not restart" {
  let p = test_player()
  let source = "song(bpm(1000),section(\"a\",11/90,note(\"60*131\").gain(sine).release(10)),part(\"a1\",\"a\"))"
  let score = tracked(p, source)
  guard score.score().source is Admitted(m) else {
    fail("expected compiled score")
  }
  let mut delivered = 0
  p.observe_onsets(Some((at, _) => if at == 1408L { delivered += 1 }))
  ignore(score.start())
  render_blocks(p, 11)
  assert_eq(p.state(), Ended)
  assert_eq(@local.reader_count(m), 13)
  let next = tracked(p, "note(\"72\")")
  next.replace()
  assert_eq(@local.reader_count(m), 13)
  render_blocks(p, 2)
  assert_eq(delivered, 1)
  assert_eq(@local.reader_count(m), 12)
  p.play()
  assert_eq(@local.reader_count(m), 0)
}
