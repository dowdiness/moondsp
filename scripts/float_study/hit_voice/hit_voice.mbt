///|
/// The settings of one hit, prepared outside the render path. Steps are in
/// unfolded turns per sample, so pitch ramps and drops interpolate before
/// folding; every value is narrowed to `Float` and every length rounded up
/// to whole samples here, once.
pub struct HitTuning {
  priv step : Float
  priv modulator_step : Float
  priv peak : Float
  priv drive : Float
  priv amplitude_decay : @dsp.StageTime
  priv depth_decay : @dsp.StageTime
  priv pitch_drop : PitchDrop
}

///|
/// Whether a hit starts above its pitch and falls to it, and if so from
/// which steps and over how long.
#valtype
priv enum PitchDrop {
  NoDrop
  Drop(step~ : Float, modulator_step~ : Float, decay~ : @dsp.StageTime)
}

///|
/// `step_turns` is the carrier's frequency over the sample rate, `ratio`
/// the modulator's over the carrier's, `peak_turns` the peak phase
/// modulation in turns, `pitch_drop_ratio` how far above the carrier a hit
/// starts: 1 for no drop. The drive runs from 1, as STRIKE's does: the curve
/// `drive·x / (1 + (drive − 1)·|x|)` then divides by at least 1. A setting
/// outside its domain is a harness error and aborts; a duration that is not
/// a `StageTime` raises, the drop's too when there is no drop.
pub fn HitTuning::HitTuning(
  step_turns~ : Double,
  ratio~ : Double,
  peak_turns~ : Double,
  decay_s~ : Double,
  depth_decay_share~ : Double,
  pitch_drop_ratio~ : Double,
  pitch_drop_decay_s~ : Double,
  drive~ : Double,
  sample_rate~ : @dsp.SampleRate,
) -> HitTuning raise @dsp.DspValueError {
  guard pitch_drop_ratio >= 1.0 && pitch_drop_ratio.is_finite() else {
    abort("a pitch drop ratio is finite and at least 1")
  }
  guard depth_decay_share >= 0.0 && depth_decay_share <= 1.0 else {
    abort("a depth decay share is in [0, 1]")
  }
  guard drive >= 1.0 && drive.is_finite() else {
    abort("a drive is finite and at least 1")
  }
  let modulator = step_turns * ratio
  let stage = (seconds : Double) => @dsp.StageTime(seconds, sample_rate)
  let drop_decay = stage(pitch_drop_decay_s)
  {
    step: narrow(step_turns),
    modulator_step: narrow(modulator),
    peak: narrow(peak_turns),
    drive: narrow(drive),
    amplitude_decay: stage(decay_s),
    depth_decay: stage(depth_decay_share * decay_s),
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
/// `value` as `Float`; one that does not stay finite is a harness error.
fn narrow(value : Double) -> Float {
  let narrowed = Float::from_double(value)
  guard narrowed.is_finite() else { abort("a hit setting is finite in Float") }
  narrowed
}

///|
/// A struck two-operator phase-modulation voice built from `dsp`'s parts:
/// the per-sample work of Sapling's STRIKE voice
/// (`instruments/strike/voice` at Sapling 63611e3) on `dsp` after #458
/// stage C, so a board can time it beside STRIKE's `Double` voice in one
/// firmware image. Six `Ramp`s (four unfolded steps, drive and peak depth),
/// three `Adsr`s that decay to 0 and are never released, two `Oscillator`
/// sines and a `Float` drive curve; nothing in `tick` uses `Double`.
pub struct HitVoice {
  priv attack : @dsp.StageTime
  priv instant : @dsp.StageTime
  priv one_sample : @dsp.StageTime
  priv silent : @dsp.SustainLevel
  priv amplitude : @dsp.Adsr
  priv depth : @dsp.Adsr
  priv pitch_drop : @dsp.Adsr
  priv pitch : @dsp.Ramp
  priv modulator_pitch : @dsp.Ramp
  priv drop_pitch : @dsp.Ramp
  priv drop_modulator_pitch : @dsp.Ramp
  priv drive : @dsp.Ramp
  priv peak : @dsp.Ramp
  priv carrier : @dsp.Oscillator
  priv modulator : @dsp.Oscillator
}

///|
/// A silent voice at rest on `tuning`. A hit rises over `attack_s`; pitch,
/// drive and peak depth glide to a new hit's in the same time.
pub fn HitVoice::HitVoice(
  attack_s~ : Double,
  sample_rate~ : @dsp.SampleRate,
  tuning~ : HitTuning,
) -> HitVoice raise @dsp.DspValueError {
  let attack = @dsp.StageTime(attack_s, sample_rate)
  let instant = @dsp.StageTime(0.0, sample_rate)
  // Half a sample, rounded up to one.
  let one_sample = @dsp.StageTime(0.5 / sample_rate.hz(), sample_rate)
  let silent = @dsp.SustainLevel(0.0)
  let glide = @dsp.RampTime(attack_s, sample_rate)
  let envelope = () => {
    @dsp.Adsr(attack~, decay=instant, sustain=silent, release=instant)
  }
  let ramp = (value : Float) => @dsp.Ramp(value, duration=glide)
  {
    attack,
    instant,
    one_sample,
    silent,
    amplitude: envelope(),
    depth: envelope(),
    pitch_drop: envelope(),
    pitch: ramp(tuning.step),
    modulator_pitch: ramp(tuning.modulator_step),
    drop_pitch: ramp(tuning.start_step()),
    drop_modulator_pitch: ramp(tuning.start_modulator_step()),
    drive: ramp(tuning.drive),
    peak: ramp(tuning.peak),
    carrier: @dsp.Oscillator(),
    modulator: @dsp.Oscillator(),
  }
}

///|
/// Strike with `tuning`, as STRIKE's `Voice::strike`: from silence the
/// pitch and drive move at once, otherwise they glide; amplitude and depth
/// rise from where they are. Silence is a level of 0: an idle voice, a
/// finished tail, or one struck but not yet played, so a second strike
/// before a tick sounds as that strike alone. A drop struck from silence
/// starts at its peak.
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
    Drop(decay~, ..) => {
      let attack = if from_silence { self.instant } else { self.attack }
      self.restrike(self.pitch_drop, attack~, decay~)
    }
    NoDrop => self.pitch_drop.reset()
  }
  self.restrike(
    self.amplitude,
    attack=self.attack,
    decay=tuning.amplitude_decay,
  )
  self.restrike(self.depth, attack=self.attack, decay=tuning.depth_decay)
}

///|
/// Reshape `envelope` to rise over `attack` and fall to 0 over `decay`, and
/// start it from its level. Reshaping a ringing envelope restarts its
/// present stage from where it is, and a decay of no samples would end it
/// at 0 before the gate: a decay of one sample keeps its level until the
/// attack starts, with the new attack, and the decay is set after.
fn HitVoice::restrike(
  self : HitVoice,
  envelope : @dsp.Adsr,
  attack~ : @dsp.StageTime,
  decay~ : @dsp.StageTime,
) -> Unit {
  let sustain = self.silent
  let release = self.instant
  envelope.configure(attack~, decay=self.one_sample, sustain~, release~)
  envelope.gate_on()
  envelope.configure(attack~, decay~, sustain~, release~)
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
    step=@dsp.PhaseStep::of_float_turns(modulator_turns),
  )
  // A voice never struck reads no modulation, so it takes the sine read
  // without an offset; once struck, its depth envelope rests in Sustain at
  // 0 and the offset read plays the same samples.
  let modulated = !(self.depth.stage() is Idle)
  let depth = self.depth.tick()
  let peak = self.peak.tick()
  let carrier_step = @dsp.PhaseStep::of_float_turns(carrier_turns)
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
