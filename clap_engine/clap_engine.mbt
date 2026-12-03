///|
/// Parameter id for the final plugin-output gain.
pub const CLAP_PARAM_MASTER_GAIN : Int32 = 0

///|
/// Parameter id for per-voice oscillator/envelope gain.
pub const CLAP_PARAM_VOICE_GAIN : Int32 = 1

///|
/// Parameter id for the low-pass cutoff in Hz.
pub const CLAP_PARAM_CUTOFF_HZ : Int32 = 2

///|
/// Parameter id for the low-pass resonance/Q value.
pub const CLAP_PARAM_RESONANCE : Int32 = 3

///|
/// Parameter id for per-voice stereo pan in the range [-1, 1].
pub const CLAP_PARAM_PAN : Int32 = 4

///|
const NOTE_NODE_NAME : String = "note"

///|
const FILTER_NODE_NAME : String = "filter"

///|
const GAIN_NODE_NAME : String = "gain"

///|
const ENVELOPE_NODE_NAME : String = "env"

///|
const DEFAULT_SAMPLE_RATE : Double = 48000.0

///|
const MIN_SAFE_SAMPLE_RATE : Double = 8000.0

///|
const DEFAULT_MAX_BLOCK_SIZE : Int32 = 128

///|
const DEFAULT_MAX_VOICES : Int32 = 32

///|
const DEFAULT_MASTER_GAIN : Double = 0.8

///|
const DEFAULT_VOICE_GAIN : Double = 0.25

///|
const DEFAULT_CUTOFF_HZ : Double = 1600.0

///|
const DEFAULT_RESONANCE : Double = 0.707

///|
const DEFAULT_PAN : Double = 0.0

///|
#derive(Eq, Debug)
pub(all) suberror ClapEngineError {
  InvalidSampleRate
  InvalidMaxBlockSize
  InvalidMaxVoices
  PoolInitFailed(@moondsp.VoicePoolError)
}

///|
pub extend ClapEngineError with Eq::{not_equal, equal}

///|
pub extend ClapEngineError with @moonbitlang/core/debug.Debug::{to_repr}

///|
pub impl Show for ClapEngineError with fn output(self, logger) {
  logger.write_string(@debug.to_string(self))
}

///|
pub extend ClapEngineError with Show::{to_string, output}

///|
/// Native-host-facing synth engine state for an initial CLAP instrument.
///
/// The CLAP C shim should allocate one instance during plugin activation,
/// call note/parameter methods from CLAP events, call `process` for each audio
/// block, then copy `left_sample`/`right_sample` into the host's output ports.
pub struct ClapSynthEngine {
  priv sample_rate : Double
  priv max_block_size : Int32
  priv pool : @moondsp.VoicePool
  priv left : @moondsp.AudioBuffer
  priv right : @moondsp.AudioBuffer
  priv render_contexts : FixedArray[@moondsp.DspContext]
  priv active_notes : ActiveNoteTable
  priv mut last_frame_count : Int32
  /// Each host parameter's sanitized value, indexed by parameter id. The voice
  /// parameters are buses: every sounding voice follows them, including its
  /// release tail (ADR-0019 Decision 1). Master gain scales the output.
  priv params : FixedArray[Double]
  /// The controls of the next note, over `params`.
  priv note : ClapNote
  /// What the last note started: its voice's handle.
  priv started : @moondsp.NoteStart
  /// Frames rendered since activation: the time voices read their buses at.
  priv mut rendered_frames : Int64
}

///|
/// A note's controls: its MIDI key and velocity, and the voice buses at their
/// current host values, each with a reader made once at activation, so
/// starting a note allocates nothing.
priv struct ClapNote {
  mut key : Double
  /// The note's velocity, from 0 to 1, which sets its voice-frame gain.
  mut velocity : Double
  params : FixedArray[Double]
  gain : ((Int64, Int64) -> @moondsp.ControlValue)?
  cutoff : ((Int64, Int64) -> @moondsp.ControlValue)?
  resonance : ((Int64, Int64) -> @moondsp.ControlValue)?
  pan : ((Int64, Int64) -> @moondsp.ControlValue)?
}

