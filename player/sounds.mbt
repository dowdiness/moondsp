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
/// Create a drum instrument pool.
fn make_drum_pool(
  template : @moondsp.Patch[@moondsp.Control],
  ctx : @moondsp.DspContext,
) -> @moondsp.VoicePool raise @moondsp.VoicePoolError {
  @moondsp.VoicePool(
    // 8 voices = defensive headroom for .jux(f) patterns where f causes
    // same-sound overlap (e.g. the demo's hh*16? layer puts left's hh at
    // slot t and right's hh at slot 1-t — frequent coincidence at fine
    // subdivisions). Multi-sound patterns like s("bd sd hh sd").jux(rev)
    // do NOT need this headroom because per-pool pressure stays at 1.
    template,
    ctx,
    max_voices=8,
  )
}

///|
/// Shared filter + envelope + gain chain used by `NoteVoice` and `SamplerVoice`.
fn shape_voice_chain(
  patch : @moondsp.PatchBuilder[@moondsp.Control],
  source : @moondsp.Signal[@moondsp.Control],
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
  lpf_hz~ : Double,
  lpf_q~ : Double,
  level~ : Double,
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
  .highpass(cutoff_hz=20.0, q=0.707)
  .named("hpf")
  .bind(Hpf, Cutoff)
  .bind(HpfResonance, Q)
  .shaped_by(env, level~)
  .named("env_gain")
  .gain(1.0)
  .named("gain")
}

///|
/// A note instrument's sound: a bound patch and how many notes it sounds
/// at once. Its bindings say where the note's pitch goes (`Note`, usually
/// MIDI to Hz), the envelopes a note gates under `Gate`, the voice frame's
/// `Gain`, `Pan`, `Room`, `Delay` and `Duck` (`bind_voice_frame`), and the
/// instrument's own keys. A key may drive several targets, each at its
/// binding's scale: a second oscillator, detuned at scale 2^(cents / 1200),
/// or an FM modulator and its depth (ADR-0038). `NoteVoice::to_patch` makes
/// the player's standard instrument.
pub(all) struct VoicePatch {
  patch : @moondsp.Patch[@moondsp.Control]
  voices : Int32
}

///|
/// The player's standard note instrument: an oscillator through an envelope,
/// a low-pass and a high-pass. `to_patch` builds its patch and controls.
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
/// The sound of the sampler, which plays every sample: the envelope and
/// filters of an instrument over a sample player.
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
/// The one pool every sample plays on (ADR-0026). A note's sample number
/// and MIDI pitch, which the scheduler sets from its `Play` sound, are the
/// player's sample and pitch. Raises the field `voice`'s patch refuses, or
/// why its patch makes no pool.
fn make_sample_pool(
  voice : SamplerVoice,
  ctx : @moondsp.DspContext,
) -> @moondsp.VoicePool raise SetupError {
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
      .bind(LoopCycles, LoopSamples)
    shape_voice_chain(
      b,
      sample,
      attack=voice.attack,
      decay=voice.decay,
      sustain=voice.sustain,
      release=voice.release,
      lpf_hz=voice.lpf_hz,
      lpf_q=voice.lpf_q,
      level=voice.level,
    )
  }) catch {
    error => raise InvalidSamplerPatch(error)
  }
  @moondsp.VoicePool(patch, ctx, max_voices=voice.voices) catch {
    error => raise InvalidSampler(error)
  }
}

///|
/// How a player's drums, instruments and samples sound. The browser host and
/// an offline renderer that must sound alike share one.
pub(all) struct Sounds {
  /// The template each drum plays, which gates every envelope its output
  /// reaches.
  drum : (@sound.Drum) -> @moondsp.Patch[@moondsp.Control]
  /// The template each instrument plays notes on; `NoteVoice::to_patch`
  /// makes the standard one. Raises the field its graph refuses.
  instrument : (@sound.Instrument) -> VoicePatch raise @moondsp.PatchError
  /// The voice every sample plays on.
  sampler : SamplerVoice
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
    pools.add(
      make_drum_pool((sounds.drum)(drum), ctx) catch {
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
  let sampler = make_sample_pool(sounds.sampler, ctx)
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
