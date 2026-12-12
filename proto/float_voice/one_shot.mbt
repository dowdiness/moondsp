///|
/// The stage of a `OneShot`.
#derive(Eq, Debug)
pub enum OneShotStage {
  Idle
  Attack
  Decay
}

///|
/// An attack–decay envelope for a struck sound. A strike rises to 1 over
/// its attack and falls to 0 over its decay; then the envelope is idle, its
/// only silent state. There is no gate to hold or release, so no sustain
/// level and no release stage. Each stage is a segment, as in `Envelope`: a
/// whole stage takes its length and ends on its level exactly, a strike
/// while ringing starts from the present level and takes `⌈share · length⌉`
/// ticks for the share of the attack left, and an instant stage takes no
/// tick. Everything but `tick` runs when it is struck.
pub struct OneShot {
  priv mut stage : OneShotStage
  priv mut decay : Ticks
  priv segment : Segment
}

///|
/// An idle, silent envelope.
pub fn OneShot::OneShot() -> OneShot {
  { stage: Idle, decay: Instant, segment: Segment::resting(0.0), }
}

///|
pub fn OneShot::stage(self : OneShot) -> OneShotStage {
  self.stage
}

///|
/// The value the envelope is at: where its next tick starts.
pub fn OneShot::level(self : OneShot) -> Float {
  self.segment.value()
}

///|
/// Rise from the present level to 1 over `attack`, then fall to 0 over
/// `decay`.
pub fn OneShot::strike(self : OneShot, attack~ : Ticks, decay~ : Ticks) -> Unit {
  self.decay = decay
  let level = self.segment.value()
  match attack {
    Over(length) if level < 1.0 => {
      self.segment.start(level, 1.0, ticks_for((1.0 : Float) - level, length))
      self.stage = Attack
    }
    _ => self.fall()
  }
}

///|
/// Start at 1 and fall to 0 over `decay`: a strike with no attack, from any
/// level.
pub fn OneShot::strike_at_peak(self : OneShot, decay~ : Ticks) -> Unit {
  self.decay = decay
  self.fall()
}

///|
/// Silence at once.
pub fn OneShot::reset(self : OneShot) -> Unit {
  self.segment.rest(0.0)
  self.stage = Idle
}

///|
/// From 1, fall to 0 over the decay. Kept out of line: it runs once a
/// stage, and inlined it would make `tick` too large to inline where it is
/// called (Cortex-M33, GCC -O3).
#inline(never)
fn OneShot::fall(self : OneShot) -> Unit {
  match self.decay {
    Over(length) => {
      self.segment.start(1.0, 0.0, length)
      self.stage = Decay
    }
    Instant => self.reset()
  }
}

///|
pub fn OneShot::tick(self : OneShot) -> Float {
  let left = self.segment.left
  guard left > 0 else { return self.segment.end }
  let value = self.segment.tick()
  if left == 1 {
    match self.stage {
      Attack => self.fall()
      Decay => self.stage = Idle
      // Idle rests: it has no tick left to end.
      Idle => ()
    }
  }
  value
}
