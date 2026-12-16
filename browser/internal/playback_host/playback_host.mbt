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
    mut scores~ : @player.ScoreChannel?,
    layout~ : @sound.CatalogBuffer,
  )
}

///|
/// Staging buffer for UTF-16 code units pushed from JS via `sample_push_char`.
/// Once an invalid code unit or capacity overflow occurs, `invalid` stays set and
/// further appends are ignored until `clear()` is called.
priv struct Utf16InputBuffer {
  chars : Array[Int32]
  mut invalid : Bool
}

///|
fn Utf16InputBuffer::new() -> Utf16InputBuffer {
  { chars: Array(capacity=64), invalid: false, }
}

///|
fn Utf16InputBuffer::clear(self : Utf16InputBuffer) -> Unit {
  self.chars.clear()
  self.invalid = false
}

///|
fn Utf16InputBuffer::push(self : Utf16InputBuffer, code : Int32) -> Unit {
  guard !self.invalid else { return }
  if code < 0 ||
    code > 0xffff ||
    self.chars.length() >= MAX_SAMPLE_NAME_CODE_UNITS {
    self.invalid = true
  } else {
    self.chars.push(code)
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
pub fn player_init_with_sounds(
  block_size : Int32,
  sounds : @player.Sounds,
) -> Bool {
  let (samples, rate, layout) = match playback_host.state {
    NoStore => return false
    Ready(samples~, rate~, layout~) | Playing(samples~, rate~, layout~, ..) =>
      (samples, rate, layout)
  }
  player_reset()
  let player = @player.Player(
    @moondsp.DspContext(sample_rate=rate, block_size~, samples~),
    sounds,
    catalog=layout,
  ) catch {
    _ => return false
  }
  playback_host.state = Playing(samples~, rate~, player~, layout~, scores=None)
  true
}

///|
pub fn player_reset() -> Unit {
  if playback_host.state is Playing(samples~, rate~, layout~, ..) {
    playback_host.state = Ready(samples~, rate~, layout~)
  }
  sample_clear_name()
  playback_host.last_error = ""
  onset_wire.reset()
  signal_wire.reset()
}

///|
pub fn player_left_sample(index : Int32) -> Double {
  match playback_host.state {
    Playing(player~, ..) if index >= 0 && index < player.block_size() =>
      player.output().left()[index].to_double()
    _ => 0.0
  }
}

///|
pub fn player_right_sample(index : Int32) -> Double {
  match playback_host.state {
    Playing(player~, ..) if index >= 0 && index < player.block_size() =>
      player.output().right()[index].to_double()
    _ => 0.0
  }
}

///|
pub fn player_process() -> Bool {
  guard playback_host.state is Playing(player~, ..) else {
    return fail_playback("Player is not initialized")
  }
  match player.process() {
    None => true
    Some(error) => fail_playback(error.message())
  }
}

///|
fn clear_playback_error() -> Unit {
  playback_host.last_error = ""
}

///|
fn fail_playback(message : String) -> Bool {
  playback_host.last_error = message
  false
}

///|
const MAX_SAMPLE_NAME_CODE_UNITS : Int32 = 256

///|
pub fn sample_clear_name() -> Unit {
  playback_host.input.clear()
}

///|
pub fn sample_push_char(code : Int32) -> Unit {
  playback_host.input.push(code)
}

///|
pub fn player_error_length() -> Int32 {
  playback_host.last_error.length()
}

///|
pub fn player_error_char(i : Int32) -> Int32 {
  playback_host.last_error.get(i).map_or(0, UInt16::to_int)
}

///|
pub fn player_set_gain(gain : Double) -> Bool {
  playback_host.state is Playing(player~, ..) && player.set_gain(gain)
}
