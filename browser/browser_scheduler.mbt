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
pub extend PlaybackMode with Eq::{not_equal, equal}

///|
pub extend PlaybackMode with @moonbitlang/core/debug.Debug::{to_repr}

///|
#cfg(target="wasm-gc")
#export_name("player_warm_up")
pub fn player_warm_up() -> Unit {
  @playback_host.player_warm_up(@sounds.standard())
}

///|
#export_name("player_init")
pub fn player_init(block_size : Int32) -> Bool {
  @playback_host.player_init_with_sounds(block_size, @sounds.standard())
}

///|
#export_name("player_left_sample")
pub fn player_left_sample(index : Int32) -> Double {
  @playback_host.player_left_sample(index)
}

///|
#export_name("player_right_sample")
pub fn player_right_sample(index : Int32) -> Double {
  @playback_host.player_right_sample(index)
}

///|
#export_name("player_process")
pub fn player_process() -> Bool {
  @playback_host.player_process()
}

///|
#export_name("sample_clear_name")
pub fn sample_clear_name() -> Unit {
  @playback_host.sample_clear_name()
}

///|
#export_name("sample_push_char")
pub fn sample_push_char(code : Int32) -> Unit {
  @playback_host.sample_push_char(code)
}

///|
#cfg(target="wasm-gc")
#export_name("player_connect_scores")
pub fn player_connect_scores(read : FuncRef[(Int32) -> Int32]) -> Unit {
  @playback_host.player_connect_scores(i => read(i))
}

///|
#export_name("player_pools")
pub fn player_pools() -> Int32 {
  @playback_host.scores().pools()
}

///|
#export_name("player_key_mask")
pub fn player_key_mask(i : Int32) -> UInt32 {
  @playback_host.scores().key_mask(i)
}

///|
#export_name("player_decide")
pub fn player_decide(
  slot : Int32,
  expired : Bool,
  restart : Bool,
) -> @playback_host.Publication {
  @playback_host.decide(slot, expired, restart)
}

///|
#export_name("player_base")
pub fn player_base() -> Int32 {
  @playback_host.scores().base()
}

///|
#export_name("player_grant")
pub fn player_grant() -> Int32 {
  @playback_host.scores().grant()
}

///|
#export_name("player_stop_run")
pub fn player_stop_run() -> Unit {
  @playback_host.scores().stop()
  @playback_host.player_onset_clear()
  @playback_host.player_signal_clear()
}

///|
#export_name("player_play")
pub fn player_play() -> Bool {
  @playback_host.player_play()
}

///|
#export_name("player_pause")
pub fn player_pause() -> Bool {
  @playback_host.player_pause()
}

///|
#export_name("player_state")
pub fn player_state() -> Int32 {
  @playback_host.player_state()
}

///|
/// Kind of the latest accepted score; Song includes finite and repeating songs.
/// Returns None before initialization and in Empty or Fault. This describes the
/// accepted score, not the visible draft or every currently sounding material.
/// JS/wasm-gc exports retain the constant-enum ABI: 0 none, 1 pattern, 2 song.
#export_name("player_mode")
pub fn player_mode() -> PlaybackMode {
  match @playback_host.player_mode() {
    None => None
    Some(Pattern) => Pattern
    Some(Song) => Song
  }
}

///|
/// Zero-based absolute render position in musical cycles, as a Double.
/// This is a floating-point observation, not an exact scheduling timestamp or
/// an estimate of audible position. Pause freezes it; tempo changes preserve
/// continuity. Ended retains the completed run's endpoint across source updates.
/// Returns zero before initialization and in Empty, Ready, or Fault; use
/// `player_state` to distinguish these from the beginning of a performance.
#export_name("player_cycle_position")
pub fn player_cycle_position() -> Double {
  @playback_host.player_cycle_position()
}

///|
#export_name("player_rejected_count")
pub fn player_rejected_count() -> Int32 {
  @playback_host.player_rejected_count()
}

///|
#export_name("player_error_length")
pub fn player_error_length() -> Int32 {
  @playback_host.player_error_length()
}

///|
#export_name("player_error_char")
pub fn player_error_char(i : Int32) -> Int32 {
  @playback_host.player_error_char(i)
}

///|
/// Set the player's output gain and return true when it lies in 0..1 and the
/// player is initialized; otherwise keep the gain and return false.
#export_name("player_set_gain")
pub fn player_set_gain(gain : Double) -> Bool {
  @playback_host.player_set_gain(gain)
}

///|
#export_name("player_bpm")
pub fn player_bpm() -> Double {
  @playback_host.player_bpm()
}

///|
#export_name("player_sample_position")
pub fn player_sample_position() -> Double {
  @playback_host.player_sample_position()
}

///|
/// Enable actual-onset observation (1) or disable it (0).
#export_name("player_onset_enable")
pub fn player_onset_enable(enabled : Int32) -> Unit {
  @playback_host.player_onset_enable(enabled)
}

