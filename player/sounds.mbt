///|
/// Mini's voice-frame keys, which every sound a player plays binds.
pub fn voice_frame_bindings() -> Array[
  @moondsp.ControlBinding[@moondsp.Control],
] {
  [
    @moondsp.VoiceParam::Gain.binding(@moondsp.Control::Gain),
    @moondsp.VoiceParam::Pan.binding(@moondsp.Control::Pan),
    @moondsp.VoiceParam::Send.binding(@moondsp.Control::Room),
    @moondsp.VoiceParam::DelaySend.binding(@moondsp.Control::Delay),
  ]
}

///|
/// `graph` bound to `bindings`, which the player makes valid for it.
fn bound(
  graph : @moondsp.AnalyzedGraph,
  bindings : Array[@moondsp.ControlBinding[@moondsp.Control]],
) -> @moondsp.BoundTemplate[@moondsp.Control] {
  @moondsp.BoundTemplate::of(graph, bindings) catch {
    error => abort("the player's bindings are valid: \{error}")
  }
}

///|
/// Create a drum instrument pool.
fn make_drum_pool(
  template : @moondsp.BoundTemplate[@moondsp.Control],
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
/// and its depth (ADR-0038). `NoteVoice::template` makes the player's
/// standard instrument.
pub(all) struct NoteTemplate {
  template : @moondsp.BoundTemplate[@moondsp.Control]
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
  /// Envelope depth, which sets the voice's level.
  amount : Double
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
) -> @moondsp.GraphDocument raise @moondsp.GraphDocumentError {
  @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(self.waveform, 440.0)),
    (
      "env",
      @moondsp.DspNode::adsr(
        attack=self.attack,
        decay=self.decay,
        sustain=self.sustain,
        release=self.release,
      ),
    ),
    (
      "lpf",
      @moondsp.DspNode::biquad(
        input="osc",
        mode=@moondsp.BiquadMode::LowPass,
        cutoff_hz=self.lpf_hz,
        q=self.lpf_q,
      ),
    ),
    (
      "hpf",
      @moondsp.DspNode::biquad(
        input="lpf",
        mode=@moondsp.BiquadMode::HighPass,
        cutoff_hz=20.0,
        q=0.707,
      ),
    ),
    (
      "env_gain",
      @moondsp.DspNode::envelope_gain(
        input="hpf",
        envelope="env",
        amount=self.amount,
      ),
    ),
    ("gain", @moondsp.DspNode::gain("env_gain", 1.0)),
    ("out", @moondsp.DspNode::output("gain")),
  ])
}

///|
/// The envelope and filter keys of the `NoteVoice` layout: `env` is the
/// ADSR, `lpf` the low-pass and `hpf` the high-pass.
fn envelope_and_filter_controls() -> Array[
  @moondsp.ControlBinding[@moondsp.Control],
] {
  let graph = (node : String, param, key) => {
    @moondsp.ControlBinding(
      key~,
      target=Graph(node~, param~, unit=Linear, scale=1.0),
    )
  }
  [
    graph("env", @moondsp.GraphParam::Attack, Attack),
    graph("env", @moondsp.GraphParam::Decay, Decay),
    graph("env", @moondsp.GraphParam::Sustain, Sustain),
    graph("env", @moondsp.GraphParam::Release, Release),
    graph("lpf", @moondsp.GraphParam::Cutoff, Lpf),
    graph("lpf", @moondsp.GraphParam::Q, LpfResonance),
    graph("hpf", @moondsp.GraphParam::Cutoff, Hpf),
    graph("hpf", @moondsp.GraphParam::Q, HpfResonance),
  ]
}

///|
/// The voice's graph, bound to the voice frame, its pitch on the oscillator's
/// frequency, the gate of its envelope, and its envelope and filter controls.
/// Raises the field its graph refuses.
pub fn NoteVoice::template(
  self : NoteVoice,
) -> NoteTemplate raise @moondsp.GraphDocumentError {
  let bindings = voice_frame_bindings()
  bindings.push(
    @moondsp.ControlBinding::graph(
      key=Note,
      node="osc",
      param=Frequency,
      unit=MidiToHz,
    ),
  )
  bindings.push(@moondsp.ControlBinding::gate(key=Gate, node="env"))
  bindings.append(envelope_and_filter_controls())
  {
    template: bound(@moondsp.AnalyzedGraph::analyze(self.graph()), bindings),
    voices: self.voices,
  }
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
  /// Envelope depth, which sets the voice's level.
  amount : Double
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
) -> @moondsp.GraphDocument raise @moondsp.GraphDocumentError {
  @moondsp.GraphDocument::of([
    (
      "sample",
      @moondsp.DspNode::sample_player(number=0.0, pitch=60.0, speed=1.0),
    ),
    (
      "env",
      @moondsp.DspNode::adsr(
        attack=self.attack,
        decay=self.decay,
        sustain=self.sustain,
        release=self.release,
      ),
    ),
    (
      "lpf",
      @moondsp.DspNode::biquad(
        input="sample",
        mode=@moondsp.BiquadMode::LowPass,
        cutoff_hz=self.lpf_hz,
        q=self.lpf_q,
      ),
    ),
    (
      "hpf",
      @moondsp.DspNode::biquad(
        input="lpf",
        mode=@moondsp.BiquadMode::HighPass,
        cutoff_hz=20.0,
        q=0.707,
      ),
    ),
    (
      "env_gain",
      @moondsp.DspNode::envelope_gain(
        input="hpf",
        envelope="env",
        amount=self.amount,
      ),
    ),
    ("gain", @moondsp.DspNode::gain("env_gain", 1.0)),
    ("out", @moondsp.DspNode::output("gain")),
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
  let graph = voice.graph() catch { error => raise InvalidSamplerGraph(error) }
  let bindings = voice_frame_bindings()
  bindings.append(envelope_and_filter_controls())
  bindings.append([
    @moondsp.ControlBinding::graph(
      key=SampleNumber,
      node="sample",
      param=@moondsp.GraphParam::Number,
    ),
    @moondsp.ControlBinding::graph(
      key=Note,
      node="sample",
      param=@moondsp.GraphParam::Pitch,
    ),
    @moondsp.ControlBinding::graph(
      key=Speed,
      node="sample",
      param=@moondsp.GraphParam::Speed,
    ),
    @moondsp.ControlBinding::graph(
      key=Begin,
      node="sample",
      param=@moondsp.GraphParam::Begin,
    ),
    @moondsp.ControlBinding::graph(
      key=End,
      node="sample",
      param=@moondsp.GraphParam::End,
    ),
    @moondsp.ControlBinding::gate(key=Gate, node="env"),
  ])
  @moondsp.VoicePool(
    bound(@moondsp.AnalyzedGraph::analyze(graph), bindings),
    ctx,
    max_voices=voice.voices,
  ) catch {
    error => raise InvalidSampler(error)
  }
}

///|
/// How a player's drums, instruments and samples sound. The browser host and
/// an offline renderer that must sound alike share one.
pub(all) struct Sounds {
  /// The template each drum plays, which gates every envelope its output
  /// reaches.
  drum : (@sound.Drum) -> @moondsp.BoundTemplate[@moondsp.Control]
  /// The template each instrument plays notes on; `NoteVoice::template`
  /// makes the standard one. Raises the field its graph refuses.
  instrument : (@sound.Instrument) -> NoteTemplate raise @moondsp.GraphDocumentError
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
    let template = (sounds.instrument)(instrument) catch {
      error => raise InvalidInstrumentGraph(instrument, error)
    }
    pools.add(
      @moondsp.VoicePool(template.template, ctx, max_voices=template.voices) catch {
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
