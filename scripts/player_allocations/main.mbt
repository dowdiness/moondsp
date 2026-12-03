///|
fn main {

}

///|
let prepared : Ref[@player.Player?] = Ref(None)

///|
let expected_state : Ref[@player.PlayState?] = Ref(None)

///|
let observed : Ref[Int32] = Ref(0)

///|
fn count_onset(
  _sample : Int64,
  _event : @pattern.EventWithOrigin[@score.ScoreEvent],
) -> Unit {
  observed.val += 1
}

///|
fn count_signal(
  _sample : Int64,
  _signal : @identity.SourceAtomId,
  _time : Double,
  _value : Double,
) -> Unit {
  observed.val += 1
}

///|
/// A player with both observers on, rendered `warm_up` blocks after `setup`,
/// which must leave it in a state `expected` accepts and that rendering keeps.
fn prepare(
  setup : (@player.Player) -> Unit raise,
  expected : (@player.PlayState) -> Bool,
  warm_up~ : Int32 = 64,
) -> Unit {
  let player = @player.Player(
    @moondsp.DspContext(
      sample_rate=@moondsp.SampleRate(48000.0),
      block_size=128,
    ),
    @sounds.standard(),
  ) catch {
    _ => abort("player")
  }
  player.observe_onsets(Some(count_onset))
  player.observe_signals(Some(count_signal))
  setup(player) catch {
    _ => abort("setup")
  }
  guard expected(player.state()) else { abort("unexpected state") }
  prepared.val = Some(player)
  expected_state.val = Some(player.state())
  ignore(render_player(warm_up))
}

///|
fn score(player : @player.Player, source : String) -> @player.Score raise {
  @player.Score::from_mini(
    @mini.PlaybackInput::text(source).playable_within(player.query_window()),
  )
}

///|
pub fn prepare_silent_pattern() -> Unit {
  prepare(player => ignore(player.cue(score(player, "s(\"~\")")).start()), state => {
    state is Playing
  })
}

///|
/// A song rendered past its end, through its release and reverb tails.
pub fn prepare_ended_song() -> Unit {
  prepare(
    player => {
      ignore(
        player
        .cue(
          score(
            player, "song(bpm(240),section(\"a\",1/4,note(\"60\").release(0.01)),part(\"a1\",\"a\"))",
          ),
        )
        .start(),
      )
      while player.state() is Playing {
        guard player.process() is None else { abort("song fault") }
      }
    },
    state => state is Ended,
    warm_up=1000,
  )
}

///|
pub fn prepare_empty() -> Unit {
  prepare(_ => (), state => state is Empty)
}

///|
pub fn prepare_paused() -> Unit {
  prepare(
    player => {
      ignore(player.cue(score(player, "note(\"60 64\").release(1)")).start())
      for _ in 0..<100 {
        guard player.process() is None else { abort("pattern fault") }
      }
      player.pause()
    },
    state => state is Paused,
  )
}

///|
/// Render `blocks` blocks of the prepared player in its prepared state and
/// return their total magnitude plus the sample position reached.
pub fn render_player(blocks : Int32) -> Double {
  guard prepared.val is Some(player) && expected_state.val is Some(state) else {
    abort("nothing prepared")
  }
  let mut total = 0.0
  for _ in 0..<blocks {
    guard player.process() is None else { abort("fault") }
    guard player.state() == state else { abort("state changed") }
    for i in 0..<player.block_size() {
      total += player.left_sample(i).abs() + player.right_sample(i).abs()
    }
  }
  total + player.sample_position()
}