///|
fn ClapNote::ClapNote(params : FixedArray[Double]) -> ClapNote {
  let bus = (id : Int32) => {
    Some((_ : Int64, _ : Int64) => @moondsp.ControlValue::of(params[id]))
  }
  {
    key: 0.0,
    velocity: 0.0,
    params,
    gain: bus(CLAP_PARAM_VOICE_GAIN),
    cutoff: bus(CLAP_PARAM_CUTOFF_HZ),
    resonance: bus(CLAP_PARAM_RESONANCE),
    pan: bus(CLAP_PARAM_PAN),
  }
}

///|
/// The parameter id of the bus `key` reads, or -1.
fn bus_id(key : @moondsp.Control) -> Int32 {
  match key {
    Gain => CLAP_PARAM_VOICE_GAIN
    Lpf => CLAP_PARAM_CUTOFF_HZ
    LpfResonance => CLAP_PARAM_RESONANCE
    Pan => CLAP_PARAM_PAN
    _ => -1
  }
}

///|
impl @moondsp.ControlSource for ClapNote with fn value(self, key) {
  match key {
    Note => @moondsp.ControlValue::of(self.key)
    Velocity => @moondsp.ControlValue::of(self.velocity)
    _ => {
      let id = bus_id(key)
      if id >= 0 {
        @moondsp.ControlValue::of(self.params[id])
      } else {
        @moondsp.ControlValue::absent()
      }
    }
  }
}

///|
impl @moondsp.ControlSource for ClapNote with fn reader(self, key) {
  match key {
    Gain => self.gain
    Lpf => self.cutoff
    LpfResonance => self.resonance
    Pan => self.pan
    _ => None
  }
}

///|
/// Fixed-capacity active-note index for the CLAP callback path.
///
/// WHY parallel FixedArrays instead of Map: note-on/note-off and automation run
/// inside `process`, so active-note tracking must not allocate or resize.
priv struct ActiveNoteTable {
  used : FixedArray[Bool]
  map_keys : FixedArray[Int32]
  keys : FixedArray[Int32]
  handles : FixedArray[@moondsp.VoiceHandle]
  mut count : Int32
}

///|
fn ActiveNoteTable::ActiveNoteTable(capacity : Int32) -> ActiveNoteTable {
  {
    used: FixedArray::make(capacity, false),
    map_keys: FixedArray::make(capacity, 0),
    keys: FixedArray::make(capacity, -1),
    handles: FixedArray::make(
      capacity,
      @moondsp.VoiceHandle::from_parts(slot=-1, generation=-1),
    ),
    count: 0,
  }
}

///|
fn ActiveNoteTable::is_used(self : ActiveNoteTable, index : Int32) -> Bool {
  self.used[index]
}

///|
fn ActiveNoteTable::key_at(self : ActiveNoteTable, index : Int32) -> Int32 {
  self.keys[index]
}

///|
fn ActiveNoteTable::handle_at(
  self : ActiveNoteTable,
  index : Int32,
) -> @moondsp.VoiceHandle {
  self.handles[index]
}

///|
fn ActiveNoteTable::index_for_map_key(
  self : ActiveNoteTable,
  map_key : Int32,
) -> Int32? {
  for index in 0..<self.used.length() {
    if self.used[index] && self.map_keys[index] == map_key {
      return Some(index)
    }
  }
  None
}

///|
fn ActiveNoteTable::find_by_key(self : ActiveNoteTable, key : Int32) -> Int32? {
  for index in 0..<self.used.length() {
    if self.used[index] && self.keys[index] == key {
      return Some(index)
    }
  }
  None
}

///|
fn ActiveNoteTable::clear_index(self : ActiveNoteTable, index : Int32) -> Unit {
  if self.used[index] {
    self.used[index] = false
    self.count = self.count - 1
  }
}

