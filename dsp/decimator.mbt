///|
const MIN_BIT_DEPTH : Int32 = 1

///|
/// Binary32 significand precision ceiling; `1 << (bits - 1)` is exact in `Float`
/// for all `bits` in `1..=24` and stays well within `Int32` range.
const MAX_BIT_DEPTH : Int32 = 24

///|
/// Q0.32 phase accumulator scale (`2^32`).
const PHASE_SCALE : Double = 4294967296.0

///|
/// Parse `rate_ratio` in `(0, 1]` into a Q0.32 `UInt32` phase increment.
///
/// Returns `0U` as the sentinel for transparent `rate_ratio == 1.0` (latch
/// every sample). For `rate_ratio < 1.0`, rounds up with `ceil` so unit
/// reciprocals such as `1/3`, `1/5`, `1/7`, and `1/48000` latch on their exact
/// sample boundaries instead of falling one sample short from truncation.
/// Ratios below `2^-32` (~`2.33e-10`) are rejected.
#inline(never)
fn parse_decimation_ratio(rate_ratio : Double) -> UInt32 raise DspValueError {
  guard is_finite(rate_ratio) && rate_ratio > 0.0 && rate_ratio <= 1.0 else {
    raise InvalidDecimationRatio(rate_ratio)
  }
  if rate_ratio == 1.0 {
    return 0U
  }
  let scaled = rate_ratio * PHASE_SCALE
  guard scaled >= 1.0 else { raise InvalidDecimationRatio(rate_ratio) }
  let ceiled = @math.ceil(scaled)
  if ceiled >= PHASE_SCALE {
    0U
  } else {
    ceiled.to_uint()
  }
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
/// Symmetric mid-tread quantizer on `[-1.0, 1.0]` using `to_int()` truncation
/// plus exact fractional comparison against `0.5` (avoids both software
/// `Float::round` bit-twiddling and `scaled + 0.5` rounding just below half,
/// such as `0.49999997f` at `bit_depth = 1`).
fn quantize_mid_tread(
  sample : Float,
  levels : Float,
  inv_levels : Float,
) -> Float {
  let clamped = clip_sample(sample, 1.0)
  let scaled = clamped * levels
  let whole = scaled.to_int()
  let rounded = if scaled >= 0.0 {
    if scaled - Float::from_int(whole) >= 0.5 {
      whole + 1
    } else {
      whole
    }
  } else if Float::from_int(whole) - scaled >= 0.5 {
    whole - 1
  } else {
    whole
  }
  Float::from_int(rounded) * inv_levels
}

///|
/// Allocation-free sample-rate and bit-depth reducer.
///
/// Uses a Q0.32 `UInt32` fixed-point sample-and-hold phase accumulator
/// (`rate_ratio` in `[2^-32, 1.0]`, where `1.0` holds every sample
/// transparently) with optional symmetric mid-tread bit-depth quantization
/// (`bit_depth` in `1..=24`, or omitted for no quantization).
///
/// Mid-tread quantization preserves exact `0.0` with `2^(bits - 1)` steps per
/// side (`2 * 2^(bits - 1) + 1` distinct output values; e.g. `bit_depth = 1`
/// outputs `{-1.0, 0.0, +1.0}`).
pub struct Decimator {
  priv mut phase_step : UInt32
  priv mut phase : UInt32
  priv mut quant_levels : Float
  priv mut inv_quant_levels : Float
  priv mut held : Float
  priv mut armed : Bool
}

///|
/// Create a `Decimator` with `rate_ratio` in `[2^-32, 1.0]` (default `1.0` = no
/// downsampling) and optional `bit_depth` in `1..=24` (default omitted = no
/// quantization; symmetric mid-tread with `0.0` preserved, so `bit_depth = 1`
/// produces three levels).
pub fn Decimator::Decimator(
  rate_ratio~ : Double = 1.0,
  bit_depth? : Int32,
) -> Decimator raise DspValueError {
  let phase_step = parse_decimation_ratio(rate_ratio)
  let (quant_levels, inv_quant_levels) = parse_bit_depth(bit_depth)
  {
    phase_step,
    phase: 0U,
    quant_levels,
    inv_quant_levels,
    held: 0.0,
    armed: true,
  }
}

///|
/// Update the fractional sample-rate ratio (`[2^-32, 1.0]`), preserving phase
/// and held sample state.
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
  self.phase = 0U
  self.held = 0.0
  self.armed = true
}

///|
/// Copy phase and held sample state while retaining destination parameters.
pub fn Decimator::copy_state_from(self : Decimator, source : Decimator) -> Unit {
  self.phase = source.phase
  self.held = source.held
  self.armed = source.armed
}

///|
/// Process one sample through sample-and-hold decimation and optional bit-depth
/// quantization. Resets state and returns `0.0` on non-finite input.
pub fn Decimator::tick(self : Decimator, sample : Float) -> Float {
  guard sample.is_finite() else {
    self.reset()
    return 0.0
  }
  if self.armed {
    self.held = if self.quant_levels > 0.0 {
      quantize_mid_tread(sample, self.quant_levels, self.inv_quant_levels)
    } else {
      sample
    }
  }
  if self.phase_step == 0U {
    self.armed = true
  } else {
    let next = self.phase + self.phase_step
    self.armed = next < self.phase
    self.phase = next
  }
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
