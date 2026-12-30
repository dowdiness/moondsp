// A page has two instances of this program. One reads the scores and compiles them to
// numbers, with a player that never plays. The other one plays.

///|
/// What JavaScript passes in, one unit and one number at a time.
priv struct ScoreInput {
  text : StringBuilder
  /// What `@mini.PlaybackInput::identities` gave for the text in the page. A text that
  /// nobody edits has none.
  identities : Array[Int64]
  mut words : FixedArray[Int32]
  mut filled : Int32
}

///|
let score_input : ScoreInput = {
  text: StringBuilder(),
  identities: [],
  words: [],
  filled: 0,
}

///|
#export_name("score_text_clear")
pub fn score_text_clear() -> Unit {
  score_input.text.reset()
  score_input.identities.clear()
}

///|
#export_name("score_text_push")
pub fn score_text_push(unit : Int32) -> Unit {
  score_input.text.write_char(unit.unsafe_to_char())
}

///|
#export_name("score_identity_push")
pub fn score_identity_push(number : Double) -> Unit {
  score_input.identities.push(number.to_int64())
}

///|
/// Make room for `count` numbers, which `score_word_push` fills.
#export_name("score_words_expect")
pub fn score_words_expect(count : Int32) -> Unit {
  score_input.words = FixedArray::make(count, 0)
  score_input.filled = 0
}

///|
#export_name("score_word_push")
pub fn score_word_push(word : Int32) -> Unit {
  score_input.words[score_input.filled] = word
  score_input.filled += 1
}

///|
#export_name("score_word_count")
pub fn score_word_count() -> Int32 {
  score_input.words.length()
}

///|
#export_name("score_word")
pub fn score_word(index : Int32) -> Int32 {
  score_input.words[index]
}

///|
/// Keep the constructor order stable for JavaScript callers.
#derive(Eq, Debug)
pub(all) enum ScoreAnswer {
  Accepted
  /// `player_error` says why.
  Rejected
  RestartRequired
  /// `player_error` is a problem of the text, as JSON.
  Problem
}

///|
fn refuse(answer : ScoreAnswer, message : String) -> ScoreAnswer {
  ignore(fail_playback(message))
  answer
}

///|
fn refuse_text(problem : @mini.SourceProblem) -> ScoreAnswer {
  refuse(Problem, problem.wire_json().stringify())
}

///|
/// Read the text that was pushed. Its sounds can have no name of a sample of `player`.
fn read_text(
  player : @player.Player,
) -> @instrument.Document raise @mini.SourceProblem {
  @text.read(score_input.text.to_string(), player.sounds(), player.catalog())
}

///|
/// The score in the text that was pushed, with the identities that came with it.
fn read_song(
  player : @player.Player,
) -> (@song.Song, @sound_bank.Sounds) raise @mini.SourceProblem {
  let { sounds, score, .. } = read_text(player)
  let catalog = sounds.catalog()
  let { identities, .. } = score_input
  let input = if identities.is_empty() {
    @mini.PlaybackInput::text(score, catalog~) catch {
      error => raise Internal("\{Repr(error)}")
    }
  } else {
    @mini.PlaybackInput::identified(score, identities, catalog~)
  }
  (input.to_song(), sounds)
}

///|
/// Compile the text that was pushed to numbers for `score_word`.
#export_name("score_compile")
pub fn score_compile() -> ScoreAnswer {
  guard playback_host.state is Playing(player~, ..) else {
    return refuse(Rejected, "Player is not initialized")
  }
  let (song, sounds) = read_song(player) catch {
    problem => return refuse_text(problem)
  }
  let cue = player.compile(song, sounds~) catch {
    Source(problem) =>
      return refuse_text(@mini.SourceProblem::from_song(problem))
    Refused(error) => return refuse(Rejected, "\{error}")
  }
  score_input.words = cue.words()
  clear_playback_error()
  Accepted
}

///|
/// Play the score whose numbers were pushed, from the beginning or where the music is. Its
/// text was pushed too, for the sounds. `between` is as in `Cue::replace`.
fn take_score(restart~ : Bool, between : () -> Unit) -> ScoreAnswer {
  guard playback_host.state is (Playing(player~, ..) as state) else {
    return refuse(Rejected, "Player is not initialized")
  }
  let { sounds, .. } = read_text(player) catch {
    problem => return refuse(Rejected, problem.message())
  }
  let cue = player.cue_from_words(score_input.words, sounds~) catch {
    error => return refuse(Rejected, "\{error}")
  }
  if restart {
    return start_score(cue, between)
  }
  cue.replace(between~) catch {
    RestartRequired as error => return refuse(RestartRequired, "\{error}")
    error => return refuse(Rejected, "\{error}")
  }
  state.cue = Some(cue)
  clear_playback_error()
  Accepted
}

///|
fn start_score(cue : @player.Cue, between : () -> Unit) -> ScoreAnswer {
  guard playback_host.state is (Playing(..) as state) else {
    return refuse(Rejected, "Player is not initialized")
  }
  cue.start(between~) catch {
    error => return refuse(Rejected, "\{error}")
  }
  state.cue = Some(cue)
  player_onset_clear()
  player_signal_clear()
  clear_playback_error()
  Accepted
}

///|
/// `between` is a function of a WebAssembly instance (`wasmFunction` in
/// `web/moonbit-wasm.js`), in which the host goes on rendering.
#export_name("score_take")
pub fn score_take(restart : Bool, between : FuncRef[() -> Unit]) -> ScoreAnswer {
  take_score(restart~, () => between())
}

///|
fn start_again(between : () -> Unit) -> ScoreAnswer {
  guard playback_host.state is Playing(cue=Some(cue), ..) else {
    return refuse(Rejected, "No score was taken")
  }
  start_score(cue, between)
}

///|
/// Play the score that was taken last from its beginning.
#export_name("score_restart")
pub fn score_restart(between : FuncRef[() -> Unit]) -> ScoreAnswer {
  start_again(() => between())
}