///|
fn ActiveNoteTable::clear_all(self : ActiveNoteTable) -> Unit {
  self.used.fill(false)
  self.count = 0
}

///|
fn ActiveNoteTable::remove_for_slot(
  self : ActiveNoteTable,
  slot : Int32,
) -> Unit {
  for index in 0..<self.used.length() {
    if self.used[index] && self.handles[index].slot() == slot {
      self.clear_index(index)
    }
  }
}

///|
fn ActiveNoteTable::store_handle(
  self : ActiveNoteTable,
  map_key : Int32,
  key : Int32,
  handle : @moondsp.VoiceHandle,
) -> Unit {
  let slot = handle.slot()
  self.remove_for_slot(slot)
  for index in 0..<self.used.length() {
    if !self.used[index] {
      self.used[index] = true
      self.map_keys[index] = map_key
      self.keys[index] = key
      self.handles[index] = handle
      self.count = self.count + 1
      return
    }
  }
}

///|
/// Default subtractive synth graph used by the CLAP MVP. Its names and wiring
/// are literals, so building it cannot fail.
pub fn default_synth_template() -> @moondsp.GraphDocument {
  @moondsp.GraphDocument::of([
    (NOTE_NODE_NAME, @moondsp.DspNode::constant(440.0)),
    (
      "osc",
      @moondsp.DspNode::oscillator_from(NOTE_NODE_NAME, @moondsp.Waveform::Saw),
    ),
    (
      ENVELOPE_NODE_NAME,
      @moondsp.DspNode::adsr(
        attack=0.002,
        decay=0.08,
        sustain=0.7,
        release=0.12,
      ),
    ),
    (
      FILTER_NODE_NAME,
      @moondsp.DspNode::biquad(
        input="osc",
        mode=@moondsp.BiquadMode::LowPass,
        cutoff_hz=DEFAULT_CUTOFF_HZ,
        q=DEFAULT_RESONANCE,
      ),
    ),
    (
      GAIN_NODE_NAME,
      @moondsp.DspNode::envelope_gain(
        input=FILTER_NODE_NAME,
        envelope=ENVELOPE_NODE_NAME,
        amount=1.0,
      ),
    ),
    ("out", @moondsp.DspNode::output(GAIN_NODE_NAME)),
  ]) catch {
    error => abort("the default synth template is valid: \{error}")
  }
}

///|

///|
/// The default synth bound as an instrument: a note's MIDI key sets the
/// oscillator's pitch and its `Gate` opens the envelope; the voice gain,
/// cutoff, resonance and pan buses set the envelope's level, the filter and
/// the voice's pan. A note's `Velocity` is its voice-frame gain.
fn synth_template() -> @moondsp.BoundTemplate[@moondsp.Control] {
  let graph = @moondsp.AnalyzedGraph::analyze(default_synth_template())
  let bindings : Array[@moondsp.ControlBinding[@moondsp.Control]] = [
    @moondsp.ControlBinding::graph(
      key=Note,
      node=NOTE_NODE_NAME,
      param=@moondsp.GraphParam::Value,
      unit=MidiToHz,
    ),
    @moondsp.ControlBinding::graph(
      key=Lpf,
      node=FILTER_NODE_NAME,
      param=@moondsp.GraphParam::Cutoff,
    ),
    @moondsp.ControlBinding::graph(
      key=LpfResonance,
      node=FILTER_NODE_NAME,
      param=@moondsp.GraphParam::Q,
    ),
    @moondsp.ControlBinding::graph(
      key=Gain,
      node=GAIN_NODE_NAME,
      param=@moondsp.GraphParam::Amount,
    ),
    @moondsp.VoiceParam::Pan.binding(@moondsp.Control::Pan),
    @moondsp.VoiceParam::Gain.binding(@moondsp.Control::Velocity),
    @moondsp.ControlBinding::gate(key=Gate, node=ENVELOPE_NODE_NAME),
  ]
  @moondsp.BoundTemplate::of(graph, bindings) catch {
    error => abort("the default synth bindings are valid: \{error}")
  }
}

