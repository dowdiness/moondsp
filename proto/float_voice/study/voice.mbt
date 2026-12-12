///|
/// The settings of one hit, prepared outside the render path. Steps are in
/// unfolded turns per sample, so pitch ramps and drops interpolate before
/// folding; every value is narrowed to `Float` and every length rounded up
/// to whole ticks here, once.
pub struct HitTuning {
  priv step : Float
  priv modulator_step : Float
  priv peak : Float
  priv drive : Float
  priv amplitude_decay : @float_voice.Ticks
  priv depth_decay : @float_voice.Ticks
  priv pitch_drop : PitchDrop
}

///|
/// Whether a hit starts above its pitch and falls to it, and if so from
/// which steps and over how long.
#valtype
priv enum PitchDrop {
  NoDrop
  Drop(step~ : Float, modulator_step~ : Float, decay~ : @float_voice.Ticks)
}

///|
/// `step_turns` is the carrier's frequency over the sample rate, `ratio`
/// the modulator's over the carrier's, `peak_turns` the peak phase
/// modulation in turns, `pitch_drop_ratio` how far above the carrier a hit
/// starts: 1 for no drop. Refused when a value or a product of two (the
/// modulator's and the drop's steps) does not stay finite in `Float`, a
/// duration is not one (the drop's too, though no drop takes it), the depth
/// decay's share of the decay is outside [0, 1], the drive is below 1, or
/// the drop ratio is below 1. The drive runs from 1, as STRIKE's does: there
/// the curve `drive·x / (1 + (drive − 1)·|x|)` divides by at least 1. Below
/// it the curve amplifies rounding near full scale, and divides by 0 toward
/// a drive of 0 and below. The depth share, the drive, the drop ratio and
/// each duration are checked on their own, so their refusal does not depend
/// on another setting; the steps and their products are refused only when
/// the product overflows.
pub fn HitTuning::HitTuning(
  step_turns~ : Double,
  ratio~ : Double,
  peak_turns~ : Double,
  decay_s~ : Double,
  depth_decay_share~ : Double,
  pitch_drop_ratio~ : Double,
  pitch_drop_decay_s~ : Double,
  drive~ : Double,
  sample_rate~ : @float_voice.SampleRate,
) -> HitTuning raise @float_voice.InvalidSetting {
  let modulator = step_turns * ratio
  let ticks = (seconds : Double) => {
    @float_voice.Ticks::of_seconds(seconds, sample_rate)
  }
  guard !pitch_drop_ratio.is_nan() && !pitch_drop_ratio.is_inf() else {
    raise NotFinite
  }
  guard pitch_drop_ratio >= 1.0 else { raise OutOfRange }
  guard !depth_decay_share.is_nan() && !depth_decay_share.is_inf() else {
    raise NotFinite
  }
  guard depth_decay_share >= 0.0 && depth_decay_share <= 1.0 else {
    raise OutOfRange
  }
  guard !drive.is_nan() && !drive.is_inf() else { raise NotFinite }
  guard drive >= 1.0 else { raise OutOfRange }
  let drop_decay = ticks(pitch_drop_decay_s)
  {
    step: narrow(step_turns),
    modulator_step: narrow(modulator),
    peak: narrow(peak_turns),
    drive: narrow(drive),
    amplitude_decay: ticks(decay_s),
    depth_decay: ticks(depth_decay_share * decay_s),
    pitch_drop: if pitch_drop_ratio == 1.0 {
      NoDrop
    } else {
      Drop(
        step=narrow(step_turns * pitch_drop_ratio),
        modulator_step=narrow(modulator * pitch_drop_ratio),
        decay=drop_decay,
      )
    },
  }
}

///|
/// The carrier step a hit starts from: its drop's, or its own.
fn HitTuning::start_step(self : HitTuning) -> Float {
  match self.pitch_drop {
    Drop(step~, ..) => step
    NoDrop => self.step
  }
}

///|
/// The modulator step a hit starts from: its drop's, or its own.
fn HitTuning::start_modulator_step(self : HitTuning) -> Float {
  match self.pitch_drop {
    Drop(modulator_step~, ..) => modulator_step
    NoDrop => self.modulator_step
  }
}

