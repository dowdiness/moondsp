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
#export_name("player_mode")
pub fn player_mode() -> PlaybackMode {
  match player_mode_kind() {
    None => None
    Some(Pattern) => Pattern
    Some(Song) => Song
  }
}
