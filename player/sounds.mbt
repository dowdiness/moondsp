///|
/// ADSR envelope defaults for a voice channel strip.
#derive(Eq, Debug)
pub(all) struct Envelope {
  attack : Double
  decay : Double
  sustain : Double
  release : Double
}

///|
/// Build an ADSR envelope with an optional `sustain` level (defaults to `0.0`).
pub fn Envelope::Envelope(
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double = 0.0,
  release~ : Double,
) -> Envelope {
  { attack, decay, sustain, release, }
}

///|
/// Cutoff and resonance defaults for a voice filter stage.
#derive(Eq, Debug)
pub(all) struct Filter {
  cutoff_hz : Double
  q : Double
}

///|
/// Build a filter setting with cutoff frequency in Hz and optional resonance
/// `q` (defaults to Butterworth `0.707`).
pub fn Filter::Filter(cutoff_hz~ : Double, q~ : Double = 0.707) -> Filter {
  { cutoff_hz, q, }
}

///|
/// Wide-open lowpass default (`18000.0` Hz, `q = 0.707`).
pub fn Filter::open_lowpass() -> Filter {
  { cutoff_hz: 18000.0, q: 0.707, }
}

///|
/// Wide-open highpass default (`20.0` Hz, `q = 0.707`).
pub fn Filter::open_highpass() -> Filter {
  { cutoff_hz: 20.0, q: 0.707, }
}

///|
/// Shared filter + envelope channel strip for mono voices (`NoteVoice`
/// and drum patches): binds the envelope (`Gate`, `Attack`,
/// `Decay`, `Sustain`, `Release`) and filters (`LowpassCutoff`,
/// `LowpassResonance`, `HighpassCutoff`, `HighpassResonance`).
pub fn shape_voice(
  patch : @moondsp.PatchBuilder[@moondsp.PatchControl],
  source : @moondsp.Signal[@moondsp.PatchControl],
  envelope~ : Envelope,
  lowpass~ : Filter = Filter::open_lowpass(),
  highpass~ : Filter = Filter::open_highpass(),
  level~ : Double = 1.0,
) -> @moondsp.Signal[@moondsp.PatchControl] {
  let env = voice_envelope(patch, envelope)
  score_filters(patch, source, lowpass~, highpass~).shaped_by(env, level~)
}

///|
/// The filters that `.lpf` and `.hpf` of a score set (`LowpassCutoff`,
/// `LowpassResonance`, `HighpassCutoff`, `HighpassResonance`), at `lowpass` and
/// `highpass` until it does.
pub fn score_filters(
  patch : @moondsp.PatchBuilder[@moondsp.PatchControl],
  source : @moondsp.Signal[@moondsp.PatchControl],
  lowpass~ : Filter = Filter::open_lowpass(),
  highpass~ : Filter = Filter::open_highpass(),
) -> @moondsp.Signal[@moondsp.PatchControl] {
  source
  .lowpass(
    cutoff_hz=patch.bind(LowpassCutoff, default=lowpass.cutoff_hz),
    q=patch.bind(LowpassResonance, default=lowpass.q),
  )
  .highpass(
    cutoff_hz=patch.bind(HighpassCutoff, default=highpass.cutoff_hz),
    q=patch.bind(HighpassResonance, default=highpass.q),
  )
}

///|
fn voice_envelope(
  patch : @moondsp.PatchBuilder[@moondsp.PatchControl],
  envelope : Envelope,
) -> @moondsp.Signal[@moondsp.PatchControl] {
  patch.adsr(
    gate=patch.gate(Gate),
    attack=patch.bind(Attack, default=envelope.attack),
    decay=patch.bind(Decay, default=envelope.decay),
    sustain=patch.bind(Sustain, default=envelope.sustain),
    release=patch.bind(Release, default=envelope.release),
  )
}

