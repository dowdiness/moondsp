///|
/// Each finite song here ends 1/8 cycle in, at 1000 BPM: 1/8 × 4 beats ×
/// 60/1000 s × 48000 Hz = 1440 samples, so within the 12th 128-frame block.
const MODEL_END_BLOCKS : Int32 = 12

///|
/// Scores the model plays: two patterns, two songs arranged alike, a song
/// arranged differently, and a score compiled for shorter blocks.
let model_texts : Array[String] = [
  "bpm(1000); note(\"60\")", "bpm(1000); s(\"bd\")", "bpm(1000); song(section(\"a\",1/8,note(\"60\")),part(\"p\",\"a\"))",
  "bpm(1000); song(section(\"a\",1/8,note(\"64\")),part(\"p\",\"a\"))", "bpm(1000); song(section(\"a\",1/8,note(\"60\")),part(\"p\",\"a\")).repeat()",
]

///|
const MODEL_SHORTER : Int32 = 5

///|
fn model_scores() -> Array[Score] raise {
  let player = test_player()
  let scores = model_texts.map(text => tracked(player, text))
  scores.push(tracked(test_player(block_size=64), model_texts[0]))
  scores
}

///|
fn model_finite(score : Int32) -> Bool {
  score == 2 || score == 3
}

///|
/// Two scores continue one another when both are patterns or both are songs
/// arranged alike.
fn model_continues(from : Int32, to : Int32) -> Bool {
  let arrangement = (score : Int32) => {
    if score < 2 {
      0
    } else if score < 4 {
      1
    } else {
      2
    }
  }
  arrangement(from) == arrangement(to)
}

///|
priv struct Model {
  mut state : PlayState
  mut score : Int32
  mut blocks : Int32
}

///|
/// What the model expects an operation to refuse, applying it when it does not.
fn Model::step(self : Model, op : (Int32, Int32)) -> String? {
  let (kind, arg) = op
  match kind {
    0 => {
      if arg == MODEL_SHORTER {
        return Some("shorter")
      }
      self.state = Playing
      self.score = arg
      self.blocks = 0
    }
    1 => {
      if arg == MODEL_SHORTER {
        return Some("shorter")
      }
      match self.state {
        Empty | Ready => {
          self.state = Ready
          self.score = arg
          self.blocks = 0
        }
        Playing | Paused =>
          if model_continues(self.score, arg) {
            self.score = arg
          } else {
            return Some("restart")
          }
        Ended => self.score = arg
        Fault => ()
      }
    }
    2 =>
      match self.state {
        Empty => return Some("nosong")
        Paused => self.state = Playing
        Ready | Ended => {
          self.state = Playing
          self.blocks = 0
        }
        Playing | Fault => ()
      }
    3 =>
      match self.state {
        Empty => return Some("nosong")
        Playing => self.state = Paused
        _ => ()
      }
    _ =>
      for _ in 0..<arg {
        if self.state is Playing {
          self.blocks += 1
          if model_finite(self.score) && self.blocks >= MODEL_END_BLOCKS {
            self.state = Ended
          }
        }
      }
  }
  None
}

///|
fn model_refusal(error : Error?) -> String? {
  match error {
    None => None
    Some(AdmissionError::CompiledForShorterBlocks)
    | Some(UpdateError::Admission(CompiledForShorterBlocks)) => Some("shorter")
    Some(UpdateError::RestartRequired) => Some("restart")
    Some(PlayError::NoSong) => Some("nosong")
    Some(other) => Some(@debug.to_string(other))
  }
}

///|
/// Apply `op` to the player and return what it refused.
fn model_apply(
  player : Player,
  scores : Array[Score],
  op : (Int32, Int32),
) -> String? {
  let (kind, arg) = op
  model_refusal(
    raised(() => {
      match kind {
        0 => ignore(player.cue(scores[arg]).start())
        1 => player.update(scores[arg])
        2 => player.play()
        3 => player.pause()
        _ =>
          for _ in 0..<arg {
            guard player.process() is None else { fail("unexpected fault") }
          }
      }
    }),
  )
}

///|
test "prop: a player follows the session model through any sequence of commands" {
  let scores = model_scores()
  let gen_op = @cqc.frequency([
    (3, @cqc.int_range(0, 6).map(score => (0, score))),
    (3, @cqc.int_range(0, 6).map(score => (1, score))),
    (2, @cqc.pure((2, 0))),
    (2, @cqc.pure((3, 0))),
    (4, @cqc.int_range(1, 17).map(blocks => (4, blocks))),
  ])
  let gen = @cqc.int_range(1, 30).flat_map(n => gen_op.array_with_size(n))
  @qc.quick_check(
    @qc.forall(gen, ops => {
      let player = test_player() catch { _ => return false }
      let model : Model = { state: Empty, score: -1, blocks: 0, }
      ops.all(op => {
        model_apply(player, scores, op) == model.step(op) &&
        player.state() == model.state &&
        (match (player.session.score(), model.score) {
          (None, -1) => true
          (Some(accepted), expected) =>
            expected >= 0 && physical_equal(accepted, scores[expected])
          _ => false
        })
      })
    }),
    max_success=200,
  )
}
