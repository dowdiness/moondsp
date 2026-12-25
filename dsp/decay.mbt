///|
/// How far a `Decay` falls: 60 dB.
const DECAY_FALL : Double = 0.001

///|
/// Where a `Decay` ends: at the bottom of its fall, or above it by less than
/// the rounding of the longest one.
const DECAY_END : Double = 0.001000000001

///|
/// A struck level: 1 when it is started, then falling by the same share every
/// sample, so that it is 60 dB lower after its time and 0 from there on. It
/// has no release: once started it takes its whole time, however short the
/// note is.
pub struct Decay {
  // `Double`: a share this close to 1 rounds to 1 in `Float` for long decays,
  // which then never end.
  priv mut keep : Double
  priv mut level : Double
}

///|
/// What is left after one sample of a fall that takes `time`.
fn kept_each_sample(time : StageTime) -> Double {
  guard time.samples > 0 else { return 0.0 }
  @math.pow(DECAY_FALL, 1.0 / time.samples.to_double())
}

///|
/// An idle decay that takes `time` once started.
pub fn Decay::Decay(time~ : StageTime) -> Decay {
  { keep: kept_each_sample(time), level: 0.0, }
}

///|
/// Start again from 1.
pub fn Decay::start(self : Decay) -> Unit {
  self.level = 1.0
}

///|
/// Back to idle silence.
pub fn Decay::reset(self : Decay) -> Unit {
  self.level = 0.0
}

///|
/// Fall at the pace of `time` from the present level on.
pub fn Decay::set_time(self : Decay, time : StageTime) -> Unit {
  self.keep = kept_each_sample(time)
}

///|
/// Whether it has ended, or was never started.
pub fn Decay::is_idle(self : Decay) -> Bool {
  self.level == 0.0
}

///|
/// The present level, then one sample of the fall.
pub fn Decay::tick(self : Decay) -> Float {
  let level = self.level
  let next = level * self.keep
  self.level = if next > DECAY_END { next } else { 0.0 }
  Float::from_double(level)
}
