// #670. One dry ControlMeter per voice. Read the detector exactly once per
// completed 1 kHz observation. No score, synthesis state or monitor input.

///|
priv struct AttackRule {
  past : Double
  low : Double
  high : Double
  gap_ms : Int32
}

///|
fn AttackRule::AttackRule(
  past~ : Double,
  low~ : Double,
  high~ : Double,
  gap_ms~ : Int32,
) -> AttackRule {
  guard past.is_finite() &&
    past >= 0 &&
    low > 0 &&
    low < high &&
    high.is_finite() &&
    gap_ms >= 0 &&
    gap_ms < 1000 else {
    abort("invalid attack rule")
  }
  { past, low, high, gap_ms, }
}

///|
fn relative_rise() -> AttackRule {
  AttackRule(past=1.5, low=0.003, high=0.006, gap_ms=50)
}

///|
priv struct AttackDetector {
  rule : AttackRule
  levels : FixedArray[Double]
  mut write : Int32
  mut armed : Bool
  mut age_ms : Int32
  mut interval_ms : Int32
}

///|
fn AttackDetector::AttackDetector(rule : AttackRule) -> AttackDetector {
  {
    rule,
    levels: FixedArray::make(5, 0.0),
    write: 0,
    armed: true,
    age_ms: -1,
    interval_ms: 0,
  }
}

///|
fn AttackDetector::reset(self : AttackDetector) -> Unit {
  self.levels.fill(0.0)
  self.write = 0
  self.armed = true
  self.age_ms = -1
  self.interval_ms = 0
}

///|
/// past = 0 listens to level, 1 to a five-tick rise, 1.5 to a rise above
/// half the previous level. A timeout clears the estimate without replaying a
/// missed edge. An above-threshold crossing inside the gap consumes the arm.
fn AttackDetector::read(self : AttackDetector, rms : Double) -> Bool {
  self.read_with(rms, 1.0)
}

///|
/// An experiment-only sensitivity scale. It divides both thresholds while
/// leaving the measured rise and its history in their original units, so a
/// live control change does not rescale past readings.
fn AttackDetector::read_with(
  self : AttackDetector,
  rms : Double,
  sensitivity : Double,
) -> Bool {
  let rule = self.rule
  let low = rule.low / sensitivity
  let high = rule.high / sensitivity
  let value = rms - rule.past * self.levels[self.write]
  self.levels[self.write] = rms
  self.write = (self.write + 1) % self.levels.length()
  if self.age_ms == 1000 {
    self.age_ms = -1
    self.interval_ms = 0
  } else if self.age_ms >= 0 {
    self.age_ms += 1
  }
  if value < low {
    self.armed = true
  }
  guard self.armed && value > high else { return false }
  self.armed = false
  guard self.age_ms < 0 || self.age_ms > rule.gap_ms else { return false }
  self.interval_ms = self.age_ms.max(0)
  self.age_ms = 0
  true
}
