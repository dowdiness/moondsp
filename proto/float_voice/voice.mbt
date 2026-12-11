///|
/// A struck two-operator phase-modulation voice built only from this
/// package's candidates: the per-sample work of Sapling's STRIKE voice
/// (`examples/knob_synth/strike_voice` at Sapling 1d61b1d), so a board can
/// time it beside the `Double` voice in one firmware image. Six ramps (four
/// unfolded steps, drive and peak depth), three `AdsrCount` envelopes, two
/// `OscQ32` sines and a `Float` drive curve; nothing in `tick` uses `Double`.
///
/// The settings of one hit, prepared outside the render path. Steps are in
/// unfolded turns per sample, so pitch ramps and drops interpolate before
/// folding; every value is narrowed to `Float` here, once.
pub struct HitTuning {
  priv step : Float
  priv modulator_step : Float
  priv drop_step : Float
  priv drop_modulator_step : Float
  priv peak : Float
  priv drive : Float
  priv amplitude_decay : Double
  priv depth_decay : Double
  priv pitch_drop_decay : Double
  priv has_pitch_drop : Bool
}

///|
/// `step_turns` is the carrier's frequency over the sample rate, `ratio`
/// the modulator's frequency over the carrier's, `peak_turns` the peak
/// phase-modulation depth in turns, `pitch_drop_ratio` (at least 1) how far
/// above the carrier a hit starts, and lengths are in samples. Aborts when a
/// value is not finite or does not stay finite in `Float`.
pub fn HitTuning::HitTuning(
  step_turns~ : Double,
  ratio~ : Double,
  peak_turns~ : Double,
  decay_samples~ : Double,
  depth_decay_share~ : Double,
  pitch_drop_ratio~ : Double,
  pitch_drop_decay_samples~ : Double,
  drive~ : Double,
) -> HitTuning {
  let modulator = step_turns * ratio
  {
    step: narrow(step_turns),
    modulator_step: narrow(modulator),
    drop_step: narrow(step_turns * pitch_drop_ratio),
    drop_modulator_step: narrow(modulator * pitch_drop_ratio),
    peak: narrow(peak_turns),
    drive: narrow(drive),
    amplitude_decay: decay_samples,
    depth_decay: depth_decay_share * decay_samples,
    pitch_drop_decay: pitch_drop_decay_samples,
    has_pitch_drop: pitch_drop_ratio > 1.0,
  }
}

///|
/// `value` as `Float`, refusing one that is not finite or does not stay so.
fn narrow(value : Double) -> Float {
  let narrowed = Float::from_double(value)
  guard narrowed.is_finite() else { abort("not a finite Float setting") }
  narrowed
}

///|
pub struct HitVoice {
  priv attack : Double
  priv amplitude : AdsrCount
  priv depth : AdsrCount
  priv pitch_drop : AdsrCount
  priv pitch : RampFloat
  priv modulator_pitch : RampFloat
  priv drop_pitch : RampFloat
  priv drop_modulator_pitch : RampFloat
  priv drive : RampFloat
  priv peak : RampFloat
  priv carrier : OscQ32
  priv modulator : OscQ32
}

///|
/// A silent voice at rest on `tuning`. A hit rises over `attack_samples`;
/// pitch, drive and peak depth glide to a new hit's over `glide_samples`.
pub fn HitVoice::HitVoice(
  attack_samples~ : Double,
  glide_samples~ : Int32,
  tuning~ : HitTuning,
) -> HitVoice {
  let envelope = (decay : Double) => {
    AdsrCount(attack=attack_samples, decay~, sustain=0.0, release=0.0)
  }
  let ramp = (value : Float) => RampFloat(value, length=glide_samples)
  {
    attack: attack_samples,
    amplitude: envelope(tuning.amplitude_decay),
    depth: envelope(tuning.depth_decay),
    pitch_drop: envelope(tuning.pitch_drop_decay),
    pitch: ramp(tuning.step),
    modulator_pitch: ramp(tuning.modulator_step),
    drop_pitch: ramp(tuning.drop_step),
    drop_modulator_pitch: ramp(tuning.drop_modulator_step),
    drive: ramp(tuning.drive),
    peak: ramp(tuning.peak),
    carrier: OscQ32(),
    modulator: OscQ32(),
  }
}

///|
/// Strike with `tuning`, as STRIKE's `Voice::strike`: from silence the
/// pitch and drive move at once, otherwise they glide; amplitude and depth
/// rise from where they are.
pub fn HitVoice::strike(self : HitVoice, tuning : HitTuning) -> Unit {
  let from_silence = self.amplitude.level() == 0.0
  if from_silence {
    self.pitch.reset(tuning.step)
    self.modulator_pitch.reset(tuning.modulator_step)
    self.drop_pitch.reset(tuning.drop_step)
    self.drop_modulator_pitch.reset(tuning.drop_modulator_step)
    self.drive.reset(tuning.drive)
  } else {
    self.pitch.set_target(tuning.step)
    self.modulator_pitch.set_target(tuning.modulator_step)
    self.drop_pitch.set_target(tuning.drop_step)
    self.drop_modulator_pitch.set_target(tuning.drop_modulator_step)
    self.drive.set_target(tuning.drive)
  }
  if self.depth.level() == 0.0 {
    self.peak.reset(tuning.peak)
  } else {
    self.peak.set_target(tuning.peak)
  }
  if tuning.has_pitch_drop {
    self.pitch_drop.configure(
      attack=if from_silence { 0.0 } else { self.attack },
      decay=tuning.pitch_drop_decay,
      sustain=0.0,
      release=0.0,
    )
    self.pitch_drop.gate_on()
  } else {
    self.pitch_drop.reset()
  }
  self.amplitude.configure(
    attack=self.attack,
    decay=tuning.amplitude_decay,
    sustain=0.0,
    release=0.0,
  )
  self.amplitude.gate_on()
  self.depth.configure(
    attack=self.attack,
    decay=tuning.depth_decay,
    sustain=0.0,
    release=0.0,
  )
  self.depth.gate_on()
}

///|
/// The next sample: the carrier read `depth × peak` turns away by the
/// modulator, scaled by the amplitude and bent by the drive.
pub fn HitVoice::tick(self : HitVoice) -> Float {
  let base_pitch = self.pitch.tick()
  let base_modulator = self.modulator_pitch.tick()
  let drop = self.pitch_drop.tick()
  let curve = drop * drop
  let rest = (1.0 : Float) - curve
  let carrier_turns = curve * self.drop_pitch.tick() + rest * base_pitch
  let modulator_turns = curve * self.drop_modulator_pitch.tick() +
    rest * base_modulator
  let modulation = self.modulator.tick_sine(
    step=StepQ32::from_turns_float(modulator_turns),
  )
  let offset = self.depth.tick() * self.peak.tick() * modulation
  let carrier = self.carrier.tick_sine(
    step=StepQ32::from_turns_float(carrier_turns),
    phase_offset_turns=offset,
  )
  let raw = self.amplitude.tick() * carrier
  let drive = self.drive.tick()
  drive * raw / ((1.0 : Float) + (drive - 1.0) * raw.abs())
}

///|
/// Fill `samples` with the next samples.
pub fn HitVoice::render(self : HitVoice, samples : FixedArray[Float]) -> Unit {
  for i in 0..<samples.length() {
    samples[i] = self.tick()
  }
}
