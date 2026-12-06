///|
pub struct ParamRamp[T] {
  priv mut current : T
  priv mut target : T
  priv mut left : Double
  priv length : Double
}

///|
pub fn[T] ParamRamp::ParamRamp(
  initial : T,
  length~ : StageLength,
) -> ParamRamp[T] {
  {
    current: initial,
    target: initial,
    left: 0.0,
    length: if length.samples > 1.0 {
      @math.ceil(length.samples)
    } else {
      1.0
    },
  }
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
  self.left = 0.0
}

///|
pub fn[T] ParamRamp::set_target(self : ParamRamp[T], value : T) -> Unit {
  self.target = value
  self.left = self.length
}

///|
pub fn[T : Smoothable] ParamRamp::tick(self : ParamRamp[T]) -> T {
  guard self.left > 0.0 else { return self.current }
  let left = self.left - 1.0
  self.left = left
  self.current = Smoothable::toward(
    self.current,
    self.target,
    left / (left + 1.0),
  )
  self.current
}
