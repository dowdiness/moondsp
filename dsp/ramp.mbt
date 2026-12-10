///|
#valtype
pub struct RampTime {
  priv samples : Int32
}

///|
pub fn RampTime::RampTime(
  seconds : Double,
  sample_rate : SampleRate,
) -> RampTime raise DspValueError {
  guard ramp_time(seconds, sample_rate) is Some(length) else {
    raise InvalidRampTime(seconds)
  }
  length
}

///|
pub fn RampTime::from_valid(
  seconds : Double,
  sample_rate : SampleRate,
) -> RampTime {
  guard ramp_time(seconds, sample_rate) is Some(length) else {
    abort("not a ramp time")
  }
  length
}

///|
fn ramp_time(seconds : Double, sample_rate : SampleRate) -> RampTime? {
  let samples = @math.ceil(seconds * sample_rate.hz())
  guard seconds >= 0.0 && samples <= 2147483647.0 else { return None }
  Some({ samples: samples.to_int(), })
}

///|
pub struct ParamRamp[T] {
  priv mut current : T
  priv mut target : T
  priv mut left : Int32
  priv length : Int32
}

///|
pub fn[T] ParamRamp::ParamRamp(
  initial : T,
  duration~ : RampTime,
) -> ParamRamp[T] {
  { current: initial, target: initial, left: 0, length: duration.samples, }
}

///|
pub fn[T] ParamRamp::current(self : ParamRamp[T]) -> T {
  self.current
}

///|
pub fn[T] ParamRamp::target(self : ParamRamp[T]) -> T {
  self.target
}

///|
pub fn[T] ParamRamp::reset(self : ParamRamp[T], value : T) -> Unit {
  self.current = value
  self.target = value
  self.left = 0
}

///|
pub fn[T : Eq] ParamRamp::set_target(self : ParamRamp[T], value : T) -> Unit {
  guard value != self.target else { return }
  self.target = value
  self.left = self.length
  if self.length == 0 {
    self.current = value
  }
}

///|
pub fn[T : Smoothable] ParamRamp::tick(self : ParamRamp[T]) -> T {
  guard self.left > 0 else { return self.current }
  let left = self.left - 1
  self.left = left
  self.current = if left == 0 {
    self.target
  } else {
    Smoothable::toward(
      self.current,
      self.target,
      left.to_double() / (left + 1).to_double(),
    )
  }
  self.current
}
