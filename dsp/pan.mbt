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
  guard is_pan_position(position) else { raise InvalidPanPosition(position) }
  { position, }
}

///|
/// `PanPosition(position)` for `position` known to be in range, without
/// raising; aborts otherwise.
pub fn PanPosition::from_valid(position : Double) -> PanPosition {
  guard is_pan_position(position) else { abort("not a pan position") }
  { position, }
}

///|
/// Whether `PanPosition(position)` accepts `position`.
pub fn is_pan_position(position : Double) -> Bool {
  position >= -1.0 && position <= 1.0
}

///|
/// Equal-power left-channel gain: 1.0 hard left, about 0.707 at centre, 0.0
/// hard right.
pub fn pan_left_gain(position : PanPosition) -> Float {
  let position = position.position
  if position == -1.0 {
    1.0
  } else if position == 1.0 {
    0.0
  } else {
    Float::from_double(@trig.cos((position + 1.0) * @math.PI * 0.25))
  }
}

///|
/// Equal-power right-channel gain: 0.0 hard left, about 0.707 at centre, 1.0
/// hard right.
pub fn pan_right_gain(position : PanPosition) -> Float {
  let position = position.position
  if position == -1.0 {
    0.0
  } else if position == 1.0 {
    1.0
  } else {
    Float::from_double(@trig.sin((position + 1.0) * @math.PI * 0.25))
  }
}
