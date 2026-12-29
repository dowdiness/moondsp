///|
// 8 voices per drum gives headroom for `.jux(f)` patterns where left/right
// hits overlap at fine subdivisions (e.g. `hh*16?`).
const DRUM_VOICES : Int32 = 8

///|
fn kick_patch() -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  // Pitch sweep 240 -> 60 Hz through the shared voice channel strip.
  @sound_bank.VoicePatch::build(voices=DRUM_VOICES, patch => {
    let gate = patch.gate(Gate)
    let pitch_envelope = patch.adsr(
      gate~,
      attack=0.0005,
      decay=0.04,
      sustain=0.0,
      release=0.04,
    )
    let pitch_hz = pitch_envelope.map_unit(min=60.0, max=240.0)
    @sound_bank.shape_voice(
      patch,
      patch.sine(pitch_hz),
      envelope=@sound_bank.Envelope(attack=0.0005, decay=0.12, release=0.08),
    )
  })
}

///|
fn snare_patch() -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  @sound_bank.VoicePatch::build(voices=DRUM_VOICES, patch => {
    let rattle = patch.noise(seed=12345U).bandpass(cutoff_hz=1500.0, q=1.5)
    let body = patch.sine(patch.constant(180.0))
    @sound_bank.shape_voice(
      patch,
      rattle + body,
      envelope=@sound_bank.Envelope(attack=0.0005, decay=0.06, release=0.04),
    )
  })
}

///|
fn closed_hihat_patch() -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  @sound_bank.VoicePatch::build(voices=DRUM_VOICES, patch => {
    let shimmer = patch.noise(seed=67890U).highpass(cutoff_hz=7000.0, q=1.5)
    @sound_bank.shape_voice(
      patch,
      shimmer,
      envelope=@sound_bank.Envelope(attack=0.0005, decay=0.025, release=0.015),
      level=0.8,
    )
  })
}

///|
fn open_hihat_patch() -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  // Different noise seed from closed hi-hat so layered hits do not beat phase-coherently.
  @sound_bank.VoicePatch::build(voices=DRUM_VOICES, patch => {
    let shimmer = patch.noise(seed=24680U).highpass(cutoff_hz=6000.0, q=1.5)
    @sound_bank.shape_voice(
      patch,
      shimmer,
      envelope=@sound_bank.Envelope(attack=0.0005, decay=0.2, release=0.1),
      level=0.5,
    )
  })
}

///|
fn clap_patch() -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  // Peak level 3.2 compensates the ~13 dB attenuation of Q=2.0 bandpass white noise.
  @sound_bank.VoicePatch::build(voices=DRUM_VOICES, patch => {
    let burst = patch.noise(seed=13579U).bandpass(cutoff_hz=1200.0, q=2.0)
    @sound_bank.shape_voice(
      patch,
      burst,
      envelope=@sound_bank.Envelope(attack=0.0005, decay=0.04, release=0.03),
      level=3.2,
    )
  })
}

///|
/// The sound of the sampler. A sample plays from its onset for as long as
/// its note lasts, then fades over the release, like an instrument note.
fn sampler_voice() -> @sound_bank.SamplerVoice {
  {
    envelope: @sound_bank.Envelope(
      attack=0.001,
      decay=0.0,
      sustain=1.0,
      release=0.04,
    ),
    lowpass: @sound_bank.Filter(cutoff_hz=18000.0),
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
  (
    @palette.Sound,
    () -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError,
  ),
] = [
  (@palette.kick, kick_patch),
  (@palette.snare, snare_patch),
  (@palette.clap, clap_patch),
  (@palette.closed_hat, closed_hihat_patch),
  (@palette.open_hat, open_hihat_patch),
  (
    @palette.triangle,
    note_voice(
      Triangle,
      @sound_bank.Envelope(attack=0.002, decay=0.8, sustain=0.08, release=0.02),
      @sound_bank.Filter(cutoff_hz=8000.0),
      level=0.5,
      voices=24,
    ),
  ),
  (
    @palette.bass,
    note_voice(
      Saw,
      @sound_bank.Envelope(attack=0.003, decay=0.3, sustain=0.6, release=0.08),
      @sound_bank.Filter(cutoff_hz=700.0, q=1.2),
      level=0.45,
    ),
  ),
  (
    @palette.pad,
    note_voice(
      Saw,
      @sound_bank.Envelope(attack=0.4, decay=1.2, sustain=0.7, release=0.9),
      @sound_bank.Filter(cutoff_hz=1800.0),
      level=0.26,
    ),
  ),
  (
    @palette.pluck,
    note_voice(
      Square,
      @sound_bank.Envelope(attack=0.001, decay=0.18, release=0.12),
      @sound_bank.Filter(cutoff_hz=3000.0),
      level=0.42,
    ),
  ),
  (
    @palette.sawtooth,
    note_voice(
      Saw,
      @sound_bank.Envelope(attack=0.005, decay=0.2, sustain=0.7, release=0.12),
      @sound_bank.Filter(cutoff_hz=6000.0),
      level=0.34,
    ),
  ),
]

///|
fn note_voice(
  waveform : @moondsp.Waveform,
  envelope : @sound_bank.Envelope,
  lowpass : @sound_bank.Filter,
  level~ : Double,
  voices~ : Int32 = 12,
) -> () -> @sound_bank.VoicePatch raise @sound_bank.VoicePatchError {
  () => {
    @sound_bank.NoteVoice::{ waveform, envelope, lowpass, level, voices, }.to_patch()
  }
}

///|
pub fn standard() -> @sound_bank.Sounds {
  let patches = try! @instrument.read_instruments(@palette.written_text())
  for entry in instrument_patches {
    let (sound, build) = entry
    patches[sound.name()] = try! build()
  }
  try! @sound_bank.Sounds(instrument=sound => patches[sound.name()], sampler=() => {
    sampler_voice().to_patch()
  })
}