///|
pub fn ClapSynthEngine::ClapSynthEngine(
  sample_rate~ : Double = DEFAULT_SAMPLE_RATE,
  max_block_size~ : Int32 = DEFAULT_MAX_BLOCK_SIZE,
  max_voices~ : Int32 = DEFAULT_MAX_VOICES,
) -> ClapSynthEngine raise ClapEngineError {
  let rate = @moondsp.SampleRate(sample_rate) catch {
    _ => raise ClapEngineError::InvalidSampleRate
  }
  guard rate.hz() >= MIN_SAFE_SAMPLE_RATE else {
    raise ClapEngineError::InvalidSampleRate
  }
  if max_block_size <= 0 {
    raise ClapEngineError::InvalidMaxBlockSize
  }
  if max_voices <= 0 {
    raise ClapEngineError::InvalidMaxVoices
  }
  let ctx = @moondsp.DspContext(sample_rate=rate, block_size=max_block_size) catch {
    _ => raise ClapEngineError::InvalidMaxBlockSize
  }
  let pool = @moondsp.VoicePool(synth_template(), ctx, max_voices~) catch {
    error => raise ClapEngineError::PoolInitFailed(error)
  }
  let params = FixedArray::make(5, 0.0)
  params[CLAP_PARAM_MASTER_GAIN] = DEFAULT_MASTER_GAIN
  params[CLAP_PARAM_VOICE_GAIN] = DEFAULT_VOICE_GAIN
  params[CLAP_PARAM_CUTOFF_HZ] = DEFAULT_CUTOFF_HZ
  params[CLAP_PARAM_RESONANCE] = DEFAULT_RESONANCE
  params[CLAP_PARAM_PAN] = DEFAULT_PAN
  {
    sample_rate,
    max_block_size,
    pool,
    left: @moondsp.AudioBuffer::filled(max_block_size),
    right: @moondsp.AudioBuffer::filled(max_block_size),
    render_contexts: ctx.shorter_blocks(),
    active_notes: ActiveNoteTable(max_voices),
    last_frame_count: 0,
    params,
    note: ClapNote(params),
    started: @moondsp.NoteStart(),
    rendered_frames: 0L,
  }
}

///|
pub fn ClapSynthEngine::master_gain(self : ClapSynthEngine) -> Double {
  self.params[CLAP_PARAM_MASTER_GAIN]
}

///|
pub fn ClapSynthEngine::voice_gain(self : ClapSynthEngine) -> Double {
  self.params[CLAP_PARAM_VOICE_GAIN]
}

///|
pub fn ClapSynthEngine::cutoff_hz(self : ClapSynthEngine) -> Double {
  self.params[CLAP_PARAM_CUTOFF_HZ]
}

///|
pub fn ClapSynthEngine::resonance(self : ClapSynthEngine) -> Double {
  self.params[CLAP_PARAM_RESONANCE]
}

///|
pub fn ClapSynthEngine::pan(self : ClapSynthEngine) -> Double {
  self.params[CLAP_PARAM_PAN]
}

///|
/// Convert CLAP's `(note_id, key)` pair into the engine's primary active-note
/// map key. CLAP sends `note_id = -1` when no stable note id is assigned; in
/// that case use the MIDI key so note-off can still find the most recent voice
/// for that pitch.
fn note_map_key(note_id : Int32, key : Int32) -> Int32 {
  if note_id >= 0 {
    note_id
  } else {
    key
  }
}

///|
fn ClapSynthEngine::release_active_note_index(
  self : ClapSynthEngine,
  index : Int32,
) -> Bool {
  if !self.active_notes.is_used(index) {
    return false
  }
  let handle = self.active_notes.handle_at(index)
  self.active_notes.clear_index(index)
  !(self.pool.voice_state(handle) is Idle) && self.pool.note_off(handle) is None
}

