///|
priv enum HostState {
  NoStore
  Ready(samples~ : @moondsp.SampleStore, rate~ : @moondsp.SampleRate)
  Playing(
    samples~ : @moondsp.SampleStore,
    rate~ : @moondsp.SampleRate,
    player~ : @player.Player,
    left~ : @moondsp.AudioBuffer,
    right~ : @moondsp.AudioBuffer,
  )
}

///|
let host : @ref.Ref[HostState] = Ref(NoStore)

///|
/// Make the browser's player, whose drums, instruments and samples sound as
/// `sounds` says.
pub fn init_scheduler_graph_with_sounds(
  block_size : Int32,
  sounds : @player.Sounds,
) -> Bool {
  let (samples, rate) = match host.val {
    NoStore => return false
    Ready(samples~, rate~) | Playing(samples~, rate~, ..) => (samples, rate)
  }
  reset_scheduler_graph()
  let player = @player.Player(
    @moondsp.DspContext(sample_rate=rate, block_size~, samples~),
    sounds,
  ) catch {
    _ => return false
  }
  host.val = Playing(
    samples~,
    rate~,
    player~,
    left=@moondsp.AudioBuffer::filled(block_size),
    right=@moondsp.AudioBuffer::filled(block_size),
  )
  true
}

///|
pub fn reset_scheduler_graph() -> Unit {
  if host.val is Playing(samples~, rate~, ..) {
    host.val = Ready(samples~, rate~)
  }
  playback_input_chars.clear()
  onset_wire.reset()
  signal_wire.reset()
}

///|
fn checked_sample(index : Int32, buffer : @moondsp.AudioBuffer) -> Double {
  guard index >= 0 && index < buffer.length() else { return 0.0 }
  buffer.get(index)
}

///|
pub fn scheduler_left_sample(index : Int32) -> Double {
  match host.val {
    Playing(left~, ..) => checked_sample(index, left)
    NoStore | Ready(..) => 0.0
  }
}

///|
pub fn scheduler_right_sample(index : Int32) -> Double {
  match host.val {
    Playing(right~, ..) => checked_sample(index, right)
    NoStore | Ready(..) => 0.0
  }
}

///|
pub fn process_scheduler_block() -> Bool {
  guard host.val is Playing(player~, left~, right~, ..) else {
    ignore(set_scheduler_parse_error("Player is not initialized"))
    return false
  }
  match player.process(left, right) {
    None => true
    Some(error) => {
      ignore(set_scheduler_parse_error(error.message()))
      false
    }
  }
}

///|
const SCHEDULER_PARSE_STATUS_OK : Int32 = 0

///|
const SCHEDULER_PARSE_STATUS_ERROR : Int32 = 1

///|
let sched_last_error : @ref.Ref[String] = Ref("")

///|
fn set_scheduler_parse_success() -> Int32 {
  sched_last_error.val = ""
  SCHEDULER_PARSE_STATUS_OK
}

///|
fn set_scheduler_parse_error(message : String) -> Int32 {
  sched_last_error.val = message
  SCHEDULER_PARSE_STATUS_ERROR
}

///|
const MAX_PLAYBACK_INPUT_CODE_UNITS : Int32 = 2097152

///|
let playback_input_chars : Array[Int32] = []

///|
let playback_input_overflow : @ref.Ref[Bool] = Ref(false)

///|
fn input_chars_to_string(chars : Array[Int32]) -> Result[String, String] {
  let buf = StringBuilder()
  let mut i = 0
  while i < chars.length() {
    let code = chars[i]
    guard code >= 0 && code <= 0xffff else {
      return Err("invalid UTF-16 code unit")
    }
    if code >= 0xd800 && code <= 0xdbff {
      guard i + 1 < chars.length() else {
        return Err("invalid UTF-16 surrogate pair")
      }
      let next = chars[i + 1]
      guard next >= 0xdc00 && next <= 0xdfff else {
        return Err("invalid UTF-16 surrogate pair")
      }
      buf.write_char(code.unsafe_to_char())
      buf.write_char(next.unsafe_to_char())
      i += 2
    } else {
      guard code < 0xdc00 || code > 0xdfff else {
        return Err("invalid UTF-16 surrogate pair")
      }
      buf.write_char(code.unsafe_to_char())
      i += 1
    }
  }
  Ok(buf.to_string())
}

///|
pub fn clear_playback_input() -> Unit {
  playback_input_chars.clear()
  playback_input_overflow.val = false
}

///|
pub fn push_playback_char(code : Int32) -> Unit {
  if code < 0 ||
    code > 0xffff ||
    playback_input_chars.length() >= MAX_PLAYBACK_INPUT_CODE_UNITS {
    playback_input_overflow.val = true
  } else {
    playback_input_chars.push(code)
  }
}

///|
pub fn get_playback_error() -> String {
  sched_last_error.val
}

///|
pub fn get_playback_error_length() -> Int32 {
  sched_last_error.val.length()
}

///|
pub fn get_playback_error_char(i : Int32) -> Int32 {
  let s = sched_last_error.val
  if i < 0 || i >= s.length() {
    0
  } else {
    s[i].to_int()
  }
}

///|
pub fn set_scheduler_bpm(bpm : Double) -> Int32 {
  guard host.val is Playing(player=owner, ..) else {
    return set_scheduler_parse_error("Player is not initialized")
  }
  let tempo = @player.Tempo(bpm) catch {
    error => return set_scheduler_parse_error(error.message())
  }
  owner.set_tempo(tempo) catch {
    error => return set_scheduler_parse_error(error.message())
  }
  set_scheduler_parse_success()
}

///|
pub fn set_scheduler_gain(gain : Double) -> Unit {
  if host.val is Playing(player~, ..) {
    player.set_gain(gain)
  }
}
