///|
// 8 voices per drum gives headroom for `.jux(f)` patterns where left/right
// hits overlap at fine subdivisions (e.g. `hh*16?`).
const DRUM_VOICES : Int32 = 8

///|
fn kick_patch() -> @moondsp.Patch[@moondsp.Control] {
  // Pitch sweep 240 -> 60 Hz through the shared voice channel strip.
  try! @moondsp.Patch::build(patch => {
    let pitch_envelope = patch
      .adsr(attack=0.0005, decay=0.04, sustain=0.0, release=0.04)
      .named("pitch_env")
      .bind_gate(Gate)
    let pitch_hz = pitch_envelope.scale_unit(from=60.0, to=240.0)
    let body = patch.sine_from(pitch_hz)
    @player.shape_voice_chain(
      patch,
      body,
      attack=0.0005,
      decay=0.12,
      sustain=0.0,
      release=0.08,
      lpf_hz=18000.0,
      lpf_q=0.707,
      level=1.0,
    )
  })
}

///|
fn snare_patch() -> @moondsp.Patch[@moondsp.Control] {
  try! @moondsp.Patch::build(patch => {
    let rattle = patch.noise(seed=12345U).bandpass(cutoff_hz=1500.0, q=1.5)
    let body = patch.sine(180.0)
    @player.shape_voice_chain(
      patch,
      rattle + body,
      attack=0.0005,
      decay=0.06,
      sustain=0.0,
      release=0.04,
      lpf_hz=18000.0,
      lpf_q=0.707,
      level=1.0,
    )
  })
}

///|
fn closed_hihat_patch() -> @moondsp.Patch[@moondsp.Control] {
  try! @moondsp.Patch::build(patch => {
    let shimmer = patch.noise(seed=67890U).highpass(cutoff_hz=7000.0, q=1.5)
    @player.shape_voice_chain(
      patch,
      shimmer,
      attack=0.0005,
      decay=0.025,
      sustain=0.0,
      release=0.015,
      lpf_hz=18000.0,
      lpf_q=0.707,
      level=0.8,
    )
  })
}

///|
fn open_hihat_patch() -> @moondsp.Patch[@moondsp.Control] {
  // Different noise seed from closed hi-hat so layered hits do not beat phase-coherently.
  try! @moondsp.Patch::build(patch => {
    let shimmer = patch.noise(seed=24680U).highpass(cutoff_hz=6000.0, q=1.5)
    @player.shape_voice_chain(
      patch,
      shimmer,
      attack=0.0005,
      decay=0.2,
      sustain=0.0,
      release=0.1,
      lpf_hz=18000.0,
      lpf_q=0.707,
      level=0.5,
    )
  })
}

///|
fn clap_patch() -> @moondsp.Patch[@moondsp.Control] {
  // Peak level 3.2 compensates the ~13 dB attenuation of Q=2.0 bandpass white noise.
  try! @moondsp.Patch::build(patch => {
    let burst = patch.noise(seed=13579U).bandpass(cutoff_hz=1200.0, q=2.0)
    @player.shape_voice_chain(
      patch,
      burst,
      attack=0.0005,
      decay=0.04,
      sustain=0.0,
      release=0.03,
      lpf_hz=18000.0,
      lpf_q=0.707,
      level=3.2,
    )
  })
}

///|
/// Each drum's voice patch, routed through the same channel strip as synths and samples.
fn drum_patch(drum : @sound.Drum) -> @player.VoicePatch {
  let patch = match drum {
    Bd => kick_patch()
    Sd => snare_patch()
    Cp => clap_patch()
    Hh => closed_hihat_patch()
    Oh => open_hihat_patch()
  }
  { patch, voices: DRUM_VOICES, }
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
    level: 0.8,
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
        level: 0.5,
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
        level: 0.45,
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
        level: 0.26,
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
        level: 0.42,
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
        level: 0.34,
        voices: 12,
      }
  }
}

///|
pub fn standard() -> @player.Sounds {
  {
    drum: drum_patch,
    instrument: instrument => instrument_voice(instrument).to_patch(),
    sampler: sampler_voice(),
  }
}