///|
/// Why building a `VoicePatch` failed.
#non_exhaustive
#derive(Eq, Debug)
pub suberror VoicePatchError {
  /// Voice polyphony must be at least 1.
  NonPositiveVoices(Int32)
  /// The voice's patch refused a parameter or binding.
  InvalidPatch(@moondsp.PatchError)
  /// A host-defined instrument control declaration was rejected.
  InvalidControl(@sound.ControlSpecError)
  /// A declared instrument control was never bound to any DSP target.
  UnboundControl(String)
}

///|
pub impl Show for VoicePatchError with fn output(self, logger) {
  match self {
    NonPositiveVoices(voices) =>
      logger.write_string("voice count must be at least 1, got \{voices}")
    InvalidPatch(error) =>
      logger.write_string("patch refused its voice parameters: \{error}")
    InvalidControl(error) => Show::output(error, logger)
    UnboundControl(name) =>
      logger.write_string(
        "declared instrument control '\{name}' is not bound to any DSP target",
      )
  }
}

///|
/// A parsed voice sound (drum, note instrument, or sampler): a validated bound
/// patch paired with a strictly positive polyphony count (`voices >= 1`).
pub struct VoicePatch {
  priv patch : @moondsp.Patch[@moondsp.PatchControl]
  priv body : @moondsp.Patch[@moondsp.PatchControl]?
  priv controls : ReadOnlyArray[@sound.ControlSpec]
  priv voices : Int32
}

///|
/// Handle to a declared named instrument control inside `VoicePatch::instrument`.
/// Carries its owning `PatchBuilder`, range, and default so DSP targets inherit
/// the default automatically without passing the builder repeatedly.
pub struct InstrumentControl {
  priv builder : @moondsp.PatchBuilder[@moondsp.PatchControl]
  priv key : @moondsp.LocalParam
  priv min : Double
  priv max : Double
  priv default : Double
}

///|
/// The underlying `@moondsp.PatchControl` key for advanced graph bindings.
pub fn InstrumentControl::key(
  self : InstrumentControl,
) -> @moondsp.PatchControl {
  self.key.to_patch()
}

///|
/// Read this control as a `Signal` scaled by `scale` (and shifted by `offset`),
/// automatically inheriting its declared `default`.
pub fn InstrumentControl::signal(
  self : InstrumentControl,
  scale~ : Double = 1.0,
  offset~ : Double = 0.0,
  unit~ : @moondsp.ControlUnit = Linear,
) -> @moondsp.Signal[@moondsp.PatchControl] {
  let sig = self.builder.param(
    self.key.to_patch(),
    default=self.default * scale,
    unit~,
    scale~,
  )
  if offset == 0.0 {
    sig
  } else {
    sig + self.builder.constant(offset)
  }
}

///|
/// Map this control's declared `[min, max]` linearly onto `[low, high]` as a
/// `Signal`, automatically inheriting its declared `default`. Supports inverted
/// ranges (`low > high`).
pub fn InstrumentControl::range(
  self : InstrumentControl,
  low~ : Double,
  high~ : Double,
) -> @moondsp.Signal[@moondsp.PatchControl] {
  let span = self.max - self.min
  let scale = (high - low) / span
  let offset = low - self.min * scale
  self.signal(scale~, offset~)
}

///|
/// Bind this control to a DSP node setting (such as `lowpass(cutoff_hz=...)`),
/// automatically inheriting its declared `default * scale`.
pub fn InstrumentControl::bind(
  self : InstrumentControl,
  scale~ : Double = 1.0,
  unit~ : @moondsp.ControlUnit = Linear,
) -> @moondsp.BoundParam {
  self.builder.bind(
    self.key.to_patch(),
    default=self.default * scale,
    unit~,
    scale~,
  )
}

///|
/// Declares named per-voice controls while authoring a host instrument patch.
/// Controls declared here become the single source of truth for both Mini
/// `.param(...)` resolution and live `Player` control lookups.
pub struct InstrumentBuilder {
  priv builder : @moondsp.PatchBuilder[@moondsp.PatchControl]
  priv table : @sound.ControlTableBuilder
}

