///|
/// Mini's voice-frame keys, which every sound a player plays binds.
fn voice_frame_bindings() -> Array[@moondsp.Binding[@moondsp.Control]] {
  [
    @moondsp.VoiceParam::Gain.binding(@moondsp.Control::Gain),
    @moondsp.VoiceParam::Pan.binding(@moondsp.Control::Pan),
    @moondsp.VoiceParam::ReverbSend.binding(@moondsp.Control::Room),
    @moondsp.VoiceParam::DelaySend.binding(@moondsp.Control::Delay),
    @moondsp.VoiceParam::Duck.binding(@moondsp.Control::Duck),
  ]
}

///|
/// Attach the player's voice-frame controls (`Gain`, `Pan`, `Room`, `Delay`, `Duck`)
/// inside a `Patch::build` callback.
pub fn bind_voice_frame(
  patch : @moondsp.PatchBuilder[@moondsp.Control],
) -> Unit {
  for binding in voice_frame_bindings() {
    match binding.target {
      Value(name~, min~, max~, default~) =>
        patch.value(key=binding.key, name~, min~, max~, default~)
      _ => ()
    }
  }
}

///|
/// Shared filter + envelope channel strip for every voice (`NoteVoice`,
/// `SamplerVoice`, and drum patches): binds the voice frame (`Gain`, `Pan`,
/// `Room`, `Delay`, `Duck`), envelope (`Gate`, `Attack`, `Decay`, `Sustain`,
/// `Release`), and filters (`Lpf`, `LpfResonance`, `Hpf`, `HpfResonance`).
pub fn shape_voice_chain(
  patch : @moondsp.PatchBuilder[@moondsp.Control],
  source : @moondsp.Signal[@moondsp.Control],
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double = 0.0,
  release~ : Double,
  lpf_hz~ : Double = 18000.0,
  lpf_q~ : Double = 0.707,
  hpf_hz~ : Double = 20.0,
  hpf_q~ : Double = 0.707,
  level~ : Double = 1.0,
) -> @moondsp.Signal[@moondsp.Control] {
  bind_voice_frame(patch)
  let env = patch
    .adsr(attack~, decay~, sustain~, release~)
    .named("env")
    .bind_gate(Gate)
    .bind(Attack, Attack)
    .bind(Decay, Decay)
    .bind(Sustain, Sustain)
    .bind(Release, Release)
  source
  .lowpass(cutoff_hz=lpf_hz, q=lpf_q)
  .named("lpf")
  .bind(Lpf, Cutoff)
  .bind(LpfResonance, Q)
  .highpass(cutoff_hz=hpf_hz, q=hpf_q)
  .named("hpf")
  .bind(Hpf, Cutoff)
  .bind(HpfResonance, Q)
  .shaped_by(env, level~)
  .named("env_gain")
}

///|
/// A voice's sound (drum, note instrument, or sampler): a bound patch and how
/// many voices it sounds at once. Its bindings say where the note's pitch goes
/// (`Note`, usually MIDI to Hz), the envelopes a note gates under `Gate`, the
/// voice frame's `Gain`, `Pan`, `Room`, `Delay` and `Duck` (`bind_voice_frame`),
/// and the voice's own keys. A key may drive several targets, each at its
/// binding's scale: a second oscillator, detuned at scale 2^(cents / 1200),
/// or an FM modulator and its depth (ADR-0038).
pub(all) struct VoicePatch {
  patch : @moondsp.Patch[@moondsp.Control]
  voices : Int32
}

///|
/// The player's standard note instrument: an oscillator through the shared
/// channel strip. `to_patch` builds its patch and controls.
pub(all) struct NoteVoice {
  waveform : @moondsp.Waveform
  attack : Double
  decay : Double
  sustain : Double
  release : Double
  lpf_hz : Double
  lpf_q : Double
  level : Double
  /// How many notes the instrument sounds at once.
  voices : Int32
}

///|
/// The voice's patch, bound to the voice frame, its pitch on the oscillator's
/// frequency, the gate of its envelope, and its envelope and filter controls.
/// Raises the field its patch refuses.
pub fn NoteVoice::to_patch(
  self : NoteVoice,
) -> VoicePatch raise @moondsp.PatchError {
  let patch = @moondsp.Patch::build((
    b : @moondsp.PatchBuilder[@moondsp.Control],
  ) => {
    let osc = b
      .oscillator(waveform=self.waveform, freq_hz=440.0)
      .named("osc")
      .bind(Note, Frequency, unit=MidiToHz)
    shape_voice_chain(
      b,
      osc,
      attack=self.attack,
      decay=self.decay,
      sustain=self.sustain,
      release=self.release,
      lpf_hz=self.lpf_hz,
      lpf_q=self.lpf_q,
      level=self.level,
    )
  })
  { patch, voices: self.voices, }
}

