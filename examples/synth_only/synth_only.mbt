///|
/// Custom synth voice keys for direct `VoicePool` rendering without `mini`,
/// `player`, or `scheduler`.
#derive(Eq)
pub(all) enum SynthKey {
  Gate
  Note
  Brightness
}

///|
/// Build a polyphonic subtractive voice patch with `sound_bank` using both
/// per-voice (`InstrumentBuilder`) and shared-body (`BodyBuilder`) controls.
pub fn warm_lead() -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  @sound_bank.VoicePatch::instrument(
    voices=4,
    voice=(patch, controls) => {
      let bright = controls.follow("bright", min=0.0, max=1.0, default=0.5)
      let detune = controls.onset("detune", min=0.0, max=1.0, default=0.2)
      let freq = controls.pitch()
      let osc = patch.oscillator(freq, waveform=Saw) +
        patch.oscillator(
          freq * detune.range(low=1.0, high=1.01),
          waveform=Triangle,
        )
      let env = patch.adsr(
        gate=controls.gate(),
        attack=0.005,
        decay=0.15,
        sustain=0.6,
        release=0.1,
      )
      osc
      .lowpass(cutoff_hz=bright.range(low=400.0, high=6000.0), q=1.0)
      .shaped_by(env, level=0.4)
    },
    body=(patch, controls) => {
      let tone = controls.live("tone", min=0.0, max=1.0, default=0.8)
      patch
      .stereo_input()
      .lowpass(cutoff_hz=tone.range(low=800.0, high=12000.0), q=0.707)
    },
  )
}

///|
/// Build a standalone graph patch for direct `VoicePool` synthesis.
pub fn direct_synth_patch() -> @moondsp.Patch[SynthKey] raise @moondsp.PatchError {
  @moondsp.Patch::build(patch => {
    let freq = patch.param(Note, default=440.0, unit=MidiToHz)
    let cutoff = patch.bind(Brightness, default=2400.0)
    let env = patch.adsr(
      gate=patch.gate(Gate),
      attack=0.002,
      decay=0.05,
      sustain=0.5,
      release=0.02,
    )
    patch
    .oscillator(freq, waveform=Saw)
    .lowpass(cutoff_hz=cutoff, q=0.8)
    .shaped_by(env, level=0.5)
  })
}
