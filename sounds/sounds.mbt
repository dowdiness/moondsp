///|
fn bd_template() -> @moondsp.GraphDocument {
  // Kick drum: pitch sweep 240→60 Hz + amplitude envelope. The pitch
  // envelope, scaled by 180 Hz over a 60 Hz base, drives the oscillator.
  try! @moondsp.GraphDocument::of([
    (
      "pitch_env",
      @moondsp.DspNode::adsr(
        attack=0.0005,
        decay=0.04,
        sustain=0.0,
        release=0.04,
      ),
    ),
    ("pitch_range", @moondsp.DspNode::gain("pitch_env", 180.0)),
    ("base_pitch", @moondsp.DspNode::constant(60.0)),
    ("pitch_mix", @moondsp.DspNode::mix("pitch_range", "base_pitch")),
    (
      "osc",
      @moondsp.DspNode::oscillator_from("pitch_mix", @moondsp.Waveform::Sine),
    ),
    (
      "amp_env",
      @moondsp.DspNode::adsr(
        attack=0.0005,
        decay=0.12,
        sustain=0.0,
        release=0.08,
      ),
    ),
    (
      "voice",
      @moondsp.DspNode::envelope_gain(
        input="osc",
        envelope="amp_env",
        amount=1.0,
      ),
    ),
    ("out", @moondsp.DspNode::output("voice")),
  ])
}

///|
fn sd_template() -> @moondsp.GraphDocument {
  // Snare: bandpass noise + sine body, amplitude envelope
  try! @moondsp.GraphDocument::of([
    ("noise", @moondsp.DspNode::noise(12345U)),
    (
      "filter",
      @moondsp.DspNode::biquad(
        input="noise",
        mode=@moondsp.BiquadMode::BandPass,
        cutoff_hz=1500.0,
        q=1.5,
      ),
    ),
    ("tone", @moondsp.DspNode::oscillator(@moondsp.Waveform::Sine, 180.0)),
    ("mix", @moondsp.DspNode::mix("filter", "tone")),
    (
      "env",
      @moondsp.DspNode::adsr(
        attack=0.0005,
        decay=0.06,
        sustain=0.0,
        release=0.04,
      ),
    ),
    (
      "voice",
      @moondsp.DspNode::envelope_gain(input="mix", envelope="env", amount=1.0),
    ),
    ("out", @moondsp.DspNode::output("voice")),
  ])
}

///|
fn hh_template() -> @moondsp.GraphDocument {
  // Hi-hat: high-pass filtered noise, short envelope
  try! @moondsp.GraphDocument::of([
    ("noise", @moondsp.DspNode::noise(67890U)),
    (
      "filter",
      @moondsp.DspNode::biquad(
        input="noise",
        mode=@moondsp.BiquadMode::HighPass,
        cutoff_hz=7000.0,
        q=1.5,
      ),
    ),
    (
      "env",
      @moondsp.DspNode::adsr(
        attack=0.0005,
        decay=0.025,
        sustain=0.0,
        release=0.015,
      ),
    ),
    (
      "voice",
      @moondsp.DspNode::envelope_gain(
        input="filter",
        envelope="env",
        amount=0.8,
      ),
    ),
    ("out", @moondsp.DspNode::output("voice")),
  ])
}

///|
fn oh_template() -> @moondsp.GraphDocument {
  // Open hi-hat: same shape as hh but longer decay + slightly lower
  // cutoff so it reads as "open" against the closed hh in patterns.
  // Different noise seed so layered hh + oh don't beat phase-coherently.
  try! @moondsp.GraphDocument::of([
    ("noise", @moondsp.DspNode::noise(24680U)),
    (
      "filter",
      @moondsp.DspNode::biquad(
        input="noise",
        mode=@moondsp.BiquadMode::HighPass,
        cutoff_hz=6000.0,
        q=1.5,
      ),
    ),
    (
      "env",
      @moondsp.DspNode::adsr(attack=0.0005, decay=0.2, sustain=0.0, release=0.1),
    ),
    (
      "voice",
      @moondsp.DspNode::envelope_gain(
        input="filter",
        envelope="env",
        amount=0.5,
      ),
    ),
    ("out", @moondsp.DspNode::output("voice")),
  ])
}

