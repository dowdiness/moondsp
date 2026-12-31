///|
/// How a value moves within a note. It rises to 1 in a straight line
/// (`attack`), stays there (`hold`), falls by the same share every sample, 60 dB
/// in `decay`, down to `sustain`, and when the note is over goes to 0 in a
/// straight line from wherever it is (`release`).
///
/// A part that never ends is one that it does not have:
///
/// - Without a `hold` it falls at once, and without a `decay` it rises to
///   `sustain` and stays there. With a `hold` and no `decay`, the hold says how
///   long the note is: the release follows it, also if the note is longer or
///   shorter.
/// - Without a `release` the end of the note changes nothing. Only a level that
///   `ends_with_note` and would stay above 0 is let go in 5 ms.
///
/// With only a `decay` it is a struck level, which takes its whole time however short the
/// note is.
struct Shape {
  mut attack : StageTime
  mut hold : ShapeTime
  mut decay : ShapeTime
  mut sustain : SustainLevel
  mut release : ShapeTime
  ends_with_note : Bool
  edge : ShapeTime
  mut stage : ShapeStage
  mut is_open : Bool
  /// The straight lines of the attack and the release.
  line : Segment
  mut held : Int32
  /// The level that it is held at.
  mut peak : Float
  /// What is left of the fall, from 1. `Double`: a share this close to 1 rounds to 1 in
  /// `Float` for a long fall, which then never ends.
  mut left : Double
  mut keep : Double
  mut level : Float
  mut level_at_release : Float
}

///|
priv enum ShapeStage {
  Idle
  Attack
  /// At the top, before the fall or until the release.
  Hold
  Fall
  /// Where it stays after the fall.
  Rest
  Release
}

///|
/// A time that never ends, in seconds, and so does every longer one: a day.
pub const FOREVER : Double = 86400.0

///|
/// How fast something is let go that has no release: too fast to hear as a fade
/// and too slow to click.
pub const EDGE_SECONDS : Double = 0.005

///|
/// The length of a part of a `Shape`, in whole samples, or for ever.
#valtype
#derive(Eq, Debug)
struct ShapeTime {
  /// Below 0: for ever.
  samples : Int32
}

///|
pub fn ShapeTime::is_valid(seconds : Double) -> Bool {
  seconds >= 0.0 && !seconds.is_inf()
}

///|
/// `⌈seconds · sample_rate⌉` samples, for ever from `FOREVER` on or when there
/// are too many to count. Aborts unless `ShapeTime::is_valid(seconds)`.
pub fn ShapeTime::assume_valid_seconds(
  seconds : Double,
  sample_rate : SampleRate,
) -> ShapeTime {
  guard ShapeTime::is_valid(seconds) else { abort("not a shape time") }
  if seconds < FOREVER &&
    whole_samples(seconds, sample_rate.hz) is Some(samples) {
    { samples, }
  } else {
    { samples: -1, }
  }
}

///|
fn ShapeTime::ends(self : ShapeTime) -> Bool {
  self.samples >= 0
}

///|
/// An idle shape.
pub fn Shape::Shape(
  attack~ : StageTime,
  hold~ : ShapeTime,
  decay~ : ShapeTime,
  sustain~ : SustainLevel,
  release~ : ShapeTime,
  ends_with_note~ : Bool,
  sample_rate~ : SampleRate,
) -> Shape {
  {
    attack,
    hold,
    decay,
    sustain,
    release,
    ends_with_note,
    edge: ShapeTime::assume_valid_seconds(EDGE_SECONDS, sample_rate),
    stage: Idle,
    is_open: false,
    line: Segment::resting(0.0),
    held: 0,
    peak: 0.0,
    left: 0.0,
    keep: decay.kept(),
    level: 0.0,
    level_at_release: 0.0,
  }
}

///|
/// How far a fall goes: 60 dB.
const SHAPE_FALL : Double = 0.001

///|
/// Where a fall ends: at its bottom, or above it by less than the rounding of the longest
/// one.
const SHAPE_FALL_END : Double = 0.001000000001

///|
/// What is left after one sample of a fall that takes this time.
fn ShapeTime::kept(self : ShapeTime) -> Double {
  guard self.samples > 0 else { return 0.0 }
  @math.pow(SHAPE_FALL, 1.0 / self.samples.to_double())
}

///|
/// Where it rises to.
fn Shape::top(self : Shape) -> Float {
  if self.decay.ends() {
    1.0
  } else {
    self.sustain.level
  }
}

///|
/// Whether it has been at the top for all of its hold.
fn Shape::has_held(self : Shape) -> Bool {
  if self.hold.ends() {
    self.held >= self.hold.samples
  } else {
    self.decay.ends()
  }
}

///|
/// Whether its hold says how long the note is.
fn Shape::times_itself(self : Shape) -> Bool {
  self.hold.ends() && !self.decay.ends()
}

///|
/// The release it has, or for ever if it needs none to come to 0.
fn Shape::way_out(self : Shape) -> ShapeTime {
  let falls_to_0 = self.decay.ends() &&
    self.sustain.level == 0.0 &&
    !(self.stage is Rest)
  if !self.release.ends() && self.ends_with_note && !falls_to_0 {
    self.edge
  } else {
    self.release
  }
}

///|
/// Start a note from the present level.
pub fn Shape::gate_on(self : Shape) -> Unit {
  self.is_open = true
  self.rise()
}

///|
/// End the note.
pub fn Shape::gate_off(self : Shape) -> Unit {
  guard self.is_open else { return }
  self.is_open = false
  self.end_if_over()
}

