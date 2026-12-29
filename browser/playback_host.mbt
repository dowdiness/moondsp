///|
/// Kind of the latest accepted score, independent of the visible draft.
/// Constant-enum ABI values are None = 0, Pattern = 1, Song = 2.
/// Keep the constructor order stable for JS/wasm-gc callers.
#derive(Eq, Debug)
pub(all) enum PlaybackMode {
  None
  Pattern
  Song
}

///|
#export_name("player_init")
pub fn player_init(block_size : Int32) -> Bool {
  player_init_with_sounds(block_size, @sounds.standard())
}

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
    /// What the player was made with.
    bank~ : @sound_bank.Sounds,
    /// The same with the sounds that were written above the score.
    mut sounds~ : @sound_bank.Sounds,
    /// The score that was taken last.
    mut cue~ : @player.Cue?,
    layout~ : @sound.CatalogBuffer,
  )
}

///|
fn HostState::player(self : HostState) -> @player.Player? {
  match self {
    Playing(player~, ..) => Some(player)
    NoStore | Ready(..) => None
  }
}

///|
fn HostState::store(self : HostState) -> @moondsp.SampleStore? {
  match self {
    NoStore => None
    Ready(samples~, ..) | Playing(samples~, ..) => Some(samples)
  }
}

///|
fn HostState::layout(self : HostState) -> @sound.CatalogBuffer? {
  match self {
    NoStore => None
    Ready(layout~, ..) | Playing(layout~, ..) => Some(layout)
  }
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
fn Utf16InputBuffer::Utf16InputBuffer() -> Utf16InputBuffer {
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
  input: Utf16InputBuffer(),
}

///|
/// Make the browser's player, whose drums, instruments and samples sound as
/// `sounds` says.
fn player_init_with_sounds(
  block_size : Int32,
  sounds : @sound_bank.Sounds,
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
    missing_samples=Silent,
  ) catch {
    _ => return false
  }
  playback_host.state = Playing(
    samples~,
    rate~,
    player~,
    bank=sounds,
    sounds~,
    layout~,
    cue=None,
  )
  true
}

///|
fn player_reset() -> Unit {
  if playback_host.state is Playing(samples~, rate~, layout~, ..) {
    playback_host.state = Ready(samples~, rate~, layout~)
  }
  sample_clear_name()
  playback_host.last_error = ""
  onset_wire.reset()
  signal_wire.reset()
}

///|
fn player_output_sample(index : Int32, right~ : Bool) -> Double {
  guard playback_host.state.player() is Some(player) &&
    index >= 0 &&
    index < player.block_size() else {
    return 0.0
  }
  let view = if right { player.output().right } else { player.output().left }
  view[index].to_double()
}

///|
#export_name("player_left_sample")
pub fn player_left_sample(index : Int32) -> Double {
  player_output_sample(index, right=false)
}

///|
#export_name("player_right_sample")
pub fn player_right_sample(index : Int32) -> Double {
  player_output_sample(index, right=true)
}

///|
#export_name("player_process")
pub fn player_process() -> Bool {
  guard playback_host.state.player() is Some(player) else {
    return fail_playback("Player is not initialized")
  }
  match player.process() {
    None => true
    Some(error) => fail_playback("\{error}")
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
#export_name("sample_clear_name")
pub fn sample_clear_name() -> Unit {
  playback_host.input.clear()
}

///|
#export_name("sample_push_char")
pub fn sample_push_char(code : Int32) -> Unit {
  playback_host.input.push(code)
}

///|
#export_name("player_error_length")
pub fn player_error_length() -> Int32 {
  playback_host.last_error.length()
}

///|
#export_name("player_error_char")
pub fn player_error_char(i : Int32) -> Int32 {
  playback_host.last_error.get(i).map_or(0, UInt16::to_int)
}

///|
#export_name("player_set_gain")
pub fn player_set_gain(gain : Double) -> Bool {
  playback_host.state.player() is Some(player) && player.set_gain(gain)
}
