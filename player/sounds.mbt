///|
/// Shared filter + envelope channel strip for mono voices (`NoteVoice`
/// and drum patches): binds the envelope (`Gate`, `Attack`,
/// `Decay`, `Sustain`, `Release`) and filters (`LowpassCutoff`,
/// `LowpassResonance`, `HighpassCutoff`, `HighpassResonance`).
pub fn shape_voice_chain(
  patch : @moondsp.PatchBuilder[@moondsp.Control],
  source : @moondsp.Signal[@moondsp.Control],
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double = 0.0,
  release~ : Double,
  lowpass_cutoff_hz~ : Double = 18000.0,
  lowpass_q~ : Double = 0.707,
  highpass_cutoff_hz~ : Double = 20.0,
  highpass_q~ : Double = 0.707,
  level~ : Double = 1.0,
) -> @moondsp.Signal[@moondsp.Control] {
  let env = voice_envelope(patch, attack, decay, sustain, release)
  source
  .lowpass(
    cutoff_hz=patch.bind(LowpassCutoff, default=lowpass_cutoff_hz),
    q=patch.bind(LowpassResonance, default=lowpass_q),
  )
  .highpass(
    cutoff_hz=patch.bind(HighpassCutoff, default=highpass_cutoff_hz),
    q=patch.bind(HighpassResonance, default=highpass_q),
  )
  .shaped_by(env, level~)
}

///|
fn voice_envelope(
  patch : @moondsp.PatchBuilder[@moondsp.Control],
  attack : Double,
  decay : Double,
  sustain : Double,
  release : Double,
) -> @moondsp.Signal[@moondsp.Control] {
  patch.adsr(
    gate=patch.gate(Gate),
    attack=patch.bind(Attack, default=attack),
    decay=patch.bind(Decay, default=decay),
    sustain=patch.bind(Sustain, default=sustain),
    release=patch.bind(Release, default=release),
  )
}

///|
/// Why building a `VoicePatch` failed.
#derive(Eq, Debug)
pub suberror VoicePatchError {
  /// Voice polyphony must be at least 1.
  NonPositiveVoices(Int32)
  /// The voice's patch refused a parameter or binding.
  InvalidPatch(@moondsp.PatchError)
}

///|
pub fn VoicePatchError::message(self : VoicePatchError) -> String {
  match self {
    NonPositiveVoices(voices) => "voice count must be at least 1, got \{voices}"
    InvalidPatch(error) => "patch refused its voice parameters: \{error}"
  }
}

///|
/// A parsed voice sound (drum, note instrument, or sampler): a validated bound
/// patch paired with a strictly positive polyphony count (`voices >= 1`).
pub struct VoicePatch {
  priv patch : @moondsp.Patch[@moondsp.Control]
  priv voices : Int32
}

///|
/// Parse a validated `patch` and polyphony `voices` (>= 1) into a `VoicePatch`.
pub fn VoicePatch::VoicePatch(
  patch : @moondsp.Patch[@moondsp.Control],
  voices~ : Int32,
) -> VoicePatch raise VoicePatchError {
  if voices <= 0 {
    raise NonPositiveVoices(voices)
  }
  { patch, voices, }
}

///|
/// Build a patch and parse its polyphony `voices` (>= 1) in one step.
pub fn VoicePatch::build(
  voices~ : Int32,
  build : (@moondsp.PatchBuilder[@moondsp.Control]) -> @moondsp.Signal[
    @moondsp.Control,
  ],
) -> VoicePatch raise VoicePatchError {
  let patch = @moondsp.Patch::build(build) catch {
    error => raise InvalidPatch(error)
  }
  VoicePatch(patch, voices~)
}

///|
pub fn VoicePatch::patch(self : VoicePatch) -> @moondsp.Patch[@moondsp.Control] {
  self.patch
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
  attack : Double
  decay : Double
  sustain : Double
  release : Double
  lowpass_cutoff_hz : Double
  lowpass_q : Double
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
    shape_voice_chain(
      b,
      osc,
      attack=self.attack,
      decay=self.decay,
      sustain=self.sustain,
      release=self.release,
      lowpass_cutoff_hz=self.lowpass_cutoff_hz,
      lowpass_q=self.lowpass_q,
      level=self.level,
    )
  })
}

