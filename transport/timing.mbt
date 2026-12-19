///|
/// Maximum micro-timing excursion as a fraction of one step (`±0.5` step).
const MAX_TIMING_MILLI : Int32 = 500

///|
/// Validation errors raised when constructing a `Timing`.
#derive(Eq, Debug)
pub(all) suberror TimingError {
  SwingOutOfRange(Double)
  DelayOutOfRange(Double)
}

///|
/// Per-track micro-timing feel, expressed as fractions of one step in
/// `[-0.5, 0.5]`.
///
/// - `swing`: asymmetrical stretch of odd steps relative to even steps
///   (`0.0` = straight, `1.0 / 3.0` = triplet swing, `0.5` = 75% swing,
///   negative values pull odd steps early). Parity follows the global step
///   grid, so polymetric loops naturally shift against the swing grid.
/// - `delay`: uniform track pocket offset (`+` = laid back behind the beat,
///   `-` = pushed ahead of the beat). When `delay < 0`, step 0 clamps to
///   frame 0 at clock start so the downbeat is never dropped.
///
/// Internally quantized to integer milli-steps so `Eq`, `Hash`, and tick
/// arithmetic remain exact, deterministic, and strictly zero-allocation.
///
/// ```mbt check
/// test {
///   let laid_back = @transport.Timing(swing=1.0 / 3.0, delay=0.04)
///   inspect(laid_back.swing(), content="0.333")
///   inspect(laid_back.delay(), content="0.04")
///   inspect((-laid_back).delay(), content="-0.04")
///   inspect(@transport.Timing::straight().is_straight(), content="true")
/// }
/// ```
#valtype
#derive(Eq, Hash, Debug)
pub struct Timing {
  priv swing_milli : Int32
  priv delay_milli : Int32
}

///|
fn quantize_timing(
  value : Double,
  on_error : (Double) -> TimingError,
) -> Int32 raise TimingError {
  guard !value.is_nan() && !value.is_inf() && value >= -0.5 && value <= 0.5 else {
    raise on_error(value)
  }
  let scaled = (value * 1000.0).round().to_int()
  if scaled > MAX_TIMING_MILLI {
    MAX_TIMING_MILLI
  } else if scaled < -MAX_TIMING_MILLI {
    -MAX_TIMING_MILLI
  } else {
    scaled
  }
}

///|
/// Straight timing (no swing, no track delay).
pub fn Timing::straight() -> Timing {
  { swing_milli: 0, delay_milli: 0, }
}

///|
pub impl Default for Timing with fn default() {
  Timing::straight()
}

///|
/// Construct a track `Timing` from step-fraction `swing` and `delay`
/// (each in `-0.5..=0.5`).
pub fn Timing::Timing(
  swing~ : Double = 0.0,
  delay~ : Double = 0.0,
) -> Timing raise TimingError {
  let swing_milli = quantize_timing(swing, v => SwingOutOfRange(v))
  let delay_milli = quantize_timing(delay, v => DelayOutOfRange(v))
  { swing_milli, delay_milli, }
}

///|
/// Odd-step swing amount as a fraction of one step (`-0.5..=0.5`).
pub fn Timing::swing(self : Timing) -> Double {
  self.swing_milli.to_double() / 1000.0
}

///|
/// Track-wide pocket delay as a fraction of one step (`-0.5..=0.5`).
pub fn Timing::delay(self : Timing) -> Double {
  self.delay_milli.to_double() / 1000.0
}

///|
/// True when both swing and delay are zero.
pub fn Timing::is_straight(self : Timing) -> Bool {
  self.swing_milli == 0 && self.delay_milli == 0
}

///|
/// Invert both swing and delay (`+` laid-back ↔ `-` pushed).
pub impl Neg for Timing with fn neg(self) {
  { swing_milli: -self.swing_milli, delay_milli: -self.delay_milli, }
}

///|
fn write_signed_percent(logger : &Logger, milli : Int32) -> Unit {
  if milli >= 0 {
    logger.write_char('+')
  } else {
    logger.write_char('-')
  }
  let abs_milli = if milli < 0 { -milli } else { milli }
  let whole = abs_milli / 10
  let tenths = abs_milli % 10
  logger.write_string("\{whole}.\{tenths}%")
}

///|
pub impl Show for Timing with fn output(self, logger) {
  if self.is_straight() {
    logger.write_string("straight")
    return
  }
  let mut wrote = false
  if self.swing_milli != 0 {
    logger.write_string("swing(")
    write_signed_percent(logger, self.swing_milli)
    logger.write_char(')')
    wrote = true
  }
  if self.delay_milli != 0 {
    if wrote {
      logger.write_string(", ")
    }
    logger.write_string("delay(")
    write_signed_percent(logger, self.delay_milli)
    logger.write_char(')')
  }
}

///|
/// Exact overflow-free `period_ticks * milli / 1000` (truncating toward zero).
/// Safe even at 384 kHz × `MAX_RATE_PRODUCT` (`period_ticks <= 6.04e15`).
fn scale_milli(period_ticks : Int64, milli : Int32) -> Int64 {
  let m = milli.to_int64()
  period_ticks / 1000L * m + period_ticks % 1000L * m / 1000L
}

///|
/// Parity of global step `period_index * steps_per_period + local_k` without
/// risking `period_index * steps_per_period` overflow.
fn is_odd_global_step(
  period_index : Int64,
  local_k : Int64,
  steps_per_period : Int64,
) -> Bool {
  ((period_index & 1L & (steps_per_period & 1L)) ^ (local_k & 1L)) != 0L
}

///|
/// Loop slot index `0 <= idx < loop_length` for global step
/// `period_index * steps_per_period + local_k`.
fn loop_index_of(
  period_index : Int64,
  local_k : Int64,
  steps_per_period : Int64,
  loop_length : Int64,
) -> Int32 {
  let wrapped_period = @clock_grid.rotation(period_index, loop_length)
  @clock_grid.rotation(
    wrapped_period * (steps_per_period % loop_length) + local_k,
    loop_length,
  ).to_int()
}

///|
/// Scaled firing position of global step `(period_index, local_k)` relative to
/// `period_index * period_ticks * steps_per_period`.
/// Requires `period_index * steps_per_period + local_k >= 0`.
fn step_fire_rel(
  period_index : Int64,
  local_k : Int64,
  period_ticks~ : Int64,
  steps_per_period~ : Int64,
  swing_scaled~ : Int64,
  delay_scaled~ : Int64,
) -> Int64 {
  if period_index == 0L && local_k == 0L {
    if delay_scaled > 0L {
      delay_scaled
    } else {
      0L
    }
  } else {
    let offset = if is_odd_global_step(period_index, local_k, steps_per_period) {
      delay_scaled + swing_scaled
    } else {
      delay_scaled
    }
    local_k * period_ticks + offset
  }
}