///|
#export_name("player_onset_count")
pub fn player_onset_count() -> Int32 {
  @playback_host.player_onset_count()
}

///|
/// Read a zero-based field from the chronological scheduler-route rows.
#export_name("player_onset_field")
pub fn player_onset_field(index : Int32, field : Int32) -> Double {
  @playback_host.player_onset_field(index, field)
}

///|
#export_name("player_onset_clear")
pub fn player_onset_clear() -> Unit {
  @playback_host.player_onset_clear()
}

///|
#export_name("player_onset_dropped")
pub fn player_onset_dropped() -> Double {
  @playback_host.player_onset_dropped()
}

///|
/// Make the sample store, 32 MiB, with the bank's generated samples. Call it
/// before the first `process()`: it takes 15–20 ms (ADR-0026 Decision 6).
#export_name("sample_store_init")
pub fn sample_store_init(sample_rate : Double) -> Bool {
  @playback_host.sample_store_init(sample_rate, (store, rate) => {
    @sounds.load_generated(store, rate)
  })
}

///|
/// Stage one name from the input buffer. Index zero starts a local layout.
#export_name("sample_layout_stage")
pub fn sample_layout_stage(index : Int32, root : Double) -> Bool {
  @playback_host.sample_layout_stage(index, root)
}

///|
#export_name("sample_layout_commit")
pub fn sample_layout_commit(count : Int32) -> Bool {
  @playback_host.sample_layout_commit(count)
}

///|
#export_name("sample_bank_capacity")
pub fn sample_bank_capacity() -> Int32 {
  @playback_host.SAMPLE_ENTRIES
}

///|
/// The number of samples in the built-in bank.
#export_name("sample_bank_count")
pub fn sample_bank_count() -> Int32 {
  @playback_host.sample_bank_count()
}

///|
/// The UTF-16 length of bank sample `entry`'s name, 0 outside the bank.
#export_name("sample_bank_name_length")
pub fn sample_bank_name_length(entry : Int32) -> Int32 {
  @playback_host.sample_bank_name(entry).length()
}

///|
/// UTF-16 code unit `index` of bank sample `entry`'s name.
#export_name("sample_bank_name_char")
pub fn sample_bank_name_char(entry : Int32, index : Int32) -> Int32 {
  let name = @playback_host.sample_bank_name(entry)
  if index >= 0 && index < name.length() {
    name.code_unit_at(index).to_int()
  } else {
    0
  }
}

///|
/// Reserve a factory recording's first load. Same codes as sample_load_begin.
#export_name("sample_reserve")
pub fn sample_reserve(slot : Int32, frames : Int32, channels : Int32) -> Int32 {
  @playback_host.sample_reserve(slot, frames, channels)
}

///|
/// Begin loading `frames` mono (1) or stereo (2) frames into `slot`. Returns 0,
/// or what refused it: 1 the sample number, 2 the length or width, 3 the store's
/// memory, 4 no store.
#export_name("sample_load_begin")
pub fn sample_load_begin(
  slot : Int32,
  frames : Int32,
  channels : Int32,
) -> Int32 {
  @playback_host.sample_load_begin(slot, frames, channels)
}

///|
/// Append one scalar (interleaved L/R for stereo). Returns 0, or what
/// refused it: 1 nothing being loaded, 2 waveform already full, 3
/// a non-finite value, 4 no store. A refusal cancels the load.
#export_name("sample_load_append")
pub fn sample_load_append(value : Float) -> Int32 {
  @playback_host.sample_load_append(value)
}

///|
/// Finish loading the waveform. Returns false if absent or incomplete.
#export_name("sample_load_commit")
pub fn sample_load_commit() -> Bool {
  @playback_host.sample_load_commit()
}

///|
/// Whether sample number `entry` has a waveform.
#export_name("sample_loaded")
pub fn sample_loaded(entry : Int32) -> Bool {
  @playback_host.sample_loaded(entry)
}

///|
/// Enable recording of the values sounding notes follow from authored signals.
#export_name("player_signal_enable")
pub fn player_signal_enable(enabled : Int32) -> Unit {
  @playback_host.player_signal_enable(enabled)
}

///|
#export_name("player_signal_count")
pub fn player_signal_count() -> Int32 {
  @playback_host.player_signal_count()
}

///|
/// Read a zero-based field of a signal-value row: sample, source epoch,
/// source serial, material time in cycles, value.
#export_name("player_signal_field")
pub fn player_signal_field(index : Int32, field : Int32) -> Double {
  @playback_host.player_signal_field(index, field)
}

///|
#export_name("player_signal_clear")
pub fn player_signal_clear() -> Unit {
  @playback_host.player_signal_clear()
}

///|
#export_name("player_signal_dropped")
pub fn player_signal_dropped() -> Double {
  @playback_host.player_signal_dropped()
}
