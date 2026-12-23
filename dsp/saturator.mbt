///|
/// Input threshold where the Padé [3/2] `tanh` approximation meets `±1.0`
/// with continuous value and zero slope (`C1`-continuous).
const SATURATE_KNEE_LIMIT : Float = 3.0

///|
/// Maximum mild asymmetric DC bias magnitude applied before saturation.
const MAX_SATURATION_ASYMMETRY : Double = 0.5

///|
/// Branchless Padé [3/2] core for non-`NaN` inputs (`±Inf` clamps to `±1.0`).
/// Final `clip_sample` guards against binary32 rounding overshoot such as
/// `2.983661f -> 1.0000001f`.
fn saturate_core(sample : Float) -> Float {
  if sample >= SATURATE_KNEE_LIMIT {
    1.0
  } else if sample <= -SATURATE_KNEE_LIMIT {
    -1.0
  } else {
    let sq = sample * sample
    clip_sample(sample * (27.0 + sq) / (27.0 + 9.0 * sq), 1.0)
  }
}

///|
/// Fast `Float`-native Padé [3/2] `tanh`-like soft clipper with unity slope at
/// `0.0` and `C1`-continuous saturation to `±1.0` at `|sample| >= 3.0`.
///
/// Always returns a finite value in `[-1.0, 1.0]` (`NaN` maps to `0.0`).
pub fn saturate_sample(sample : Float) -> Float {
  if sample.is_nan() {
    0.0
  } else {
    saturate_core(sample)
  }
}

///|
#inline(never)
fn parse_saturation_drive(drive : Double) -> Float raise DspValueError {
  guard is_finite_positive(drive) else { raise InvalidSaturationDrive(drive) }
  let gain = Float::from_double(drive)
  guard gain.is_finite() && gain > 0.0 else {
    raise InvalidSaturationDrive(drive)
  }
  gain
}

///|
#inline(never)
fn parse_saturation_asymmetry(asymmetry : Double) -> Float raise DspValueError {
  guard is_finite(asymmetry) &&
    asymmetry >= -MAX_SATURATION_ASYMMETRY &&
    asymmetry <= MAX_SATURATION_ASYMMETRY else {
    raise InvalidAsymmetry(asymmetry)
  }
  Float::from_double(asymmetry)
}

///|
/// Stateless, allocation-free `Float`-native soft saturator:
/// `saturate_sample(drive * sample + bias) - saturate_sample(bias)`.
///
/// Silence (`0.0`) always maps to `0.0`. At `asymmetry = 0.0`, outputs stay
/// strictly within `[-1.0, 1.0]` with unity small-signal slope at `drive = 1.0`.
/// With non-zero `asymmetry`, subtracting `saturate_sample(bias)` shifts the
/// output range asymmetrically to `[-1.0 - offset, 1.0 - offset]` where
/// `offset = saturate_sample(bias)` (up to `±1.466`, ~+3.3 dB at
/// `asymmetry = ±0.5`). Pair with `DcBlocker` downstream to remove
/// signal-induced dynamic DC offset.
#valtype
#derive(Eq, Debug)
pub struct SoftSaturator {
  priv gain : Float
  priv bias : Float
  priv zero_offset : Float
}

///|
/// Create a `SoftSaturator` with `drive > 0.0` (default `1.0`) and mild
/// `asymmetry` in `-0.5..=0.5` (default `0.0`).
pub fn SoftSaturator::SoftSaturator(
  drive~ : Double = 1.0,
  asymmetry~ : Double = 0.0,
) -> SoftSaturator raise DspValueError {
  let gain = parse_saturation_drive(drive)
  let bias = parse_saturation_asymmetry(asymmetry)
  { gain, bias, zero_offset: saturate_core(bias), }
}

///|
/// Return a new `SoftSaturator` with `drive` and/or `asymmetry` updated,
/// keeping omitted parameters and their precomputed offset unchanged.
pub fn SoftSaturator::updated(
  self : SoftSaturator,
  drive? : Double,
  asymmetry? : Double,
) -> SoftSaturator raise DspValueError {
  let gain = match drive {
    Some(value) => parse_saturation_drive(value)
    None => self.gain
  }
  let (bias, zero_offset) = match asymmetry {
    Some(value) => {
      let next_bias = parse_saturation_asymmetry(value)
      (next_bias, saturate_core(next_bias))
    }
    None => (self.bias, self.zero_offset)
  }
  { gain, bias, zero_offset, }
}

///|
/// Saturate one sample. Returns `0.0` on non-finite input (`NaN` or `±Inf`).
pub fn SoftSaturator::tick(self : SoftSaturator, sample : Float) -> Float {
  guard sample.is_finite() else { return 0.0 }
  saturate_core(self.gain * sample + self.bias) - self.zero_offset
}

///|
/// Saturate one block of samples in place.
pub fn SoftSaturator::process_in_place(
  self : SoftSaturator,
  buffer : MutArrayView[Float],
) -> Unit {
  for index in 0..<buffer.length() {
    buffer[index] = self.tick(buffer[index])
  }
}
