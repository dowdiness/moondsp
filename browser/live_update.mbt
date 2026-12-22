///|
fn player_command(playing~ : Bool) -> Bool {
  guard playback_host.state.player() is Some(owner) else {
    return fail_playback("Player is not initialized")
  }
  if owner.transport(playing~) is Some(error) {
    return fail_playback("\{error}")
  }
  clear_playback_error()
  true
}

///|
#warnings("-unused_value")
fn connect_scores(read : @port.Region) -> Unit {
  guard playback_host.state is (Playing(player~, scores=None, ..) as state) else {
    abort("expected fresh player")
  }
  state.scores = Some(@player.ScoreChannel(@port.key, player, read))
}

///|
fn scores() -> @player.ScoreChannel {
  guard playback_host.state is Playing(scores=Some(channel), ..) else {
    abort("missing score channel")
  }
  channel
}

///|
#export_name("player_play")
pub fn player_play() -> Bool {
  player_command(playing=true)
}

///|
#export_name("player_pause")
pub fn player_pause() -> Bool {
  player_command(playing=false)
}

///|
#export_name("player_state")
pub fn player_state() -> Int32 {
  guard playback_host.state.player() is Some(owner) else { return 0 }
  match owner.state() {
    Empty => 0
    Ready => 1
    Playing => 2
    Paused => 3
    Ended => 4
    Fault => 5
  }
}

///|
fn player_mode_kind() -> @player.ScoreKind? {
  playback_host.state.player().bind(@player.Player::score_kind)
}

///|
#export_name("player_cycle_position")
pub fn player_cycle_position() -> Double {
  playback_host.state.player().map_or(0.0, @player.Player::cycle_position)
}

///|
#export_name("player_rejected_count")
pub fn player_rejected_count() -> Int32 {
  playback_host.state.player().map_or(0, @player.Player::rejected_notes)
}

///|
#export_name("player_bpm")
pub fn player_bpm() -> Double {
  playback_host.state.player().map_or(0.0, @player.Player::bpm)
}

///|
#export_name("player_sample_position")
pub fn player_sample_position() -> Double {
  playback_host.state.player().map_or(0.0, @player.Player::sample_position)
}

///|
/// Record tracked onsets into the onset rows while `enabled` is nonzero.
#export_name("player_onset_enable")
pub fn player_onset_enable(enabled : Int32) -> Unit {
  if playback_host.state.player() is Some(owner) {
    owner.observe_onsets(if enabled != 0 { Some(record_onset) } else { None })
  }
}

///|
/// Onset rows kept since the last clear.
#export_name("player_onset_count")
pub fn player_onset_count() -> Int32 {
  onset_wire.count
}

///|
/// Read one field of a kept onset row; no array or binding path is copied.
#export_name("player_onset_field")
pub fn player_onset_field(index : Int32, field : Int32) -> Double {
  onset_field(index, field)
}

///|
#export_name("player_onset_clear")
pub fn player_onset_clear() -> Unit {
  onset_wire.reset()
}

///|
/// Onsets overwritten or left out of the rows since the last clear.
#export_name("player_onset_dropped")
pub fn player_onset_dropped() -> Double {
  onset_wire.dropped.to_double()
}

///|
/// Record followed signal values into the signal rows while `enabled` is nonzero.
#export_name("player_signal_enable")
pub fn player_signal_enable(enabled : Int32) -> Unit {
  if playback_host.state.player() is Some(owner) {
    owner.observe_signals(if enabled != 0 { Some(record_signal) } else { None })
  }
}

///|
/// Signal rows kept since the last clear.
#export_name("player_signal_count")
pub fn player_signal_count() -> Int32 {
  signal_wire.count
}

///|
/// Read one field of a kept signal-value row.
#export_name("player_signal_field")
pub fn player_signal_field(index : Int32, field : Int32) -> Double {
  signal_field(index, field)
}

///|
#export_name("player_signal_clear")
pub fn player_signal_clear() -> Unit {
  signal_wire.reset()
}

///|
/// Values overwritten or left out of the rows since the last clear.
#export_name("player_signal_dropped")
pub fn player_signal_dropped() -> Double {
  signal_wire.dropped.to_double()
}

///|
#cfg(target="wasm-gc")
#export_name("player_connect_scores")
pub fn player_connect_scores(read : FuncRef[(Int32) -> Int32]) -> Unit {
  connect_scores(i => read(i))
}

///|
#export_name("player_pools")
pub fn player_pools() -> Int32 {
  scores().pools()
}

///|
#export_name("player_key_mask")
pub fn player_key_mask(i : Int32) -> UInt32 {
  scores().key_mask(i)
}

///|
#export_name("player_pool_voices")
pub fn player_pool_voices(i : Int32) -> Int32 {
  scores().pool_voices(i)
}

///|
#export_name("player_decide")
pub fn player_decide(
  slot : Int32,
  expired : Bool,
  restart : Bool,
) -> @port.Publication {
  if expired {
    return Expired
  }
  scores().decide(slot~, mode=if restart { Restart } else { Replace })
}

///|
#export_name("player_base")
pub fn player_base() -> Int32 {
  scores().base()
}

///|
#export_name("player_grant")
pub fn player_grant() -> Int32 {
  scores().grant()
}

///|
#export_name("player_stop_run")
pub fn player_stop_run() -> Unit {
  scores().stop()
  player_onset_clear()
  player_signal_clear()
}

///|
#export_name("player_mode")
pub fn player_mode() -> PlaybackMode {
  match player_mode_kind() {
    None => None
    Some(Pattern) => Pattern
    Some(Song) => Song
  }
}