///|
/// Back to idle silence.
pub fn Shape::reset(self : Shape) -> Unit {
  self.is_open = false
  self.finish()
}

///|
/// Whether nothing is left to happen until the next note.
pub fn Shape::is_idle(self : Shape) -> Bool {
  match self.stage {
    Idle => true
    Rest => !self.is_open
    Hold => !self.is_open && !self.hold.ends() && !self.decay.ends()
    Attack | Fall | Release => false
  }
}

///|
/// Head for the top from the present level, in the share of the attack that this
/// is of the whole way.
fn Shape::rise(self : Shape) -> Unit {
  let top = self.top()
  let share = (top - self.level).abs() / top.max(self.level)
  if self.attack.samples > 0 && share > 0.0 {
    self.stage = Attack
    self.line.start(self.level, top, samples_for(share, self.attack.samples))
  } else {
    self.arrive()
  }
}

///|
/// At the top.
fn Shape::arrive(self : Shape) -> Unit {
  self.held = 0
  self.peak = self.top()
  self.stage = Hold
  if self.has_held() {
    self.leave_top()
  }
}

///|
fn Shape::leave_top(self : Shape) -> Unit {
  if self.decay.ends() {
    self.fall(self.peak)
  } else {
    self.level = self.peak
    self.stage = Rest
    self.end_if_over()
  }
}

///|
/// Head for the sustain from `level`.
fn Shape::fall(self : Shape, level : Float) -> Unit {
  let low = self.sustain.level
  self.left = if level > low {
    ((level - low) / (1.0 - low)).to_double()
  } else {
    0.0
  }
  self.stage = Fall
}

///|
/// Let go what stays above 0 after the note. Everything that may end the note, or
/// change what follows it, comes here.
fn Shape::end_if_over(self : Shape) -> Unit {
  let is_over = match self.stage {
    Idle | Release => false
    Attack | Hold => !self.is_open && !self.times_itself()
    Fall | Rest => !self.is_open || self.times_itself()
  }
  if is_over && self.way_out().ends() {
    self.level_at_release = self.level
    self.let_go()
  }
}

///|
/// Head for 0 from the present level, over the share of the release left.
fn Shape::let_go(self : Shape) -> Unit {
  let share = self.level / self.level_at_release
  let length = self.way_out().samples
  if length > 0 && share > 0.0 {
    self.stage = Release
    self.line.start(self.level, 0.0, samples_for(share, length))
  } else {
    self.finish()
  }
}

///|
fn Shape::finish(self : Shape) -> Unit {
  self.stage = Idle
  self.level = 0.0
}

///|
/// Advance by one sample.
pub fn Shape::tick(self : Shape) -> Float {
  match self.stage {
    Idle => ()
    Attack => {
      self.level = self.line.tick()
      let heard = self.level
      if self.line.left == 0 {
        self.arrive()
      }
      return heard
    }
    Hold => {
      if self.has_held() {
        // It was made shorter than what has been held.
        self.leave_top()
        return self.tick()
      }
      let heard = self.peak
      self.level = heard
      if self.held < 2147483647 {
        self.held += 1
      }
      if self.has_held() {
        self.leave_top()
      }
      return heard
    }
    Fall => {
      let low = self.sustain.level
      self.level = low + (1.0 - low) * Float::from_double(self.left)
      let next = self.left * self.keep
      if next > SHAPE_FALL_END {
        self.left = next
      } else if low == 0.0 {
        // The last sample of the fall is heard before the silence.
        let last = self.level
        self.finish()
        return last
      } else {
        self.stage = Rest
        self.end_if_over()
      }
    }
    Rest => if self.decay.ends() { self.level = self.sustain.level }
    Release => {
      self.level = self.line.tick()
      if self.line.left == 0 {
        self.finish()
      }
    }
  }
  self.level
}

///|
/// Change the attack. A rise goes on from the present level, for the share of the
/// way that is left.
pub fn Shape::set_attack(self : Shape, attack : StageTime) -> Unit {
  guard attack.samples != self.attack.samples else { return }
  self.attack = attack
  if self.stage is Attack {
    self.rise()
  }
}

///|
/// Change the hold. What has been held counts.
pub fn Shape::set_hold(self : Shape, hold : ShapeTime) -> Unit {
  self.hold = hold
  self.end_if_over()
}

///|
/// Fall at the pace of `decay` from the present level on, or stay there.
pub fn Shape::set_decay(self : Shape, decay : ShapeTime) -> Unit {
  let fell = self.decay.ends()
  self.decay = decay
  self.keep = decay.kept()
  match self.stage {
    Attack if fell != decay.ends() => self.rise()
    Fall if !decay.ends() => self.stage = Rest
    Rest if !fell && decay.ends() => self.fall(self.level)
    _ => ()
  }
  self.end_if_over()
}

///|
/// Fall to, or rest at, `sustain`.
pub fn Shape::set_sustain(self : Shape, sustain : SustainLevel) -> Unit {
  guard sustain.level != self.sustain.level else { return }
  self.sustain = sustain
  if !self.decay.ends() {
    match self.stage {
      Attack => self.rise()
      Hold => self.peak = self.top()
      _ => ()
    }
  }
  self.end_if_over()
}

///|
/// Change the release, as `set_attack` changes the attack.
pub fn Shape::set_release(self : Shape, release : ShapeTime) -> Unit {
  guard release.samples != self.release.samples else { return }
  self.release = release
  if !(self.stage is Release) {
    self.end_if_over()
  } else if self.way_out().ends() {
    self.let_go()
  }
}