///|
/// Declares named shared post-voice body controls while authoring a host
/// instrument's shared body patch.
pub struct BodyBuilder {
  priv builder : @moondsp.PatchBuilder[@moondsp.PatchControl]
  priv table : @sound.ControlTableBuilder
}

///|
/// Read the note pitch in Hz (`PatchControl::Note` converted via `MidiToHz`,
/// defaulting to A4 = `440.0` Hz).
pub fn InstrumentBuilder::pitch(
  self : InstrumentBuilder,
  default~ : Double = 440.0,
) -> @moondsp.Signal[@moondsp.PatchControl] {
  self.builder.param(Note, default~, unit=MidiToHz)
}

///|
/// Read the voice gate trigger (`PatchControl::Gate`).
pub fn InstrumentBuilder::gate(
  self : InstrumentBuilder,
) -> @moondsp.GateSignal[@moondsp.PatchControl] {
  self.builder.gate(Gate)
}

///|
/// Declare a per-voice onset-captured control. Fails fast with
/// `ControlSpecError` on invalid names, duplicates, or invalid ranges.
pub fn InstrumentBuilder::onset(
  self : InstrumentBuilder,
  name : String,
  min~ : Double = 0.0,
  max~ : Double = 1.0,
  default~ : Double = 0.0,
) -> InstrumentControl raise @sound.ControlSpecError {
  let key = self.table.add(name, ownership=VoiceOnset, min~, max~, default~)
  { builder: self.builder, key, min, max, default, }
}

///|
/// Declare a per-voice continuously followed control. Fails fast with
/// `ControlSpecError` on invalid names, duplicates, or invalid ranges.
pub fn InstrumentBuilder::follow(
  self : InstrumentBuilder,
  name : String,
  min~ : Double = 0.0,
  max~ : Double = 1.0,
  default~ : Double = 0.0,
) -> InstrumentControl raise @sound.ControlSpecError {
  let key = self.table.add(name, ownership=VoiceFollow, min~, max~, default~)
  { builder: self.builder, key, min, max, default, }
}

///|
/// Declare a live control on the instrument's shared post-voice body.
/// Fails fast with `ControlSpecError` on invalid names, duplicates, or
/// invalid ranges.
pub fn BodyBuilder::live(
  self : BodyBuilder,
  name : String,
  min~ : Double = 0.0,
  max~ : Double = 1.0,
  default~ : Double = 0.0,
) -> InstrumentControl raise @sound.ControlSpecError {
  let key = self.table.add(name, ownership=SharedLive, min~, max~, default~)
  { builder: self.builder, key, min, max, default, }
}

///|
/// Parse a validated `patch` and polyphony `voices` (>= 1) into a `VoicePatch`.
pub fn VoicePatch::VoicePatch(
  patch : @moondsp.Patch[@moondsp.PatchControl],
  voices~ : Int32,
) -> VoicePatch raise VoicePatchError {
  if voices <= 0 {
    raise NonPositiveVoices(voices)
  }
  { patch, body: None, controls: [], voices, }
}

///|
/// Build a patch and parse its polyphony `voices` (>= 1) in one step.
pub fn VoicePatch::build(
  voices~ : Int32,
  build : (@moondsp.PatchBuilder[@moondsp.PatchControl]) -> @moondsp.Signal[
    @moondsp.PatchControl,
  ],
) -> VoicePatch raise VoicePatchError {
  let patch = @moondsp.Patch::build(build) catch {
    error => raise InvalidPatch(error)
  }
  VoicePatch(patch, voices~)
}

