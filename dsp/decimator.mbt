///|
const MIN_BIT_DEPTH : Int32 = 1

///|
/// Binary32 significand precision ceiling; `1 << (bits - 1)` is exact in `Float`
/// for all `bits` in `1..=24` and stays well within `Int32` range.
const MAX_BIT_DEPTH : Int32 = 24

///|
#inline(never)
fn parse_decimation_ratio(rate_ratio : Double) -> Float raise DspValueError {
  guard is_finite(rate_ratio) && rate_ratio > 0.0 && rate_ratio <= 1.0 else {
    raise InvalidDecimationRatio(rate_ratio)
  }
  let step = Float::from_double(rate_ratio)
  // Reject ratios so small that `1.0f - step` rounds back to `1.0f` in binary32
  // (<= 2^-25), which would stall the phase accumulator permanently.
  guard step > 0.0 && step <= 1.0 && (1.0 : Float) - step < 1.0 else {
    raise InvalidDecimationRatio(rate_ratio)
  }
  step
}

///|
#inline(never)
fn parse_bit_depth(bit_depth : Int32?) -> (Float, Float) raise DspValueError {
  match bit_depth {
    None => (0.0, 0.0)
    Some(bits) => {
      guard bits >= MIN_BIT_DEPTH && bits <= MAX_BIT_DEPTH else {
        raise InvalidBitDepth(bits)
      }
      let levels = Float::from_int(1 << (bits - 1))
      (levels, 1.0 / levels)
    }
  }
}

///|
/// Symmetric mid-tread quantizer on `[-1.0, 1.0]` using `to_int()` rounding
/// (maps cleanly to hardware FPU convert instructions on Cortex-M33 without
/// software `Float::round` bit-twiddling; preserves exact `0.0` at silence).
fn quantize_mid_tread(
  sample : Float,
  levels : Float,
  inv_levels : Float,
) -> Float {
  let clamped = clip_sample(sample, 1.0)
  let scaled = clamped * levels
  let rounded = if scaled >= 0.0 {
    (scaled + 0.5).to_int()
  } else {
    (scaled - 0.5).to_int()
  }
  Float::from_int(rounded) * inv_levels
}

///|
/// Allocation-free `Float`-native sample-rate and bit-depth reducer.
///
/// Uses a fractional sample-and-hold phase accumulator (`rate_ratio` in `(0, 1]`
/// and large enough that `1.0f - phase_step < 1.0f`, where `1.0` holds every
/// sample transparently) with optional symmetric mid-tread bit-depth
/// quantization (`bit_depth` in `1..=24`, or omitted for no quantization).
///
/// Mid-tread quantization preserves exact `0.0` with `2^(bits - 1)` steps per
/// side (`2 * 2^(bits - 1) + 1` distinct output values; e.g. `bit_depth = 1`
/// outputs `{-1.0, 0.0, +1.0}`).
pub struct Decimator {
  priv mut phase_step : Float
  priv mut quant_levels : Float
  priv mut inv_quant_levels : Float
  priv mut phase : Float
  priv mut held : Float
}

///|
/// Create a `Decimator` with `rate_ratio` in `(0, 1]` (default `1.0` = no
/// downsampling; must satisfy `1.0f - rate_ratio < 1.0f`) and optional
/// `bit_depth` in `1..=24` (default omitted = no quantization; symmetric
/// mid-tread with `0.0` preserved, so `bit_depth = 1` produces three levels).
pub fn Decimator::Decimator(
  rate_ratio~ : Double = 1.0,
  bit_depth? : Int32,
) -> Decimator raise DspValueError {
  let phase_step = parse_decimation_ratio(rate_ratio)
  let (quant_levels, inv_quant_levels) = parse_bit_depth(bit_depth)
  { phase_step, quant_levels, inv_quant_levels, phase: 0.0, held: 0.0, }
}

///|
/// Update the fractional sample-rate ratio (`(0, 1]`, with
/// `1.0f - rate_ratio < 1.0f`), preserving phase and held sample state.
pub fn Decimator::set_rate_ratio(
  self : Decimator,
  rate_ratio : Double,
) -> Unit raise DspValueError {
  self.phase_step = parse_decimation_ratio(rate_ratio)
}

///|
/// Update the optional bit depth (`Some(1..=24)` or `None` to disable
/// quantization), preserving phase and held sample state.
pub fn Decimator::set_bit_depth(
  self : Decimator,
  bit_depth : Int32?,
) -> Unit raise DspValueError {
  let (quant_levels, inv_quant_levels) = parse_bit_depth(bit_depth)
  self.quant_levels = quant_levels
  self.inv_quant_levels = inv_quant_levels
}

///|
/// Clear the phase accumulator and held sample without changing parameters.
pub fn Decimator::reset(self : Decimator) -> Unit {
  self.phase = 0.0
  self.held = 0.0
}

///|
/// Copy phase and held sample state while retaining destination parameters.
pub fn Decimator::copy_state_from(self : Decimator, source : Decimator) -> Unit {
  self.phase = source.phase
  self.held = source.held
}

///|
/// Process one sample through sample-and-hold decimation and optional bit-depth
/// quantization. Resets state and returns `0.0` on non-finite input.
pub fn Decimator::tick(self : Decimator, sample : Float) -> Float {
  guard sample.is_finite() else {
    self.reset()
    return 0.0
  }
  if self.phase <= 0.0 {
    self.held = if self.quant_levels > 0.0 {
      quantize_mid_tread(sample, self.quant_levels, self.inv_quant_levels)
    } else {
      sample
    }
    self.phase = self.phase + 1.0
  }
  self.phase = self.phase - self.phase_step
  self.held
}

///|
/// Process one block of samples in place.
pub fn Decimator::process_in_place(
  self : Decimator,
  buffer : MutArrayView[Float],
) -> Unit {
  for index in 0..<buffer.length() {
    buffer[index] = self.tick(buffer[index])
  }
}
