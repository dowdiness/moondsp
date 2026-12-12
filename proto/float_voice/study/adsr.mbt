// The pinned precomputed-increment Adsr in Double and in Float with an
// accumulated level: the algorithm and the precision effects.

///|
/// `dsp`'s `Adsr` before #458 stage C1, pinned as the comparison for the
/// candidates, with each stage's increment divided when it changes
/// (`configure`, `gate_off`, `copy_state_from`) instead of on every tick.
/// The quotients were the ones that `Adsr::tick` divided, and a quickcheck
/// property found every level the same bits until C1 replaced it. Stage
/// lengths are in samples, as `StageTime` held them (`seconds · rate`, not
/// rounded).
pub struct AdsrDouble {
  priv mut attack : Double
  priv mut decay : Double
  priv mut sustain : Double
  priv mut release : Double
  priv mut attack_step : Double
  priv mut decay_step : Double
  priv mut release_step : Double
  priv mut stage : @float_voice.Stage
  priv mut level : Double
  priv mut level_at_release : Double
}

///|
pub fn AdsrDouble::AdsrDouble(
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> AdsrDouble {
  let env : AdsrDouble = {
    attack: 0.0,
    decay: 0.0,
    sustain: 0.0,
    release: 0.0,
    attack_step: 0.0,
    decay_step: 0.0,
    release_step: 0.0,
    stage: Idle,
    level: 0.0,
    level_at_release: 0.0,
  }
  env.configure(attack~, decay~, sustain~, release~)
  env
}

///|
pub fn AdsrDouble::configure(
  self : AdsrDouble,
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> Unit {
  self.attack = attack
  self.decay = decay
  self.sustain = sustain
  self.release = release
  self.attack_step = 1.0 / attack
  self.decay_step = (1.0 - sustain) / decay
  self.release_step = self.level_at_release / release
}

///|
pub fn AdsrDouble::stage(self : AdsrDouble) -> @float_voice.Stage {
  self.stage
}

///|
pub fn AdsrDouble::level(self : AdsrDouble) -> Double {
  self.level
}

///|
pub fn AdsrDouble::gate_on(self : AdsrDouble) -> Unit {
  self.stage = Attack
}

///|
pub fn AdsrDouble::gate_off(self : AdsrDouble) -> Unit {
  if self.stage is Idle {
    return
  }
  self.level_at_release = self.level
  self.release_step = self.level_at_release / self.release
  self.stage = Release
}

///|
pub fn AdsrDouble::reset(self : AdsrDouble) -> Unit {
  self.stage = Idle
  self.level = 0.0
  self.level_at_release = 0.0
  self.release_step = 0.0
}

///|
pub fn AdsrDouble::copy_state_from(
  self : AdsrDouble,
  source : AdsrDouble,
) -> Unit {
  self.stage = source.stage
  self.level = source.level
  self.level_at_release = source.level_at_release
  self.release_step = self.level_at_release / self.release
}

///|
pub fn AdsrDouble::tick(self : AdsrDouble) -> Float {
  for transitions = 0; transitions < 4; transitions = transitions + 1 {
    match self.stage {
      Idle => {
        self.level = 0.0
        break
      }
      Attack =>
        if self.attack <= 0.0 {
          self.level = 1.0
          self.stage = Decay
          continue
        } else {
          self.level += self.attack_step
          if self.level >= 1.0 {
            self.level = 1.0
            self.stage = Decay
          }
          break
        }
      Decay =>
        if self.decay <= 0.0 {
          self.level = self.sustain
          self.stage = Sustain
          continue
        } else {
          self.level -= self.decay_step
          if self.level <= self.sustain {
            self.level = self.sustain
            self.stage = Sustain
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
          self.stage = Idle
        } else {
          self.level -= self.release_step
          if self.level <= 0.0 {
            self.level = 0.0
            self.stage = Idle
          }
        }
        break
      }
    }
  }
  Float::from_double(self.level)
}

///|
/// `AdsrDouble` with its level and increments in `Float`: the effect of the
/// precision alone. A stage still ends when the accumulated level crosses
/// its end, so a long stage whose increment is near the level's spacing
/// ends late or early.
pub struct AdsrFloat {
  priv mut release : Double
  priv mut has_attack : Bool
  priv mut has_decay : Bool
  priv mut has_release : Bool
  priv mut sustain : Float
  priv mut attack_step : Float
  priv mut decay_step : Float
  priv mut release_step : Float
  priv mut stage : @float_voice.Stage
  priv mut level : Float
  priv mut level_at_release : Float
}

///|
pub fn AdsrFloat::AdsrFloat(
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> AdsrFloat {
  let env : AdsrFloat = {
    release: 0.0,
    has_attack: false,
    has_decay: false,
    has_release: false,
    sustain: 0.0,
    attack_step: 0.0,
    decay_step: 0.0,
    release_step: 0.0,
    stage: Idle,
    level: 0.0,
    level_at_release: 0.0,
  }
  env.configure(attack~, decay~, sustain~, release~)
  env
}

///|
pub fn AdsrFloat::configure(
  self : AdsrFloat,
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> Unit {
  self.release = release
  self.has_attack = attack > 0.0
  self.has_decay = decay > 0.0
  self.has_release = release > 0.0
  self.sustain = Float::from_double(sustain)
  self.attack_step = Float::from_double(1.0 / attack)
  self.decay_step = Float::from_double((1.0 - sustain) / decay)
  self.release_step = Float::from_double(
    self.level_at_release.to_double() / release,
  )
}

///|
pub fn AdsrFloat::stage(self : AdsrFloat) -> @float_voice.Stage {
  self.stage
}

///|
pub fn AdsrFloat::level(self : AdsrFloat) -> Float {
  self.level
}

///|
pub fn AdsrFloat::gate_on(self : AdsrFloat) -> Unit {
  self.stage = Attack
}

///|
pub fn AdsrFloat::gate_off(self : AdsrFloat) -> Unit {
  if self.stage is Idle {
    return
  }
  self.level_at_release = self.level
  self.release_step = Float::from_double(
    self.level_at_release.to_double() / self.release,
  )
  self.stage = Release
}

///|
pub fn AdsrFloat::tick(self : AdsrFloat) -> Float {
  for transitions = 0; transitions < 4; transitions = transitions + 1 {
    match self.stage {
      Idle => {
        self.level = 0.0
        break
      }
      Attack =>
        if !self.has_attack {
          self.level = 1.0
          self.stage = Decay
          continue
        } else {
          self.level += self.attack_step
          if self.level >= 1.0 {
            self.level = 1.0
            self.stage = Decay
          }
          break
        }
      Decay =>
        if !self.has_decay {
          self.level = self.sustain
          self.stage = Sustain
          continue
        } else {
          self.level -= self.decay_step
          if self.level <= self.sustain {
            self.level = self.sustain
            self.stage = Sustain
          }
          break
        }
      Sustain => {
        self.level = self.sustain
        break
      }
      Release => {
        if !self.has_release || self.level_at_release <= 0.0 {
          self.level = 0.0
          self.stage = Idle
        } else {
          self.level -= self.release_step
          if self.level <= 0.0 {
            self.level = 0.0
            self.stage = Idle
          }
        }
        break
      }
    }
  }
  self.level
}
