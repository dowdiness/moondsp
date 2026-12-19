///|
/// Internal resolution of `Timing` in subdivisions per step (`6000` divides
/// evenly by 2, 3, 4, 5, 6, 8, 10, 12, 100, and 1000 so both decimal
/// percentages and exact triplet swing `1/3` are represented without error).
const TIMING_DENOM : Int32 = 6000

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
///   (`0.0` = straight, `1.0 / 3.0` = exact triplet swing, `0.5` = 75% swing,
///   negative values pull odd steps early). Parity follows the global step
///   grid, so polymetric loops naturally shift against the swing grid.
/// - `delay`: uniform track pocket offset (`+` = laid back behind the beat,
///   `-` = pushed ahead of the beat). When `delay < 0`, step 0 clamps to
///   frame 0 at clock start so the downbeat is never dropped.
///
/// Internally quantized to 1/6000-step integer units so `Eq`, `Hash`, exact
/// triplet swing, decimal percentages, and tick arithmetic remain exact,
/// deterministic, and strictly zero-allocation.
///
/// ```mbt check
/// test {
///   let laid_back = @transport.Timing(swing=1.0 / 3.0, delay=0.04)
///   inspect(laid_back.swing(), content="0.3333333333333333")
///   inspect(laid_back.delay(), content="0.04")
///   inspect((-laid_back).delay(), content="-0.04")
///   inspect(@transport.Timing::straight().is_straight(), content="true")
/// }
/// ```
#valtype
#derive(Eq, Hash, Debug)
pub struct Timing {
  priv swing_units : Int32
  priv delay_units : Int32
}

///|
fn quantize_timing(
  value : Double,
  on_error : (Double) -> TimingError,
) -> Int32 raise TimingError {
  guard !value.is_nan() && !value.is_inf() && value >= -0.5 && value <= 0.5 else {
    raise on_error(value)
  }
  (value * TIMING_DENOM.to_double()).round().to_int()
}

///|
/// Straight timing (no swing, no track delay).
pub fn Timing::straight() -> Timing {
  { swing_units: 0, delay_units: 0, }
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
  let swing_units = quantize_timing(swing, v => SwingOutOfRange(v))
  let delay_units = quantize_timing(delay, v => DelayOutOfRange(v))
  { swing_units, delay_units, }
}

///|
/// Odd-step swing amount as a fraction of one step (`-0.5..=0.5`).
pub fn Timing::swing(self : Timing) -> Double {
  self.swing_units.to_double() / TIMING_DENOM.to_double()
}

///|
/// Track-wide pocket delay as a fraction of one step (`-0.5..=0.5`).
pub fn Timing::delay(self : Timing) -> Double {
  self.delay_units.to_double() / TIMING_DENOM.to_double()
}

///|
/// True when both swing and delay are zero.
pub fn Timing::is_straight(self : Timing) -> Bool {
  self.swing_units == 0 && self.delay_units == 0
}

///|
/// Invert both swing and delay (`+` laid-back ↔ `-` pushed).
pub impl Neg for Timing with fn neg(self) {
  { swing_units: -self.swing_units, delay_units: -self.delay_units, }
}

///|
fn write_signed_percent(logger : &Logger, units : Int32) -> Unit {
  if units >= 0 {
    logger.write_char('+')
  } else {
    logger.write_char('-')
  }
  let abs_units = if units < 0 { -units } else { units }
  // Convert 1/6000-step units to tenths of a percent (1/1000 step), rounded.
  let permille = (abs_units + 3) / 6
  let whole = permille / 10
  let tenths = permille % 10
  logger.write_string("\{whole}.\{tenths}%")
}

///|
pub impl Show for Timing with fn output(self, logger) {
  if self.is_straight() {
    logger.write_string("straight")
    return
  }
  let mut wrote = false
  if self.swing_units != 0 {
    logger.write_string("swing(")
    write_signed_percent(logger, self.swing_units)
    logger.write_char(')')
    wrote = true
  }
  if self.delay_units != 0 {
    if wrote {
      logger.write_string(", ")
    }
    logger.write_string("delay(")
    write_signed_percent(logger, self.delay_units)
    logger.write_char(')')
  }
}

///|
/// Exact overflow-free `period_ticks * units / TIMING_DENOM` (truncating toward
/// zero). Safe even at 384 kHz × `MAX_RATE_PRODUCT` (`period_ticks <= 6.04e15`).
fn scale_units(period_ticks : Int64, units : Int32) -> Int64 {
  let d = TIMING_DENOM.to_int64()
  let u = units.to_int64()
  period_ticks / d * u + period_ticks % d * u / d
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
/// True when `period_index * steps_per_period + local_k == 0` without risking
/// `period_index * steps_per_period` overflow.
fn is_global_step_zero(
  period_index : Int64,
  local_k : Int64,
  steps_per_period : Int64,
) -> Bool {
  if period_index == 0L {
    local_k == 0L
  } else {
    local_k < 0L &&
    -local_k % steps_per_period == 0L &&
    -local_k / steps_per_period == period_index
  }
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
  let offset = if is_global_step_zero(period_index, local_k, steps_per_period) {
    if delay_scaled > 0L {
      delay_scaled
    } else {
      0L
    }
  } else if is_odd_global_step(period_index, local_k, steps_per_period) {
    delay_scaled + swing_scaled
  } else {
    delay_scaled
  }
  local_k * period_ticks + offset
}

///|
/// True when global step `(p1, k1)` precedes normalized global step `(p2, k2)`
/// (`p2 >= 0`, `0 <= k2 < steps_per_period`). Overflow-free.
fn step_is_before(
  p1 : Int64,
  k1 : Int64,
  p2 : Int64,
  k2 : Int64,
  steps_per_period : Int64,
) -> Bool {
  let mut np1 = p1
  let mut nk1 = k1
  while nk1 < 0L {
    nk1 += steps_per_period
    np1 -= 1L
  }
  while nk1 >= steps_per_period {
    nk1 -= steps_per_period
    np1 += 1L
  }
  np1 < p2 || (np1 == p2 && nk1 < k2)
}