///|
/// Build a host instrument patch with named per-voice controls and an optional
/// shared post-voice stereo body (1 instance per instrument pool).
pub fn VoicePatch::instrument(
  voices~ : Int32,
  voice~ : (@moondsp.PatchBuilder[@moondsp.PatchControl], InstrumentBuilder) -> @moondsp.Signal[
    @moondsp.PatchControl,
  ] raise @sound.ControlSpecError,
  body? : (@moondsp.PatchBuilder[@moondsp.PatchControl], BodyBuilder) -> @moondsp.StereoSignal[
    @moondsp.PatchControl,
  ] raise @sound.ControlSpecError,
) -> VoicePatch raise VoicePatchError {
  if voices <= 0 {
    raise NonPositiveVoices(voices)
  }
  let table = @sound.ControlTableBuilder()
  let patch = @moondsp.Patch::build_with(
    b => {
      voice(b, { builder: b, table, }) catch {
        err => raise InvalidControl(err)
      }
    },
    map_error=err => InvalidPatch(err),
  )
  let body_patch : @moondsp.Patch[@moondsp.PatchControl]? = match body {
    Some(build_body) =>
      Some(
        @moondsp.Patch::build_stereo_with(
          b => {
            build_body(b, { builder: b, table, }) catch {
              err => raise InvalidControl(err)
            }
          },
          map_error=err => InvalidPatch(err),
        ),
      )
    None => None
  }
  let controls = table.finish()
  let voice_keys = patch.bindings().keys()
  let body_keys : ReadOnlyArray[@moondsp.PatchControl] = match body_patch {
    Some(bp) => bp.bindings().keys()
    None => []
  }
  for spec in controls {
    let key = spec.key().to_patch()
    let bound = match spec.ownership() {
      VoiceOnset | VoiceFollow => voice_keys.contains(key)
      SharedLive => body_keys.contains(key)
    }
    if !bound {
      raise UnboundControl(spec.name())
    }
  }
  { patch, body: body_patch, controls, voices, }
}

///|
pub fn VoicePatch::patch(
  self : VoicePatch,
) -> @moondsp.Patch[@moondsp.PatchControl] {
  self.patch
}

///|
pub fn VoicePatch::body(
  self : VoicePatch,
) -> @moondsp.Patch[@moondsp.PatchControl]? {
  self.body
}

///|
pub fn VoicePatch::controls(
  self : VoicePatch,
) -> ReadOnlyArray[@sound.ControlSpec] {
  self.controls
}

///|
/// What a score can do to its level. A whole shape goes to a patch that binds all
/// of its parts, `Hold` among them, and declares a `level` that a signal can move
/// from 0 to 1. It is 1 by itself, so that a shape is heard as it is written.
fn VoicePatch::shaping(self : VoicePatch) -> @sound.Shaping {
  let keys = self.patch.bindings().keys()
  let parts : Array[@moondsp.PatchControl] = [
    Attack,
    Hold,
    Decay,
    Sustain,
    Release,
  ]
  if parts.all(part => keys.contains(part)) &&
    self.controls.any(spec => {
      spec.name() == "level" &&
      spec.ownership() is VoiceFollow &&
      spec.default() == 1.0 &&
      spec.admits(0.0)
    }) {
    Whole
  } else if keys.contains(Attack) || keys.contains(Release) {
    Parts
  } else {
    Fixed
  }
}

///|
pub fn VoicePatch::voices(self : VoicePatch) -> Int32 {
  self.voices
}

///|
/// The player's standard note instrument: an oscillator through the shared
/// channel strip. `to_patch` parses it into a `VoicePatch`.
pub(all) struct NoteVoice {
  waveform : @moondsp.Waveform
  envelope : Envelope
  lowpass : Filter
  level : Double
  /// How many notes the instrument sounds at once (must be >= 1).
  voices : Int32
}

///|
/// Parse this note voice into a `VoicePatch`. Raises `VoicePatchError` if
/// `voices <= 0` or any patch parameter is rejected.
pub fn NoteVoice::to_patch(
  self : NoteVoice,
) -> VoicePatch raise VoicePatchError {
  VoicePatch::build(voices=self.voices, b => {
    let freq = b.param(Note, default=440.0, unit=MidiToHz)
    let osc = b.oscillator(freq, waveform=self.waveform)
    shape_voice(
      b,
      osc,
      envelope=self.envelope,
      lowpass=self.lowpass,
      level=self.level,
    )
  })
}

