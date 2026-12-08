///|
/// Each finite song here ends 1/8 cycle in, at 1000 BPM: 1/8 × 4 beats ×
/// 60/1000 s × 48000 Hz = 1440 samples, so within the 12th 128-frame block.
const MODEL_END_BLOCKS : Int32 = 12

///|
/// A score the model plays: scores of one arrangement continue one another,
/// and two distinct heavy scores retain more materials than a player holds.
priv struct ModelScore {
  score : Score
  arrangement : Int32
  finite : Bool
  heavy : Bool
  shorter : Bool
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
  player : Player,
  text : String,
  arrangement : Int32,
  finite~ : Bool = false,
  heavy~ : Bool = false,
) -> ModelScore raise {
  { score: tracked(player, text), arrangement, finite, heavy, shorter: false, }
}

///|
fn model_scores() -> Array[ModelScore] raise {
  let player = test_player()
  let score = (text, arrangement) => model_score(player, text, arrangement)
  [
    score("bpm(1000); note(\"60\")", 0),
    score("bpm(1000); s(\"bd\")", 0),
    model_score(
      player,
      "bpm(1000); song(section(\"a\",1/8,note(\"60\")),part(\"p\",\"a\"))",
      1,
      finite=true,
    ),
    model_score(
      player,
      "bpm(1000); song(section(\"a\",1/8,note(\"64\")),part(\"p\",\"a\"))",
      1,
      finite=true,
    ),
    score(
      "bpm(1000); song(section(\"a\",1/8,note(\"60\")),part(\"p\",\"a\")).repeat()",
      2,
    ),
    model_score(player, heavy_song("60"), 3, heavy=true),
    model_score(player, heavy_song("62"), 3, heavy=true),
    {
      score: tracked(test_player(block_size=64), "bpm(1000); note(\"60\")"),
      arrangement: 0,
      finite: false,
      heavy: false,
      shorter: true,
    },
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
  Shorter
  Restart
  Retained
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
      if self.scores[next].shorter {
        return Some(Shorter)
      }
      self.state = Playing
      self.score = next
      self.blocks = 0
    }
    Replace(next, _) => {
      let incoming = self.scores[next]
      if incoming.shorter {
        return Some(Shorter)
      }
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
          if current.heavy && incoming.heavy && self.score != next {
            return Some(Retained)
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
  held : Array[Result[Cue, AdmissionError]],
  command : Command,
) -> Refusal? raise {
  let cue = (next : Int32, source : CueSource) => {
    match source {
      Fresh => player.cue(scores[next].score)
      Held =>
        match held[next] {
          Ok(cue) => cue
          Err(error) => raise error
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
    AdmissionError::CompiledForShorterBlocks => Some(Shorter)
    ReplaceError::RestartRequired => Some(Restart)
    ReplaceError::TooManyRetainedMaterials => Some(Retained)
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
      let held = scores.map(score => {
        Ok(player.cue(score.score)) catch {
          error => Err(error)
        }
      })
      let model : Model = { scores, state: Empty, score: -1, blocks: 0, }
      commands.all(command => {
        let refused = model_apply(player, scores, held, command) catch {
          _ => return false
        }
        refused == model.step(command) &&
        player.state() == model.state &&
        (match (player.session.score(), model.score) {
          (None, -1) => true
          (Some(accepted), expected) =>
            expected >= 0 && physical_equal(accepted, scores[expected].score)
          _ => false
        })
      })
    }),
    max_success=200,
  )
}
