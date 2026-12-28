///|
/// What `.gain`, `.pan`, `.room`, `.delay` and `.duck` after an effect do to all that it
/// gives. They mean what they mean for a stereo sample.
priv struct Strip {
  left : Line
  right : Line
  reverb : Line
  delay : Line
  duck : Line
  mut pan : Double
  mut sides : @moondsp.StereoGains
}

///|
fn Strip::Strip() -> Strip {
  {
    left: Line(1.0),
    right: Line(1.0),
    reverb: Line(0.0),
    delay: Line(0.0),
    duck: Line(0.0),
    pan: 0.0,
    sides: @moondsp.PanPosition::assume_valid(0.0).balance(),
  }
}

///|
/// Go to what the score says, by control, in `period` samples, or at once for 0.
fn Strip::aim(
  self : Strip,
  said : FixedArray[@control.ControlValue],
  period : Int32,
) -> Unit {
  let of = (key : @control.Control, usual) => {
    said[control_index(key)].unwrap_or(usual)
  }
  let pan = of(Pan, 0.0)
  if pan != self.pan {
    self.pan = pan
    self.sides = @moondsp.PanPosition::assume_valid(pan).balance()
  }
  let gain = Float::from_double(of(Gain, 1.0))
  self.left.go(gain * self.sides.left, period)
  self.right.go(gain * self.sides.right, period)
  self.reverb.go(Float::from_double(of(ReverbSend, 0.0)), period)
  self.delay.go(Float::from_double(of(DelaySend, 0.0)), period)
  self.duck.go(Float::from_double(of(Duck, 0.0)), period)
}

///|
fn Strip::is_still(self : Strip) -> Bool {
  self.left.is_still() &&
  self.right.is_still() &&
  self.reverb.is_still() &&
  self.delay.is_still() &&
  self.duck.is_still()
}

///|
fn Strip::arrive(self : Strip) -> Unit {
  self.left.arrive()
  self.right.arrive()
  self.reverb.arrive()
  self.delay.arrive()
  self.duck.arrive()
}

///|
/// A level that goes to a new value in a straight line, as a step would click.
priv struct Line {
  mut now : Float
  mut goal : Float
  mut step : Float
  mut left : Int32
}

///|
fn Line::Line(value : Float) -> Line {
  { now: value, goal: value, step: 0.0, left: 0, }
}

///|
fn Line::go(self : Line, goal : Float, period : Int32) -> Unit {
  self.goal = goal
  if period == 0 || goal == self.now {
    self.arrive()
  } else {
    self.step = (goal - self.now) / Float::from_int(period)
    self.left = period
  }
}

///|
fn Line::arrive(self : Line) -> Unit {
  self.now = self.goal
  self.left = 0
}

///|
fn Line::is_still(self : Line) -> Bool {
  self.left == 0
}

///|
/// The level of the next sample.
fn Line::next(self : Line) -> Float {
  if self.left > 0 {
    self.left -= 1
    self.now = if self.left == 0 { self.goal } else { self.now + self.step }
  }
  self.now
}