///|
/// The player's standard sampler: a sample player through the shared channel
/// strip. `to_patch` parses it into a `VoicePatch`.
pub(all) struct SamplerVoice {
  envelope : Envelope
  lowpass : Filter
  level : Double
  /// How many samples the sampler sounds at once (must be >= 1).
  voices : Int32
}

///|
/// Parse this sampler voice into a `VoicePatch`. Raises `VoicePatchError` if
/// `voices <= 0` or any patch parameter is rejected.
pub fn SamplerVoice::to_patch(
  self : SamplerVoice,
) -> VoicePatch raise VoicePatchError {
  let patch : @moondsp.Patch[@moondsp.PatchControl] = @moondsp.Patch::build_stereo(b => {
      let sample = b.sample_player(
        number=b.bind(SampleNumber),
        pitch=b.bind(Note),
        speed=b.bind(Speed),
        begin=b.bind(Begin),
        end=b.bind(End),
        loop_samples=b.bind(LoopCycles),
      )
      let env = voice_envelope(b, self.envelope)
      let highpass = Filter::open_highpass()
      sample
      .lowpass(
        cutoff_hz=b.bind(LowpassCutoff, default=self.lowpass.cutoff_hz),
        q=b.bind(LowpassResonance, default=self.lowpass.q),
      )
      .highpass(
        cutoff_hz=b.bind(HighpassCutoff, default=highpass.cutoff_hz),
        q=b.bind(HighpassResonance, default=highpass.q),
      )
      .shaped_by(env, level=self.level)
    },
  ) catch {
    error => raise InvalidPatch(error)
  }
  VoicePatch(patch, voices=self.voices)
}

///|
/// Why `Sounds` refused a sound bank definition.
#non_exhaustive
#derive(Eq, Debug)
pub suberror SoundsError {
  /// An instrument's voice patch failed to build.
  InvalidInstrumentVoice(@sound.Sound, VoicePatchError)
  /// The sampler's voice patch failed to build.
  InvalidSamplerVoice(VoicePatchError)
  /// The sampler's voice patch binds an instrument-local control, which samples
  /// cannot declare (ADR-0049).
  SamplerInstrumentControl(@moondsp.PatchControl)
  /// Registering a host instrument name failed validation.
  InvalidInstrumentName(@sound.SoundNameError)
  /// The sound is not an instrument of this sound bank.
  UnknownInstrument(@sound.Sound)
}

///|
pub impl Show for SoundsError with fn output(self, logger) {
  match self {
    InvalidInstrumentVoice(instrument, error) =>
      logger.write_string(
        "the \{instrument.name()} instrument voice is invalid: \{error}",
      )
    InvalidSamplerVoice(error) =>
      logger.write_string("the sampler voice is invalid: \{error}")
    SamplerInstrumentControl(key) =>
      logger.write_string(
        "the sampler voice cannot bind instrument-local control '\{key}'",
      )
    InvalidInstrumentName(error) => Show::output(error, logger)
    UnknownInstrument(instrument) =>
      logger.write_string(
        "instrument '\{instrument.name()}' is not registered in this sound bank",
      )
  }
}

///|
/// A parsed, total sound bank for a player: a catalog, a validated `VoicePatch`
/// for each of its instruments in slot order, and one for the sampler. The
/// browser host and offline renderer share one.
pub struct Sounds {
  priv catalog : @sound.Catalog
  priv voices : ReadOnlyArray[VoicePatch]
  priv sampler : VoicePatch
}

