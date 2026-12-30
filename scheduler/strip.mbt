///|
/// What `.gain`, `.pan`, `.room`, `.delay` and `.duck` after an effect do to all that it
/// gives. They mean what they mean for a stereo sample.
priv struct Strip {
  left : Line
  right : Line
  reverb : Line
  delay : Line
  duck : Line
  mut gain : Float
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
    gain: 1.0,
    pan: 0.0,
    sides: @moondsp.PanPosition::assume_valid(0.0).balance(),
  }
}

///|
/// As before the score said anything.
fn Strip::reset(self : Strip) -> Unit {
  self.go_to(nothing_said, 0)
}

///|
/// Go to what the score says, by control, in `period` samples, or at once for 0. Where
/// that is nothing that a mix can have, it stays as it is, as a sounding note does.
fn Strip::go_to(self : Strip, said : @read.Controls, period : Int32) -> Unit {
  let pan = said_to(said, Pan, Pan)
  if pan != self.pan && @moondsp.VoiceMixParam::Pan.accepts(pan) {
    self.pan = pan
    self.sides = @moondsp.PanPosition::assume_valid(pan).balance()
  }
  let gain = said_to(said, Gain, Gain)
  if @moondsp.VoiceMixParam::Gain.accepts(gain) {
    self.gain = Float::from_double(gain)
  }
  self.left.go(self.gain * self.sides.left, period)
  self.right.go(self.gain * self.sides.right, period)
  self.reverb.take(said_to(said, ReverbSend, ReverbSend), ReverbSend, period)
  self.delay.take(said_to(said, DelaySend, DelaySend), DelaySend, period)
  self.duck.take(said_to(said, Duck, Duck), Duck, period)
}

///|
let nothing_said : @read.Controls = @read.Controls()

///|
fn said_to(
  said : @read.Controls,
  key : @control.Control,
  param : @moondsp.VoiceMixParam,
) -> Double {
  said[key].unwrap_or(param.default_value())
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
fn Line::take(
  self : Line,
  value : Double,
  param : @moondsp.VoiceMixParam,
  period : Int32,
) -> Unit {
  if param.accepts(value) {
    self.go(Float::from_double(value), period)
  }
}

///|
fn Line::arrive(self : Line) -> Unit {
  self.now = self.goal
  self.left = 0
}

///|
/// Where to add what is sent by this much to `bus`, or nowhere for 0.
fn Line::sent_to(self : Line, bus : @moondsp.FeedBus) -> @moondsp.MutStereoView {
  if self.now == 0.0 && self.goal == 0.0 {
    no_send
  } else {
    bus.feed()
  }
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
