///|
/// Left and right gains produced from a `PanPosition`.
#valtype
#derive(Eq, Debug)
pub struct StereoGains {
  left : Float
  right : Float
}

///|
/// A stereo pan position: from -1.0, hard left, through 0.0, centre, to 1.0,
/// hard right.
#valtype
pub struct PanPosition {
  priv position : Double
}

///|
pub fn PanPosition::PanPosition(
  position : Double,
) -> PanPosition raise DspValueError {
  guard PanPosition::is_valid(position) else {
    raise InvalidPanPosition(position)
  }
  { position, }
}

///|
/// `PanPosition(position)` for `position` known to be in range, without
/// raising; aborts otherwise.
pub fn PanPosition::assume_valid(position : Double) -> PanPosition {
  guard PanPosition::is_valid(position) else { abort("not a pan position") }
  { position, }
}

///|
/// Whether `PanPosition(position)` accepts `position`.
pub fn PanPosition::is_valid(position : Double) -> Bool {
  position >= -1.0 && position <= 1.0
}

///|
/// Equal-power gains for a mono input: `(1.0, 0.0)` hard left,
/// about `(0.707, 0.707)` at centre, `(0.0, 1.0)` hard right.
pub fn PanPosition::gains(self : PanPosition) -> StereoGains {
  let position = self.position
  if position == -1.0 {
    { left: 1.0, right: 0.0, }
  } else if position == 1.0 {
    { left: 0.0, right: 1.0, }
  } else {
    let angle = (position + 1.0) * @math.PI * 0.25
    {
      left: Float::from_double(@trig.cos(angle)),
      right: Float::from_double(@trig.sin(angle)),
    }
  }
}

///|
/// Linear balance for a stereo input. Leave both channels at unity in
/// the centre and attenuate only the opposite channel, without crossfeed.
pub fn PanPosition::balance(self : PanPosition) -> StereoGains {
  {
    left: Float::from_double(1.0 - self.position.max(0.0)),
    right: Float::from_double(1.0 + self.position.min(0.0)),
  }
}