///|
/// The player's standard sampler: a sample player through the shared channel
/// strip. `to_patch` parses it into a `VoicePatch`.
pub(all) struct SamplerVoice {
  attack : Double
  decay : Double
  sustain : Double
  release : Double
  lowpass_cutoff_hz : Double
  lowpass_q : Double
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
  let patch : @moondsp.Patch[@moondsp.Control] = @moondsp.Patch::build_stereo(b => {
    let sample = b.sample_player(
      number=b.bind(SampleNumber),
      pitch=b.bind(Note),
      speed=b.bind(Speed),
      begin=b.bind(Begin),
      end=b.bind(End),
      loop_samples=b.bind(LoopCycles),
    )
    let env = voice_envelope(
      b,
      self.attack,
      self.decay,
      self.sustain,
      self.release,
    )
    sample
    .lowpass(
      cutoff_hz=b.bind(LowpassCutoff, default=self.lowpass_cutoff_hz),
      q=b.bind(LowpassResonance, default=self.lowpass_q),
    )
    .highpass(
      cutoff_hz=b.bind(HighpassCutoff, default=20.0),
      q=b.bind(HighpassResonance, default=0.707),
    )
    .shaped_by(env, level=self.level)
  }) catch {
    error => raise InvalidPatch(error)
  }
  VoicePatch(patch, voices=self.voices)
}

///|
/// Why `Sounds` refused a sound bank definition.
#non_exhaustive
#derive(Eq, Debug)
pub suberror SoundsError {
  /// A drum's voice patch failed to build.
  InvalidDrumVoice(@sound.Drum, VoicePatchError)
  /// An instrument's voice patch failed to build.
  InvalidInstrumentVoice(@sound.Instrument, VoicePatchError)
  /// The sampler's voice patch failed to build.
  InvalidSamplerVoice(VoicePatchError)
  /// Registering a host instrument name failed validation.
  InvalidInstrumentName(@sound.InstrumentNameError)
  /// Replacing an instrument that does not belong to this sound bank.
  UnknownInstrument(@sound.Instrument)
}

///|
pub fn SoundsError::message(self : SoundsError) -> String {
  match self {
    InvalidDrumVoice(drum, error) =>
      "the \{drum.name()} drum voice is invalid: \{error.message()}"
    InvalidInstrumentVoice(instrument, error) =>
      "the \{instrument.name()} instrument voice is invalid: \{error.message()}"
    InvalidSamplerVoice(error) =>
      "the sampler voice is invalid: \{error.message()}"
    InvalidInstrumentName(error) => error.message()
    UnknownInstrument(instrument) =>
      "instrument '\{instrument.name()}' is not registered in this sound bank"
  }
}

///|
fn drum_index(drum : @sound.Drum) -> Int32 {
  match drum {
    Bd => 0
    Sd => 1
    Cp => 2
    Hh => 3
    Oh => 4
  }
}

///|
/// A parsed, total sound bank for a player: every drum, every instrument
/// (built-in and host-defined), and the sampler is already built and validated
/// as a `VoicePatch`. The browser host and offline renderer share one.
pub struct Sounds {
  priv drums : FixedArray[VoicePatch]
  priv instruments : ReadOnlyArray[(@sound.Instrument, VoicePatch)]
  priv sampler : VoicePatch
}

///|
/// Parse all drums, instruments, and the sampler once into a total `Sounds`
/// bank. Raises `SoundsError` naming the exact sound that failed.
pub fn Sounds::Sounds(
  drum~ : (@sound.Drum) -> VoicePatch raise VoicePatchError,
  instrument~ : (@sound.Instrument) -> VoicePatch raise VoicePatchError,
  sampler~ : () -> VoicePatch raise VoicePatchError,
) -> Sounds raise SoundsError {
  let all_drums = @sound.Drum::all()
  let drum_slots : FixedArray[VoicePatch?] = FixedArray::make(
    all_drums.length(),
    None,
  )
  for d in all_drums {
    let vp = drum(d) catch { error => raise InvalidDrumVoice(d, error) }
    drum_slots[drum_index(d)] = Some(vp)
  }
  let drums = FixedArray::makei(all_drums.length(), i => drum_slots[i].unwrap())

  let all_instruments = @sound.Instrument::all()
  let built : Array[(@sound.Instrument, VoicePatch)] = []
  for inst in all_instruments {
    let vp = instrument(inst) catch {
      error => raise InvalidInstrumentVoice(inst, error)
    }
    built.push((inst, vp))
  }
  let instruments = ReadOnlyArray::from_array(built)

  let parsed_sampler = sampler() catch {
    error => raise InvalidSamplerVoice(error)
  }
  { drums, instruments, sampler: parsed_sampler, }
}