///|
/// The catalog declares exactly the controls of the voices.
fn Sounds::of(
  catalog : @sound.Catalog,
  voices : Array[VoicePatch],
  sampler : VoicePatch,
) -> Sounds {
  {
    catalog: catalog.with_controls(slot => {
      (voices[slot].controls(), voices[slot].shaping())
    }),
    voices: ReadOnlyArray::from_array(voices),
    sampler,
  }
}

///|
/// Parse the patch of every built-in instrument, drums included, and the sampler
/// once into a total `Sounds` bank. Raises `SoundsError` naming the exact sound that failed.
pub fn Sounds::Sounds(
  instrument~ : (@sound.Sound) -> VoicePatch raise VoicePatchError,
  sampler~ : () -> VoicePatch raise VoicePatchError,
) -> Sounds raise SoundsError {
  let voices = [
    for sound in @sound.standard_instruments => {
      instrument(sound) catch {
        error => raise InvalidInstrumentVoice(sound, error)
      }
    }
  ]
  let sampler = sampler() catch { error => raise InvalidSamplerVoice(error) }
  if first_instrument_param(sampler.patch) is Some(key) {
    raise SamplerInstrumentControl(key)
  }
  if sampler.body is Some(body) && first_instrument_param(body) is Some(key) {
    raise SamplerInstrumentControl(key)
  }
  Sounds::of(@sound.Catalog::standard(), voices, sampler)
}

///|
/// The patch that plays `instrument`. Raises `UnknownInstrument` for a sound
/// that is not an instrument of this bank.
pub fn Sounds::instrument(
  self : Sounds,
  instrument : @sound.Sound,
) -> VoicePatch raise SoundsError {
  guard self.catalog.instrument(instrument) is Some(_) else {
    raise UnknownInstrument(instrument)
  }
  self.voices[instrument.slot]
}

///|
/// Add an instrument. A score that names it gets this one, also where a built-in
/// sound has that name. An invalid identifier and the name of another added sound
/// raise `InvalidInstrumentName`.
/// `s("name")` plays it at `root`, C4 if omitted. `is_of_text` is for an
/// instrument that the text of a score defines: the names of its controls then
/// come before the methods of Mini.
pub fn Sounds::add_instrument(
  self : Sounds,
  name : String,
  patch : VoicePatch,
  description? : String,
  root? : @moondsp.RootPitch,
  is_of_text? : Bool,
) -> Sounds raise SoundsError {
  let catalog = self.catalog.add_instrument(
    name[:],
    description?,
    controls=patch.controls(),
    shaping=patch.shaping(),
    root?,
    is_of_text?,
  ) catch {
    error => raise InvalidInstrumentName(error)
  }
  {
    ..self,
    catalog,
    voices: ReadOnlyArray::from_array([..self.voices, patch]),
  }
}

///|
/// Say of a sound of the text why a note cannot play it, as `Catalog::add_part`.
#internal(sound_bank)
pub fn Sounds::add_part(
  self : Sounds,
  name : String,
  input~ : String,
) -> Sounds {
  { ..self, catalog: self.catalog.add_part(name, input~), }
}

///|
/// The sounds a score can name: the instruments of this bank and the standard
/// samples. Add local samples to it with `Catalog::add_sample`.
pub fn Sounds::catalog(self : Sounds) -> @sound.Catalog {
  self.catalog
}

///|
pub fn Sounds::sampler(self : Sounds) -> VoicePatch {
  self.sampler
}

///|
fn first_instrument_param(
  patch : @moondsp.Patch[@moondsp.PatchControl],
) -> @moondsp.PatchControl? {
  patch.bindings().keys().iter().find_first(key => key.is_instrument_param())
}

///|
fn VoicePatch::build_pool(
  self : VoicePatch,
  ctx : @moondsp.DspContext,
  own : (@moondsp.PatchControl) -> @moondsp.Control,
) -> @moondsp.VoicePool[@moondsp.Control] raise @moondsp.VoicePoolError {
  @moondsp.VoicePool(
    self.patch.rename_keys(own),
    ctx,
    max_voices=self.voices,
    gate_key=@moondsp.Control::Gate,
    mix=@moondsp.VoiceMixKeys(
      gain=@moondsp.Control::Gain,
      pan=@moondsp.Control::Pan,
      reverb_send=@moondsp.Control::ReverbSend,
      delay_send=@moondsp.Control::DelaySend,
      duck=@moondsp.Control::Duck,
    ),
    body?=self.body.map(body => body.rename_keys(own)),
  )
}

