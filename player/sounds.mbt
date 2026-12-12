///|
/// Attach the player's voice-frame controls (`Gain`, `Pan`, `ReverbSend`, `DelaySend`,
/// `Duck`) directly onto a `PatchBuilder` without intermediate binding wrappers.
pub fn bind_voice_frame(
  patch : @moondsp.PatchBuilder[@moondsp.Control],
) -> Unit {
  @moondsp.VoiceParam::Gain.bind_to(patch, @moondsp.Control::Gain)
  @moondsp.VoiceParam::Pan.bind_to(patch, @moondsp.Control::Pan)
  @moondsp.VoiceParam::ReverbSend.bind_to(patch, @moondsp.Control::ReverbSend)
  @moondsp.VoiceParam::DelaySend.bind_to(patch, @moondsp.Control::DelaySend)
  @moondsp.VoiceParam::Duck.bind_to(patch, @moondsp.Control::Duck)
}

///|
/// Shared filter + envelope channel strip for every voice (`NoteVoice`,
/// `SamplerVoice`, and drum patches): binds the voice frame (`Gain`, `Pan`,
/// `ReverbSend`, `DelaySend`, `Duck`), envelope (`Gate`, `Attack`, `Decay`, `Sustain`,
/// `Release`), and filters (`LowpassCutoff`, `LowpassResonance`, `HighpassCutoff`, `HighpassResonance`).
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
  bind_voice_frame(patch)
  let gate = patch.gate(Gate)
  let env = patch.adsr(
    gate~,
    attack~,
    decay~,
    sustain~,
    release~,
    attack_bind=@moondsp.ParamBind(Attack),
    decay_bind=@moondsp.ParamBind(Decay),
    sustain_bind=@moondsp.ParamBind(Sustain),
    release_bind=@moondsp.ParamBind(Release),
  )
  source
  .lowpass(
    cutoff_hz=lowpass_cutoff_hz,
    q=lowpass_q,
    cutoff_bind=@moondsp.ParamBind(LowpassCutoff),
    q_bind=@moondsp.ParamBind(LowpassResonance),
  )
  .highpass(
    cutoff_hz=highpass_cutoff_hz,
    q=highpass_q,
    cutoff_bind=@moondsp.ParamBind(HighpassCutoff),
    q_bind=@moondsp.ParamBind(HighpassResonance),
  )
  .apply_envelope(env, level~)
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
pub fn VoicePatch::new(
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
  VoicePatch::new(patch, voices~)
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
  VoicePatch::build(voices=self.voices, b => {
    let sample = b.sample_player(
      number=0.0,
      pitch=60.0,
      speed=1.0,
      number_bind=@moondsp.ParamBind(SampleNumber),
      pitch_bind=@moondsp.ParamBind(Note),
      speed_bind=@moondsp.ParamBind(Speed),
      begin_bind=@moondsp.ParamBind(Begin),
      end_bind=@moondsp.ParamBind(End),
      loop_samples_bind=@moondsp.ParamBind(LoopCycles),
    )
    shape_voice_chain(
      b,
      sample,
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
/// Why `Sounds::new` refused a sound bank definition.
#derive(Eq, Debug)
pub suberror SoundsError {
  /// A drum's voice patch failed to build.
  InvalidDrumVoice(@sound.Drum, VoicePatchError)
  /// An instrument's voice patch failed to build.
  InvalidInstrumentVoice(@sound.Instrument, VoicePatchError)
  /// The sampler's voice patch failed to build.
  InvalidSamplerVoice(VoicePatchError)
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
fn instrument_index(instrument : @sound.Instrument) -> Int32 {
  match instrument {
    Triangle => 0
    Bass => 1
    Pad => 2
    Pluck => 3
    Sawtooth => 4
  }
}

///|
/// A parsed, total sound bank for a player: every drum, every instrument, and
/// the sampler is already built and validated as a `VoicePatch`. The browser
/// host and offline renderer share one.
pub struct Sounds {
  priv drums : FixedArray[VoicePatch]
  priv instruments : FixedArray[VoicePatch]
  priv sampler : VoicePatch
}

///|
/// Parse all drums, instruments, and the sampler once into a total `Sounds`
/// bank. Raises `SoundsError` naming the exact sound that failed.
pub fn Sounds::new(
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
  let instrument_slots : FixedArray[VoicePatch?] = FixedArray::make(
    all_instruments.length(),
    None,
  )
  for i in all_instruments {
    let vp = instrument(i) catch {
      error => raise InvalidInstrumentVoice(i, error)
    }
    instrument_slots[instrument_index(i)] = Some(vp)
  }
  let instruments = FixedArray::makei(all_instruments.length(), i => {
    instrument_slots[i].unwrap()
  })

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
pub fn Sounds::instrument(
  self : Sounds,
  instrument : @sound.Instrument,
) -> VoicePatch {
  self.instruments[instrument_index(instrument)]
}

///|
pub fn Sounds::sampler(self : Sounds) -> VoicePatch {
  self.sampler
}

///|
/// A scheduler with a voice pool for every drum and instrument and one for
/// every sample, compiled from the already-parsed `sounds` bank against `ctx`.
fn scheduler_with_sounds(
  ctx : @moondsp.DspContext,
  sounds : Sounds,
) -> (@scheduler.PatternScheduler, @moondsp.VoicePool[@moondsp.Control]) raise SetupError {
  let pools = @scheduler.VoicePools::VoicePools()
  let sampler_vp = sounds.sampler()
  let sampler = @moondsp.VoicePool(
    sampler_vp.patch,
    ctx,
    max_voices=sampler_vp.voices,
    gate_key=@moondsp.Control::Gate,
  ) catch {
    error => raise InvalidSampler(error)
  }
  let sampler_pool = pools.add(sampler)

  let all_drums = @sound.Drum::all()
  let drum_slots : FixedArray[@scheduler.PoolId?] = FixedArray::make(
    all_drums.length(),
    None,
  )
  let mut bd_pool : @scheduler.PoolId? = None
  for d in all_drums {
    let vp = sounds.drum(d)
    let id = pools.add(
      @moondsp.VoicePool(
        vp.patch,
        ctx,
        max_voices=vp.voices,
        gate_key=@moondsp.Control::Gate,
      ) catch {
        error => raise InvalidDrum(d, error)
      },
    )
    drum_slots[drum_index(d)] = Some(id)
    if d is Bd {
      bd_pool = Some(id)
    }
  }
  let drum_pools = FixedArray::makei(all_drums.length(), i => {
    drum_slots[i].unwrap()
  })
  let bd_pool = bd_pool.unwrap()

  let all_instruments = @sound.Instrument::all()
  let instrument_slots : FixedArray[@scheduler.PoolId?] = FixedArray::make(
    all_instruments.length(),
    None,
  )
  for i in all_instruments {
    let vp = sounds.instrument(i)
    let id = pools.add(
      @moondsp.VoicePool(
        vp.patch,
        ctx,
        max_voices=vp.voices,
        gate_key=@moondsp.Control::Gate,
      ) catch {
        error => raise InvalidInstrument(i, error)
      },
    )
    instrument_slots[instrument_index(i)] = Some(id)
  }
  let instrument_pools = FixedArray::makei(all_instruments.length(), i => {
    instrument_slots[i].unwrap()
  })

  let route = (sound : @sound.Sound) => {
    match sound {
      Hit(d) => drum_pools[drum_index(d)]
      Note(i, ..) => instrument_pools[instrument_index(i)]
      Play(_, ..) => sampler_pool
    }
  }
  let tempo = @transport.Tempo(@mini.DEFAULT_BPM) catch {
    _ => abort("the default tempo is in range")
  }
  let scheduler = @scheduler.PatternScheduler::PatternScheduler(
    tempo~,
    ctx~,
    pools~,
    route~,
    duck_trigger=bd_pool,
  ) catch {
    _ => raise UnsupportedFormat
  }
  (scheduler, sampler)
}
