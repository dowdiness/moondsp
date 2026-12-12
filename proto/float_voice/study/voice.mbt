///|
/// A struck two-operator phase-modulation voice built only from the
/// candidates: the per-sample work of Sapling's STRIKE voice
/// (`examples/knob_synth/strike_voice` at Sapling 1d61b1d), so a board can
/// time it beside the `Double` voice in one firmware image. Six ramps (four
/// unfolded steps, drive and peak depth), three envelopes, two Q0.32 sines
/// and a `Float` drive curve; nothing in `tick` uses `Double`.
///
/// The settings of one hit, prepared outside the render path. Steps are in
/// unfolded turns per sample, so pitch ramps and drops interpolate before
/// folding; every value is narrowed to `Float` and every length rounded up
/// to whole ticks here, once.
pub struct HitTuning {
  priv step : Float
  priv modulator_step : Float
  priv drop_step : Float
  priv drop_modulator_step : Float
  priv peak : Float
  priv drive : Float
  priv amplitude_decay : @float_voice.Ticks
  priv depth_decay : @float_voice.Ticks
  priv pitch_drop_decay : @float_voice.Ticks
  priv has_pitch_drop : Bool
}

///|
/// `step_turns` is the carrier's frequency over the sample rate, `ratio`
/// the modulator's over the carrier's, `peak_turns` the peak phase
/// modulation in turns, `pitch_drop_ratio` (at least 1) how far above the
/// carrier a hit starts. Aborts when a value does not stay finite in `Float`.
pub fn HitTuning::HitTuning(
  step_turns~ : Double,
  ratio~ : Double,
  peak_turns~ : Double,
  decay_s~ : Double,
  depth_decay_share~ : Double,
  pitch_drop_ratio~ : Double,
  pitch_drop_decay_s~ : Double,
  drive~ : Double,
  sample_rate~ : Double,
) -> HitTuning {
  let modulator = step_turns * ratio
  let ticks = (seconds : Double) => {
    @float_voice.Ticks::of_seconds(seconds, sample_rate)
  }
  {
    step: narrow(step_turns),
    modulator_step: narrow(modulator),
    drop_step: narrow(step_turns * pitch_drop_ratio),
    drop_modulator_step: narrow(modulator * pitch_drop_ratio),
    peak: narrow(peak_turns),
    drive: narrow(drive),
    amplitude_decay: ticks(decay_s),
    depth_decay: ticks(depth_decay_share * decay_s),
    pitch_drop_decay: ticks(pitch_drop_decay_s),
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
  priv attack : @float_voice.Ticks
  /// The envelopes decay to silence and are never released.
  priv silent : @float_voice.SustainLevel
  priv instant : @float_voice.Ticks
  priv amplitude : @float_voice.Envelope
  priv depth : @float_voice.Envelope
  priv pitch_drop : @float_voice.Envelope
  priv pitch : @float_voice.Ramp
  priv modulator_pitch : @float_voice.Ramp
  priv drop_pitch : @float_voice.Ramp
  priv drop_modulator_pitch : @float_voice.Ramp
  priv drive : @float_voice.Ramp
  priv peak : @float_voice.Ramp
  priv carrier : @float_voice.OscQ32
  priv modulator : @float_voice.OscQ32
}

///|
/// A silent voice at rest on `tuning`. A hit rises over `attack_s`; pitch,
/// drive and peak depth glide to a new hit's in the same time.
pub fn HitVoice::HitVoice(
  attack_s~ : Double,
  sample_rate~ : Double,
  tuning~ : HitTuning,
) -> HitVoice {
  let attack = @float_voice.Ticks::of_seconds(attack_s, sample_rate)
  let silent = @float_voice.SustainLevel(0.0)
  let instant = @float_voice.Ticks::of_count(0)
  let envelope = (decay : @float_voice.Ticks) => {
    @float_voice.Envelope(attack~, decay~, sustain=silent, release=instant)
  }
  let ramp = (value : Float) => @float_voice.Ramp(value, length=attack)
  {
    attack,
    silent,
    instant,
    amplitude: envelope(tuning.amplitude_decay),
    depth: envelope(tuning.depth_decay),
    pitch_drop: envelope(tuning.pitch_drop_decay),
    pitch: ramp(tuning.step),
    modulator_pitch: ramp(tuning.modulator_step),
    drop_pitch: ramp(tuning.drop_step),
    drop_modulator_pitch: ramp(tuning.drop_modulator_step),
    drive: ramp(tuning.drive),
    peak: ramp(tuning.peak),
    carrier: @float_voice.OscQ32(),
    modulator: @float_voice.OscQ32(),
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
      attack=if from_silence { self.instant } else { self.attack },
      decay=tuning.pitch_drop_decay,
      sustain=self.silent,
      release=self.instant,
    )
    self.pitch_drop.gate_on()
  } else {
    self.pitch_drop.reset()
  }
  self.amplitude.configure(
    attack=self.attack,
    decay=tuning.amplitude_decay,
    sustain=self.silent,
    release=self.instant,
  )
  self.amplitude.gate_on()
  self.depth.configure(
    attack=self.attack,
    decay=tuning.depth_decay,
    sustain=self.silent,
    release=self.instant,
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
    step=@float_voice.StepQ32::from_turns_float(modulator_turns),
  )
  let offset = self.depth.tick() * self.peak.tick() * modulation
  let carrier = self.carrier.tick_sine(
    step=@float_voice.StepQ32::from_turns_float(carrier_turns),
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
