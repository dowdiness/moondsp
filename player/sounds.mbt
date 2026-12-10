///|
/// Mini's voice-frame keys, which every sound a player plays binds.
pub fn voice_frame_bindings() -> Array[@moondsp.Binding[@moondsp.Control]] {
  [
    @moondsp.VoiceParam::Gain.binding(@moondsp.Control::Gain),
    @moondsp.VoiceParam::Pan.binding(@moondsp.Control::Pan),
    @moondsp.VoiceParam::ReverbSend.binding(@moondsp.Control::Room),
    @moondsp.VoiceParam::DelaySend.binding(@moondsp.Control::Delay),
  ]
}

///|
/// Attach the player's voice-frame controls (`Gain`, `Pan`, `Room`, `Delay`)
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
/// `graph` bound to `bindings`, which the player makes valid for it.
fn bound(
  patch : @moondsp.Patch[Unit],
  bindings : Array[@moondsp.Binding[@moondsp.Control]],
) -> @moondsp.Patch[@moondsp.Control] {
  patch.with_controls(bindings) catch {
    error => abort("the player's bindings are valid: \{error}")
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
/// A note instrument's sound: a bound template and how many notes it sounds
/// at once. Its bindings say where the note's pitch goes (`Note`, usually
/// MIDI to Hz), the envelopes a note gates under `Gate`, the voice frame's
/// `Gain`, `Pan` and `Room` (`voice_frame_bindings`), and the instrument's
/// own keys. A key may drive several targets, each at its binding's scale: a
/// second oscillator, detuned at scale 2^(cents / 1200), or an FM modulator
/// and its depth (ADR-0038). `NoteVoice::to_patch` makes the player's
/// standard instrument.
pub(all) struct VoicePatch {
  patch : @moondsp.Patch[@moondsp.Control]
  voices : Int32
}

///|
/// The player's standard note instrument: an oscillator through an envelope,
/// a low-pass and a high-pass. `template` builds its graph and controls.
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
/// The oscillator, adsr, low-pass, high-pass, envelope gain, voice gain and
/// output nodes in order; the pitch binds directly to the oscillator's
/// frequency: a constant -> oscillator_from path crackled on sustained notes.
/// Raises the field the document refuses.
fn NoteVoice::graph(
  self : NoteVoice,
) -> @moondsp.Patch[Unit] raise @moondsp.PatchError {
  @moondsp.Patch([
    ("osc", @moondsp.Node::oscillator(self.waveform, 440.0)),
    (
      "env",
      @moondsp.Node::adsr(
        attack=self.attack,
        decay=self.decay,
        sustain=self.sustain,
        release=self.release,
      ),
    ),
    (
      "lpf",
      @moondsp.Node::biquad(
        input="osc",
        mode=@moondsp.BiquadMode::LowPass,
        cutoff_hz=self.lpf_hz,
        q=self.lpf_q,
      ),
    ),
    (
      "hpf",
      @moondsp.Node::biquad(
        input="lpf",
        mode=@moondsp.BiquadMode::HighPass,
        cutoff_hz=20.0,
        q=0.707,
      ),
    ),
    (
      "env_gain",
      @moondsp.Node::envelope_gain(
        input="hpf",
        envelope="env",
        level=self.level,
      ),
    ),
    ("gain", @moondsp.Node::gain("env_gain", 1.0)),
    ("out", @moondsp.Node::output("gain")),
  ])
}

///|
/// The envelope and filter keys of the `NoteVoice` layout: `env` is the
/// ADSR, `lpf` the low-pass and `hpf` the high-pass.
fn envelope_and_filter_controls() -> Array[@moondsp.Binding[@moondsp.Control]] {
  let graph = (node : String, param, key) => {
    @moondsp.Binding(key~, target=Param(node~, param~, unit=Linear, scale=1.0))
  }
  [
    graph("env", @moondsp.NodeParam::Attack, Attack),
    graph("env", @moondsp.NodeParam::Decay, Decay),
    graph("env", @moondsp.NodeParam::Sustain, Sustain),
    graph("env", @moondsp.NodeParam::Release, Release),
    graph("lpf", @moondsp.NodeParam::Cutoff, Lpf),
    graph("lpf", @moondsp.NodeParam::Q, LpfResonance),
    graph("hpf", @moondsp.NodeParam::Cutoff, Hpf),
    graph("hpf", @moondsp.NodeParam::Q, HpfResonance),
  ]
}

///|
/// The voice's graph, bound to the voice frame, its pitch on the oscillator's
/// frequency, the gate of its envelope, and its envelope and filter controls.
/// Raises the field its graph refuses.
pub fn NoteVoice::to_patch(
  self : NoteVoice,
) -> VoicePatch raise @moondsp.PatchError {
  let bindings = voice_frame_bindings()
  bindings.push(
    @moondsp.Binding::param(
      key=Note,
      node="osc",
      param=Frequency,
      unit=MidiToHz,
    ),
  )
  bindings.push(@moondsp.Binding::gate(key=Gate, node="env"))
  bindings.append(envelope_and_filter_controls())
  { patch: bound(self.graph(), bindings), voices: self.voices, }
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
/// The `NoteVoice` layout with a sample player named `sample`: `env` is the
/// ADSR, `lpf` the low-pass and `hpf` the high-pass. Each note sets the
/// player's sample and pitch.
/// Raises the field the document refuses.
fn SamplerVoice::graph(
  self : SamplerVoice,
) -> @moondsp.Patch[Unit] raise @moondsp.PatchError {
  @moondsp.Patch([
    ("sample", @moondsp.Node::sample_player(number=0.0, pitch=60.0, speed=1.0)),
    (
      "env",
      @moondsp.Node::adsr(
        attack=self.attack,
        decay=self.decay,
        sustain=self.sustain,
        release=self.release,
      ),
    ),
    (
      "lpf",
      @moondsp.Node::biquad(
        input="sample",
        mode=@moondsp.BiquadMode::LowPass,
        cutoff_hz=self.lpf_hz,
        q=self.lpf_q,
      ),
    ),
    (
      "hpf",
      @moondsp.Node::biquad(
        input="lpf",
        mode=@moondsp.BiquadMode::HighPass,
        cutoff_hz=20.0,
        q=0.707,
      ),
    ),
    (
      "env_gain",
      @moondsp.Node::envelope_gain(
        input="hpf",
        envelope="env",
        level=self.level,
      ),
    ),
    ("gain", @moondsp.Node::gain("env_gain", 1.0)),
    ("out", @moondsp.Node::output("gain")),
  ])
}

///|
/// The one pool every sample plays on (ADR-0026). A note's sample number
/// and MIDI pitch, which the scheduler sets from its `Play` sound, are the
/// player's sample and pitch. Raises the field `voice`'s graph refuses, or
/// why its template makes no pool.
fn make_sample_pool(
  voice : SamplerVoice,
  ctx : @moondsp.DspContext,
) -> @moondsp.VoicePool raise SetupError {
  let graph = voice.graph() catch { error => raise InvalidSamplerPatch(error) }
  let bindings = voice_frame_bindings()
  bindings.append(envelope_and_filter_controls())
  bindings.append([
    @moondsp.Binding::param(
      key=SampleNumber,
      node="sample",
      param=@moondsp.NodeParam::Sample,
    ),
    @moondsp.Binding::param(
      key=Note,
      node="sample",
      param=@moondsp.NodeParam::Pitch,
    ),
    @moondsp.Binding::param(
      key=Speed,
      node="sample",
      param=@moondsp.NodeParam::Speed,
    ),
    @moondsp.Binding::param(
      key=Begin,
      node="sample",
      param=@moondsp.NodeParam::Begin,
    ),
    @moondsp.Binding::param(
      key=End,
      node="sample",
      param=@moondsp.NodeParam::End,
    ),
    @moondsp.Binding::gate(key=Gate, node="env"),
  ])
  @moondsp.VoicePool(bound(graph, bindings), ctx, max_voices=voice.voices) catch {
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
  ) catch {
    _ => raise UnsupportedFormat
  }
  (scheduler, sampler)
}
