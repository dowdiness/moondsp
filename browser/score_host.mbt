// A page has two instances of this program. One reads the scores and compiles them to
// numbers, with a player that never plays. The other one plays.

///|
/// What JavaScript passes in, one unit and one number at a time.
priv struct ScoreInput {
  text : StringBuilder
  mut words : FixedArray[Int32]
  mut filled : Int32
}

///|
let score_input : ScoreInput = { text: StringBuilder(), words: [], filled: 0, }

///|
#export_name("score_text_clear")
pub fn score_text_clear() -> Unit {
  score_input.text.reset()
}

///|
#export_name("score_text_push")
pub fn score_text_push(unit : Int32) -> Unit {
  score_input.text.write_char(unit.unsafe_to_char())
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
fn internal_problem(message : String) -> ScoreAnswer {
  refuse(
    Problem,
    @mini.SourceProblem::Internal(message).wire_json().stringify(),
  )
}

///|
/// Read the sounds in the text that was pushed. The scores that are compiled and played
/// from now on can name them, and not those from before.
#export_name("score_sounds")
pub fn score_sounds() -> ScoreAnswer {
  guard playback_host.state is (Playing(player~, ..) as state) else {
    return refuse(Rejected, "Player is not initialized")
  }
  let text = score_input.text.to_string()
  let { sounds, .. } = @text.read(text, player.sounds(), player.catalog()) catch {
    problem => return refuse(Rejected, problem.message())
  }
  state.sounds = sounds
  clear_playback_error()
  Accepted
}

///|
/// Compile the wire text that was pushed to numbers for `score_word`.
#export_name("score_compile")
pub fn score_compile() -> ScoreAnswer {
  guard playback_host.state is Playing(player~, sounds~, ..) else {
    return refuse(Rejected, "Player is not initialized")
  }
  let wire = score_input.text.to_string()
  let catalog = player.catalog_with(sounds) catch {
    error => return refuse(Rejected, "\{error}")
  }
  let input = match @mini.PlaybackInput::decode_wire(wire, catalog~) {
    Ok(input) => input
    Err(message) => return internal_problem(message)
  }
  let song = input.to_song() catch {
    problem => return refuse(Problem, problem.wire_json().stringify())
  }
  let cue = player.compile(song, sounds~) catch {
    Source(problem) =>
      return refuse(
        Problem,
        @mini.SourceProblem::from_song(problem).wire_json().stringify(),
      )
    Refused(error) => return refuse(Rejected, "\{error}")
  }
  score_input.words = cue.words()
  clear_playback_error()
  Accepted
}

///|
/// Play the score whose numbers were pushed, from the beginning or where the music is.
/// `between` is as in `Cue::replace`.
fn take_score(restart~ : Bool, between : () -> Unit) -> ScoreAnswer {
  guard playback_host.state is (Playing(player~, sounds~, ..) as state) else {
    return refuse(Rejected, "Player is not initialized")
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
