///|
/// Mini's voice-frame keys, which every pool binds.
fn voice_frame_bindings() -> @moondsp.ControlBindingBuilder[@moondsp.Control] {
  let bindings : @moondsp.ControlBindingBuilder[@moondsp.Control] = @moondsp.ControlBindingBuilder()
  bindings
  .bind_voice(key=Gain, param=Gain)
  .bind_voice(key=Pan, param=Pan)
  .bind_voice(key=Room, param=Send)
}

///|
/// `bindings` with each of `controls` added, in order.
fn with_controls(
  bindings : @moondsp.ControlBindingBuilder[@moondsp.Control],
  controls : Array[@moondsp.ControlBinding[@moondsp.Control]],
) -> @moondsp.ControlBindingBuilder[@moondsp.Control] {
  for control in controls {
    ignore(bindings.add(control))
  }
  bindings
}

///|
/// Create a drum instrument pool (voice-frame bindings only).
fn make_drum_pool(
  graph : @moondsp.AnalyzedGraph,
  ctx : @moondsp.DspContext,
) -> @moondsp.BoundVoicePool raise @moondsp.BoundVoicePoolError {
  @moondsp.BoundVoicePool(
    // 8 voices = defensive headroom for .jux(f) patterns where f causes
    // same-sound overlap (e.g. the demo's hh*16? layer puts left's hh at
    // slot t and right's hh at slot 1-t — frequent coincidence at fine
    // subdivisions). Multi-sound patterns like s("bd sd hh sd").jux(rev)
    // do NOT need this headroom because per-pool pressure stays at 1.
    graph,
    ctx,
    voice_frame_bindings(),
    max_voices=8,
  )
}

///|
/// A note instrument's sound: any graph, where its pitch goes, the controls
/// it follows, and how many notes it sounds at once. The player binds the
/// note's pitch in Hz (`Note`, MIDI to Hz) to `pitch_node`'s `pitch_slot`,
/// and the voice-frame `Gain`, `Pan` and `Room` to every voice, as it does
/// for drums; `controls` binds the instrument's own keys. A key may drive
/// several targets, each at its binding's scale, so `controls` may bind
/// `Note` again: a second oscillator, detuned at scale 2^(cents / 1200), or
/// an FM modulator and its depth (ADR-0038). No key binds one target twice.
/// `NoteVoice::template` makes the player's standard instrument.
pub(all) struct NoteTemplate {
  graph : @moondsp.AnalyzedGraph
  pitch_node : String
  pitch_slot : @moondsp.GraphParamSlot
  controls : Array[@moondsp.ControlBinding[@moondsp.Control]]
  voices : Int32
}

///|
/// Create a note instrument pool from its template.
fn make_note_pool(
  template : NoteTemplate,
  ctx : @moondsp.DspContext,
) -> @moondsp.BoundVoicePool raise @moondsp.BoundVoicePoolError {
  @moondsp.BoundVoicePool(
    template.graph,
    ctx,
    // The pitch slot binds before `controls`, so it is `Note`'s first and
    // primary target.
    with_controls(
      voice_frame_bindings().bind(
        key=Note,
        node=template.pitch_node,
        slot=template.pitch_slot,
        unit=MidiToHz,
      ),
      template.controls,
    ),
    max_voices=template.voices,
  )
}