///|
/// The player's standard sampler: a sample player through the shared channel
/// strip. `to_patch` builds its patch and controls.
pub(all) struct SamplerVoice {
  attack : Double
  decay : Double
  sustain : Double
  release : Double
  lpf_hz : Double
  lpf_q : Double
  level : Double
  /// How many samples the sampler sounds at once.
  voices : Int32
}

///|
/// The sampler's patch, bound to the voice frame, sample number, pitch, speed,
/// trim bounds (`Begin`, `End`), envelope, and filters. Raises the field its
/// patch refuses.
pub fn SamplerVoice::to_patch(
  self : SamplerVoice,
) -> VoicePatch raise @moondsp.PatchError {
  let patch = @moondsp.Patch::build((
    b : @moondsp.PatchBuilder[@moondsp.Control],
  ) => {
    let sample = b
      .sample_player(number=0.0, pitch=60.0, speed=1.0)
      .named("sample")
      .bind(SampleNumber, Sample)
      .bind(Note, Pitch)
      .bind(Speed, Speed)
      .bind(Begin, Begin)
      .bind(End, End)
    shape_voice_chain(
      b,
      sample,
      attack=self.attack,
      decay=self.decay,
      sustain=self.sustain,
      release=self.release,
      lpf_hz=self.lpf_hz,
      lpf_q=self.lpf_q,
      level=self.level,
    )
  })
  { patch, voices: self.voices, }
}

///|
/// How a player's drums, instruments and samples sound. The browser host and
/// an offline renderer that must sound alike share one.
pub(all) struct Sounds {
  /// The patch and voice count each drum plays on.
  drum : (@sound.Drum) -> VoicePatch raise @moondsp.PatchError
  /// The patch and voice count each instrument plays on; `NoteVoice::to_patch`
  /// makes the standard one.
  instrument : (@sound.Instrument) -> VoicePatch raise @moondsp.PatchError
  /// The patch and voice count every sample plays on; `SamplerVoice::to_patch`
  /// makes the standard one.
  sampler : () -> VoicePatch raise @moondsp.PatchError
}

///|
/// A scheduler with a voice pool for every drum and instrument and one for
/// every sample, as `sounds` says. Pools read samples from `ctx`'s sample
/// store. Raises which sound makes no pool, or that the scheduler refuses
/// `ctx`'s format.
fn scheduler_with_sounds(
  ctx : @moondsp.DspContext,
  sounds : Sounds,
) -> (@scheduler.PatternScheduler, @moondsp.VoicePool) raise SetupError {
  let drums = @sound.Drum::all()
  let instruments = @sound.Instrument::all()
  let pools = @scheduler.VoicePools::VoicePools()
  let drum_pools = drums.map(drum => {
    let voice_patch = (sounds.drum)(drum) catch {
      error => raise InvalidDrumPatch(drum, error)
    }
    pools.add(
      @moondsp.VoicePool(voice_patch.patch, ctx, max_voices=voice_patch.voices) catch {
        error => raise InvalidDrum(drum, error)
      },
    )
  })
  let instrument_pools = instruments.map(instrument => {
    let voice_patch = (sounds.instrument)(instrument) catch {
      error => raise InvalidInstrumentPatch(instrument, error)
    }
    pools.add(
      @moondsp.VoicePool(voice_patch.patch, ctx, max_voices=voice_patch.voices) catch {
        error => raise InvalidInstrument(instrument, error)
      },
    )
  })
  let sampler_patch = (sounds.sampler)() catch {
    error => raise InvalidSamplerPatch(error)
  }
  let sampler = @moondsp.VoicePool(
    sampler_patch.patch,
    ctx,
    max_voices=sampler_patch.voices,
  ) catch {
    error => raise InvalidSampler(error)
  }
  let sampler_pool = pools.add(sampler)
  let route = (sound : @sound.Sound) => {
    match sound {
      Hit(Bd) => drum_pools[0]
      Hit(Sd) => drum_pools[1]
      Hit(Cp) => drum_pools[2]
      Hit(Hh) => drum_pools[3]
      Hit(Oh) => drum_pools[4]
      Note(Triangle, ..) => instrument_pools[0]
      Note(Bass, ..) => instrument_pools[1]
      Note(Pad, ..) => instrument_pools[2]
      Note(Pluck, ..) => instrument_pools[3]
      Note(Sawtooth, ..) => instrument_pools[4]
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
    duck_trigger=drum_pools[0],
  ) catch {
    _ => raise UnsupportedFormat
  }
  (scheduler, sampler)
}
