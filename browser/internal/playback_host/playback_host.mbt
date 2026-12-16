///|
priv enum HostState {
  NoStore
  Ready(
    samples~ : @moondsp.SampleStore,
    rate~ : @moondsp.SampleRate,
    layout~ : @sound.CatalogBuffer,
  )
  Playing(
    samples~ : @moondsp.SampleStore,
    rate~ : @moondsp.SampleRate,
    player~ : @player.Player,
    layout~ : @sound.CatalogBuffer,
  )
}

///|
priv enum InputBufferError {
  InvalidCodeUnit
  Overflow
}

///|
/// Staging buffer for UTF-16 code units pushed from JS via `push_playback_char`.
/// Once an invalid code unit or capacity overflow occurs, `error` stays set and
/// further appends are ignored until `clear()` is called.
priv struct Utf16InputBuffer {
  chars : Array[Int32]
  mut error : InputBufferError?
}

///|
fn Utf16InputBuffer::new() -> Utf16InputBuffer {
  { chars: Array(capacity=64), error: None, }
}

///|
fn Utf16InputBuffer::clear(self : Utf16InputBuffer) -> Unit {
  self.chars.clear()
  self.error = None
}

///|
fn Utf16InputBuffer::push(self : Utf16InputBuffer, code : Int32) -> Unit {
  guard self.error is None else { return }
  if code < 0 || code > 0xffff {
    self.error = Some(InvalidCodeUnit)
  } else if self.chars.length() >= MAX_PLAYBACK_INPUT_CODE_UNITS {
    self.error = Some(Overflow)
  } else {
    self.chars.push(code)
  }
}

///|
fn Utf16InputBuffer::take_string(
  self : Utf16InputBuffer,
) -> Result[String, String] {
  defer self.clear()
  match self.error {
    Some(InvalidCodeUnit) => return Err("invalid UTF-16 code unit")
    Some(Overflow) =>
      return Err("playback input exceeds 2097152 UTF-16 code units")
    None => ()
  }
  let buf = StringBuilder()
  for rest = self.chars[:] {
    match rest {
      [] => break Ok(buf.to_string())
      [code, next, .. tail] if code is (0xd800..<=0xdbff) &&
        next is (0xdc00..<=0xdfff) => {
        let scalar = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00)
        buf.write_char(scalar.to_char().unwrap())
        continue tail
      }
      [code, .. tail] => {
        guard code.to_char() is Some(ch) else {
          break Err("invalid UTF-16 surrogate pair")
        }
        buf.write_char(ch)
        continue tail
      }
    }
  }
}

///|
priv struct PlaybackHost {
  mut state : HostState
  mut last_error : String
  input : Utf16InputBuffer
}

///|
let playback_host : PlaybackHost = {
  state: NoStore,
  last_error: "",
  input: Utf16InputBuffer::new(),
}

///|
/// Make the browser's player, whose drums, instruments and samples sound as
/// `sounds` says.
pub fn init_scheduler_graph_with_sounds(
  block_size : Int32,
  sounds : @player.Sounds,
) -> Bool {
  let (samples, rate, layout) = match playback_host.state {
    NoStore => return false
    Ready(samples~, rate~, layout~) | Playing(samples~, rate~, layout~, ..) =>
      (samples, rate, layout)
  }
  reset_scheduler_graph()
  let player = @player.Player(
    @moondsp.DspContext(sample_rate=rate, block_size~, samples~),
    sounds,
    catalog=layout,
  ) catch {
    _ => return false
  }
  playback_host.state = Playing(samples~, rate~, player~, layout~)
  true
}

///|
pub fn reset_scheduler_graph() -> Unit {
  if playback_host.state is Playing(samples~, rate~, layout~, ..) {
    playback_host.state = Ready(samples~, rate~, layout~)
  }
  clear_playback_input()
  playback_host.last_error = ""
  onset_wire.reset()
  signal_wire.reset()
}

///|
pub fn scheduler_left_sample(index : Int32) -> Double {
  match playback_host.state {
    Playing(player~, ..) if index >= 0 && index < player.block_size() =>
      player.output().left()[index].to_double()
    _ => 0.0
  }
}

///|
pub fn scheduler_right_sample(index : Int32) -> Double {
  match playback_host.state {
    Playing(player~, ..) if index >= 0 && index < player.block_size() =>
      player.output().right()[index].to_double()
    _ => 0.0
  }
}

///|
pub fn process_scheduler_block() -> Bool {
  guard playback_host.state is Playing(player~, ..) else {
    ignore(set_scheduler_parse_error("Player is not initialized"))
    return false
  }
  match player.process() {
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
fn set_scheduler_parse_success() -> Int32 {
  playback_host.last_error = ""
  SCHEDULER_PARSE_STATUS_OK
}

///|
fn set_scheduler_parse_error(message : String) -> Int32 {
  playback_host.last_error = message
  SCHEDULER_PARSE_STATUS_ERROR
}

///|
const MAX_PLAYBACK_INPUT_CODE_UNITS : Int32 = 2097152

///|
pub fn clear_playback_input() -> Unit {
  playback_host.input.clear()
}

///|
pub fn push_playback_char(code : Int32) -> Unit {
  playback_host.input.push(code)
}

///|
pub fn get_playback_error() -> String {
  playback_host.last_error
}

///|
pub fn get_playback_error_length() -> Int32 {
  playback_host.last_error.length()
}

///|
pub fn get_playback_error_char(i : Int32) -> Int32 {
  playback_host.last_error.get(i).map_or(0, UInt16::to_int)
}

///|
pub fn set_scheduler_bpm(bpm : Double) -> Int32 {
  guard playback_host.state is Playing(player=owner, ..) else {
    return set_scheduler_parse_error("Player is not initialized")
  }
  let tempo = @transport.Tempo(bpm) catch {
    error => return set_scheduler_parse_error(error.message())
  }
  owner.set_tempo(tempo) catch {
    error => return set_scheduler_parse_error(error.message())
  }
  set_scheduler_parse_success()
}

///|
pub fn set_scheduler_gain(gain : Double) -> Bool {
  playback_host.state is Playing(player~, ..) && player.set_gain(gain)
}
