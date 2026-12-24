///|
// 8 voices per drum gives headroom for `.jux(f)` patterns where left/right
// hits overlap at fine subdivisions (e.g. `hh*16?`).
const DRUM_VOICES : Int32 = 8

///|
fn kick_patch() -> @player.VoicePatch raise @player.VoicePatchError {
  // Pitch sweep 240 -> 60 Hz through the shared voice channel strip.
  @player.VoicePatch::build(voices=DRUM_VOICES, patch => {
    let gate = patch.gate(Gate)
    let pitch_envelope = patch.adsr(
      gate~,
      attack=0.0005,
      decay=0.04,
      sustain=0.0,
      release=0.04,
    )
    let pitch_hz = pitch_envelope.map_unit(min=60.0, max=240.0)
    @player.shape_voice(
      patch,
      patch.sine(pitch_hz),
      envelope=@player.Envelope(attack=0.0005, decay=0.12, release=0.08),
    )
  })
}

///|
fn snare_patch() -> @player.VoicePatch raise @player.VoicePatchError {
  @player.VoicePatch::build(voices=DRUM_VOICES, patch => {
    let rattle = patch.noise(seed=12345U).bandpass(cutoff_hz=1500.0, q=1.5)
    let body = patch.sine(patch.constant(180.0))
    @player.shape_voice(
      patch,
      rattle + body,
      envelope=@player.Envelope(attack=0.0005, decay=0.06, release=0.04),
    )
  })
}

///|
fn closed_hihat_patch() -> @player.VoicePatch raise @player.VoicePatchError {
  @player.VoicePatch::build(voices=DRUM_VOICES, patch => {
    let shimmer = patch.noise(seed=67890U).highpass(cutoff_hz=7000.0, q=1.5)
    @player.shape_voice(
      patch,
      shimmer,
      envelope=@player.Envelope(attack=0.0005, decay=0.025, release=0.015),
      level=0.8,
    )
  })
}

///|
fn open_hihat_patch() -> @player.VoicePatch raise @player.VoicePatchError {
  // Different noise seed from closed hi-hat so layered hits do not beat phase-coherently.
  @player.VoicePatch::build(voices=DRUM_VOICES, patch => {
    let shimmer = patch.noise(seed=24680U).highpass(cutoff_hz=6000.0, q=1.5)
    @player.shape_voice(
      patch,
      shimmer,
      envelope=@player.Envelope(attack=0.0005, decay=0.2, release=0.1),
      level=0.5,
    )
  })
}

///|
fn clap_patch() -> @player.VoicePatch raise @player.VoicePatchError {
  // Peak level 3.2 compensates the ~13 dB attenuation of Q=2.0 bandpass white noise.
  @player.VoicePatch::build(voices=DRUM_VOICES, patch => {
    let burst = patch.noise(seed=13579U).bandpass(cutoff_hz=1200.0, q=2.0)
    @player.shape_voice(
      patch,
      burst,
      envelope=@player.Envelope(attack=0.0005, decay=0.04, release=0.03),
      level=3.2,
    )
  })
}

///|
const SAMPLER_CUTOFF_HZ : Int32 = 18000

///|
/// Lowest whole-number sample rate for the standard patches. The sampler's
/// 18 kHz filter must sit strictly below the Nyquist frequency.
pub const MIN_SAMPLE_RATE : Int32 = 2 * SAMPLER_CUTOFF_HZ + 1

///|
/// The sound of the sampler. A sample plays from its onset for as long as
/// its note lasts, then fades over the release, like an instrument note.
fn sampler_voice() -> @player.SamplerVoice {
  {
    envelope: @player.Envelope(
      attack=0.001,
      decay=0.0,
      sustain=1.0,
      release=0.04,
    ),
    lowpass: @player.Filter(cutoff_hz=SAMPLER_CUTOFF_HZ.to_double()),
    level: 0.8,
    voices: 16,
  }
}

///|
/// The oscillators are not band-limited, so the brighter waveforms sit behind a
/// low-pass default. Triangle, the default sound, has 24 voices for a 5-note
/// chord × 4 layers of jux/stereo, so fewer steals click; the others have 12, a
/// 5-note chord under `.jux`.
let instrument_patches : ReadOnlyArray[
  (@sound.Sound, () -> @player.VoicePatch raise @player.VoicePatchError),
] = [
  (@sound.kick, kick_patch),
  (@sound.snare, snare_patch),
  (@sound.clap, clap_patch),
  (@sound.closed_hat, closed_hihat_patch),
  (@sound.open_hat, open_hihat_patch),
  (
    @sound.triangle,
    note_voice(
      Triangle,
      @player.Envelope(attack=0.002, decay=0.8, sustain=0.08, release=0.02),
      @player.Filter(cutoff_hz=8000.0),
      level=0.5,
      voices=24,
    ),
  ),
  (
    @sound.bass,
    note_voice(
      Saw,
      @player.Envelope(attack=0.003, decay=0.3, sustain=0.6, release=0.08),
      @player.Filter(cutoff_hz=700.0, q=1.2),
      level=0.45,
    ),
  ),
  (
    @sound.pad,
    note_voice(
      Saw,
      @player.Envelope(attack=0.4, decay=1.2, sustain=0.7, release=0.9),
      @player.Filter(cutoff_hz=1800.0),
      level=0.26,
    ),
  ),
  (
    @sound.pluck,
    note_voice(
      Square,
      @player.Envelope(attack=0.001, decay=0.18, release=0.12),
      @player.Filter(cutoff_hz=3000.0),
      level=0.42,
    ),
  ),
  (
    @sound.sawtooth,
    note_voice(
      Saw,
      @player.Envelope(attack=0.005, decay=0.2, sustain=0.7, release=0.12),
      @player.Filter(cutoff_hz=6000.0),
      level=0.34,
    ),
  ),
]

///|
fn note_voice(
  waveform : @moondsp.Waveform,
  envelope : @player.Envelope,
  lowpass : @player.Filter,
  level~ : Double,
  voices~ : Int32 = 12,
) -> () -> @player.VoicePatch raise @player.VoicePatchError {
  () => {
    @player.NoteVoice::{ waveform, envelope, lowpass, level, voices, }.to_patch()
  }
}

///|
fn instrument_patch(
  sound : @sound.Sound,
) -> @player.VoicePatch raise @player.VoicePatchError {
  guard instrument_patches.iter().find_first(entry => entry.0 == sound)
    is Some((_, build)) else {
    abort("no patch for the built-in instrument \{sound.name()}")
  }
  build()
}

///|
pub fn standard() -> @player.Sounds {
  try! Sounds(instrument=instrument_patch, sampler=() => {
    sampler_voice().to_patch()
  })
}
