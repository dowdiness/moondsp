///|
/// The stage of an `Envelope`.
#derive(Eq, Debug)
pub(all) enum Stage {
  Idle
  Attack
  Decay
  Sustain
  Release
}

///|
/// A sustain level from 0 to 1, checked when it is made.
#valtype
#derive(Eq, Debug)
pub struct SustainLevel {
  priv level : Float
}

///|
/// Refused unless `level` is from 0 to 1.
pub fn SustainLevel::SustainLevel(
  level : Double,
) -> SustainLevel raise InvalidSetting {
  guard !level.is_nan() && !level.is_inf() else { raise NotFinite }
  guard level >= 0.0 && level <= 1.0 else { raise OutOfRange }
  { level: Float::from_double(level), }
}

///|
pub fn SustainLevel::level(self : SustainLevel) -> Float {
  self.level
}

///|
/// An ADSR envelope whose stages are segments: each stage is a straight line
/// to its end, which it reaches on its last tick exactly. Stage lengths are
/// whole ticks (`Ticks`). A whole stage takes its length. A stage that
/// starts partway, a retrigger from a ringing level or a release copied or
/// reconfigured partway, starts from the present level and takes
/// `⌈share · length⌉` ticks for the share of the stage left to cover. A
/// stage with nothing to cover takes no tick, whether a gate, a parameter
/// change or the end of the stage before reaches it. `level` is always the
/// value the envelope is at: what it releases from and copies, and where
/// its next tick starts. Everything but `tick` runs when a gate or a
/// parameter changes; `tick` is one segment tick and, on a stage's last
/// tick, the start of the next.
pub struct Envelope {
  priv mut attack : Ticks
  priv mut decay : Ticks
  priv mut sustain : SustainLevel
  priv mut release : Ticks
  priv mut stage : Stage
  priv mut level_at_release : Float
  priv segment : Segment
}

///|
/// An idle envelope with these stage lengths and sustain level.
pub fn Envelope::Envelope(
  attack~ : Ticks,
  decay~ : Ticks,
  sustain~ : SustainLevel,
  release~ : Ticks,
) -> Envelope {
  {
    attack,
    decay,
    sustain,
    release,
    stage: Idle,
    level_at_release: 0.0,
    segment: Segment::resting(0.0),
  }
}

///|
/// Change the parameters without restarting: the current stage goes on
/// from the present level at the new length, as `Adsr::configure` does.
pub fn Envelope::configure(
  self : Envelope,
  attack~ : Ticks,
  decay~ : Ticks,
  sustain~ : SustainLevel,
  release~ : Ticks,
) -> Unit {
  self.attack = attack
  self.decay = decay
  self.sustain = sustain
  self.release = release
  self.enter(self.stage)
}

///|
pub fn Envelope::stage(self : Envelope) -> Stage {
  self.stage
}

///|
pub fn Envelope::level(self : Envelope) -> Float {
  self.segment.value()
}

///|
pub fn Envelope::gate_on(self : Envelope) -> Unit {
  self.enter(Attack)
}

///|
/// Release from the present level: the release takes its whole length from
/// any level, as in `Adsr`.
pub fn Envelope::gate_off(self : Envelope) -> Unit {
  // From idle, a release from 0 has nothing to cover and stays idle.
  self.level_at_release = self.level()
  self.enter(Release)
}

///|
pub fn Envelope::reset(self : Envelope) -> Unit {
  self.enter(Idle)
}

///|
/// Take the source's stage and level and go on at this envelope's lengths.
pub fn Envelope::copy_state_from(self : Envelope, source : Envelope) -> Unit {
  self.level_at_release = source.level_at_release
  self.segment.rest(source.level())
  self.enter(source.stage)
}

///|
/// Start `stage` from the present level, going on at once through stages
/// with nothing to cover (at most attack, then decay, into sustain).
fn Envelope::enter(self : Envelope, stage : Stage) -> Unit {
  let moving = match stage {
    Attack => self.move_to(0.0, 1.0, self.attack)
    Decay => self.move_to(1.0, self.sustain.level, self.decay)
    Release => self.move_to(self.level_at_release, 0.0, self.release)
    Sustain => {
      self.segment.rest(self.sustain.level)
      true
    }
    Idle => {
      self.segment.rest(0.0)
      true
    }
  }
  if moving {
    self.stage = stage
  } else {
    self.enter(next_stage(stage))
  }
}

///|
/// The stage after `stage` ends.
fn next_stage(stage : Stage) -> Stage {
  match stage {
    Attack => Decay
    Decay => Sustain
    Release => Idle
    Sustain | Idle => stage
  }
}

///|
/// From the present level, head for `end` in a stage that runs from `start`
/// to `end` in `length` ticks. False, resting at `end`, when the stage is
/// instant or has nothing left to cover.
fn Envelope::move_to(
  self : Envelope,
  start : Float,
  end : Float,
  length : Ticks,
) -> Bool {
  let level = self.segment.value()
  // The share of the stage still to cover: positive when there is some (just
  // above 1 where a line longer than about 2²⁴ ticks rounds past its start),
  // NaN or not positive when there is none, and infinite for a decay to a
  // sustain level of 1, which never rises from a lower level.
  let share = (end - level) / (end - start)
  match length {
    Over(ticks) if share > 0.0 && share.is_finite() => {
      self.segment.start(level, end, ticks_for(share, ticks))
      true
    }
    _ => {
      self.segment.rest(end)
      false
    }
  }
}

///|
/// The ticks a stage of `length` takes for a positive, finite `share` of
/// it: all of them from a share of 1, otherwise `⌈share · length⌉`, at
/// least 1.
fn ticks_for(share : Float, length : Int32) -> Int32 {
  if share >= 1.0 {
    length
  } else {
    (share * Float::from_int(length)).ceil().to_int().max(1)
  }
}

///|
pub fn Envelope::tick(self : Envelope) -> Float {
  let left = self.segment.left
  guard left > 0 else { return self.segment.end }
  let value = self.segment.tick()
  if left == 1 {
    self.enter(next_stage(self.stage))
  }
  value
}