///|
fn ClapSynthEngine::release_active_note(
  self : ClapSynthEngine,
  map_key : Int32,
) -> Bool {
  match self.active_notes.index_for_map_key(map_key) {
    None => false
    Some(index) => self.release_active_note_index(index)
  }
}

///|
fn ClapSynthEngine::release_active_note_matching_key(
  self : ClapSynthEngine,
  map_key : Int32,
  key : Int32,
) -> Bool {
  match self.active_notes.index_for_map_key(map_key) {
    Some(index) if key < 0 || self.active_notes.key_at(index) == key =>
      self.release_active_note_index(index)
    _ => false
  }
}

///|
fn ClapSynthEngine::release_active_notes_by_key(
  self : ClapSynthEngine,
  key : Int32,
) -> Bool {
  let mut released = false
  let mut searching = true
  while searching {
    match self.active_notes.find_by_key(key) {
      None => searching = false
      Some(index) =>
        released = self.release_active_note_index(index) || released
    }
  }
  released
}

///|
fn sanitize_velocity(value : Double) -> Double {
  if !@moondsp.is_finite(value) || value < 0.0 {
    0.0
  } else if value > 1.0 {
    1.0
  } else {
    value
  }
}

///|
fn sanitize_gain(value : Double) -> Double {
  if !@moondsp.is_finite(value) || value < 0.0 {
    0.0
  } else if value > 4.0 {
    4.0
  } else {
    value
  }
}

///|
fn sanitize_pan(value : Double) -> Double {
  if !@moondsp.is_finite(value) {
    0.0
  } else if value < -1.0 {
    -1.0
  } else if value > 1.0 {
    1.0
  } else {
    value
  }
}

///|
fn sanitize_resonance(value : Double) -> Double {
  if !@moondsp.is_finite_positive(value) {
    DEFAULT_RESONANCE
  } else if value > 32.0 {
    32.0
  } else {
    value
  }
}

///|
fn is_valid_sample_rate(sample_rate : Double) -> Bool {
  @moondsp.is_finite_positive(sample_rate) &&
  sample_rate >= MIN_SAFE_SAMPLE_RATE
}

///|
fn sanitize_cutoff(value : Double, sample_rate : Double) -> Double {
  let safe_sample_rate = if is_valid_sample_rate(sample_rate) {
    sample_rate
  } else {
    MIN_SAFE_SAMPLE_RATE
  }
  let nyquist = safe_sample_rate * 0.5
  let candidate = if @moondsp.is_finite_positive(value) {
    value
  } else {
    DEFAULT_CUTOFF_HZ
  }
  if candidate >= nyquist {
    nyquist - 1.0
  } else {
    candidate
  }
}

///|
fn sanitize_frame_count(frame_count : Int32, max_block_size : Int32) -> Int32 {
  if frame_count <= 0 {
    0
  } else if frame_count > max_block_size {
    max_block_size
  } else {
    frame_count
  }
}

///|
pub fn ClapSynthEngine::note_on(
  self : ClapSynthEngine,
  note_id~ : Int32,
  key~ : Int32,
  velocity~ : Double,
) -> Bool {
  if key < 0 || key > 127 {
    return false
  }
  let map_key = note_map_key(note_id, key)
  ignore(self.release_active_note(map_key))
  self.note.key = key.to_double()
  // The note's velocity scales its voice, in the voice frame.
  self.note.velocity = sanitize_velocity(velocity)
  guard self.pool.note_on(self.note, self.started) is None else { return false }
  let handle = self.started.handle()
  self.active_notes.store_handle(map_key, key, handle)
  true
}

///|
pub fn ClapSynthEngine::note_off(
  self : ClapSynthEngine,
  note_id~ : Int32,
  key~ : Int32,
) -> Bool {
  if note_id < 0 && key < 0 {
    let had_notes = self.active_notes.count > 0
    self.all_notes_off()
    return had_notes
  }
  if note_id >= 0 {
    let map_key = note_map_key(note_id, key)
    return self.release_active_note_matching_key(map_key, key)
  }
  if key >= 0 {
    self.release_active_notes_by_key(key)
  } else {
    false
  }
}

