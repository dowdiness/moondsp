///|
/// `dsp`'s `ParamRamp` on a `Double`, with the increment divided once per
/// target instead of once per tick: a ramp to `target` over `n` ticks
/// returns `target − left·step` with `step = (target − start)/n` and `left`
/// the ticks still to go. No value accumulates, so each tick is one
/// conversion, one multiply and one subtraction; the tick that ends the ramp
/// returns `target` itself. Only the algorithm differs from `dsp`.
pub struct RampDouble {
  priv mut current : Double
  priv mut target : Double
  priv mut step : Double
  priv mut left : Int32
  priv length : Int32
}

///|
/// A ramp resting at `initial` that takes `length` ticks (`RampTime`'s
/// samples) to reach each new target.
pub fn RampDouble::RampDouble(initial : Double, length~ : Int32) -> RampDouble {
  guard length >= 0 else { abort("not a ramp length") }
  { current: initial, target: initial, step: 0.0, left: 0, length, }
}

///|
pub fn RampDouble::current(self : RampDouble) -> Double {
  self.current
}

///|
pub fn RampDouble::target(self : RampDouble) -> Double {
  self.target
}

///|
pub fn RampDouble::reset(self : RampDouble, value : Double) -> Unit {
  self.current = value
  self.target = value
  self.left = 0
}

///|
/// Ramp from the current value to `value`, unless it is already the target.
pub fn RampDouble::set_target(self : RampDouble, value : Double) -> Unit {
  guard value != self.target else { return }
  self.target = value
  self.left = self.length
  if self.length == 0 {
    self.current = value
  } else {
    self.step = (value - self.current) / self.length.to_double()
  }
}

///|
pub fn RampDouble::tick(self : RampDouble) -> Double {
  guard self.left > 0 else { return self.current }
  let left = self.left - 1
  self.left = left
  self.current = if left == 0 {
    self.target
  } else {
    self.target - left.to_double() * self.step
  }
  self.current
}

///|
/// `RampDouble` in `Float`: the candidate ramp for #458. The countdown stays
/// an integer; the step is divided once per target, in `Float`.
pub struct RampFloat {
  priv mut current : Float
  priv mut target : Float
  priv mut step : Float
  priv mut left : Int32
  priv length : Int32
}

///|
pub fn RampFloat::RampFloat(initial : Float, length~ : Int32) -> RampFloat {
  guard length >= 0 else { abort("not a ramp length") }
  { current: initial, target: initial, step: 0.0, left: 0, length, }
}

///|
pub fn RampFloat::current(self : RampFloat) -> Float {
  self.current
}

///|
pub fn RampFloat::target(self : RampFloat) -> Float {
  self.target
}

///|
pub fn RampFloat::reset(self : RampFloat, value : Float) -> Unit {
  self.current = value
  self.target = value
  self.left = 0
}

///|
pub fn RampFloat::set_target(self : RampFloat, value : Float) -> Unit {
  guard value != self.target else { return }
  self.target = value
  self.left = self.length
  if self.length == 0 {
    self.current = value
  } else {
    self.step = (value - self.current) / Float::from_int(self.length)
  }
}

///|
pub fn RampFloat::tick(self : RampFloat) -> Float {
  guard self.left > 0 else { return self.current }
  let left = self.left - 1
  self.left = left
  self.current = if left == 0 {
    self.target
  } else {
    self.target - Float::from_int(left) * self.step
  }
  self.current
}