///|
/// `value` as `Float`, refusing one that is not finite or does not stay so.
fn narrow(value : Double) -> Float raise @float_voice.InvalidSetting {
  let narrowed = Float::from_double(value)
  guard narrowed.is_finite() else { raise NotFinite }
  narrowed
}

///|
/// A struck two-operator phase-modulation voice built only from the
/// candidates: the per-sample work of Sapling's STRIKE voice
/// (`examples/knob_synth/strike_voice` at Sapling 1d61b1d), so a board can
/// time it beside the `Double` voice in one firmware image. Six ramps (four
/// unfolded steps, drive and peak depth), three envelopes, two Q0.32 sines
/// and a `Float` drive curve; nothing in `tick` uses `Double`.
pub struct HitVoice {
  priv attack : @float_voice.Ticks
  priv amplitude : @float_voice.OneShot
  priv depth : @float_voice.OneShot
  priv pitch_drop : @float_voice.OneShot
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
  sample_rate~ : @float_voice.SampleRate,
  tuning~ : HitTuning,
) -> HitVoice raise @float_voice.InvalidSetting {
  let attack = @float_voice.Ticks::of_seconds(attack_s, sample_rate)
  let ramp = (value : Float) => @float_voice.Ramp(value, length=attack)
  {
    attack,
    amplitude: @float_voice.OneShot(),
    depth: @float_voice.OneShot(),
    pitch_drop: @float_voice.OneShot(),
    pitch: ramp(tuning.step),
    modulator_pitch: ramp(tuning.modulator_step),
    drop_pitch: ramp(tuning.start_step()),
    drop_modulator_pitch: ramp(tuning.start_modulator_step()),
    drive: ramp(tuning.drive),
    peak: ramp(tuning.peak),
    carrier: @float_voice.OscQ32(),
    modulator: @float_voice.OscQ32(),
  }
}

///|
/// Strike with `tuning`, as STRIKE's `Voice::strike`: from silence the
/// pitch and drive move at once, otherwise they glide; amplitude and depth
/// rise from where they are. Silence is a level of 0, as in STRIKE: an idle
/// voice, or one struck but not yet played, so a second strike before a
/// tick sounds as that strike alone.
pub fn HitVoice::strike(self : HitVoice, tuning : HitTuning) -> Unit {
  let from_silence = self.amplitude.level() == 0.0
  if from_silence {
    self.pitch.reset(tuning.step)
    self.modulator_pitch.reset(tuning.modulator_step)
    self.drop_pitch.reset(tuning.start_step())
    self.drop_modulator_pitch.reset(tuning.start_modulator_step())
    self.drive.reset(tuning.drive)
  } else {
    self.pitch.set_target(tuning.step)
    self.modulator_pitch.set_target(tuning.modulator_step)
    self.drop_pitch.set_target(tuning.start_step())
    self.drop_modulator_pitch.set_target(tuning.start_modulator_step())
    self.drive.set_target(tuning.drive)
  }
  if self.depth.level() == 0.0 {
    self.peak.reset(tuning.peak)
  } else {
    self.peak.set_target(tuning.peak)
  }
  match tuning.pitch_drop {
    Drop(decay~, ..) =>
      if from_silence {
        self.pitch_drop.strike_at_peak(decay~)
      } else {
        self.pitch_drop.strike(attack=self.attack, decay~)
      }
    NoDrop => self.pitch_drop.reset()
  }
  self.amplitude.strike(attack=self.attack, decay=tuning.amplitude_decay)
  self.depth.strike(attack=self.attack, decay=tuning.depth_decay)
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
  // A depth envelope idle before its tick plays 0: there is no modulation
  // to read the carrier at, and an offset of 0 would read the same sample.
  // Its stage after the tick does not say so: the last tick of an attack
  // with an instant decay plays 1 and leaves it idle.
  let modulated = !(self.depth.stage() is Idle)
  let depth = self.depth.tick()
  let peak = self.peak.tick()
  let carrier_step = @float_voice.StepQ32::from_turns_float(carrier_turns)
  let carrier = if modulated {
    self.carrier.tick_sine_offset(
      step=carrier_step,
      phase_offset_turns=depth * peak * modulation,
    )
  } else {
    self.carrier.tick_sine(step=carrier_step)
  }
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
