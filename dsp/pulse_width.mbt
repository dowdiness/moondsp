///|
/// Minimum supported pulse width (1% duty cycle).
///
/// Keeping duty cycles away from 0.0 and 1.0 prevents the pulse wave from
/// collapsing to pure DC under modulation.
pub fn PulseWidth::min() -> Double {
  0.01
}

///|
/// Maximum supported pulse width (99% duty cycle).
pub fn PulseWidth::max() -> Double {
  0.99
}

///|
/// The share of a turn, in [0.01, 0.99], where a pulse falls: at 0.5 it is a
/// square. Held as a Q0.32 fraction of a turn, as the oscillator's phase is,
/// truncated to whole units (2⁻³²) and kept at least 0.01, so `value()` makes
/// the same width again.
#valtype
#derive(Eq, Compare, Debug)
struct PulseWidth {
  units : UInt32
}

///|
fn is_pulse_width(width : Double) -> Bool {
  width >= PulseWidth::min() && width <= PulseWidth::max()
}

///|
/// Construct a validated `PulseWidth` in [0.01, 0.99].
pub fn PulseWidth::PulseWidth(width : Double) -> PulseWidth raise DspValueError {
  guard is_pulse_width(width) else { raise InvalidPulseWidth(width) }
  width_of_turns(width)
}

///|
/// Clamp `width` into [0.01, 0.99] for safe real-time pulse-width modulation.
///
/// Non-finite `NaN` maps to `0.5` (symmetric square); `-Inf` and values below
/// `0.01` clamp to `0.01`; `+Inf` and values above `0.99` clamp to `0.99`.
pub fn PulseWidth::clamped(width : Double) -> PulseWidth {
  if width.is_nan() {
    PulseWidth::center()
  } else {
    width_of_turns(width.max(PulseWidth::min()).min(PulseWidth::max()))
  }
}

///|
/// Symmetric 50% duty cycle (`0.5`), equivalent to a square wave.
pub fn PulseWidth::center() -> PulseWidth {
  { units: HALF_TURN, }
}

///|
/// The duty cycle fraction, exactly, in [0.01, 0.99]: within one unit below
/// the width asked for.
pub fn PulseWidth::value(self : PulseWidth) -> Double {
  self.units.to_double() * TWO_POW_MINUS_32
}

///|
/// The fewest units at least 0.01 turn: 0.01 · 2³² = 42949672.96.
const LOWEST_WIDTH_UNITS : Int64 = 42949673

///|
/// `width` (in [0.01, 0.99]) in whole units, truncated and at least
/// `LOWEST_WIDTH_UNITS`; below 2³².
fn width_of_turns(width : Double) -> PulseWidth {
  let units = (width * TWO_POW_32).to_int64().max(LOWEST_WIDTH_UNITS)
  { units: units.to_int().reinterpret_as_uint(), }
}