///|
/// The player's standard note instrument: an oscillator through an envelope,
/// a low-pass and a high-pass. `template` builds its graph and controls.
pub(all) struct NoteVoice {
  waveform : @moondsp.Waveform
  attack_ms : Double
  decay_ms : Double
  sustain : Double
  release_ms : Double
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
/// Value0: a constant -> oscillator_from path crackled on sustained notes.
fn NoteVoice::graph(self : NoteVoice) -> @moondsp.GraphDocument {
  // Constant, distinct names and references: the document is always valid.
  try! @moondsp.GraphDocument::of([
    ("osc", @moondsp.DspNode::oscillator(self.waveform, 440.0)),
    (
      "env",
      @moondsp.DspNode::adsr(
        attack_ms=self.attack_ms,
        decay_ms=self.decay_ms,
        sustain=self.sustain,
        release_ms=self.release_ms,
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
  let graph = (node : String, slot, key, unit) => {
    @moondsp.ControlBinding(key~, target=Graph(node~, slot~, unit~, scale=1.0))
  }
  [
    graph("env", @moondsp.GraphParamSlot::Value0, Attack, SecondsToMs),
    graph("env", @moondsp.GraphParamSlot::Value1, Decay, Linear),
    graph("env", @moondsp.GraphParamSlot::Value2, Sustain, Linear),
    graph("env", @moondsp.GraphParamSlot::Value3, Release, SecondsToMs),
    graph("lpf", @moondsp.GraphParamSlot::Value0, Lpf, Linear),
    graph("lpf", @moondsp.GraphParamSlot::Value1, LpfResonance, Linear),
    graph("hpf", @moondsp.GraphParamSlot::Value0, Hpf, Linear),
    graph("hpf", @moondsp.GraphParamSlot::Value1, HpfResonance, Linear),
  ]
}

///|
/// The voice's graph, its envelope and filter controls, and its pitch on the
/// oscillator's frequency.
pub fn NoteVoice::template(self : NoteVoice) -> NoteTemplate {
  {
    graph: @moondsp.AnalyzedGraph::analyze(self.graph()),
    pitch_node: "osc",
    pitch_slot: Value0,
    controls: envelope_and_filter_controls(),
    voices: self.voices,
  }
}

///|
/// The sound of the sampler, which plays every sample: the envelope and
/// filters of an instrument over a sample player.
pub(all) struct SamplerVoice {
  attack_ms : Double
  decay_ms : Double
  sustain : Double
  release_ms : Double
  lpf_hz : Double
  lpf_q : Double
  /// Envelope depth, which sets the voice's level.
  amount : Double
  /// How many samples the sampler sounds at once.
  voices : Int32
}

///|
/// The `NoteVoice` layout with a sample player named `sample`: `env` is the
/// ADSR, `lpf` the low-pass and `hpf` the high-pass. The player starts on no
/// sample, which is silence.
fn SamplerVoice::graph(self : SamplerVoice) -> @moondsp.GraphDocument {
  // Constant, distinct names and references: the document is always valid.
  try! @moondsp.GraphDocument::of([
    (
      "sample",
      @moondsp.DspNode::sample_player(number=-1.0, pitch=60.0, speed=1.0),
    ),
    (
      "env",
      @moondsp.DspNode::adsr(
        attack_ms=self.attack_ms,
        decay_ms=self.decay_ms,
        sustain=self.sustain,
        release_ms=self.release_ms,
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
/// player's sample and pitch.
fn make_sample_pool(
  voice : SamplerVoice,
  ctx : @moondsp.DspContext,
) -> @moondsp.BoundVoicePool raise @moondsp.BoundVoicePoolError {
  @moondsp.BoundVoicePool(
    @moondsp.AnalyzedGraph::analyze(voice.graph()),
    ctx,
    with_controls(voice_frame_bindings(), envelope_and_filter_controls())
    .bind(key=SampleNumber, node="sample", slot=@moondsp.GraphParamSlot::Value0)
    .bind(key=Note, node="sample", slot=@moondsp.GraphParamSlot::Value1)
    .bind(key=Speed, node="sample", slot=@moondsp.GraphParamSlot::Value2)
    .bind(key=Begin, node="sample", slot=@moondsp.GraphParamSlot::Value3)
    .bind(key=End, node="sample", slot=@moondsp.GraphParamSlot::Value4),
    max_voices=voice.voices,
  )
}

///|
/// How a player's drums, instruments and samples sound. The browser host and
/// an offline renderer that must sound alike share one.
pub(all) struct Sounds {
  /// The graph each drum plays.
  drum : (@score.Drum) -> @moondsp.AnalyzedGraph
  /// The template each instrument plays notes on; `NoteVoice::template`
  /// makes the standard one.
  instrument : (@score.Instrument) -> NoteTemplate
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
) -> (@scheduler.PatternScheduler, @moondsp.BoundVoicePool) raise SetupError {
  let drums = @score.Drum::all()
  let instruments = @score.Instrument::all()
  // `pools` holds the drums, then the instruments, each in `all()` order,
  // then the sampler, which every sample plays on.
  let pools : Array[@moondsp.BoundVoicePool] = []
  for drum in drums {
    pools.push(
      make_drum_pool((sounds.drum)(drum), ctx) catch {
        error => raise InvalidDrum(drum, error)
      },
    )
  }
  for instrument in instruments {
    pools.push(
      make_note_pool((sounds.instrument)(instrument), ctx) catch {
        error => raise InvalidInstrument(instrument, error)
      },
    )
  }
  pools.push(
    make_sample_pool(sounds.sampler, ctx) catch {
      error => raise InvalidSampler(error)
    },
  )
  // `all()` lists every constructor, so each search finds its sound.
  let route = (sound : @score.Sound) => {
    match sound {
      Hit(d) => drums.search(d).unwrap()
      Note(i, ..) => drums.length() + instruments.search(i).unwrap()
      Play(_, ..) => drums.length() + instruments.length()
    }
  }
  let scheduler = @scheduler.PatternScheduler(
    bpm=@mini.DEFAULT_BPM,
    ctx~,
    pools~,
    route~,
  ) catch {
    _ => raise UnsupportedFormat
  }
  (scheduler, pools.last().unwrap())
}
