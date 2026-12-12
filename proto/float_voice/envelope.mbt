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
/// Aborts unless `level` is from 0 to 1.
pub fn SustainLevel::SustainLevel(level : Double) -> SustainLevel {
  guard level >= 0.0 && level <= 1.0 else { abort("not a sustain level") }
  { level: Float::from_double(level), }
}

///|
pub fn SustainLevel::level(self : SustainLevel) -> Float {
  self.level
}

///|
/// An ADSR envelope whose stages are segments: each stage moves at its rate,
/// `span / length` a tick, and ends after the whole number of ticks that
/// reaches its end, on the end exactly. Stage lengths are whole ticks
/// (`Ticks`). A stage that starts partway, a retrigger from a ringing level
/// or a release copied or reconfigured partway, keeps the rate and takes
/// `⌈distance / span · length⌉` ticks; its line is anchored at the end, so
/// its first value is within one step of the start; until it ticks, the
/// level it reports, releases from and copies stays the one last played. A
/// stage with no distance to cover takes no tick. Everything but `tick` runs
/// when a gate or a parameter changes; `tick` is one segment tick and, on a
/// stage's last tick, the start of the next. A next stage with nothing to
/// cover still takes one tick, playing its end, as in `Adsr`.
pub struct Envelope {
  priv mut attack : Int32
  priv mut decay : Int32
  priv mut sustain : Float
  priv mut release : Int32
  priv mut stage : Stage
  priv mut level_at_release : Float
  priv mut level : Float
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
  let env : Envelope = {
    attack: 0,
    decay: 0,
    sustain: 0.0,
    release: 0,
    stage: Idle,
    level_at_release: 0.0,
    level: 0.0,
    segment: Segment::resting(0.0),
  }
  env.configure(attack~, decay~, sustain~, release~)
  env
}

///|
/// Change the parameters without restarting: the current stage goes on
/// from the present level at the new rate, as `Adsr::configure` does.
pub fn Envelope::configure(
  self : Envelope,
  attack~ : Ticks,
  decay~ : Ticks,
  sustain~ : SustainLevel,
  release~ : Ticks,
) -> Unit {
  self.attack = attack.count
  self.decay = decay.count
  self.sustain = sustain.level
  self.release = release.count
  self.enter(self.stage, after_tick=false)
}

///|
pub fn Envelope::stage(self : Envelope) -> Stage {
  self.stage
}

///|
pub fn Envelope::level(self : Envelope) -> Float {
  self.level
}

///|
pub fn Envelope::gate_on(self : Envelope) -> Unit {
  self.enter(Attack, after_tick=false)
}

///|
/// Release from the present level: the release takes its whole length from
/// any level, as in `Adsr`.
pub fn Envelope::gate_off(self : Envelope) -> Unit {
  guard !(self.stage is Idle) else { return }
  self.level_at_release = self.level
  self.enter(Release, after_tick=false)
}

///|
pub fn Envelope::reset(self : Envelope) -> Unit {
  self.level_at_release = 0.0
  self.rest(0.0)
  self.stage = Idle
}

///|
/// Take the source's stage and level and go on at this envelope's rate.
pub fn Envelope::copy_state_from(self : Envelope, source : Envelope) -> Unit {
  self.level_at_release = source.level_at_release
  self.rest(source.level)
  self.enter(source.stage, after_tick=false)
}

///|
/// Start `stage` from the present level. On a gate or parameter change it
/// goes on at once through stages with nothing to cover (at most attack,
/// then decay, into sustain). After a stage's last tick (`after_tick`) such
/// a stage still takes the next tick, playing its end, as in `Adsr`, so the
/// level and stage reported until then are the ones just played.
fn Envelope::enter(self : Envelope, stage : Stage, after_tick~ : Bool) -> Unit {
  let level = self.level
  let moving = match stage {
    Attack => self.move_to(level, 0.0, 1.0, self.attack, after_tick~)
    Decay => self.move_to(level, 1.0, self.sustain, self.decay, after_tick~)
    Release =>
      self.move_to(level, self.level_at_release, 0.0, self.release, after_tick~)
    Sustain => {
      self.rest(self.sustain)
      true
    }
    Idle => {
      self.rest(0.0)
      true
    }
  }
  if moving {
    self.stage = stage
  } else {
    self.enter(next_stage(stage), after_tick~)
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
/// Hold `value` and play it from now on.
fn Envelope::rest(self : Envelope, value : Float) -> Unit {
  self.segment.rest(value)
  self.level = value
}

///|
/// From `level`, head for `end` in a stage that runs from `start` to `end`
/// in `length` ticks, at that stage's rate. False, holding `end`, when there
/// is nothing left to cover, unless `after_tick`: then it plays `end` on the
/// next tick.
fn Envelope::move_to(
  self : Envelope,
  level : Float,
  start : Float,
  end : Float,
  length : Int32,
  after_tick~ : Bool,
) -> Bool {
  let span = end - start
  // The share of the stage still to cover; NaN or not positive when none.
  let share = (end - level) / span
  guard length > 0 && span != 0.0 && share > 0.0 else {
    if after_tick {
      self.segment.start(end, 0.0, 1)
      return true
    }
    self.rest(end)
    return false
  }
  let ticks = if share >= 1.0 {
    length
  } else {
    (share * Float::from_int(length)).ceil().to_int().max(1)
  }
  self.segment.start(end, span / Float::from_int(length), ticks)
  true
}

///|
pub fn Envelope::tick(self : Envelope) -> Float {
  let left = self.segment.left
  guard left > 0 else { return self.segment.end }
  let value = self.segment.tick()
  self.level = value
  if left == 1 {
    self.enter(next_stage(self.stage), after_tick=true)
  }
  value
}