///|
pub fn ClapSynthEngine::all_notes_off(self : ClapSynthEngine) -> Unit {
  self.pool.note_off_all()
  self.active_notes.clear_all()
}

///|
pub fn ClapSynthEngine::set_master_gain(
  self : ClapSynthEngine,
  value : Double,
) -> Double {
  let sanitized = sanitize_gain(value)
  self.params[CLAP_PARAM_MASTER_GAIN] = sanitized
  sanitized
}

///|
pub fn ClapSynthEngine::set_voice_gain(
  self : ClapSynthEngine,
  value : Double,
) -> Double {
  let sanitized = sanitize_gain(value)
  self.params[CLAP_PARAM_VOICE_GAIN] = sanitized
  sanitized
}

///|
pub fn ClapSynthEngine::set_cutoff_hz(
  self : ClapSynthEngine,
  value : Double,
) -> Double {
  let sanitized = sanitize_cutoff(value, self.sample_rate)
  self.params[CLAP_PARAM_CUTOFF_HZ] = sanitized
  sanitized
}

///|
pub fn ClapSynthEngine::set_resonance(
  self : ClapSynthEngine,
  value : Double,
) -> Double {
  let sanitized = sanitize_resonance(value)
  self.params[CLAP_PARAM_RESONANCE] = sanitized
  sanitized
}

///|
pub fn ClapSynthEngine::set_pan(
  self : ClapSynthEngine,
  value : Double,
) -> Double {
  let sanitized = sanitize_pan(value)
  self.params[CLAP_PARAM_PAN] = sanitized
  sanitized
}

///|
/// Flat integer-parameter dispatcher intended for the C CLAP bridge.
pub fn ClapSynthEngine::set_param(
  self : ClapSynthEngine,
  param_id : Int32,
  value : Double,
) -> Bool {
  match param_id {
    CLAP_PARAM_MASTER_GAIN => {
      ignore(self.set_master_gain(value))
      true
    }
    CLAP_PARAM_VOICE_GAIN => {
      ignore(self.set_voice_gain(value))
      true
    }
    CLAP_PARAM_CUTOFF_HZ => {
      ignore(self.set_cutoff_hz(value))
      true
    }
    CLAP_PARAM_RESONANCE => {
      ignore(self.set_resonance(value))
      true
    }
    CLAP_PARAM_PAN => {
      ignore(self.set_pan(value))
      true
    }
    _ => false
  }
}

///|
/// Render up to `max_block_size` frames and return the actual processed count.
pub fn ClapSynthEngine::process(
  self : ClapSynthEngine,
  frame_count : Int32,
) -> Int32 {
  let frames = sanitize_frame_count(frame_count, self.max_block_size)
  self.last_frame_count = frames
  self.left.fill(0.0)
  self.right.fill(0.0)
  if frames <= 0 {
    return 0
  }
  let ctx = self.render_contexts[frames]
  self.pool.update_follows(self.rendered_frames, 1L)
  self.pool.process(ctx, self.left, self.right)
  self.rendered_frames = self.rendered_frames + frames.to_int64()
  let gain = self.master_gain()
  for i = 0; i < frames; i = i + 1 {
    self.left.set(i, self.left.get(i) * gain)
    self.right.set(i, self.right.get(i) * gain)
  }
  frames
}

///|
fn checked_sample(
  buffer : @moondsp.AudioBuffer,
  index : Int32,
  frame_count : Int32,
) -> Double {
  if index >= 0 && index < frame_count {
    buffer.get(index)
  } else {
    0.0
  }
}

///|
pub fn ClapSynthEngine::left_sample(
  self : ClapSynthEngine,
  index : Int32,
) -> Double {
  checked_sample(self.left, index, self.last_frame_count)
}

///|
pub fn ClapSynthEngine::right_sample(
  self : ClapSynthEngine,
  index : Int32,
) -> Double {
  checked_sample(self.right, index, self.last_frame_count)
}