///|
fn cp_template() -> @moondsp.GraphDocument {
  // Clap: bandpass noise around 1.2 kHz with a sharp short envelope.
  // The classic 808 multi-burst texture would need a multi-tap envelope
  // primitive we don't have; a single sharp burst still reads as "clap"
  // distinct from sd (which has a tonal sine body and broader bandpass).
  try! @moondsp.GraphDocument::of([
    ("noise", @moondsp.DspNode::noise(13579U)),
    (
      "filter",
      @moondsp.DspNode::biquad(
        input="noise",
        mode=@moondsp.BiquadMode::BandPass,
        cutoff_hz=1200.0,
        q=2.0,
      ),
    ),
    (
      "env",
      @moondsp.DspNode::adsr(
        attack=0.0005,
        decay=0.04,
        sustain=0.0,
        release=0.03,
      ),
    ),
    (
      "voice",
      // 3.2 compensates the ~13 dB attenuation of Q=2.0 bandpass white noise.
      @moondsp.DspNode::envelope_gain(
        input="filter",
        envelope="env",
        amount=3.2,
      ),
    ),
    ("out", @moondsp.DspNode::output("voice")),
  ])
}

///|
/// The sound of each drum: its graph and envelopes.
fn drum_graph(drum : @sound.Drum) -> (@moondsp.GraphDocument, Array[String]) {
  match drum {
    Bd => (bd_template(), ["pitch_env", "amp_env"])
    Sd => (sd_template(), ["env"])
    Cp => (cp_template(), ["env"])
    Hh => (hh_template(), ["env"])
    Oh => (oh_template(), ["env"])
  }
}

///|
/// Each drum's graph bound to the voice frame, a hit gating its envelopes.
fn drum_template(
  drum : @sound.Drum,
) -> @moondsp.BoundTemplate[@moondsp.Control] {
  let (document, envelopes) = drum_graph(drum)
  let bindings = @player.voice_frame_bindings()
  for node in envelopes {
    bindings.push(@moondsp.ControlBinding::gate(key=Gate, node~))
  }
  @moondsp.BoundTemplate::of(
    @moondsp.AnalyzedGraph::analyze(document),
    bindings,
  ) catch {
    error => abort("the drum bindings are valid: \{error}")
  }
}

///|
/// The sound of the sampler. A sample plays from its onset for as long as
/// its note lasts, then fades over the release, like an instrument note.
fn sampler_voice() -> @player.SamplerVoice {
  {
    attack: 0.001,
    decay: 0.0,
    sustain: 1.0,
    release: 0.04,
    lpf_hz: 18000.0,
    lpf_q: 0.707,
    amount: 0.8,
    voices: 16,
  }
}

///|
/// The sound of each instrument. The oscillators are not band-limited, so
/// the brighter waveforms sit behind a low-pass default. Triangle, the
/// default, has 24 voices for a 5-note chord × 4 layers of jux/stereo, so
/// fewer steals click; the others have 12, a 5-note chord under `.jux`.
fn instrument_voice(instrument : @sound.Instrument) -> @player.NoteVoice {
  match instrument {
    // The default instrument is Triangle for now: Dsp Sine still crackles
    // in AudioWorklet probes, while JS sine and direct wasm tick-block are
    // clean. Follow-ups:
    // https://github.com/dowdiness/moondsp/issues/211
    // https://github.com/dowdiness/moondsp/issues/212
    Triangle =>
      {
        waveform: Triangle,
        attack: 0.002,
        decay: 0.8,
        sustain: 0.08,
        release: 0.02,
        lpf_hz: 8000.0,
        lpf_q: 0.707,
        amount: 0.5,
        voices: 24,
      }
    Bass =>
      {
        waveform: Saw,
        attack: 0.003,
        decay: 0.3,
        sustain: 0.6,
        release: 0.08,
        lpf_hz: 700.0,
        lpf_q: 1.2,
        amount: 0.45,
        voices: 12,
      }
    Pad =>
      {
        waveform: Saw,
        attack: 0.4,
        decay: 1.2,
        sustain: 0.7,
        release: 0.9,
        lpf_hz: 1800.0,
        lpf_q: 0.707,
        amount: 0.26,
        voices: 12,
      }
    Pluck =>
      {
        waveform: Square,
        attack: 0.001,
        decay: 0.18,
        sustain: 0.0,
        release: 0.12,
        lpf_hz: 3000.0,
        lpf_q: 0.707,
        amount: 0.42,
        voices: 12,
      }
    Sawtooth =>
      {
        waveform: Saw,
        attack: 0.005,
        decay: 0.2,
        sustain: 0.7,
        release: 0.12,
        lpf_hz: 6000.0,
        lpf_q: 0.707,
        amount: 0.34,
        voices: 12,
      }
  }
}

///|
pub fn standard() -> @player.Sounds {
  {
    drum: drum_template,
    instrument: instrument => instrument_voice(instrument).template(),
    sampler: sampler_voice(),
  }
}
