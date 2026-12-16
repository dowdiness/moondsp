///|
/// Run Play or Pause and record its diagnostic.
fn player_command(
  command : (@player.Player) -> Unit raise @player.PlayError,
) -> Bool {
  guard playback_host.state is Playing(player=owner, ..) else {
    return fail_playback("Player is not initialized")
  }
  command(owner) catch {
    error => return fail_playback(error.message())
  }
  clear_playback_error()
  true
}

///|
/// Compile staged input and live-replace the running score.
/// Returns 0 on accept, 1 on rejection, or 2 when a restart is required.
pub fn player_update_input() -> Int32 {
  player_accept(restart=false)
}

///|
/// Compile staged input and restart playback with it.
pub fn player_restart_input() -> Bool {
  player_accept(restart=true) == 0
}

///|
/// Compile `input` for the player, cue it, then replace or restart with it. A
/// score the player cannot compile changes nothing and returns 1.
fn player_accept(restart~ : Bool) -> Int32 {
  let wire = playback_host.input.take_string()
  guard playback_host.state is Playing(player=owner, ..) else {
    return fail_update("Player is not initialized")
  }
  let wire = match wire {
    Err(message) => return fail_update(message)
    Ok(wire) => wire
  }
  let input = match
    @mini.PlaybackInput::decode_wire(wire, catalog=owner.catalog()) {
    Err(message) => return fail_update(message)
    Ok(input) => input
  }
  let playable = input.playable_within(owner.query_window()) catch {
    problem => return fail_update(problem.to_string())
  }
  let score = @player.Score::from_mini(playable) catch {
    error => return fail_update(error.message())
  }
  let cue = owner.cue(score) catch {
    error => return fail_update(error.message())
  }
  if restart {
    ignore(cue.start() catch { error => return fail_update(error.message()) })
  } else {
    cue.replace() catch {
      error => {
        playback_host.last_error = error.message()
        return if error is RestartRequired { 2 } else { 1 }
      }
    }
  }
  clear_playback_error()
  0
}

///|
pub fn player_play() -> Bool {
  player_command(owner => owner.play())
}

///|
pub fn player_pause() -> Bool {
  player_command(owner => owner.pause())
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
pub fn player_cycle_position() -> Double {
  match playback_host.state {
    Playing(player=owner, ..) => owner.cycle_position()
    NoStore | Ready(..) => 0.0
  }
}

///|
pub fn player_pending_count() -> Int32 {
  match playback_host.state {
    Playing(player=owner, ..) => owner.pending_materials()
    NoStore | Ready(..) => 0
  }
}

///|
pub fn player_skipped_count() -> Int32 {
  match playback_host.state {
    Playing(player=owner, ..) => owner.skipped_materials()
    NoStore | Ready(..) => 0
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
pub fn player_bpm() -> Double {
  match playback_host.state {
    Playing(player=owner, ..) => owner.bpm()
    NoStore | Ready(..) => 0.0
  }
}

///|
pub fn player_sample_position() -> Double {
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