///|
pub fn Sounds::drum(self : Sounds, drum : @sound.Drum) -> VoicePatch {
  self.drums[drum_index(drum)]
}

///|
fn Sounds::instrument_index(
  self : Sounds,
  instrument : @sound.Instrument,
) -> Int32? {
  let slot = instrument.number()
  match self.instruments.get(slot) {
    Some((existing, _)) if existing == instrument => Some(slot)
    _ => None
  }
}

///|
pub fn Sounds::instrument(
  self : Sounds,
  instrument : @sound.Instrument,
) -> VoicePatch raise SoundsError {
  guard self.instrument_index(instrument) is Some(slot) else {
    raise UnknownInstrument(instrument)
  }
  self.instruments[slot].1
}

///|
/// Every instrument (built-in followed by host-defined) in pool slot order.
pub fn Sounds::instruments(self : Sounds) -> ReadOnlyArray[@sound.Instrument] {
  ReadOnlyArray::makei(self.instruments.length(), i => self.instruments[i].0)
}

///|
/// Look up an instrument registered in this sound bank by name.
pub fn Sounds::resolve_instrument(
  self : Sounds,
  name : StringView,
) -> @sound.Instrument? {
  for entry in self.instruments {
    if entry.0.name()[:] == name {
      return Some(entry.0)
    }
  }
  None
}

///|
/// Replace an existing instrument's patch at the same slot.
/// Fails with `UnknownInstrument` if `instrument` is not in this sound bank.
pub fn Sounds::replace_instrument(
  self : Sounds,
  instrument : @sound.Instrument,
  patch : VoicePatch,
) -> Sounds raise SoundsError {
  guard self.instrument_index(instrument) is Some(slot) else {
    raise UnknownInstrument(instrument)
  }
  let existing = self.instruments[slot].0
  let updated = ReadOnlyArray::makei(self.instruments.length(), j => {
    if j == slot {
      (existing, patch)
    } else {
      self.instruments[j]
    }
  })
  { drums: self.drums, instruments: updated, sampler: self.sampler, }
}

///|
/// Register a new host-defined instrument alongside existing sounds.
/// Never silently overwrites: invalid identifiers, reserved drum/sample names,
/// and duplicate instrument names raise `InvalidInstrumentName`.
pub fn Sounds::add_instrument(
  self : Sounds,
  name : String,
  patch : VoicePatch,
  description? : String,
) -> Sounds raise SoundsError {
  let created = @sound.append_instrument(
    self.instruments(),
    name[:],
    description?,
  ) catch {
    error => raise InvalidInstrumentName(error)
  }
  let n = self.instruments.length()
  let updated = ReadOnlyArray::makei(n + 1, j => {
    if j < n {
      self.instruments[j]
    } else {
      (created, patch)
    }
  })
  { drums: self.drums, instruments: updated, sampler: self.sampler, }
}

///|
/// Build a `Catalog` combining `base`'s samples with this sound bank's
/// instruments (standard and host-defined).
pub fn Sounds::catalog(
  self : Sounds,
  base~ : @sound.Catalog = @sound.Catalog::standard(),
) -> @sound.Catalog raise SetupError {
  base.with_instruments(self.instruments()) catch {
    @sound.InvalidIdentifier(name)
    | @sound.ReservedName(name)
    | @sound.DuplicateName(name) => raise ConflictingVoiceName(name)
    err => raise ConflictingVoiceName(err.message())
  }
}

///|
/// Build a zero-allocation `CatalogBuffer` pre-bound to this sound bank's
/// instruments so live local sample staging enforces the shared namespace.
pub fn Sounds::catalog_buffer(self : Sounds) -> @sound.CatalogBuffer {
  let catalog = self.catalog() catch {
    _ => abort("validated sound bank cannot collide with standard catalog")
  }
  @sound.CatalogBuffer(catalog~)
}

///|
pub fn Sounds::sampler(self : Sounds) -> VoicePatch {
  self.sampler
}

///|
fn VoicePatch::pool(
  self : VoicePatch,
  ctx : @moondsp.DspContext,
) -> @moondsp.VoicePool[@moondsp.Control] raise @moondsp.VoicePoolError {
  @moondsp.VoicePool(
    self.patch,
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
  )
}

