///|
/// Run Play or Pause and record its diagnostic: 0 on success, otherwise 1.
fn player_command(
  command : (@player.Player) -> Unit raise @player.PlayError,
) -> Int32 {
  guard host.val is Playing(player=owner, ..) else {
    return set_scheduler_parse_error("Player is not initialized")
  }
  command(owner) catch {
    error => {
      ignore(set_scheduler_parse_error(error.message()))
      return 1
    }
  }
  set_scheduler_parse_success()
}

///|
fn take_playback_input() -> Result[@mini.PlaybackInput, String] {
  let result = if playback_input_overflow.val {
    Err("playback input exceeds 2097152 UTF-16 code units")
  } else {
    match input_chars_to_string(playback_input_chars) {
      Err(message) => Err(message)
      Ok(wire) => @mini.PlaybackInput::decode_wire(wire)
    }
  }
  playback_input_chars.clear()
  playback_input_overflow.val = false
  result
}

///|
pub fn player_update_input() -> Int32 {
  match take_playback_input() {
    Err(message) => set_scheduler_parse_error(message)
    Ok(input) => player_accept(input, restart=false)
  }
}

///|
pub fn player_restart_input() -> Int32 {
  match take_playback_input() {
    Err(message) => set_scheduler_parse_error(message)
    Ok(input) => player_accept(input, restart=true)
  }
}

///|
/// Compile `input` for the player, then accept it by update or restart. A
/// score the player cannot compile changes nothing and returns 1.
fn player_accept(input : @mini.PlaybackInput, restart~ : Bool) -> Int32 {
  guard host.val is Playing(player=owner, ..) else {
    return set_scheduler_parse_error("Player is not initialized")
  }
  let playable = input.playable_within(owner.query_window()) catch {
    problem => return set_scheduler_parse_error(problem.to_string())
  }
  let score = @player.Score::from_mini(playable) catch {
    _ => return set_scheduler_parse_error(@player.tempo_out_of_range_message())
  }
  if restart {
    let cue = owner.cue(score) catch {
      error => return set_scheduler_parse_error(error.message())
    }
    ignore(
      cue.start() catch {
        error => return set_scheduler_parse_error(error.message())
      },
    )
  } else {
    owner.update(score) catch {
      error => {
        ignore(set_scheduler_parse_error(error.message()))
        return if error is RestartRequired { 2 } else { 1 }
      }
    }
  }
  set_scheduler_parse_success()
}

///|
pub fn player_play() -> Int32 {
  player_command(owner => owner.play())
}

///|
pub fn player_pause() -> Int32 {
  player_command(owner => owner.pause())
}

///|
pub fn player_state() -> Int32 {
  match host.val {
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
  match host.val {
    Playing(player=owner, ..) => owner.mode()
    NoStore | Ready(..) => None
  }
}

///|
pub fn scheduler_cycle_position() -> Double {
  match host.val {
    Playing(player=owner, ..) => owner.cycle_position()
    NoStore | Ready(..) => 0.0
  }
}

///|
pub fn player_pending_count() -> Int32 {
  match host.val {
    Playing(player=owner, ..) => owner.pending_materials()
    NoStore | Ready(..) => 0
  }
}

///|
pub fn player_skipped_count() -> Int32 {
  match host.val {
    Playing(player=owner, ..) => owner.skipped_materials()
    NoStore | Ready(..) => 0
  }
}

///|
pub fn player_rejected_count() -> Int32 {
  match host.val {
    Playing(player=owner, ..) => owner.rejected_notes()
    NoStore | Ready(..) => 0
  }
}

///|
pub fn scheduler_bpm() -> Double {
  match host.val {
    Playing(player=owner, ..) => owner.bpm()
    NoStore | Ready(..) => 0.0
  }
}

///|
pub fn scheduler_sample_position() -> Double {
  match host.val {
    Playing(player=owner, ..) => owner.sample_position()
    NoStore | Ready(..) => 0.0
  }
}

///|
/// Record tracked onsets into the onset rows while `enabled` is 1.
pub fn player_onset_enable(enabled : Int32) -> Unit {
  if host.val is Playing(player=owner, ..) {
    owner.observe_onsets(if enabled == 1 { Some(record_onset) } else { None })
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
/// Record followed signal values into the signal rows while `enabled` is 1.
pub fn player_signal_enable(enabled : Int32) -> Unit {
  if host.val is Playing(player=owner, ..) {
    owner.observe_signals(if enabled == 1 { Some(record_signal) } else { None })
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
