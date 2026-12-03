///|
/// Public ADSR stage names for diagnostics and tests.
#derive(Eq)
pub enum EnvStage {
  Idle
  Attack
  Decay
  Sustain
  Release
}

///|
pub extend EnvStage with Eq::{not_equal, equal}

///|
/// Stateful ADSR envelope generator. Stage lengths are in samples.
pub struct Adsr {
  priv mut attack : Double
  priv mut decay : Double
  priv mut sustain : Double
  priv mut release : Double
  priv mut stage : EnvStage
  priv mut level : Double
  priv mut level_at_release : Double
}

///|
/// An envelope stage length: a stage time in seconds, finite and at least 0,
/// at a sample rate, held as samples, fractional lengths allowed. A time
/// whose product with the rate overflows is an infinite length: its stage
/// holds the level where it is, and the level never becomes NaN.
#valtype
pub struct StageLength {
  priv samples : Double
}

///|
pub fn StageLength::StageLength(
  seconds : Double,
  sample_rate : SampleRate,
) -> StageLength raise DspValueError {
  guard is_stage_time(seconds) else { raise InvalidStageTime(seconds) }
  { samples: seconds * sample_rate.hz(), }
}

///|
/// `StageLength(seconds, sample_rate)` for `seconds` known to be a stage
/// time, without raising; aborts otherwise.
pub fn StageLength::or_abort(
  seconds : Double,
  sample_rate : SampleRate,
) -> StageLength {
  guard is_stage_time(seconds) else { abort("not a stage time") }
  { samples: seconds * sample_rate.hz(), }
}

///|
/// Whether `StageLength(seconds, sample_rate)` accepts `seconds`.
pub fn is_stage_time(seconds : Double) -> Bool {
  is_finite(seconds) && seconds >= 0.0
}

///|
/// An envelope sustain level, from 0 to 1.
#valtype
pub struct SustainLevel {
  priv level : Double
}

///|
pub fn SustainLevel::SustainLevel(
  level : Double,
) -> SustainLevel raise DspValueError {
  guard is_sustain_level(level) else { raise InvalidSustainLevel(level) }
  { level, }
}

///|
/// `SustainLevel(level)` for `level` known to be a sustain level, without
/// raising; aborts otherwise.
pub fn SustainLevel::or_abort(level : Double) -> SustainLevel {
  guard is_sustain_level(level) else { abort("not a sustain level") }
  { level, }
}

///|
/// Whether `SustainLevel(level)` accepts `level`.
pub fn is_sustain_level(level : Double) -> Bool {
  level >= 0.0 && level <= 1.0
}

///|
/// Create a new ADSR envelope with these stage lengths and sustain level.
pub fn Adsr::Adsr(
  attack~ : StageLength,
  decay~ : StageLength,
  sustain~ : SustainLevel,
  release~ : StageLength,
) -> Adsr {
  {
    attack: attack.samples,
    decay: decay.samples,
    sustain: sustain.level,
    release: release.samples,
    stage: EnvStage::Idle,
    level: 0.0,
    level_at_release: 0.0,
  }
}

///|
/// Return the current envelope stage.
pub fn Adsr::stage(self : Adsr) -> EnvStage {
  self.stage
}

///|
/// Return the current envelope level.
pub fn Adsr::level(self : Adsr) -> Double {
  self.level
}

///|
/// Copy the running envelope state while retaining destination parameters.
pub fn Adsr::copy_state_from(self : Adsr, source : Adsr) -> Unit {
  self.stage = source.stage
  self.level = source.level
  self.level_at_release = source.level_at_release
}

///|
/// Start a new note: enter the attack stage from the current level, so a
/// retrigger while the envelope still sounds rises without a click.
pub fn Adsr::gate_on(self : Adsr) -> Unit {
  self.stage = EnvStage::Attack
}

///|
/// Release the current note from the envelope's present level.
pub fn Adsr::gate_off(self : Adsr) -> Unit {
  if self.stage is EnvStage::Idle {
    return
  }
  self.level_at_release = self.level
  self.stage = EnvStage::Release
}

///|
/// Reset the envelope to idle silence.
pub fn Adsr::reset(self : Adsr) -> Unit {
  self.stage = EnvStage::Idle
  self.level = 0.0
  self.level_at_release = 0.0
}

///|
/// Advance the envelope by one sample.
pub fn Adsr::tick(self : Adsr) -> Double {
  // WHY bounded loop: zero-length stages (e.g. attack=0) advance to the next
  // stage without producing a sample. The loop re-evaluates until a non-zero
  // stage is reached. Bound of 4 = number of ADSR stages, guaranteeing termination.
  for transitions = 0; transitions < 4; transitions = transitions + 1 {
    match self.stage {
      Idle => {
        self.level = 0.0
        break
      }
      Attack =>
        if self.attack <= 0.0 {
          self.level = 1.0
          self.stage = EnvStage::Decay
          continue
        } else {
          self.level += 1.0 / self.attack
          if self.level >= 1.0 {
            self.level = 1.0
            self.stage = EnvStage::Decay
          }
          break
        }
      Decay =>
        if self.decay <= 0.0 {
          self.level = self.sustain
          self.stage = EnvStage::Sustain
          continue
        } else {
          self.level -= (1.0 - self.sustain) / self.decay
          if self.level <= self.sustain {
            self.level = self.sustain
            self.stage = EnvStage::Sustain
          }
          break
        }
      Sustain => {
        self.level = self.sustain
        break
      }
      Release => {
        if self.release <= 0.0 || self.level_at_release <= 0.0 {
          self.level = 0.0
          self.stage = EnvStage::Idle
        } else {
          self.level -= self.level_at_release / self.release
          if self.level <= 0.0 {
            self.level = 0.0
            self.stage = EnvStage::Idle
          }
        }
        break
      }
    }
  }
  self.level
}

///|
/// Fill a buffer with successive envelope values.
pub fn Adsr::process(
  self : Adsr,
  context : DspContext,
  output : AudioBuffer,
) -> Unit {
  let sample_count = effective_sample_count(context, output)
  if sample_count <= 0 {
    return
  }

  for index = 0; index < sample_count; index = index + 1 {
    output.set(index, self.tick())
  }

  for index = sample_count; index < output.length(); index = index + 1 {
    output.set(index, 0.0)
  }
}

///|
/// Update envelope parameters without restarting its stage or level.
pub fn Adsr::set_parameters(
  self : Adsr,
  attack~ : StageLength,
  decay~ : StageLength,
  sustain~ : SustainLevel,
  release~ : StageLength,
) -> Unit {
  self.attack = attack.samples
  self.decay = decay.samples
  self.sustain = sustain.level
  self.release = release.samples
}
