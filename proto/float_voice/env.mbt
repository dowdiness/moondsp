///|
/// The stage of a prototype envelope, as `dsp`'s `EnvStage`.
#derive(Eq, Debug)
pub(all) enum Stage {
  Idle
  Attack
  Decay
  Sustain
  Release
}

///|
/// `dsp`'s `Adsr` with each stage's increment divided when it changes
/// (`configure`, `gate_off`, `copy_state_from`) instead of on every tick.
/// The quotients are the ones `Adsr::tick` divides, so the levels are the
/// same bits: only the algorithm differs. Stage lengths are in samples, as
/// `StageTime` holds them.
pub struct AdsrDouble {
  priv mut attack : Double
  priv mut decay : Double
  priv mut sustain : Double
  priv mut release : Double
  priv mut attack_step : Double
  priv mut decay_step : Double
  priv mut release_step : Double
  priv mut stage : Stage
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
pub fn AdsrDouble::stage(self : AdsrDouble) -> Stage {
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
  priv mut stage : Stage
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
pub fn AdsrFloat::stage(self : AdsrFloat) -> Stage {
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

///|
/// The candidate envelope for #458: levels in `Float`, each stage a count of
/// ticks fixed when it starts. Tick `k` of a stage that starts at `from` and
/// moves `step` a tick returns `from + k·step`, held short of the stage's end
/// against rounding, and its last tick returns the end itself: no level
/// accumulates, so a stage ends after the same number of ticks at any length,
/// and on its exact end. Sustain and idle are stages that never end, with a
/// zero step, so every tick takes the same branch until a stage ends.
///
/// A stage takes as many ticks as the exact `Adsr` arithmetic would: the
/// least `k ≥ 1` whose level reaches the end, `⌈distance / step⌉`. That
/// count is computed in `Double` when the stage's parameters or start change
/// (`configure`, `gate_on`, `gate_off`, `copy_state_from`), never in `tick`.
/// A count beyond 2³¹ − 1 ticks (12.4 hours at 48 kHz) saturates.
pub struct AdsrCount {
  priv mut attack : Double
  priv mut decay : Double
  priv mut sustain : Double
  priv mut release : Double
  priv mut sustain_level : Float
  priv mut attack_step : Float
  priv mut decay_step : Float
  priv mut decay_ticks : Int32
  priv mut stage : Stage
  priv mut level : Float
  priv mut level_at_release : Float
  /// The current stage: the level it started from, its signed step per
  /// tick, the level it ends on, its ticks so far and the ticks it takes
  /// (0 for a zero-length stage).
  priv mut from : Float
  priv mut step : Float
  priv mut end : Float
  priv mut elapsed : Int32
  priv mut ticks : Int32
}

///|
/// The ticks of a stage that never ends.
const ENDLESS : Int32 = 2147483647

///|
pub fn AdsrCount::AdsrCount(
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> AdsrCount {
  let env : AdsrCount = {
    attack: 0.0,
    decay: 0.0,
    sustain: 0.0,
    release: 0.0,
    sustain_level: 0.0,
    attack_step: 0.0,
    decay_step: 0.0,
    decay_ticks: 0,
    stage: Idle,
    level: 0.0,
    level_at_release: 0.0,
    from: 0.0,
    step: 0.0,
    end: 0.0,
    elapsed: 0,
    ticks: ENDLESS,
  }
  env.configure(attack~, decay~, sustain~, release~)
  env
}

///|
/// The least `k ≥ 1` with `k ≥ distance · length / span`: the ticks a stage
/// of `length` samples per `span` of level takes to move `distance`. 0 for a
/// zero-length stage.
fn stage_ticks(length : Double, distance : Double, span : Double) -> Int32 {
  if length <= 0.0 {
    0
  } else if span <= 0.0 || distance <= 0.0 {
    1
  } else {
    // A whole stage is `length` exactly; `distance · length / span` may
    // round past a whole number.
    let samples = if distance == span {
      length
    } else {
      distance * length / span
    }
    let ticks = @math.ceil(samples)
    if ticks < 1.0 {
      1
    } else {
      ticks.to_int()
    }
  }
}

///|
/// Update the parameters without restarting the stage: the stage goes on
/// from the present level at the new rate, as `Adsr::configure` does.
pub fn AdsrCount::configure(
  self : AdsrCount,
  attack~ : Double,
  decay~ : Double,
  sustain~ : Double,
  release~ : Double,
) -> Unit {
  self.attack = attack
  self.decay = decay
  self.sustain = sustain
  self.release = release
  self.sustain_level = Float::from_double(sustain)
  self.attack_step = Float::from_double(1.0 / attack)
  self.decay_step = Float::from_double((1.0 - sustain) / decay)
  self.decay_ticks = stage_ticks(decay, 1.0 - sustain, 1.0 - sustain)
  self.anchor()
}

///|
/// Start the current stage's count again from the present level.
fn AdsrCount::anchor(self : AdsrCount) -> Unit {
  let level = self.level.to_double()
  self.from = self.level
  self.elapsed = 0
  match self.stage {
    Attack => {
      self.step = self.attack_step
      self.end = 1.0
      self.ticks = stage_ticks(self.attack, 1.0 - level, 1.0)
    }
    Decay => {
      self.step = -self.decay_step
      self.end = self.sustain_level
      self.ticks = stage_ticks(
        self.decay,
        level - self.sustain,
        1.0 - self.sustain,
      )
    }
    Release => {
      let peak = self.level_at_release.to_double()
      self.step = -Float::from_double(peak / self.release)
      self.end = 0.0
      self.ticks = if peak <= 0.0 {
        0
      } else {
        stage_ticks(self.release, level, peak)
      }
    }
    Sustain => self.rest(self.sustain_level)
    Idle => self.rest(0.0)
  }
}

///|
/// Hold `level` until the stage changes.
fn AdsrCount::rest(self : AdsrCount, level : Float) -> Unit {
  self.from = level
  self.step = 0.0
  self.end = level
  self.elapsed = 0
  self.ticks = ENDLESS
}

///|
pub fn AdsrCount::stage(self : AdsrCount) -> Stage {
  self.stage
}

///|
pub fn AdsrCount::level(self : AdsrCount) -> Float {
  self.level
}

///|
pub fn AdsrCount::gate_on(self : AdsrCount) -> Unit {
  self.stage = Attack
  self.anchor()
}

///|
pub fn AdsrCount::gate_off(self : AdsrCount) -> Unit {
  if self.stage is Idle {
    return
  }
  self.level_at_release = self.level
  self.stage = Release
  self.anchor()
}

///|
pub fn AdsrCount::reset(self : AdsrCount) -> Unit {
  self.stage = Idle
  self.level = 0.0
  self.level_at_release = 0.0
  self.anchor()
}

///|
/// Copy the running state, keeping this envelope's parameters: the stage
/// goes on from the copied level at this envelope's rate.
pub fn AdsrCount::copy_state_from(self : AdsrCount, source : AdsrCount) -> Unit {
  self.stage = source.stage
  self.level = source.level
  self.level_at_release = source.level_at_release
  self.anchor()
}

///|
/// One tick: within a stage, one conversion, one multiply-add and one
/// comparison against its end.
pub fn AdsrCount::tick(self : AdsrCount) -> Float {
  let elapsed = self.elapsed + 1
  if elapsed < self.ticks {
    self.move_to(elapsed)
  } else {
    self.end_stage()
  }
}

///|
/// Tick `elapsed` of the current stage, before its last.
fn AdsrCount::move_to(self : AdsrCount, elapsed : Int32) -> Float {
  self.elapsed = elapsed
  let level = self.from + Float::from_int(elapsed) * self.step
  let end = self.end
  self.level = if self.step > 0.0 {
    if level < end {
      level
    } else {
      end
    }
  } else if level > end {
    level
  } else {
    end
  }
  self.level
}

///|
/// The tick that ends a stage, or passes zero-length stages: it returns the
/// stage's end and enters the next stage, which starts on the next tick. A
/// zero-length stage takes no tick, as in `Adsr::tick`: the same tick goes
/// on to the next stage, at most four stages on.
fn AdsrCount::end_stage(self : AdsrCount) -> Float {
  for _ in 0..<4 {
    let zero_length = self.ticks == 0
    self.level = self.end
    match self.stage {
      Attack => {
        self.stage = Decay
        self.from = 1.0
        self.step = -self.decay_step
        self.end = self.sustain_level
        self.elapsed = 0
        self.ticks = self.decay_ticks
      }
      Decay => {
        self.stage = Sustain
        self.rest(self.sustain_level)
      }
      Release => {
        self.stage = Idle
        self.rest(0.0)
      }
      // An endless stage has run 2³¹ − 1 ticks: count again.
      Sustain | Idle => self.rest(self.end)
    }
    guard zero_length else { return self.level }
    if 1 < self.ticks {
      return self.move_to(1)
    }
  }
  self.level
}
