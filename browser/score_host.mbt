// A page has two instances of this program. One reads the scores and compiles them to
// numbers, with a player that never plays. The other one plays.

///|
/// What JavaScript passes in, one unit and one number at a time.
priv struct Pushed {
  text : StringBuilder
  /// What `@mini.PlaybackInput::identities` gave for the text in the page. A text that
  /// nobody edits has none.
  identities : Array[Int64]
  mut words : FixedArray[Int32]
  mut filled : Int32
}

///|
let pushed : Pushed = {
  text: StringBuilder(),
  identities: [],
  words: [],
  filled: 0,
}

///|
#export_name("text_clear")
pub fn text_clear() -> Unit {
  pushed.text.reset()
  pushed.identities.clear()
}

///|
#export_name("text_push")
pub fn text_push(unit : Int32) -> Unit {
  pushed.text.write_char(unit.unsafe_to_char())
}

///|
#export_name("score_identity_push")
pub fn score_identity_push(number : Double) -> Unit {
  pushed.identities.push(number.to_int64())
}

///|
/// Make room for `count` numbers, which `score_word_push` fills.
#export_name("score_words_expect")
pub fn score_words_expect(count : Int32) -> Unit {
  pushed.words = FixedArray::make(count, 0)
  pushed.filled = 0
}

///|
#export_name("score_word_push")
pub fn score_word_push(word : Int32) -> Unit {
  pushed.words[pushed.filled] = word
  pushed.filled += 1
}

///|
#export_name("score_word_count")
pub fn score_word_count() -> Int32 {
  pushed.words.length()
}

///|
#export_name("score_word")
pub fn score_word(index : Int32) -> Int32 {
  pushed.words[index]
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
/// The score and all sounds of the text that was pushed. No sound can have the name of a
/// sample of `player`.
fn read_text(
  player : @player.Player,
) -> (String, @sound_bank.Sounds) raise @mini.SourceProblem {
  let { score, sounds, .. } = @text.read(
    pushed.text.to_string(),
    player.sounds(),
    player.catalog(),
  )
  (score, sounds)
}

///|
/// `score` with the identities that were pushed with it.
#warnings("-alert_two_instances")
fn identified(
  score : String,
  catalog : @palette.Catalog,
) -> @mini.PlaybackInput raise @mini.SourceProblem {
  let { identities, .. } = pushed
  guard !identities.is_empty() else {
    return @mini.PlaybackInput::text(score, catalog~) catch {
      error => raise Internal("\{Repr(error)}")
    }
  }
  @mini.PlaybackInput::identified(score, identities, catalog~)
}

///|
/// Compile the text that was pushed to numbers for `score_word`.
#export_name("score_compile")
#warnings("-alert_two_instances")
pub fn score_compile() -> ScoreAnswer {
  guard playback_host.state is Playing(player~, ..) else {
    return refuse(Rejected, "Player is not initialized")
  }
  let (song, sounds) = try {
    let (score, sounds) = read_text(player)
    (identified(score, sounds.catalog()).to_song(), sounds)
  } catch {
    problem => return refuse_text(problem)
  }
  let cue = player.compile(song, sounds~) catch {
    Source(problem) =>
      return refuse_text(@mini.SourceProblem::from_song(problem))
    Unfit(_) | IncompatibleCatalog | UnplayableSound(_, _) as error =>
      return refuse(Rejected, "\{error}")
  }
  pushed.words = cue.words()
  clear_playback_error()
  Accepted
}

///|
/// Play the score whose numbers were pushed, from the beginning or where the music is. Its
/// text was pushed too, for the sounds. `between` is as in `Cue::replace`.
#warnings("-alert_two_instances")
fn take_score(restart~ : Bool, between : () -> Unit) -> ScoreAnswer {
  guard playback_host.state is (Playing(player~, ..) as state) else {
    return refuse(Rejected, "Player is not initialized")
  }
  let (_, sounds) = read_text(player) catch {
    problem => return refuse(Rejected, problem.message())
  }
  let cue = player.cue_from_words(pushed.words, sounds~) catch {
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
