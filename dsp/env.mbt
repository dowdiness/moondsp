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
/// Create a new ADSR envelope whose stages last `attack`, `decay` and
/// `release` samples (fractional lengths allowed).
pub fn Adsr::Adsr(
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> Adsr {
  {
    attack: normalize_stage_length(attack),
    decay: normalize_stage_length(decay),
    sustain: normalize_sustain(sustain),
    release: normalize_stage_length(release),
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
/// Start a new note and enter the attack stage from silence.
pub fn Adsr::gate_on(self : Adsr) -> Unit {
  self.level = 0.0
  self.level_at_release = 0.0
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
pub fn Adsr::tick(self : Adsr, _context : DspContext) -> Double {
  self.tick_step()
}

///|
/// Step the envelope by one sample.
fn Adsr::tick_step(self : Adsr) -> Double {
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
    output.set(index, self.tick_step())
  }

  for index = sample_count; index < output.length(); index = index + 1 {
    output.set(index, 0.0)
  }
}

///|
fn normalize_stage_length(value : Double) -> Double {
  if value.is_nan() || value.is_inf() || value < 0.0 {
    0.0
  } else {
    value
  }
}

///|
fn normalize_sustain(value : Double) -> Double {
  if !is_finite(value) {
    0.0
  } else {
    value.clamp(min=0.0, max=1.0)
  }
}

///|
/// Update envelope parameters without restarting its stage or level.
pub fn Adsr::set_parameters(
  self : Adsr,
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> Unit {
  self.attack = normalize_stage_length(attack)
  self.decay = normalize_stage_length(decay)
  self.sustain = normalize_sustain(sustain)
  self.release = normalize_stage_length(release)
}