///|
/// Both schedulers use the same patches and mix controls. Only the compiled
/// scheduler needs a flat array in the score compiler's pool order.
priv struct Voices {
  sampler : @moondsp.VoicePool[@moondsp.Control]
  drums : Array[@moondsp.VoicePool[@moondsp.Control]]
  instruments : Array[@moondsp.VoicePool[@moondsp.Control]]
}

///|
fn Sounds::voices(
  self : Sounds,
  ctx : @moondsp.DspContext,
) -> Voices raise SetupError {
  let sampler = self.sampler.pool(ctx) catch {
    error => raise InvalidSampler(error)
  }
  let drums = @sound.Drum::all().map(d => {
    self.drum(d).pool(ctx) catch {
      error => raise InvalidDrum(d, error)
    }
  })
  let instruments : Array[@moondsp.VoicePool[@moondsp.Control]] = []
  for entry in self.instruments {
    let (inst, vp) = entry
    let pool = vp.pool(ctx) catch {
      error => raise InvalidInstrument(inst, error)
    }
    instruments.push(pool)
  }
  { sampler, drums, instruments, }
}

///|
let default_tempo : @transport.Tempo = @transport.Tempo(@mini.DEFAULT_BPM) catch {
  _ => abort("the default tempo is in range")
}

///|
fn scheduler_with_sounds(
  ctx : @moondsp.DspContext,
  sounds : Sounds,
) -> (@scheduler.PatternScheduler, @moondsp.VoicePool[@moondsp.Control]) raise SetupError {
  let { sampler, drums, instruments, } = sounds.voices(ctx)
  let scheduler = @scheduler.PatternScheduler::PatternScheduler(
    @port.key,
    tempo=default_tempo,
    ctx~,
    pools=[sampler] + drums + instruments,
    duck_trigger=1 + drum_index(Bd),
  ) catch {
    error => raise Scheduler(error)
  }
  (scheduler, sampler)
}

///|
/// The store is the source of truth. A loader can report success after
/// writing the wrong slot, or after forgetting to commit the waveform.
fn ensure_waveform(
  store : @moondsp.SampleStore,
  sample : @sound.Sample,
  load : ((@sound.Sample) -> Unit raise)?,
) -> Unit raise SampleError {
  let id = sample.number()
  if store.has(id~) {
    return
  }
  guard load is Some(load) else { raise Missing(sample) }
  load(sample) catch {
    reason => raise LoadFailed(sample, reason)
  }
  guard store.has(id~) else { raise NotInstalled(sample) }
}

///|
/// Play MoonBit patterns and songs block by block with this sound bank.
/// Samples come from the supplied context. The renderer mixes dry stereo
/// and can write separate reverb and delay sends for the host.
/// An offline host may supply a loader to resolve samples on demand. It
/// runs only for a missing waveform, before a block is committed.
pub fn Sounds::offline_renderer(
  self : Sounds,
  ctx : @moondsp.DspContext,
  tempo~ : @transport.Tempo = default_tempo,
  catalog~ : @sound.Catalog = @sound.Catalog::standard(),
  load_sample? : (@sound.Sample) -> Unit raise,
) -> @scheduler.OfflineRenderer raise SetupError {
  let _ = self.catalog(base=catalog)
  let voices = self.voices(ctx)
  let pools = @scheduler.VoicePools()
  let sampler = pools.add(voices.sampler)
  let drums = voices.drums.map(pool => pools.add(pool))
  let instruments = voices.instruments.map(pool => pools.add(pool))
  let unrouted = @scheduler.VoicePools().add(voices.sampler)
  @scheduler.OfflineRenderer(
    tempo~,
    ctx~,
    pools~,
    route=sound => {
      match sound {
        Hit(drum) => drums[drum_index(drum)]
        Note(instrument, ..) =>
          match self.instrument_index(instrument) {
            Some(slot) => instruments[slot]
            None => unrouted
          }
        Play(_, ..) => sampler
      }
    },
    require_sample=sample => {
      let id = sample.number()
      guard catalog.at(id) == Some(sample) else {
        raise SampleError::ForeignCatalog(sample)
      }
      ensure_waveform(ctx.samples(), sample, load_sample)
    },
    duck_trigger=drums[drum_index(Bd)],
  ) catch {
    error => raise Scheduler(error)
  }
}
