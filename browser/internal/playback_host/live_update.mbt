///|
/// Run Play or Pause and record its diagnostic: 0 on success, otherwise 1.
fn player_command(playing~ : Bool) -> Int32 {
  guard playback_host.state is Playing(player=owner, ..) else {
    return set_scheduler_parse_error("Player is not initialized")
  }
  if owner.transport(playing~) is Some(error) {
    return set_scheduler_parse_error(error.message())
  }
  set_scheduler_parse_success()
}

///|
pub fn connect_scores(read : @port.Region) -> Unit {
  guard playback_host.state is (Playing(player~, scores=None, ..) as state) else {
    abort("expected fresh player")
  }
  state.scores = Some(@player.ScoreChannel(@port.key, player, read))
}

///|
pub fn scores() -> @player.ScoreChannel {
  guard playback_host.state is Playing(scores=Some(channel), ..) else {
    abort("missing score channel")
  }
  channel
}

///|
pub using @port {type Publication}

///|
pub fn decide(slot : Int32, expired : Bool, restart : Bool) -> Publication {
  scores().decide(slot, expired, restart)
}

///|
pub fn player_play() -> Int32 {
  player_command(playing=true)
}

///|
pub fn player_pause() -> Int32 {
  player_command(playing=false)
}

///|
pub fn player_state() -> Int32 {
  match playback_host.state {
    NoStore | Ready(..) => 0
    Playing(player=owner, ..) =>
      match owner.state() {
        Empty => 0
        Ready => 1
        Playing => 2
        Paused => 3
        Ended => 4
        Fault => 5
      }
  }
}

///|
pub fn player_mode() -> @player.ScoreKind? {
  match playback_host.state {
    Playing(player=owner, ..) => owner.mode()
    NoStore | Ready(..) => None
  }
}

///|
pub fn scheduler_cycle_position() -> Double {
  match playback_host.state {
    Playing(player=owner, ..) => owner.cycle_position()
    NoStore | Ready(..) => 0.0
  }
}

///|
pub fn player_rejected_count() -> Int32 {
  match playback_host.state {
    Playing(player=owner, ..) => owner.rejected_notes()
    NoStore | Ready(..) => 0
  }
}

///|
pub fn scheduler_bpm() -> Double {
  match playback_host.state {
    Playing(player=owner, ..) => owner.bpm()
    NoStore | Ready(..) => 0.0
  }
}

///|
pub fn scheduler_sample_position() -> Double {
  match playback_host.state {
    Playing(player=owner, ..) => owner.sample_position()
    NoStore | Ready(..) => 0.0
  }
}

///|
/// Record tracked onsets into the onset rows while `enabled` is nonzero.
pub fn player_onset_enable(enabled : Int32) -> Unit {
  if playback_host.state is Playing(player=owner, ..) {
    owner.observe_onsets(if enabled != 0 { Some(record_onset) } else { None })
  }
}

///|
/// Onset rows kept since the last clear.
pub fn player_onset_count() -> Int32 {
  onset_wire.count
}

///|
/// Read one field of a kept onset row; no array or binding path is copied.
pub fn player_onset_field(index : Int32, field : Int32) -> Double {
  onset_field(index, field)
}

///|
pub fn player_onset_clear() -> Unit {
  onset_wire.reset()
}

///|
/// Onsets overwritten or left out of the rows since the last clear.
pub fn player_onset_dropped() -> Double {
  onset_wire.dropped.to_double()
}

///|
/// Record followed signal values into the signal rows while `enabled` is nonzero.
pub fn player_signal_enable(enabled : Int32) -> Unit {
  if playback_host.state is Playing(player=owner, ..) {
    owner.observe_signals(if enabled != 0 { Some(record_signal) } else { None })
  }
}

///|
/// Signal rows kept since the last clear.
pub fn player_signal_count() -> Int32 {
  signal_wire.count
}

///|
/// Read one field of a kept signal-value row.
pub fn player_signal_field(index : Int32, field : Int32) -> Double {
  signal_field(index, field)
}

///|
pub fn player_signal_clear() -> Unit {
  signal_wire.reset()
}

///|
/// Values overwritten or left out of the rows since the last clear.
pub fn player_signal_dropped() -> Double {
  signal_wire.dropped.to_double()
}