///|
/// The voices of `instrument`. Declared controls belong to that instrument
/// alone, however many sounds use this patch.
fn VoicePatch::pool(
  self : VoicePatch,
  ctx : @moondsp.DspContext,
  instrument : @sound.Sound,
) -> @moondsp.VoicePool[@moondsp.Control] raise @moondsp.VoicePoolError {
  let number = instrument.code()
  self.build_pool(ctx, key => key.in_bank(number))
}

///|
/// The voices of the shared sampler pool (common controls only).
fn VoicePatch::sampler_pool(
  self : VoicePatch,
  ctx : @moondsp.DspContext,
) -> @moondsp.VoicePool[@moondsp.Control] raise @moondsp.VoicePoolError {
  self.build_pool(ctx, key => {
    match key.as_common() {
      Some(common) => common
      None => abort("sampler patch cannot bind instrument-local control")
    }
  })
}

///|
/// Both schedulers use the same patches and mix controls. Only the compiled
/// scheduler needs a flat array in the score compiler's pool order.
priv struct Voices {
  sampler : @moondsp.VoicePool[@moondsp.Control]
  instruments : Array[@moondsp.VoicePool[@moondsp.Control]]
}

///|
fn Sounds::voices(
  self : Sounds,
  ctx : @moondsp.DspContext,
) -> Voices raise SetupError {
  let sampler = self.sampler.sampler_pool(ctx) catch {
    error => raise InvalidSampler(error)
  }
  let instruments : Array[@moondsp.VoicePool[@moondsp.Control]] = []
  for slot, voice in self.voices {
    let instrument = self.catalog.instruments()[slot].sound
    let pool = voice.pool(ctx, instrument) catch {
      error => raise InvalidInstrument(instrument, error)
    }
    instruments.push(pool)
  }
  { sampler, instruments, }
}

///|
let default_tempo : @transport.Tempo = @transport.Tempo(@mini.DEFAULT_BPM) catch {
  _ => abort("the default tempo is in range")
}

///|
fn scheduler_with_sounds(
  ctx : @moondsp.DspContext,
  sounds : Sounds,
) -> (
  @scheduler.PatternScheduler,
  @moondsp.VoicePool[@moondsp.Control],
  ReadOnlyArray[@moondsp.VoicePool[@moondsp.Control]],
) raise SetupError {
  let { sampler, instruments, } = sounds.voices(ctx)
  let takes_shape = sounds.catalog
    .instruments()
    .map(instrument => instrument.shaping is Whole)
  let scheduler = @scheduler.PatternScheduler::PatternScheduler(
    @port.key,
    tempo=default_tempo,
    ctx~,
    pools=[sampler] + instruments,
    takes_shape=ReadOnlyArray::from_array([false, ..takes_shape]),
  ) catch {
    error => raise Scheduler(error)
  }
  (scheduler, sampler, ReadOnlyArray::from_array(instruments))
}

///|
/// The store is the source of truth. A loader can report success after
/// writing the wrong slot, or after forgetting to commit the waveform.
fn ensure_waveform(
  store : @moondsp.SampleStore,
  sample : @sound.Sample,
  load : ((@sound.Sample) -> Unit raise)?,
) -> Unit raise SampleError {
  let id = sample.sound.slot
  if store.has(id~) {
    return
  }
  guard load is Some(load) else { raise Missing(sample) }
  load(sample) catch {
    reason => raise LoadFailed(sample, reason)
  }
  guard store.has(id~) else { raise NotInstalled(sample) }
}
